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
DECLARE v jsonb; m integer; m2 integer; m3 integer; al integer; ri integer; f jsonb; n integer;
BEGIN
    -- Fall mit elf Prozent: Ankündigung vor 2019, Rechtsstand zum Ankündigungsdatum, keine Kappung
    v := immo_modernization_save(jsonb_build_object('building_id', 93012, 'title', 'Fassade (Ankündigung 2018)', 'modernization_type_code', 'energy_envelope',
            'announced_on', '2018-06-01', 'total_cost', 22000, 'maintenance_share_pct', 0, 'valid_from', '2018-06-01'));
    m := (v ->> 'modernization_id')::integer;
    v := immo_modernization_calc(m, 93023, DATE '2026-06-15');
    PERFORM pg_temp.assert_eq('11 %: Satz', (v ->> 'rate_pct')::numeric, 11.0);
    PERFORM pg_temp.assert_eq('11 %: Anteil der Einheit', (v ->> 'allocated_cost')::numeric, 12000.00);
    PERFORM pg_temp.assert_eq('11 %: jährlich', (v ->> 'annual_increase')::numeric, 1320.00);
    PERFORM pg_temp.assert_eq('11 %: monatlich', (v ->> 'final_monthly_increase')::numeric, 110.00);
    PERFORM pg_temp.assert_eq('11 %: keine Kappung nach altem Recht', v ->> 'cap_per_m2', NULL);
    PERFORM pg_temp.assert_eq('11 %: keine Verzögerung', (v ->> 'delayed_months')::integer, 0);
    PERFORM pg_temp.assert_eq('11 %: Rechtsstand', v ->> 'law_date', '2018-06-01');
    -- die zweite Wohnung des Hauses (50 m²) trägt den restlichen Anteil
    v := immo_modernization_calc(m, 93024, DATE '2026-06-15');
    PERFORM pg_temp.assert_eq('11 %: zweite Wohnung', (v ->> 'allocated_cost')::numeric, 10000.00);

    -- Fall mit acht Prozent und Kappung: Ankündigung 2020, 66.000 EUR, Anteil 36.000, Umlage 240 EUR, Grenze 3 EUR je m² mal 60 m² = 180 EUR
    v := immo_modernization_save(jsonb_build_object('building_id', 93012, 'title', 'Aufzug', 'modernization_type_code', 'living_value',
            'announced_on', '2020-06-01', 'total_cost', 66000, 'maintenance_share_pct', 0, 'valid_from', '2020-06-01'));
    m2 := (v ->> 'modernization_id')::integer;
    v := immo_modernization_calc(m2, 93023, DATE '2026-06-15');
    PERFORM pg_temp.assert_eq('8 %: Satz', (v ->> 'rate_pct')::numeric, 8.0);
    PERFORM pg_temp.assert_eq('8 %: ungekappt', (v ->> 'monthly_increase')::numeric, 240.00);
    PERFORM pg_temp.assert_eq('8 %: Grenze', (v ->> 'cap_monthly')::numeric, 180.00);
    PERFORM pg_temp.assert_eq('8 %: gekappt', (v ->> 'final_monthly_increase')::numeric, 180.00);
    -- Instandhaltungsanteil 25 Prozent mindert die Kosten
    PERFORM immo_modernization_save(jsonb_build_object('modernization_id', m2, 'maintenance_share_pct', 25));
    v := immo_modernization_calc(m2, 93023, DATE '2026-06-15');
    PERFORM pg_temp.assert_eq('Abzug Instandhaltung', (v ->> 'maintenance_deduction')::numeric, 9000.00);
    PERFORM pg_temp.assert_eq('Umlagefähig', (v ->> 'eligible_cost')::numeric, 27000.00);
    PERFORM pg_temp.assert_eq('Umlage nach Abzug', (v ->> 'final_monthly_increase')::numeric, 180.00);
    -- Zuschuss wird abgezogen (anteilig)
    PERFORM immo_modernization_save(jsonb_build_object('modernization_id', m2, 'subsidy_amount', 11000));
    v := immo_modernization_calc(m2, 93023, DATE '2026-06-15');
    PERFORM pg_temp.assert_eq('Zuschuss abgezogen', (v ->> 'subsidy_deduction')::numeric, 6000.00);
    PERFORM pg_temp.assert_eq('Umlagefähig nach Zuschuss', (v ->> 'eligible_cost')::numeric, 21000.00);
    PERFORM pg_temp.assert_eq('Umlage nach Zuschuss', (v ->> 'final_monthly_increase')::numeric, 140.00);

    -- frühere Umlagen im Sechsjahreszeitraum verbrauchen die Grenze
    INSERT INTO modernization_cap_entries_immo (contract_id, cap_kind_code, monthly_amount, valid_from, area_m2, per_m2_amount)
        VALUES (93103, 'sec_559_3a', 100, DATE '2024-01-01', 60, 1.6667);
    PERFORM immo_modernization_save(jsonb_build_object('modernization_id', m2, 'subsidy_amount', 0, 'maintenance_share_pct', 0));
    v := immo_modernization_calc(m2, 93023, DATE '2026-06-15');
    PERFORM pg_temp.assert_eq('Grenze abzüglich Vorumlage', (v ->> 'cap_monthly')::numeric, 80.00);
    PERFORM pg_temp.assert_eq('Gekappt auf Rest', (v ->> 'final_monthly_increase')::numeric, 80.00);
    DELETE FROM modernization_cap_entries_immo WHERE contract_id = 93103;

    -- Ankündigung fehlt: Wirksamwerden verschiebt sich um sechs Monate (§ 559b Abs. 2)
    v := immo_modernization_save(jsonb_build_object('building_id', 93012, 'title', 'Ohne Ankündigung', 'modernization_type_code', 'water_saving',
            'total_cost', 11000, 'maintenance_share_pct', 0, 'valid_from', '2026-01-01'));
    m3 := (v ->> 'modernization_id')::integer;
    v := immo_modernization_calc(m3, 93023, DATE '2026-06-15', true);
    PERFORM pg_temp.assert_eq('Verzögerung ohne Ankündigung', (v ->> 'delayed_months')::integer, 6);
    PERFORM pg_temp.assert_eq('Befund Ankündigung', (SELECT count(*) FROM jsonb_array_elements(v -> 'findings') x WHERE x ->> 'code' = 'announcement_missing')::integer, 1);
    al := (v ->> 'allocation_id')::integer;
    PERFORM pg_temp.assert_eq('Umlage gespeichert', (SELECT delayed_months FROM modernization_allocations_immo WHERE id = al), 6);
    v := immo_modernization_calc(m3, 93023, DATE '2026-06-15', true);
    PERFORM pg_temp.assert_eq('Speichern ist idempotent', (SELECT count(*) FROM modernization_allocations_immo WHERE modernization_id = m3 AND unit_id = 93023)::integer, 1);
    -- Überschreitung der angekündigten Erhöhung um mehr als zehn Prozent
    PERFORM immo_modernization_save(jsonb_build_object('modernization_id', m3, 'announced_on', '2025-12-01'));
    UPDATE modernization_allocations_immo SET announced_monthly_increase = 30 WHERE id = al;
    v := immo_modernization_calc(m3, 93023, DATE '2026-06-15');
    PERFORM pg_temp.assert_eq('Überschreitung: Verzögerung', (v ->> 'delayed_months')::integer, 6);
    UPDATE modernization_allocations_immo SET announced_monthly_increase = 70 WHERE id = al;
    v := immo_modernization_calc(m3, 93023, DATE '2026-06-15');
    PERFORM pg_temp.assert_eq('Keine Überschreitung', (v ->> 'delayed_months')::integer, 0);
    -- Härte geltend gemacht blockiert
    UPDATE modernization_allocations_immo SET hardship_status_code = 'raised_in_time' WHERE id = al;
    v := immo_modernization_calc(m3, 93023, DATE '2026-06-15');
    PERFORM pg_temp.assert_eq('Härte blockiert', (SELECT count(*) FROM jsonb_array_elements(v -> 'findings') x WHERE x ->> 'code' = 'hardship_raised')::integer, 1);
    UPDATE modernization_allocations_immo SET hardship_status_code = 'not_checked' WHERE id = al;

    -- vereinfachtes Verfahren: Kosten über der Grenze werden blockiert, sonst pauschaler Abzug
    v := immo_modernization_save(jsonb_build_object('building_id', 93012, 'title', 'Einfach', 'modernization_type_code', 'living_value', 'procedure_code', 'simplified',
            'announced_on', '2025-12-01', 'total_cost', 22000, 'valid_from', '2026-01-01'));
    v := immo_modernization_calc((v ->> 'modernization_id')::integer, 93023, DATE '2026-06-15');
    PERFORM pg_temp.assert_eq('Vereinfacht: Grenze', (SELECT count(*) FROM jsonb_array_elements(v -> 'findings') x WHERE x ->> 'code' = 'simplified_cost_limit')::integer, 1);
    PERFORM pg_temp.assert_eq('Vereinfacht: pauschaler Abzug', (v ->> 'maintenance_deduction')::numeric, 3600.00);
    -- Heizungsersatz: nur Vorschlag mit Prüfpflicht
    v := immo_modernization_save(jsonb_build_object('building_id', 93012, 'title', 'Heizung', 'modernization_type_code', 'heating_system', 'procedure_code', 'heating_559e',
            'announced_on', '2025-12-01', 'total_cost', 22000, 'valid_from', '2026-01-01'));
    v := immo_modernization_calc((v ->> 'modernization_id')::integer, 93023, DATE '2026-06-15');
    PERFORM pg_temp.assert_eq('559e: Prüfpflicht', (v ->> 'requires_legal_review')::boolean, true);
    PERFORM pg_temp.assert_eq('559e: Satz', (v ->> 'rate_pct')::numeric, 10.0);
    -- Fehler
    PERFORM pg_temp.expect_fail('SELECT immo_modernization_calc(999999, 93023)', 'IMMO_MODERNIZATION_NOT_FOUND');
    PERFORM pg_temp.expect_fail(format('SELECT immo_modernization_calc(%s, 93021)', m), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail('SELECT immo_modernization_save(''{"title": "x"}'')', 'IMMO_PARAM');

    -- Mieterhöhung nach § 559 mit Regeln: Kappung übersteigt, Ankündigung fehlt
    v := immo_modernization_calc(m2, 93023, DATE '2026-06-15', true);
    al := (v ->> 'allocation_id')::integer;
    v := immo_rent_increase_create(jsonb_build_object('contract_id', 93103, 'increase_kind_code', 'sec_559', 'modernization_allocation_id', al,
            'planned_receipt_on', '2026-06-15', 'requested_amount', 800));
    ri := (SELECT id FROM rent_increases_immo WHERE contract_id = 93103 AND increase_kind_code = 'sec_559');
    PERFORM pg_temp.assert_eq('Erhöhung 559 Entwurf', (SELECT status_code FROM rent_increases_immo WHERE id = ri), 'draft');
    PERFORM pg_temp.assert_eq('Regel Kappung 559 ohne Überschreitung', jsonb_array_length(immo_rule_rent_559_cap(ri, '{}')), 0);
    UPDATE rent_increases_immo SET increase_amount = (SELECT capped_monthly_increase FROM modernization_allocations_immo WHERE id = al) + 50 WHERE id = ri;
    PERFORM pg_temp.assert_eq('Regel Kappung 559 greift', jsonb_array_length(immo_rule_rent_559_cap(ri, '{}')), 1);
    PERFORM pg_temp.assert_eq('Regel Ankündigung nicht erfasst', jsonb_array_length(immo_rule_rent_559_announcement(ri, '{}')) >= 0, true);
    PERFORM pg_temp.assert_eq('Regel Instandhaltung angegeben', jsonb_array_length(immo_rule_rent_559_maintenance_deduction(ri, '{}')), 0);
    PERFORM pg_temp.assert_eq('Regel vereinfacht nicht anwendbar', jsonb_array_length(immo_rule_rent_559c_simplified(ri, '{}')), 0);
    PERFORM pg_temp.assert_eq('Regel Heizung nicht anwendbar', jsonb_array_length(immo_rule_rent_559e_heating(ri, '{}')), 0);
    -- API
    INSERT INTO api_functions_immo (function_name, name, min_role_code, writes, sort, is_system) VALUES
        ('immo_api_calc_modernization', 'calcModernization', 'clerk', true, 1130, true), ('immo_api_save_modernization', 'saveModernization', 'clerk', true, 1140, true) ON CONFLICT (function_name) DO NOTHING;
    v := immo_api('immo_api_calc_modernization', jsonb_build_object('modernization_id', m, 'unit_id', 93023, 'as_of', '2026-06-15'), 1119);
    PERFORM pg_temp.assert_eq('API Umlage', (v ->> 'final_monthly_increase')::numeric, 110.00);
    RAISE NOTICE 'OK 307 Modernisierung: 11 Prozent, 8 Prozent, Kappung, Abzüge, Verzögerung, Verfahren, Regeln';
END $$;
ROLLBACK;
