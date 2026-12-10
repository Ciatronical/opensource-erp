-- 945-v2-setup-robust.sql: Prüfung v2: immo_setup_building. Ein Teilfehler rollt alles zurück (alle Tabellen gleich viele Zeilen wie vorher), die Vorschau (dry_run) schreibt
-- wirklich nichts (Zeilenzahlen aller Tabellen vorher und nachher gleich), eine riesige Nutzlast (200 Einheiten mit Verträgen) läuft in vertretbarer Zeit,
-- die Wiederholung legt nichts doppelt an.
-- Frei erfundene Daten ohne echte Namen, Adressen oder Kontonummern.
\set VERBOSITY terse
BEGIN;
-- Zeilenzahlen aller Tabellen
CREATE FUNCTION pg_temp.snap() RETURNS jsonb LANGUAGE sql AS $f$
    SELECT jsonb_object_agg(c.relname, (xpath('/row/c/text()', query_to_xml(format('SELECT count(*) AS c FROM %I', c.relname), false, true, '')))[1]::text::bigint)
      FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r'
$f$;
CREATE FUNCTION pg_temp.diff(a jsonb, b jsonb) RETURNS text LANGUAGE sql AS $f$
    SELECT COALESCE(string_agg(k || ' ' || COALESCE(a ->> k, '0') || '->' || COALESCE(b ->> k, '0'), ', '), '') FROM (SELECT jsonb_object_keys(a) k UNION SELECT jsonb_object_keys(b)) x WHERE (a ->> k) IS DISTINCT FROM (b ->> k)
$f$;
-- Nutzlast eines Hauses mit n Einheiten, je mit Vertrag, Vorauszahlung und Wohnungszähler
CREATE FUNCTION pg_temp.payload(p_tag text, p_n integer, p_year integer DEFAULT 2026) RETURNS jsonb LANGUAGE sql AS $f$
    SELECT jsonb_build_object('tag', p_tag, 'effective_from', (p_year || '-01-01'),
      'owner', jsonb_build_object('name', 'Muster Verwaltung ' || p_tag, 'code', p_tag || '-OWN'),
      'plot', jsonb_build_object('name', 'Grundstück ' || p_tag, 'street', 'Musterweg 1', 'city', 'Musterstadt', 'parcels', jsonb_build_array(jsonb_build_object('parcel_no', p_tag || '/1', 'area_m2', 800))),
      'building', jsonb_build_object('code', p_tag || '-H1', 'name', 'Haus ' || p_tag, 'building_type_code', 'apartment_building', 'street', 'Musterweg 1', 'city', 'Musterstadt', 'year_built', 1990,
        'units', (SELECT jsonb_agg(jsonb_build_object('ref', 'W' || i, 'name', 'Wohnung ' || i, 'unit_no', i::text, 'unit_type_code', 'apartment', 'living_area', 40 + (i % 7) * 5, 'billing_area', 40 + (i % 7) * 5, 'persons', 1 + i % 3,
                   'lease', jsonb_build_object('contract_no', p_tag || '-MV-' || i, 'valid_from', (p_year || '-01-01'), 'rent_net', 400 + i, 'tenants', jsonb_build_array(jsonb_build_object('name', 'Mieter ' || i)),
                      'prepayments', jsonb_build_array(jsonb_build_object('settlement_kind', 'operating_costs', 'amount', 100 + i % 20)))) ORDER BY i) FROM generate_series(1, p_n) i),
        'media', jsonb_build_array(jsonb_build_object('medium', 'electricity', 'main', jsonb_build_object('key', p_tag || '-ELT-H', 'serial_no', p_tag || '-E-H', 'initial_reading', jsonb_build_object('date', ((p_year - 1) || '-12-31'), 'value', 10000)),
            'unit_meters', (SELECT jsonb_agg(jsonb_build_object('unit', 'W' || i, 'key', p_tag || '-ELT-W' || i, 'serial_no', p_tag || '-E-W' || i, 'initial_reading', jsonb_build_object('date', ((p_year - 1) || '-12-31'), 'value', 100 + i)) ORDER BY i) FROM generate_series(1, p_n) i))),
        'cost_types', jsonb_build_array('property_tax', 'chimney_sweep')))
