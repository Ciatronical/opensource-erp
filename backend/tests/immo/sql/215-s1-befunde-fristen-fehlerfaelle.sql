-- 215-s1-befunde-fristen-fehlerfaelle.sql: Abrechnungsgerüst (s1), Befunde (Leerstand auf Mieter, Heizungsplatzhalter), Kappung nach Frist, Fehlerfälle, API-Hülle
-- Frei erfundene Daten (neutrale Namen und Beträge).
-- Frei erfundene Daten (neutrale Namen und Beträge).
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.eq(p_name text, p_is numeric, p_should numeric, p_tol numeric DEFAULT 0.005) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS NULL OR abs(p_is - p_should) > p_tol THEN RAISE EXCEPTION '% : ist % soll %', p_name, p_is, p_should; END IF;
END
$f$;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF position(p_fragment IN SQLERRM) = 0 THEN RAISE EXCEPTION 'Falsche Ablehnung: % (erwartet: %)', SQLERRM, p_fragment; END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
DO $$
 DECLARE v_s integer; v_r jsonb; v_rule integer; v_n integer; v_grp integer; v_ok boolean; v_ct text;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (9451, 'company'), (9452, 'natural_person'), (9453, 'natural_person'), (9454, 'company');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9451, 'legal', 'Muster Verwaltung S1', '2000-01-01'), (9452, 'legal', 'Mieter Anton', '2000-01-01'),
        (9453, 'legal', 'Mieterin Berta', '2000-01-01'), (9454, 'legal', 'Muster Gastro GmbH', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9451, 9451, 'Muster S1', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (94510, 'Haus 215', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (94530, 'S1-215', 'Kreis 215', 'building', 9451, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (94530, 94510, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (94521, 94510, 'A', 'apartment', '2000-01-01'), (94522, 94510, 'B leer', 'apartment', '2000-01-01');
    INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (94521, 'living_area', 60, '2000-01-01'), (94522, 'living_area', 40, '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES (94531, 'lease_residential', 9451, 'active', '2020-01-01', 'S1-215-1', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (94531, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (94531, 94521, 'main', '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (94531, 9452, 'tenant', true, '2020-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (94531, 'prepayment_operating', 50, '2020-01-01', 'operating_costs');
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, vacancy_mode_code, valid_from) VALUES (94530, 'property_tax', 'Grundsteuer, Leerstand auf Mieter', 'spread_to_tenants', '2000-01-01') RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code) VALUES (v_rule, 10, 'remainder', 'metric', 'living_area');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('property_tax', 94530, 'Grundsteuer 2024', '2024-01-01', '2024-12-31', 1000.00, 'confirmed');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('heating', 94530, 'Brennstoff 2024', '2024-01-01', '2024-12-31', 500.00, 'confirmed');
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (94540, 94530, 'operating_costs', 9451, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;

    -- Leerstand auf Mieter umgelegt: der Mieter trägt alles, der Befund ist blockierend
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('Mieter trägt auch den Leerstandsanteil', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax' AND settlement_tenant_id IS NOT NULL), 1000.00);
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'VACANCY-ON-TENANTS' AND severity_code = 'blocking') THEN RAISE EXCEPTION 'Befund VACANCY-ON-TENANTS fehlt'; END IF;
    -- Heizung: Platzhalter verteilt nicht, meldet es
    IF EXISTS (SELECT 1 FROM settlement_lines_immo WHERE settlement_id = v_s AND cost_type_code = 'heating') THEN RAISE EXCEPTION 'Heizkosten dürfen vom Platzhalter nicht verteilt werden'; END IF;
    IF (SELECT tenant_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'heating') IS NOT NULL THEN RAISE EXCEPTION 'tenant_total der Heizkosten muss NULL bleiben'; END IF;
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'HEATING-NOT-DISTRIBUTED' AND severity_code = 'blocking') THEN RAISE EXCEPTION 'Befund Heizkosten fehlt'; END IF;
    -- Schritt 5 ist seit s5 umgesetzt (p1e-heating.sql); ohne Heizungskonfiguration verteilt er nichts und meldet das
    IF NOT (v_r #>> '{steps,heating,implemented}')::boolean OR (v_r #>> '{steps,heating,config}')::boolean THEN RAISE EXCEPTION 'Schritt 5 ohne Konfiguration: %', v_r #> '{steps,heating}'; END IF;
    IF jsonb_typeof(v_r #> '{contract,step_5_6_must_write}') <> 'object' OR jsonb_typeof(v_r #> '{contract,before_step_5}') <> 'object' THEN RAISE EXCEPTION 'Schnittstellenbeschreibung fehlt'; END IF;
    IF (SELECT finding_blocking_count FROM settlements_immo WHERE id = v_s) < 2 THEN RAISE EXCEPTION 'blockierende Befunde nicht gezählt: %', (SELECT finding_blocking_count FROM settlements_immo WHERE id = v_s); END IF;
    -- die Rechtsprüfung zeigt die Befunde über die Regeln der Basisdaten
    IF NOT EXISTS (SELECT 1 FROM compliance_findings_immo WHERE entity_type = 'settlement' AND entity_id = v_s AND rule_code = 'VACANCY-ON-TENANTS' AND status_code = 'open') THEN RAISE EXCEPTION 'Rechtsprüfung ohne Leerstandsbefund'; END IF;
    IF NOT EXISTS (SELECT 1 FROM compliance_findings_immo WHERE entity_type = 'settlement' AND entity_id = v_s AND rule_code = 'HEATING-NOT-DISTRIBUTED' AND status_code = 'open') THEN RAISE EXCEPTION 'Rechtsprüfung ohne Heizungsbefund'; END IF;

    -- Nachforderung nach Ablauf der Abrechnungsfrist (31.12.2025) ist ausgeschlossen
    PERFORM pg_temp.eq('Saldo vor Frist', (SELECT balance_payable FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94531), 1000.00 - 600.00);
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2026-06-01"}');
    IF NOT (SELECT claim_capped FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94531) THEN RAISE EXCEPTION 'Kappung fehlt'; END IF;
    PERFORM pg_temp.eq('nach Frist nicht mehr zahlbar', (SELECT balance_payable FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94531), 0.00);
    PERFORM pg_temp.eq('Saldo bleibt sichtbar', (SELECT balance FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94531), 400.00);
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CLAIM-CAPPED') THEN RAISE EXCEPTION 'Befund CLAIM-CAPPED fehlt'; END IF;

    -- Fehlerfälle
    INSERT INTO cost_types_immo (code, name, billing_mode_code, default_key_type_code, allocable_residential, allocable_commercial) VALUES ('s1_test_ohne_regel', 'Testkostenart ohne Regel', 'allocate', 'consumption', true, true);
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('s1_test_ohne_regel', 94530, 'ohne Regel', '2024-01-01', '2024-12-31', 100.00, 'confirmed');
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_calculate(' || v_s || ', ''{"strict":true}'')', 'IMMO_NO_RULE');
    v_r := immo_settlement_calculate(v_s);
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'RULE-MISSING' AND severity_code = 'blocking' AND amount = 100.00) THEN RAISE EXCEPTION 'Befund fehlende Regel fehlt'; END IF;
    DELETE FROM cost_items_immo WHERE cost_type_code = 's1_test_ohne_regel';
    -- Abrechnungskreis gilt im Zeitraum nicht
    UPDATE billing_groups_immo SET valid_to = '2023-12-31' WHERE id = 94530;
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_calculate(' || v_s || ')', 'IMMO_NO_PERIOD');
    UPDATE billing_groups_immo SET valid_to = NULL WHERE id = 94530;
    -- fehlender Rechtsparameter: nichts wird angenommen
    DELETE FROM legal_params_immo WHERE param_type_code = 'immo.556.settlement_deadline_months';
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_calculate(' || v_s || ')', 'IMMO_LEGAL_PARAM_MISSING');
    -- API-Hülle: ohne Benutzer abgelehnt
    PERFORM pg_temp.expect_fail('SELECT immo_api_calculate_settlement(''{"settlement_id": ' || v_s || '}'')', 'IMMO_');
    PERFORM pg_temp.expect_fail('SELECT immo_api_calculate_settlement(''{}'')', 'IMMO_');
    RAISE NOTICE 'OK 215-s1-befunde-fristen-fehlerfaelle';
END
$$;
ROLLBACK;
