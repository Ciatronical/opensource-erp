\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    EXECUTE p_sql;
    RAISE EXCEPTION 'Fehler erwartet, aber nicht aufgetreten: %', left(p_sql, 100);
EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE 'Fehler erwartet%' THEN RAISE; END IF;
    IF p_fragment IS NOT NULL AND SQLERRM NOT LIKE '%' || p_fragment || '%' THEN
        RAISE EXCEPTION 'falscher Fehler (erwartet %): %', p_fragment, SQLERRM;
    END IF;
END $f$;
CREATE FUNCTION pg_temp.assert_eq(p_name text, p_actual anyelement, p_expected anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_actual IS DISTINCT FROM p_expected THEN RAISE EXCEPTION '% : erwartet %, erhalten %', p_name, p_expected, p_actual; END IF;
END $f$;
-- alle offenen, bestätigbaren Befunde eines Vorgangs mit Begründung bestätigen (Testbenutzer 1119)
CREATE FUNCTION pg_temp.confirm_all(p_type text, p_id bigint) RETURNS integer LANGUAGE plpgsql AS $f$
DECLARE r record; n integer := 0;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    FOR r IN SELECT f.id FROM compliance_findings_immo f JOIN compliance_severities_immo s ON s.code = f.severity_code
              WHERE f.entity_type = p_type AND f.entity_id = p_id AND f.status_code = 'open' AND s.requires_confirmation AND NOT f.blocks_finalize LOOP
        PERFORM immo_compliance_confirm(r.id, 1119, 'Praxisabweichung im Test bestätigt');
        n := n + 1;
    END LOOP;
    RETURN n;
END $f$;
-- Bestand (frei erfunden, neutrale Namen)
INSERT INTO parties_immo (id,party_type_code) VALUES (93001,'company'),(93002,'natural_person'),(93003,'natural_person');
INSERT INTO party_names_immo (party_id,name_kind_code,name,valid_from) VALUES (93001,'legal','Muster Verwaltung GmbH','2000-01-01'),(93002,'legal','Mieterin Eins','2000-01-01'),(93003,'legal','Mieter Zwei','2000-01-01');
INSERT INTO owners_immo (id,party_id,short_name,valid_from) VALUES (93001,93001,'Muster Verwaltung','2000-01-01');
INSERT INTO regions_immo (code,name,region_type_code,parent_code,country,valid_from) VALUES ('DE-P2-STADT','Teststadt P2','municipality','DE-BB','DE','2000-01-01'),('DE-P2-DORF','Testdorf P2','municipality','DE-BB','DE','2000-01-01');
INSERT INTO legal_params_immo (param_type_code,region_code,param_key,value_numeric,valid_from,status_code,verified_on,source_name,is_system) VALUES ('immo.558.cap_pct.municipality','DE-P2-STADT','',15,'2000-01-01','verified','2026-01-01','Testdaten',true);
INSERT INTO buildings_immo (id,name,building_type_code,municipality_code,year_built,valid_from) VALUES
 (93010,'Haus Dorf Eins','apartment_building','DE-P2-DORF',1990,'2000-01-01'),(93011,'Haus Stadt','apartment_building','DE-P2-STADT',1990,'2000-01-01'),
 (93012,'Haus Dorf Zwei','apartment_building','DE-P2-DORF',1990,'2000-01-01'),(93013,'Haus Dorf Drei','mixed_use','DE-P2-DORF',1990,'2000-01-01');
INSERT INTO units_immo (id,building_id,name,unit_type_code,valid_from) VALUES
 (93021,93010,'W1','apartment','2000-01-01'),(93022,93011,'W2','apartment','2000-01-01'),(93023,93012,'W3','apartment','2000-01-01'),(93024,93012,'W4','apartment','2000-01-01'),
 (93025,93013,'W5','apartment','2000-01-01'),(93026,93013,'W6','apartment','2000-01-01'),(93027,93013,'G1','commercial','2000-01-01');
INSERT INTO unit_metrics_immo (unit_id,metric_type_code,value,valid_from) VALUES (93021,'living_area',60,'2000-01-01'),(93022,'living_area',60,'2000-01-01'),(93023,'living_area',60,'2000-01-01'),
 (93024,'living_area',50,'2000-01-01'),(93025,'living_area',70,'2000-01-01'),(93026,'living_area',80,'2000-01-01'),(93027,'living_area',120,'2000-01-01');
INSERT INTO comparative_rents_immo (region_code,source_kind_code,usage_class_code,building_id,rent_per_m2_mid,valid_from,source_name) VALUES
 ('DE-P2-DORF','rent_index_simple','residential',93010,11.00,'2020-01-01','Testmietspiegel'),('DE-P2-STADT','rent_index_simple','residential',93011,10.8333,'2020-01-01','Testmietspiegel'),
 ('DE-P2-DORF','rent_index_simple','residential',93012,15.00,'2020-01-01','Testmietspiegel');
-- T1: freie Miete, 20-Prozent-Gebiet, 600 EUR seit 01.03.2023
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from,contract_no) VALUES
 (93101,'lease_residential',93001,'active','2023-03-01','P2-101'),(93102,'lease_residential',93001,'active','2020-01-01','P2-102'),(93103,'lease_residential',93001,'active','2022-01-01','P2-103'),
 (93104,'lease_residential',93001,'active','2021-01-01','P2-104'),(93105,'lease_residential',93001,'active','2025-07-01','P2-105'),(93106,'lease_residential',93001,'active','2024-09-01','P2-106');
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from,valid_to,contract_no,term_type_code) VALUES (93107,'lease_commercial',93001,'active','2020-01-01','2029-12-31','P2-107','fixed_term');
INSERT INTO leases_immo (contract_id,usage_class_code) SELECT id,'residential' FROM contracts_immo WHERE id BETWEEN 93101 AND 93106;
INSERT INTO leases_immo (contract_id,usage_class_code) VALUES (93107,'commercial');
INSERT INTO contract_objects_immo (contract_id,unit_id,object_role_code,valid_from) VALUES (93101,93021,'main','2023-03-01'),(93102,93022,'main','2020-01-01'),(93103,93023,'main','2022-01-01'),
 (93104,93024,'main','2021-01-01'),(93105,93025,'main','2025-07-01'),(93106,93026,'main','2024-09-01'),(93107,93027,'main','2020-01-01');
