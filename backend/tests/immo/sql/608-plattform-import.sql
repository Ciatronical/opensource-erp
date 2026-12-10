-- 608-plattform-import.sql: Paket 5, Import (Start, Laden, Prüfen, Vorschau, Übernahme, Zurücknehmen)
-- Frei erfundene Daten (Mustermann, Beispielstraße).
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF p_fragment IS NOT NULL AND position(p_fragment IN SQLERRM) = 0 THEN
            RAISE EXCEPTION 'Falsche Ablehnung: % (erwartet: %)', SQLERRM, p_fragment;
        END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
DO $$
DECLARE
    v jsonb; v_b integer; v_b2 integer; v_n integer; v_map integer; v_fmt text;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    SELECT code INTO v_fmt FROM import_formats_immo WHERE active ORDER BY sort LIMIT 1;
    -- Fehlerpfade beim Start
    PERFORM pg_temp.expect_fail($q$SELECT immo_import_start('gibtsnicht', 'csv', NULL, 'h', NULL, NULL)$q$, 'IMMO_IMPORT_KIND_UNKNOWN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_import_start('parties', 'nix', NULL, 'h', NULL, NULL)$q$), 'IMMO_IMPORT_FORMAT_UNKNOWN');

    -- Zuordnung mit Umwandlung (Komma, Datum)
    v := immo_import_mapping_save('P5-MAP-GEB', 'Testzuordnung Häuser', 'buildings', v_fmt,
        '{"columns":[{"source":"Haus","target":"name","transform":"text"},{"source":"Straße","target":"street","transform":"text"},{"source":"Baujahr","target":"year_built","transform":"integer"},{"source":"PLZ","target":"zipcode","transform":"text"}]}'::jsonb);
    v_map := (v ->> 'id')::integer;
    PERFORM pg_temp.expect_fail($q$SELECT immo_import_mapping_save('X', 'X', 'buildings', 'csv', '{"columns":[]}'::jsonb)$q$, 'IMMO_PARAM');

    -- Häuser: eine gute, eine mit Fehler (Baujahr Text), eine Dublette im Lauf
    v := immo_import_start('buildings', v_fmt, v_map, 'hash-p5-geb-1', NULL, NULL);
    v_b := (v ->> 'batch_id')::integer;
    IF (v ->> 'existing')::boolean THEN RAISE EXCEPTION 'neuer Lauf erwartet'; END IF;
    -- Idempotenz
    v := immo_import_start('buildings', v_fmt, v_map, 'hash-p5-geb-1', NULL, NULL);
    IF (v ->> 'batch_id')::integer <> v_b OR NOT (v ->> 'existing')::boolean THEN RAISE EXCEPTION 'Idempotenz: %', v; END IF;

    v := immo_import_load(v_b, '[{"Haus":"P5 Importhaus A","Straße":"Beispielstraße 1","Baujahr":"1990","PLZ":"15370"},
                               {"Haus":"P5 Importhaus B","Straße":"Beispielstraße 2","Baujahr":"abc","PLZ":"15370"},
                               {"Haus":"P5 Importhaus C","Straße":"Beispielstraße 3","Baujahr":"2001","PLZ":"15370"},
                               {"Haus":"P5 Importhaus C","Straße":"Beispielstraße 3","Baujahr":"2001","PLZ":"15370"},
                               {"Haus":"","Straße":"Beispielstraße 4","Baujahr":"2001","PLZ":"15370"}]'::jsonb);
    IF (v ->> 'loaded')::integer <> 5 THEN RAISE EXCEPTION 'geladen: %', v; END IF;
    v := immo_import_validate(v_b);
    IF (v ->> 'error')::integer <> 2 OR (v ->> 'duplicate')::integer <> 1 OR (v ->> 'valid')::integer <> 2 THEN RAISE EXCEPTION 'Prüfung: %', v; END IF;
    -- Fehlerzeilen blockieren die Übernahme
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_import_apply(%s, false)$q$, v_b), 'IMMO_IMPORT_HAS_ERRORS');
    -- Vorschau schreibt nichts
    UPDATE import_batches_immo SET options = '{"skip_errors":true}'::jsonb WHERE id = v_b;
    v := immo_import_apply(v_b, true);
    IF (v ->> 'insert')::integer <> 2 OR (v ->> 'dry_run')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'Vorschau: %', v; END IF;
    SELECT count(*) INTO v_n FROM buildings_immo WHERE name LIKE 'P5 Importhaus%';
    IF v_n <> 0 THEN RAISE EXCEPTION 'Vorschau hat geschrieben'; END IF;
    -- Übernahme
    v := immo_import_apply(v_b, false);
    SELECT count(*) INTO v_n FROM buildings_immo WHERE name LIKE 'P5 Importhaus%';
    IF v_n <> 2 THEN RAISE EXCEPTION 'Übernahme: % Häuser', v_n; END IF;
    IF (SELECT status_code FROM import_batches_immo WHERE id = v_b) NOT IN ('applied', 'partially_applied') THEN RAISE EXCEPTION 'Status'; END IF;
    -- zweite Übernahme gesperrt
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_import_apply(%s, false)$q$, v_b), 'IMMO_IMPORT_STATUS');

    -- Dublette gegen Bestand in neuem Lauf
    v := immo_import_start('buildings', v_fmt, v_map, 'hash-p5-geb-2', NULL, NULL);
    v_b2 := (v ->> 'batch_id')::integer;
    PERFORM immo_import_load(v_b2, '[{"Haus":"P5 Importhaus A","Straße":"Beispielstraße 1","Baujahr":"1990","PLZ":"15370"}]'::jsonb);
    v := immo_import_validate(v_b2);
    IF (v ->> 'duplicate')::integer <> 1 THEN RAISE EXCEPTION 'Bestandsdublette: %', v; END IF;

    -- Einheiten in das importierte Haus, mit Katalogprüfung
    v := immo_import_start('units', v_fmt, NULL, 'hash-p5-units-1', NULL, NULL);
    v_b2 := (v ->> 'batch_id')::integer;
    PERFORM immo_import_load(v_b2, '[{"building_name":"P5 Importhaus A","unit_no":"1","name":"Wohnung 1","unit_type_code":"apartment","living_area":"55.5"},
                                     {"building_name":"P5 Importhaus A","unit_no":"2","name":"Wohnung 2","unit_type_code":"ungueltig"}]'::jsonb);
    v := immo_import_validate(v_b2);
    IF (v ->> 'error')::integer <> 1 THEN RAISE EXCEPTION 'Katalogfehler erwartet: %', v; END IF;
    UPDATE import_batches_immo SET options = '{"skip_errors":true}'::jsonb WHERE id = v_b2;
    PERFORM immo_import_apply(v_b2, false);
    IF NOT EXISTS (SELECT 1 FROM units_immo WHERE unit_no = '1' AND note = 'Import ' || v_b2) THEN RAISE EXCEPTION 'Einheit fehlt'; END IF;

    -- Rücknahme: Einheiten zuerst, dann Häuser; mit abhängigem Vorgang bleibt alles stehen
    v := immo_import_rollback(v_b);
    -- Häuser tragen Einheiten -> gesperrt
    IF (v ->> 'ok')::boolean IS NOT FALSE OR v ->> 'code' <> 'IMMO_IMPORT_ROLLBACK_BLOCKED' THEN RAISE EXCEPTION 'Rücknahme gesperrt erwartet: %', v; END IF;
    SELECT count(*) INTO v_n FROM buildings_immo WHERE name LIKE 'P5 Importhaus%';
    IF v_n <> 2 THEN RAISE EXCEPTION 'Sperre hat trotzdem gelöscht'; END IF;
    v := immo_import_rollback(v_b2);
    IF (v ->> 'ok')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'Rücknahme Einheiten: %', v; END IF;
    v := immo_import_rollback(v_b);
    IF (v ->> 'ok')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'Rücknahme Häuser: %', v; END IF;
    SELECT count(*) INTO v_n FROM buildings_immo WHERE name LIKE 'P5 Importhaus%';
    IF v_n <> 0 THEN RAISE EXCEPTION 'Häuser nach Rücknahme: %', v_n; END IF;
    -- Rücknahme zweimal nicht möglich; gleiche Datei danach wieder zulässig
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_import_rollback(%s)$q$, v_b), 'IMMO_IMPORT_STATUS');
    v := immo_import_start('buildings', v_fmt, v_map, 'hash-p5-geb-1', NULL, NULL);
    IF (v ->> 'existing')::boolean THEN RAISE EXCEPTION 'nach Rücknahme neuer Lauf erwartet'; END IF;

    -- Zielart ohne Übernahmefunktion
    v := immo_import_start('cost_items', v_fmt, NULL, 'hash-p5-cost-1', NULL, NULL);
    v_b := (v ->> 'batch_id')::integer;
    UPDATE import_batches_immo SET status_code = 'ready' WHERE id = v_b;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_import_apply(%s, true)$q$, v_b), 'IMMO_NOT_IMPLEMENTED');

    -- Lesen und Listen
    v := immo_import_batch_get(v_b);
    IF v #>> '{batch,target_kind_code}' <> 'cost_items' THEN RAISE EXCEPTION 'batch_get: %', v; END IF;
    IF jsonb_array_length(immo_import_kinds()) < 9 THEN RAISE EXCEPTION 'kinds'; END IF;
    IF jsonb_array_length(immo_import_mapping_list('buildings')) < 1 THEN RAISE EXCEPTION 'mapping_list'; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_import_batch_get(-1)$q$, 'IMMO_NOT_FOUND');
    -- Parser: Dezimalkomma, Datum
    IF immo_import_parse_value('1.234,50 €', 'number', ',', NULL) ->> 'value' <> '1234.5' THEN RAISE EXCEPTION 'Zahl'; END IF;
    IF immo_import_parse_value('31.02.2020', 'date', ',', 'dd.MM.yyyy') ->> 'ok' <> 'false' THEN RAISE EXCEPTION 'Datum ungültig'; END IF;
    IF immo_import_parse_value('15.03.2020', 'date', ',', 'dd.MM.yyyy') ->> 'value' <> '2020-03-15' THEN RAISE EXCEPTION 'Datum'; END IF;
    RAISE NOTICE 'OK 608-plattform-import';
END $$;
ROLLBACK;
