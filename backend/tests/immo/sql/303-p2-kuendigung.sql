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
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from,contract_no) VALUES (93111,'lease_residential',93001,'active','2018-01-01','P2-111'),(93112,'lease_residential',93001,'active','2020-06-01','P2-112'),
  (93113,'lease_commercial',93001,'active','2020-01-01','P2-113');
INSERT INTO leases_immo (contract_id,usage_class_code) VALUES (93111,'residential'),(93112,'residential'),(93113,'commercial');
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from,contract_no,notice_months,notice_term_code,term_type_code) VALUES
  (93121,'land_lease_out',93001,'active','2020-01-01','P2-121',2,'year_end','open_ended'),(93122,'land_lease_out',93001,'active','2020-01-01','P2-122',12,'year_end','open_ended'),
  (93123,'land_lease_out',93001,'active','2020-01-01','P2-123',NULL,NULL,'open_ended');
INSERT INTO leases_immo (contract_id,usage_class_code) VALUES (93121,'land'),(93122,'land'),(93123,'land');
INSERT INTO contract_parties_immo (contract_id,party_id,role_type_code,is_primary,valid_from) SELECT id,93002,'tenant',true,valid_from FROM contracts_immo WHERE id IN (93111,93112,93113,93121,93122,93123);
DO $$
DECLARE v jsonb; t integer; n integer; c contracts_immo;
BEGIN
    -- Mieter kündigt: dritter Werktag (Samstag zählt nach Regel), drei Monate zum Monatsende
    v := immo_notice_date(93101, 'lessee', DATE '2026-12-03');
    PERFORM pg_temp.assert_eq('Mieter 3. Werktag', v ->> 'end_date', '2027-02-28');
    PERFORM pg_temp.assert_eq('Mieter 4. Werktag', immo_notice_date(93101, 'lessee', DATE '2026-12-04') ->> 'end_date', '2027-03-31');
    PERFORM pg_temp.assert_eq('Rückwärts spätester Zugang', immo_notice_date(93101, 'lessee', DATE '2026-12-03', 'ordinary', DATE '2027-03-31') ->> 'latest_receipt_for_end', '2027-01-05');
    PERFORM pg_temp.assert_eq('Samstag zählt: Zugang am 4.8.', immo_notice_date(93101, 'lessee', DATE '2026-08-04') ->> 'end_date', '2026-10-31');
    PERFORM pg_temp.assert_eq('Samstag zählt: Zugang am 5.8.', immo_notice_date(93101, 'lessee', DATE '2026-08-05') ->> 'end_date', '2026-11-30');
    UPDATE notice_rules_immo SET counts_saturday = false WHERE code = 'res_lessee';
    PERFORM pg_temp.assert_eq('Samstag zählt nicht: Zugang am 5.8.', immo_notice_date(93101, 'lessee', DATE '2026-08-05') ->> 'end_date', '2026-10-31');
    PERFORM pg_temp.assert_eq('Samstag zählt nicht: Zugang am 6.8.', immo_notice_date(93101, 'lessee', DATE '2026-08-06') ->> 'end_date', '2026-11-30');
    UPDATE notice_rules_immo SET counts_saturday = true WHERE code = 'res_lessee';
    -- Vermieter: Frist wächst mit der Mietdauer (3, 6, 9 Monate), berechtigtes Interesse nötig
    PERFORM pg_temp.assert_eq('Vermieter unter 5 Jahre', (immo_notice_date(93101, 'lessor', DATE '2026-12-03') ->> 'notice_months')::integer, 3);
    PERFORM pg_temp.assert_eq('Vermieter ab 5 Jahre', (immo_notice_date(93112, 'lessor', DATE '2026-12-03') ->> 'notice_months')::integer, 6);
    PERFORM pg_temp.assert_eq('Vermieter ab 8 Jahre', (immo_notice_date(93111, 'lessor', DATE '2026-12-03') ->> 'notice_months')::integer, 9);
    PERFORM pg_temp.assert_eq('Vermieter ab 8 Jahre Ende', immo_notice_date(93111, 'lessor', DATE '2026-12-03') ->> 'end_date', '2027-08-31');
    PERFORM pg_temp.assert_eq('Vermieter Grund nötig', (immo_notice_date(93111, 'lessor', DATE '2026-12-03') ->> 'reason_required')::boolean, true);
    -- Geschäftsraum: dritter Werktag des Quartals zum Ende des nächsten Quartals
    PERFORM pg_temp.assert_eq('Gewerbe im Quartal', immo_notice_date(93113, 'lessee', DATE '2026-10-05') ->> 'end_date', '2027-03-31');
    PERFORM pg_temp.assert_eq('Gewerbe nach dem Werktag', immo_notice_date(93113, 'lessee', DATE '2026-10-06') ->> 'end_date', '2027-06-30');
    -- Pacht: "2 Monate zum Jahresende" und "12 Monate zum Jahresende" aus dem Vertrag, sonst § 584 BGB
    PERFORM pg_temp.assert_eq('Pacht 2 Monate 31.10.', immo_notice_date(93121, 'lessee', DATE '2026-10-31') ->> 'end_date', '2026-12-31');
    PERFORM pg_temp.assert_eq('Pacht 2 Monate 1.11.', immo_notice_date(93121, 'lessee', DATE '2026-11-01') ->> 'end_date', '2027-12-31');
    PERFORM pg_temp.assert_eq('Pacht 12 Monate 31.12.', immo_notice_date(93122, 'lessee', DATE '2025-12-31') ->> 'end_date', '2026-12-31');
    PERFORM pg_temp.assert_eq('Pacht 12 Monate 1.1.', immo_notice_date(93122, 'lessee', DATE '2026-01-01') ->> 'end_date', '2027-12-31');
    PERFORM pg_temp.assert_eq('Pacht rückwärts', immo_notice_date(93122, 'lessee', DATE '2026-01-01', 'ordinary', DATE '2027-12-31') ->> 'latest_receipt_for_end', '2026-12-31');
    PERFORM pg_temp.assert_eq('Pacht gesetzlich vor Werktag', immo_notice_date(93123, 'lessee', DATE '2026-07-03') ->> 'end_date', '2026-12-31');
    PERFORM pg_temp.assert_eq('Pacht gesetzlich danach', immo_notice_date(93123, 'lessee', DATE '2026-07-06') ->> 'end_date', '2027-12-31');
    PERFORM pg_temp.assert_eq('Pacht gesetzliche Regel', immo_notice_date(93123, 'lessee', DATE '2026-07-06') ->> 'rule_code', 'pacht_year');
    -- Sonderkündigung nach Mieterhöhung (§ 561): innerhalb der Frist zum Ablauf des übernächsten Monats
    v := immo_notice_date(93101, 'lessee', DATE '2027-02-20', 'extraordinary_notice', NULL, NULL, DATE '2026-12-08');
    PERFORM pg_temp.assert_eq('561 Ende', v ->> 'end_date', '2027-04-30');
    PERFORM pg_temp.assert_eq('561 in Frist', (v ->> 'in_window')::boolean, true);
    PERFORM pg_temp.assert_eq('561 verspätet', (immo_notice_date(93101, 'lessee', DATE '2027-03-02', 'extraordinary_notice', NULL, NULL, DATE '2026-12-08') ->> 'in_window')::boolean, false);
    -- Mindestlaufzeit schiebt das Ende
    UPDATE contracts_immo SET min_term_until = DATE '2027-09-30' WHERE id = 93101;
    v := immo_notice_date(93101, 'lessee', DATE '2026-12-03');
    PERFORM pg_temp.assert_eq('Mindestlaufzeit Ende', v ->> 'end_date', '2027-09-30');
    PERFORM pg_temp.assert_eq('Mindestlaufzeit Kennzeichen', (v ->> 'min_term_applied')::boolean, true);
    UPDATE contracts_immo SET min_term_until = NULL WHERE id = 93101;
    PERFORM pg_temp.expect_fail($q$SELECT immo_notice_date(93101, 'sideways', DATE '2026-12-03')$q$, 'IMMO_PARAM');

    -- Kündigung des Mieters: anlegen, prüfen, anwenden
    v := immo_termination_save(jsonb_build_object('contract_id', 93101, 'side_code', 'lessee', 'termination_kind_code', 'ordinary', 'reason_code', 'none_tenant',
            'declared_on', '2026-12-03', 'received_on', '2026-12-03', 'form_code', 'written_form', 'delivery_note', 'Einwurf mit Zeugen'));
    t := (v ->> 'termination_id')::integer;
    PERFORM pg_temp.assert_eq('Ende berechnet', (SELECT end_date FROM terminations_immo WHERE id = t), DATE '2027-02-28');
    PERFORM pg_temp.assert_eq('Regel gemerkt', (SELECT notice_months FROM terminations_immo WHERE id = t), 3);
    PERFORM pg_temp.expect_fail(format('SELECT immo_termination_apply(%s)', t), 'IMMO_TERMINATION_STATUS');
    v := immo_termination_save(jsonb_build_object('id', t, 'status_code', 'received'));
    -- zwei Mieter: die Kündigung braucht alle (blockiert), mit allen Mietern geht es
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (93101, 93003, 'co_tenant', false, '2023-03-01');
    v := immo_termination_check(t);
    PERFORM pg_temp.assert_eq('Alle Parteien fehlen', (SELECT count(*) FROM compliance_findings_immo WHERE entity_type = 'termination' AND entity_id = t AND rule_code = 'NOTICE-ALL-PARTIES' AND status_code = 'open')::integer, 1);
    PERFORM pg_temp.expect_fail(format('SELECT immo_termination_apply(%s)', t), 'IMMO_COMPLIANCE_BLOCKED');
    v := immo_termination_save(jsonb_build_object('id', t, 'party_ids', jsonb_build_array(93002, 93003)));
    v := immo_termination_check(t);
    PERFORM pg_temp.assert_eq('Alle Parteien vorhanden', (SELECT count(*) FROM compliance_findings_immo WHERE entity_type = 'termination' AND entity_id = t AND rule_code = 'NOTICE-ALL-PARTIES' AND status_code = 'open')::integer, 0);
    PERFORM pg_temp.confirm_all('termination', t);
    v := immo_termination_apply(t);
    SELECT * INTO c FROM contracts_immo WHERE id = 93101;
    PERFORM pg_temp.assert_eq('Vertragsende', c.valid_to, DATE '2027-02-28');
    PERFORM pg_temp.assert_eq('Status gekündigt', c.status_code, 'terminated');
    PERFORM pg_temp.assert_eq('Position endet', (SELECT valid_to FROM contract_items_immo WHERE id = 93201), DATE '2027-02-28');
    PERFORM pg_temp.assert_eq('Beteiligte enden', (SELECT count(*) FROM contract_parties_immo WHERE contract_id = 93101 AND valid_to IS DISTINCT FROM DATE '2027-02-28')::integer, 0);
    PERFORM pg_temp.assert_eq('Kündigung wirksam', (SELECT status_code FROM terminations_immo WHERE id = t), 'effective');
    PERFORM pg_temp.assert_eq('Frist Vertragsende', (SELECT count(*) FROM deadlines_immo WHERE entity_type = 'contract' AND entity_id = 93101 AND deadline_type_code = 'contract_end' AND due_on = DATE '2027-02-28')::integer, 1);
    PERFORM pg_temp.expect_fail(format('SELECT immo_termination_apply(%s)', t), 'IMMO_ALREADY_APPLIED');
    PERFORM pg_temp.expect_fail(format('SELECT immo_termination_save(jsonb_build_object(''id'', %s, ''note'', ''x''))', t), 'IMMO_LOCKED');

    -- Vermieterkündigung im Wohnraum: Grund, Form, Widerspruchshinweis sind sperrend oder bestätigungspflichtig
    v := immo_termination_save(jsonb_build_object('contract_id', 93111, 'side_code', 'lessor', 'termination_kind_code', 'ordinary', 'declared_on', '2026-12-03', 'received_on', '2026-12-03', 'form_code', 'text_form'));
    t := (v ->> 'termination_id')::integer;
    v := immo_termination_save(jsonb_build_object('id', t, 'status_code', 'received'));
    v := immo_termination_check(t);
    PERFORM pg_temp.assert_eq('Grund fehlt', (SELECT count(*) FROM compliance_findings_immo WHERE entity_type = 'termination' AND entity_id = t AND rule_code = 'NOTICE-573-REASON' AND status_code = 'open')::integer, 1);
    PERFORM pg_temp.assert_eq('Form falsch', (SELECT count(*) FROM compliance_findings_immo WHERE entity_type = 'termination' AND entity_id = t AND rule_code = 'NOTICE-568-FORM' AND status_code = 'open')::integer, 1);
    PERFORM pg_temp.assert_eq('Widerspruchshinweis fehlt', (SELECT count(*) FROM compliance_findings_immo WHERE entity_type = 'termination' AND entity_id = t AND rule_code = 'NOTICE-574-OBJECTION' AND status_code = 'open')::integer, 1);
    PERFORM pg_temp.assert_eq('Nicht anwendbar', (v ->> 'can_apply')::boolean, false);
    v := immo_termination_save(jsonb_build_object('id', t, 'reason_code', 'landlord_own_use', 'reason_text', 'Eigenbedarf für die Tochter', 'form_code', 'written_form', 'objection_notice_given', true));
    PERFORM pg_temp.assert_eq('Frist 9 Monate gemerkt', (SELECT notice_months FROM terminations_immo WHERE id = t), 9);
    v := immo_termination_check(t);
    PERFORM pg_temp.assert_eq('Eigenbedarf ohne Bedarfsangaben sperrt nicht', (SELECT count(*) FROM compliance_findings_immo WHERE entity_type = 'termination' AND entity_id = t AND rule_code = 'NOTICE-573-REASON' AND status_code = 'open' AND message LIKE 'Eigenbedarf%')::integer, 1);
    -- Rücknahme
    v := immo_termination_withdraw(t, 'Einigung');
    PERFORM pg_temp.assert_eq('Zurückgenommen', (SELECT status_code FROM terminations_immo WHERE id = t), 'withdrawn');
    RAISE NOTICE 'OK 303 Kündigung: Termine, Karenztag, Pacht, Sonderkündigung, Anwenden, Regeln';
END $$;
ROLLBACK;
