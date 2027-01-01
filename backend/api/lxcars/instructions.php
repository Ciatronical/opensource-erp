<?php
// backend/api/lxcars/instructions.php

/**
 * Generiert die nächste Anweisungsnummer (atomar)
 * Liest optionalen Prefix aus defaults_oserp key 'instructionprefix'
 *
 * @param object $db Database handle
 * @return string Formatierte Anweisungsnummer (z.B. "AW-5" oder "5")
 */
function _getNextInstructionNumber($db) {
    // Zähler atomar erhöhen und dabei Nummern überspringen, die es schon als
    // Artikel (parts.partnumber) oder Anweisung gibt — Anweisungs- und
    // Artikelnummern sollen nie zusammenfallen, sonst findet „5107“ in der
    // Anweisungs- und in der Positionssuche dasselbe (Migrationserbe, siehe
    // dev/anweisungsnummern-entkoppeln.sql).
    // ON CONFLICT DO UPDATE sperrt die Zählerzeile, bevor der SET-Ausdruck mit
    // defaults_oserp.value rechnet — zwei gleichzeitige Aufrufe bekommen so
    // verschiedene Nummern.
    $result = $db->getOne(
        "INSERT INTO defaults_oserp (key, value)
         VALUES ('instructionnumber', '101')
         ON CONFLICT (key) DO UPDATE
         SET value = (
                 SELECT k.n::text
                   FROM generate_series(
                            COALESCE(regexp_replace(defaults_oserp.value, '[^0-9]', '', 'g')::bigint, 0) + 1,
                            COALESCE(regexp_replace(defaults_oserp.value, '[^0-9]', '', 'g')::bigint, 0) + 1000
                        ) AS k(n),
                        (SELECT COALESCE((SELECT trim(value) FROM defaults_oserp WHERE key = 'instructionprefix'), '') AS p) AS pre
                  WHERE NOT EXISTS (SELECT 1 FROM parts WHERE partnumber = pre.p || k.n)
                    AND NOT EXISTS (SELECT 1 FROM instructions_lxcars WHERE instruction_number = pre.p || k.n)
                  ORDER BY k.n
                  LIMIT 1
             ),
             mtime = now()
         RETURNING COALESCE((SELECT trim(value) FROM defaults_oserp WHERE key = 'instructionprefix'), '') || value AS number",
        []
    );

    return $result['number'];
}

/**
 * Lädt alle Arbeitsanweisungen eines Auftrags
 *
 * @param int $data['oe_id'] Auftrags-ID
 * @testdata {"oe_id": 1}
 */
function getInstructions($data) {
    $db = DbhCompany::begin();
    $oeId = intval($data['oe_id']);

    $rows = $db->getAll(
        "SELECT i.id, i.oe_id, i.description, i.done, i.sort_order,
                i.instruction_number, i.planned_minutes, i.actual_minutes,
                i.employee_id, e.name AS employee_name,
                i.timer_started_at, i.timer_employee_id, i.done_at,
                -- Herkunft „Standard-Anweisung des Fahrzeugs“; über jsonb gelesen, damit die
                -- Abfrage auch läuft, solange die Spalte noch nicht eingespielt ist
                (to_jsonb(i)->>'car_instruction_id')::int AS car_instruction_id
         FROM oe_instructions_lxcars i
         LEFT JOIN employee e ON e.id = i.employee_id
         WHERE i.oe_id = :oe_id
         ORDER BY i.sort_order, i.id",
        [':oe_id' => $oeId]
    );

    resultInfo(true, 'OK', $rows ?: []);
}

/**
 * Geplante Zeit für eine Anweisung: die Planzeit der jüngsten Anweisung mit
 * demselben Text (letzte Auftragszeile mit planned_minutes > 0). Wer bei
 * „Batterie prüfen“ 0:20 einträgt, bekommt beim nächsten „Batterie prüfen“
 * wieder 0:20 — im selben oder im nächsten Auftrag. Noch nie geplant: 0.
 *
 * @param object $db Database handle
 * @param string $description Anweisungstext
 * @return int Minuten
 */
function _plannedMinutesFor($db, $description) {
    $row = $db->getOne(
        "SELECT planned_minutes FROM oe_instructions_lxcars
          WHERE description = :desc AND planned_minutes > 0
          ORDER BY id DESC LIMIT 1",
        [':desc' => $description]
    );
    return intval($row['planned_minutes'] ?? 0);
}

/**
 * Kern-Logik: Fügt eine Arbeitsanweisung zu einem Auftrag hinzu
 * Ergänzt automatisch die Master-Tabelle für zukünftiges Autocomplete.
 * WICHTIG: Muss innerhalb einer bestehenden Transaktion aufgerufen werden!
 *
 * @param object $db Database handle (bereits in Transaktion)
 * @param int $oeId Auftrags-ID
 * @param string $description Anweisungstext
 * @return array {id, sort_order, instruction_number, planned_minutes}
 */
function _addInstructionToOe($db, $oeId, $description) {
    // Nächste sort_order ermitteln
    $row = $db->getOne(
        "SELECT COALESCE(MAX(sort_order), 0) + 1 AS next_sort
         FROM oe_instructions_lxcars WHERE oe_id = :oe_id",
        [':oe_id' => $oeId]
    );
    $nextSort = intval($row['next_sort']);

    // Prüfen ob Anweisung bereits in Master-Tabelle existiert
    $existing = $db->getOne(
        "SELECT id, instruction_number FROM instructions_lxcars
         WHERE description = :description",
        [':description' => $description]
    );

    $instructionNumber = null;
    $plannedMinutes = 0;

    if ($existing) {
        // Existiert: usage_count erhöhen, bestehende Nummer; geplante Zeit =
        // zuletzt benötigte Zeit dieser Anweisung (_plannedMinutesFor)
        $instructionNumber = $existing['instruction_number'];
        $plannedMinutes = _plannedMinutesFor($db, $description);

        $db->execute(
            "UPDATE instructions_lxcars SET usage_count = usage_count + 1 WHERE id = :id",
            [':id' => $existing['id']]
        );
    } else {
        // Neu: Nächste Nummer vergeben, in Master einfügen
        $instructionNumber = _getNextInstructionNumber($db);
        $db->execute(
            "INSERT INTO instructions_lxcars (description, usage_count, instruction_number)
             VALUES (:description, 1, :number)",
            [':description' => $description, ':number' => $instructionNumber]
        );
    }

    // Anweisung zum Auftrag hinzufügen MIT instruction_number + planned_minutes
    $db->execute(
        "INSERT INTO oe_instructions_lxcars (oe_id, description, done, sort_order, instruction_number, planned_minutes)
         VALUES (:oe_id, :description, false, :sort_order, :number, :planned)",
        [':oe_id' => $oeId, ':description' => $description, ':sort_order' => $nextSort,
         ':number' => $instructionNumber, ':planned' => $plannedMinutes]
    );

    $result = $db->getOne("SELECT currval('oe_instructions_lxcars_id_seq') AS id");

    return [
        'id' => intval($result['id']),
        'sort_order' => $nextSort,
        'instruction_number' => $instructionNumber,
        'planned_minutes' => $plannedMinutes
    ];
}

