<?php
// backend/api/immo/print.php
require_once __DIR__.'/../lib/platform.php';

/**
 * Druck (PDF) der Immoabrechnung: Briefe, Mieterblatt der Nebenkostenabrechnung, Protokolle und Bescheinigungen
 *
 * Aufteilung wie überall in der Erweiterung: Die Daten kommen fertig aus der Datenbank (eine Abfrage je Vorgang);
 * PHP setzt sie nur in die LaTeX-Vorlage ein, übersetzt und legt das PDF über die Dokumentenschicht der Datenbank ab.
 *
 * Vorlagensatz: backend/templates/immo/ (Kundenkopie) bzw. backend/templates-default/immo/. Ein Eigentümer kann über
 * owners_immo.letterhead_ref einen eigenen Satz wählen (Briefkopf, Logo); was dieser nicht mitbringt, kommt aus "immo".
 * Welche Vorlagendatei zu einem Schreiben gehört, steht (1) in der Vorlage des Katalogs (letter_templates_immo.latex_template),
 * (2) in vorlagen.json des Satzes (nach Vorlagen-Code oder Schreibenart), (3) sonst immo_brief.tex.
 *
 * Die Daten gelangen nie als Text in die Vorlage, sondern als Makrodefinitionen (immo_data.tex, siehe lib/latex.php).
 * Kopfkommentare "%% LIST name: spalte:typ, ..." und "%% FIELD schluessel: typ" in der .tex-Datei legen fest, welche
 * Listen und Zahlenfelder PHP formatiert (Typen: money, qty, pct, date, int, text).
 *
 * SQL-Funktionen: Schreiben über die Erlaubnisliste (immo_api_immo_communication_get, immo_api_immo_documents_upload),
 * Briefdaten über immo_letter_values, immo_party_name, immo_party_address_info; Mieterblatt über die Datenfunktion der
 * Abrechnung (getSettlementPrintData bzw. immo_settlement_sheet), sobald sie da ist.
 * Antworten wie die übrige Weiche: {success, payload:{results}} bzw. IMMO_*-Fehler.
 */
class ImmoPrint {

    /** Name des mitgelieferten Vorlagensatzes */
    const BASE_SET = 'immo';

    /** Höchstgrösse einer Eingabe, die der Aufrufer zusätzlich mitgibt (extra), in Zeichen als JSON */
    const EXTRA_MAX_CHARS = 200000;

    /** Standardvorlage, wenn nichts anderes gewählt ist */
    const DEFAULT_TEMPLATE = 'immo_brief.tex';

    // ------------------------------------------------------------------------------------------------------------------
    // Vorlagensatz
    // ------------------------------------------------------------------------------------------------------------------

    /**
     * Verzeichnis eines Vorlagensatzes (Kundenkopie vor mitgeliefertem Satz) oder null
     *
     * @param string $set Name des Satzes (nur [A-Za-z0-9_-])
     * @return string|null
     */
    public static function setDir(string $set): ?string {
        if (!preg_match('/^[A-Za-z0-9_-]{1,60}$/', $set)) return null;
        $cands = [];
        if (defined('OSERP_TEMPLATES_DIR')) $cands[] = OSERP_TEMPLATES_DIR.'/'.$set;
        $cands[] = __DIR__.'/../../templates/'.$set;
        $cands[] = __DIR__.'/../../templates-default/'.$set;
        foreach ($cands as $d) {
            if (is_dir($d) && (is_file($d.'/immo.sty') || $set !== self::BASE_SET)) return realpath($d) ?: $d;
        }
        return null;
    }

    /**
     * Wahl der Vorlagendatei aus den Katalogangaben und vorlagen.json
     *
     * @param string      $baseDir       Verzeichnis des Grundsatzes
     * @param string|null $latexTemplate letter_templates_immo.latex_template
     * @param string|null $templateCode  Vorlagen-Code
     * @param string|null $letterType    Schreibenart
     * @return array {file, options:{}, document_type, sections:[]}
     */
    public static function pickTemplate(string $baseDir, ?string $latexTemplate, ?string $templateCode, ?string $letterType): array {
        $cat = self::catalog($baseDir);
        $file = null;
        $options = [];
        $docType = null;
        foreach ([['templates', $templateCode], ['types', $letterType]] as [$group, $code]) {
            if ($code === null || $code === '' || !isset($cat[$group][$code])) continue;
            $e = $cat[$group][$code];
            if (is_string($e)) $e = ['file' => $e];
            $file = $file ?? ($e['file'] ?? null);
            $options = $options ?: ($e['options'] ?? []);
            $docType = $docType ?? ($e['document_type'] ?? null);
        }
        // Katalogwert gilt, wenn er nicht die allgemeine Rahmenvorlage ist (diese überstimmt die Zuordnung der Schreibenart nicht)
        if ($file === null && $latexTemplate !== null && $latexTemplate !== '') $file = $latexTemplate;
        if ($file === null) $file = self::DEFAULT_TEMPLATE;
        $file = basename($file);
        if (!preg_match('/^[A-Za-z0-9_-]+\.tex$/', $file)) $file = self::DEFAULT_TEMPLATE;
        return [
            'file'          => $file,
            'options'       => is_array($options) ? $options : [],
            'document_type' => $docType ?? ($cat['types'][$letterType]['document_type'] ?? null),
            'sections'      => $cat['sections'][$letterType] ?? [],
        ];
    }

    /**
     * Liest vorlagen.json des Grundsatzes
     *
     * @param string $baseDir
     * @return array {templates:{code:{file,options,document_type}}, types:{art:{...}}, sections:{art:[...]}}
     */
    public static function catalog(string $baseDir): array {
        static $cache = [];
        if (isset($cache[$baseDir])) return $cache[$baseDir];
        $out = ['templates' => [], 'types' => [], 'sections' => []];
        $f = $baseDir.'/vorlagen.json';
        if (is_file($f)) {
            $j = json_decode((string)file_get_contents($f), true);
            if (is_array($j)) {
                foreach (array_keys($out) as $k) if (isset($j[$k]) && is_array($j[$k])) $out[$k] = $j[$k];
            }
        }
        return $cache[$baseDir] = $out;
    }

    // ------------------------------------------------------------------------------------------------------------------
    // Daten laden
    // ------------------------------------------------------------------------------------------------------------------

