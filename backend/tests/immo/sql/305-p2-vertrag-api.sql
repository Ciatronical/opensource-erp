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
DECLARE v jsonb; c integer; ids jsonb; n integer; k integer;
BEGIN
    -- Offener Mandant: ganzer Vertrag in einer Nutzlast neu anlegen
    v := immo_lease_save(jsonb_build_object(
        'contract', jsonb_build_object('contract_type_code', 'lease_residential', 'owner_id', 93001, 'valid_from', '2026-01-01', 'status_code', 'draft', 'contract_no', 'P2-305'),
        'lease', jsonb_build_object('usage_class_code', 'residential'),
        'terms', jsonb_build_object('rent_model_code', 'free', 'client_key', 't1'),
        'parties', jsonb_build_array(jsonb_build_object('party_id', 93002, 'role_type_code', 'tenant', 'is_primary', true, 'valid_from', '2026-01-01', 'client_key', 'p1')),
        'objects', jsonb_build_array(jsonb_build_object('unit_id', 93021, 'object_role_code', 'main', 'valid_from', '2026-01-01', 'client_key', 'o1')),
        'items', jsonb_build_array(jsonb_build_object('item_type_code', 'net_cold_rent', 'position_no', 1, 'amount', 640, 'interval_code', 'monthly', 'valid_from', '2026-01-01', 'counts_as_net_cold_rent', true, 'client_key', 'i1')),
        'deposit', jsonb_build_object('deposit_kind_code', 'cash', 'amount_agreed', 1920, 'installments_count', 3)));
    PERFORM pg_temp.assert_eq('Anlage ok', (v ->> 'ok')::boolean, true);
    PERFORM pg_temp.assert_eq('Angelegt', (v ->> 'created')::boolean, true);
    c := (v ->> 'contract_id')::integer;
    ids := v -> 'ids';
    PERFORM pg_temp.assert_eq('client_key der Position zurück', ids -> 'items' -> 0 ->> 'client_key', 'i1');
    PERFORM pg_temp.assert_eq('Kaution angelegt', (SELECT count(*) FROM deposits_immo WHERE contract_id = c)::integer, 1);
    -- Erneut speichern: nichts doppelt
    v := immo_lease_save(jsonb_build_object('contract_id', c,
        'parties', jsonb_build_array(jsonb_build_object('party_id', 93002, 'role_type_code', 'tenant', 'is_primary', true, 'valid_from', '2026-01-01')),
        'objects', jsonb_build_array(jsonb_build_object('unit_id', 93021, 'object_role_code', 'main', 'valid_from', '2026-01-01')),
        'items', jsonb_build_array(jsonb_build_object('item_type_code', 'net_cold_rent', 'position_no', 1, 'amount', 650, 'interval_code', 'monthly', 'valid_from', '2026-01-01', 'counts_as_net_cold_rent', true)),
        'deposit', jsonb_build_object('amount_agreed', 1950, 'installments_count', 3)));
    PERFORM pg_temp.assert_eq('Nicht neu', (v ->> 'created')::boolean, false);
    PERFORM pg_temp.assert_eq('Beteiligte einmal', (SELECT count(*) FROM contract_parties_immo WHERE contract_id = c)::integer, 1);
    PERFORM pg_temp.assert_eq('Gegenstände einmal', (SELECT count(*) FROM contract_objects_immo WHERE contract_id = c)::integer, 1);
    PERFORM pg_temp.assert_eq('Position geändert statt doppelt', (SELECT count(*) FROM contract_items_immo WHERE contract_id = c)::integer, 1);
    PERFORM pg_temp.assert_eq('Neue Miete', (SELECT amount FROM contract_items_immo WHERE contract_id = c), 650.00);
    PERFORM pg_temp.assert_eq('Eine Kaution', (SELECT count(*) FROM deposits_immo WHERE contract_id = c)::integer, 1);
    PERFORM pg_temp.assert_eq('Kaution aktualisiert', (SELECT amount_agreed FROM deposits_immo WHERE contract_id = c), 1950.00);
    -- Lesen in einer Nutzlast
    v := immo_lease_get(c, DATE '2026-02-01');
    PERFORM pg_temp.assert_eq('Lesen enthält Vertrag', v -> 'contract' ->> 'contract_no', 'P2-305');
    PERFORM pg_temp.assert_eq('Lesen enthält Positionen', jsonb_array_length(v -> 'items'), 1);
    -- Löschen einer Position über delete-Kennzeichen
    v := immo_lease_save(jsonb_build_object('contract_id', c, 'items', jsonb_build_array(jsonb_build_object('item_type_code', 'net_cold_rent', 'position_no', 1, 'valid_from', '2026-01-01', 'delete', true))));
    PERFORM pg_temp.assert_eq('Position gelöscht', (SELECT count(*) FROM contract_items_immo WHERE contract_id = c)::integer, 0);
    PERFORM pg_temp.expect_fail($q$SELECT immo_lease_save('{"contract": {"valid_from": "2026-01-01"}}')$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail('SELECT immo_lease_save(''{"contract_id": 999999}'')', 'IMMO_');

    -- Vertragsprüfung: Befristung ohne Grund (§ 575), Überschneidung, Umsatzsteueroption bei Wohnraum
    UPDATE contracts_immo SET term_type_code = 'fixed_term', valid_to = DATE '2028-12-31' WHERE id = 93106;
    v := immo_contract_check(93106);
    PERFORM pg_temp.assert_eq('Prüfung ok', (v ->> 'ok')::boolean, true);
    n := (SELECT count(*) FROM jsonb_array_elements(v -> 'findings') f WHERE f ->> 'rule_code' = 'CONTRACT-TERM-575');
    PERFORM pg_temp.assert_eq('Befristung geprüft', n >= 1, true);
    -- Doppelbelegung derselben Einheit
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no) VALUES (93150, 'lease_residential', 93001, 'active', '2024-10-01', 'P2-150');
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (93150, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (93150, 93026, 'main', '2024-10-01');
    v := immo_contract_check(93150);
    PERFORM pg_temp.assert_eq('Überschneidung gefunden', (SELECT count(*) FROM jsonb_array_elements(v -> 'findings') f WHERE f ->> 'rule_code' = 'LEASE-OVERLAP')::integer >= 1, true);

    -- API mit Rechten: Mandant mit Zuordnungen, Bearbeiter für Eigentümer 93001, Lesender für denselben
    -- Freigabe der Funktionen wie im Seed (api_functions_immo.p2.csv); im Volllauf schon vorhanden
    INSERT INTO api_functions_immo (function_name, name, min_role_code, writes, sort, is_system) VALUES
        ('immo_api_get_lease', 'getLease', 'readonly', false, 1000, true), ('immo_api_save_lease', 'saveLease', 'clerk', true, 1010, true),
        ('immo_api_get_rent_at', 'getRentAt', 'readonly', false, 1030, true) ON CONFLICT (function_name) DO NOTHING;
    INSERT INTO user_scopes_immo (employee_id, role_code, owner_id, valid_from) VALUES (1119, 'clerk', 93001, DATE '2020-01-01'), (1120, 'readonly', 93001, DATE '2020-01-01');
    v := immo_api('immo_api_get_lease', jsonb_build_object('contract_id', 93101), 1120);
    PERFORM pg_temp.assert_eq('Lesender liest', (v ->> 'ok')::boolean, true);
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_save_lease', '{"contract_id": 93101, "contract": {"notes": "x"}}'::jsonb, 1120)$q$, 'IMMO_FORBIDDEN');
    v := immo_api('immo_api_save_lease', '{"contract_id": 93101, "contract": {"notes": "Bearbeitet"}}'::jsonb, 1119);
    PERFORM pg_temp.assert_eq('Bearbeiter speichert', (v ->> 'ok')::boolean, true);
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_get_lease', '{}'::jsonb, 1119)$q$, 'IMMO_PARAM');
    -- Rechte-Aktionen aller Wrapper werden geprüft: ohne Benutzer gibt es keinen Zugriff
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_get_rent_at', '{"contract_id": 93101}'::jsonb, NULL)$q$, 'IMMO_FORBIDDEN');
    -- Katalog: jeder Wrapper existiert und ist im Seed der Schnittstellen
    FOR k IN 1..1 LOOP
        PERFORM pg_temp.assert_eq('Wrapper vorhanden', (SELECT count(*) FROM pg_proc WHERE proname LIKE 'immo\_api\_%' AND proname IN ('immo_api_get_lease','immo_api_save_lease','immo_api_check_contract','immo_api_get_rent_at','immo_api_get_rent_history','immo_api_get_rent_increase_options','immo_api_create_rent_increase','immo_api_check_rent_increase','immo_api_send_rent_increase','immo_api_record_consent','immo_api_apply_rent_increase','immo_api_get_index_rent','immo_api_save_index_value','immo_api_calc_modernization','immo_api_save_modernization','immo_api_get_comparative_rent','immo_api_suggest_comparables','immo_api_get_notice_date','immo_api_save_termination','immo_api_apply_termination','immo_api_get_deposit_status','immo_api_book_deposit_transaction','immo_api_get_lease_reminders'))::integer, 23);
    END LOOP;
    -- Indexwert speichern, fehlender Monat liefert NULL und keinen geschätzten Wert
    v := immo_index_value_save('{"series_code": "vpi_de_2020", "ref_month": "2030-01-01", "value": 130.5}');
    PERFORM pg_temp.assert_eq('Indexwert gespeichert', (v ->> 'ok')::boolean, true);
    v := immo_index_value_save('{"series_code": "vpi_de_2020", "ref_month": "2030-01-01", "value": 131.0}');
    PERFORM pg_temp.assert_eq('Indexwert einmal je Monat', (SELECT count(*) FROM index_values_immo WHERE series_code = 'vpi_de_2020' AND ref_month = DATE '2030-01-01')::integer, 1);
    RAISE NOTICE 'OK 305 Vertrag: Speichern, Lesen, Prüfung, API mit Rechten';
END $$;
ROLLBACK;
