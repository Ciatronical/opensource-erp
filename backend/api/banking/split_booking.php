<?php
// backend/api/banking/split_booking.php
//
// Einen Bankumsatz auf mehrere Rechnungen aufteilen.
//
// Typische Fälle: die monatliche Kreditkartenabrechnung der Bank (eine
// Abbuchung, viele Händler, verschiedene Steuersätze), die Sammellastschrift
// eines Lieferanten (Rechnungen abzüglich Gutschriften) und die Auszahlung
// eines Kartendienstleisters (Kundenrechnungen abzüglich Gebühr).
//
// Im Unterschied zu bookTransactionMultipleInvoices (nur vorhandene offene
// Belege) entstehen neue Eingangsrechnungen hier mit, und Beträge ohne Rechnung
// (Gebühr, Zinsen) laufen als Dialogbuchung auf ein Konto. Alles oder nichts:
// eine DB-Transaktion, eine gemeinsame Belegnummer. Rückgängig machen geht wie
// bei jeder Bankbuchung über unbookTransaction.

/**
 * Positionen prüfen und in eine einheitliche Form bringen.
 *
 * Je Position steht in `effect` die Bankbewegung, die sie erklärt (Geldeingang
 * positiv, Geldausgang negativ). Die Summe aller effects muss der Umsatz sein.
 *
 * @param array $entries Eingabe von bookTransactionSplit
 * @param array $bt      Bankumsatz aus _cb_loadTransaction
 * @return array normalisierte Positionen
 * @throws ApiError bei unvollständigen oder widersprüchlichen Angaben
 */
function _sb_normalizeEntries($db, array $entries, array $bt) {
    $bankCharts = array_map(fn($r) => intval($r['chart_id']), $db->getAll("SELECT chart_id FROM bank_accounts WHERE chart_id IS NOT NULL") ?: []);
    $out = []; $seenDocs = []; $seenNumbers = [];

    foreach (array_values($entries) as $i => $e) {
        $pos  = 'Position ' . ($i + 1) . ': ';
        $type = $e['type'] ?? '';

        if ($type === 'new_ap') {
            $vendorId = intval($e['vendor_id'] ?? 0);
            if ($vendorId <= 0) throw new ApiError('VENDOR_REQUIRED', $pos . 'Lieferant fehlt');
            $lines = is_array($e['lines'] ?? null) ? array_values($e['lines']) : [];
            if (!$lines) throw new ApiError('VALIDATION_ERROR', $pos . 'Betrag und Konto fehlen');

            // Gutschrift: alle Zeilen negativ — die Beine drehen sich dadurch um
            $sign  = !empty($e['credit_note']) ? -1 : 1;
            $clean = []; $sum = 0.0;
            foreach ($lines as $l) {
                $gross = round(abs(floatval($l['gross'] ?? 0)), 2);
                if ($gross <= 0) throw new ApiError('VALIDATION_ERROR', $pos . 'Betrag muss größer 0 sein');
                if (intval($l['expense_chart_id'] ?? 0) <= 0) throw new ApiError('ACCOUNT_REQUIRED', $pos . 'Aufwandskonto fehlt');
                $clean[] = ['expense_chart_id' => intval($l['expense_chart_id']), 'gross' => $sign * $gross, 'rate' => floatval($l['rate'] ?? 0)];
                $sum += $sign * $gross;
            }

            $invnumber = trim((string)($e['invnumber'] ?? ''));
            if ($invnumber !== '') {
                $key = mb_strtolower($invnumber);
                if (isset($seenNumbers[$key])) throw new ApiError('INVNUMBER_EXISTS', $pos . "Die Rechnungsnummer {$invnumber} kommt zweimal vor");
                $seenNumbers[$key] = true;
                if ($conflict = _bt_apInvnumberConflict($db, $invnumber)) throw new ApiError('INVNUMBER_EXISTS', $pos . $conflict);
            }
            $out[] = ['type' => 'new_ap', 'vendor_id' => $vendorId, 'invnumber' => $invnumber, 'lines' => $clean,
                      'notes' => trim((string)($e['notes'] ?? '')), 'documents' => is_array($e['documents'] ?? null) ? $e['documents'] : [],
                      'effect' => -round($sum, 2)];

        } elseif ($type === 'document') {
            $tbl = $e['target_type'] ?? '';
            $id  = intval($e['target_id'] ?? 0);
            if (!in_array($tbl, ['ar', 'ap'], true) || $id <= 0) throw new ApiError('VALIDATION_ERROR', $pos . 'Beleg fehlt');
            if (isset($seenDocs["{$tbl}:{$id}"])) throw new ApiError('VALIDATION_ERROR', $pos . 'Der Beleg kommt zweimal vor');
            $seenDocs["{$tbl}:{$id}"] = true;
            $inv = $db->getOne(
                "SELECT id, invnumber, round((amount - COALESCE(paid, 0))::numeric, 2) AS open_amount FROM {$tbl} WHERE id = :id AND storno IS NOT TRUE",
                ['id' => $id]
            );
            if (!$inv) throw new ApiError('NOT_FOUND', $pos . 'Beleg nicht gefunden');
            $open = floatval($inv['open_amount']);
            if (abs($open) < 0.005) throw new ApiError('ALREADY_PAID', $pos . "Beleg {$inv['invnumber']} ist bereits ausgeglichen");
            $out[] = ['type' => 'document', 'target_type' => $tbl, 'target_id' => $id, 'invnumber' => $inv['invnumber'],
                      'open' => $open, 'effect' => $tbl === 'ar' ? $open : -$open];

        } elseif ($type === 'account') {
            $chartId = intval($e['chart_id'] ?? 0);
            $gross   = round(abs(floatval($e['gross'] ?? 0)), 2);
            if ($chartId <= 0) throw new ApiError('ACCOUNT_REQUIRED', $pos . 'Konto fehlt');
            if ($gross <= 0)   throw new ApiError('VALIDATION_ERROR', $pos . 'Betrag muss größer 0 sein');
            // Umbuchungen zwischen eigenen Bankkonten haben ihre eigene Verknüpfung
            // mit dem Gegenumsatz („Auf Konto buchen") und gehören nicht hierher.
            if (in_array($chartId, $bankCharts, true)) throw new ApiError('VALIDATION_ERROR', $pos . 'Ein Bankkonto kann hier nicht gewählt werden');
            $out[] = ['type' => 'account', 'chart_id' => $chartId, 'gross' => $gross, 'tax_id' => intval($e['tax_id'] ?? 0),
                      'effect' => ($e['direction'] ?? 'expense') === 'income' ? $gross : -$gross];

        } else {
            throw new ApiError('VALIDATION_ERROR', $pos . 'Unbekannte Art');
        }
    }
    return $out;
}

