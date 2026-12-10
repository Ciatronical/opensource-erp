-- 251-s7-mieterblatt-formpruefung-vorschau.sql: Mieterblatt (alle Pflichtbestandteile), Formprüfung (I-022), Vorschau mitten im Jahr (I-013), Fristen-Ampel, Belegeinsicht, Cockpit, Lesen.
-- Frei erfundene Daten; das Abrechnungsjahr ist das Vorjahr des Laufdatums.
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
    v_g integer; v_s integer; v_r jsonb; v_t integer; v_sheet jsonb; v_f jsonb; v_cnt integer; v_item bigint; v_full numeric; v_half numeric; v_fc numeric;
BEGIN
    v_g := pg_temp.fixture(97100, v_y);
    v_s := (immo_settlement_create(jsonb_build_object('billing_group_id', v_g)) ->> 'settlement_id')::integer;
    -- vor der Berechnung gibt es keine Mieterblätter
    IF jsonb_array_length(immo_settlement_sheet(v_s) -> 'sheets') <> 0 THEN RAISE EXCEPTION 'Blatt ohne Berechnung'; END IF;
    PERFORM immo_settlement_calculate(v_s, '{}');
    v_t := (SELECT id FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 97201);
    -- Mieterblatt: alle Pflichtbestandteile
    v_r := immo_settlement_sheet(v_s, v_t);
    v_sheet := v_r -> 'sheet';
    IF v_sheet IS NULL OR jsonb_array_length(immo_settlement_sheet(v_s) -> 'sheets') <> 3 THEN RAISE EXCEPTION 'Blätter: %', left(v_r::text, 400); END IF;
    -- Pflichtbestandteile: Absender, Empfänger, Zeitraum, Kostenarten mit Gesamtkosten, Schlüssel und Anteil, Vorauszahlungen, Ergebnis, Bankverbindung, Hinweise, Fristen
    IF NOT (v_sheet ?& ARRAY['sender','recipient','period','cost_types','prepayments','result','bank','notices','deadlines','new_prepayment','form_check']) THEN
        RAISE EXCEPTION 'Blattbestandteile fehlen: %', (SELECT jsonb_agg(k) FROM jsonb_object_keys(v_sheet) k); END IF;
    IF jsonb_array_length(v_sheet -> 'cost_types') = 0 THEN RAISE EXCEPTION 'keine Kostenarten'; END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v_sheet -> 'cost_types') c WHERE c ->> 'total_cost' IS NULL OR immo_blank(c ->> 'key_text') OR c ->> 'tenant_key_value' IS NULL OR c ->> 'amount' IS NULL) THEN
        RAISE EXCEPTION 'Kostenart ohne Gesamtkosten, Schlüssel oder Anteil: %', v_sheet -> 'cost_types'; END IF;
    -- Hinweise: Belegeinsicht (§ 259 BGB), Einwendungsfrist, Fälligkeit
    IF NOT (SELECT bool_and(c) FROM (SELECT EXISTS (SELECT 1 FROM jsonb_array_elements(v_sheet -> 'notices') n WHERE n ->> 'code' = k) AS c FROM unnest(ARRAY['EVIDENCE_INSPECTION','OBJECTION_PERIOD','PAYMENT_DUE']) k) q) THEN
        RAISE EXCEPTION 'Hinweise: %', v_sheet -> 'notices'; END IF;
    IF v_sheet -> 'bank' ->> 'iban' IS NULL THEN RAISE EXCEPTION 'Bankverbindung fehlt: %', v_sheet -> 'bank'; END IF;
    -- der Zeitanteil des Mieterwechsels steht auf dem Blatt: Mieter B (alt) nur bis 30.06.
    IF (immo_settlement_sheet(v_s, (SELECT id FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 97202)) -> 'sheet' -> 'period' ->> 'use_to')::date <> make_date(v_y, 6, 30) THEN
        RAISE EXCEPTION 'Nutzungszeit'; END IF;
    PERFORM pg_temp.eq('Saldo im Blatt', (v_sheet -> 'result' ->> 'balance')::numeric, (SELECT balance FROM settlement_tenants_immo WHERE id = v_t));
    -- Formprüfung: vollständig berechnete Abrechnung ist in Ordnung (Pflichtpunkte)
    v_f := immo_settlement_form_check(v_t);
    IF NOT (v_f ->> 'complete')::boolean THEN RAISE EXCEPTION 'Formprüfung: %', v_f -> 'missing'; END IF;
    IF jsonb_array_length(v_f -> 'items') < 6 THEN RAISE EXCEPTION 'Formprüfung zu knapp: %', v_f; END IF;
    -- fehlt die Erläuterung des Schlüssels, schlägt die Formprüfung an
    UPDATE settlement_lines_immo SET key_label = NULL WHERE settlement_tenant_id = v_t AND line_kind_code IN ('cost_share', 'direct_cost');
    v_f := immo_settlement_form_check(v_t);
    IF (v_f ->> 'complete')::boolean OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_f -> 'missing') m WHERE m ->> 'code' = 'FORM-SHARE-CALC') THEN RAISE EXCEPTION 'Formprüfung schlug nicht an: %', v_f -> 'missing'; END IF;
    -- und die Regel macht daraus einen sperrenden Befund
    v_r := immo_rule_settlement_sheet_form_incomplete(v_s, '{}');
    IF jsonb_array_length(v_r) < 1 THEN RAISE EXCEPTION 'Regel ohne Befund'; END IF;
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_sheet(' || v_s || ', 999999999)', 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_form_check(999999999)', 'IMMO_NOT_FOUND');
    -- Fristen-Ampel: Frist aus dem Rechtsparameter, noch nichts zugestellt
    v_r := immo_settlement_deadlines(jsonb_build_object('settlement_id', v_s, 'as_of', make_date(v_y + 1, 1, 15)));
    IF jsonb_array_length(v_r -> 'rows') < 3 OR v_r ->> 'light' NOT IN ('ok', 'soon', 'overdue') THEN RAISE EXCEPTION 'Ampel: %', v_r; END IF;
    IF (v_r ->> 'deadline_on')::date <> make_date(v_y + 1, 12, 31) THEN RAISE EXCEPTION 'Frist: %', v_r ->> 'deadline_on'; END IF;
    v_r := immo_settlement_deadlines(jsonb_build_object('settlement_id', v_s, 'as_of', make_date(v_y + 2, 1, 15)));
    IF v_r ->> 'light' <> 'overdue' THEN RAISE EXCEPTION 'Ampel nach Fristablauf: %', v_r ->> 'light'; END IF;
    -- Belegeinsicht: Kostenarten mit Posten und Dokumenthinweis
    v_r := immo_settlement_evidence_for_tenant(jsonb_build_object('settlement_id', v_s, 'settlement_tenant_id', v_t));
    IF jsonb_typeof(v_r) <> 'object' OR NOT (v_r ->> 'ok')::boolean THEN RAISE EXCEPTION 'Belegeinsicht: %', v_r; END IF;
    -- Lesen mit Zeilen
    v_r := immo_settlement_get(jsonb_build_object('settlement_id', v_s, 'include_lines', true));
    IF (v_r -> 'settlement' ->> 'id')::integer <> v_s THEN RAISE EXCEPTION 'Lesen: %', left(v_r::text, 300); END IF;
    -- Cockpit je Eigentümer und Jahr
    v_r := immo_settlement_cockpit(jsonb_build_object('owner_id', 97101, 'year', v_y));
    IF NOT (v_r ->> 'ok')::boolean OR v_r::text NOT LIKE '%' || v_s || '%' THEN RAISE EXCEPTION 'Cockpit: %', left(v_r::text, 400); END IF;
    -- Vorschau mitten im Jahr: eine Kostenart nur für das erste Halbjahr gebucht, hochgerechnet auf das Jahr
    UPDATE cost_items_immo SET period_to = make_date(v_y, 6, 30), amount_gross = 1000 WHERE billing_group_id = v_g AND cost_type_code = 'street_cleaning';
    v_r := immo_settlement_forecast(jsonb_build_object('billing_group_id', v_g, 'period_from', make_date(v_y, 1, 1), 'period_to', make_date(v_y, 12, 31), 'as_of', make_date(v_y, 6, 30)));
    SELECT (x ->> 'projected')::numeric, (x ->> 'booked')::numeric INTO v_full, v_half FROM jsonb_array_elements(v_r -> 'cost_types') x WHERE x ->> 'cost_type_code' = 'street_cleaning';
    PERFORM pg_temp.eq('Hochrechnung Jahr', v_full, round(1000.0 * 365 / 181, 2), 0.02);
    PERFORM pg_temp.eq('bisher gebucht', v_half, 1000);
    IF jsonb_array_length(v_r -> 'tenants') < 3 OR (v_r -> 'totals' ->> 'projected_costs') IS NULL THEN RAISE EXCEPTION 'Vorschau Mieter: %', left(v_r::text, 400); END IF;
    -- die Vorschau hinterlässt keine Spuren: keine Probeabrechnung, keine Hochrechnungsposten
    IF EXISTS (SELECT 1 FROM settlements_immo WHERE billing_group_id = v_g AND scenario = 'forecast') OR EXISTS (SELECT 1 FROM cost_items_immo WHERE title = 'Hochrechnung' AND billing_group_id = v_g) THEN RAISE EXCEPTION 'Vorschau hinterließ Daten'; END IF;
    IF (SELECT count(*) FROM settlements_immo WHERE billing_group_id = v_g) <> 1 THEN RAISE EXCEPTION 'Abrechnungen verändert'; END IF;
    -- speichern
    v_r := immo_settlement_forecast(jsonb_build_object('billing_group_id', v_g, 'period_from', make_date(v_y, 1, 1), 'period_to', make_date(v_y, 12, 31), 'as_of', make_date(v_y, 6, 30), 'save', true));
    IF (v_r ->> 'forecast_id') IS NULL OR NOT EXISTS (SELECT 1 FROM settlement_forecasts_immo WHERE id = (v_r ->> 'forecast_id')::integer) THEN RAISE EXCEPTION 'Vorschau nicht gespeichert'; END IF;
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_forecast(''{"billing_group_id":999999999}'')', 'IMMO_NOT_FOUND');
    RAISE NOTICE 'OK 251-s7-mieterblatt-formpruefung-vorschau';
END
$$;
ROLLBACK;