/**
 * Fügt eine neue Arbeitsanweisung zu einem Auftrag hinzu
 * Ergänzt automatisch die Master-Tabelle für zukünftiges Autocomplete
 *
 * @param int $data['oe_id'] Auftrags-ID
 * @param string $data['description'] Anweisungstext
 * @testdata {"oe_id": 1, "description": "Eingangskontrolle"}
 */
function addInstruction($data) {
    $db = DbhCompany::begin();
    $oeId = intval($data['oe_id']);
    $description = trim($data['description'] ?? '');

    if (!$oeId || empty($description)) {
        resultInfo(false, 'VALIDATION_ERROR: oe_id and description required');
        return;
    }

    $db->beginTransaction();
    try {
        $result = _addInstructionToOe($db, $oeId, $description);
        $db->commit();
        resultInfo(true, 'CREATED', $result);
    } catch (Exception $e) {
        $db->rollBack();
        throw new ApiError('API_DATABASE_ERROR', $e->getMessage());
    }
}

/**
 * Aktualisiert eine Arbeitsanweisung (done-Status oder Beschreibung)
 *
 * @param int $data['id'] Anweisungs-ID
 * @param array $data['data'] Key-Value-Paare { done?, description? }
 * @testdata {"id": 1, "data": {"done": true}}
 */
function updateInstruction($data) {
    $db = DbhCompany::begin();
    $id = intval($data['id']);
    $fields = $data['data'];

    if (!$id) {
        resultInfo(false, 'VALIDATION_ERROR: id required');
        return;
    }

    $current = null;
    if (isset($fields['done']) || isset($fields['actual_minutes'])) {
        $current = $db->getOne(
            "SELECT oe_id, employee_id, actual_minutes FROM oe_instructions_lxcars WHERE id = :id",
            [':id' => $id]
        );
    }

    // done=true nur erlaubt wenn actual_minutes > 0
    if (isset($fields['done']) && $fields['done']) {
        $currentActual = intval($current['actual_minutes'] ?? 0);
        $pendingActual = isset($fields['actual_minutes']) ? intval($fields['actual_minutes']) : $currentActual;
        if ($pendingActual <= 0) {
            resultInfo(false, 'VALIDATION_ERROR: actual_minutes required before marking done');
            return;
        }
    }

    // Von Hand erhöhte Ist-Minuten: die Mehrzeit zählt ab jetzt rückwärts als
    // Ausführungszeit, damit auch ohne Timer feststeht, wann gearbeitet wurde
    if ($current && isset($fields['actual_minutes'])) {
        $delta = intval($fields['actual_minutes']) - intval($current['actual_minutes']);
        if ($delta > 0) {
            $emp = !empty($fields['employee_id']) ? intval($fields['employee_id']) : intval($current['employee_id'] ?? 0);
            $end = new DateTime();
            $begin = (clone $end)->modify('-' . $delta . ' minutes');
            $db->execute(
                "INSERT INTO oe_instruction_times_lxcars (instruction_id, oe_id, employee_id, started_at, stopped_at, minutes, source)
                 VALUES (:instruction_id, :oe_id, :employee_id, :started_at, :stopped_at, :minutes, 'manual')",
                [
                    ':instruction_id' => $id,
                    ':oe_id' => intval($current['oe_id']),
                    ':employee_id' => $emp ?: null,
                    ':started_at' => $begin->format('Y-m-d H:i:s'),
                    ':stopped_at' => $end->format('Y-m-d H:i:s'),
                    ':minutes' => $delta,
                ]
            );
        }
    }

    // done_at automatisch setzen/loeschen
    if (isset($fields['done'])) {
        $fields['done_at'] = $fields['done'] ? date('Y-m-d H:i:s') : null;
    }

    $allowed = ['done', 'description', 'instruction_number', 'planned_minutes', 'actual_minutes', 'employee_id', 'timer_started_at', 'timer_employee_id', 'done_at'];
    $setClauses = [];
    $params = [':id' => $id];

    foreach ($fields as $key => $value) {
        if (!in_array($key, $allowed)) continue;

        $paramName = ':' . $key;
        if ($key === 'done') {
            $value = $value ? 't' : 'f';
        }
        if ($key === 'planned_minutes' || $key === 'actual_minutes') {
            $value = intval($value);
        }
        if ($key === 'employee_id') {
            $value = $value ? intval($value) : null;
        }
        $setClauses[] = "$key = $paramName";
        $params[$paramName] = $value;
    }

    if (empty($setClauses)) {
        resultInfo(true, 'NO_CHANGES');
        return;
    }

    $setString = implode(', ', $setClauses);
    $db->execute(
        "UPDATE oe_instructions_lxcars SET $setString WHERE id = :id",
        $params
    );

    // Master-Durchschnitt aktualisieren wenn actual_minutes gesetzt wird
    if (isset($fields['actual_minutes']) && intval($fields['actual_minutes']) > 0) {
        $row = $db->getOne(
            "SELECT description FROM oe_instructions_lxcars WHERE id = :id",
            [':id' => $id]
        );
        if ($row) {
            _updateMasterAverage($db, $row['description'], intval($fields['actual_minutes']));
        }
    }

    // Prüfen ob alle Instructions des Auftrags erledigt sind → Benachrichtigung
    if (isset($fields['done']) && $fields['done']) {
        $instr = $db->getOne(
            "SELECT oe_id FROM oe_instructions_lxcars WHERE id = :id",
            [':id' => $id]
        );
        if ($instr) {
            $pending = $db->getOne(
                "SELECT COUNT(*) AS cnt FROM oe_instructions_lxcars
                 WHERE oe_id = :oe_id AND done = false",
                [':oe_id' => $instr['oe_id']]
            );
            if (intval($pending['cnt']) === 0) {
                $payload = json_encode([
                    'action' => 'ALL_DONE',
                    'table' => 'oe_instructions_lxcars',
                    'oe_id' => intval($instr['oe_id'])
                ]);
                $db->execute("SELECT pg_notify('faktura_change', :payload)", [':payload' => $payload]);
            }
        }
    }

    resultInfo(true, 'UPDATED');
}