/**
 * Konto-Positionen (Gebühr, Zinsen …) als eine Dialogbuchung schreiben und mit
 * dem Umsatz verknüpfen. Bankbein über die Summe, je Position Netto- und
 * Steuerbein. Vorzeichen wie überall: Soll negativ, Haben positiv.
 *
 * @return int gl.id
 */
function _sb_postAccounts($db, array $bt, array $accounts, $beleg, $description, $employeeId) {
    $resolved = _kasse_resolveLineCharts($db, $accounts, $bt['transdate']);
    if (count($resolved) !== count($accounts)) throw new ApiError('NOT_FOUND', 'Konto nicht gefunden');

    $btId = intval($bt['id']);
    $memo = "Beleg {$beleg} · Sammelbuchung Umsatz #{$btId}";
    $gl   = $db->getOne(
        "INSERT INTO gl (reference, description, transdate, gldate, employee_id, taxincluded)
         VALUES (:reference, :description, :transdate, :transdate, :employee_id, true)
         RETURNING id",
        ['reference' => $beleg, 'description' => $description, 'transdate' => $bt['transdate'], 'employee_id' => $employeeId]
    );
    $glId = intval($gl['id']);

    $bank = round(array_sum(array_column($accounts, 'effect')), 2);
    $legs = abs($bank) > 0.004 ? [[$bt['chart_id'], -$bank, $bt['chart_link'], 0, 0]] : [];
    foreach ($accounts as $i => $a) {
        $r   = $resolved[$i];
        $net = $r['rate'] > 0 ? round($a['effect'] / (1 + $r['rate']), 2) : $a['effect'];
        $tax = round($a['effect'] - $net, 2);
        $legs[] = [$r['chart_id'], $net, $r['link'], $r['tax_id'], $r['taxkey']];
        if (abs($tax) > 0.004) $legs[] = [$r['tax_chart_id'], $tax, $r['tax_chart_link'], $r['tax_id'], $r['taxkey']];
    }

    $values = []; $params = ['trans_id' => $glId, 'transdate' => $bt['transdate'], 'source' => $beleg, 'memo' => $memo];
    foreach ($legs as $k => [$chartId, $amt, $link, $taxId, $taxkey]) {
        $values[] = "(:trans_id, :c{$k}, :a{$k}, :transdate, :transdate, :source, :memo, :l{$k}, :t{$k}, :k{$k})";
        $params["c{$k}"] = $chartId; $params["a{$k}"] = $amt; $params["l{$k}"] = $link;
        $params["t{$k}"] = $taxId;   $params["k{$k}"] = $taxkey;
    }
    $db->execute(
        "WITH beine AS (
             INSERT INTO acc_trans (trans_id, chart_id, amount, transdate, gldate, source, memo, chart_link, tax_id, taxkey)
             VALUES " . implode(', ', $values) . "
             RETURNING acc_trans_id
         )
         INSERT INTO bank_transaction_acc_trans (bank_transaction_id, acc_trans_id, gl_id)
         SELECT :bt_id::int, acc_trans_id, :gl_id::int FROM beine",
        $params + ['bt_id' => $btId, 'gl_id' => $glId]
    );
    return $glId;
}

