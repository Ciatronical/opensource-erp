-- 932-m2-regeln-rest: Stufe 2b. Die sechs Regelfunktionen ohne Funktion (Wohnungsgeberbestätigung, Instandsetzung, Modernisierung, Mangelmeldung,
-- Mietminderung, Belegnummern), die Regel SET-READINGS-COMPLETE, immo_rules_missing_functions() = 0 und die zentrale Übersetzung von Rohfehlern in immo_api.
-- Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;

INSERT INTO parties_immo (id, party_type_code) VALUES (932001, 'company'), (932002, 'natural_person');
INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (932001, 'legal', 'Muster Verwaltung 932', '2000-01-01'), (932002, 'legal', 'Mieter 932', '2000-01-01');
INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (932001, 932001, 'Muster 932', '2000-01-01');
INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (932010, 'Haus 932', 'apartment_building', '2000-01-01');
INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (932100, 932010, 'Wohnung 1', 'apartment', '2000-01-01');
INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day)
VALUES (932500, 'lease_residential', 932001, 'active', '2024-01-01', 'M2-932', 'in_advance_first', 1);
INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (932500, 'residential');
INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (932500, 932100, 'main', '2024-01-01');
INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (932500, 932002, 'tenant', true, '2024-01-01');

DO $t$
DECLARE r jsonb; v_h integer; v_wo integer; v_sid integer; v_g integer; v_rng integer;
BEGIN
    -- Wohnungsgeberbestätigung: Frist verstrichen, nicht ausgestellt -> Befund; fristgerecht ausgestellt -> kein Befund
    INSERT INTO handovers_immo (unit_id, contract_id, kind_code, handover_on, registration_due_on) VALUES (932100, 932500, 'move_in', '2024-01-01', '2024-01-15');
    r := immo_rule_registration_notice_14d(932500, '{"as_of":"2024-02-01"}'::jsonb);
    IF jsonb_array_length(r) <> 1 THEN RAISE EXCEPTION 'Wohnungsgeberbestätigung: erwartet 1 Befund, ist %', r; END IF;
    UPDATE handovers_immo SET registration_done_on = '2024-01-10' WHERE contract_id = 932500;
    r := immo_rule_registration_notice_14d(932500, '{"as_of":"2024-02-01"}'::jsonb);
    IF jsonb_array_length(r) <> 0 THEN RAISE EXCEPTION 'Wohnungsgeberbestätigung rechtzeitig: erwartet 0 Befunde, ist %', r; END IF;
    UPDATE handovers_immo SET registration_done_on = '2024-01-20' WHERE contract_id = 932500;
    r := immo_rule_registration_notice_14d(932500, '{}'::jsonb);
    IF jsonb_array_length(r) <> 1 THEN RAISE EXCEPTION 'Wohnungsgeberbestätigung verspätet: erwartet 1 Befund, ist %', r; END IF;

    -- Instandsetzung als umlagefähig gekennzeichnet
    INSERT INTO work_orders_immo (title, kind_code, building_id, contract_id, valid_from, is_recoverable) VALUES ('Dachreparatur', 'repair', 932010, 932500, '2024-03-01', true) RETURNING id INTO v_wo;
    r := immo_rule_work_order_repair_recoverable(932500, '{}'::jsonb);
    IF jsonb_array_length(r) <> 1 THEN RAISE EXCEPTION 'Instandsetzung umlagefähig: erwartet 1 Befund, ist %', r; END IF;
    UPDATE work_orders_immo SET is_recoverable = false WHERE id = v_wo;
    r := immo_rule_work_order_repair_recoverable(932500, '{}'::jsonb);
    IF jsonb_array_length(r) <> 0 THEN RAISE EXCEPTION 'Instandsetzung nicht umlagefähig: erwartet 0, ist %', r; END IF;

    -- Modernisierung ohne erfasste Maßnahme: Hinweis
    INSERT INTO work_orders_immo (title, kind_code, building_id, valid_from) VALUES ('Fenstertausch', 'modernization', 932010, '2024-04-01');
    r := immo_rule_work_order_modernization_559(932500, '{}'::jsonb);
    IF jsonb_array_length(r) <> 1 THEN RAISE EXCEPTION 'Modernisierung 559: erwartet 1 Hinweis, ist %', r; END IF;

    -- Mangelmeldung ohne Bestätigung
    INSERT INTO defects_immo (building_id, unit_id, contract_id, reported_on, category_code, title) VALUES (932010, 932100, 932500, '2024-05-01', 'water_damage', 'Wasserfleck');
    r := immo_rule_defect_notice_ack(932500, '{}'::jsonb);
    IF jsonb_array_length(r) <> 1 THEN RAISE EXCEPTION 'Mangelmeldung ohne Bestätigung: erwartet 1, ist %', r; END IF;
    UPDATE defects_immo SET acknowledged_on = '2024-05-02', status_code = 'acknowledged' WHERE contract_id = 932500;
    r := immo_rule_defect_notice_ack(932500, '{}'::jsonb);
    IF jsonb_array_length(r) <> 0 THEN RAISE EXCEPTION 'Mangelmeldung bestätigt: erwartet 0, ist %', r; END IF;

    -- Mietminderung ohne Bezugsgröße und Begründung
    INSERT INTO rent_reductions_immo (contract_id, reduction_kind_code, valid_from) VALUES (932500, 'percent', '2024-05-01');
    r := immo_rule_defect_reduction_basis(932500, '{}'::jsonb);
    IF jsonb_array_length(r) <> 1 THEN RAISE EXCEPTION 'Minderung ohne Angaben: erwartet 1, ist %', r; END IF;
    UPDATE rent_reductions_immo SET base_code = (SELECT code FROM reduction_bases_immo ORDER BY sort NULLS LAST, code LIMIT 1), percent = 10, reason_text = 'Feuchtigkeit' WHERE contract_id = 932500;
    r := immo_rule_defect_reduction_basis(932500, '{}'::jsonb);
    IF jsonb_array_length(r) <> 0 THEN RAISE EXCEPTION 'Minderung vollständig: erwartet 0, ist %', r; END IF;

    -- Belegnummern: Lücke zwischen 1 und 4 im Nummernkreis des Eigentümers
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (932030, 'M2-932', 'Kreis 932', 'building', 932001, '2000-01-01') RETURNING id INTO v_g;
    INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (v_g, 'operating_costs', 932001, '2024-01-01', '2024-12-31') RETURNING id INTO v_sid;
    INSERT INTO number_ranges_immo (code, name, owner_id, pattern, reset_mode_code, valid_from) VALUES ('M2-932', 'Testkreis', 932001, '{n}', 'never', '2000-01-01') RETURNING id INTO v_rng;
    INSERT INTO issued_numbers_immo (range_id, range_code, sequence_value, formatted) VALUES (v_rng, 'M2-932', 1, '1'), (v_rng, 'M2-932', 2, '2'), (v_rng, 'M2-932', 4, '4');
    r := immo_rule_gobd_number_gapless(v_sid, '{}'::jsonb);
    IF jsonb_array_length(r) <> 1 THEN RAISE EXCEPTION 'Belegnummern mit Lücke: erwartet 1, ist %', r; END IF;
    INSERT INTO issued_numbers_immo (range_id, range_code, sequence_value, formatted, is_void, void_reason) VALUES (v_rng, 'M2-932', 3, '3', true, 'storniert');
    r := immo_rule_gobd_number_gapless(v_sid, '{}'::jsonb);
    IF jsonb_array_length(r) <> 0 THEN RAISE EXCEPTION 'Belegnummern lückenlos (3 storniert): erwartet 0, ist %', r; END IF;

    -- Zählerstände vollständig: ohne Befunde der Verbrauchsermittlung keine Meldung, mit Befund eine
    r := immo_rule_set_readings_complete(v_sid, '{}'::jsonb);
    IF jsonb_array_length(r) <> 0 THEN RAISE EXCEPTION 'Zählerstände ohne Befund: erwartet 0, ist %', r; END IF;
    INSERT INTO settlement_calc_findings_immo (settlement_id, step_code, rule_code, severity_code, message) VALUES (v_sid, 'consumption', 'reading_missing_at_key_date', 'warning', 'Messstelle X: Stand zum Stichtag fehlt');
    r := immo_rule_set_readings_complete(v_sid, '{}'::jsonb);
    IF jsonb_array_length(r) <> 1 THEN RAISE EXCEPTION 'Zählerstände mit Befund: erwartet 1, ist %', r; END IF;

    -- alle aktiven Regeln haben eine Funktion
    IF (SELECT count(*) FROM immo_rules_missing_functions()) <> 0 THEN
        RAISE EXCEPTION 'Regeln ohne Funktion: %', (SELECT string_agg(code, ', ') FROM immo_rules_missing_functions());
    END IF;