INSERT INTO contract_parties_immo (contract_id,party_id,role_type_code,is_primary,valid_from) SELECT id,93002,'tenant',true,valid_from FROM contracts_immo WHERE id BETWEEN 93101 AND 93107;
INSERT INTO lease_terms_immo (contract_id,rent_model_code,valid_from) VALUES (93101,'free','2023-03-01'),(93102,'free','2020-01-01'),(93103,'free','2022-01-01'),(93104,'free','2021-01-01'),
 (93105,'step','2025-07-01'),(93106,'index','2024-09-01'),(93107,'index','2020-01-01');
INSERT INTO contract_items_immo (id,contract_id,item_type_code,position_no,amount,interval_code,change_reason_code,valid_from,valid_to,counts_as_net_cold_rent) VALUES
 (93201,93101,'net_cold_rent',1,600,'monthly','contract','2023-03-01',NULL,true),
 (93202,93102,'net_cold_rent',1,500,'monthly','contract','2020-01-01','2024-03-31',true),
 (93203,93103,'net_cold_rent',1,625,'monthly','contract','2022-01-01','2024-12-31',true),
 (93205,93104,'net_cold_rent',1,500,'monthly','contract','2021-01-01',NULL,true),
 (93206,93106,'net_cold_rent',1,800,'monthly','contract','2024-09-01',NULL,true),
 (93207,93107,'net_cold_rent',1,2000,'monthly','contract','2020-01-01',NULL,true);