/**
 * Aktualisiert den Durchschnittswert in der Master-Tabelle (Running Average)
 */
function _updateMasterAverage($db, $description, $actualMinutes) {
    $db->execute(
        "UPDATE instructions_lxcars
         SET avg_minutes = CASE
                WHEN completed_count = 0 THEN :minutes
                ELSE ((avg_minutes * completed_count) + :minutes2) / (completed_count + 1)
             END,
             completed_count = completed_count + 1
         WHERE description = :description",
        [':minutes' => $actualMinutes, ':minutes2' => $actualMinutes, ':description' => $description]
    );
}

/**
 * Löscht eine Arbeitsanweisung
 *
 * @param int $data['id'] Anweisungs-ID
 * @testdata {"id": 1}
 */
function deleteInstruction($data) {
    $db = DbhCompany::begin();
    $id = intval($data['id']);

    if (!$id) {
        resultInfo(false, 'VALIDATION_ERROR: id required');
        return;
    }

    $db->execute(
        "DELETE FROM oe_instructions_lxcars WHERE id = :id",
        [':id' => $id]
    );

    resultInfo(true, 'DELETED');
}

/**
 * Löscht alle Arbeitsanweisungen eines Auftrags
 *
 * @param int $data['oe_id'] Auftrags-ID
 * @testdata {"oe_id": 1}
 */
function deleteAllInstructions($data) {
    $db = DbhCompany::begin();
    $oeId = intval($data['oe_id']);

    if (!$oeId) {
        resultInfo(false, 'VALIDATION_ERROR: oe_id required');
        return;
    }

    $db->execute(
        "DELETE FROM oe_instructions_lxcars WHERE oe_id = :oe_id",
        [':oe_id' => $oeId]
    );

    resultInfo(true, 'DELETED');
}

/**
 * Aktualisiert die Reihenfolge der Arbeitsanweisungen nach Drag&Drop
 *
 * @param int $data['oe_id'] Auftrags-ID
 * @param array $data['order'] Array von Anweisungs-IDs in neuer Reihenfolge
 * @testdata {"oe_id": 1, "order": [3, 1, 2]}
 */
function reorderInstructions($data) {
    $db = DbhCompany::begin();
    $oeId = intval($data['oe_id']);
    $order = $data['order'];

    if (!$oeId || !is_array($order)) {
        resultInfo(false, 'VALIDATION_ERROR: oe_id and order array required');
        return;
    }

    // Einzelnes UPDATE mit VALUES statt N Einzelqueries
    $values = [];
    $params = [':oe_id' => $oeId];
    foreach ($order as $index => $id) {
        $pId = ':id_' . $index;
        $pSort = ':sort_' . $index;
        $values[] = "($pId::int, $pSort::int)";
        $params[$pId] = intval($id);
        $params[$pSort] = $index + 1;
    }

    if (empty($values)) {
        resultInfo(true, 'REORDERED');
        return;
    }

    $valueStr = implode(', ', $values);
    $db->execute(
        "UPDATE oe_instructions_lxcars oi
         SET sort_order = v.new_sort
         FROM (VALUES $valueStr) AS v(vid, new_sort)
         WHERE oi.id = v.vid AND oi.oe_id = :oe_id",
        $params
    );

    resultInfo(true, 'REORDERED');
}

/**
 * Durchsucht die Master-Tabelle für Autocomplete-Vorschläge — klug sortiert
 * wie die Artikelsuche (parts.php findParts)
 *
 * Rangstufen (match_tier): 5000 Anweisungsnummer exakt, 3000 Beschreibung
 * beginnt mit dem Begriff, 2000 Nummer beginnt mit dem Begriff, 1000 ein Wort
 * beginnt mit dem Begriff, 500 Begriff irgendwo enthalten, sonst 0. Dazu je
 * getroffenem Einzelwort 100 (diktierte Sätze wie "professionellen Urlaubscheck
 * machen" finden den Eintrag "Urlaubscheck") und die logarithmisch gewichtete
 * Verwendungshäufigkeit (usage_count) — Gewicht wie bei der Artikelsuche aus
 * der Firmenkonfiguration, das Frontend schickt es mit.
 *
 * @param string $data['query'] Suchbegriff (min. 2 Zeichen)
 * @param int $data['limit'] Anzahl Vorschläge (Standard 15)
 * @param number $data['usage_weight'] Gewicht Verwendungshäufigkeit (Standard 40)
 * @testdata {"query": "Batte"}
 */
