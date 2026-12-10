-- 245-s6-co2-erstattung-selbstversorger.sql: CO2-Kostenaufteilung (s6): Erstattungsanspruch des Mieters bei Selbstversorgung (§ 6 Abs. 2 CO2KostAufG): Einstufung der Wohnung,
-- Frist von zwölf Monaten ab der Lieferantenabrechnung (immo_deadline_compute), eigene Geräte (Kürzung 5 Prozent), gewerbliche Nutzung, Rückfall-Berechnung,
-- Lieferzeitraum vor oder über den Beginn der Aufteilung, Speichern, Fristenwesen, Entscheidung und Verrechnung. Neutrale Daten, Zahlen von Hand gerechnet.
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
 DECLARE v_s integer; v_r jsonb; v_id integer; v_inv date; v_c jsonb; v_sid integer; v_dl integer;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (9650, 'company'), (9651, 'natural_person'), (9652, 'natural_person'), (9653, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9650, 'legal', 'Muster Verwaltung 9650', '2000-01-01'), (9651, 'legal', 'Mieter A', '2000-01-01'), (9652, 'legal', 'Mieter B', '2000-01-01'), (9653, 'legal', 'Mieter C', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9650, 9650, 'Muster 9650', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (96500, 'Haus 9650', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (96503, 'S6-9650', 'Kreis 9650', 'building', 9650, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (96503, 96500, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (965001, 96500, 'Wohnung 1', 'apartment', '2000-01-01'), (965002, 96500, 'Wohnung 2', 'apartment', '2000-01-01'), (965003, 96500, 'Wohnung 3', 'apartment', '2000-01-01');
    INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, valid_from) VALUES ('living_area', 965001, 50, '2000-01-01'), ('living_area', 965002, 70, '2000-01-01'), ('living_area', 965003, 80, '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES (965031, 'lease_residential', 9650, 'active', '2020-01-01', 'S6-9650-1', 'in_advance_first', 1), (965032, 'lease_residential', 9650, 'active', '2020-01-01', 'S6-9650-2', 'in_advance_first', 1), (965033, 'lease_residential', 9650, 'active', '2020-01-01', 'S6-9650-3', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (965031, 'residential'), (965032, 'residential'), (965033, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (965031, 965001, 'main', '2020-01-01'), (965032, 965002, 'main', '2020-01-01'), (965033, 965003, 'main', '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (965031, 9651, 'tenant', true, '2020-01-01'), (965032, 9652, 'tenant', true, '2020-01-01'), (965033, 9653, 'tenant', true, '2020-01-01');
    -- Wohnung 2 (70 m2) versorgt sich selbst mit Gas (eigener Liefervertrag); Rechnung des Lieferanten vom 15.03.2024 über 01.03.2023 bis 29.02.2024 (366 Tage):
    -- 3000 kg und 270,00 EUR CO2-Kosten ausgewiesen. 3000 / 70 = 42,857 gerundet 42,9 kg je m2: Stufe 42 bis 47: Vermieter 70 Prozent, Anspruch 189,00 EUR.
    v_c := immo_co2_claim_calculate('{"contract_id": 965032, "period_from": "2023-03-01", "period_to": "2024-02-29", "invoice_issued_on": "2024-03-15", "claimed_on": "2025-03-14",
        "fuel_medium_code": "gas", "co2_kg": 3000, "co2_cost": 270.00}');
    PERFORM pg_temp.eq('Anspruch', (v_c ->> 'claim_amount')::numeric, 189.00);
    PERFORM pg_temp.eq('Kennzahl', (v_c ->> 'kg_per_m2_year')::numeric, 42.9, 0.0001);
    PERFORM pg_temp.eq('Vermieter Prozent', (v_c ->> 'landlord_pct')::numeric, 70, 0.0001);
    PERFORM pg_temp.eq('Fläche', (v_c ->> 'area_m2')::numeric, 70, 0.0001);
    -- Frist: zwölf Monate ab der Abrechnung des Lieferanten = 15.03.2025 (Samstag), verschoben auf den nächsten Werktag, Montag 17.03.2025
    IF (v_c ->> 'deadline_on')::date <> DATE '2025-03-17' OR NOT (v_c ->> 'is_in_time')::boolean THEN RAISE EXCEPTION 'Frist oder Rechtzeitigkeit: %', v_c; END IF;
    -- verspätet (nach dem 17.03.2025)
    v_c := immo_co2_claim_calculate('{"contract_id": 965032, "period_from": "2023-03-01", "period_to": "2024-02-29", "invoice_issued_on": "2024-03-15", "claimed_on": "2025-03-18",
        "co2_kg": 3000, "co2_cost": 270.00}');
    IF (v_c ->> 'is_in_time')::boolean THEN RAISE EXCEPTION 'verspätet erwartet'; END IF;
    -- eigene Geräte des Mieters: Kürzung um 5 Prozent (Rechtsparameter): 189,00 mal 0,95 = 179,55
    v_c := immo_co2_claim_calculate('{"contract_id": 965032, "period_from": "2023-03-01", "period_to": "2024-02-29", "invoice_issued_on": "2024-03-15", "claimed_on": "2025-03-14",
        "co2_kg": 3000, "co2_cost": 270.00, "has_own_devices": true}');
    PERFORM pg_temp.eq('eigene Geräte', (v_c ->> 'claim_amount')::numeric, 179.55);
    -- gewerbliche Nutzung ohne getrennte Erfassung: kein Anspruch; mit Nachweis voll
    v_c := immo_co2_claim_calculate('{"contract_id": 965032, "period_from": "2023-03-01", "period_to": "2024-02-29", "invoice_issued_on": "2024-03-15", "claimed_on": "2025-03-14",
        "co2_kg": 3000, "co2_cost": 270.00, "commercial_use": true}');
    PERFORM pg_temp.eq('gewerblich ohne Messung', (v_c ->> 'claim_amount')::numeric, 0);
    v_c := immo_co2_claim_calculate('{"contract_id": 965032, "period_from": "2023-03-01", "period_to": "2024-02-29", "invoice_issued_on": "2024-03-15", "claimed_on": "2025-03-14",
        "co2_kg": 3000, "co2_cost": 270.00, "commercial_use": true, "commercial_use_measured": true}');
    PERFORM pg_temp.eq('gewerblich mit Messung', (v_c ->> 'claim_amount')::numeric, 189.00);
    -- Nichtwohngebäude: hälftig (135,00)
    v_c := immo_co2_claim_calculate('{"contract_id": 965032, "period_from": "2023-03-01", "period_to": "2024-02-29", "invoice_issued_on": "2024-03-15", "claimed_on": "2025-03-14",
        "co2_kg": 3000, "co2_cost": 270.00, "usage_basis_code": "non_residential"}');
    PERFORM pg_temp.eq('hälftig', (v_c ->> 'claim_amount')::numeric, 135.00);
    -- Rückfall: nur 12000 kWh Gas: 12000 * 0,2016 = 2419,2 kg; 2,4192 t mal 45 (2024) = 108,86 EUR; 2419,2 / 70 = 34,56 gerundet 34,6: Stufe 32 bis 37: 50 Prozent: 54,43 EUR
    v_c := immo_co2_claim_calculate('{"contract_id": 965032, "period_from": "2023-03-01", "period_to": "2024-02-29", "invoice_issued_on": "2024-03-15", "claimed_on": "2025-03-14",
        "fuel_medium_code": "gas", "fuel_kwh": 12000}');
    PERFORM pg_temp.eq('berechnet Kennzahl', (v_c ->> 'kg_per_m2_year')::numeric, 34.6, 0.0001);
    PERFORM pg_temp.eq('berechnet Anspruch', (v_c ->> 'claim_amount')::numeric, 54.43);
    IF NOT (v_c ->> 'is_computed')::boolean OR v_c ->> 'co2_kg_source' <> 'computed' OR v_c ->> 'co2_cost_source' <> 'computed' THEN RAISE EXCEPTION 'berechnet-Kennzeichen: %', v_c; END IF;
    -- Lieferzeitraum über den Beginn der Aufteilung: 01.03.2022 bis 28.02.2023, nur 59 Tage ab 01.01.2023: 270 * 59 / 365 * 70 % = 30,55
    v_c := immo_co2_claim_calculate('{"contract_id": 965032, "period_from": "2022-03-01", "period_to": "2023-02-28", "invoice_issued_on": "2023-03-15", "claimed_on": "2023-06-01",
        "co2_kg": 3000, "co2_cost": 270.00}');
    PERFORM pg_temp.eq('anteilig ab 2023', (v_c ->> 'claim_amount')::numeric, 30.55);
    IF (v_c ->> 'eligible_days')::integer <> 59 THEN RAISE EXCEPTION 'anwendbare Tage'; END IF;
    -- Lieferzeitraum vor 2023: kein Anspruch
    v_c := immo_co2_claim_calculate('{"contract_id": 965032, "period_from": "2021-03-01", "period_to": "2022-02-28", "invoice_issued_on": "2022-03-15", "claimed_on": "2022-06-01", "co2_kg": 3000, "co2_cost": 270.00}');
    IF v_c ->> 'not_computable_reason' <> 'before_start' OR (v_c ->> 'claim_amount') IS NOT NULL THEN RAISE EXCEPTION 'vor Beginn: %', v_c; END IF;
    -- Denkmalschutz am Gebäude halbiert den Vermieteranteil: 189,00 mal 0,5 = 94,50
    INSERT INTO building_co2_settings_immo (building_id, exemption_kind_code, exemption_reason, valid_from) VALUES (96500, 'monument_protection', 'Baudenkmal', '2000-01-01');
    v_c := immo_co2_claim_calculate('{"contract_id": 965032, "period_from": "2023-03-01", "period_to": "2024-02-29", "invoice_issued_on": "2024-03-15", "claimed_on": "2025-03-14", "co2_kg": 3000, "co2_cost": 270.00}');
    PERFORM pg_temp.eq('Denkmal', (v_c ->> 'claim_amount')::numeric, 94.50);
    DELETE FROM building_co2_settings_immo WHERE building_id = 96500;
    -- Pflichtangaben fehlen: weder Emissionen noch Brennstoff
    PERFORM pg_temp.expect_fail('SELECT immo_co2_claim_save(''{"contract_id": 965032, "period_from": "2023-03-01", "period_to": "2024-02-29", "invoice_issued_on": "2024-03-15", "claimed_on": "2025-03-14"}'')', 'IMMO_CO2_DATA_MISSING');
    PERFORM pg_temp.expect_fail('SELECT immo_co2_claim_calculate(''{"contract_id": 965032}'')', 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail('SELECT immo_co2_claim_calculate(''{"contract_id": 1, "period_from": "2024-01-01", "period_to": "2023-01-01", "invoice_issued_on": "2024-03-15"}'')', 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail('SELECT immo_co2_claim_calculate(''{"contract_id": 965032, "period_from": "2023-03-01", "period_to": "2024-02-29", "invoice_issued_on": "2024-03-15", "co2_kg": "viel"}'')', 'IMMO_PARAM');

    -- Speichern, Frist im Fristenwesen, Entscheidung; Rechnung vor 30 Tagen: Frist läuft noch
    v_inv := CURRENT_DATE - 30;
    v_r := immo_co2_claim_save(jsonb_build_object('contract_id', 965032, 'period_from', (v_inv - 400)::text, 'period_to', (v_inv - 35)::text, 'invoice_issued_on', v_inv::text,
        'co2_kg', 3000, 'co2_cost', 270.00, 'supplier_name', 'Gasversorger Muster', 'invoice_no', 'R-2024-1'));
    v_id := (v_r -> 'claim' ->> 'id')::integer;
    IF v_r -> 'claim' ->> 'status_code' <> 'open' OR (v_r -> 'claim' ->> 'deadline_on')::date < CURRENT_DATE THEN RAISE EXCEPTION 'Speichern: %', v_r; END IF;
    v_dl := (v_r -> 'claim' ->> 'deadline_id')::integer;
    IF v_dl IS NULL OR NOT EXISTS (SELECT 1 FROM deadlines_immo d WHERE d.id = v_dl AND d.entity_type = 'contract' AND d.entity_id = 965032 AND d.due_on = (v_r -> 'claim' ->> 'deadline_on')::date) THEN RAISE EXCEPTION 'Frist nicht angelegt'; END IF;
    -- Änderung berechnet neu; Verrechnung ohne Anerkennung ist nicht erlaubt
    v_r := immo_co2_claim_save(jsonb_build_object('id', v_id, 'co2_cost', 300.00));
    PERFORM pg_temp.eq('Änderung Kosten', (v_r -> 'claim' ->> 'co2_cost')::numeric, 300.00);
    PERFORM pg_temp.expect_fail('SELECT immo_co2_claim_decide(''{"id": ' || v_id || ', "decision": "paid"}'')', 'IMMO_INVALID_STATE');
    PERFORM pg_temp.expect_fail('SELECT immo_co2_claim_decide(''{"id": ' || v_id || ', "decision": "vielleicht"}'')', 'IMMO_PARAM');
    v_r := immo_co2_claim_decide(jsonb_build_object('id', v_id, 'decision', 'accepted'));
    PERFORM pg_temp.expect_fail('SELECT immo_co2_claim_decide(''{"id": ' || v_id || ', "decision": "offset"}'')', 'IMMO_PARAM');
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (96504, 96503, 'operating_costs', 9650, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;
    -- offener Anspruch des Mieters taucht als Befund in einer Abrechnung auf
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, co2_kg, status_code) VALUES ('co2_levy', 96503, 'CO2', '2024-01-01', '2024-12-31', 100.00, 500, 'confirmed');
    UPDATE co2_reimbursement_claims_immo SET period_from = '2024-01-01', period_to = '2024-12-31' WHERE id = v_id;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-CLAIM-OPEN' AND contract_id = 965032) THEN RAISE EXCEPTION 'Befund offener Anspruch fehlt'; END IF;
    v_r := immo_co2_claim_decide(jsonb_build_object('id', v_id, 'decision', 'offset', 'settlement_id', v_s));
    IF v_r -> 'claim' ->> 'status_code' <> 'offset' OR (v_r -> 'claim' ->> 'settled_on') IS NULL THEN RAISE EXCEPTION 'Verrechnung: %', v_r; END IF;
    IF (SELECT status_code FROM deadlines_immo WHERE id = v_dl) NOT IN ('done', 'closed') AND (SELECT is_open FROM deadline_statuses_immo ds JOIN deadlines_immo d ON d.status_code = ds.code WHERE d.id = v_dl) THEN RAISE EXCEPTION 'Frist nicht erledigt'; END IF;
    PERFORM pg_temp.expect_fail('SELECT immo_co2_claim_save(''{"id": ' || v_id || ', "co2_cost": 10}'')', 'IMMO_LOCKED');
    -- verspätet gespeichert: Stand abgelaufen
    v_r := immo_co2_claim_save('{"contract_id": 965032, "period_from": "2023-03-01", "period_to": "2024-02-29", "invoice_issued_on": "2024-03-15", "claimed_on": "2025-03-18", "co2_kg": 3000, "co2_cost": 270.00}');
    IF v_r -> 'claim' ->> 'status_code' <> 'expired' OR (v_r -> 'claim' ->> 'deadline_id') IS NOT NULL THEN RAISE EXCEPTION 'abgelaufen: %', v_r; END IF;
    RAISE NOTICE 'OK 245-s6-co2-erstattung-selbstversorger';
END
$$;
ROLLBACK;
