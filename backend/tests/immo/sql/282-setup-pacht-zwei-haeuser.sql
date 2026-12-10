-- 282-setup-pacht-zwei-haeuser.sql: gepachtetes Grundstück mit zwei Häusern und eingehendem Pachtvertrag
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
DECLARE v jsonb; v_cid integer; v_plot integer; v_b1 integer; v_b2 integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v := immo_setup_building($j$
{"tag":"T282","effective_from":"2024-01-01",
 "owner":{"name":"Beispiel Verwaltung T282 GmbH","code":"T282-OWN"},
 "plot":{"name":"Pachtgrundstück T282","street":"Beispielweg 2","city":"Beispielstadt","tenure_type_code":"leased_in","parcels":[{"parcel_no":"282/1","area_m2":2000}],
         "land_lease":{"contract_no":"T282-PACHT","lessor":{"name":"Beispiel Verpächter T282","kind":"company"},"rent":150,"interval_code":"monthly","purpose_text":"Wohnbebauung","valid_from":"2020-01-01"}},
 "buildings":[
  {"code":"T282-HA","name":"Haus A","building_type_code":"apartment_building","units":[{"ref":"A1","name":"A Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":55}]},
  {"code":"T282-HB","name":"Haus B","building_type_code":"apartment_building","units":[{"ref":"B1","name":"B Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":65},
                                                                               {"ref":"B2","name":"B Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":45}]}
 ]}
$j$::jsonb);
    PERFORM pg_temp.assert_eq('ok', v ->> 'ok', 'true');
    PERFORM pg_temp.assert_eq('zwei häuser', (v #>> '{created,buildings}')::integer, 2);
    v_plot := (v #>> '{ids,plot_id}')::integer;
    v_b1 := (SELECT id FROM buildings_immo WHERE code = 'T282-HA');
    v_b2 := (SELECT id FROM buildings_immo WHERE code = 'T282-HB');
    PERFORM pg_temp.assert_eq('plot_buildings', (SELECT count(*) FROM plot_buildings_immo WHERE plot_id = v_plot)::integer, 2);
    PERFORM pg_temp.assert_eq('einheiten A', (SELECT count(*) FROM units_immo WHERE building_id = v_b1)::integer, 1);
    PERFORM pg_temp.assert_eq('einheiten B', (SELECT count(*) FROM units_immo WHERE building_id = v_b2)::integer, 2);
    -- Pachtvertrag eingehend: Pächter ist der Eigentümer, Verpächter die Gegenseite, Pachtzins als Position
    SELECT id INTO v_cid FROM contracts_immo WHERE contract_no = 'T282-PACHT';
    PERFORM pg_temp.assert_eq('pachtvertrag da', v_cid IS NOT NULL, true);
    PERFORM pg_temp.assert_eq('vertragsart', (SELECT contract_type_code FROM contracts_immo WHERE id = v_cid), 'land_lease_in');
    PERFORM pg_temp.assert_eq('pächter', (SELECT count(*) FROM contract_parties_immo WHERE contract_id = v_cid AND role_type_code = 'lessee')::integer, 1);
    PERFORM pg_temp.assert_eq('verpächter', (SELECT count(*) FROM contract_parties_immo WHERE contract_id = v_cid AND role_type_code = 'lessor')::integer, 1);
    PERFORM pg_temp.assert_eq('pachtzins', (SELECT amount FROM contract_items_immo WHERE contract_id = v_cid AND item_type_code = 'land_lease_rent'), 150.00);
    PERFORM pg_temp.assert_eq('gegenstand grundstück', (SELECT count(*) FROM contract_objects_immo WHERE contract_id = v_cid AND plot_id = v_plot)::integer, 1);
    PERFORM pg_temp.assert_eq('pacht-detail', (SELECT count(*) FROM land_leases_immo WHERE contract_id = v_cid)::integer, 1);
    -- gepachtet: kein Eigentum des Eigentümers am Grundstück
    PERFORM pg_temp.assert_eq('kein eigentum am pachtgrundstück', (SELECT count(*) FROM ownerships_immo WHERE plot_id = v_plot)::integer, 0);
    -- Wiederholung: Pachtvertrag nur einmal
    v := immo_setup_building((SELECT payload FROM (SELECT '{}'::jsonb payload) x) || jsonb_build_object('tag','T282','effective_from','2024-01-01','owner',jsonb_build_object('code','T282-OWN','name','Beispiel Verwaltung T282 GmbH'),
        'plot', jsonb_build_object('plot_id', v_plot, 'tenure_type_code','leased_in','land_lease',jsonb_build_object('contract_no','T282-PACHT','rent',150,'valid_from','2020-01-01','lessor',jsonb_build_object('name','Beispiel Verpächter T282','kind','company'))),
        'buildings', jsonb_build_array(jsonb_build_object('code','T282-HA','name','Haus A','building_type_code','apartment_building'))));
    PERFORM pg_temp.assert_eq('pachtvertrag einmal', (SELECT count(*) FROM contracts_immo WHERE contract_no = 'T282-PACHT')::integer, 1);
    RAISE NOTICE 'OK 282-setup-pacht-zwei-haeuser';
END $$;
ROLLBACK;