function searchInstructions($data) {
    $db = DbhCompany::begin();
    $query = trim($data['query'] ?? '');

    if (strlen($query) < 1) {
        resultInfo(true, 'OK', []);
        return;
    }

    // Wortweise Suche: ein diktierter Satz ("professionellen Urlaubscheck ...")
    // soll den bestehenden Einzelwort-Eintrag ("Urlaubscheck") finden.
    $stop = array_flip([
        'der','die','das','und','oder','ein','eine','einen','einem','einer','eines',
        'mit','ohne','für','von','vom','zum','zur','den','dem','des','auf','aus','bei',
        'durchführen','durchfuhren','prüfen','pruefen','machen','bitte','mal',
    ]);
    $words = preg_split('/\s+/u', $query, -1, PREG_SPLIT_NO_EMPTY);
    $words = array_values(array_filter($words, function ($w) use ($stop) {
        return mb_strlen($w) >= 3 && !isset($stop[mb_strtolower($w)]);
    }));

    $params = [
        ':full'         => '%' . $query . '%',
        ':prefix'       => $query . '%',
        ':word_re'      => '(^|[^[:alnum:]])' . preg_quote($query),
        ':exact'        => $query,
        ':limit'        => max(1, min(50, (int)($data['limit'] ?? 15))),
        ':usage_weight' => max(0, (float)($data['usage_weight'] ?? 40)),
    ];
    $conds = ['description ILIKE :full', 'instruction_number LIKE :prefix'];
    $wordHits = ['0'];
    foreach ($words as $i => $w) {
        $p = ':w' . $i;
        $params[$p] = '%' . $w . '%';
        $conds[]    = "description ILIKE $p";
        $wordHits[] = "CASE WHEN description ILIKE $p THEN 1 ELSE 0 END";
    }
    $where    = implode(' OR ', $conds);
    $wordHits = implode(' + ', $wordHits);

    $rows = $db->getAll(
        "WITH cand AS (
             SELECT id, description, instruction_number, usage_count,
                    CASE
                        WHEN instruction_number = :exact       THEN 5000
                        WHEN description ILIKE :prefix         THEN 3000
                        WHEN instruction_number LIKE :prefix   THEN 2000
                        WHEN description ~* :word_re           THEN 1000
                        WHEN description ILIKE :full           THEN 500
                        ELSE 0
                    END AS match_tier,
                    ($wordHits) AS word_hits
               FROM instructions_lxcars
              WHERE $where
         )
         SELECT id, description, instruction_number, usage_count, match_tier,
                round(match_tier + word_hits * 100 + :usage_weight::numeric * ln(1 + usage_count)) AS score
           FROM cand
          ORDER BY score DESC, description
          LIMIT :limit::int",
        $params
    );

    resultInfo(true, 'OK', $rows ?: []);
}

/**
 * Ersetzt eine bestehende Auftrags-Anweisung durch eine Master-Anweisung.
 *
 * Wird verwendet, wenn sich der Benutzer bei einer bereits erfassten Anweisung
 * vertippt hat und diese per Autocomplete durch die korrekte Master-Anweisung
 * ersetzen moechte. Uebernimmt Beschreibung, Anweisungsnummer und — falls im
 * Master hinterlegt — die geplante Zeit; analog zum Anlegen einer Anweisung.
 *
 * @param int    $data['id']          ID der Auftrags-Anweisung (oe_instructions_lxcars)
 * @param string $data['description'] Neue Beschreibung (Master-Anweisung)
 * @testdata {"id": 1, "description": "Oelwechsel durchfuehren"}
 */
function replaceInstruction($data) {
    $db = DbhCompany::begin();
    $id = intval($data['id'] ?? 0);
    $description = trim($data['description'] ?? '');

    if (!$id || empty($description)) {
        resultInfo(false, 'VALIDATION_ERROR: id and description required');
        return;
    }

    $db->beginTransaction();
    try {
        // Master-Anweisung anhand der Beschreibung ermitteln
        $master = $db->getOne(
            "SELECT id, instruction_number FROM instructions_lxcars
             WHERE description = :description",
            [':description' => $description]
        );

        if ($master) {
            // Geplante Zeit = zuletzt benötigte Zeit dieser Anweisung (wie beim Anlegen)
            $plannedMinutes = _plannedMinutesFor($db, $description);
            // usage_count der Master-Anweisung erhoehen (wie beim Anlegen)
            $db->execute(
                "UPDATE instructions_lxcars SET usage_count = usage_count + 1 WHERE id = :id",
                [':id' => $master['id']]
            );
            // Geplante Zeit nur uebernehmen, wenn es eine gibt — sonst
            // bereits erfasste Planzeit der Position nicht ueberschreiben.
            if ($plannedMinutes > 0) {
                $db->execute(
                    "UPDATE oe_instructions_lxcars
                     SET description = :description, instruction_number = :number, planned_minutes = :planned
                     WHERE id = :id",
                    [':description' => $description, ':number' => $master['instruction_number'],
                     ':planned' => $plannedMinutes, ':id' => $id]
                );
            } else {
                $db->execute(
                    "UPDATE oe_instructions_lxcars
                     SET description = :description, instruction_number = :number
                     WHERE id = :id",
                    [':description' => $description, ':number' => $master['instruction_number'], ':id' => $id]
                );
            }
        } else {
            // Kein Master-Treffer (freier Text) — nur die Beschreibung aktualisieren
            $db->execute(
                "UPDATE oe_instructions_lxcars SET description = :description WHERE id = :id",
                [':description' => $description, ':id' => $id]
            );
        }

        $row = $db->getOne(
            "SELECT instruction_number, planned_minutes FROM oe_instructions_lxcars WHERE id = :id",
            [':id' => $id]
        );
        $db->commit();
        resultInfo(true, 'REPLACED', [
            'instruction_number' => $row['instruction_number'] ?? null,
            'planned_minutes' => intval($row['planned_minutes'] ?? 0)
        ]);
    } catch (Exception $e) {
        $db->rollBack();
        throw new ApiError('API_DATABASE_ERROR', $e->getMessage());
    }
}

// ===== Master-Arbeitsanweisungen Verwaltung =====

/**
 * Lädt alle Master-Arbeitsanweisungen für den Verwaltungsdialog
 *
 * @testdata {}
 */
function getMasterInstructions($data) {
    $db = DbhCompany::begin();

    $rows = $db->getAll(
        "SELECT id, instruction_number, description, usage_count
         FROM instructions_lxcars
         ORDER BY COALESCE(regexp_replace(instruction_number, '[^0-9]', '', 'g')::bigint, 0) ASC, id ASC",
        []
    );

    resultInfo(true, 'OK', $rows ?: []);
}

/**
 * Fügt eine neue Master-Arbeitsanweisung hinzu (aus dem Verwaltungsdialog)
 *
 * @param string $data['description'] Anweisungstext
 * @testdata {"description": "Neue Standardanweisung"}
 */
