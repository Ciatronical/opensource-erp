<?php
// opensource-erp/backend/api/oserp_config/buchungsgruppen.php

/**
 * Speichert eine Buchungsgruppe samt ihren Konten je Steuerzone
 *
 * Die Tabellen stammen von kivitendo: Bestandskonto sowie Erlös- und Aufwandskonto
 * je Steuerzone sind dort Pflicht. Geprüft wird deshalb vor dem Schreiben, und
 * geschrieben wird in einer Transaktion – sonst stünde die Gruppe nach einem
 * Fehler ohne Konten da (die alten Zeilen wären schon gelöscht).
 *
 * @param array $data ['data' => Buchungsgruppe mit taxzone_charts]
 */
function saveBuchungsgruppe($data) {
    $db = DbhCompany::begin();
    $bg = $data['data'] ?? [];

    $id = !empty($bg['id']) ? intval($bg['id']) : null;
    $description = trim((string)($bg['description'] ?? ''));
    $inventory = !empty($bg['inventory_accno_id']) ? intval($bg['inventory_accno_id']) : null;

    if ($description === '') {
        resultInfo(false, 'BUCHUNGSGRUPPE_DESCRIPTION_REQUIRED', 'Beschreibung fehlt');
        return;
    }
    if (!$inventory) {
        resultInfo(false, 'BUCHUNGSGRUPPE_INVENTORY_REQUIRED', 'Bestandskonto fehlt');
        return;
    }

    // Je Steuerzone beide Konten oder keines; mindestens eine Zone muss Konten haben
    $charts = [];
    foreach ($bg['taxzone_charts'] ?? [] as $tc) {
        $income = !empty($tc['income_accno_id']) ? intval($tc['income_accno_id']) : null;
        $expense = !empty($tc['expense_accno_id']) ? intval($tc['expense_accno_id']) : null;
        if (!$income && !$expense) continue;
        if (!$income || !$expense || empty($tc['taxzone_id'])) {
            resultInfo(false, 'BUCHUNGSGRUPPE_ACCOUNTS_INCOMPLETE', 'Erlös- und Aufwandskonto gehören zusammen');
            return;
        }
        $charts[intval($tc['taxzone_id'])] = ['income' => $income, 'expense' => $expense];
    }
    if (!$charts) {
        resultInfo(false, 'BUCHUNGSGRUPPE_ACCOUNTS_REQUIRED', 'Keine Steuerzone hat Konten');
        return;
    }

    $db->beginTransaction();
    try {
        if ($id) {
            $result = $db->getOne(<<<SQL
                UPDATE buchungsgruppen
                SET description = :description, inventory_accno_id = :inventory_accno_id, obsolete = :obsolete
                WHERE id = :id
                RETURNING id
            SQL, [
                'id' => $id,
                'description' => $description,
                'inventory_accno_id' => $inventory,
                'obsolete' => $bg['obsolete'] ?? false
            ]);
            if (!$result) {
                $db->rollBack();
                resultInfo(false, 'DATA_NOT_FOUND', 'Buchungsgruppe nicht gefunden');
                return;
            }
        } else {
            // Neue Gruppe: Nummer vergibt die Datenbank, einsortiert wird am Ende
            $result = $db->getOne(<<<SQL
                INSERT INTO buchungsgruppen (description, inventory_accno_id, obsolete, sortkey)
                VALUES (:description, :inventory_accno_id, false, (SELECT COALESCE(MAX(sortkey), 0) + 1 FROM buchungsgruppen))
                RETURNING id
            SQL, [
                'description' => $description,
                'inventory_accno_id' => $inventory
            ]);
            $id = $result['id'];
        }

        $db->execute("DELETE FROM taxzone_charts WHERE buchungsgruppen_id = :id", ['id' => $id]);
        foreach ($charts as $taxzoneId => $accounts) {
            $db->execute(<<<SQL
                INSERT INTO taxzone_charts (taxzone_id, buchungsgruppen_id, income_accno_id, expense_accno_id)
                VALUES (:taxzone_id, :buchungsgruppen_id, :income_accno_id, :expense_accno_id)
            SQL, [
                'taxzone_id' => $taxzoneId,
                'buchungsgruppen_id' => $id,
                'income_accno_id' => $accounts['income'],
                'expense_accno_id' => $accounts['expense']
            ]);
        }
        $db->commit();
    } catch (Throwable $e) {
        $db->rollBack();
        throw $e;
    }

    resultInfo(true, 'Gespeichert', ['id' => $id]);
}

function deleteBuchungsgruppe($data) {
    $db = DbhCompany::begin();

    // Prüfe ob verwendet
    $result = $db->getOne("SELECT EXISTS(SELECT 1 FROM parts WHERE buchungsgruppen_id = :id) as used", ['id' => $data['id']]);

    if ($result['used'] === 't' || $result['used'] === true) {
        resultInfo(false, 'IN_USE', 'Wird verwendet');
        return;
    }

    $db->execute("DELETE FROM taxzone_charts WHERE buchungsgruppen_id = :id", ['id' => $data['id']]);
    $db->execute("DELETE FROM buchungsgruppen WHERE id = :id", ['id' => $data['id']]);

    resultInfo(true, 'Gelöscht');
}

function reorderBuchungsgruppen($data) {
    $db = DbhCompany::begin();

    $buchungsgruppeIds = $data['bg_id'] ?? [];

    // Setze sortkey basierend auf Array-Position
    foreach ($buchungsgruppeIds as $index => $id) {
        $db->execute(
            "UPDATE buchungsgruppen SET sortkey = :sortkey WHERE id = :id",
            ['sortkey' => $index, 'id' => $id]
        );
    }

    resultInfo(true, 'Reihenfolge gespeichert');
}