$f$;
DO $$
DECLARE
    v_b jsonb; v_a jsonb; v jsonb; v_pl jsonb; v_t timestamptz; v_d text; v_n integer := 0; v_bad text := ''; k text; v_raised boolean; v_msg text; i integer;
    v_var jsonb[];
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    -- 1. Vorschau schreibt nichts (auch bei Wiederholung und mit Fehlern in der Vorschau)
    v_pl := pg_temp.payload('S945', 6) || '{"dry_run":true}';
    v_b := pg_temp.snap();
    v := immo_setup_building(v_pl);
    v_a := pg_temp.snap();
    IF v ->> 'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Vorschau scheitert: %', left(v::text, 300); END IF;
    v_d := pg_temp.diff(v_b, v_a);
    IF v_d <> '' THEN RAISE EXCEPTION 'Vorschau hat geschrieben: %', v_d; END IF;
    v := immo_api('immo_api_setup_building', v_pl, 1119);
    v_d := pg_temp.diff(v_a, pg_temp.snap());
    IF v_d <> '' THEN RAISE EXCEPTION 'Vorschau über die API hat geschrieben: %', v_d; END IF;
    RAISE NOTICE 'OK 945.1 Vorschau schreibt nichts (%, Tabellen verglichen)', (SELECT count(*) FROM jsonb_object_keys(v_b));

    -- 2. Teilfehler am Ende der Anlage: nichts bleibt zurück
    v_var := ARRAY[
        pg_temp.payload('S945F1', 3) #- '{building,units,2,lease,tenants}',
        jsonb_set(pg_temp.payload('S945F2', 3), '{building,units,2,lease,valid_from}', '"kein-datum"'),
        jsonb_set(pg_temp.payload('S945F3', 3), '{building,units,2,lease,prepayments,0,amount}', '"viel"'),
        jsonb_set(pg_temp.payload('S945F4', 3), '{building,units,2,living_area}', '"x"'),
        jsonb_set(pg_temp.payload('S945F5', 3), '{building,cost_types}', '["property_tax", "gibt_es_nicht"]'),
        jsonb_set(pg_temp.payload('S945F6', 3), '{building,media,0,unit_meters,2,initial_reading,value}', '"x"'),
        jsonb_set(pg_temp.payload('S945F7', 3), '{building,media,0,unit_meters,2,unit}', '"W99"'),
        jsonb_set(pg_temp.payload('S945F8', 3), '{building,units,2,unit_type_code}', '"gibt_es_nicht"'),
        jsonb_set(pg_temp.payload('S945F9', 3), '{building,units}', '[{"ref":"W1","name":"A","unit_no":"1"},"x",5,null]'),
        pg_temp.payload('S945F10', 3) || '{"plot":{"parcels":"x"}}',
        pg_temp.payload('S945F11', 3) || '{"bank_accounts":[{"iban":"kein iban","purpose_code":"general"}]}',
        pg_temp.payload('S945F12', 3) || '{"effective_from":"2026-13-45"}'
    ];
    FOREACH v_pl IN ARRAY v_var LOOP
        v_n := v_n + 1;
        v_b := pg_temp.snap();
        v_raised := false;
        BEGIN
            v := immo_setup_building(v_pl);
        EXCEPTION WHEN OTHERS THEN
            v_raised := true; v_msg := SQLERRM;
            IF v_msg NOT LIKE 'IMMO\_%' THEN v_bad := v_bad || 'Variante ' || v_n || ': Rohfehler ' || left(v_msg, 120) || E'\n'; END IF;
        END;
        v_d := pg_temp.diff(v_b, pg_temp.snap());
        IF v_raised AND v_d <> '' THEN v_bad := v_bad || 'Variante ' || v_n || ' (' || v_msg || '): Teilfehler hinterlässt Zeilen: ' || left(v_d, 300) || E'\n'; END IF;
        IF NOT v_raised THEN RAISE NOTICE 'hinweis: Variante % läuft ohne Fehler durch (Klärungspunkt oder Annahme): %', v_n, left(v::text, 80); END IF;
    END LOOP;
    -- Fehler mitten im Ablauf, den nur eine Datenbankregel auslöst: ein Schlüsselwert, der erst beim Schreiben scheitert
    v_b := pg_temp.snap();
    BEGIN
        PERFORM immo_setup_building(jsonb_set(pg_temp.payload('S945X', 3), '{building,units,1,name}', to_jsonb(repeat('x', 5000))));
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE 'IMMO\_%' THEN v_bad := v_bad || 'langer Name: Rohfehler ' || left(SQLERRM, 100) || E'\n'; END IF;
    END;
    v_d := pg_temp.diff(v_b, pg_temp.snap());
    IF v_d <> '' AND NOT EXISTS (SELECT 1 FROM owners_immo WHERE code = 'S945X-OWN') THEN v_bad := v_bad || 'langer Name: Zeilen ohne Eigentümer ' || left(v_d, 200) || E'\n'; END IF;
    IF v_bad <> '' THEN RAISE EXCEPTION E'Teilfehler:\n%', v_bad; END IF;
    RAISE NOTICE 'OK 945.2 Teilfehler: % Fehlvarianten, nach jedem Fehler sind alle Tabellen unverändert, nie ein Rohfehler', v_n;

    -- IBAN: ungültige Angaben werden gemeldet statt still übernommen
    IF immo_s3_iban_ok('DE89' || ' 3704 0044 0532 ' || '0130 00') IS NOT TRUE OR immo_s3_iban_ok('DE00 0000 0000 0000 0000 00') OR immo_s3_iban_ok('kein iban') OR immo_s3_iban_ok(NULL) OR immo_s3_iban_ok('DE89' || '370400440532013001') THEN
        RAISE EXCEPTION 'IBAN-Prüfung falsch';
    END IF;
    v := immo_setup_building(pg_temp.payload('S945I', 2) || '{"bank_accounts":[{"iban":"kein iban","purpose_code":"general"}]}');
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'warnings') w WHERE w ->> 'code' = 'iban_invalid') THEN RAISE EXCEPTION 'ungültige IBAN ohne Hinweis: %', left(v::text, 300); END IF;
    RAISE NOTICE 'OK 945.2b ungültige IBAN wird gemeldet (iban_invalid)';

    -- 3. riesige Nutzlast: 200 Einheiten mit Vertrag, Vorauszahlung und Zähler; Wiederholung ohne Neuanlage
    v_pl := pg_temp.payload('S945G', 200);
    v_t := clock_timestamp();
    v := immo_setup_building(v_pl);
    IF v ->> 'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION '200 Einheiten: %', left(v::text, 300); END IF;
    RAISE NOTICE '945.3 200 Einheiten angelegt in % ms', round(extract(epoch FROM clock_timestamp() - v_t) * 1000);
    IF clock_timestamp() - v_t > interval '120 seconds' THEN RAISE EXCEPTION '200 Einheiten zu langsam: %', clock_timestamp() - v_t; END IF;
    IF (SELECT count(*) FROM units_immo u JOIN buildings_immo b ON b.id = u.building_id WHERE b.code = 'S945G-H1') <> 200 THEN RAISE EXCEPTION 'nicht 200 Einheiten'; END IF;
    IF (SELECT count(*) FROM contracts_immo WHERE contract_no LIKE 'S945G-MV-%') <> 200 THEN RAISE EXCEPTION 'nicht 200 Verträge'; END IF;
    v_b := pg_temp.snap();
    v_t := clock_timestamp();
    v := immo_setup_building(v_pl);
    v_d := pg_temp.diff(v_b - 'compliance_runs_immo' - 'audit_logs_immo', pg_temp.snap() - 'compliance_runs_immo' - 'audit_logs_immo');   -- Prüfläufe und Protokoll sind Verlauf, keine Stammdaten
    IF v_d <> '' THEN RAISE EXCEPTION 'Wiederholung legt doppelt an: %', left(v_d, 400); END IF;
    RAISE NOTICE 'OK 945.3 200 Einheiten: Anlage und Wiederholung (% ms) ohne Doppelanlage', round(extract(epoch FROM clock_timestamp() - v_t) * 1000);
    -- Vorschau der riesigen Nutzlast schreibt ebenfalls nichts
    v_b := pg_temp.snap();
    v := immo_setup_building(pg_temp.payload('S945H', 200) || '{"dry_run":true}');
    v_d := pg_temp.diff(v_b, pg_temp.snap());
    IF v_d <> '' THEN RAISE EXCEPTION 'Vorschau (200 Einheiten) hat geschrieben: %', left(v_d, 300); END IF;
    RAISE NOTICE 'OK 945.4 Vorschau mit 200 Einheiten schreibt nichts';
END $$;
ROLLBACK;