INSERT INTO contract_items_immo (id,contract_id,item_type_code,position_no,amount,interval_code,change_reason_code,valid_from,valid_to,predecessor_item_id,counts_as_net_cold_rent) VALUES
 (93204,93102,'net_cold_rent',1,550,'monthly','sec_558','2024-04-01',NULL,93202,true),
 (93208,93103,'net_cold_rent',1,660,'monthly','sec_558','2025-01-01',NULL,93203,true);
INSERT INTO contract_items_immo (id,contract_id,item_type_code,position_no,amount,interval_code,change_reason_code,valid_from,valid_to,is_planned,counts_as_net_cold_rent) VALUES
 (93211,93105,'net_cold_rent',1,700,'monthly','contract','2025-07-01','2026-06-30',false,true),(93212,93105,'net_cold_rent',1,725,'monthly','step','2026-07-01','2027-06-30',false,true),
 (93213,93105,'net_cold_rent',1,750,'monthly','step','2027-07-01','2028-06-30',true,true),(93214,93105,'net_cold_rent',1,775,'monthly','step','2028-07-01',NULL,true,true);
INSERT INTO lease_steps_immo (contract_id,item_type_code,position_no,step_no,amount,is_euro_amount,contract_item_id,valid_from) VALUES
 (93105,'net_cold_rent',1,1,700,true,93211,'2025-07-01'),(93105,'net_cold_rent',1,2,725,true,93212,'2026-07-01'),(93105,'net_cold_rent',1,3,750,true,93213,'2027-07-01'),(93105,'net_cold_rent',1,4,775,true,93214,'2028-07-01');
-- Sonderfall Erhöhungssperre bis 31.12.2025
INSERT INTO lease_restrictions_immo (contract_id,restriction_type_code,valid_from,valid_to) VALUES (93104,'no_rent_increase_558','2021-01-01','2025-12-31');
-- Index (Wohnraum und Gewerbe)
INSERT INTO lease_index_clauses_immo (id,contract_id,item_type_code,position_no,series_code,base_month,base_value,threshold_kind_code,threshold_value,pass_through_pct,upwards_only,is_automatic,effective_rule_code,lock_months,valid_from) VALUES
 (93301,93106,'net_cold_rent',1,'vpi_de_2020','2024-07-01',119.8,'none',NULL,100,true,false,'second_month_after_receipt',12,'2024-09-01'),
 (93302,93107,'net_cold_rent',1,'vpi_de_2020','2020-01-01',99.8,'percent',5,100,false,false,'next_month_after_receipt',NULL,'2020-01-01');