    /**
     * Lädt alle Daten eines Schreibens in einer Abfrage (Schreiben über die Erlaubnisliste, Absender, Empfänger, Werte)
     *
     * @param ApiDatabase $db
     * @param int         $communicationId
     * @return array {communication, documents, dispatches, unresolved, as_of, values, template, sender, recipient, employee}
     * @throws ImmoApiFailure
     */
    public static function loadLetter($db, int $communicationId): array {
        $login = ImmoApi::login();
        $row = ImmoApi::guard(fn() => $db->getOne(<<<'SQL'
            WITH g AS (
                SELECT immo_api('immo_api_immo_communication_get', jsonb_build_object('communication_id', CAST(:cid AS bigint)),
                                (SELECT e.id FROM employee e WHERE e.login = :login)) AS r
            ), p AS (
                SELECT g.r, g.r -> 'communication' AS comm,
                       COALESCE((g.r -> 'communication' -> 'extra' ->> 'as_of')::date, CURRENT_DATE) AS as_of,
                       NULLIF(g.r -> 'communication' -> 'extra' ->> 'party_id', '')::integer AS party_id,
                       NULLIF(g.r -> 'communication' ->> 'owner_id', '')::integer AS owner_id
                  FROM g
            )
            SELECT jsonb_build_object(
                'communication', p.comm,
                'documents', p.r -> 'documents',
                'dispatches', p.r -> 'dispatches',
                'unresolved', p.r -> 'unresolved',
                'as_of', p.as_of,
                'values', immo_letter_values(COALESCE(p.comm -> 'extra' -> 'entity', '{}'::jsonb)
                              || jsonb_build_object('party_id', p.party_id, 'owner_id', p.owner_id,
                                                    'values', COALESCE(p.comm -> 'extra' -> 'values_given', '{}'::jsonb)), p.as_of),
                'template', (SELECT jsonb_build_object('id', t.id, 'code', t.code, 'name', t.name, 'latex_template', t.latex_template,
                                                       'is_reviewed', t.is_reviewed, 'legal_basis', t.legal_basis, 'letter_type_code', t.letter_type_code,
                                                       'attachments_spec', t.attachments_spec)
                               FROM letter_templates_immo t WHERE t.id = NULLIF(p.comm ->> 'template_id', '')::integer),
                'sender', (SELECT jsonb_strip_nulls(jsonb_build_object(
                                'owner_id', o.id, 'letterhead_ref', o.letterhead_ref, 'name', immo_party_name(o.party_id, p.as_of),
                                'street', ad ->> 'street', 'zipcode', ad ->> 'zipcode', 'city', ad ->> 'city', 'country', ad ->> 'country',
                                'email', immo_party_email(o.party_id, p.as_of),
                                'phone', (SELECT c.value FROM party_contacts_immo c WHERE c.party_id = o.party_id AND c.contact_type_code IN ('phone', 'mobile')
                                             AND c.anonymized_on IS NULL AND c.valid_from <= p.as_of AND (c.valid_to IS NULL OR c.valid_to >= p.as_of)
                                           ORDER BY (c.contact_type_code = 'phone') DESC, c.is_preferred DESC NULLS LAST, c.id DESC LIMIT 1),
                                'website', (SELECT c.value FROM party_contacts_immo c WHERE c.party_id = o.party_id AND c.contact_type_code = 'website'
                                             AND c.anonymized_on IS NULL AND c.valid_from <= p.as_of AND (c.valid_to IS NULL OR c.valid_to >= p.as_of)
                                           ORDER BY c.is_preferred DESC NULLS LAST, c.id DESC LIMIT 1),
                                'tax_id', pa.tax_id, 'vat_id', pa.vat_id, 'register', pa.trade_register,
                                'iban', bk.iban, 'bic', bk.bic, 'bank_name', bk.bank_name,
                                'account_holder', COALESCE(bk.account_holder, immo_party_name(o.party_id, p.as_of))))
                              FROM owners_immo o
                              JOIN parties_immo pa ON pa.id = o.party_id
                              CROSS JOIN LATERAL immo_party_address_info(o.party_id, p.as_of) ad
                              LEFT JOIN LATERAL (SELECT x.iban, x.bic, x.bank_name, x.account_holder FROM party_bank_accounts_immo x
                                                  WHERE x.party_id = o.party_id AND x.anonymized_on IS NULL AND x.valid_from <= p.as_of AND (x.valid_to IS NULL OR x.valid_to >= p.as_of)
                                                    AND x.purpose_code IN ('rent_collection', 'general')
                                                  ORDER BY (x.purpose_code = 'rent_collection') DESC, x.id DESC LIMIT 1) bk ON true
                             WHERE o.id = p.owner_id),
                'recipient', (SELECT jsonb_strip_nulls(jsonb_build_object('party_id', p.party_id, 'name', immo_party_name(p.party_id, p.as_of),
                                'street', ad ->> 'street', 'zipcode', ad ->> 'zipcode', 'city', ad ->> 'city', 'country', ad ->> 'country',
                                'email', immo_party_email(p.party_id, p.as_of)))
                                FROM immo_party_address_info(p.party_id, p.as_of) ad WHERE p.party_id IS NOT NULL),
                'employee', (SELECT jsonb_build_object('name', e.name) FROM employee e WHERE e.login = :login2)
            ) AS d FROM p
            SQL, [':cid' => $communicationId, ':login' => $login, ':login2' => $login]));
        $d = json_decode((string)($row['d'] ?? 'null'), true);
        if (!is_array($d) || empty($d['communication'])) {
            throw new ImmoApiFailure('IMMO_NOT_FOUND', 'Schreiben nicht gefunden', ['communication_id' => $communicationId]);
        }
        return $d;
    }

    /**
     * Lädt die Druckdaten des Mieterblatts über die Datenfunktion der Abrechnung
     *
     * Nur über die Aktion getSettlementSheet (Recht und Geltungsbereich des Mitarbeiters). Fehlt sie,
     * meldet die Weiche IMMO_NOT_IMPLEMENTED (die Oberfläche zeigt dann einen Hinweis statt eines Fehlers).
     *
     * @param ApiDatabase $db
     * @param int         $settlementTenantId Abrechnung je Mieter
     * @return array Druckdaten (Form siehe README "Mieterblatt")
     * @throws ImmoApiFailure
     */
    public static function loadSettlement($db, int $settlementTenantId): array {
        $login = ImmoApi::login();
        // Das Mieterblatt kommt IMMER über die API-Aktion getSettlementSheet im Namen des angemeldeten Mitarbeiters: sie prüft Recht
        // (settlement.read) und Geltungsbereich. Direkte Aufrufe der Datenfunktion gibt es nicht; fehlt die Aktion, gibt es kein PDF.
        $row = ImmoApi::guard(fn() => $db->getOne(<<<'SQL'
            SELECT (SELECT a.function_name FROM api_functions_immo a WHERE a.active AND a.name = 'getSettlementSheet' LIMIT 1) AS api_fn,
                   (SELECT t.settlement_id FROM settlement_tenants_immo t WHERE t.id = :tid) AS settlement_id
            SQL, [':tid' => $settlementTenantId]));
        $res = null;
        if (!empty($row['api_fn']) && !empty($row['settlement_id'])) {
            $payload = json_encode(['settlement_id' => (int)$row['settlement_id'], 'settlement_tenant_id' => $settlementTenantId]);
            $r = ImmoApi::guard(fn() => $db->getOne(
                "SELECT immo_api(CAST(:fn AS text), CAST(:p AS jsonb), (SELECT e.id FROM employee e WHERE e.login = :login)) AS r",
                [':fn' => $row['api_fn'], ':p' => $payload, ':login' => $login]));
            $res = ImmoApi::unwrap($r['r'] ?? null);
        } elseif (!empty($row['api_fn'])) {
            throw new ImmoApiFailure('IMMO_NOT_FOUND', 'Mieterzeile nicht gefunden');
        }
        if (!is_array($res)) {
            throw new ImmoApiFailure('IMMO_NOT_IMPLEMENTED', 'Die Aktion getSettlementSheet ist in dieser Datenbank noch nicht vorhanden');
        }
        foreach (['sheet', 'print_data', 'data'] as $k) {
            if (isset($res[$k]) && is_array($res[$k])) return $res[$k];
        }
        return $res;
    }

