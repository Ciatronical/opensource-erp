-- 000-schema.sql: Grundprüfungen der eingespielten company_schema.sql der Erweiterung immo
-- Läuft in BEGIN ... ROLLBACK (verändert nichts). Meldung bei Erfolg: NOTICE 'OK 000-schema'.
BEGIN;
DO $$
DECLARE
    v_n integer;
    v_t text;
BEGIN
    -- 1. Tabellen, Kommentare, Indizes
    SELECT count(*) INTO v_n FROM pg_tables WHERE schemaname = 'public' AND tablename LIKE '%\_immo';
    IF v_n < 572 THEN RAISE EXCEPTION 'Erwartet mindestens 572 Tabellen _immo, gefunden %', v_n; END IF;

    SELECT string_agg(c.relname, ', ') INTO v_t FROM pg_class c
     WHERE c.relkind = 'r' AND c.relnamespace = 'public'::regnamespace AND c.relname LIKE '%\_immo'
       AND obj_description(c.oid, 'pg_class') IS NULL;
    IF v_t IS NOT NULL THEN RAISE EXCEPTION 'Tabellen ohne Tabellenkommentar: %', left(v_t, 300); END IF;

    SELECT count(*) INTO v_n FROM pg_indexes WHERE schemaname = 'public' AND tablename LIKE '%\_immo' AND indexname NOT LIKE '%\_pkey';
    IF v_n < 931 THEN RAISE EXCEPTION 'Erwartet mindestens 931 Indizes (ohne Primärschlüssel), gefunden %', v_n; END IF;

    SELECT count(*) INTO v_n FROM pg_description d JOIN pg_class c ON c.oid = d.objoid AND d.classoid = 'pg_class'::regclass
     WHERE c.relnamespace = 'public'::regnamespace AND c.relname LIKE '%\_immo' AND d.objsubid > 0;
    IF v_n < 7000 THEN RAISE EXCEPTION 'Zu wenige Spaltenkommentare: %', v_n; END IF;

    -- 2. Funktionen, Sichten, Trigger
    SELECT count(*) INTO v_n FROM pg_proc WHERE proname LIKE 'immo\_%' AND pronamespace = 'public'::regnamespace;
    IF v_n < 19 THEN RAISE EXCEPTION 'Erwartet mindestens 19 Funktionen immo_*, gefunden %', v_n; END IF;
    FOREACH v_t IN ARRAY ARRAY['parties_current_immo', 'contract_items_current_immo', 'unit_metrics_current_immo',
                               'units_status_today_immo', 'contract_object_conflicts_immo', 'building_owners_immo', 'settlement_deliveries_immo'] LOOP
        IF to_regclass(v_t) IS NULL THEN RAISE EXCEPTION 'Sicht % fehlt', v_t; END IF;
    END LOOP;
    SELECT count(*) INTO v_n FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
     WHERE NOT t.tgisinternal AND c.relname LIKE '%\_immo' AND t.tgname LIKE 'trg\_%\_touch';
    IF v_n < 190 THEN RAISE EXCEPTION 'Zu wenige Zeitstempel-Trigger: %', v_n; END IF;
    SELECT count(*) INTO v_n FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
     WHERE NOT t.tgisinternal AND c.relname LIKE '%\_immo' AND t.tgname LIKE 'trg\_%\_cleanup';
    IF v_n < 50 THEN RAISE EXCEPTION 'Zu wenige Aufräum-Trigger (immo_cleanup_entity_refs): %', v_n; END IF;

    -- 3. Stammdaten-Stichproben (Mindestzahlen der Endfassung)
    FOR v_t, v_n IN SELECT * FROM (VALUES ('entity_types_immo', 100), ('legal_params_immo', 140), ('compliance_rules_immo', 180),
                                          ('recommendation_rules_immo', 60), ('measure_units_immo', 20), ('quantity_kinds_immo', 10),
                                          ('regions_immo', 10), ('contract_types_immo', 5), ('metric_types_immo', 5)) AS x(t, n)
    LOOP
        IF (xpath('/row/c/text()', query_to_xml(format('SELECT count(*) AS c FROM %I', v_t), false, true, '')))[1]::text::integer < v_n THEN
            RAISE EXCEPTION 'Tabelle % hat weniger als % Seed-Zeilen', v_t, v_n;
        END IF;
    END LOOP;
    -- jeder Entitätstyp zeigt auf eine vorhandene Tabelle (oder ERP-Kerntabelle)
    SELECT string_agg(code || '->' || table_name, ', ') INTO v_t FROM entity_types_immo WHERE table_name IS NOT NULL AND to_regclass(table_name) IS NULL;
    IF v_t IS NOT NULL THEN RAISE EXCEPTION 'Entitätstypen mit unbekannter Tabelle: %', left(v_t, 300); END IF;
    -- Rechtswerte: verified nur mit Quelle (Gesetz oder URL)
    SELECT count(*) INTO v_n FROM legal_params_immo WHERE is_system AND status_code = 'verified' AND COALESCE(legal_ref, '') = '' AND COALESCE(source_url, '') = '';
    IF v_n > 0 THEN RAISE EXCEPTION '% Rechtsparameter verified ohne Quelle', v_n; END IF;

    -- 4. Selbsttest der Plattform, falls vorhanden
    IF to_regproc('immo_platform_selfcheck()') IS NOT NULL THEN
        EXECUTE 'SELECT immo_platform_selfcheck()';
    END IF;

    -- 5. Sequenzen sind angeglichen: nächste id > max(id) in den Seed-Tabellen mit serial-Schlüssel
    FOR v_t IN SELECT table_name FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name LIKE '%\_immo' AND column_name = 'id' AND column_default LIKE 'nextval(%'
    LOOP
        IF (xpath('/row/c/text()', query_to_xml(format('SELECT COALESCE(max(id), 0) AS c FROM %I', v_t), false, true, '')))[1]::text::bigint
           > 0 THEN
            EXECUTE format('SELECT nextval(pg_get_serial_sequence(%L, %L))', v_t, 'id') INTO v_n;
            IF v_n <= (xpath('/row/c/text()', query_to_xml(format('SELECT COALESCE(max(id), 0) AS c FROM %I', v_t), false, true, '')))[1]::text::bigint THEN
                RAISE EXCEPTION 'Sequenz von % liegt hinter max(id)', v_t;
            END IF;
        END IF;
    END LOOP;
    RAISE NOTICE 'OK 000-schema';
END
$$;
ROLLBACK;
