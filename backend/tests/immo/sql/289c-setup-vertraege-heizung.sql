-- 289c-setup-vertraege-heizung.sql: Haus anlegen mit Mietvertrag, Vorauszahlungen, Nebenobjekt, Liefervertrag, Bankverbindung, Heizung und Warmwasser; Wiederholung doppelt nichts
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
DECLARE v jsonb; v2 jsonb; v_p jsonb; v_cid integer; v_n1 integer; v_n2 integer;
BEGIN
  PERFORM set_config('oserp.employee_id', '1119', true);
  DELETE FROM user_scopes_immo;
  v_p := $j$
{"tag":"T289C","effective_from":"2024-01-01","owner":{"name":"Beispiel T289C GmbH","code":"T289C-OWN"},
 "bank_accounts":[{"purpose_code":"general","iban":"DE00 0000 0000 0000 0000 00","bank_name":"Beispielbank"}],
 "plot":{"name":"Grundstück T289C","parcels":[{"parcel_no":"289/1","area_m2":800}]},
 "building":{"code":"T289C-H1","name":"Haus T289C","building_type_code":"apartment_building","year_built":1990,
  "heating":{"heating_type_code":"gas_boiler","consumption_share_pct":60,"asset":{"name":"Gaskessel","serial_no":"T289C-K1"}},
  "hot_water":{"connected":true,"method_code":"pct","fixed_pct":18,"consumption_share_pct":50},
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"persons":2,
    "lease":{"contract_no":"T289C-MV-1","valid_from":"2022-01-01","rent_net":500,"tenants":[{"name":"Erika Beispiel","first_name":"Erika","last_name":"Beispiel"}],
             "prepayments":[{"settlement_kind":"operating_costs","amount":120},{"settlement_kind":"heating","amount":60}],"deposit":{"amount":1500}}},
   {"ref":"S","name":"Schuppen 1","unit_no":"S1","unit_type_code":"shed","usable_area":10,"lease":{"attach_to":"W1","rent_net":15}}
  ],
  "supply_contracts":[{"key":"STROM-1","medium":"electricity","contract_no":"T289C-V-1","supplier":{"name":"Beispiel Energie AG"},"tariff_name":"Basis","prepayment_amount":90,"prepayment_interval_code":"monthly","valid_from":"2023-01-01"}],
  "media":[{"medium":"electricity","main":{"key":"ELT-H","serial_no":"T289C-E-H","initial_reading":{"date":"2023-12-31","value":10}},"rest_to":"owner"}],
  "cost_types":["property_tax","heating","hot_water"]}}
$j$::jsonb;
  v := immo_setup_building(v_p);
  PERFORM pg_temp.assert_eq('ok', v ->> 'ok', 'true');
  SELECT id INTO v_cid FROM contracts_immo WHERE contract_no = 'T289C-MV-1';
  PERFORM pg_temp.assert_eq('mietvertrag', v_cid IS NOT NULL, true);
  PERFORM pg_temp.assert_eq('miete', (SELECT amount FROM contract_items_immo WHERE contract_id = v_cid AND item_type_code = 'net_cold_rent' AND label IS NULL), 500.00);
  PERFORM pg_temp.assert_eq('vorauszahlung nk', (SELECT amount FROM contract_items_immo WHERE contract_id = v_cid AND item_type_code = 'prepayment_operating'), 120.00);
  PERFORM pg_temp.assert_eq('vorauszahlung heizung', (SELECT amount FROM contract_items_immo WHERE contract_id = v_cid AND item_type_code = 'prepayment_heating'), 60.00);
  PERFORM pg_temp.assert_eq('nebenobjekt position', (SELECT amount FROM contract_items_immo WHERE contract_id = v_cid AND label LIKE 'Nebenobjekt%'), 15.00);
  PERFORM pg_temp.assert_eq('vertragsobjekte', (SELECT count(*) FROM contract_objects_immo WHERE contract_id = v_cid)::integer, 2);
  PERFORM pg_temp.assert_eq('mieter', (SELECT count(*) FROM contract_parties_immo WHERE contract_id = v_cid AND role_type_code = 'tenant')::integer, 1);
  PERFORM pg_temp.assert_eq('bankverbindung', (SELECT count(*) FROM party_bank_accounts_immo WHERE iban = 'DE' || repeat('0', 20))::integer, 1);
  PERFORM pg_temp.assert_eq('liefervertrag', (SELECT count(*) FROM supply_contracts_immo)::integer, 1);
  PERFORM pg_temp.assert_eq('liefervertrag messstelle', (SELECT count(*) FROM supply_contract_points_immo)::integer, 1);
  PERFORM pg_temp.assert_eq('heizung', (SELECT consumption_share_pct FROM heating_configs_immo WHERE heating_type_code = 'gas_boiler'), 60.0);
  PERFORM pg_temp.assert_eq('warmwasser', (SELECT hw_connected FROM heating_configs_immo WHERE heating_type_code = 'gas_boiler'), true);
  PERFORM pg_temp.assert_eq('kostenübertrag', (SELECT count(*) FROM cost_transfers_immo)::integer, 1);
  PERFORM pg_temp.assert_eq('pflichtenkalender', (SELECT count(*) FROM obligations_immo)::integer >= 1, true);
  PERFORM pg_temp.assert_eq('anlage', (SELECT count(*) FROM assets_immo WHERE serial_no = 'T289C-K1')::integer, 1);
  -- Wiederholung: nichts doppelt, nichts neu
  v_n1 := (SELECT count(*) FROM contract_items_immo) + (SELECT count(*) FROM contract_objects_immo) + (SELECT count(*) FROM obligations_immo) + (SELECT count(*) FROM party_bank_accounts_immo) + (SELECT count(*) FROM cost_transfers_immo);
  v2 := immo_setup_building(v_p);
  v_n2 := (SELECT count(*) FROM contract_items_immo) + (SELECT count(*) FROM contract_objects_immo) + (SELECT count(*) FROM obligations_immo) + (SELECT count(*) FROM party_bank_accounts_immo) + (SELECT count(*) FROM cost_transfers_immo);
  PERFORM pg_temp.assert_eq('wiederholung gleich', v_n2, v_n1);
  PERFORM pg_temp.assert_eq('wiederholung nichts neu', v2 -> 'created', '{}'::jsonb);
  RAISE NOTICE 'OK 289c-setup-vertraege-heizung';
END $$;
ROLLBACK;