    // ------------------------------------------------------------------------------------------------------------------
    // Aufbereiten
    // ------------------------------------------------------------------------------------------------------------------

    /**
     * Macht aus den Daten eines Schreibens die Druckdaten der Vorlage
     *
     * @param array $d     Ergebnis von loadLetter()
     * @param array $extra Zusätze des Aufrufers: sections, enclosures, options (nur diese Schlüssel)
     * @return array Druckdaten
     */
    public static function prepareLetter(array $d, array $extra = []): array {
        $c = $d['communication'];
        $v = is_array($d['values'] ?? null) ? $d['values'] : [];
        $s = is_array($d['sender'] ?? null) ? $d['sender'] : [];
        $r = is_array($d['recipient'] ?? null) ? $d['recipient'] : [];
        $t = is_array($d['template'] ?? null) ? $d['template'] : [];
        $base = self::setDir(self::BASE_SET);
        $pick = self::pickTemplate($base ?: __DIR__, $t['latex_template'] ?? null, $t['code'] ?? null, $c['letter_type_code'] ?? ($t['letter_type_code'] ?? null));

        $date = $v['letter_date'] ?? self::fmt($d['as_of'] ?? null, 'date');
        $sender = $s + ['name' => $v['sender_name'] ?? ''];
        if (empty($sender['name'])) $sender['name'] = (string)($c['sender_name'] ?? '');
        $rcpt = $r + ['name' => $v['tenant_names_all'] ?? ($c['recipient_summary'] ?? '')];
        if (!empty($v['tenant_names_all']) && !empty($r['name']) && $v['tenant_names_all'] !== $r['name']) $rcpt['name'] = $v['tenant_names_all'];

        $html = (string)($c['body'] ?? '');
        $html = self::stripLetterHead($html, $v);
        $closed = (bool)preg_match('/Gr(ü|ue)(ß|ss)(e|en)\b/iu', mb_substr(trim(strip_tags(preg_replace('/<[^>]+>/', ' ', $html))), -300));

        $sections = [];
        foreach ($pick['sections'] as $sec) {
            $rows = [];
            foreach (($sec['rows'] ?? []) as $row) {
                $val = $v[$row['value'] ?? ''] ?? null;
                if ($val === null || $val === '') continue;
                $rows[] = ['label' => (string)($row['label'] ?? ''), 'value' => (string)$val.(!empty($row['unit']) ? "\u{00A0}".$row['unit'] : ''), 'bold' => !empty($row['bold'])];
            }
            if ($rows) $sections[] = ['title' => (string)($sec['title'] ?? ''), 'rows' => $rows, 'note' => (string)($sec['note'] ?? '')];
        }
        foreach (($extra['sections'] ?? []) as $sec) {
            if (is_array($sec)) $sections[] = $sec;
        }
        $enclosures = [];
        $spec = $t['attachments_spec'] ?? null;
        if (is_array($spec)) {
            foreach ($spec as $a) {
                $n = is_array($a) ? ($a['name'] ?? ($a['title'] ?? ($a['label'] ?? null))) : (is_string($a) ? $a : null);
                if (is_string($n) && $n !== '') $enclosures[] = $n;
            }
        }
        foreach (($extra['enclosures'] ?? []) as $e) if (is_string($e) && $e !== '') $enclosures[] = $e;

        $subject = (string)($c['subject'] ?? '');
        $pdExtra = [];
        foreach (($extra['lists'] ?? []) as $name => $rows) $pdExtra[$name] = $rows;
        if (is_array($extra['fields'] ?? null)) $pdExtra += array_intersect_key($extra['fields'], array_flip(['open_total', 'deposit', 'notes']));
        return $pdExtra + [
            'kind'          => 'letter',
            'template_file' => $pick['file'],
            'document_type' => $pick['document_type'] ?? 'correspondence',
            'options'       => ($extra['options'] ?? []) + $pick['options'],
            'language'      => $c['language'] ?? 'de',
            'sender'        => $sender,
            'recipient'     => $rcpt,
            'meta'          => [
                'date'          => $date,
                'place'         => $v['letter_place'] ?? ($sender['city'] ?? ''),
                'our_reference' => $v['our_reference'] ?? '',
                'contact'       => $d['employee']['name'] ?? '',
                'subject'       => $subject,
                'object'        => trim(($v['property_address'] ?? '').(isset($v['unit_label']) ? ', '.$v['unit_label'] : ''), ', '),
                'closed'        => $closed ? '1' : '',
                'reviewed'      => !empty($t['is_reviewed']) ? '1' : '',
                'legal_basis'   => $t['legal_basis'] ?? '',
            ],
            'body_html'     => $html,
            'sections'      => $sections,
            'enclosures'    => $enclosures,
            'values'        => $v,
            'unresolved'    => self::unresolvedIn($subject.' '.(string)($c['body'] ?? '')),
            'title'         => $subject !== '' ? $subject : (string)($t['name'] ?? 'Schreiben'),
            'info'          => ['template_code' => $t['code'] ?? null, 'template_reviewed' => !empty($t['is_reviewed']), 'communication_id' => (int)$c['id'],
                                'owner_id' => $c['owner_id'] ?? null, 'party_id' => $r['party_id'] ?? null, 'as_of' => $d['as_of'] ?? null],
        ];
    }

    /**
     * Nicht aufgelöste Platzhalter in einem Text
     *
     * @param string $text
     * @return array Codes
     */
    public static function unresolvedIn(string $text): array {
        if (!preg_match_all('/<%((?:block:)?[a-z0-9_]+)%>/', $text, $m)) return [];
        return array_values(array_unique($m[1]));
    }

    /**
     * Entfernt führende Absätze, die nur Absender, Empfängeranschrift oder Ort/Datum wiederholen (der Briefkopf des PDF setzt sie selbst)
     *
     * @param string $html Text des Schreibens
     * @param array  $v    Platzhalterwerte
     * @return string
     */
    public static function stripLetterHead(string $html, array $v): string {
        if (!preg_match('/<p[\s>]/i', $html)) return $html;
        $norm = fn($s) => preg_replace('/[^\p{L}\p{N}]+/u', '', mb_strtolower(html_entity_decode(strip_tags(str_ireplace(['<br>', '<br/>', '<br />'], ' ', (string)$s)), ENT_QUOTES | ENT_HTML5, 'UTF-8')));
        $cands = [];
        $add = function (array $parts) use (&$cands, $norm) {
            $parts = array_filter(array_map(fn($x) => $x === null ? '' : (string)$x, $parts), fn($x) => $x !== '');
            if ($parts) $cands[] = $norm(implode(' ', $parts));
        };
        $add([$v['sender_name'] ?? null, $v['sender_address'] ?? null]);
        $add([$v['tenant_names_all'] ?? null, $v['tenant_address'] ?? null]);
        $add([$v['tenant_name'] ?? null, $v['tenant_address'] ?? null]);
        $add([$v['letter_place'] ?? null, $v['letter_date'] ?? null]);
        $cands = array_filter($cands);
        $pos = 0;
        for ($i = 0; $i < 4; $i++) {
            if (!preg_match('/^\s*<p\b[^>]*>(.*?)<\/p>/is', substr($html, $pos), $m)) break;
            if (!in_array($norm($m[1]), $cands, true)) break;
            $pos += strlen($m[0]);
        }
        return $pos > 0 ? ltrim(substr($html, $pos)) : $html;
    }