/**
 * Einen Bankumsatz auf mehrere Rechnungen, Gutschriften und Konten aufteilen.
 *
 * Positionen (entries), beliebig gemischt:
 *   new_ap   — neue Eingangsrechnung eines beliebigen Lieferanten, mit
 *              credit_note = true eine Gutschrift. Positionen mit Konto, Brutto
 *              und Steuersatz wie bei createApFromBankTransaction. Ohne
 *              Rechnungsnummer wird BANK-<Umsatz>-<n> vergeben.
 *   document — vorhandener offener Beleg (ar oder ap) mit seinem offenen Betrag
 *   account  — Betrag ohne Rechnung auf ein Konto (Gebühr = expense, Erstattung
 *              oder Zinsertrag = income), optional mit Steuerschlüssel
 * Die Summe muss dem Umsatz entsprechen.
 *
 * @param int    $data['bank_transaction_id'] Bankumsatz (Pflicht)
 * @param array  $data['entries']             Positionen, siehe oben
 * @param string $data['description']         Buchungstext der Konto-Positionen (optional)
 * @testdata {"bank_transaction_id": 1, "entries": [{"type": "new_ap", "vendor_id": 1000, "invnumber": "RE-1", "lines": [{"expense_chart_id": 257, "gross": 80.00, "rate": 19}]}, {"type": "new_ap", "vendor_id": 1001, "credit_note": true, "lines": [{"expense_chart_id": 257, "gross": 10.00, "rate": 7}]}, {"type": "document", "target_type": "ap", "target_id": 100}, {"type": "account", "chart_id": 300, "gross": 1.50, "tax_id": 0, "direction": "expense"}]}
 */
