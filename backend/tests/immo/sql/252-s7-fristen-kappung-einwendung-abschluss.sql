-- 252-s7-fristen-kappung-einwendung-abschluss.sql: Zustellung, Fristkappung (Nachzahlung 0, Guthaben bleibt), Ausnahme "nicht zu vertreten", Einwendung, Abschluss,
-- Korrektur nach Fristablauf zum Nachteil des Mieters, Sollstellung genau einmal. Frei erfundene Daten.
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
-- Grunddaten (frei erfunden): ein Eigentümer, ein Haus mit zwei Einheiten, Mieterwechsel in Einheit B zum 01.07.2024, Kreis mit Regel für die Grundsteuer
CREATE FUNCTION pg_temp.fixture(p_base integer, p_year integer) RETURNS integer LANGUAGE plpgsql AS $f$
DECLARE v_own integer; v_b integer; v_g integer; v_rule integer; v_ua integer := p_base + 21; v_ub integer := p_base + 22;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (p_base + 1, 'company'), (p_base + 2, 'natural_person'), (p_base + 3, 'natural_person'), (p_base + 4, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (p_base + 1, 'legal', 'Muster Verwaltung', '2000-01-01'), (p_base + 2, 'legal', 'Mieter Anton', '2000-01-01'),
        (p_base + 3, 'legal', 'Mieterin Berta', '2000-01-01'), (p_base + 4, 'legal', 'Mieter Carl', '2000-01-01');
    INSERT INTO party_addresses_immo (party_id, street, zipcode, city, valid_from) VALUES (p_base + 1, 'Musterstrasse 1', '12345', 'Musterstadt', '2000-01-01'), (p_base + 2, 'Musterstrasse 2', '12345', 'Musterstadt', '2000-01-01');
    INSERT INTO party_bank_accounts_immo (party_id, iban, bic, bank_name, account_holder, purpose_code, valid_from) VALUES (p_base + 1, 'DE00 0000 0000 0000 0000 00', 'MUSTDEXX', 'Musterbank', 'Muster Verwaltung', 'rent_collection', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (p_base + 1, p_base + 1, 'Muster Verwaltung', '2000-01-01') RETURNING id INTO v_own;
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (p_base + 10, 'Haus Test', 'apartment_building', '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (v_ua, v_b, 'Wohnung 1', 'apartment', '2000-01-01'), (v_ub, v_b, 'Wohnung 2', 'apartment', '2000-01-01');
    INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (v_ua, 'living_area', 60, '2000-01-01'), (v_ub, 'living_area', 40, '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES
        (p_base + 101, 'lease_residential', v_own, 'active', '2020-01-01', NULL, 'T-101', 'in_advance_first', 1),
        (p_base + 102, 'lease_residential', v_own, 'active', '2020-01-01', make_date(p_year, 6, 30), 'T-102', 'in_advance_first', 1),
        (p_base + 103, 'lease_residential', v_own, 'active', make_date(p_year, 7, 1), NULL, 'T-103', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) SELECT id, 'residential' FROM contracts_immo WHERE id BETWEEN p_base + 101 AND p_base + 103;
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES
        (p_base + 101, v_ua, 'main', '2020-01-01', NULL), (p_base + 102, v_ub, 'main', '2020-01-01', make_date(p_year, 6, 30)), (p_base + 103, v_ub, 'main', make_date(p_year, 7, 1), NULL);
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES
        (p_base + 101, p_base + 2, 'tenant', true, '2020-01-01', NULL), (p_base + 102, p_base + 3, 'tenant', true, '2020-01-01', make_date(p_year, 6, 30)), (p_base + 103, p_base + 4, 'tenant', true, make_date(p_year, 7, 1), NULL);
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES
        (p_base + 101, 'prepayment_operating', 150, '2020-01-01', 'operating_costs'), (p_base + 102, 'prepayment_operating', 100, '2020-01-01', 'operating_costs'), (p_base + 103, 'prepayment_operating', 100, make_date(p_year, 7, 1), 'operating_costs');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (p_base + 30, 'S7-' || p_base, 'Kreis Test', 'building', v_own, '2000-01-01') RETURNING id INTO v_g;
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (v_g, v_b, '2000-01-01');
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, vacancy_mode_code, valid_from, rounding_scale) VALUES (v_g, 'property_tax', 'Grundsteuer nach Fläche', 'landlord_bears', '2000-01-01', 2) RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'metric', 'living_area', true);
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code, document_id) VALUES ('property_tax', v_g, 'Grundsteuer ' || p_year, make_date(p_year, 1, 1), make_date(p_year, 12, 31), 7320.00, 'confirmed', NULL);
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, labor_amount, tax35a_type_code, status_code) VALUES ('street_cleaning', v_g, 'Winterdienst ' || p_year, make_date(p_year, 1, 1), make_date(p_year, 12, 31), 1200.00, 400.00, 'household_service', 'confirmed');
    RETURN v_g;