    // ------------------------------------------------------------------------------------------------------------------
    // Formatieren
    // ------------------------------------------------------------------------------------------------------------------

    /**
     * Formatiert einen Wert nach Typ; bereits deutsch formatierte Werte bleiben unverändert
     *
     * @param mixed  $v    Wert
     * @param string $type money (2 Stellen), qty (bis 4 Stellen), pct (bis 2 Stellen), date, int, text
     * @return string
     */
    public static function fmt($v, string $type = 'text'): string {
        if ($v === null || is_array($v) || is_object($v)) return '';
        if (is_bool($v)) return $v ? 'ja' : 'nein';
        $s = trim((string)$v);
        if ($s === '') return '';
        $num = is_int($v) || is_float($v) || preg_match('/^-?\d+(\.\d+)?$/', $s);
        switch ($type) {
            case 'money':
                return $num ? str_replace('-', "\u{2212}", number_format((float)$s, 2, ',', '.')) : $s;
            case 'int':
                return $num ? number_format((float)$s, 0, ',', '.') : $s;
            case 'qty':
            case 'pct':
                if (!$num) return $s;
                $max = $type === 'pct' ? 2 : 4;
                $out = rtrim(rtrim(number_format((float)$s, $max, ',', '.'), '0'), ',');
                return $out === '' || $out === '-' ? '0' : $out;
            case 'date':
                if (preg_match('/^(\d{4})-(\d{2})-(\d{2})/', $s, $m)) return $m[3].'.'.$m[2].'.'.$m[1];
                return $s;
        }
        return $s;
    }

    // ------------------------------------------------------------------------------------------------------------------
    // Datendatei für LaTeX
    // ------------------------------------------------------------------------------------------------------------------

    /**
     * Liest die Kopfkommentare einer Vorlage: Listen (%% LIST) und Zahlenfelder (%% FIELD)
     *
     * @param string $tex Inhalt der .tex-Datei
     * @return array {lists: {name: [[spalte, typ], ...]}, fields: {schluessel: typ}}
     */
    public static function templateSpec(string $tex): array {
        $lists = [];
        $fields = [];
        foreach (preg_split('/\R/', $tex) as $line) {
            if (preg_match('/^%%\s*LIST\s+([A-Za-z0-9_.]+)\s*:\s*(.+)$/', $line, $m)) {
                $cols = [];
                foreach (explode(',', $m[2]) as $c) {
                    $c = trim($c);
                    if ($c === '') continue;
                    $p = explode(':', $c, 2);
                    $cols[] = [trim($p[0]), trim($p[1] ?? 'text')];
                }
                $lists[$m[1]] = $cols;
            } elseif (preg_match('/^%%\s*FIELD\s+([A-Za-z0-9_.]+)\s*:\s*(\w+)/', $line, $m)) {
                $fields[$m[1]] = $m[2];
            }
        }
        return ['lists' => $lists, 'fields' => $fields];
    }

    /**
     * Schreibt die Druckdaten als LaTeX-Makrodefinitionen (immo_data.tex)
     *
     * Skalare werden maskiert (Schlüssel mit Endung _tex sind bereits fertiges LaTeX aus ImmoLatex::htmlToTex), verschachtelte
     * Objekte bekommen Punkt-Schlüssel (sender.name), Listen von Objekten werden nach den Kopfkommentaren der Vorlage ausgegeben.
     *
     * @param array $pd   Druckdaten
     * @param array $spec Ergebnis von templateSpec()
     * @return string Inhalt der Datei
     */
    public static function texData(array $pd, array $spec): string {
        $out = "% erzeugt von ImmoPrint; alle Werte sind maskiert\n";
        $walk = function ($val, string $path) use (&$walk, &$out, $spec) {
            if (is_array($val)) {
                $isList = array_is_list($val);
                if ($isList && $val && is_array($val[0] ?? null) && !array_is_list($val[0])) {
                    $cols = $spec['lists'][$path] ?? null;
                    $out .= ImmoLatex::def('count.'.$path, (string)count($val));
                    if ($cols === null) return;
                    $body = '';
                    foreach ($val as $row) {
                        if (!is_array($row)) continue;
                        $body .= '\\immorow';
                        foreach ($cols as [$name, $type]) {
                            $cell = $row[$name] ?? '';
                            $body .= '{'.ImmoLatex::escape(self::fmt($cell, $type === 'tex' ? 'text' : $type), false).'}';
                        }
                        $body .= "\n";
                    }
                    $out .= '\\expandafter\\gdef\\csname immolist@'.ImmoLatex::key($path).'\\endcsname{'."\n".$body."}\n";
                    return;
                }
                if ($isList) {
                    $items = array_filter(array_map(fn($x) => is_scalar($x) ? (string)$x : '', $val), fn($x) => $x !== '');
                    $out .= ImmoLatex::def($path, ImmoLatex::escape(implode("\n", $items), true));
                    $out .= ImmoLatex::def('count.'.$path, (string)count($items));
                    return;
                }
                foreach ($val as $k => $x) {
                    $kk = ImmoLatex::key((string)$k);
                    if ($kk === '') continue;
                    $walk($x, $path === '' ? $kk : $path.'.'.$kk);
                }
                return;
            }
            if ($val === null || $val === false || $path === '') return;
            if ($val === true) { $out .= ImmoLatex::def($path, '1'); return; }
            // Fertiges LaTeX gibt es nur aus den beiden Quellen, die render() selbst erzeugt (htmlToTex, sectionsTex). Ein Schlüssel
            // mit Endung _tex tief in den Daten (Absender, Empfänger, Listenzeilen) wird wie jeder Text maskiert.
            if ($path === 'body_tex' || $path === 'sections_tex') {
                $out .= ImmoLatex::def($path, (string)$val);
                return;
            }
            $type = $spec['fields'][$path] ?? 'text';
            $out .= ImmoLatex::def($path, ImmoLatex::escape(self::fmt($val, $type), true));
        };
        foreach ($pd as $k => $x) {
            if (in_array($k, ['values', 'body_html', 'info'], true)) continue;
            $walk($x, ImmoLatex::key((string)$k));
        }
        // Platzhalterwerte getrennt, mit Vorsilbe v.
        foreach (($pd['values'] ?? []) as $k => $x) {
            if (is_scalar($x)) $out .= ImmoLatex::def('v.'.ImmoLatex::key((string)$k), ImmoLatex::escape((string)$x, true));
        }
        return $out;
    }

    // ------------------------------------------------------------------------------------------------------------------
    // Erzeugen
    // ------------------------------------------------------------------------------------------------------------------

