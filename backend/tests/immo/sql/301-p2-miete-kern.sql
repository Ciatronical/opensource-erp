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
DECLARE o jsonb; v jsonb; n integer;
BEGIN
    -- Miete zum Stichtag und Verlauf
    v := immo_rent_at(93101, '2026-12-08');
    PERFORM pg_temp.assert_eq('rent_at Netto', (v ->> 'net_cold_rent')::numeric, 600.00);
    v := immo_rent_at(93102, '2024-03-31');
    PERFORM pg_temp.assert_eq('rent_at vor Erhöhung', (v ->> 'net_cold_rent')::numeric, 500.00);
    v := immo_rent_at(93102, '2024-04-01');
    PERFORM pg_temp.assert_eq('rent_at nach Erhöhung', (v ->> 'net_cold_rent')::numeric, 550.00);
    v := immo_rent_history(93102);
    PERFORM pg_temp.assert_eq('Verlauf Zeilen', jsonb_array_length(v -> 'history'), 2);
    PERFORM pg_temp.assert_eq('Verlauf Kennzeichen Wartefrist', (v -> 'history' -> 1 ->> 'counts_for_558_waiting')::boolean, true);

    -- T1: freie Miete im 20-Prozent-Gebiet, Vergleichsmiete begrenzt (660), Fristen aus dem Zugang
    o := immo_rent_increase_options(93101, '2026-12-08');
    PERFORM pg_temp.assert_eq('T1 Höchstmiete', (o ->> 'max_amount')::numeric, 660.00);
    PERFORM pg_temp.assert_eq('T1 Grund', o ->> 'limit_reason_code', 'comparative');
    PERFORM pg_temp.assert_eq('T1 Kappung', (o ->> 'cap_max')::numeric, 720.00);
    PERFORM pg_temp.assert_eq('T1 Satz', (o ->> 'cap_pct')::numeric, 20::numeric);
    PERFORM pg_temp.assert_eq('T1 wirksam', (o ->> 'earliest_effective_from')::date, DATE '2027-03-01');
    PERFORM pg_temp.assert_eq('T1 Zustimmung', (o ->> 'consent_deadline')::date, DATE '2027-02-28');
    PERFORM pg_temp.assert_eq('T1 Klage', (o ->> 'suit_deadline')::date, DATE '2027-05-31');
    PERFORM pg_temp.assert_eq('T1 Sonderkündigung bis', (o ->> 'special_termination_until')::date, DATE '2027-02-28');
    PERFORM pg_temp.assert_eq('T1 Sonderkündigung Ende', (o ->> 'special_termination_end')::date, DATE '2027-04-30');
    PERFORM pg_temp.assert_eq('T1 Wartefrist erfüllt', (o ->> 'min_effective_from')::date, DATE '2024-06-01');

    -- T2: 15-Prozent-Gebiet, Kappung je Wirksamkeitsdatum (575 sofort, 632,50 bei Zugang ab 01.02.2027)
    o := immo_rent_increase_options(93102, '2026-12-08');
    PERFORM pg_temp.assert_eq('T2 Satz 15', (o ->> 'cap_pct')::numeric, 15::numeric);
    PERFORM pg_temp.assert_eq('T2 sofort', (o ->> 'max_amount')::numeric, 575.00);
    PERFORM pg_temp.assert_eq('T2 Ausgangsmiete', (o ->> 'cap_base_rent')::numeric, 500.00);
    PERFORM pg_temp.assert_eq('T2 besser später Betrag', (o -> 'better_later' ->> 'max_amount')::numeric, 632.50);
    PERFORM pg_temp.assert_eq('T2 besser später Zugang', (o -> 'better_later' ->> 'receipt_from')::date, DATE '2027-02-01');
    PERFORM pg_temp.assert_eq('T2 besser später wirksam', (o -> 'better_later' ->> 'effective_from')::date, DATE '2027-05-01');
    o := immo_rent_increase_options(93102, '2027-02-01');
    PERFORM pg_temp.assert_eq('T2 Zugang Februar', (o ->> 'max_amount')::numeric, 632.50);
    PERFORM pg_temp.assert_eq('T2 Zugang Februar wirksam', (o ->> 'earliest_effective_from')::date, DATE '2027-05-01');
    PERFORM pg_temp.assert_eq('Kappungssatz Einheit Stadt', immo_cap_pct(93022, '2026-12-08'), 15::numeric);
    PERFORM pg_temp.assert_eq('Kappungssatz Einheit Dorf', immo_cap_pct(93021, '2026-12-08'), 20::numeric);

    -- Kappung 20 Prozent auf die Ausgangsmiete vor drei Jahren: 625 ergibt 750, vorhandene Miete 660
    o := immo_rent_increase_options(93103, '2026-12-08');
    PERFORM pg_temp.assert_eq('660 auf 750 Höchstmiete', (o ->> 'max_amount')::numeric, 750.00);
    PERFORM pg_temp.assert_eq('660 auf 750 aktuell', (o ->> 'current_rent')::numeric, 660.00);
    PERFORM pg_temp.assert_eq('660 auf 750 Grund', o ->> 'limit_reason_code', 'cap');

    -- Erhöhungssperre bis 31.12.2025: Zugang vorher möglich, Wirksamkeit erst danach
    o := immo_rent_increase_options(93104, '2025-06-01');
    PERFORM pg_temp.assert_eq('Sperre frühester Zugang', (o ->> 'earliest_receipt')::date, DATE '2025-10-01');
    PERFORM pg_temp.assert_eq('Sperre frühestes Wirksamwerden', (o ->> 'earliest_effective_from')::date, DATE '2026-01-01');
    PERFORM pg_temp.assert_eq('Sperre als Hinweis, nicht hart', (o -> 'blocked' -> 0 ->> 'hard')::boolean, false);
    o := immo_rent_increase_options(93104, '2025-10-15');
    PERFORM pg_temp.assert_eq('Sperre Zugang Oktober', (o ->> 'earliest_effective_from')::date, DATE '2026-01-01');
    o := immo_rent_increase_options(93104, '2026-02-10');
    PERFORM pg_temp.assert_eq('Nach der Sperre', (o ->> 'earliest_effective_from')::date, DATE '2026-05-01');
    o := immo_rent_increase_options(93104, '2025-06-01', DATE '2025-12-01');
    PERFORM pg_temp.assert_eq('Wirksamkeit in der Sperre nicht möglich', (o ->> 'can_request')::boolean, false);

    -- Staffel: aktuelle Miete 725, nächste Stufe 750 zum 01.07.2027, § 558 ausgeschlossen
    v := immo_step_schedule(93105, '2026-12-08');
    PERFORM pg_temp.assert_eq('Staffel nächste Stufe', (v -> 'next_step' ->> 'amount')::numeric, 750.00);
    PERFORM pg_temp.assert_eq('Staffel Termin', (v -> 'next_step' ->> 'valid_from')::date, DATE '2027-07-01');
    PERFORM pg_temp.assert_eq('Staffel aktuelle Miete', (immo_rent_at(93105, '2026-12-08') ->> 'net_cold_rent')::numeric, 725.00);
    o := immo_rent_increase_options(93105, '2026-12-08');
    PERFORM pg_temp.assert_eq('Staffel schließt 558 aus', (o ->> 'can_request')::boolean, false);

    -- Indexmiete Wohnraum (T4): 800 mal 126,5 durch 119,8, wirksam zum übernächsten Monat
    v := immo_index_rent(93301, '2026-12-10');
    PERFORM pg_temp.assert_eq('T4 neue Miete', (v ->> 'new_rent')::numeric, 844.74);
    PERFORM pg_temp.assert_eq('T4 Erhöhung', (v ->> 'increase_amount')::numeric, 44.74);
    PERFORM pg_temp.assert_eq('T4 wirksam', (v ->> 'effective_from')::date, DATE '2027-02-01');
    -- Gewerbe mit Staffel nicht, aber Index (T5): Schwelle fünf Prozent, 100 Prozent Weitergabe
    v := immo_index_rent(93302, '2026-12-10');
    PERFORM pg_temp.assert_eq('T5 neue Miete', (v ->> 'new_rent')::numeric, 2535.07);
    PERFORM pg_temp.assert_eq('T5 wirksam', (v ->> 'effective_from')::date, DATE '2027-01-01');
    PERFORM pg_temp.assert_eq('T5 Prüfhinweis', (v ->> 'requires_legal_review')::boolean, true);
    -- fehlender Indexmonat: NULL, kein Schätzwert
    PERFORM pg_temp.assert_eq('Indexmonat fehlt', immo_index_value('vpi_de_2020', DATE '2026-12-01'), NULL::numeric);
    PERFORM pg_temp.assert_eq('Indexmonat vorhanden', immo_index_value('vpi_de_2020', DATE '2024-07-15'), 119.800::numeric);
    v := immo_index_rent(93301, '2026-12-10', DATE '2026-12-01');
    PERFORM pg_temp.assert_eq('Index ohne Wert: neue Miete NULL', v ->> 'new_rent', NULL::text);
    -- Indexwert speichern, danach vorhanden (idempotent)
    PERFORM immo_index_value_save('{"series_code": "vpi_de_2020", "ref_month": "2026-12-15", "value": 127.1}');
    PERFORM immo_index_value_save('{"series_code": "vpi_de_2020", "ref_month": "2026-12-01", "value": 127.1}');
    PERFORM pg_temp.assert_eq('Indexwert gespeichert', immo_index_value('vpi_de_2020', DATE '2026-12-01'), 127.100::numeric);
    SELECT count(*) INTO n FROM index_values_immo WHERE series_code = 'vpi_de_2020' AND ref_month = DATE '2026-12-01';
    PERFORM pg_temp.assert_eq('Indexwert einmalig', n, 1);
    PERFORM pg_temp.expect_fail($q$SELECT immo_index_value_save('{"series_code": "vpi_de_2020", "ref_month": "2026-12-01", "value": 0}')$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_index_value_save('{"series_code": "nope", "ref_month": "2026-12-01", "value": 1}')$q$, 'IMMO_INDEX_SERIES_UNKNOWN');
    -- Fristen aus dem Zugang und Vergleichswohnungen
    v := immo_rent_increase_dates(DATE '2026-12-08', 'sec_558', 'DE');
    PERFORM pg_temp.assert_eq('Fristen wirksam', (v ->> 'effective_from')::date, DATE '2027-03-01');
    RAISE NOTICE 'OK 301 Miete, Kappung, Sperre, Staffel, Index';
END $$;
ROLLBACK;