function bookTransactionSplit($data) {
    require_once __DIR__ . '/../accounting/incoming_invoice_posting.php';
    $db         = DbhCompany::begin();
    $btId       = intval($data['bank_transaction_id'] ?? 0);
    $entries    = is_array($data['entries'] ?? null) ? $data['entries'] : [];
    $employeeId = mitarbeiterId($data);
    if ($btId <= 0) { resultInfo(false, 'VALIDATION_ERROR', 'Umsatz-ID fehlt'); return; }
    if (!$entries)  { resultInfo(false, 'VALIDATION_ERROR', 'Keine Positionen angegeben'); return; }

    $bt = _cb_loadTransaction($db, $btId);
    if (!$bt) { resultInfo(false, 'NOT_FOUND', 'Bankumsatz nicht gefunden'); return; }
    if ($err = _bd_closedError($db, $bt['transdate'])) { resultInfo(false, 'PERIOD_CLOSED', $err); return; }

    $text    = trim(($bt['remote_name'] ?? '') . ' · ' . ($bt['purpose'] ?? ''), ' ·');
    $created = [];

    $db->beginTransaction();
    try {
        if (!_bt_lockUnbooked($db, $btId)) throw new ApiError('ALREADY_BOOKED', 'Umsatz ist bereits gebucht');

        $items = _sb_normalizeEntries($db, $entries, $bt);
        $sum   = round(array_sum(array_column($items, 'effect')), 2);
        if (abs($sum - round(floatval($bt['amount']), 2)) > 0.005) {
            throw new ApiError('AMOUNT_MISMATCH', 'Die Positionen ergeben ' . number_format($sum, 2, ',', '.')
                . ' €, der Umsatz lautet über ' . number_format(floatval($bt['amount']), 2, ',', '.') . ' €. Bitte die Aufteilung prüfen.');
        }

        // Eine Belegnummer für den ganzen Umsatz
        $beleg = nextBelegnummer($db, $bt['chart_id'], $bt['transdate']);
        $opts  = ['beleg' => $beleg, 'memo' => "Beleg {$beleg} · Sammelbuchung Umsatz #{$btId}", 'finalize' => false];
        $bank  = ['chart_id' => $bt['chart_id'], 'chart_link' => $bt['chart_link']];

        // Laufende Nummer für Rechnungen ohne eigene Nummer, hinter bereits vergebenen
        $last = $db->getOne(
            "SELECT COALESCE(MAX(substring(invnumber from '([0-9]{1,6})$')::int), 0) AS n FROM ap WHERE invnumber ~ :re",
            ['re' => '^BANK-' . $btId . '-[0-9]{1,6}$']
        );
        $next = intval($last['n'] ?? 0);

        $accounts = [];
        foreach ($items as $i => $it) {
            if ($it['type'] === 'account') { $accounts[] = $it; continue; }

            if ($it['type'] === 'new_ap') {
                $apId = _iv_postAp($db, [
                    'vendor_id'   => $it['vendor_id'],
                    'invnumber'   => $it['invnumber'] !== '' ? $it['invnumber'] : 'BANK-' . $btId . '-' . (++$next),
                    'transdate'   => $bt['transdate'],
                    'duedate'     => $bt['transdate'],
                    'notes'       => $it['notes'] ?: ($text ?: null),
                    'lines'       => $it['lines'],
                    'employee_id' => $employeeId,
                ]);
                $created[] = ['ap_id' => $apId, 'item' => $it];
                $target = ['ap', $apId, -$it['effect']];
            } else {
                $target = [$it['target_type'], $it['target_id'], $it['open']];
            }
            $res = _bookBankPaymentAgainstInvoice($db, $bt, $target[0], $target[1], $bank, $opts + ['amount' => $target[2]]);
            if (!$res['ok']) throw new ApiError('BOOKING_FAILED', 'Position ' . ($i + 1) . ': ' . $res['error']);
        }
        if ($accounts) {
            _sb_postAccounts($db, $bt, $accounts, $beleg, trim((string)($data['description'] ?? '')) ?: $text, $employeeId);
        }
        foreach ($created as $c) _bt_learnExpenseAccount($db, $c['item']['vendor_id'], $c['item']['lines']);

        _finalizeBankTransactionBooking($db, $btId);
        $db->commit();
    } catch (ApiError $e) {
        $db->rollBack();
        resultInfo(false, $e->getId(), $e->getMessage());
        return;
    } catch (\Throwable $e) {
        $db->rollBack();
        throw $e;
    }

    // Belege erst nach der Buchung: eine unlesbare Datei darf sie nicht kippen
    $warnings = [];
    foreach ($created as $c) {
        if (!$c['item']['documents']) continue;
        $docs = _bt_attachApDocuments($db, $btId, $c['ap_id'], $c['item']['vendor_id'], $c['item']['documents'], $employeeId);
        if ($docs['warning']) $warnings[] = $docs['warning'];
    }

    resultInfo(true, 'Umsatz aufgeteilt und gebucht', [
        'beleg'       => $beleg,
        'entry_count' => count($items),
        'ap_ids'      => array_column($created, 'ap_id'),
        'doc_warning' => $warnings ? implode('; ', $warnings) : null,
    ]);
}
