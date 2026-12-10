-- 934-lue-altabrechnung-import.sql: Lücken-Paket. Import einer Altabrechnung (gesperrt, importiert, Fristampel, Erinnerung, Klärungspunkt, Nachtrag Zustelldatum, Vorjahr).
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.eq(p_name text, p_is anyelement, p_should anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS DISTINCT FROM p_should THEN RAISE EXCEPTION 'FAIL % : ist % soll %', p_name, p_is, p_should; END IF;
END $f$;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_code text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN EXECUTE p_sql; EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%' || p_code || '%' THEN RAISE EXCEPTION 'FAIL erwartet % , bekommen %', p_code, SQLERRM; END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'FAIL erwartet Fehler % , aber kein Fehler', p_code;
END $f$;
DO $$
DECLARE
    v jsonb; v_ids jsonb; v_owner integer; v_grp integer; v_u1 integer; v_u2 integer; v_c1 integer; v_c2 integer; v_s integer; v_t1 integer; v_t2 integer;
    v_f jsonb; v_s2 integer; v_x numeric; v_st integer; v_n integer; v_lights jsonb; v_cl bigint;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v := immo_setup_building($j${"tag":"T934","effective_from":"2023-01-01",
 "owner":{"name":"Muster Verwaltung Lücken","code":"T934-OWN"},
 "plot":{"name":"Grundstück Musterstrasse 1","street":"Musterstrasse 1","city":"Musterstadt","parcels":[{"parcel_no":"3/1","area_m2":500}]},
 "building":{"code":"T934-H1","name":"Haus Musterstrasse 1","building_type_code":"apartment_building","street":"Musterstrasse 1","city":"Musterstadt","year_built":1990,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"billing_area":60,"persons":2,
    "lease":{"contract_no":"T934-MV-1","valid_from":"2023-01-01","rent_net":500,"tenants":[{"name":"Mieter A"}],"prepayments":[{"settlement_kind":"operating_costs","amount":100}]}},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":40,"billing_area":40,"persons":1,
    "lease":{"contract_no":"T934-MV-2","valid_from":"2023-01-01","rent_net":350,"tenants":[{"name":"Mieter B"}],"prepayments":[{"settlement_kind":"operating_costs","amount":80}]}}
  ],
  "cost_types":["property_tax","chimney_sweep"]
 }}$j$::jsonb);
    IF (v ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Setup: %', v; END IF;
    v_ids := v -> 'ids';
    v_grp := (SELECT (jsonb_each_text(v_ids -> 'billing_groups')).value::integer LIMIT 1);
    v_owner := (v_ids ->> 'owner_id')::integer;
    v_u1 := (v_ids #>> '{units,W1}')::integer; v_u2 := (v_ids #>> '{units,W2}')::integer;
    v_c1 := (v_ids #>> '{contracts,W1}')::integer; v_c2 := (v_ids #>> '{contracts,W2}')::integer;


    -- Import des Jahres 2023 mit Zustelldatum
    v := immo_settlement_import_legacy(jsonb_build_object('billing_group_id', v_grp, 'period_from', '2023-01-01', 'period_to', '2023-12-31', 'source', 'Altsystem Tabelle', 'delivered_on', '2024-06-15',
            'tenants', jsonb_build_array(
              jsonb_build_object('contract_id', v_c1, 'unit_id', v_u1, 'total_costs', 900.00, 'prepay_total', 1200.00),
              jsonb_build_object('contract_id', v_c2, 'unit_id', v_u2, 'total_costs', 600.00, 'prepay_total', 960.00))));
    v_s := COALESCE((v ->> 'settlement_id')::integer, (v #>> '{settlement,id}')::integer, (v ->> 'id')::integer);
    IF v_s IS NULL THEN RAISE EXCEPTION 'Import: %', v; END IF;
    PERFORM pg_temp.eq('importiert', (SELECT is_imported FROM settlements_immo WHERE id = v_s), true);
    PERFORM pg_temp.eq('gesperrt', (SELECT is_locked FROM settlements_immo WHERE id = v_s), true);
    PERFORM pg_temp.eq('Status zugestellt', (SELECT status_code FROM settlements_immo WHERE id = v_s), 'delivered');
    PERFORM pg_temp.eq('Saldo Mieter A', (SELECT balance FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_c1), -300.00);
    PERFORM pg_temp.eq('keine Sollstellung', (SELECT count(*)::integer FROM charges_immo WHERE contract_id = v_c1 AND settlement_id = v_s), 0);
    PERFORM pg_temp.expect_fail('UPDATE settlements_immo SET total_costs = 1 WHERE id = ' || v_s, 'IMMO_');
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_calculate(' || v_s || ')', 'IMMO_');
    RAISE NOTICE 'OK 934.1 Import mit Zustelldatum, gesperrt, ohne Sollstellung';

    -- Fristampel und Erinnerung: das Jahr gilt als erledigt, kein Alarm
    v_f := immo_settlement_deadlines(jsonb_build_object('settlement_id', v_s, 'as_of', '2026-12-09'));
    PERFORM pg_temp.eq('Ampel erledigt', v_f ->> 'light', 'done');
    PERFORM pg_temp.eq('Fristen is_imported', (v_f ->> 'is_imported')::boolean, true);
    PERFORM pg_temp.eq('Erinnerung 2023 entfällt', (SELECT count(*)::integer FROM jsonb_array_elements(immo_due_utility_statement(DATE '2026-12-09', jsonb_build_object('owner_id', v_owner))) x
                         WHERE x::text LIKE '%2023%'), 0);
    IF EXISTS (SELECT 1 FROM compliance_findings_immo f WHERE f.entity_type = 'settlement' AND f.entity_id = v_s AND f.rule_code = 'SETTLEMENT-DEADLINE-EXCEEDED' AND f.severity_code IN ('blocking', 'warning')) THEN
        RAISE EXCEPTION 'Fristbefund bei importierter Abrechnung'; END IF;
    RAISE NOTICE 'OK 934.2 Fristampel und Erinnerung behandeln das Jahr als erledigt';

    -- Import ohne Zustelldatum: Klärungspunkt statt Alarm
    v := immo_settlement_import_legacy(jsonb_build_object('billing_group_id', v_grp, 'period_from', '2022-01-01', 'period_to', '2022-12-31', 'source', 'Altsystem Tabelle',
            'tenants', jsonb_build_array(jsonb_build_object('contract_id', v_c1, 'unit_id', v_u1, 'total_costs', 800.00, 'prepay_total', 700.00))));
    v_s2 := COALESCE((v ->> 'settlement_id')::integer, (v #>> '{settlement,id}')::integer, (v ->> 'id')::integer);
    SELECT id INTO v_cl FROM clarifications_immo WHERE topic_code = 'delivery_date' AND entity_id = v_s2 AND status_code IN (SELECT code FROM clarification_statuses_immo WHERE is_open);
    IF v_cl IS NULL THEN RAISE EXCEPTION 'Klärungspunkt Wann zugestellt fehlt'; END IF;
    PERFORM pg_temp.eq('Klärung sperrt nicht', (SELECT blocks_finalize FROM clarifications_immo WHERE id = v_cl), false);
    SELECT id INTO v_st FROM settlement_tenants_immo WHERE settlement_id = v_s2 LIMIT 1;
    v := immo_settlement_import_delivery(jsonb_build_object('settlement_tenant_id', v_st, 'delivered_on', '2023-11-30'));
    PERFORM pg_temp.eq('Zustelldatum nachgetragen', (SELECT delivered_on FROM settlement_tenants_immo WHERE id = v_st), DATE '2023-11-30');
    IF EXISTS (SELECT 1 FROM clarifications_immo WHERE id = v_cl AND status_code IN (SELECT code FROM clarification_statuses_immo WHERE is_open)) THEN RAISE EXCEPTION 'Klärungspunkt bleibt offen'; END IF;
    RAISE NOTICE 'OK 934.3 Import ohne Zustelldatum: Klärungspunkt, Nachtrag schließt ihn';

    -- Vorjahr: Kostenübersicht 2024 nutzt die importierten Summen von 2023
    v_f := immo_settlement_cost_overview(jsonb_build_object('billing_group_id', v_grp, 'period_from', '2024-01-01', 'period_to', '2024-12-31'));
    IF (v_f ->> 'prior_imported_settlement_id') IS NULL THEN RAISE EXCEPTION 'Vorjahr importiert nicht erkannt: %', left(v_f::text, 400); END IF;
    PERFORM pg_temp.eq('Vorjahr Mieteranteil', (v_f ->> 'prior_imported_tenant_share')::numeric, 1500.00);
    RAISE NOTICE 'OK 934.4 Vorjahresvergleich mit importierter Abrechnung';
END $$;
ROLLBACK;