function addMasterInstruction($data) {
    $db = DbhCompany::begin();
    $description = trim($data['description'] ?? '');

    if (empty($description)) {
        resultInfo(false, 'VALIDATION_ERROR: description required');
        return;
    }

    $db->beginTransaction();
    try {
        // Duplikat prüfen
        $existing = $db->getOne(
            "SELECT id FROM instructions_lxcars WHERE description = :description",
            [':description' => $description]
        );

        if ($existing) {
            $db->rollBack();
            resultInfo(false, 'DUPLICATE: instruction already exists');
            return;
        }

        $instructionNumber = _getNextInstructionNumber($db);

        $db->execute(
            "INSERT INTO instructions_lxcars (description, usage_count, instruction_number)
             VALUES (:description, 0, :number)",
            [':description' => $description, ':number' => $instructionNumber]
        );

        $result = $db->getOne("SELECT currval('instructions_lxcars_id_seq') AS id");

        $db->commit();
        resultInfo(true, 'CREATED', [
            'id' => intval($result['id']),
            'instruction_number' => $instructionNumber,
            'description' => $description,
            'usage_count' => 0
        ]);
    } catch (Exception $e) {
        $db->rollBack();
        throw new ApiError('API_DATABASE_ERROR', $e->getMessage());
    }
}

/**
 * Aktualisiert eine Master-Arbeitsanweisung (Beschreibung und/oder Nummer)
 * Ändert NICHT bestehende per-Order Kopien.
 *
 * @param int $data['id'] Master-Anweisungs-ID
 * @param string $data['description'] Neue Beschreibung
 * @param string $data['instruction_number'] Optionale neue Nummer
 * @testdata {"id": 1, "description": "Neue Beschreibung"}
 */
function updateMasterInstruction($data) {
    $db = DbhCompany::begin();
    $id = intval($data['id']);
    $description = trim($data['description'] ?? '');
    $instructionNumber = isset($data['instruction_number']) ? trim($data['instruction_number']) : null;

    if (!$id || empty($description)) {
        resultInfo(false, 'VALIDATION_ERROR: id and description required');
        return;
    }

    $setClauses = ['description = :description'];
    $params = [':description' => $description, ':id' => $id];

    if ($instructionNumber !== null) {
        $setClauses[] = 'instruction_number = :number';
        $params[':number'] = $instructionNumber;
    }

    $setString = implode(', ', $setClauses);
    $db->execute(
        "UPDATE instructions_lxcars SET $setString WHERE id = :id",
        $params
    );

    resultInfo(true, 'UPDATED');
}

/**
 * Prüft ob eine Anweisungsnummer bereits vergeben ist
 *
 * @param string $data['number'] Zu prüfende Nummer
 * @param string $data['exclude_number'] Aktuelle Nummer ausschließen (eigene)
 * @testdata {"number": "101", "exclude_number": "101"}
 */
function checkInstructionNumber($data) {
    $db = DbhCompany::begin();
    $number = trim($data['number'] ?? '');
    $excludeNumber = trim($data['exclude_number'] ?? '');

    if (empty($number)) {
        resultInfo(true, 'OK', ['taken' => false]);
        return;
    }

    $row = $db->getOne(
        "SELECT id, description FROM instructions_lxcars
         WHERE instruction_number = :number AND instruction_number != :exclude",
        [':number' => $number, ':exclude' => $excludeNumber]
    );

    resultInfo(true, 'OK', [
        'taken' => !!$row,
        'description' => $row ? $row['description'] : null
    ]);
}

/**
 * Setzt employee_id für alle Anweisungen eines Auftrags
 *
 * @param int $data['oe_id'] Auftrags-ID
 * @param int|null $data['employee_id'] Mitarbeiter-ID (null zum Leeren)
 * @testdata {"oe_id": 1, "employee_id": 5}
 */
function setAllInstructionsEmployee($data) {
    $db = DbhCompany::begin();
    $oeId = intval($data['oe_id']);
    $employeeId = isset($data['employee_id']) && $data['employee_id'] ? intval($data['employee_id']) : null;

    if (!$oeId) {
        resultInfo(false, 'VALIDATION_ERROR: oe_id required');
        return;
    }

    $db->execute(
        "UPDATE oe_instructions_lxcars SET employee_id = :employee_id WHERE oe_id = :oe_id",
        [':employee_id' => $employeeId, ':oe_id' => $oeId]
    );

    resultInfo(true, 'UPDATED');
}

/**
 * Löscht eine Master-Arbeitsanweisung
 * Per-Order Kopien in oe_instructions_lxcars bleiben unberührt.
 *
 * @param int $data['id'] Master-Anweisungs-ID
 * @testdata {"id": 1}
 */
function deleteMasterInstruction($data) {
    $db = DbhCompany::begin();
    $id = intval($data['id']);

    if (!$id) {
        resultInfo(false, 'VALIDATION_ERROR: id required');
        return;
    }

    $db->execute(
        "DELETE FROM instructions_lxcars WHERE id = :id",
        [':id' => $id]
    );

    resultInfo(true, 'DELETED');
}

// ===== Standard-Anweisungen am Fahrzeug =====
// docs/features/lxcars.md → Standard-Anweisungen. Die Übernahme in den Auftrag
// erledigt die Datenbank (Trigger oe_ext_car_instructions_apply), hier wird nur
// die Liste am Fahrzeug gepflegt.

/**
 * Liste der offenen Standard-Anweisungen eines Fahrzeugs als JSON-Text.
 * Verbrauchte einmalige Anweisungen (applied_oe_id gesetzt) fehlen darin.
 * Ohne die Tabelle (Schema-Update steht noch aus) eine leere Liste.
 *
 * @param object $db Database handle
 * @param int $cId Fahrzeug-ID
 * @return array Zeilen mit Anweisung, Artikel und Modus
 */
