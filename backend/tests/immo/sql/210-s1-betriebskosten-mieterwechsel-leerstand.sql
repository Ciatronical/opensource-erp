-- 210-s1-betriebskosten-mieterwechsel-leerstand.sql: Abrechnungsgerüst (Kürzel s1), kalte Betriebskosten in einem Schaltjahr
-- Mieterwechsel mitten im Jahr, Leerstand beim Vermieter, Fläche mal Tage, Vorauszahlungen, Saldo, Idempotenz, Handkorrektur, Sperre, Fehlerfälle.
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
DECLARE
    v_own integer; v_b integer; v_g integer; v_s integer; v_r jsonb; v_rule integer;
    ua integer; ub integer; uc integer; ca integer; cb1 integer; cb2 integer; cc integer;
    v_amt numeric; v_lines1 integer; v_sum1 numeric; v_total_before numeric; v_t integer;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (94001, 'company'), (94002, 'natural_person'), (94003, 'natural_person'), (94004, 'natural_person'), (94005, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (94001, 'legal', 'Muster Verwaltung S1', '2000-01-01'), (94002, 'legal', 'Mieter Anton', '2000-01-01'),
        (94003, 'legal', 'Mieterin Berta', '2000-01-01'), (94004, 'legal', 'Mieter Carl', '2000-01-01'), (94005, 'legal', 'Mieterin Dora', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (94001, 94001, 'Muster S1', '2000-01-01') RETURNING id INTO v_own;
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (94010, 'Haus 210', 'apartment_building', '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (94021, v_b, 'A', 'apartment', '2000-01-01'), (94022, v_b, 'B', 'apartment', '2000-01-01'), (94023, v_b, 'C', 'apartment', '2000-01-01');
    ua := 94021; ub := 94022; uc := 94023;
    INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (ua, 'living_area', 60, '2000-01-01'), (ub, 'living_area', 40, '2000-01-01'), (uc, 'living_area', 100, '2000-01-01');
    -- Verträge: A ganzes Jahr; B Wechsel zum 01.07.2024; C leer bis 31.03.2024
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES
        (94101, 'lease_residential', v_own, 'active', '2020-01-01', NULL, 'S1-101', 'in_advance_first', 1),
        (94102, 'lease_residential', v_own, 'active', '2020-01-01', '2024-06-30', 'S1-102', 'in_advance_first', 1),
        (94103, 'lease_residential', v_own, 'active', '2024-07-01', NULL, 'S1-103', 'in_advance_first', 1),
        (94104, 'lease_residential', v_own, 'active', '2024-04-01', NULL, 'S1-104', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) SELECT id, 'residential' FROM contracts_immo WHERE id BETWEEN 94101 AND 94104;
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES
        (94101, ua, 'main', '2020-01-01', NULL), (94102, ub, 'main', '2020-01-01', '2024-06-30'), (94103, ub, 'main', '2024-07-01', NULL), (94104, uc, 'main', '2024-04-01', NULL);
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES
        (94101, 94002, 'tenant', true, '2020-01-01', NULL), (94102, 94003, 'tenant', true, '2020-01-01', '2024-06-30'),
        (94103, 94004, 'tenant', true, '2024-07-01', NULL), (94104, 94005, 'tenant', true, '2024-04-01', NULL);
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (94101, 'prepayment_operating', 150, '2020-01-01', 'operating_costs');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (94030, 'S1-210', 'Kreis 210', 'building', v_own, '2000-01-01') RETURNING id INTO v_g;
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (v_g, v_b, '2000-01-01');
    -- Verteilregel Grundsteuer: Fläche mal Tage, Leerstand beim Vermieter
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, vacancy_mode_code, valid_from, rounding_scale) VALUES (v_g, 'property_tax', 'Grundsteuer nach Fläche', 'landlord_bears', '2000-01-01', 2) RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'metric', 'living_area', true);
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('property_tax', v_g, 'Grundsteuer 2024', '2024-01-01', '2024-12-31', 7320.00, 'confirmed');
    INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (v_g, 'operating_costs', v_own, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;

    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF NOT (v_r ->> 'ok')::boolean THEN RAISE EXCEPTION 'Ergebnis: %', v_r; END IF;
    IF v_r ->> 'status' <> 'calculated' THEN RAISE EXCEPTION 'Status: %', v_r ->> 'status'; END IF;
    -- fünf Nutzungsabschnitte: A, B alt, B neu, C leer, C neu
    IF (SELECT count(*) FROM settlement_tenants_immo WHERE settlement_id = v_s) <> 5 THEN RAISE EXCEPTION 'Mieterzeilen: %', (SELECT jsonb_agg(to_jsonb(t)) FROM settlement_tenants_immo t WHERE settlement_id = v_s); END IF;
    -- Schlüssel Fläche mal Tage: 0,10 EUR je m2 und Tag
    PERFORM pg_temp.eq('A', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94101), 2196.00);
    PERFORM pg_temp.eq('B alt (182 Tage)', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94102), 728.00);
    PERFORM pg_temp.eq('B neu (184 Tage)', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94103), 736.00);
    PERFORM pg_temp.eq('C Mieter (275 Tage)', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94104), 2750.00);
    PERFORM pg_temp.eq('C Leerstand (91 Tage) beim Vermieter', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND recipient_kind_code = 'vacancy'), 910.00);
    IF (SELECT use_days FROM settlement_tenants_immo WHERE settlement_id = v_s AND recipient_kind_code = 'vacancy') <> 91 THEN RAISE EXCEPTION 'Leerstandstage'; END IF;
    -- Summe aller Zeilen = Kosten; Vermieteranteil als eigene Summe
    PERFORM pg_temp.eq('Summe Zeilen', (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s), 7320.00);
    PERFORM pg_temp.eq('Kostensumme', (SELECT allocable_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax'), 7320.00);
    PERFORM pg_temp.eq('Vermieteranteil', (SELECT landlord_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax'), 910.00);
    PERFORM pg_temp.eq('Mieteranteil', (SELECT tenant_total FROM settlement_cost_totals_immo WHERE settlement_id = v_s AND cost_type_code = 'property_tax'), 6410.00);
    PERFORM pg_temp.eq('Kopf Vermieteranteil', (SELECT total_landlord_share FROM settlements_immo WHERE id = v_s), 910.00);
    PERFORM pg_temp.eq('Kopf Mieteranteil', (SELECT total_tenant_share FROM settlements_immo WHERE id = v_s), 6410.00);
    -- Vorauszahlungen A: 12 mal 150 = 1800, Saldo 396
    PERFORM pg_temp.eq('Vorauszahlung A', (SELECT prepay_used FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94101), 1800.00);
    PERFORM pg_temp.eq('Saldo A', (SELECT balance FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94101), 396.00);
    PERFORM pg_temp.eq('zahlbar A', (SELECT balance_payable FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94101), 396.00);
    -- Rechenweg: jede Zeile hat Erläuterung und Zeitanteil
    IF EXISTS (SELECT 1 FROM settlement_lines_immo WHERE settlement_id = v_s AND (explanation IS NULL OR key_label IS NULL)) THEN RAISE EXCEPTION 'Zeile ohne Erläuterung'; END IF;
    IF NOT EXISTS (SELECT 1 FROM settlement_lines_immo l WHERE l.settlement_id = v_s AND l.key_type_code = 'metric' AND l.time_denominator = 366 AND l.time_numerator = 182) THEN
        RAISE EXCEPTION 'Zeitanteil 182/366 fehlt: %', (SELECT jsonb_agg(to_jsonb(l)) FROM settlement_lines_immo l WHERE settlement_id = v_s);
    END IF;
    -- Segmente: Mieterwechsel 30.06./01.07. und Ende des Leerstands 31.03./01.04.
    IF NOT EXISTS (SELECT 1 FROM settlement_segments_immo WHERE settlement_id = v_s AND segment_from = '2024-07-01') OR NOT EXISTS (SELECT 1 FROM settlement_segments_immo WHERE settlement_id = v_s AND segment_to = '2024-03-31') THEN
        RAISE EXCEPTION 'Segmentgrenzen fehlen: %', (SELECT jsonb_agg(to_jsonb(g)) FROM settlement_segments_immo g WHERE settlement_id = v_s);
    END IF;
    IF (SELECT sum(days) FROM settlement_segments_immo WHERE settlement_id = v_s) <> 366 THEN RAISE EXCEPTION 'Segmenttage'; END IF;
    -- Der Platzhalter ersetzt keine Heizung: keine Heizkostenart vorhanden, also kein Befund
    IF jsonb_typeof(v_r -> 'contract') <> 'object' THEN RAISE EXCEPTION 'Schnittstelle fehlt'; END IF;

    -- Idempotenz: zweiter Lauf liefert dieselben Zeilen und Summen
    SELECT count(*), sum(amount) INTO v_lines1, v_sum1 FROM settlement_lines_immo WHERE settlement_id = v_s;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (SELECT count(*) FROM settlement_lines_immo WHERE settlement_id = v_s) <> v_lines1 OR (SELECT sum(amount) FROM settlement_lines_immo WHERE settlement_id = v_s) <> v_sum1 THEN RAISE EXCEPTION 'nicht idempotent'; END IF;
    IF (SELECT count(*) FROM settlement_tenants_immo WHERE settlement_id = v_s) <> 5 THEN RAISE EXCEPTION 'Mieterzeilen nach zweitem Lauf'; END IF;
    IF (SELECT count(*) FROM settlement_cost_totals_immo WHERE settlement_id = v_s) <> 1 THEN RAISE EXCEPTION 'Kostensummen doppelt'; END IF;

    -- Handkorrektur und manuelle Vorauszahlungskorrektur bleiben bei der Neuberechnung
    INSERT INTO settlement_adjustments_immo (settlement_id, adjustment_kind_code, cost_type_code, contract_id, amount, reason) VALUES (v_s, 'surcharge', 'property_tax', 94101, 25.00, 'Nachberechnung Gebühr');
    UPDATE settlement_tenants_immo SET prepay_manual_corr = -100, prepay_manual_reason = 'Vorauszahlung Dezember versehentlich doppelt gebucht' WHERE settlement_id = v_s AND contract_id = 94101;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('A mit Handkorrektur', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94101), 2221.00);
    PERFORM pg_temp.eq('Vorauszahlung A mit Korrektur', (SELECT prepay_used FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94101), 1700.00);
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('A mit Handkorrektur nach drittem Lauf', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 94101), 2221.00);
    IF (SELECT count(*) FROM settlement_lines_immo WHERE settlement_id = v_s AND line_kind_code = 'adjustment') <> 1 THEN RAISE EXCEPTION 'Handkorrektur doppelt oder fehlt'; END IF;
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'PREPAYMENT-MANUAL-CORRECTION') THEN RAISE EXCEPTION 'Befund Vorauszahlungskorrektur fehlt'; END IF;

    -- Sperre und Fehlerfälle
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_calculate(999999)', 'IMMO_NOT_FOUND');
    UPDATE settlements_immo SET is_locked = true WHERE id = v_s;
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_calculate(' || v_s || ')', 'IMMO_LOCKED');
    PERFORM set_config('oserp.allow_locked_write', 'on', true);
    UPDATE settlements_immo SET is_locked = false WHERE id = v_s;
    RAISE NOTICE 'OK 210-s1-betriebskosten-mieterwechsel-leerstand';
END
$$;
ROLLBACK;