    /**
     * Setzt Druckdaten in die Vorlage und übersetzt zum PDF
     *
     * @param array $pd Druckdaten (aus prepareLetter() oder der Datenfunktion des Mieterblatts); Pflicht: template_file
     * @return array {pdf, pages, template_file, sha256, filename, set}
     * @throws ImmoApiFailure
     */
    public static function render(array $pd): array {
        $setName = (string)($pd['sender']['letterhead_ref'] ?? '');
        $baseDir = self::setDir(self::BASE_SET);
        if ($baseDir === null) {
            throw new ImmoApiFailure('IMMO_PRINT_TEMPLATE_MISSING', 'Der Vorlagensatz für die Immoabrechnung ist nicht installiert (templates/immo)');
        }
        $ownDir = ($setName !== '' && $setName !== self::BASE_SET) ? self::setDir($setName) : null;
        $file = basename((string)($pd['template_file'] ?? self::DEFAULT_TEMPLATE));
        if (!preg_match('/^[A-Za-z0-9_-]+\.tex$/', $file)) $file = self::DEFAULT_TEMPLATE;
        $dir = ($ownDir !== null && is_file($ownDir.'/'.$file)) ? $ownDir : $baseDir;
        if (!is_file($dir.'/'.$file)) {
            throw new ImmoApiFailure('IMMO_PRINT_TEMPLATE_MISSING', 'Die Druckvorlage fehlt im Vorlagensatz', ['template_file' => $file]);
        }
        $tex = (string)file_get_contents($dir.'/'.$file);
        $spec = self::templateSpec($tex);

        $pd['body_tex'] = ImmoLatex::htmlToTex((string)($pd['body_html'] ?? ''));
        $pd['sections_tex'] = self::sectionsTex(is_array($pd['sections'] ?? null) ? $pd['sections'] : []);
        if (is_array($pd['options'] ?? null)) $pd['opt'] = $pd['options'];
        unset($pd['options']);
        if (empty($pd['body_tex']) && !empty($pd['body_text'])) $pd['body_tex'] = ImmoLatex::escape($pd['body_text'], true);
        $files = [];
        // Logo und Briefkopf: logo.png/jpg/pdf im Satz des Eigentümers, sonst im Grundsatz
        $files['immo_logo.flag'] = '';
        foreach (array_filter([$ownDir, $baseDir]) as $ld) {
            foreach (['logo.pdf', 'logo.png', 'logo.jpg', 'logo.jpeg'] as $lf) {
                if (is_file($ld.'/'.$lf)) {
                    $ext = pathinfo($lf, PATHINFO_EXTENSION);
                    $files['immo_logo.'.$ext] = (string)file_get_contents($ld.'/'.$lf);
                    $pd['has_logo'] = $ext;
                    break 2;
                }
            }
        }
        unset($files['immo_logo.flag']);
        if (!empty($pd['sender']['qr_png_base64'])) {
            $png = base64_decode((string)$pd['sender']['qr_png_base64'], true);
            if ($png !== false && strncmp($png, "\x89PNG", 4) === 0) { $files['immo_qr.png'] = $png; $pd['has_qr'] = '1'; }
        }
        $files['immo_data.tex'] = self::texData($pd, $spec);
        $texDirs = $dir === $baseDir ? $baseDir : $ownDir;
        $res = ImmoLatex::compile($texDirs, $file, $files, $baseDir);
        $title = (string)($pd['title'] ?? 'Dokument');
        $fn = preg_replace('/[^\p{L}\p{N}._-]+/u', '_', $title) ?? 'Dokument';
        $fn = trim(mb_substr($fn, 0, 80), '_.-');
        return [
            'pdf'           => $res['pdf'],
            'pages'         => $res['pages'],
            'template_file' => $file,
            'sha256'        => hash('sha256', $res['pdf']),
            'filename'      => ($fn !== '' ? $fn : 'Dokument').'.pdf',
            'set'           => basename($dir),
        ];
    }

    /**
     * Setzt Zusatzabschnitte (Berechnungen, Tabellen) zu fertigem, maskiertem LaTeX
     *
     * Abschnitt: {title, note, rows:[{label, value, bold}]} oder {title, note, table:{columns:[{label, align:l|r}], rows:[[Zelle,...]]}}
     *
     * @param array $sections
     * @return string
     */
    public static function sectionsTex(array $sections): string {
        $out = '';
        foreach ($sections as $sec) {
            if (!is_array($sec)) continue;
            $title = '{'.ImmoLatex::escape($sec['title'] ?? '', false).'}';
            $note = '{'.ImmoLatex::escape($sec['note'] ?? '', true).'}';
            if (isset($sec['table']['columns'], $sec['table']['rows']) && is_array($sec['table']['columns']) && $sec['table']['columns']) {
                $cols = array_slice(array_values($sec['table']['columns']), 0, 8);
                $spec = '@{}';
                $head = [];
                foreach ($cols as $i => $c) {
                    $al = (is_array($c) ? ($c['align'] ?? 'l') : 'l') === 'r' ? 'r' : ($i === 0 ? 'X' : 'l');
                    $spec .= $al;
                    $head[] = '\\textbf{'.ImmoLatex::escape(is_array($c) ? ($c['label'] ?? '') : $c, false).'}';
                }
                $spec .= '@{}';
                $rows = '';
                foreach (array_slice($sec['table']['rows'], 0, 500) as $row) {
                    if (!is_array($row)) continue;
                    $cells = [];
                    foreach (array_slice(array_values($row), 0, count($cols)) as $cell) $cells[] = ImmoLatex::escape(is_scalar($cell) ? (string)$cell : '', false);
                    $rows .= implode(' & ', $cells)."\\\\\n";
                }
                $out .= '\\immosectable'.$title.'{'.$spec.'}{'.implode(' & ', $head).'}{'.$rows.'}'.$note."\n";
                continue;
            }
            $rows = '';
            foreach (($sec['rows'] ?? []) as $row) {
                if (!is_array($row)) continue;
                $rows .= '\\immosecrow{'.ImmoLatex::escape($row['label'] ?? '', false).'}{'.ImmoLatex::escape($row['value'] ?? '', false).'}{'.(!empty($row['bold']) ? 'b' : '').'}';
            }
            if ($rows !== '') $out .= '\\immosection'.$title.'{'.$rows.'}'.$note."\n";
        }
        return $out;
    }

    /**
     * Beispieldaten eines Vorlagensatzes (beispiele/<name>.json) für Vorschau und Prüfung
     *
     * @param string $name Name ohne Endung (nur [A-Za-z0-9_-])
     * @return array|null
     */
    public static function sample(string $name): ?array {
        $dir = self::setDir(self::BASE_SET);
        if ($dir === null || !preg_match('/^[A-Za-z0-9_-]{1,60}$/', $name)) return null;
        $f = $dir.'/beispiele/'.$name.'.json';
        if (!is_file($f)) return null;
        $j = json_decode((string)file_get_contents($f), true);
        return is_array($j) ? $j : null;
    }

    // ------------------------------------------------------------------------------------------------------------------
    // Ablegen
    // ------------------------------------------------------------------------------------------------------------------