END
$t$;

-- zentrale Übersetzung: Rohfehler (Programmfehler) verlassen immo_api nie unübersetzt; Fachfehler laufen unverändert durch
CREATE FUNCTION immo_zz_boom(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $f$ BEGIN RETURN (SELECT 1 FROM (VALUES (1), (2)) v(x) WHERE (SELECT x FROM (VALUES (1), (2)) w(x)) > 0)::text::jsonb; END $f$;
CREATE FUNCTION immo_zz_fach(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $f$ BEGIN PERFORM immo_raise('not_found', 'Testfall', NULL); RETURN '{}'::jsonb; END $f$;
CREATE FUNCTION immo_zz_undef(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $f$ BEGIN EXECUTE 'SELECT nichtda FROM nirgendwo_immo'; RETURN '{}'::jsonb; END $f$;
DO $t$
DECLARE v_msg text; v_cols text;
BEGIN
    SELECT string_agg(column_name, ',' ORDER BY ordinal_position) INTO v_cols FROM information_schema.columns WHERE table_name = 'api_functions_immo' AND is_nullable = 'NO' AND column_default IS NULL;
    -- Katalogzeilen für die Testfunktionen: vorhandene Zeile als Vorlage
    INSERT INTO api_functions_immo (function_name, name, min_role_code, writes, active, sort)
    SELECT f, 'Test ' || f, 'readonly', false, true, 99999 FROM unnest(ARRAY['immo_zz_boom', 'immo_zz_fach', 'immo_zz_undef']) f;
    BEGIN PERFORM immo_api('immo_zz_boom', '{}'::jsonb, NULL); RAISE EXCEPTION 'kein Fehler'; EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT; END;
    IF v_msg <> 'IMMO_INTERNAL' THEN RAISE EXCEPTION 'Rohfehler (Kardinalität) nicht übersetzt: %', v_msg; END IF;
    BEGIN PERFORM immo_api('immo_zz_undef', '{}'::jsonb, NULL); RAISE EXCEPTION 'kein Fehler'; EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT; END;
    IF v_msg <> 'IMMO_INTERNAL' THEN RAISE EXCEPTION 'Rohfehler (fehlendes Objekt) nicht übersetzt: %', v_msg; END IF;
    BEGIN PERFORM immo_api('immo_zz_fach', '{}'::jsonb, NULL); RAISE EXCEPTION 'kein Fehler'; EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT; END;
    IF v_msg <> 'IMMO_NOT_FOUND' THEN RAISE EXCEPTION 'Fachfehler verändert: %', v_msg; END IF;
    RAISE NOTICE 'OK 932-m2-regeln-rest';
END
$t$;
ROLLBACK;
