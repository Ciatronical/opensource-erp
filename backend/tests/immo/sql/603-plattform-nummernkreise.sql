-- 603-plattform-nummernkreise.sql: Paket 5, Nummernkreise (lückenlos, Vorschau, Rücksetzmodi, Eigentümer/Haus, Stornierung, Pflege)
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
    v jsonb; v_n text; v_party integer; v_o1 integer; v_o2 integer; v_bld integer; v_cnt integer;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_party;
    INSERT INTO owners_immo (party_id, code, short_name, valid_from) VALUES (v_party, 'EIN', 'Beispiel Eins', DATE '2020-01-01') RETURNING id INTO v_o1;
    INSERT INTO owners_immo (party_id, code, short_name, valid_from) VALUES (v_party, NULL, 'Beispiel Zwei', DATE '2020-01-01') RETURNING id INTO v_o2;
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('HAUS7', 'Testhaus', 'apartment_building', DATE '2020-01-01') RETURNING id INTO v_bld;

    -- Normalfall: jährlich zurücksetzend (Seed settlement: NK-{YYYY}-{N4})
    IF immo_number_preview('settlement', NULL, NULL, DATE '2026-05-01') <> 'NK-2026-0001' THEN RAISE EXCEPTION 'Vorschau 1: %', immo_number_preview('settlement', NULL, NULL, DATE '2026-05-01'); END IF;
    IF immo_number_preview('settlement', NULL, NULL, DATE '2026-05-01') <> 'NK-2026-0001' THEN RAISE EXCEPTION 'Vorschau verbraucht'; END IF;
    v_n := immo_next_number('settlement', 'settlement', NULL, NULL, NULL, DATE '2026-05-01');
    IF v_n <> 'NK-2026-0001' THEN RAISE EXCEPTION 'erste Nummer: %', v_n; END IF;
    IF immo_next_number('settlement', NULL, NULL, NULL, NULL, DATE '2026-06-01') <> 'NK-2026-0002' THEN RAISE EXCEPTION 'zweite Nummer'; END IF;
    IF immo_number_preview('settlement', NULL, NULL, DATE '2026-07-01') <> 'NK-2026-0003' THEN RAISE EXCEPTION 'Vorschau nach Vergabe'; END IF;
    -- neues Jahr setzt zurück
    IF immo_next_number('settlement', NULL, NULL, NULL, NULL, DATE '2027-01-02') <> 'NK-2027-0001' THEN RAISE EXCEPTION 'Jahreswechsel'; END IF;
    -- Fassung des Dokuments 99
    IF immo_next_number('settlement', NULL::integer, DATE '2026-08-01') <> 'NK-2026-0003' THEN RAISE EXCEPTION 'Fassung 99'; END IF;

    -- Lückenlos: ein Rollback nimmt die Nummer zurück
    BEGIN
        PERFORM immo_next_number('contract', 'contract', NULL, NULL, NULL, DATE '2026-05-01');   -- V-0001
        RAISE EXCEPTION 'abbruch_absichtlich';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM <> 'abbruch_absichtlich' THEN RAISE; END IF;
    END;
    IF immo_next_number('contract', 'contract', 7, NULL, NULL, DATE '2026-05-01') <> 'V-0001' THEN RAISE EXCEPTION 'Nummer nach Rollback nicht wieder frei'; END IF;
    IF NOT EXISTS (SELECT 1 FROM issued_numbers_immo WHERE range_code = 'contract' AND formatted = 'V-0001' AND entity_type = 'contract' AND entity_id = 7) THEN RAISE EXCEPTION 'issued_numbers'; END IF;
    -- fortlaufend ohne Rücksetzen (never)
    IF immo_next_number('contract', NULL, NULL, NULL, NULL, DATE '2031-01-01') <> 'V-0002' THEN RAISE EXCEPTION 'never'; END IF;

    -- je Eigentümer und Jahr (Seed owner_statement ohne {OWNER} im Muster): getrennte Zähler, eindeutige Liste
    IF immo_next_number('owner_statement', NULL, NULL, v_o1, NULL, DATE '2026-03-01') <> 'EA-2026-001' THEN RAISE EXCEPTION 'EA Eigentümer 1'; END IF;
    IF immo_next_number('owner_statement', NULL, NULL, v_o2, NULL, DATE '2026-03-01') <> 'EA-2026-001' THEN RAISE EXCEPTION 'EA Eigentümer 2 beginnt bei 1'; END IF;
    IF immo_next_number('owner_statement', NULL, NULL, v_o1, NULL, DATE '2026-04-01') <> 'EA-2026-002' THEN RAISE EXCEPTION 'EA Eigentümer 1 zweite'; END IF;
    IF NOT EXISTS (SELECT 1 FROM number_counters_immo c JOIN number_ranges_immo r ON r.id = c.range_id WHERE r.code = 'owner_statement' AND c.counter_key = '2026|owner:' || v_o1 AND c.last_value = 2) THEN
        RAISE EXCEPTION 'Zählerschlüssel';
    END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_next_number('owner_statement', NULL, NULL, NULL, NULL, DATE '2026-03-01')$q$, 'IMMO_OWNER_REQUIRED');
    -- der Fehlversuch hat nichts verbraucht
    IF immo_number_preview('owner_statement', v_o2, NULL, DATE '2026-03-01') <> 'EA-2026-002' THEN RAISE EXCEPTION 'Fehlversuch verbrauchte Nummer'; END IF;

    -- Eigener Kreis mit {OWNER}, Haus, Monat
    v := immo_number_range_save('rg_test', 'RG-{OWNER}-{YY}{MM}-{N3}', 'monthly', NULL, 100, DATE '2026-01-01', 'Rechnungen', NULL, 5);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'save: %', v; END IF;
    IF immo_next_number('rg_test', NULL, NULL, v_o1, NULL, DATE '2026-03-15') <> 'RG-EIN-2603-100' THEN RAISE EXCEPTION 'Start 100: %', immo_number_preview('rg_test', v_o1, NULL, DATE '2026-03-15'); END IF;
    IF immo_next_number('rg_test', NULL, NULL, v_o1, NULL, DATE '2026-03-20') <> 'RG-EIN-2603-105' THEN RAISE EXCEPTION 'Schritt 5'; END IF;
    IF immo_next_number('rg_test', NULL, NULL, v_o1, NULL, DATE '2026-04-01') <> 'RG-EIN-2604-100' THEN RAISE EXCEPTION 'Monatswechsel'; END IF;
    -- {OWNER} ohne Kürzel: Id
    IF immo_next_number('rg_test', NULL, NULL, v_o2, NULL, DATE '2026-03-15') <> 'RG-' || v_o2 || '-2603-110' THEN RAISE EXCEPTION 'OWNER ohne Kürzel'; END IF;
    v := immo_number_range_save('haus_test', 'H-{BUILDING}-{N2}', 'per_building', NULL, 1, DATE '2026-01-01');
    IF immo_next_number('haus_test', NULL, NULL, NULL, v_bld, DATE '2026-03-15') <> 'H-HAUS7-01' THEN RAISE EXCEPTION 'Haus'; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_next_number('haus_test', NULL, NULL, NULL, NULL, DATE '2026-03-15')$q$, 'IMMO_BUILDING_REQUIRED');

    -- Eigentümerzeile vor allgemeiner Zeile
    PERFORM immo_number_range_save('settlement', 'AB-{YYYY}-{N3}', 'yearly', v_o1, 1, DATE '2026-01-01');
    IF immo_next_number('settlement', NULL, NULL, NULL, NULL, DATE '2026-09-01') <> 'NK-2026-0004' THEN RAISE EXCEPTION 'allgemeiner Kreis ohne Eigentümer'; END IF;
    IF immo_next_number('settlement', NULL, NULL, v_o1, NULL, DATE '2026-09-01') <> 'AB-2026-001' THEN RAISE EXCEPTION 'Eigentümerkreis'; END IF;

    -- Stornieren: bleibt belegt, wird markiert, nie wiederverwendet
    v := immo_void_number('settlement', 'NK-2026-0001', 'Fehlbuchung, Beleg storniert');
    IF NOT (v ->> 'is_void')::boolean OR NOT (SELECT is_void FROM issued_numbers_immo WHERE formatted = 'NK-2026-0001') THEN RAISE EXCEPTION 'void'; END IF;
    IF immo_next_number('settlement', NULL, NULL, NULL, NULL, DATE '2026-10-01') = 'NK-2026-0001' THEN RAISE EXCEPTION 'Nummer wiederverwendet'; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_void_number('settlement', 'NK-2026-0001', '')$q$, 'IMMO_REASON_REQUIRED');
    PERFORM pg_temp.expect_fail($q$SELECT immo_void_number('settlement', 'NK-9999-0001', 'gibt es nicht')$q$, 'IMMO_NOT_FOUND');
    -- Stornierung eines Eigentümer-Kreises ohne OWNER im Muster über den Grundcode
    v := immo_void_number('owner_statement', 'EA-2026-002', 'Doppelt erstellt');
    IF NOT (v ->> 'is_void')::boolean THEN RAISE EXCEPTION 'void owner_statement'; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_void_number('owner_statement', 'EA-2026-001', 'mehrdeutig')$q$, 'IMMO_AMBIGUOUS');

    -- Fehlerfälle
    PERFORM pg_temp.expect_fail($q$SELECT immo_next_number('gibt_es_nicht', NULL, NULL, NULL, NULL, CURRENT_DATE)$q$, 'IMMO_NUMBER_RANGE_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_next_number('settlement', NULL, NULL, NULL, NULL, DATE '1999-01-01')$q$, 'IMMO_NUMBER_RANGE_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_number_range_save('x_test', 'OHNE-LAUFNUMMER', 'yearly', NULL, 1, CURRENT_DATE)$q$, 'IMMO_PATTERN_INVALID');
    PERFORM pg_temp.expect_fail($q$SELECT immo_number_range_save('x_test', 'X-{N3}', 'yearly', NULL, 1, CURRENT_DATE)$q$, 'IMMO_PATTERN_INVALID');
    PERFORM pg_temp.expect_fail($q$SELECT immo_number_range_save('x_test', 'X-{YYYY}-{FOO}-{N3}', 'yearly', NULL, 1, CURRENT_DATE)$q$, 'IMMO_PATTERN_INVALID');
    PERFORM pg_temp.expect_fail($q$SELECT immo_number_range_save('x_test', 'X-{YYYY}-{N3}', 'gibt_es_nicht', NULL, 1, CURRENT_DATE)$q$, 'IMMO_RESET_MODE_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_number_range_save('X Test', 'X-{YYYY}-{N3}', 'yearly', NULL, 1, CURRENT_DATE)$q$, 'IMMO_PARAM');
    -- Muster und Modus eines benutzten Kreises sind fest
    PERFORM pg_temp.expect_fail($q$SELECT immo_number_range_save('rg_test', 'ANDERS-{OWNER}-{YY}{MM}-{N3}', 'monthly', NULL, 100, DATE '2026-01-01')$q$, 'IMMO_NUMBER_RANGE_IN_USE');
    -- späterer Beginn beendet den alten Kreis; alte Daten bleiben abrufbar
    PERFORM immo_number_range_save('rg_test', 'RE-{OWNER}-{YY}{MM}-{N3}', 'monthly', NULL, 1, DATE '2027-01-01');
    IF immo_next_number('rg_test', NULL, NULL, v_o1, NULL, DATE '2027-01-10') <> 'RE-EIN-2701-001' THEN RAISE EXCEPTION 'neuer Kreis ab 2027'; END IF;
    IF immo_next_number('rg_test', NULL, NULL, v_o1, NULL, DATE '2026-04-10') <> 'RG-EIN-2604-105' THEN RAISE EXCEPTION 'alter Kreis im Altjahr'; END IF;

    -- Liste
    v := immo_number_range_list();
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v) e WHERE e ->> 'code' = 'rg_test' AND (e ->> 'issued_count')::integer >= 1) THEN RAISE EXCEPTION 'Liste'; END IF;

    RAISE NOTICE 'OK 603-plattform-nummernkreise';
END
$$;
ROLLBACK;
