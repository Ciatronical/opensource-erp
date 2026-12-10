-- 285-aenderung-schluesselwechsel.sql: Schlüsselwechsel zum Stichtag: Regel schließen und kopieren, mitten im Zeitraum nur mit Bestätigung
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

DO $$
DECLARE v jsonb; v_bld integer; v_grp integer; v_old integer; v_new integer; v_owner integer; v_n integer; v_oldkey text;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v := immo_setup_building($j${"tag":"T285","effective_from":"2024-01-01",
 "owner":{"name":"Beispiel Hausverwaltung T285 GmbH","code":"T285-OWN"},
 "plot":{"name":"Grundstück T285","street":"Beispielweg 1","city":"Beispielstadt","parcels":[{"parcel_no":"T285/1","area_m2":1200}]},
 "building":{"code":"T285-H1","name":"Haus T285","building_type_code":"apartment_building","street":"Beispielweg 1","city":"Beispielstadt","year_built":1985,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"persons":2},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":50,"persons":1},
   {"ref":"G","name":"Gaststätte","unit_no":"3","unit_type_code":"restaurant","usable_area":150}
  ],
  "media":[{"medium":"electricity","main":{"key":"ELT-HAUPT","serial_no":"T285-E-HAUPT","initial_reading":{"date":"2023-12-31","value":100000}},
            "unit_meters":[{"unit":"W1","key":"ELT-W1","serial_no":"T285-E-W1","initial_reading":{"date":"2023-12-31","value":1000}},
                           {"unit":"W2","key":"ELT-W2","serial_no":"T285-E-W2","initial_reading":{"date":"2023-12-31","value":2000}}],
            "rest_to":"G","warn_residual_pct":50}],
  "cost_types":["property_tax","lighting_common"]
 }}$j$::jsonb);
    v_bld := (v #>> '{ids,building_ids,0}')::integer;
    v_owner := (v #>> '{ids,owner_id}')::integer;
    v_grp := (SELECT billing_group_id FROM billing_group_members_immo WHERE building_id = v_bld ORDER BY id LIMIT 1);
    v_old := (SELECT id FROM alloc_rules_immo WHERE billing_group_id = v_grp AND cost_type_code = 'property_tax' AND valid_to IS NULL);
    v_oldkey := (SELECT key_type_code FROM alloc_rule_parts_immo WHERE rule_id = v_old ORDER BY sort LIMIT 1);
    v_n := (SELECT count(*) FROM alloc_rule_parts_immo WHERE rule_id = v_old);
    IF v_oldkey = 'equal' THEN RAISE EXCEPTION 'Testannahme: Ausgangsschlüssel darf nicht equal sein (%)', v_oldkey; END IF;
    -- unbekannte Schlüsselart
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_change_alloc_key('{"effective_date":"2025-01-01","building_id":%s,"cost_type_code":"property_tax","key_type_code":"gibt_es_nicht"}'::jsonb)$q$, v_bld), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_change_alloc_key('{"effective_date":"2025-01-01","building_id":%s,"cost_type_code":"gibt_es_nicht"}'::jsonb)$q$, v_bld), 'IMMO_NOT_FOUND');
    -- Vorschau
    v := immo_change_alloc_key(jsonb_build_object('effective_date', '2025-01-01', 'building_id', v_bld, 'cost_type_code', 'property_tax', 'key_type_code', 'equal', 'dry_run', true));
    PERFORM pg_temp.assert_eq('dry', v ->> 'dry_run', 'true');
    PERFORM pg_temp.assert_eq('dry unverändert', (SELECT valid_to FROM alloc_rules_immo WHERE id = v_old), NULL::date);
    -- Wechsel zum Jahresbeginn
    v := immo_change_alloc_key(jsonb_build_object('effective_date', '2025-01-01', 'building_id', v_bld, 'cost_type_code', 'property_tax', 'key_type_code', 'equal'));
    PERFORM pg_temp.assert_eq('ok', v ->> 'ok', 'true');
    v_new := (v #>> '{result,rule_id}')::integer;
    PERFORM pg_temp.assert_eq('alte regel endet', (SELECT valid_to FROM alloc_rules_immo WHERE id = v_old), DATE '2024-12-31');
    PERFORM pg_temp.assert_eq('neue regel beginnt', (SELECT valid_from FROM alloc_rules_immo WHERE id = v_new), DATE '2025-01-01');
    PERFORM pg_temp.assert_eq('neue regel offen', (SELECT valid_to FROM alloc_rules_immo WHERE id = v_new), NULL::date);
    PERFORM pg_temp.assert_eq('teile kopiert', (SELECT count(*) FROM alloc_rule_parts_immo WHERE rule_id = v_new)::integer, v_n);
    PERFORM pg_temp.assert_eq('neuer schlüssel', (SELECT key_type_code FROM alloc_rule_parts_immo WHERE rule_id = v_new ORDER BY sort LIMIT 1), 'equal');
    PERFORM pg_temp.assert_eq('alter schlüssel bleibt', (SELECT key_type_code FROM alloc_rule_parts_immo WHERE rule_id = v_old ORDER BY sort LIMIT 1), v_oldkey);
    PERFORM pg_temp.assert_eq('protokoll', (SELECT count(*) FROM structure_changes_immo WHERE change_type_code = 'key_change')::integer, 1);
    -- Wiederholung
    v := immo_change_alloc_key(jsonb_build_object('effective_date', '2025-01-01', 'building_id', v_bld, 'cost_type_code', 'property_tax', 'key_type_code', 'equal'));
    PERFORM pg_temp.assert_eq('wiederholung', (SELECT count(*) FROM alloc_rules_immo WHERE billing_group_id = v_grp AND cost_type_code = 'property_tax')::integer, 2);
    -- Wechsel mitten im Abrechnungszeitraum (offene Abrechnung 2025): nur mit Bestätigung
    INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, owner_id, period_from, period_to, status_code, is_locked, version_no)
        VALUES (v_grp, 'operating_costs', v_owner, DATE '2025-01-01', DATE '2025-12-31', 'draft', false, 1);
    v := immo_change_alloc_key(jsonb_build_object('effective_date', '2025-07-01', 'building_id', v_bld, 'cost_type_code', 'lighting_common', 'key_type_code', 'equal', 'dry_run', true));
    PERFORM pg_temp.assert_eq('dry befund', (SELECT count(*) FROM jsonb_array_elements(v -> 'findings') f WHERE f ->> 'code' = 'KEY-CHANGED-MID-PERIOD' AND f ->> 'severity' = 'blocking')::integer, 1);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_change_alloc_key('{"effective_date":"2025-07-01","building_id":%s,"cost_type_code":"lighting_common","key_type_code":"equal"}'::jsonb)$q$, v_bld), 'IMMO_NEEDS_CONFIRMATION');
    PERFORM pg_temp.assert_eq('nichts geändert', (SELECT count(*) FROM alloc_rules_immo WHERE billing_group_id = v_grp AND cost_type_code = 'lighting_common')::integer, 1);
    v := immo_change_alloc_key(jsonb_build_object('effective_date', '2025-07-01', 'building_id', v_bld, 'cost_type_code', 'lighting_common', 'key_type_code', 'equal', 'confirm_mid_period', true));
    PERFORM pg_temp.assert_eq('bestätigt', v ->> 'ok', 'true');
    PERFORM pg_temp.assert_eq('zwei regeln', (SELECT count(*) FROM alloc_rules_immo WHERE billing_group_id = v_grp AND cost_type_code = 'lighting_common')::integer, 2);
    RAISE NOTICE 'OK 285-aenderung-schluesselwechsel';
END $$;
ROLLBACK;
