-- 281-setup-dryrun-wiederholung.sql: dry_run ändert nichts, Wiederholung legt nichts doppelt an
-- Frei erfundene Daten ohne echte Namen, Adressen oder Kontonummern.
-- Frei erfundene Daten ohne echte Namen, Adressen oder Kontonummern.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.assert_eq(p_name text, p_actual anyelement, p_expected anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_actual IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'FAIL %: erwartet %, erhalten %', p_name, p_expected, p_actual; END IF;
END $f$;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN EXECUTE p_sql; EXCEPTION WHEN OTHERS THEN
        IF position(p_fragment IN SQLERRM) = 0 THEN RAISE EXCEPTION 'falsche Meldung: % (erwartet %)', SQLERRM, p_fragment; END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'kein Fehler, erwartet %', p_fragment;
END $f$;
-- Ablesung über den Messstellencode im Haus
CREATE FUNCTION pg_temp.rd(p_code text, p_date date, p_val numeric, p_kind text DEFAULT 'read') RETURNS void LANGUAGE plpgsql AS $f$
DECLARE v_reg integer;
BEGIN
    SELECT r.id INTO v_reg FROM meter_registers_immo r JOIN meter_devices_immo d ON d.id = r.device_id JOIN meter_points_immo m ON m.id = d.meter_point_id
     WHERE m.code = p_code AND d.valid_from <= p_date AND (d.valid_to IS NULL OR d.valid_to >= p_date) ORDER BY d.valid_from DESC, r.is_primary DESC, r.id LIMIT 1;
    IF v_reg IS NULL THEN RAISE EXCEPTION 'kein Register für %', p_code; END IF;
    PERFORM immo_save_reading(jsonb_build_object('register_id', v_reg, 'reading_date', p_date, 'value', p_val, 'reading_kind_code', p_kind));
END $f$;
CREATE FUNCTION pg_temp.pid(p_code text) RETURNS integer LANGUAGE sql AS $f$ SELECT id FROM meter_points_immo WHERE code = p_code ORDER BY id DESC LIMIT 1 $f$;
CREATE FUNCTION pg_temp.qty(p_code text, p_from date, p_to date) RETURNS numeric LANGUAGE sql AS $f$ SELECT (immo_point_consumption(pg_temp.pid(p_code), p_from, p_to) ->> 'quantity')::numeric $f$;

CREATE FUNCTION pg_temp.snap() RETURNS jsonb LANGUAGE sql AS $f$
    SELECT jsonb_build_object('owners', (SELECT count(*) FROM owners_immo), 'plots', (SELECT count(*) FROM plots_immo), 'buildings', (SELECT count(*) FROM buildings_immo),
        'units', (SELECT count(*) FROM units_immo), 'points', (SELECT count(*) FROM meter_points_immo), 'devices', (SELECT count(*) FROM meter_devices_immo),
        'terms', (SELECT count(*) FROM meter_terms_immo), 'assign', (SELECT count(*) FROM meter_assignments_immo), 'readings', (SELECT count(*) FROM meter_readings_immo),
        'rules', (SELECT count(*) FROM alloc_rules_immo), 'parts', (SELECT count(*) FROM alloc_rule_parts_immo), 'clar', (SELECT count(*) FROM clarifications_immo),
        'metrics', (SELECT count(*) FROM unit_metrics_immo), 'groups', (SELECT count(*) FROM billing_groups_immo), 'parties', (SELECT count(*) FROM parties_immo), 'usages', (SELECT count(*) FROM unit_usages_immo)) $f$;
DO $$
DECLARE v jsonb; v_s0 jsonb; v_s1 jsonb; v_s2 jsonb; v_p jsonb := $j${"tag":"T281","effective_from":"2024-01-01",
 "owner":{"name":"Beispiel Hausverwaltung T281 GmbH","code":"T281-OWN"},
 "plot":{"name":"Grundstück T281","street":"Beispielweg 1","city":"Beispielstadt","parcels":[{"parcel_no":"T281/1","area_m2":1200}]},
 "building":{"code":"T281-H1","name":"Haus T281","building_type_code":"apartment_building","street":"Beispielweg 1","city":"Beispielstadt","year_built":1985,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"persons":2},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":50,"persons":1},
   {"ref":"G","name":"Gaststätte","unit_no":"3","unit_type_code":"restaurant","usable_area":150}
  ],
  "media":[{"medium":"electricity","main":{"key":"ELT-HAUPT","serial_no":"T281-E-HAUPT","initial_reading":{"date":"2023-12-31","value":100000}},
            "unit_meters":[{"unit":"W1","key":"ELT-W1","serial_no":"T281-E-W1","initial_reading":{"date":"2023-12-31","value":1000}},
                           {"unit":"W2","key":"ELT-W2","serial_no":"T281-E-W2","initial_reading":{"date":"2023-12-31","value":2000}}],
            "rest_to":"G","warn_residual_pct":50}],
  "cost_types":["property_tax","lighting_common"]
 }}$j$::jsonb;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v_s0 := pg_temp.snap();
    -- Vorschau: Ergebnis wie beim Anlegen, aber nichts bleibt zurück
    v := immo_setup_building(v_p || '{"dry_run":true}'::jsonb);
    PERFORM pg_temp.assert_eq('dry ok', v ->> 'ok', 'true');
    PERFORM pg_temp.assert_eq('dry flag', v ->> 'dry_run', 'true');
    PERFORM pg_temp.assert_eq('dry zählt', (v #>> '{created,units}')::integer, 3);
    PERFORM pg_temp.assert_eq('dry unverändert', pg_temp.snap(), v_s0);
    -- auch über opts.dry_run
    v := immo_setup_building(v_p || '{"opts":{"dry_run":true}}'::jsonb);
    PERFORM pg_temp.assert_eq('dry opts', v ->> 'dry_run', 'true');
    PERFORM pg_temp.assert_eq('dry opts unverändert', pg_temp.snap(), v_s0);
    -- Anlegen
    v := immo_setup_building(v_p);
    PERFORM pg_temp.assert_eq('real flag', v ->> 'dry_run', 'false');
    PERFORM pg_temp.assert_eq('real units', (v #>> '{created,units}')::integer, 3);
    v_s1 := pg_temp.snap();
    IF v_s1 = v_s0 THEN RAISE EXCEPTION 'Anlegen hat nichts angelegt'; END IF;
    -- Wiederholung: nichts doppelt
    v := immo_setup_building(v_p);
    PERFORM pg_temp.assert_eq('wiederholung ok', v ->> 'ok', 'true');
    v_s2 := pg_temp.snap();
    PERFORM pg_temp.assert_eq('wiederholung gleich', v_s2, v_s1);
    PERFORM pg_temp.assert_eq('wiederholung kein created units', COALESCE((v #>> '{created,units}')::integer, 0), 0);
    PERFORM pg_temp.assert_eq('wiederholung existing units', (v #>> '{existing,units}')::integer, 3);
    -- Vorschau auf Bestand ändert ebenfalls nichts
    PERFORM immo_setup_building(v_p || '{"dry_run":true}'::jsonb);
    PERFORM pg_temp.assert_eq('dry auf bestand', pg_temp.snap(), v_s1);
    -- mit zusätzlicher Einheit: nur diese kommt dazu
    v := immo_setup_building(jsonb_set(v_p, '{building,units}', (v_p #> '{building,units}') || '[{"ref":"S","name":"Schuppen","unit_no":"9","unit_type_code":"shed","usable_area":12}]'::jsonb));
    PERFORM pg_temp.assert_eq('nur neue einheit', (v #>> '{created,units}')::integer, 1);
    PERFORM pg_temp.assert_eq('einheiten gesamt', (SELECT count(*) FROM units_immo WHERE building_id = (SELECT id FROM buildings_immo WHERE code = 'T281-H1'))::integer, 4);
    RAISE NOTICE 'OK 281-setup-dryrun-wiederholung';
END $$;
ROLLBACK;
