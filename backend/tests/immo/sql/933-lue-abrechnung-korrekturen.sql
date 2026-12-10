-- 933-lue-abrechnung-korrekturen.sql: Lücken-Paket. Zeitbasis in createSettlement, Handkorrektur der Vorauszahlung, Korrekturpaare, Kostenart ohne Regel
-- (Standard blockierender Befund, strict bricht ab), Leistungszeitraum über den Abrechnungszeitraum (anteilig, Abflussprinzip), Kabelfall 2024 tagegenau.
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
    v_f jsonb; v_pk text; v_ci integer; v_x numeric;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v := immo_setup_building($j${"tag":"T933","effective_from":"2024-01-01",
 "owner":{"name":"Muster Verwaltung Lücken","code":"T933-OWN"},
 "plot":{"name":"Grundstück Musterstrasse 1","street":"Musterstrasse 1","city":"Musterstadt","parcels":[{"parcel_no":"3/1","area_m2":500}]},
 "building":{"code":"T933-H1","name":"Haus Musterstrasse 1","building_type_code":"apartment_building","street":"Musterstrasse 1","city":"Musterstadt","year_built":1990,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"billing_area":60,"persons":2,
    "lease":{"contract_no":"T933-MV-1","valid_from":"2024-01-01","rent_net":500,"tenants":[{"name":"Mieter A"}],"prepayments":[{"settlement_kind":"operating_costs","amount":100}]}},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":40,"billing_area":40,"persons":1,
    "lease":{"contract_no":"T933-MV-2","valid_from":"2024-01-01","rent_net":350,"tenants":[{"name":"Mieter B"}],"prepayments":[{"settlement_kind":"operating_costs","amount":80}]}}
  ],
  "cost_types":["property_tax","chimney_sweep"]
 }}$j$::jsonb);
    IF (v ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Setup: %', v; END IF;
    v_ids := v -> 'ids';
    v_grp := (SELECT (jsonb_each_text(v_ids -> 'billing_groups')).value::integer LIMIT 1);
    v_owner := (v_ids ->> 'owner_id')::integer;
    v_u1 := (v_ids #>> '{units,W1}')::integer; v_u2 := (v_ids #>> '{units,W2}')::integer;
    v_c1 := (v_ids #>> '{contracts,W1}')::integer; v_c2 := (v_ids #>> '{contracts,W2}')::integer;

    -- 1. Zeitbasis wird bei der Anlage gespeichert
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code)
        VALUES ('property_tax', v_grp, 'Grundsteuer 2024', '2024-01-01', '2024-12-31', 1000.00, 'confirmed');
    v := immo_settlement_create(jsonb_build_object('billing_group_id', v_grp, 'period_from', '2024-01-01', 'period_to', '2024-12-31', 'time_basis_code', 'months'));
    v_s := COALESCE((v ->> 'settlement_id')::integer, (v #>> '{settlement,id}')::integer, (v ->> 'id')::integer);
    PERFORM pg_temp.eq('Zeitbasis gespeichert', (SELECT time_basis_code FROM settlements_immo WHERE id = v_s), 'months');
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_create(jsonb_build_object(''billing_group_id'', ' || v_grp || ', ''period_from'', ''2023-01-01'', ''period_to'', ''2023-12-31'', ''time_basis_code'', ''unbekannt''))', 'IMMO_');
    RAISE NOTICE 'OK 933.1 Zeitbasis in createSettlement';

    v := immo_settlement_calculate(v_s, '{"as_of":"2025-01-20"}');
    SELECT id INTO v_t1 FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_c1;
    SELECT id INTO v_t2 FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_c2;

    -- 2. Handkorrektur der Vorauszahlung
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_prepay_correction_set(''{"settlement_tenant_id":' || v_t1 || ',"amount":50}'')', 'IMMO_');
    v := immo_settlement_prepay_correction_set(jsonb_build_object('settlement_tenant_id', v_t1, 'amount', 50, 'reason', 'Barzahlung im Mai bestätigt'));
    PERFORM pg_temp.eq('Korrektur gespeichert', (SELECT prepay_manual_corr FROM settlement_tenants_immo WHERE id = v_t1), 50.00);
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'PREPAYMENT-MANUAL-CORRECTION') THEN RAISE EXCEPTION 'Befund PREPAYMENT-MANUAL-CORRECTION fehlt'; END IF;
    v := immo_settlement_calculate(v_s, '{"as_of":"2025-01-20"}');
    PERFORM pg_temp.eq('Korrektur bleibt nach Neuberechnung', (SELECT prepay_manual_corr FROM settlement_tenants_immo WHERE id = v_t1), 50.00);
    v := immo_settlement_prepay_correction_set(jsonb_build_object('settlement_tenant_id', v_t1, 'amount', 0, 'reason', 'Korrektur zurückgenommen'));
    PERFORM pg_temp.eq('Korrektur gelöscht', (SELECT COALESCE(prepay_manual_corr, 0) FROM settlement_tenants_immo WHERE id = v_t1), 0.00);
    RAISE NOTICE 'OK 933.2 Handkorrektur Vorauszahlung';

    -- 3. Korrekturpaar
    v := immo_settlement_adjustment_pair_save(jsonb_build_object('settlement_id', v_s, 'from_settlement_tenant_id', v_t1, 'to_settlement_tenant_id', v_t2, 'amount', 25,
            'reason', 'Zählertausch in Wohnung 1, Anteil umgebucht'));
    v_pk := v ->> 'pair_key';
    IF v_pk IS NULL THEN RAISE EXCEPTION 'pair_key fehlt: %', v; END IF;
    PERFORM pg_temp.eq('Paar hat zwei Zeilen', (SELECT count(*)::integer FROM settlement_adjustments_immo WHERE pair_key = v_pk), 2);
    PERFORM pg_temp.eq('Paar Summe null', (SELECT sum(amount) FROM settlement_adjustments_immo WHERE pair_key = v_pk), 0.00);
    v := immo_settlement_adjustment_pair_save(jsonb_build_object('settlement_id', v_s, 'pair_key', v_pk, 'amount', 40, 'from_settlement_tenant_id', v_t1, 'to_settlement_tenant_id', v_t2,
            'reason', 'Betrag nach Prüfung geändert'));
    PERFORM pg_temp.eq('Paar nach Änderung Summe null', (SELECT sum(amount) FROM settlement_adjustments_immo WHERE pair_key = v_pk), 0.00);
    PERFORM pg_temp.eq('Paar Betrag geändert', (SELECT max(amount) FROM settlement_adjustments_immo WHERE pair_key = v_pk), 40.00);
    v := immo_settlement_adjustments_list(jsonb_build_object('settlement_id', v_s));
    IF jsonb_array_length(v -> 'pairs') <> 1 THEN RAISE EXCEPTION 'Liste Paare: %', v; END IF;
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_adjustment_pair_save(jsonb_build_object(''settlement_id'', ' || v_s || ', ''from_settlement_tenant_id'', ' || v_t1 || ', ''to_settlement_tenant_id'', ' || v_t2 || ', ''amount'', 5))', 'IMMO_');
    v := immo_settlement_adjustment_pair_save(jsonb_build_object('settlement_id', v_s, 'pair_key', v_pk, 'delete', true, 'reason', 'Paar wieder entfernt'));
    PERFORM pg_temp.eq('Paar gelöscht', (SELECT count(*)::integer FROM settlement_adjustments_immo WHERE pair_key = v_pk), 0);
    RAISE NOTICE 'OK 933.3 Korrekturpaare';

    -- 5. Kostenart ohne Verteilregel: Standard blockierender Befund, die anderen Kostenarten werden gerechnet; strict bricht ab
    INSERT INTO cost_types_immo (code, name, billing_mode_code, default_key_type_code, allocable_residential, allocable_commercial)
        SELECT 't933_ohne_regel', 'Testkostenart ohne Regel', billing_mode_code, 'fixed_weights', true, true FROM cost_types_immo WHERE code = 'property_tax';
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code)
        VALUES ('t933_ohne_regel', v_grp, 'ohne Regel', '2024-01-01', '2024-12-31', 120.00, 'confirmed');
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_calculate(' || v_s || ', ''{"strict":true}'')', 'IMMO_NO_RULE');
    v := immo_settlement_calculate(v_s, '{"as_of":"2025-01-20"}');
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'RULE-MISSING' AND severity_code = 'blocking' AND amount = 120.00) THEN
        RAISE EXCEPTION 'RULE-MISSING fehlt'; END IF;
    IF NOT EXISTS (SELECT 1 FROM settlement_lines_immo l JOIN settlement_tenants_immo t ON t.id = l.settlement_tenant_id WHERE t.settlement_id = v_s AND l.cost_type_code = 'property_tax') THEN
        RAISE EXCEPTION 'andere Kostenarten werden nicht gerechnet'; END IF;
    DELETE FROM cost_items_immo WHERE cost_type_code = 't933_ohne_regel';
    RAISE NOTICE 'OK 933.5 Kostenart ohne Regel: Befund statt Abbruch, strict bricht ab';

    -- 6. Leistungszeitraum über den Abrechnungszeitraum hinaus: anteilig
    UPDATE cost_items_immo SET period_from = '2024-07-01', period_to = '2025-06-30', title = 'Grundsteuer halbjährig übergreifend' WHERE cost_type_code = 'property_tax' AND billing_group_id = v_grp;
    v := immo_settlement_calculate(v_s, '{"as_of":"2025-01-20"}');
    SELECT message INTO v_pk FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'COST-PERIOD-PRORATED' LIMIT 1;
    IF v_pk IS NULL THEN RAISE EXCEPTION 'COST-PERIOD-PRORATED fehlt'; END IF;
    IF v_pk NOT LIKE '%184 von 365 Tagen%' THEN RAISE EXCEPTION 'Text: %', v_pk; END IF;
    v_f := immo_settlement_cost_overview(jsonb_build_object('billing_group_id', v_grp, 'period_from', '2024-01-01', 'period_to', '2024-12-31'));
    IF jsonb_array_length(COALESCE(v_f -> 'items', '[]'::jsonb)) = 0 THEN RAISE EXCEPTION 'Kostenübersicht ohne Posten: %', left(v_f::text, 300); END IF;
    -- Abflussprinzip
    UPDATE cost_items_immo SET cost_principle_code = 'cash_basis', paid_on = '2024-09-15', invoice_date = '2024-09-01' WHERE cost_type_code = 'property_tax' AND billing_group_id = v_grp;
    v := immo_settlement_calculate(v_s, '{"as_of":"2025-01-20"}');
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'COST-CASH-BASIS') THEN RAISE EXCEPTION 'COST-CASH-BASIS fehlt'; END IF;
    PERFORM pg_temp.eq('Abflussprinzip voller Betrag', (SELECT gross_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax'), 1000.00);
    RAISE NOTICE 'OK 933.6 Leistungszeitraum anteilig und Abflussprinzip';

    -- 7. Zeitlich gemischte Umlagefähigkeit (Kabelfall 2024: bis 30.06. umlagefähig, danach nicht)
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code)
        VALUES ('cable_broadband', v_grp, 'Kabel 2024', '2024-01-01', '2024-12-31', 366.00, 'confirmed');
    UPDATE cost_items_immo SET cost_principle_code = 'accrual_by_period' WHERE cost_type_code = 'property_tax';
    v := immo_settlement_calculate(v_s, '{"as_of":"2025-01-20"}');
    SELECT message INTO v_pk FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'COST-ALLOCABILITY-SPLIT' LIMIT 1;
    IF v_pk IS NULL THEN RAISE EXCEPTION 'COST-ALLOCABILITY-SPLIT fehlt'; END IF;
    IF v_pk NOT LIKE '%182%366%' THEN RAISE EXCEPTION 'Rechenweg: %', v_pk; END IF;
    SELECT COALESCE(sum(l.amount), 0) INTO v_x FROM settlement_lines_immo l JOIN settlement_tenants_immo t ON t.id = l.settlement_tenant_id
     WHERE t.settlement_id = v_s AND l.cost_type_code = 'cable_broadband' AND l.line_kind_code = 'cost_share' AND t.contract_id IS NOT NULL;
    PERFORM pg_temp.eq('Mieteranteil Kabel 182/366', v_x, 182.00);
    RAISE NOTICE 'OK 933.7 Kabelfall tagegenau (182 von 366 Tagen)';
END $$;
ROLLBACK;