DO $$
DECLARE v jsonb; n integer; c integer; r1 integer; x jsonb; a numeric;
BEGIN
    -- Pacht ein und aus, halbjährlich und jährlich gezahlt: monatlich umgerechnet, Richtung aus der Vertragsart
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no) VALUES
        (93130, 'land_lease_out', 93001, 'active', '2024-01-01', 'P2-130'), (93131, 'land_lease_in', 93001, 'active', '2024-01-01', 'P2-131');
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (93130, 'land'), (93131, 'land');
    INSERT INTO contract_items_immo (contract_id, item_type_code, position_no, amount, interval_code, valid_from, counts_as_net_cold_rent) VALUES
        (93130, 'net_cold_rent', 1, 2400, 'yearly', '2024-01-01', true), (93131, 'net_cold_rent', 1, 1500, 'half_yearly', '2024-01-01', true);
    PERFORM pg_temp.assert_eq('Pacht aus jährlich', (immo_rent_at(93130, DATE '2026-02-01') ->> 'net_cold_rent')::numeric, 200.00);
    PERFORM pg_temp.assert_eq('Pacht ein halbjährlich', (immo_rent_at(93131, DATE '2026-02-01') ->> 'net_cold_rent')::numeric, 250.00);
    PERFORM pg_temp.assert_eq('Pacht aus: Einnahme', (SELECT t.direction_code FROM contracts_immo c JOIN contract_types_immo t ON t.code = c.contract_type_code WHERE c.id = 93130), 'income');
    PERFORM pg_temp.assert_eq('Pacht ein: Ausgabe', (SELECT t.direction_code FROM contracts_immo c JOIN contract_types_immo t ON t.code = c.contract_type_code WHERE c.id = 93131), 'expense');

    -- Fristen aus der Fristenregel (Kalender, keine festen Zahlen im Code)
    PERFORM pg_temp.assert_eq('Zustimmungsfrist', immo_deadline_compute(DATE '2026-01-31', 'bgb_558b_consent'), DATE '2026-03-31');
    PERFORM pg_temp.assert_eq('Klagefrist', immo_deadline_compute(DATE '2026-01-31', 'bgb_558b_suit'), DATE '2026-04-30');
    PERFORM pg_temp.assert_eq('Wirksamkeit 558b', immo_deadline_compute(DATE '2026-01-15', 'bgb_558b_effective'), DATE '2026-04-01');
    PERFORM pg_temp.assert_eq('Wirksamkeit 559b', immo_deadline_compute(DATE '2026-01-15', 'bgb_559b_effective'), DATE '2026-04-01');
    PERFORM pg_temp.assert_eq('Verjährung Kaution', immo_deadline_compute(DATE '2026-02-10', 'bgb_548_6m'), DATE '2026-08-10');

    -- Erinnerungen am 15.06.2026
    v := immo_reminders_leases(DATE '2026-06-15', '{}');
    PERFORM pg_temp.assert_eq('Erhöhung möglich (freie Miete)', (SELECT count(*) FROM jsonb_array_elements(v) e WHERE e ->> 'reminder_type' = 'rent_increase_possible' AND (e ->> 'entity_id')::integer = 93101)::integer, 1);
    PERFORM pg_temp.assert_eq('Staffel tritt ein', (SELECT (e ->> 'due_on')::date FROM jsonb_array_elements(v) e WHERE e ->> 'reminder_type' = 'rent_step' AND (e ->> 'entity_id')::integer = 93105), DATE '2026-07-01');
    PERFORM pg_temp.assert_eq('Staffelbetrag', (SELECT (e ->> 'amount')::numeric FROM jsonb_array_elements(v) e WHERE e ->> 'reminder_type' = 'rent_step' AND (e ->> 'entity_id')::integer = 93105), 725.00);
    PERFORM pg_temp.assert_eq('Index fällig Wohnraum', (SELECT count(*) FROM jsonb_array_elements(v) e WHERE e ->> 'reminder_type' = 'rent_index_due' AND (e ->> 'entity_id')::integer = 93106)::integer, 1);
    PERFORM pg_temp.assert_eq('Index fällig Gewerbe', (SELECT count(*) FROM jsonb_array_elements(v) e WHERE e ->> 'reminder_type' = 'rent_index_due' AND (e ->> 'entity_id')::integer = 93107)::integer, 1);
    PERFORM pg_temp.assert_eq('Sperrfrist: kein Hinweis für 93104 vor Ablauf', (SELECT (e ->> 'due_on')::date FROM jsonb_array_elements(v) e WHERE e ->> 'reminder_type' = 'rent_increase_possible' AND (e ->> 'entity_id')::integer = 93104) >= DATE '2025-12-31', true);

    -- Eine Erinnerung verschwindet mit dem Erledigen: Verlangen angelegt, Staffelstufe eingetreten
    PERFORM immo_rent_increase_create(jsonb_build_object('contract_id', 93101, 'increase_kind_code', 'sec_558', 'planned_receipt_on', '2026-06-15', 'effective_from', '2026-09-01',
            'requested_amount', 640, 'justification_means_code', 'rent_index_simple', 'justification_ref', 'Testmietspiegel Feld B2'));
    v := immo_reminders_leases(DATE '2026-06-15', '{}');
    PERFORM pg_temp.assert_eq('Erhöhung erledigt', (SELECT count(*) FROM jsonb_array_elements(v) e WHERE e ->> 'reminder_type' = 'rent_increase_possible' AND (e ->> 'entity_id')::integer = 93101)::integer, 0);
    v := immo_reminders_leases(DATE '2026-07-02', '{}');
    PERFORM pg_temp.assert_eq('Staffel erledigt', (SELECT count(*) FROM jsonb_array_elements(v) e WHERE e ->> 'reminder_type' = 'rent_step' AND (e ->> 'entity_id')::integer = 93105)::integer, 0);
    -- Filter auf einen Vertrag
    v := immo_reminders_leases(DATE '2026-06-15', '{"contract_id": 93105}');
    PERFORM pg_temp.assert_eq('Filter Vertrag', (SELECT count(DISTINCT e ->> 'entity_id') FROM jsonb_array_elements(v) e)::integer, 1);

    -- Kündigungsfrist Pacht: zwei Monate zum Jahresende bedeutet spätester Zugang am 31.10.; zwölf Monate zum Jahresende am 31.12. des Vorjahres
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, notice_months, notice_term_code, term_type_code) VALUES
        (93140, 'land_lease_out', 93001, 'active', '2020-01-01', 'P2-140', 2, 'year_end', 'open_ended'), (93141, 'land_lease_out', 93001, 'active', '2020-01-01', 'P2-141', 12, 'year_end', 'open_ended');
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (93140, 'land'), (93141, 'land');
    v := immo_due_lease_notice(DATE '2026-10-01', '{"horizon_days": 60}');
    PERFORM pg_temp.assert_eq('Pacht 2 Monate: letzter Tag', (SELECT (e ->> 'due_on')::date FROM jsonb_array_elements(v) e WHERE (e ->> 'entity_id')::integer = 93140), DATE '2026-10-31');
    v := immo_due_lease_notice(DATE '2026-12-15', '{"horizon_days": 30}');
    PERFORM pg_temp.assert_eq('Pacht 12 Monate: letzter Tag', (SELECT (e ->> 'due_on')::date FROM jsonb_array_elements(v) e WHERE (e ->> 'entity_id')::integer = 93141), DATE '2026-12-31');
    -- nach dem Termin rückt die Erinnerung auf das nächste Jahr; im Vorlauf des alten Termins ist sie weg
    v := immo_due_lease_notice(DATE '2026-11-05', '{"horizon_days": 30}');
    PERFORM pg_temp.assert_eq('Pacht 2 Monate nach dem Termin keine Meldung im Vorlauf', (SELECT count(*) FROM jsonb_array_elements(v) e WHERE (e ->> 'entity_id')::integer = 93140)::integer, 0);

    -- Mindestlaufzeit und Optionsfrist
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, term_type_code, notice_months, notice_term_code, min_term_until) VALUES
        (93142, 'lease_commercial', 93001, 'active', '2021-01-01', '2026-12-31', 'P2-142', 'fixed_term', 6, 'month_end', '2026-09-30');
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (93142, 'commercial');
    INSERT INTO lease_options_immo (contract_id, option_type_code, side_code, extension_months, notice_before_months, valid_from) VALUES (93142, 'renewal', 'lessee', 60, 9, '2021-01-01');
    v := immo_reminders_leases(DATE '2026-03-20', '{"horizon_days": 90}');
    PERFORM pg_temp.assert_eq('Mindestlaufzeit', (SELECT (e ->> 'due_on')::date FROM jsonb_array_elements(immo_reminders_leases(DATE '2026-08-20', '{"horizon_days": 90}')) e WHERE e ->> 'reminder_type' = 'min_term_end' AND (e ->> 'entity_id')::integer = 93142), DATE '2026-09-30');
    PERFORM pg_temp.assert_eq('Mindestlaufzeit nicht zu früh', (SELECT count(*) FROM jsonb_array_elements(v) e WHERE e ->> 'reminder_type' = 'min_term_end')::integer, 0);
    PERFORM pg_temp.assert_eq('Optionsfrist', (SELECT count(*) FROM jsonb_array_elements(v) e WHERE e ->> 'reminder_type' = 'renewal_option' AND (e ->> 'entity_id')::integer = 93142)::integer, 1);
    UPDATE lease_options_immo SET exercised_on = DATE '2026-03-25' WHERE contract_id = 93142;
    v := immo_reminders_leases(DATE '2026-03-26', '{"horizon_days": 90}');
    PERFORM pg_temp.assert_eq('Option ausgeübt: Erinnerung weg', (SELECT count(*) FROM jsonb_array_elements(v) e WHERE e ->> 'reminder_type' = 'renewal_option' AND (e ->> 'entity_id')::integer = 93142)::integer, 0);

    -- Kaution: Abrechnung nach Vertragsende fällig, entfällt mit der Schlussabrechnung
    c := 93102;
    r1 := immo_deposit_upsert(c, '{"deposit_kind_code": "cash", "amount_agreed": 1500, "installments_count": 1}');
    PERFORM immo_deposit_book(jsonb_build_object('deposit_id', r1, 'transaction_kind_code', 'payment_in', 'booked_on', '2020-01-02', 'amount', 1500));
    UPDATE contracts_immo SET valid_to = DATE '2026-03-31', status_code = 'active' WHERE id = c;
    v := immo_due_deposit_return(DATE '2026-09-20', '{"horizon_days": 30}');
    PERFORM pg_temp.assert_eq('Kaution abrechnen', (SELECT (e ->> 'due_on')::date FROM jsonb_array_elements(v) e WHERE e ->> 'reminder_type' = 'deposit_return' AND (e ->> 'entity_id')::integer = c), DATE '2026-09-30');
    PERFORM immo_deposit_final_statement(r1, DATE '2026-09-21', '[]'::jsonb, true);
    v := immo_due_deposit_return(DATE '2026-09-22', '{"horizon_days": 30}');
    PERFORM pg_temp.assert_eq('Kaution abgerechnet: weg', (SELECT count(*) FROM jsonb_array_elements(v) e WHERE (e ->> 'entity_id')::integer = c)::integer, 0);

    -- Mietpotenzial je Einheit
    PERFORM pg_temp.assert_eq('Potenzial 93104 gesperrt oder später', (SELECT count(*) FROM immo_rent_potential(DATE '2026-06-15', '{"contract_id": 93104}'))::integer, 1);
    SELECT potential_amount INTO a FROM immo_rent_potential(DATE '2026-06-15', '{"contract_id": 93101}');
    PERFORM pg_temp.assert_eq('Potenzial 93101 größer null', a >= 0, true);
    PERFORM pg_temp.assert_eq('Potenzial nur Wohnraum', (SELECT count(*) FROM immo_rent_potential(DATE '2026-06-15', '{}') WHERE contract_id = 93107)::integer, 0);
    -- API
    INSERT INTO api_functions_immo (function_name, name, min_role_code, writes, sort, is_system) VALUES ('immo_api_get_lease_reminders', 'getLeaseReminders', 'readonly', false, 1220, true) ON CONFLICT (function_name) DO NOTHING;
    v := immo_api('immo_api_get_lease_reminders', '{"as_of": "2026-06-15", "contract_id": 93105}', 1119);
    PERFORM pg_temp.assert_eq('API liefert Liste', jsonb_typeof(v -> 'reminders'), 'array');
    RAISE NOTICE 'OK 306 Erinnerungen: Staffel, Index, Pacht-Kündigung, Mindestlaufzeit, Option, Kaution, Potenzial';
END $$;
ROLLBACK;
