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
DECLARE v jsonb; d integer; tx bigint; s jsonb;
BEGIN
    -- Kaution: drei Monatsmieten ohne Nebenkosten als Höchstgrenze (§ 551), drei Raten, erste mit Mietbeginn
    d := immo_deposit_upsert(93101, '{"deposit_kind_code": "cash", "amount_agreed": 1800, "installments_count": 3, "interest_rate_pct": 1.5, "is_interest_bearing": true}');
    PERFORM pg_temp.assert_eq('Höchstgrenze', (SELECT legal_max_amount FROM deposits_immo WHERE id = d), 1800.00);
    PERFORM pg_temp.assert_eq('Raten', (SELECT count(*) FROM deposit_installments_immo WHERE deposit_id = d)::integer, 3);
    PERFORM pg_temp.assert_eq('Summe der Raten', (SELECT sum(amount) FROM deposit_installments_immo WHERE deposit_id = d), 1800.00);
    PERFORM pg_temp.assert_eq('Erste Rate bei Mietbeginn', (SELECT due_on FROM deposit_installments_immo WHERE deposit_id = d AND installment_no = 1), DATE '2023-03-01');
    PERFORM pg_temp.assert_eq('Zweite Rate', (SELECT due_on FROM deposit_installments_immo WHERE deposit_id = d AND installment_no = 2), DATE '2023-04-01');
    PERFORM pg_temp.assert_eq('Status vereinbart', (SELECT status_code FROM deposits_immo WHERE id = d), 'agreed');
    -- zweimal speichern ändert nichts (idempotent)
    PERFORM immo_deposit_upsert(93101, jsonb_build_object('id', d, 'amount_agreed', 1800, 'installments_count', 3));
    PERFORM pg_temp.assert_eq('Raten bleiben', (SELECT count(*) FROM deposit_installments_immo WHERE deposit_id = d)::integer, 3);
    -- Einzahlungen
    v := immo_deposit_book(jsonb_build_object('deposit_id', d, 'transaction_kind_code', 'payment_in', 'booked_on', '2023-03-01', 'amount', 600));
    PERFORM pg_temp.assert_eq('Teilzahlung', (SELECT status_code FROM deposits_immo WHERE id = d), 'partially_paid');
    v := immo_deposit_book(jsonb_build_object('deposit_id', d, 'transaction_kind_code', 'payment_in', 'booked_on', '2023-04-03', 'amount', 600));
    v := immo_deposit_book(jsonb_build_object('deposit_id', d, 'transaction_kind_code', 'payment_in', 'booked_on', '2023-05-02', 'amount', 600));
    s := immo_deposit_status(d, DATE '2023-05-31');
    PERFORM pg_temp.assert_eq('Gezahlt', (s ->> 'paid')::numeric, 1800.00);
    PERFORM pg_temp.assert_eq('Bestand', (s ->> 'balance')::numeric, 1800.00);
    PERFORM pg_temp.assert_eq('Voll gezahlt', (SELECT status_code FROM deposits_immo WHERE id = d), 'paid');
    -- Buchungen sind unveränderlich, nur Gegenbuchung
    SELECT id INTO tx FROM deposit_transactions_immo WHERE deposit_id = d ORDER BY booked_on, id LIMIT 1;
    PERFORM pg_temp.expect_fail(format('UPDATE deposit_transactions_immo SET amount = 1 WHERE id = %s', tx), 'IMMO_DEPOSIT_TRANSACTION_IMMUTABLE');
    PERFORM pg_temp.expect_fail(format('DELETE FROM deposit_transactions_immo WHERE id = %s', tx), 'IMMO_DEPOSIT_TRANSACTION_IMMUTABLE');
    PERFORM pg_temp.expect_fail(format('SELECT immo_deposit_book(jsonb_build_object(''deposit_id'', %s, ''transaction_kind_code'', ''correction'', ''reverses_id'', %s))', d, tx), 'IMMO_PARAM');
    -- Fehlbuchung korrigieren: Gegenbuchung mit Begründung, Bestand sinkt
    v := immo_deposit_book(jsonb_build_object('deposit_id', d, 'transaction_kind_code', 'payment_in', 'booked_on', '2023-05-10', 'amount', 50));
    tx := (v ->> 'transaction_id')::bigint;
    PERFORM pg_temp.assert_eq('Bestand mit Fehlbuchung', (immo_deposit_status(d, DATE '2023-05-31') ->> 'balance')::numeric, 1850.00);
    v := immo_deposit_book(jsonb_build_object('deposit_id', d, 'transaction_kind_code', 'correction', 'booked_on', '2023-05-11', 'reverses_id', tx, 'reason', 'Doppelt gebucht'));
    PERFORM pg_temp.assert_eq('Bestand nach Korrektur', (immo_deposit_status(d, DATE '2023-05-31') ->> 'balance')::numeric, 1800.00);
    PERFORM pg_temp.expect_fail(format('SELECT immo_deposit_book(jsonb_build_object(''deposit_id'', %s, ''transaction_kind_code'', ''correction'', ''reverses_id'', %s, ''reason'', ''nochmal''))', d, tx), 'IMMO_PARAM');
    -- Rückzahlung über den Bestand ist nicht möglich
    PERFORM pg_temp.expect_fail(format('SELECT immo_deposit_book(jsonb_build_object(''deposit_id'', %s, ''transaction_kind_code'', ''return_out'', ''booked_on'', ''2027-03-31'', ''amount'', 2000))', d), 'IMMO_DEPOSIT_OVERDRAW');
    -- Zinsen: einfache Verzinsung des Bestands, Gutschrift erhöht die Kaution
    v := immo_deposit_interest(d, DATE '2023-12-31', false);
    PERFORM pg_temp.assert_eq('Zinsen Vorschau größer null', (v ->> 'interest')::numeric > 0, true);
    v := immo_deposit_interest(d, DATE '2023-12-31', true);
    PERFORM pg_temp.assert_eq('Zinsgutschrift gebucht', (SELECT count(*) FROM deposit_transactions_immo WHERE deposit_id = d AND transaction_kind_code = 'interest_credit')::integer, 1);
    PERFORM pg_temp.assert_eq('Bestand mit Zinsen', (immo_deposit_status(d, DATE '2023-12-31') ->> 'balance')::numeric, 1800.00 + (v ->> 'interest')::numeric);
    v := immo_deposit_interest(d, DATE '2023-12-31', true);
    PERFORM pg_temp.assert_eq('Keine doppelte Gutschrift', (SELECT count(*) FROM deposit_transactions_immo WHERE deposit_id = d AND transaction_kind_code = 'interest_credit')::integer, 1);
    -- Schlussabrechnung: Forderung 300 verrechnet, Rest zurück, Verjährung nach Rückgabe
    UPDATE contracts_immo SET valid_to = DATE '2024-02-29', status_code = 'ended' WHERE id = 93101;
    s := immo_deposit_final_statement(d, DATE '2024-03-31', '[{"label": "Schönheitsreparatur", "amount": 300}]', false);
    PERFORM pg_temp.assert_eq('Vorschau verrechnet', (s ->> 'offset')::numeric, 300.00);
    PERFORM pg_temp.assert_eq('Vorschau Rückzahlung', (s ->> 'return_amount')::numeric > 1500, true);
    PERFORM pg_temp.assert_eq('Vorschau bucht nicht', (SELECT count(*) FROM deposit_transactions_immo WHERE deposit_id = d AND transaction_kind_code IN ('offset_claim', 'return_out'))::integer, 0);
    PERFORM pg_temp.assert_eq('Verjährung', (s ->> 'limitation_ends_on')::date, DATE '2024-08-29');
    s := immo_deposit_final_statement(d, DATE '2024-03-31', '[{"label": "Schönheitsreparatur", "amount": 300}]', true);
    PERFORM pg_temp.assert_eq('Bestand null', (immo_deposit_status(d, DATE '2024-03-31') ->> 'balance')::numeric, 0.00);
    PERFORM pg_temp.assert_eq('Abgeschlossen', (SELECT status_code FROM deposits_immo WHERE id = d), 'closed');
    PERFORM pg_temp.assert_eq('Abrechnungsdatum', (SELECT final_statement_on FROM deposits_immo WHERE id = d), DATE '2024-03-31');
    PERFORM pg_temp.assert_eq('Forderung über Bestand bleibt offen', (immo_deposit_final_statement(d, DATE '2024-04-30', '[{"label": "Rest", "amount": 50}]', false) ->> 'claims_open_after')::numeric, 50.00);

    -- Regeln der Kaution: Höchstgrenze und Raten
    d := immo_deposit_upsert(93102, '{"deposit_kind_code": "cash", "amount_agreed": 2000, "installments_count": 4}');
    PERFORM pg_temp.assert_eq('Regel Höchstgrenze', jsonb_array_length(immo_rule_contract_deposit_max(93102, '{}')), 1);
    PERFORM pg_temp.assert_eq('Regel Raten', jsonb_array_length(immo_rule_contract_deposit_installments(93102, '{}')), 1);
    PERFORM pg_temp.assert_eq('Regel in der Prüfmaschine', (SELECT count(*) FROM jsonb_array_elements(immo_contract_check(93102) -> 'findings') f WHERE f ->> 'rule_code' = 'CONTRACT-DEPOSIT-MAX')::integer, 1);
    v := immo_deposit_book(jsonb_build_object('deposit_id', d, 'transaction_kind_code', 'payment_in', 'booked_on', '2020-01-02', 'amount', 100));
    PERFORM pg_temp.assert_eq('Regel getrennte Anlage', jsonb_array_length(immo_rule_contract_deposit_separate(93102, '{}')), 1);
    UPDATE deposits_immo SET account_note = 'Kautionskonto Nr. TESTKONTO-1' WHERE id = d;
    PERFORM pg_temp.assert_eq('Getrennte Anlage vermerkt', jsonb_array_length(immo_rule_contract_deposit_separate(93102, '{}')), 0);
    -- keine Kaution vereinbart
    d := immo_deposit_upsert(93103, '{"deposit_kind_code": "none", "amount_agreed": 0}');
    PERFORM pg_temp.assert_eq('Keine Sicherheit', (SELECT status_code FROM deposits_immo WHERE id = d), 'none_required');
    -- Bürgschaft ohne Bargeld
    d := immo_deposit_upsert(93104, '{"deposit_kind_code": "bank_guarantee", "amount_agreed": 1000, "guarantee_ref": "Bürgschaft TEST-1"}');
    PERFORM pg_temp.assert_eq('Bürgschaft vereinbart', (SELECT status_code FROM deposits_immo WHERE id = d), 'agreed');
    PERFORM pg_temp.expect_fail($q$SELECT immo_deposit_book('{"deposit_id": 999999, "transaction_kind_code": "payment_in", "amount": 1}')$q$, 'IMMO_DEPOSIT_NOT_FOUND');
    RAISE NOTICE 'OK 304 Kaution: Höchstgrenze, Raten, Buchungen, Zinsen, Schlussabrechnung';
END $$;
ROLLBACK;