function _carInstructions($db, $cId) {
    if (!existingTables($db, ['car_instructions_lxcars'])) {
        return [];
    }
    return $db->getAll(
        "SELECT ci.id, ci.c_id, ci.description, ci.parts_id, ci.qty, ci.once, ci.sort_order,
                m.instruction_number,
                p.partnumber, p.description AS part_description, p.sellprice AS part_sellprice,
                p.unit AS part_unit, COALESCE(p.obsolete, false) AS part_obsolete
           FROM car_instructions_lxcars ci
           LEFT JOIN instructions_lxcars m ON m.description = ci.description
           LEFT JOIN parts p ON p.id = ci.parts_id
          WHERE ci.c_id = :c_id
            AND (NOT COALESCE(ci.once, false) OR ci.applied_oe_id IS NULL)
          ORDER BY ci.sort_order, ci.id",
        [':c_id' => $cId]
    ) ?: [];
}

/**
 * Lädt die Standard-Anweisungen eines Fahrzeugs
 *
 * @param int $data['c_id'] Fahrzeug-ID
 * @testdata {"c_id": 1}
 */
function getCarInstructions($data) {
    $db = DbhCompany::begin();
    resultInfo(true, 'OK', _carInstructions($db, intval($data['c_id'] ?? 0)));
}

/**
 * Hinterlegt eine Standard-Anweisung am Fahrzeug. Sie kommt von selbst in jeden
 * neuen Auftrag des Fahrzeugs (once = nur in den nächsten), mit Artikel auch als
 * Position. Ein neuer Text wird wie im Auftrag in den Anweisungsstamm aufgenommen.
 *
 * @param int $data['c_id'] Fahrzeug-ID
 * @param string $data['description'] Anweisungstext
 * @param int $data['parts_id'] Artikel, der als Position mitkommt (optional)
 * @param float $data['qty'] Menge des Artikels (Standard 1)
 * @param bool $data['once'] true = nur beim nächsten Auftrag
 * @testdata {"c_id": 1, "description": "Innenreinigung", "parts_id": null, "qty": 1, "once": false}
 */
function addCarInstruction($data) {
    $db = DbhCompany::begin();
    $cId = intval($data['c_id'] ?? 0);
    $description = trim($data['description'] ?? '');
    $partsId = !empty($data['parts_id']) ? intval($data['parts_id']) : null;
    $qty = floatval($data['qty'] ?? 1);

    if (!$cId || $description === '') {
        resultInfo(false, 'VALIDATION_ERROR: c_id and description required');
        return;
    }
    if (!existingTables($db, ['car_instructions_lxcars'])) {
        resultInfo(false, 'SCHEMA_UPDATE_NEEDED');
        return;
    }

    $db->beginTransaction();
    try {
        // Anweisungsstamm ergänzen, damit die Anweisung im Auftrag ihre Nummer trägt
        $master = $db->getOne(
            "SELECT id FROM instructions_lxcars WHERE description = :description",
            [':description' => $description]
        );
        if (!$master) {
            $db->execute(
                "INSERT INTO instructions_lxcars (description, usage_count, instruction_number)
                 VALUES (:description, 0, :number)",
                [':description' => $description, ':number' => _getNextInstructionNumber($db)]
            );
        }

        // Derselbe Text steht je Fahrzeug nur einmal in der offenen Liste
        $db->execute(
            "INSERT INTO car_instructions_lxcars (c_id, description, parts_id, qty, once, sort_order)
             SELECT :c_id::int, :description::text, :parts_id::int, :qty::numeric, :once::boolean,
                    COALESCE((SELECT MAX(sort_order) FROM car_instructions_lxcars WHERE c_id = :c_id::int), 0) + 1
              WHERE NOT EXISTS (
                    SELECT 1 FROM car_instructions_lxcars
                     WHERE c_id = :c_id::int AND description = :description::text
                       AND (NOT COALESCE(once, false) OR applied_oe_id IS NULL))",
            [':c_id' => $cId, ':description' => $description, ':parts_id' => $partsId,
             ':qty' => $qty > 0 ? $qty : 1, ':once' => !empty($data['once']) ? 't' : 'f']
        );

        $db->commit();
    } catch (Exception $e) {
        $db->rollBack();
        throw new ApiError('API_DATABASE_ERROR', $e->getMessage());
    }

    resultInfo(true, 'CREATED', _carInstructions($db, $cId));
}

/**
 * Schaltet eine Standard-Anweisung zwischen „jeder Auftrag“ und „nur nächster
 * Auftrag“ um
 *
 * @param int $data['id'] ID der Standard-Anweisung
 * @param bool $data['once'] true = nur beim nächsten Auftrag
 * @testdata {"id": 1, "once": true}
 */
function setCarInstructionOnce($data) {
    $db = DbhCompany::begin();
    if (!existingTables($db, ['car_instructions_lxcars'])) {
        resultInfo(false, 'SCHEMA_UPDATE_NEEDED');
        return;
    }
    $db->execute(
        "UPDATE car_instructions_lxcars SET once = :once::boolean WHERE id = :id",
        [':once' => !empty($data['once']) ? 't' : 'f', ':id' => intval($data['id'] ?? 0)]
    );
    resultInfo(true, 'UPDATED');
}

/**
 * Entfernt eine Standard-Anweisung vom Fahrzeug. Bereits in Aufträge übernommene
 * Anweisungen und Positionen bleiben dort stehen.
 *
 * @param int $data['id'] ID der Standard-Anweisung
 * @testdata {"id": 1}
 */
function deleteCarInstruction($data) {
    $db = DbhCompany::begin();
    if (!existingTables($db, ['car_instructions_lxcars'])) {
        resultInfo(false, 'SCHEMA_UPDATE_NEEDED');
        return;
    }
    $db->execute(
        "DELETE FROM car_instructions_lxcars WHERE id = :id",
        [':id' => intval($data['id'] ?? 0)]
    );
    resultInfo(true, 'DELETED');
}

// ===== Zeiterfassung: Timer-API =====

