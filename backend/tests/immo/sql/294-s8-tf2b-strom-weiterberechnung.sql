-- 294-s8-tf2b-strom-weiterberechnung.sql: Referenzfall TF2b (Strom-Weiterberechnung über Zwischenzähler, fester Preis 0,31 brutto): Mieter mit Hochrechnung (316,34 / 539,55 / Guthaben 404,12) und drei Mieter mit echten Ablesungen
-- (200,26 Nachzahlung; 51,15 mit Zahlung 60,00 = Guthaben 8,85; 154,07), jeweils im Profil replica und legal mit Befundliste.
-- Frei erfundene Bezeichnungen (Wohnung 1 bis 4, Mieter A bis D).
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.eq(p_name text, p_is numeric, p_should numeric, p_tol numeric DEFAULT 0.0051) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS NULL OR abs(p_is - p_should) > p_tol THEN RAISE EXCEPTION '% : ist % soll %', p_name, p_is, p_should; END IF;
END
$f$;
CREATE FUNCTION pg_temp.tot(p_s integer, p_contract integer) RETURNS numeric LANGUAGE sql AS $f$ SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = p_s AND contract_id = p_contract $f$;
CREATE FUNCTION pg_temp.bal(p_s integer, p_contract integer) RETURNS numeric LANGUAGE sql AS $f$ SELECT balance FROM settlement_tenants_immo WHERE settlement_id = p_s AND contract_id = p_contract $f$;
DO $$
DECLARE
    v_own integer := 9601; v_b integer := 96010; v_g integer := 96030; v_s24 integer; v_s25 integer; v_sall integer; v_sq4 integer; v_r jsonb; v_pt integer; v_dev integer; i integer; w record;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (9601, 'company'), (9611, 'natural_person'), (9612, 'natural_person'), (9613, 'natural_person'), (9614, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9601, 'legal', 'Muster Verwaltung S8', '2000-01-01'), (9611, 'legal', 'Mieter A', '2000-01-01'),
        (9612, 'legal', 'Mieter B', '2000-01-01'), (9613, 'legal', 'Mieter C', '2000-01-01'), (9614, 'legal', 'Mieter D', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9601, 9601, 'Muster S8', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (96010, 'Haus 294', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (96030, 'S8-294', 'Kreis 294', 'building', 9601, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (96030, 96010, '2000-01-01');
    FOR w IN SELECT * FROM (VALUES (1, DATE '2024-06-01', 70::numeric), (2, DATE '2025-10-01', 0::numeric), (3, DATE '2025-08-25', 0::numeric), (4, DATE '2025-09-30', 0::numeric)) x(n, vf, pre) LOOP
        INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (96020 + w.n, v_b, 'Wohnung ' || w.n, 'apartment', '2000-01-01');
        INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES (96030 + w.n, 'lease_residential', v_own, 'active', w.vf, 'S8-294-' || w.n, 'in_advance_first', 1);
        INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (96030 + w.n, 'residential');
        INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (96030 + w.n, 96020 + w.n, 'main', w.vf);
        INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (96030 + w.n, 9610 + w.n, 'tenant', true, w.vf);
        INSERT INTO lease_cost_agreements_immo (contract_id, cost_type_code, is_agreed, valid_from) VALUES (96030 + w.n, 'electricity_resale', true, w.vf);
        IF w.pre > 0 THEN INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (96030 + w.n, 'prepayment_electricity', w.pre, CASE WHEN w.n = 1 THEN DATE '2024-07-01' ELSE w.vf END, 'electricity'); END IF;
        INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, meter_class_code, valid_from, estimate_method_code, estimate_params)
            VALUES ('Zwischenzähler ' || w.n, 'electricity', 'kwh', v_b, 'electricity_unit', '2024-06-01', 'linear', '{"basis":"reading_pair","extend":"both"}') RETURNING id INTO v_pt;
        INSERT INTO meter_devices_immo (meter_point_id, serial_no, factor, valid_from) VALUES (v_pt, 'T-294-' || w.n, 1, DATE '2025-06-25') RETURNING id INTO v_dev;
        IF w.n = 1 THEN INSERT INTO meter_readings_immo (meter_point_id, device_id, reading_date, value, reading_kind_code) VALUES (v_pt, v_dev, '2025-06-25', 0, 'install_start'), (v_pt, v_dev, '2026-01-01', 906, 'read');
        ELSIF w.n = 2 THEN INSERT INTO meter_readings_immo (meter_point_id, device_id, reading_date, value, reading_kind_code) VALUES (v_pt, v_dev, '2025-09-30', 10, 'read'), (v_pt, v_dev, '2025-12-31', 656, 'read');
        ELSIF w.n = 3 THEN INSERT INTO meter_readings_immo (meter_point_id, device_id, reading_date, value, reading_kind_code) VALUES (v_pt, v_dev, '2025-08-24', 4476, 'read'), (v_pt, v_dev, '2025-12-31', 4641, 'read');
        ELSE INSERT INTO meter_readings_immo (meter_point_id, device_id, reading_date, value, reading_kind_code) VALUES (v_pt, v_dev, '2025-09-29', 194, 'read'), (v_pt, v_dev, '2025-12-31', 691, 'read'); END IF;
        INSERT INTO meter_assignments_immo (meter_point_id, target_code, unit_id, cost_type_code, price_mode_code, fixed_tariff, tariff_is_gross, base_fee_charged, valid_from)
            VALUES (v_pt, 'unit', 96020 + w.n, 'electricity_resale', 'fixed_tariff', 0.310000, true, false, '2024-06-01');
    END LOOP;
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to, calc_profile_code) VALUES (96041, v_g, 'electricity', v_own, '2024-06-01', '2024-12-31', 'replica') RETURNING id INTO v_s24;
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to, calc_profile_code) VALUES (96042, v_g, 'electricity', v_own, '2025-01-01', '2025-12-31', 'replica') RETURNING id INTO v_s25;
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to, calc_profile_code) VALUES (96043, v_g, 'electricity', v_own, '2024-06-01', '2025-12-31', 'replica') RETURNING id INTO v_sall;
    -- Mieter A: Hochrechnung 2024 und 2025
    v_r := immo_settlement_calculate(v_s24, '{"as_of":"2026-02-01"}');
    PERFORM pg_temp.eq('replica 2024', pg_temp.tot(v_s24, 96031), 316.34);
    v_r := immo_settlement_calculate(v_sall, '{"as_of":"2026-02-01"}');
    PERFORM pg_temp.eq('replica beide Jahre', pg_temp.tot(v_sall, 96031), 855.88);
    PERFORM pg_temp.eq('replica Guthaben', pg_temp.bal(v_sall, 96031), -404.12);
    -- Mieter B bis D: echte Ablesungen ohne Hochrechnung (Zeitraum 2025)
    v_r := immo_settlement_calculate(v_s25, '{"as_of":"2026-02-01"}');
    PERFORM pg_temp.eq('Mieter A 2025', pg_temp.tot(v_s25, 96031), 539.55);
    UPDATE settlement_tenants_immo SET prepay_manual_corr = 60, prepay_manual_reason = 'Einmalzahlung laut Mieter' WHERE settlement_id = v_s25 AND contract_id = 96033;
    v_r := immo_settlement_calculate(v_s25, '{"as_of":"2026-02-01"}');
    PERFORM pg_temp.eq('Mieter B: 646 kWh mal 0,31', pg_temp.tot(v_s25, 96032), 200.26);
    PERFORM pg_temp.eq('Mieter C: 165 kWh mal 0,31', pg_temp.tot(v_s25, 96033), 51.15);
    PERFORM pg_temp.eq('Mieter D: 497 kWh mal 0,31', pg_temp.tot(v_s25, 96034), 154.07);
    PERFORM pg_temp.eq('Mieter C Guthaben 8,85', pg_temp.bal(v_s25, 96033), -8.85);
    -- Mieter B und D ohne Vorauszahlung: Nachzahlung steht (Zugang vor der Frist würde sie fordern; hier nach Fristablauf nur Befund und Kappung)
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_s25 AND rule_code = 'NO-PREPAYMENTS') THEN RAISE EXCEPTION 'Hinweis ohne Vorauszahlung fehlt'; END IF;
    -- Mieter A: hochgerechnet, gekennzeichnet, als Befund
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_sall AND rule_code = 'extrapolated_over_days') THEN RAISE EXCEPTION 'Befund Hochrechnung fehlt'; END IF;
    IF NOT (SELECT bool_and(is_estimated) FROM settlement_lines_immo WHERE settlement_id = v_s24 AND key_type_code = 'consumption') THEN RAISE EXCEPTION 'Hochrechnung nicht gekennzeichnet'; END IF;
    -- Profil legal: gleicher Preis und gleiche Menge (die Tage 190 sind real), Profilbefund entfällt
    UPDATE settlements_immo SET calc_profile_code = 'legal' WHERE id IN (v_s24, v_s25, v_sall);
    v_r := immo_settlement_calculate(v_sall, '{"as_of":"2026-02-01"}');
    PERFORM pg_temp.eq('legal beide Jahre', pg_temp.tot(v_sall, 96031), 855.88);
    PERFORM pg_temp.eq('legal Guthaben', pg_temp.bal(v_sall, 96031), -404.12);
    IF EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_sall AND rule_code = 'CALC-PROFILE-REPLICA') THEN RAISE EXCEPTION 'Profilbefund im Profil legal'; END IF;
    -- ohne Klausel im Vertrag (legal: Betrag bleibt beim Vermieter und wird als Befund benannt)
    DELETE FROM lease_cost_agreements_immo WHERE contract_id = 96031;
    v_r := immo_settlement_calculate(v_sall, '{"as_of":"2026-02-01"}');
    PERFORM pg_temp.eq('legal ohne Klausel: nichts auf den Mieter', COALESCE(pg_temp.tot(v_sall, 96031), 0), 0);
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_sall AND rule_code = 'RESALE-WITHOUT-CLAUSE') THEN RAISE EXCEPTION 'Befund fehlende Klausel fehlt'; END IF;
    UPDATE settlements_immo SET calc_profile_code = 'replica' WHERE id = v_sall;
    v_r := immo_settlement_calculate(v_sall, '{"as_of":"2026-02-01"}');
    PERFORM pg_temp.eq('replica ohne Klausel: berechnet, aber sperrender Befund', pg_temp.tot(v_sall, 96031), 855.88);
    IF NOT EXISTS (SELECT 1 FROM settlement_calc_findings_immo WHERE settlement_id = v_sall AND rule_code = 'RESALE-WITHOUT-CLAUSE' AND severity_code = 'blocking') THEN RAISE EXCEPTION 'sperrender Befund fehlt'; END IF;
    RAISE NOTICE 'OK 294-s8-tf2b-strom-weiterberechnung';
END
$$;
ROLLBACK;