END
$f$;
DO $$
DECLARE
    v_y integer := extract(year FROM CURRENT_DATE)::integer - 1;
    v_g integer; v_s integer; v_r jsonb; v_ta integer; v_tb integer; v_tc integer; v_n integer; v_obj bigint; v_s2 integer; v_id bigint; v_bal numeric;
BEGIN
    v_g := pg_temp.fixture(97300, v_y);
    -- Mieter C zahlt hohe Vorauszahlungen: Guthaben; Mieter A und B: Nachzahlung
    UPDATE contract_items_immo SET amount = 1500 WHERE contract_id = 97403 AND item_type_code = 'prepayment_operating';
    v_s := (immo_settlement_create(jsonb_build_object('billing_group_id', v_g)) ->> 'settlement_id')::integer;
    PERFORM immo_settlement_calculate(v_s, '{}');
    SELECT id INTO v_ta FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 97401;
    SELECT id INTO v_tb FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 97402;
    SELECT id INTO v_tc FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 97403;
    IF (SELECT balance FROM settlement_tenants_immo WHERE id = v_ta) <= 0 OR (SELECT balance FROM settlement_tenants_immo WHERE id = v_tc) >= 0 THEN
        RAISE EXCEPTION 'Aufbau: A % C %', (SELECT balance FROM settlement_tenants_immo WHERE id = v_ta), (SELECT balance FROM settlement_tenants_immo WHERE id = v_tc); END IF;
    -- Zustellung vor dem Festschreiben ist nicht möglich
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_settlement_record_delivery('{"settlement_tenant_id":%s,"channel_code":"hand_delivery","delivered_on":"%s-03-01"}')$q$, v_ta, v_y + 1), 'IMMO_STATE');
    -- festschreiben (Warnungen mit Begründung bestätigen)
    FOR v_id IN SELECT f.id FROM compliance_findings_immo f WHERE f.entity_type = 'settlement' AND f.entity_id = v_s AND f.status_code = 'open' AND f.severity_code <> 'info' LOOP
        PERFORM immo_compliance_confirm(v_id, 'Bestätigt im Test mit ausreichender Begründung');
    END LOOP;
    v_r := immo_settlement_finalize(v_s);
    IF v_r ->> 'status' <> 'final' THEN RAISE EXCEPTION 'Festschreiben: %', v_r; END IF;
    SELECT count(*) INTO v_n FROM charges_immo WHERE settlement_id = v_s AND origin_code = 'settlement' AND status_code <> 'cancelled' AND reverses_charge_id IS NULL;
    IF v_n <> 3 THEN RAISE EXCEPTION 'Sollstellungen nach Festschreiben: %', v_n; END IF;
    -- fristgerechte Zustellung an B: Nachzahlung bleibt, Einwendungsfrist entsteht (Zeitraum aus dem Rechtsparameter)
    v_r := immo_settlement_record_delivery(jsonb_build_object('settlement_tenant_id', v_tb, 'channel_code', 'hand_delivery', 'delivered_on', make_date(v_y + 1, 3, 1)));
    IF (v_r ->> 'claim_capped')::boolean OR (v_r ->> 'objection_until')::date <> make_date(v_y + 2, 3, 1) THEN RAISE EXCEPTION 'fristgerecht: %', v_r; END IF;
    IF v_r ->> 'status' <> 'sent' AND v_r ->> 'status' <> 'final' THEN RAISE EXCEPTION 'Status nach erster Zustellung: %', v_r ->> 'status'; END IF;
    IF NOT EXISTS (SELECT 1 FROM deadlines_immo WHERE entity_type = 'settlement_tenant' AND entity_id = v_tb AND deadline_type_code = 'settlement_objection') THEN RAISE EXCEPTION 'Einwendungsfrist fehlt'; END IF;
    PERFORM pg_temp.eq('Nachzahlung B bleibt', (SELECT balance_payable FROM settlement_tenants_immo WHERE id = v_tb), (SELECT balance FROM settlement_tenants_immo WHERE id = v_tb));
    -- verspätete Zustellung an A (zwölf Monate nach Ende des Zeitraums überschritten): Nachzahlung 0, Sollstellung gegengebucht
    v_bal := (SELECT balance FROM settlement_tenants_immo WHERE id = v_ta);
    v_r := immo_settlement_record_delivery(jsonb_build_object('settlement_tenant_id', v_ta, 'channel_code', 'hand_delivery', 'delivered_on', make_date(v_y + 2, 1, 10)));
    IF NOT (v_r ->> 'claim_capped')::boolean THEN RAISE EXCEPTION 'nicht gekappt: %', v_r; END IF;
    PERFORM pg_temp.eq('Nachzahlung A gekappt', (SELECT balance_payable FROM settlement_tenants_immo WHERE id = v_ta), 0);
    PERFORM pg_temp.eq('Saldo A unverändert', (SELECT balance FROM settlement_tenants_immo WHERE id = v_ta), v_bal);
    IF EXISTS (SELECT 1 FROM charges_immo WHERE settlement_id = v_s AND contract_id = 97401 AND origin_code = 'settlement' AND status_code <> 'cancelled' AND reverses_charge_id IS NULL) THEN RAISE EXCEPTION 'Sollstellung A bleibt'; END IF;
    IF NOT EXISTS (SELECT 1 FROM compliance_findings_immo WHERE entity_type = 'settlement' AND entity_id = v_s AND rule_code = 'SETTLEMENT-DEADLINE-EXCEEDED' AND status_code = 'open') THEN
        RAISE EXCEPTION 'Befund Fristüberschreitung fehlt: %', (SELECT jsonb_agg(rule_code || ':' || status_code) FROM compliance_findings_immo WHERE entity_type = 'settlement' AND entity_id = v_s); END IF;
    -- verspätete Zustellung an C: das Guthaben bleibt
    v_r := immo_settlement_record_delivery(jsonb_build_object('settlement_tenant_id', v_tc, 'channel_code', 'hand_delivery', 'delivered_on', make_date(v_y + 2, 1, 10)));
    IF (v_r ->> 'claim_capped')::boolean THEN RAISE EXCEPTION 'Guthaben gekappt'; END IF;
    IF (SELECT balance_payable FROM settlement_tenants_immo WHERE id = v_tc) IS DISTINCT FROM (SELECT balance_payable FROM settlement_tenants_immo WHERE id = v_tc) OR (SELECT balance FROM settlement_tenants_immo WHERE id = v_tc) >= 0 THEN RAISE EXCEPTION 'Guthaben C'; END IF;
    IF v_r ->> 'status' <> 'delivered' THEN RAISE EXCEPTION 'Status nach allen Zustellungen: %', v_r ->> 'status'; END IF;
    -- Ausnahme "nicht zu vertreten": Begründung Pflicht, danach gilt die Nachzahlung wieder
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_settlement_deadline_excuse(%s, 'kurz')$q$, v_ta), 'IMMO_REASON_REQUIRED');
    PERFORM immo_settlement_deadline_excuse(v_ta, 'Der Vermieter hat die Verspätung nicht zu vertreten: Der Bescheid des Versorgers kam erst im Dezember');
    PERFORM pg_temp.eq('Nachzahlung A wieder gültig', (SELECT balance_payable FROM settlement_tenants_immo WHERE id = v_ta), v_bal);
    IF (SELECT claim_capped FROM settlement_tenants_immo WHERE id = v_ta) THEN RAISE EXCEPTION 'Kappung bleibt'; END IF;
    -- Sollstellung genau einmal, auch bei wiederholtem Aufruf
    PERFORM immo_charges_from_settlement(v_s, NULL);
    PERFORM immo_charges_from_settlement(v_s, NULL);
    SELECT count(*) INTO v_n FROM charges_immo WHERE settlement_id = v_s AND contract_id = 97401 AND origin_code = 'settlement' AND status_code <> 'cancelled' AND reverses_charge_id IS NULL;
    IF v_n <> 1 THEN RAISE EXCEPTION 'Sollstellung A nach Ausnahme: %', v_n; END IF;
    SELECT count(*) INTO v_n FROM charges_immo WHERE settlement_id = v_s AND origin_code = 'settlement' AND status_code <> 'cancelled' AND reverses_charge_id IS NULL;
    IF v_n <> 3 THEN RAISE EXCEPTION 'Sollstellungen insgesamt: %', v_n; END IF;
    -- Einwendung: erfassen, Abschluss gesperrt, bearbeiten, abschließen
    v_r := immo_settlement_objection_save(jsonb_build_object('settlement_tenant_id', v_tb, 'received_on', make_date(v_y + 1, 4, 1), 'summary', 'Die Grundsteuer erscheint zu hoch', 'items', jsonb_build_array(jsonb_build_object('cost_type_code', 'property_tax', 'claim_text', 'zu hoch'))));
    v_obj := (v_r ->> 'objection_id')::bigint;
    IF v_obj IS NULL THEN RAISE EXCEPTION 'Einwendung: %', v_r; END IF;
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_close(' || v_s || ')', 'IMMO_');
    PERFORM immo_settlement_objection_status(jsonb_build_object('objection_id', v_obj, 'status_code', 'answered'));
    v_r := immo_settlement_close(v_s);
    IF (SELECT status_code FROM settlements_immo WHERE id = v_s) <> 'closed' THEN RAISE EXCEPTION 'Abschluss: %', v_r; END IF;
    -- Korrektur nach Fristablauf zum Nachteil des Mieters: neue Fassung mit höherer Grundsteuer, die Regel sperrt
    v_r := immo_settlement_new_version(v_s, 'Korrektur der Grundsteuer nach neuem Bescheid');
    v_s2 := (v_r ->> 'settlement_id')::integer;
    UPDATE cost_items_immo SET amount_gross = amount_gross + 1000 WHERE billing_group_id = v_g AND cost_type_code = 'property_tax';
    PERFORM immo_settlement_calculate(v_s2, '{}');
    v_r := immo_rule_correction_after_deadline(v_s2, jsonb_build_object('as_of', make_date(v_y + 2, 2, 1)));
    IF jsonb_array_length(v_r) < 2 THEN RAISE EXCEPTION 'Korrektur nach Fristablauf: %', v_r; END IF;
    IF jsonb_array_length(immo_rule_correction_after_deadline(v_s2, jsonb_build_object('as_of', make_date(v_y + 1, 6, 1)))) <> 0 THEN RAISE EXCEPTION 'vor Fristablauf kein Befund'; END IF;
    -- eine Fassung, die den Mieter besserstellt, löst nichts aus
    UPDATE cost_items_immo SET amount_gross = amount_gross - 2000 WHERE billing_group_id = v_g AND cost_type_code = 'property_tax';
    PERFORM immo_settlement_calculate(v_s2, '{}');
    IF jsonb_array_length(immo_rule_correction_after_deadline(v_s2, jsonb_build_object('as_of', make_date(v_y + 2, 2, 1)))) <> 0 THEN RAISE EXCEPTION 'Besserstellung löst Befund aus'; END IF;
    RAISE NOTICE 'OK 252-s7-fristen-kappung-einwendung-abschluss';
END
$$;
ROLLBACK;