/**
 * Hält eine Arbeitszeit-Sitzung fest (oe_instruction_times_lxcars).
 *
 * Läuft automatisch bei jedem Timer-Stopp, der Mechaniker tut nichts dafür.
 * Eine Sitzung über mehrere Kalendertage (vergessener Timer, Arbeit über
 * Nacht) wird je Tag geteilt und jeder Teil mit seinen Nettominuten bewertet
 * – die Auswertungen rechnen die Zeit so dem Tag des Arbeitsbeginns zu.
 * Tage ohne Nettominuten (Wochenende, außerhalb der Arbeitszeit) entfallen;
 * ergibt die ganze Sitzung 0, bleibt wie bisher eine Minute am Startzeitpunkt.
 *
 * @param object $db Firmen-DB (ggf. innerhalb einer Transaktion)
 * @param int $instructionId Anweisung
 * @param int $oeId Auftrag
 * @param int|null $employeeId Mechaniker, der die Zeit erfasst hat
 * @param string $startStr Beginn (DB-Timestamp)
 * @param string $endStr Ende (DB-Timestamp)
 * @param string $pausen Pausen "HH:MM-HH:MM, ..."
 * @param string $arbeitsbeginn "HH:MM"
 * @param string $arbeitsende "HH:MM"
 * @param string $source timer | manual
 * @return int Gesamtminuten der Sitzung (mindestens 1)
 */
function _logInstructionTime($db, $instructionId, $oeId, $employeeId, $startStr, $endStr, $pausen, $arbeitsbeginn, $arbeitsende, $source = 'timer') {
    $start = new DateTime($startStr);
    $end = new DateTime($endStr);
    if ($end < $start) $end = clone $start;

    $insert = function ($from, $to, $minutes) use ($db, $instructionId, $oeId, $employeeId, $source) {
        $db->execute(
            "INSERT INTO oe_instruction_times_lxcars (instruction_id, oe_id, employee_id, started_at, stopped_at, minutes, source)
             VALUES (:instruction_id, :oe_id, :employee_id, :started_at, :stopped_at, :minutes, :source)",
            [
                ':instruction_id' => $instructionId,
                ':oe_id' => $oeId,
                ':employee_id' => $employeeId ?: null,
                ':started_at' => $from->format('Y-m-d H:i:s'),
                ':stopped_at' => $to->format('Y-m-d H:i:s'),
                ':minutes' => $minutes,
                ':source' => $source,
            ]
        );
    };

    [$wsH, $wsM] = array_map('intval', explode(':', ($arbeitsbeginn ?: '08:00') . ':0'));
    $total = 0;
    $day = (clone $start)->setTime(0, 0, 0);
    while ($day <= $end) {
        $nextDay = (clone $day)->modify('+1 day');
        $segStart = max($start, $day);
        $segEnd = min($end, $nextDay);
        $minutes = _calcNetMinutes($segStart->format('Y-m-d H:i:s'), $segEnd->format('Y-m-d H:i:s'), $pausen, $arbeitsbeginn, $arbeitsende);
        if ($minutes > 0) {
            // Beginn frühestens zum Arbeitsbeginn des Tages: dort fängt die gezählte Zeit an
            $workStart = (clone $day)->setTime($wsH, $wsM, 0);
            $insert(max($segStart, $workStart), $segEnd, $minutes);
            $total += $minutes;
        }
        $day = $nextDay;
    }
    if ($total === 0) {
        $insert($start, $end, 1);
        $total = 1;
    }
    return $total;
}

/**
 * Startet den Timer fuer eine Arbeitsanweisung.
 * Stoppt automatisch jeden anderen laufenden Timer des gleichen Mitarbeiters
 * und addiert dessen verstrichene Zeit zu actual_minutes.
 *
 * @param int $data['id'] Anweisungs-ID
 * @param int $data['employee_id'] Mitarbeiter-ID
 * @param string $data['pausen'] Pausenzeiten aus Config (z.B. "09:00-09:30, 12:00-12:30")
 * @param string $data['arbeitsbeginn'] Arbeitsbeginn (z.B. "08:00")
 * @param string $data['arbeitsende'] Arbeitsende (z.B. "17:00")
 * @testdata {"id": 1, "employee_id": 5, "pausen": "09:00-09:30, 12:00-12:30", "arbeitsbeginn": "08:00", "arbeitsende": "17:00"}
 */
function startInstructionTimer($data) {
    $db = DbhCompany::begin();
    $id = intval($data['id']);
    $employeeId = intval($data['employee_id']);

    if (!$id || !$employeeId) {
        resultInfo(false, 'VALIDATION_ERROR: id and employee_id required');
        return;
    }

    $pausen = $data['pausen'] ?? '';
    $arbeitsbeginn = $data['arbeitsbeginn'] ?? '08:00';
    $arbeitsende = $data['arbeitsende'] ?? '17:00';

    $db->beginTransaction();
    try {
        // Anderen laufenden Timer dieses Mitarbeiters finden und stoppen
        $running = $db->getOne(
            "SELECT id, oe_id, timer_started_at, timer_employee_id, actual_minutes
             FROM oe_instructions_lxcars
             WHERE timer_employee_id = :emp AND timer_started_at IS NOT NULL AND id != :id",
            [':emp' => $employeeId, ':id' => $id]
        );

        $stoppedId = null;
        $stoppedMinutes = 0;

        if ($running) {
            $stoppedId = intval($running['id']);
            // Sitzung festhalten; liefert dieselben Nettominuten wie der Stopp-Knopf
            $stoppedMinutes = _logInstructionTime(
                $db, $stoppedId, intval($running['oe_id']), intval($running['timer_employee_id']),
                $running['timer_started_at'], date('Y-m-d H:i:s'),
                $pausen, $arbeitsbeginn, $arbeitsende
            );
            $newActual = intval($running['actual_minutes']) + $stoppedMinutes;

            $db->execute(
                "UPDATE oe_instructions_lxcars
                 SET timer_started_at = NULL, timer_employee_id = NULL,
                     actual_minutes = :actual, done_at = NOW()
                 WHERE id = :id",
                [':actual' => $newActual, ':id' => $stoppedId]
            );
        }

        // Neuen Timer starten
        $db->execute(
            "UPDATE oe_instructions_lxcars
             SET timer_started_at = NOW(), timer_employee_id = :emp
             WHERE id = :id",
            [':emp' => $employeeId, ':id' => $id]
        );

        // Employee_id auch als "Erledigt von" setzen falls noch leer
        $db->execute(
            "UPDATE oe_instructions_lxcars
             SET employee_id = :emp
             WHERE id = :id AND employee_id IS NULL",
            [':emp' => $employeeId, ':id' => $id]
        );

        $db->commit();

        resultInfo(true, 'TIMER_STARTED', [
            'stopped_id' => $stoppedId,
            'stopped_minutes' => $stoppedMinutes
        ]);
    } catch (Exception $e) {
        $db->rollBack();
        throw new ApiError('API_DATABASE_ERROR', $e->getMessage());
    }
}

