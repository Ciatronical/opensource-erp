-- 248-s6-co2-api.sql: CO2-Kostenaufteilung (s6): API-Hüllen für Erstattungsansprüche und Pflichtangaben: Rechte (Geltungsbereich), Eingabeprüfung, Fehlercodes. Neutrale Daten.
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
 DECLARE v_r jsonb; v_id integer; v_t integer; v_s integer; v_x jsonb;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (9680, 'company'), (9681, 'company'), (9682, 'natural_person'), (9683, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9680, 'legal', 'Muster Verwaltung 9680', '2000-01-01'), (9681, 'legal', 'Muster Verwaltung 9681', '2000-01-01'), (9682, 'legal', 'Mieter A', '2000-01-01'), (9683, 'legal', 'Mieter B', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9680, 9680, 'Muster 9680', '2000-01-01'), (9681, 9681, 'Muster 9681', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (96800, 'Haus 9680', 'apartment_building', '2000-01-01'), (96810, 'Haus 9681', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (96803, 'S6-9680', 'Kreis 9680', 'building', 9680, '2000-01-01'), (96813, 'S6-9681', 'Kreis 9681', 'building', 9681, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (96803, 96800, '2000-01-01'), (96813, 96810, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (968001, 96800, 'Wohnung 1', 'apartment', '2000-01-01'), (968101, 96810, 'Wohnung 1', 'apartment', '2000-01-01');
    INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, valid_from) VALUES ('living_area', 968001, 70, '2000-01-01'), ('living_area', 968101, 70, '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES (968031, 'lease_residential', 9680, 'active', '2020-01-01', 'S6-9680-1', 'in_advance_first', 1), (968131, 'lease_residential', 9681, 'active', '2020-01-01', 'S6-9681-1', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (968031, 'residential'), (968131, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (968031, 968001, 'main', '2020-01-01'), (968131, 968101, 'main', '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (968031, 9682, 'tenant', true, '2020-01-01'), (968131, 9683, 'tenant', true, '2020-01-01');
    PERFORM immo_user_scope_save(1119, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    PERFORM immo_user_scope_save(1120, 'manager', 9680, NULL, NULL, DATE '2020-01-01', NULL);
    -- Berechnen (nur lesen), Speichern, Entscheiden über die API: 3000 kg / 70 m2 = 42,9: Stufe 42 bis 47, Vermieter 70 Prozent von 270,00 = 189,00
    v_x := immo_api('immo_api_co2_claim_calculate', '{"contract_id": 968031, "period_from": "2023-03-01", "period_to": "2024-02-29", "invoice_issued_on": "2024-03-15", "claimed_on": "2025-03-14", "fuel_medium_code": "gas", "co2_kg": 3000, "co2_cost": 270.00}', 1120);
    PERFORM pg_temp.eq('API berechnen', (v_x #>> '{calculation,claim_amount}')::numeric, 189.00);
    IF (SELECT count(*) FROM co2_reimbursement_claims_immo WHERE contract_id = 968031) <> 0 THEN RAISE EXCEPTION 'Berechnen darf nicht speichern'; END IF;
    v_x := immo_api('immo_api_co2_claim_save', '{"contract_id": 968031, "period_from": "2023-03-01", "period_to": "2024-02-29", "invoice_issued_on": "2024-03-15", "claimed_on": "2025-03-14", "fuel_medium_code": "gas", "co2_kg": 3000, "co2_cost": 270.00}', 1120);
    SELECT id INTO v_id FROM co2_reimbursement_claims_immo WHERE contract_id = 968031;
    IF v_id IS NULL THEN RAISE EXCEPTION 'Anspruch nicht gespeichert: %', v_x; END IF;
    v_x := immo_api('immo_api_co2_claim_decide', jsonb_build_object('id', v_id, 'decision', 'accepted'), 1120);
    IF (SELECT status_code FROM co2_reimbursement_claims_immo WHERE id = v_id) <> 'accepted' THEN RAISE EXCEPTION 'Entscheidung'; END IF;
    -- Rechte: fremder Eigentümer, fehlende Pflichtangaben, unbekannter Anspruch, unbekannte Entscheidung, Offset ohne Abrechnung
    PERFORM pg_temp.expect_fail('SELECT immo_api(''immo_api_co2_claim_calculate'', ''{"contract_id": 968131, "period_from": "2023-03-01", "period_to": "2024-02-29", "invoice_issued_on": "2024-03-15", "co2_kg": 3000, "co2_cost": 270}'', 1120)', 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail('SELECT immo_api(''immo_api_co2_claim_save'', ''{"contract_id": 968131, "period_from": "2023-03-01", "period_to": "2024-02-29", "invoice_issued_on": "2024-03-15", "co2_kg": 3000, "co2_cost": 270}'', 1120)', 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail('SELECT immo_api(''immo_api_co2_claim_calculate'', ''{}'', 1120)', 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail('SELECT immo_api(''immo_api_co2_claim_calculate'', ''{"contract_id": 968031}'', 1120)', 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail('SELECT immo_api(''immo_api_co2_claim_calculate'', ''{"contract_id": 968031, "period_from": "2024-02-29", "period_to": "2023-03-01", "invoice_issued_on": "2024-03-15"}'', 1120)', 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail('SELECT immo_api(''immo_api_co2_claim_decide'', ''{"id": 999999, "decision": "accepted"}'', 1120)', 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail('SELECT immo_api(''immo_api_co2_claim_decide'', ''{"decision": "accepted"}'', 1120)', 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail('SELECT immo_api(''immo_api_co2_claim_decide'', ''{"id": ' || v_id || ', "decision": "unsinn"}'', 1120)', 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail('SELECT immo_api(''immo_api_co2_claim_decide'', ''{"id": ' || v_id || ', "decision": "offset"}'', 1120)', 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail('SELECT immo_api(''immo_api_co2_disclosure'', ''{}'', 1120)', 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail('SELECT immo_api(''immo_api_co2_disclosure'', ''{"settlement_tenant_id": 999999}'', 1120)', 'IMMO_NOT_FOUND');
    RAISE NOTICE 'OK 248-s6-co2-api';
END
$$;
ROLLBACK;