    /**
     * Legt das PDF als Dokument ab: Datei im Datenverzeichnis, Dokumentzeile über die Dokumentenschicht, Verknüpfung mit dem Schreiben
     *
     * Eine einzige Abfrage: Dokument anlegen (mit Rechtsprüfung der Erlaubnisliste), Verknüpfung mit dem Schreiben und
     * Eintragung als Dokument des Schreibens (solange es Entwurf ist).
     *
     * @param ApiDatabase $db
     * @param array       $r   Ergebnis von render()
     * @param array       $pd  Druckdaten (document_type, info, title)
     * @return array {document_id, duplicate, stored_path, original_name, file_size}
     * @throws ImmoApiFailure
     */
    public static function store($db, array $r, array $pd): array {
        require_once __DIR__.'/../customer_vendor/filemanager.php';
        $login = ImmoApi::login();
        $info = $pd['info'] ?? [];
        $dbname = (string)($db->getOne("SELECT current_database() AS n")['n'] ?? '');
        $dir = fmDataDirForDb($dbname).'/immo/documents/'.date('Y').'/'.date('m');
        fmMkdir($dir);
        if (!is_dir($dir) || !is_writable($dir)) {
            throw new ImmoApiFailure('IMMO_STORAGE_NOT_WRITABLE', 'Das Ablageverzeichnis ist nicht beschreibbar');
        }
        $file = bin2hex(random_bytes(16)).'.pdf';
        $path = $dir.'/'.$file;
        if (file_put_contents($path, $r['pdf']) === false) {
            throw new ImmoApiFailure('IMMO_STORAGE_NOT_WRITABLE', 'Die Datei konnte nicht abgelegt werden');
        }
        @chmod($path, 0660);
        $cfg = fmGetDirConfig();
        if ($cfg['group'] !== '') @chgrp($path, $cfg['group']);

        $cid = $info['communication_id'] ?? null;
        $payload = [
            'document_type_code' => $pd['document_type'] ?? 'correspondence',
            'title'              => (string)($pd['title'] ?? $r['filename']),
            'original_name'      => $r['filename'],
            'mime_type'          => 'application/pdf',
            'file_size'          => strlen($r['pdf']),
            'file_hash'          => $r['sha256'],
            'stored_path'        => 'immo/documents/'.date('Y').'/'.date('m').'/'.$file,
            'source_code'        => 'generated',
            'format_code'        => null,
            'language'           => $pd['language'] ?? 'de',
            'doc_date'           => $info['as_of'] ?? date('Y-m-d'),
            'owner_id'           => $info['owner_id'] ?? null,
            'main_entity_type'   => $cid ? 'communication' : ($info['entity_type'] ?? null),
            'main_entity_id'     => $cid ?: ($info['entity_id'] ?? null),
        ];
        $payload = array_filter($payload, fn($x) => $x !== null);
        $pages = (int)($r['pages'] ?? 0);
        try {
            if ($cid) {
                $row = ImmoApi::guard(fn() => $db->getOne(<<<'SQL'
                    WITH reg AS (
                        SELECT immo_api('immo_api_immo_documents_upload', CAST(:payload AS jsonb), (SELECT e.id FROM employee e WHERE e.login = :login)) AS r
                    ), doc AS (
                        SELECT COALESCE((reg.r ->> 'document_id')::integer, (reg.r ->> 'duplicate_of')::integer) AS id FROM reg
                    ), lnk AS (
                        INSERT INTO communication_documents_immo (communication_id, document_id, role_code)
                        SELECT CAST(:cid AS bigint), doc.id, 'correspondence' FROM doc WHERE doc.id IS NOT NULL
                        ON CONFLICT DO NOTHING RETURNING 1
                    ), upd AS (
                        UPDATE communications_immo c SET document_id = doc.id FROM doc
                         WHERE c.id = CAST(:cid2 AS bigint) AND c.status_code = 'draft' AND doc.id IS NOT NULL RETURNING 1
                    ), pg AS (
                        UPDATE documents_immo d SET page_count = CAST(:pages AS integer) FROM doc
                         WHERE d.id = doc.id AND d.page_count IS NULL AND CAST(:pages2 AS integer) > 0 RETURNING 1
                    )
                    SELECT reg.r AS r, (SELECT count(*) FROM lnk) AS linked, (SELECT count(*) FROM upd) AS attached, (SELECT count(*) FROM pg) AS paged FROM reg
                    SQL, [':payload' => ImmoApi::payloadJson($payload), ':login' => $login, ':cid' => $cid, ':cid2' => $cid, ':pages' => $pages, ':pages2' => $pages]));
                $res = ImmoApi::unwrap($row['r'] ?? null);
            } else {
                $res = ImmoApi::call($db, 'immoDocumentsUpload', ImmoApi::payloadJson($payload));
            }
        } catch (\Throwable $e) {
            @unlink($path);
            throw $e;
        }
        if (!empty($res['duplicate'])) @unlink($path);
        return [
            'document_id'   => (int)($res['document_id'] ?? ($res['duplicate_of'] ?? 0)),
            'duplicate'     => !empty($res['duplicate']),
            'stored_path'   => $payload['stored_path'],
            'original_name' => $r['filename'],
            'file_size'     => strlen($r['pdf']),
        ];
    }

    /**
     * Standardantwort eines Druckaufrufs (ohne Dateiinhalt)
     *
     * @param array      $r      Ergebnis von render()
     * @param array      $pd     Druckdaten
     * @param array|null $stored Ergebnis von store() oder null (Vorschau)
     * @param bool       $withPdf PDF als base64 beilegen
     * @return array
     */
    public static function answer(array $r, array $pd, ?array $stored, bool $withPdf): array {
        $out = [
            'pages'             => $r['pages'],
            'filename'          => $r['filename'],
            'template_file'     => $r['template_file'],
            'template_set'      => $r['set'],
            'template_reviewed' => !empty($pd['info']['template_reviewed']),
            'unresolved'        => $pd['unresolved'] ?? [],
            'file_size'         => strlen($r['pdf']),
            'sha256'            => $r['sha256'],
            'stored'            => $stored !== null,
        ];
        if ($stored !== null) $out += ['document_id' => $stored['document_id'], 'duplicate' => $stored['duplicate']];
        if ($withPdf) $out['pdf_base64'] = base64_encode($r['pdf']);
        return $out;
    }

