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
DECLARE o jsonb; v jsonb; n integer; r1 integer; r2 integer; r3 integer; v_it integer; v_new_item contract_items_immo;
BEGIN
    -- Erinnerung "Mieterhöhung möglich" steht, solange kein Verlangen offen ist
    PERFORM pg_temp.assert_eq('Erinnerung vorhanden', (SELECT count(*) FROM jsonb_array_elements(immo_due_rent_increase(DATE '2026-12-08', '{"contract_id": 93101}')))::integer, 1);

    -- Verlangen anlegen (T1): Höchstmiete 660, Fristen aus dem Zugang
    v := immo_rent_increase_create(jsonb_build_object('contract_id', 93101, 'increase_kind_code', 'sec_558', 'planned_receipt_on', '2026-12-08', 'effective_from', '2027-03-01',
            'requested_amount', 660, 'justification_means_code', 'rent_index_simple', 'justification_ref', 'Testmietspiegel Feld B2'));
    r1 := (SELECT id FROM rent_increases_immo WHERE contract_id = 93101);
    PERFORM pg_temp.assert_eq('Entwurf', (SELECT status_code FROM rent_increases_immo WHERE id = r1), 'draft');
    PERFORM pg_temp.assert_eq('Alte Miete', (SELECT old_amount FROM rent_increases_immo WHERE id = r1), 600.00);
    PERFORM pg_temp.assert_eq('Kappung', (SELECT cap_max_rent FROM rent_increases_immo WHERE id = r1), 720.00);
    PERFORM pg_temp.assert_eq('Vergleichsgrenze', (SELECT comparative_max_rent FROM rent_increases_immo WHERE id = r1), 660.00);
    PERFORM pg_temp.assert_eq('Empfänger', (SELECT count(*) FROM rent_increase_recipients_immo WHERE rent_increase_id = r1)::integer, 1);
    PERFORM pg_temp.assert_eq('Erinnerung entfällt mit dem Entwurf', (SELECT count(*) FROM jsonb_array_elements(immo_due_rent_increase(DATE '2026-12-08', '{"contract_id": 93101}')))::integer, 0);
    -- Versand mit sperrendem Klärungspunkt am Vertrag ist gesperrt (Klärungen zu Haus oder Einheit sperren den Vertrag nicht mehr)
    PERFORM immo_clarification_create(jsonb_build_object('topic_code', 'other', 'entity_type', 'contract', 'entity_id', 93101, 'question', 'Test: Vertrag ungeklärt', 'blocks_finalize', true));
    PERFORM pg_temp.expect_fail(format('SELECT immo_rent_increase_send(%s, DATE ''2026-12-08'')', r1), 'IMMO_COMPLIANCE_BLOCKED');
    UPDATE clarifications_immo SET status_code = 'dismissed' WHERE entity_type = 'contract' AND entity_id = 93101 AND question = 'Test: Vertrag ungeklärt';
    v := immo_rent_increase_check(r1);
    PERFORM pg_temp.assert_eq('Keine sperrenden Befunde', (v -> 'counts' ->> 'blocking')::integer, 0);
    PERFORM pg_temp.confirm_all('rent_increase', r1);
    v := immo_rent_increase_check(r1);
    PERFORM pg_temp.assert_eq('Versandfähig', (v ->> 'can_send')::boolean, true);
    -- Versand, Zugang am gleichen Tag (persönlich), Fristen als Fristeneinträge
    v := immo_rent_increase_send(r1, DATE '2026-12-08', jsonb_build_array(jsonb_build_object('party_id', 93002, 'received_on', '2026-12-08', 'delivery_note', 'persönlich übergeben')));
    PERFORM pg_temp.assert_eq('Zugestellt', (SELECT status_code FROM rent_increases_immo WHERE id = r1), 'delivered');
    PERFORM pg_temp.assert_eq('Zugang', (SELECT received_on FROM rent_increases_immo WHERE id = r1), DATE '2026-12-08');
    PERFORM pg_temp.assert_eq('Zustimmungsfrist', (SELECT consent_deadline FROM rent_increases_immo WHERE id = r1), DATE '2027-02-28');
    PERFORM pg_temp.assert_eq('Fristen angelegt', (SELECT count(*) FROM deadlines_immo WHERE entity_type = 'rent_increase' AND entity_id = r1 AND status_code = 'open')::integer, 2);
    -- ab Versand sind Betrag und Termin gesperrt
    PERFORM pg_temp.expect_fail(format('UPDATE rent_increases_immo SET requested_amount = 700 WHERE id = %s', r1), NULL);
    -- Anwenden ohne Zustimmung ist nicht möglich; Schweigen ist keine Zustimmung
    PERFORM pg_temp.expect_fail(format('SELECT immo_rent_increase_apply(%s)', r1), 'IMMO_NOT_CONSENTED');
    PERFORM pg_temp.assert_eq('Mieter ohne Verlangen abgelehnt', (SELECT count(*) FROM rent_increase_recipients_immo WHERE rent_increase_id = r1 AND consent_status_code = 'given')::integer, 0);
    PERFORM pg_temp.expect_fail(format('SELECT immo_rent_increase_consent(%s, 93003, ''given'')', r1), 'IMMO_RECIPIENT_UNKNOWN');
    -- Zustimmung, dann Anwenden: neue Position mit Vorgänger und Änderungsgrund
    v := immo_rent_increase_consent(r1, 93002, 'given', DATE '2027-01-10');
    PERFORM pg_temp.assert_eq('Zugestimmt', (SELECT status_code FROM rent_increases_immo WHERE id = r1), 'consented');
    v := immo_rent_increase_apply(r1);
    PERFORM pg_temp.assert_eq('Wirksam', (SELECT status_code FROM rent_increases_immo WHERE id = r1), 'effective');
    SELECT * INTO v_new_item FROM contract_items_immo WHERE contract_id = 93101 AND valid_from = DATE '2027-03-01' AND item_type_code = 'net_cold_rent';
    PERFORM pg_temp.assert_eq('Neue Position', v_new_item.amount, 660.00);
    PERFORM pg_temp.assert_eq('Änderungsgrund', v_new_item.change_reason_code, 'sec_558');
    PERFORM pg_temp.assert_eq('Vorgänger', v_new_item.predecessor_item_id, 93201);
    PERFORM pg_temp.assert_eq('Vorgänger endet', (SELECT valid_to FROM contract_items_immo WHERE id = 93201), DATE '2027-02-28');
    PERFORM pg_temp.assert_eq('Miete vorher', (immo_rent_at(93101, '2027-02-28') ->> 'net_cold_rent')::numeric, 600.00);
    PERFORM pg_temp.assert_eq('Miete nachher', (immo_rent_at(93101, '2027-03-01') ->> 'net_cold_rent')::numeric, 660.00);
    PERFORM pg_temp.expect_fail(format('SELECT immo_rent_increase_apply(%s)', r1), 'IMMO_ALREADY_APPLIED');
    -- danach beginnen Wartefrist und Sperrfrist neu: die nächste Erhöhung frühestens 15 Monate später
    o := immo_rent_increase_options(93101, '2027-03-02');
    PERFORM pg_temp.assert_eq('Neue Wartefrist', (o ->> 'min_effective_from')::date, DATE '2028-06-01');
    PERFORM pg_temp.assert_eq('Neue Sperrfrist', (o ->> 'lock_receipt_from')::date, DATE '2028-03-01');
    PERFORM pg_temp.assert_eq('Neuer Anker', (o ->> 'anchor')::date, DATE '2027-03-01');
    -- Offene Fristen des Verlangens sind erledigt oder entfallen nicht still: sie bleiben als Nachweis, das Verlangen ist wirksam
    PERFORM pg_temp.assert_eq('Erinnerung bleibt weg', (SELECT count(*) FROM jsonb_array_elements(immo_due_rent_increase(DATE '2027-03-02', '{"contract_id": 93101}')))::integer, 0);

    -- Kappung greift: 660 auf 750 ist bei 625 Ausgangsmiete zulässig, 751 nicht
    v := immo_rent_increase_create(jsonb_build_object('contract_id', 93103, 'increase_kind_code', 'sec_558', 'planned_receipt_on', '2026-12-08', 'effective_from', '2027-03-01',
            'requested_amount', 750, 'justification_means_code', 'rent_index_simple', 'justification_ref', 'Testmietspiegel Feld C3'));
    r2 := (SELECT id FROM rent_increases_immo WHERE contract_id = 93103 ORDER BY id DESC LIMIT 1);
    PERFORM pg_temp.assert_eq('750 Entwurf', (SELECT requested_amount FROM rent_increases_immo WHERE id = r2), 750.00);
    v := immo_rent_increase_check(r2);
    PERFORM pg_temp.assert_eq('750 ohne Kappungsbefund', (SELECT count(*) FROM compliance_findings_immo WHERE entity_type = 'rent_increase' AND entity_id = r2 AND rule_code = 'RENT-558-CAP' AND status_code = 'open')::integer, 0);
    UPDATE rent_increases_immo SET requested_amount = 751 WHERE id = r2;
    v := immo_rent_increase_check(r2);
    PERFORM pg_temp.assert_eq('751 Kappungsbefund', (SELECT count(*) FROM compliance_findings_immo WHERE entity_type = 'rent_increase' AND entity_id = r2 AND rule_code = 'RENT-558-CAP' AND status_code = 'open')::integer, 1);
    PERFORM pg_temp.assert_eq('751 sperrt', (v -> 'counts' ->> 'blocking')::integer >= 1, true);
    PERFORM pg_temp.assert_eq('751 nicht versandfähig', (v ->> 'can_send')::boolean, false);
    PERFORM pg_temp.expect_fail(format('SELECT immo_rent_increase_send(%s, DATE ''2026-12-08'')', r2), 'IMMO_COMPLIANCE_BLOCKED');
    -- Begründungsmittel fehlt
    UPDATE rent_increases_immo SET requested_amount = 750, justification_means_code = NULL WHERE id = r2;
    PERFORM immo_rent_increase_check(r2);
    PERFORM pg_temp.assert_eq('Begründung fehlt', (SELECT count(*) FROM compliance_findings_immo WHERE entity_type = 'rent_increase' AND entity_id = r2 AND rule_code = 'RENT-558-JUSTIFICATION' AND status_code = 'open')::integer, 1);
    -- Zurücknehmen
    PERFORM immo_rent_increase_withdraw(r2, 'Test');
    PERFORM pg_temp.assert_eq('Zurückgenommen', (SELECT status_code FROM rent_increases_immo WHERE id = r2), 'withdrawn');

    -- Gesperrt: Staffel schließt § 558 aus (Regel), Vertrag ohne Mietmodell frei
    INSERT INTO rent_increases_immo (id, contract_id, increase_kind_code, status_code, requested_amount, requested_effective_from, drafted_on) VALUES (93801, 93105, 'sec_558', 'draft', 760, '2027-03-01', '2026-12-08');
    PERFORM pg_temp.assert_eq('Regel Staffel', jsonb_array_length(immo_rule_rent_558_excluded_step(93801, '{}')), 1);
    PERFORM pg_temp.assert_eq('Regel Index nein', jsonb_array_length(immo_rule_rent_558_excluded_index(93801, '{}')), 0);
    INSERT INTO rent_increases_immo (id, contract_id, increase_kind_code, status_code, requested_amount, requested_effective_from, drafted_on) VALUES (93802, 93106, 'sec_558', 'draft', 900, '2027-03-01', '2026-12-08');
    PERFORM pg_temp.assert_eq('Regel Index', jsonb_array_length(immo_rule_rent_558_excluded_index(93802, '{}')), 1);
    INSERT INTO rent_increases_immo (id, contract_id, increase_kind_code, status_code, requested_amount, requested_effective_from, drafted_on) VALUES (93803, 93104, 'sec_558', 'draft', 560, '2025-12-01', '2025-06-01');
    PERFORM pg_temp.assert_eq('Regel Erhöhungssperre', jsonb_array_length(immo_rule_rent_558_excluded_restriction(93803, '{}')), 1);
    -- Wartefrist und Sperrfrist getrennt: 93101 hat jetzt eine neue Erhöhung zum 01.03.2027
    INSERT INTO rent_increases_immo (id, contract_id, increase_kind_code, status_code, requested_amount, requested_effective_from, drafted_on) VALUES (93804, 93101, 'sec_558', 'draft', 700, '2027-10-01', '2027-06-01');
    PERFORM pg_temp.assert_eq('Regel Wartefrist', jsonb_array_length(immo_rule_rent_558_wait(93804, '{}')), 1);
    PERFORM pg_temp.assert_eq('Regel Sperrfrist', jsonb_array_length(immo_rule_rent_558_lock(93804, '{}')), 1);
    INSERT INTO rent_increases_immo (id, contract_id, increase_kind_code, status_code, requested_amount, requested_effective_from, drafted_on) VALUES (93805, 93101, 'sec_558', 'draft', 700, '2028-07-01', '2028-04-01');
    PERFORM pg_temp.assert_eq('Wartefrist erfüllt', jsonb_array_length(immo_rule_rent_558_wait(93805, '{}')), 0);
    PERFORM pg_temp.assert_eq('Sperrfrist erfüllt', jsonb_array_length(immo_rule_rent_558_lock(93805, '{}')), 0);
    -- Schweigen ist keine Zustimmung
    INSERT INTO rent_increases_immo (id, contract_id, increase_kind_code, status_code, requested_amount, consent_deadline, suit_deadline, dispatched_on) VALUES (93806, 93103, 'sec_558', 'sent', 750, '2025-01-31', '2025-04-30', '2024-11-01');
    PERFORM pg_temp.assert_eq('Regel Schweigen', jsonb_array_length(immo_rule_rent_558_silent_consent(93806, '{}')), 1);
    RAISE NOTICE 'OK 302 Mieterhöhung: anlegen, prüfen, versenden, zustimmen, anwenden, Regeln';
END $$;
ROLLBACK;