/**
 * Stoppt den Timer einer Arbeitsanweisung und addiert die Netto-Arbeitszeit.
 *
 * @param int $data['id'] Anweisungs-ID
 * @param string $data['pausen'] Pausenzeiten aus Config
 * @param string $data['arbeitsbeginn'] Arbeitsbeginn
 * @param string $data['arbeitsende'] Arbeitsende
 * @testdata {"id": 1, "pausen": "09:00-09:30, 12:00-12:30", "arbeitsbeginn": "08:00", "arbeitsende": "17:00"}
 */
function stopInstructionTimer($data) {
    $db = DbhCompany::begin();
    $id = intval($data['id']);

    if (!$id) {
        resultInfo(false, 'VALIDATION_ERROR: id required');
        return;
    }

    $pausen = $data['pausen'] ?? '';
    $arbeitsbeginn = $data['arbeitsbeginn'] ?? '08:00';
    $arbeitsende = $data['arbeitsende'] ?? '17:00';

    $row = $db->getOne(
        "SELECT oe_id, timer_started_at, timer_employee_id, actual_minutes FROM oe_instructions_lxcars WHERE id = :id",
        [':id' => $id]
    );

    if (!$row || !$row['timer_started_at']) {
        resultInfo(false, 'TIMER_NOT_RUNNING');
        return;
    }

    $db->beginTransaction();
    try {
        // Ausführungszeit automatisch festhalten (tageweise, Nettominuten)
        $minutes = _logInstructionTime(
            $db, $id, intval($row['oe_id']), intval($row['timer_employee_id']),
            $row['timer_started_at'], date('Y-m-d H:i:s'),
            $pausen, $arbeitsbeginn, $arbeitsende
        );
        $newActual = intval($row['actual_minutes']) + $minutes;

        $db->execute(
            "UPDATE oe_instructions_lxcars
             SET timer_started_at = NULL, timer_employee_id = NULL,
                 actual_minutes = :actual, done_at = NOW()
             WHERE id = :id",
            [':actual' => $newActual, ':id' => $id]
        );
        $db->commit();
    } catch (Exception $e) {
        $db->rollBack();
        throw new ApiError('API_DATABASE_ERROR', $e->getMessage());
    }

    resultInfo(true, 'TIMER_STOPPED', [
        'elapsed_minutes' => $minutes,
        'actual_minutes' => $newActual
    ]);
}

/**
 * Gibt den aktuell laufenden Timer eines Mitarbeiters zurueck (auftragsuebergreifend).
 *
 * @param int $data['employee_id'] Mitarbeiter-ID
 * @testdata {"employee_id": 5}
 */
function getActiveTimer($data) {
    $db = DbhCompany::begin();
    $employeeId = intval($data['employee_id']);

    if (!$employeeId) {
        resultInfo(false, 'VALIDATION_ERROR: employee_id required');
        return;
    }

    $row = $db->getOne(
        "SELECT i.id, i.oe_id, i.description, i.timer_started_at, i.timer_employee_id,
                o.ordnumber
         FROM oe_instructions_lxcars i
         LEFT JOIN oe o ON o.id = i.oe_id
         WHERE i.timer_employee_id = :emp AND i.timer_started_at IS NOT NULL",
        [':emp' => $employeeId]
    );

    resultInfo(true, 'OK', $row ?: null);
}

/**
 * Berechnet die Netto-Arbeitsminuten zwischen zwei Zeitpunkten,
 * abzueglich Pausen und Zeit ausserhalb der Arbeitszeit.
 *
 * @param string $startStr Startzeit (DB-Timestamp)
 * @param string $endStr Endzeit (DB-Timestamp)
 * @param string $pausenStr Kommagetrennte Pausen "HH:MM-HH:MM, ..."
 * @param string $arbeitsbeginn "HH:MM"
 * @param string $arbeitsende "HH:MM"
 * @return int Netto-Minuten (aufgerundet, mindestens 0)
 */
function _calcNetMinutes($startStr, $endStr, $pausenStr, $arbeitsbeginn, $arbeitsende) {
    $start = new DateTime($startStr);
    $end = new DateTime($endStr);

    if ($end <= $start) return 0;

    $workStartMin = _timeToMinutes($arbeitsbeginn);
    $workEndMin = _timeToMinutes($arbeitsende);

    // Pausen parsen
    $breaks = [];
    if (trim($pausenStr)) {
        foreach (explode(',', $pausenStr) as $b) {
            $parts = explode('-', trim($b));
            if (count($parts) === 2) {
                $breaks[] = [
                    'start' => _timeToMinutes(trim($parts[0])),
                    'end' => _timeToMinutes(trim($parts[1]))
                ];
            }
        }
    }

    // Minutenweise iterieren (Tag fuer Tag)
    $totalMinutes = 0;
    $current = clone $start;

    while ($current < $end) {
        $dayMinute = intval($current->format('H')) * 60 + intval($current->format('i'));

        // Nur zaehlen wenn innerhalb Arbeitszeit
        if ($dayMinute >= $workStartMin && $dayMinute < $workEndMin) {
            $inBreak = false;
            foreach ($breaks as $brk) {
                if ($dayMinute >= $brk['start'] && $dayMinute < $brk['end']) {
                    $inBreak = true;
                    break;
                }
            }
            if (!$inBreak) {
                $totalMinutes++;
            }
        }

        $current->modify('+1 minute');
    }

    return $totalMinutes;
}

/**
 * Hilfsfunktion: "HH:MM" -> Minuten seit Mitternacht
 */
function _timeToMinutes($timeStr) {
    $parts = explode(':', $timeStr);
    return intval($parts[0]) * 60 + intval($parts[1] ?? 0);
}