    /**
     * Hängt die Mieterabrechnung hinter das Anschreiben (ein PDF für den Versand: Anschreiben plus Abrechnung)
     *
     * Die Abrechnung wird wie bei der Vorschau über getSettlementSheet im Namen des Mitarbeiters geholt (Recht und Geltungsbereich),
     * gesetzt und mit pdfunite hinter das Anschreiben gefügt. PHP fügt nur Dateien zusammen, Inhalte kommen aus der Datenbank.
     *
     * @param ApiDatabase $db
     * @param array       $r                  Ergebnis von render() des Anschreibens
     * @param int         $settlementTenantId Abrechnung je Mieter
     * @return array      wie render(), mit zusammengefügtem pdf, pages und sha256
     * @throws ImmoApiFailure
     */
    public static function appendSettlement($db, array $r, int $settlementTenantId): array {
        $pd = self::loadSettlement($db, $settlementTenantId);
        $pd['template_file'] = $pd['template_file'] ?? 'immo_abrechnung.tex';
        $pd['title'] = $pd['title'] ?? 'Nebenkostenabrechnung';
        $r2 = self::render($pd);
        $tmp = sys_get_temp_dir().'/immo-merge-'.bin2hex(random_bytes(8));
        if (!@mkdir($tmp, 0700)) throw new ImmoApiFailure('IMMO_PRINT_FAILED', 'Das Zusammenfügen der PDFs ist fehlgeschlagen');
        try {
            file_put_contents($tmp.'/a.pdf', $r['pdf']);
            file_put_contents($tmp.'/b.pdf', $r2['pdf']);
            $out = []; $rc = 1;
            $lauf = Platform::run([Platform::bin('pdfunite') ?: 'pdfunite', $tmp.'/a.pdf', $tmp.'/b.pdf', $tmp.'/c.pdf']);
            $out = $lauf['lines'];
            $rc = $lauf['code'];
            if ($rc !== 0 || !is_file($tmp.'/c.pdf')) throw new ImmoApiFailure('IMMO_PRINT_FAILED', 'Das Zusammenfügen von Anschreiben und Abrechnung ist fehlgeschlagen (pdfunite)');
            $r['pdf'] = (string)file_get_contents($tmp.'/c.pdf');
        } finally {
            foreach (['a.pdf', 'b.pdf', 'c.pdf'] as $f) @unlink($tmp.'/'.$f);
            @rmdir($tmp);
        }
        $r['pages'] = (int)($r['pages'] ?? 0) + (int)($r2['pages'] ?? 0);
        $r['sha256'] = hash('sha256', $r['pdf']);
        return $r;
    }

    /** Grösse und Form des Zusatzparameters extra prüfen und auf erlaubte Schlüssel beschränken */
    public static function cleanExtra($extra): array {
        if ($extra === null || $extra === [] || $extra === '') return [];
        if (!is_array($extra)) throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'extra muss ein Objekt sein');
        if (strlen((string)json_encode($extra)) > self::EXTRA_MAX_CHARS) throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'extra ist zu gross');
        $out = [];
        foreach (['sections', 'enclosures'] as $k) if (isset($extra[$k]) && is_array($extra[$k])) $out[$k] = $extra[$k];
        if (isset($extra['lists']) && is_array($extra['lists'])) {
            foreach ($extra['lists'] as $name => $rows) {
                if (is_array($rows) && preg_match('/^[a-z][a-z0-9_]{0,40}$/', (string)$name) && count($rows) <= 1000) $out['lists'][$name] = $rows;
            }
        }
        if (isset($extra['fields']) && is_array($extra['fields'])) $out['fields'] = $extra['fields'];
        if (isset($extra['options']) && is_array($extra['options'])) {
            foreach ($extra['options'] as $k => $x) if (is_scalar($x) && preg_match('/^[A-Za-z0-9_]{1,40}$/', (string)$k)) $out['options'][$k] = (string)$x;
        }
        return $out;
    }

    /** Liest einen booleschen Aufrufparameter */
    public static function flag($v, bool $default): bool {
        if ($v === null) return $default;
        return in_array($v, [true, 1, '1', 'true', 'ja'], true);
    }
}

/**
 * Erzeugt das PDF eines Schreibens und legt es als Dokument ab (verknüpft mit Schreiben, Empfänger und Vertrag über die Dokumentenschicht)
 *
 * Eine Abfrage lädt Schreiben, Absender (Eigentümer samt Bankverbindung), Empfänger und Platzhalterwerte; die Rechte
 * prüft die Datenbank (Lesen des Schreibens, Dokumente schreiben). Nicht aufgelöste Platzhalter verhindern die Ablage
 * (IMMO_PRINT_PLACEHOLDER_UNRESOLVED); mit store=false entsteht nur die Vorschau. Das Schreiben bekommt das PDF als Dokument,
 * solange es Entwurf ist; der Versand verwendet genau dieses Dokument.
 *
 * @param int  $data['communication_id'] Schreiben
 * @param bool $data['store'] true (Standard): ablegen; false: nur Vorschau mit pdf_base64
 * @param int  $data['append_settlement_tenant_id'] Mieterabrechnung, die hinter das Anschreiben gefügt wird (ein PDF für den Versand)
 * @param array $data['extra'] Zusätze: sections [{title, rows:[{label, value}]}], enclosures [Text], options {schluessel: wert}
 * @testdata {"communication_id": 1, "store": false}
 */
function immoPrintLetter($data) {
    try {
        $id = filter_var($data['communication_id'] ?? null, FILTER_VALIDATE_INT);
        if ($id === false || $id <= 0) throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'communication_id fehlt oder ist ungültig');
        $store = ImmoPrint::flag($data['store'] ?? null, true);
        $extra = ImmoPrint::cleanExtra($data['extra'] ?? null);
        $db = ImmoApi::db();
        $d = ImmoPrint::loadLetter($db, $id);
        $pd = ImmoPrint::prepareLetter($d, $extra);
        if ($store && $pd['unresolved']) {
            throw new ImmoApiFailure('IMMO_PRINT_PLACEHOLDER_UNRESOLVED', 'Das Schreiben enthält noch nicht aufgelöste Platzhalter', ['unresolved' => $pd['unresolved']]);
        }
        $r = ImmoPrint::render($pd);
        $append = filter_var($data['append_settlement_tenant_id'] ?? null, FILTER_VALIDATE_INT);
        if ($append !== false && $append !== null && $append > 0) $r = ImmoPrint::appendSettlement($db, $r, $append);
        $stored = $store ? ImmoPrint::store($db, $r, $pd) : null;
        resultInfo(true, '', ['results' => ImmoPrint::answer($r, $pd, $stored, !$store) + ['communication_id' => $id]]);
    } catch (ImmoApiFailure $f) {
        ImmoApi::fail($f);
    }
}

/**
 * Erzeugt ein PDF zu einem Vorgang der Immoabrechnung (generisch): Schreiben, Mieterblatt der Abrechnung, Protokolle
 *
 * kind letter: id = Schreiben (wie immoPrintLetter). kind settlement: id = Abrechnung je Mieter (settlement_tenant_id); die Daten
 * kommen aus der Datenfunktion der Abrechnung, die Vorlage heisst immo_abrechnung.tex. Weitere Arten (handover, registration,
 * deposit) nehmen die Daten aus extra.data, bis ihre Datenfunktionen vorhanden sind. Mit store=true wird das PDF zum Dokument der
 * Sache (main_entity settlement_tenant bzw. entity_type/entity_id aus extra.entity).
 *
 * @param string $data['kind'] letter | settlement | handover | registration | deposit
 * @param int    $data['id'] Schlüssel der Sache
 * @param bool   $data['store'] true: ablegen (Standard), false: Vorschau mit pdf_base64
 * @param array  $data['extra'] Zusätze wie bei immoPrintLetter; für handover/registration/deposit: data (Druckdaten), entity {entity_type, entity_id, owner_id}
 * @testdata {"kind": "settlement", "id": 1, "store": false}
 */
function immoPrint($data) {
    try {
        $kind = (string)($data['kind'] ?? '');
        if (!in_array($kind, ['letter', 'settlement', 'handover', 'registration', 'deposit'], true)) {
            throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'kind ist ungültig');
        }
        if ($kind === 'letter') {
            immoPrintLetter(['communication_id' => $data['id'] ?? null, 'store' => $data['store'] ?? null, 'extra' => $data['extra'] ?? null, 'append_settlement_tenant_id' => $data['append_settlement_tenant_id'] ?? null]);
            return;
        }
        $id = filter_var($data['id'] ?? null, FILTER_VALIDATE_INT);
        if ($id === false || $id <= 0) throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'id fehlt oder ist ungültig');
        $store = ImmoPrint::flag($data['store'] ?? null, true);
        $extra = is_array($data['extra'] ?? null) ? $data['extra'] : [];
        $db = ImmoApi::db();
        if ($kind === 'settlement') {
            $pd = ImmoPrint::loadSettlement($db, $id);
            $pd['kind'] = 'settlement';
            $pd['template_file'] = $pd['template_file'] ?? 'immo_abrechnung.tex';
            $pd['document_type'] = 'operating_cost_statement';
            $pd['info'] = ($pd['info'] ?? []) + ['entity_type' => 'settlement_tenant', 'entity_id' => $id, 'as_of' => $pd['settlement']['period_to'] ?? null];
        } else {
            $files = ['handover' => ['immo_uebergabe.tex', 'handover_protocol', 'handover'], 'registration' => ['immo_wohnungsgeber.tex', 'registration_confirmation', 'contract'],
                      'deposit' => ['immo_kaution.tex', 'deposit_statement', 'deposit']];
            $pd = is_array($extra['data'] ?? null) ? $extra['data'] : null;
            if ($pd === null) {
                throw new ImmoApiFailure('IMMO_NOT_IMPLEMENTED', 'Die Datenfunktion für dieses Dokument ist noch nicht vorhanden; Daten über extra.data übergeben');
            }
            if (strlen((string)json_encode($pd)) > ImmoPrint::EXTRA_MAX_CHARS) throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'extra.data ist zu gross');
            [$tf, $dt, $et] = $files[$kind];
            $ent = is_array($extra['entity'] ?? null) ? $extra['entity'] : [];
            $pd['kind'] = $kind;
            $pd['template_file'] = $tf;
            $pd['document_type'] = $dt;
            $pd['info'] = ['entity_type' => preg_match('/^[a-z_]{1,40}$/', (string)($ent['entity_type'] ?? '')) ? $ent['entity_type'] : $et,
                           'entity_id' => isset($ent['entity_id']) ? (int)$ent['entity_id'] : $id, 'owner_id' => isset($ent['owner_id']) ? (int)$ent['owner_id'] : null, 'as_of' => date('Y-m-d')];
        }
        $pd['title'] = $pd['title'] ?? ($kind === 'settlement' ? 'Nebenkostenabrechnung' : $kind);
        $r = ImmoPrint::render($pd);
        $stored = $store ? ImmoPrint::store($db, $r, $pd) : null;
        resultInfo(true, '', ['results' => ImmoPrint::answer($r, $pd, $stored, !$store) + ['kind' => $kind, 'id' => $id]]);
    } catch (ImmoApiFailure $f) {
        ImmoApi::fail($f);
    }
}

/**
 * Vorschau: PDF ohne Ablage, für die Oberfläche (Schreiben, Mieterblatt oder Beispiel einer Vorlage)
 *
 * Mit communication_id oder settlement_tenant_id aus der Datenbank; mit sample=<name> ein neutrales Beispiel des Vorlagensatzes
 * (beispiele/<name>.json), um Vorlagen zu prüfen. Ergebnis als JSON mit pdf_base64 oder, mit as=pdf, als PDF-Datei (inline).
 *
 * @param int    $data['communication_id'] Schreiben (optional)
 * @param int    $data['settlement_tenant_id'] Abrechnung je Mieter (optional)
 * @param string $data['sample'] Name eines Beispiels (optional), zum Beispiel "abrechnung"
 * @param string $data['as'] json (Standard) oder pdf
 * @testdata {"sample": "brief", "as": "json"}
 */
function immoPrintPreview($data) {
    try {
        $as = ($data['as'] ?? 'json') === 'pdf' ? 'pdf' : 'json';
        $db = ImmoApi::db();
        ImmoApi::login();
        if (!empty($data['communication_id'])) {
            $id = filter_var($data['communication_id'], FILTER_VALIDATE_INT);
            if ($id === false || $id <= 0) throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'communication_id ist ungültig');
            $pd = ImmoPrint::prepareLetter(ImmoPrint::loadLetter($db, $id), ImmoPrint::cleanExtra($data['extra'] ?? null));
        } elseif (!empty($data['settlement_tenant_id'])) {
            $id = filter_var($data['settlement_tenant_id'], FILTER_VALIDATE_INT);
            if ($id === false || $id <= 0) throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'settlement_tenant_id ist ungültig');
            $pd = ImmoPrint::loadSettlement($db, $id);
            $pd['template_file'] = $pd['template_file'] ?? 'immo_abrechnung.tex';
            $pd['title'] = $pd['title'] ?? 'Nebenkostenabrechnung';
        } elseif (!empty($data['sample'])) {
            $pd = ImmoPrint::sample((string)$data['sample']);
            if ($pd === null) throw new ImmoApiFailure('IMMO_NOT_FOUND', 'Es gibt kein Beispiel mit diesem Namen');
        } else {
            throw new ImmoApiFailure('IMMO_BAD_REQUEST', 'communication_id, settlement_tenant_id oder sample angeben');
        }
        $r = ImmoPrint::render($pd);
        if ($as === 'pdf') {
            while (ob_get_level() > 0) ob_end_clean();
            header('Content-Type: application/pdf');
            header('Content-Disposition: inline; filename="vorschau.pdf"');
            header('Content-Length: '.strlen($r['pdf']));
            header('X-Content-Type-Options: nosniff');
            header('Cache-Control: private, no-store');
            echo $r['pdf'];
            return;
        }
        resultInfo(true, '', ['results' => ImmoPrint::answer($r, $pd, null, true)]);
    } catch (ImmoApiFailure $f) {
        ImmoApi::fail($f);
    }
}

/**
 * Prüft, ob der Server PDFs für die Immoabrechnung erzeugen kann (LaTeX und alle nötigen Pakete)
 *
 * Meldet fehlende Pakete mit dem Befehl zum Nachinstallieren, damit der Hausverwalter oder sein Administrator nicht raten muss.
 *
 * @testdata {}
 */
function immoPrintCheck($data) {
    try {
        ImmoApi::db();
        ImmoApi::login();
        $c = ImmoLatex::check();
        $c['template_set'] = ImmoPrint::setDir(ImmoPrint::BASE_SET) !== null;
        $c['dispatch_mode'] = class_exists('ImmoDispatch', false) ? ImmoDispatch::mode(DbhCompany::begin())['mode'] : null;
        resultInfo(true, '', ['results' => $c]);
    } catch (ImmoApiFailure $f) {
        ImmoApi::fail($f);
    }
}
