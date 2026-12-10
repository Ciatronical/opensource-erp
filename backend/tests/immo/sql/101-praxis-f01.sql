-- 101-praxis-f01.sql: Praxis-Regressionstest F01 (frei erfundene Beispieldaten, angelehnt an typische Verwaltungsfälle)
\set VERBOSITY terse
BEGIN;
INSERT INTO parties_immo (id,party_type_code) VALUES (91001,'natural_person'),(91002,'natural_person'),(91003,'authority'),(91004,'company');
INSERT INTO party_names_immo (party_id,name_kind_code,name,valid_from) VALUES (91001,'legal','Max Mustermann','2020-01-01'),(91002,'legal','Uwe Meier','2000-01-01'),(91003,'legal','Gemeinde Musterdorf','2000-01-01'),(91004,'legal','Bank X','2000-01-01');
INSERT INTO owners_immo (id,party_id,short_name,valid_from) VALUES (91001,91001,'Musterverwaltung Max Mustermann','2000-01-01');
-- Kunden und Bankkonto des Tests (nur innerhalb der Transaktion)
INSERT INTO customer (id,name,taxzone_id,currency_id) SELECT x,'Testkunde '||x,(SELECT min(id) FROM tax_zones),(SELECT min(id) FROM currencies) FROM unnest(ARRAY[940001,940002,940003,940004]) x;
INSERT INTO bank_accounts (id,chart_id,sortkey) VALUES (940010,(SELECT min(id) FROM chart),940010);
\echo '#F01-a Parteien, Eigentuemer, Namenshistorie'
INSERT INTO parties_immo (id,party_type_code,country) VALUES (90001,'natural_person','DE');
INSERT INTO party_names_immo (party_id,name_kind_code,name,last_name,first_name,valid_from,valid_to) VALUES
 (90001,'legal','Max Altmann','Altmann','Max','2000-01-01','2019-12-31'),(90001,'legal','Max Mustermann','Mustermann','Max','2020-01-01',NULL);
INSERT INTO parties_immo (id,party_type_code,customer_id) VALUES (90002,'company',940001),(90003,'natural_person',940002),(90004,'person_group',940003),(90005,'person_group',940004);
INSERT INTO owners_immo (id,party_id,code,short_name,management_type_code,valid_from) VALUES (90001,90001,'MI','Musterverwaltung Max Mustermann','own','2000-01-01');
INSERT INTO party_bank_accounts_immo (party_id,iban,purpose_code,valid_from) VALUES (90001,'TESTKONTO-1','rent_collection','2020-01-01');
\echo '#F01-b Grundstueck, Flurstuecke, Haus'
INSERT INTO plots_immo (id,code,name,street,zipcode,city,valid_from) VALUES (90001,'B23','Musterstr. 1','Musterstr. 1','10115','Musterstadt','2000-01-01');
INSERT INTO plot_tenures_immo (plot_id,tenure_type_code,owner_id,valid_from) VALUES (90001,'owned',90001,'2000-01-01');
INSERT INTO parcels_immo (plot_id,flur,parcel_no,area_m2,valid_from) VALUES (90001,'3','1016',2131,'2000-01-01'),(90001,'3','1026',35,'2000-01-01'),(90001,'3','1027',111,'2000-01-01');
INSERT INTO buildings_immo (id,code,name,building_type_code,year_built,valid_from) VALUES (90001,'B23','Haus Musterstr. 1','mixed_use',1889,'2000-01-01');
INSERT INTO plot_buildings_immo (plot_id,building_id,is_main,valid_from) VALUES (90001,90001,true,'2000-01-01');
INSERT INTO billing_groups_immo (id,code,name,billing_group_type_code,owner_id,valid_from) VALUES (90001,'B23-BK','Abrechnungskreis Musterstr. 1','building',90001,'2000-01-01');
INSERT INTO billing_group_members_immo (billing_group_id,building_id,valid_from) VALUES (90001,90001,'2000-01-01');
\echo '#F01-c Einheiten'
INSERT INTO units_immo (id,building_id,unit_no,name,unit_type_code,valid_from) VALUES
 (90011,90001,'EG','Gaststätte Zum Beispiel','restaurant','2000-01-01'),
 (90012,90001,'EG-S','Saal','hall','2000-01-01'),
 (90013,90001,'1N','Wohnung 1. OG Nord','apartment','2000-01-01'),
 (90014,90001,'1S','Wohnung 1. OG Süd','apartment','2000-01-01'),
 (90015,90001,'DG','Wohnung 2. Stock Mitte','apartment','2000-01-01'),
 (90016,90001,'W','Werkstatt (Eigennutzung)','workshop','2000-01-01');
INSERT INTO unit_metrics_immo (metric_type_code,unit_id,value,measure_unit_code,source_code,valid_from,valid_to) VALUES
 ('living_area_contract',90011,287.40,'m2','contract','2015-01-01','2018-04-17'),('living_area_contract',90011,618.85,'m2','contract','2018-04-18',NULL),
 ('billing_area',90011,223,'m2','manual','2024-01-01',NULL),('billing_area',90013,49,'m2','manual','2024-01-01',NULL),
 ('billing_area',90014,66,'m2','manual','2024-01-01',NULL),('billing_area',90015,120,'m2','manual','2024-01-01',NULL),
 ('persons',90013,1,'person','manual','2024-01-01',NULL),('persons',90014,2,'person','manual','2024-01-01',NULL),('persons',90015,4,'person','manual','2024-01-01',NULL);
INSERT INTO occupancies_immo (unit_id,occupancy_status_code,valid_from) VALUES (90016,'owner_use','2000-01-01');
\echo '#F01-d Vertraege: Gaststaette Gewerbe USt-Option, Staffel, Historie'
INSERT INTO contracts_immo (id,contract_type_code,contract_no,owner_id,status_code,vat_option,signed_on,valid_from) VALUES (90021,'lease_commercial','GAST-2018',90001,'ended',true,'2018-08-01','2018-08-01');
UPDATE contracts_immo SET valid_to='2026-12-31' WHERE id=90021;
INSERT INTO contract_parties_immo (contract_id,party_id,role_type_code,is_primary,valid_from) VALUES (90021,90002,'tenant',true,'2018-08-01'),(90021,90001,'landlord',true,'2018-08-01');
INSERT INTO contract_objects_immo (id,contract_id,unit_id,object_role_code,valid_from) VALUES (90031,90021,90011,'main','2018-08-01'),(90032,90021,90012,'included_ancillary','2018-08-01');
INSERT INTO contract_items_immo (contract_id,item_type_code,amount,amount_is_gross,tax_rate,change_reason_code,valid_from,valid_to) VALUES
 (90021,'net_cold_rent',1300,false,19,'contract','2018-08-01','2024-12-31'),
 (90021,'net_cold_rent',1484.50,false,19,'agreement','2025-01-01',NULL),
 (90021,'prepayment_operating',680,false,19,'contract','2018-08-01','2023-12-31'),
 (90021,'prepayment_operating',1100,false,19,'sec_560','2024-01-01','2025-01-31'),
 (90021,'prepayment_operating',1182.75,false,19,'sec_560','2025-02-01','2026-01-31'),
 (90021,'prepayment_operating',1190,false,19,'sec_560','2026-02-01','2026-12-31');
\echo '#F01-e Mieter Wohnung Kautionen'
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (90022,'lease_residential',90001,'active','2017-11-01');
INSERT INTO contract_parties_immo (contract_id,party_id,role_type_code,is_primary,is_joint_liable,valid_from) VALUES (90022,90004,'tenant',true,true,'2017-11-01');
INSERT INTO contract_objects_immo (contract_id,unit_id,object_role_code,valid_from) VALUES (90022,90014,'main','2017-11-01');
INSERT INTO contract_items_immo (contract_id,item_type_code,amount,change_reason_code,valid_from,valid_to) VALUES
 (90022,'net_cold_rent',397.86,'contract','2017-11-01','2023-03-31'),(90022,'net_cold_rent',524.51,'agreement','2023-04-01',NULL),
 (90022,'prepayment_operating',325,'sec_560','2023-04-01','2026-01-31'),(90022,'prepayment_operating',380,'sec_560','2026-02-01',NULL),
 (90022,'internet_flat',30,'agreement','2023-04-01',NULL);
INSERT INTO deposits_immo (contract_id,deposit_kind_code,amount_agreed,valid_from) VALUES (90022,'cash',1255.20,'2017-11-01');
\echo '#F01-f Strom Hauptzaehler + 3 Zwischenzaehler + virtueller Rest Gaststaette'
INSERT INTO meter_points_immo (id,code,name,medium_code,meter_class_code,point_kind_code,measure_mode_code,unit_code,building_id,unit_id,supply_party_code,valid_from) VALUES
 (90041,'B23-E-H','Strom Hauptzähler','electricity','electricity_main','physical','cumulative','kwh',90001,NULL,'landlord','2000-01-01'),
 (90042,'B23-E-1S','Strom Zwischenzähler 1.OG Süd','electricity','electricity_unit','physical','cumulative','kwh',NULL,90014,'landlord','2000-01-01'),
 (90043,'B23-E-1N','Strom Zwischenzähler 1.OG Nord','electricity','electricity_unit','physical','cumulative','kwh',NULL,90013,'landlord','2000-01-01'),
 (90044,'B23-E-DG','Strom Zwischenzähler DG','electricity','electricity_unit','physical','cumulative','kwh',NULL,90015,'landlord','2000-01-01'),
 (90045,'B23-E-REST','Strom Rest (Gaststätte)','electricity','electricity_unit','virtual','manual_total','kwh',90001,NULL,'landlord','2000-01-01');
INSERT INTO meter_terms_immo (parent_point_id,child_point_id,coefficient,valid_from) VALUES (90045,90041,1,'2000-01-01'),(90045,90042,-1,'2000-01-01'),(90045,90043,-1,'2000-01-01'),(90045,90044,-1,'2000-01-01');
INSERT INTO meter_assignments_immo (meter_point_id,target_code,unit_id,cost_type_code,price_mode_code,valid_from) VALUES
 (90042,'unit',90014,'electricity_resale','invoice_average','2000-01-01'),(90043,'unit',90013,'electricity_resale','invoice_average','2000-01-01'),
 (90044,'unit',90015,'electricity_resale','invoice_average','2000-01-01'),(90045,'unit',90011,'electricity_resale','invoice_average','2000-01-01');
INSERT INTO meter_devices_immo (id,meter_point_id,meter_type_code,serial_no,valid_from) VALUES (90051,90042,'elec_electronic','unbekannt','2019-01-01');
INSERT INTO meter_registers_immo (device_id,register_type_code,unit_code,valid_from) VALUES (90051,'total','kwh','2019-01-01');
\echo '#F01-g Hochrechnung 42 Tage auf 365 Tage'
INSERT INTO meter_readings_immo (meter_point_id,device_id,reading_date,value,reading_kind_code,source_code) VALUES
 (90042,90051,'2025-10-15',75208,'read','manual'),(90042,90051,'2025-11-27',75653,'read','manual');
INSERT INTO meter_readings_immo (meter_point_id,reading_date,period_from,value,reading_kind_code,source_code,is_estimated) VALUES
 (90042,'2024-12-31','2024-01-01',3867.26,'period_total','manual',true);
\echo '#F01-h Kosten 2024'
INSERT INTO cost_items_immo (id,cost_type_code,building_id,title,period_from,period_to,amount_gross,status_code,source_code) VALUES
 (90061,'property_tax',90001,'Grundsteuer 2024','2024-01-01','2024-12-31',1898.28,'confirmed','manual'),
 (90062,'water_supply',90001,'Wasserversorger Trinkwasser','2024-01-01','2024-12-31',570.93,'confirmed','manual'),
 (90063,'sewage',90001,'Wasserversorger Schmutzwasser','2024-01-01','2024-12-31',1109.86,'confirmed','manual'),
 (90064,'heating_fuel',90001,'Gas Anbieter A','2024-01-01','2024-12-31',10087.99,'confirmed','manual'),
 (90065,'electricity_resale',90001,'Strom Anbieter B','2024-01-01','2024-12-31',9451.00,'confirmed','manual'),
 (90066,'waste',90001,'Müll Entsorger','2024-01-01','2024-12-31',368.98,'confirmed','manual'),
 (90067,'antenna',90001,'Satellit','2024-01-01','2024-12-31',480,'confirmed','manual'),
 (90068,'settlement_service_fee',90001,'Abrechnungsleistung','2024-01-01','2024-12-31',300,'confirmed','manual');
\echo '#F01-i CO2 am Gas'
UPDATE cost_items_immo SET co2_cost_gross=792.09 WHERE id=90064;
\echo '#F01-j Regeln: 27 % Vorwegabzug Werkstatt + Rest nach Flaeche'
INSERT INTO alloc_rules_immo (id,billing_group_id,cost_type_code,name,time_basis_code,vacancy_mode_code,valid_from) VALUES (90071,90001,'property_tax','Grundsteuer','months','landlord_bears','2024-01-01');
INSERT INTO alloc_rule_parts_immo (id,rule_id,sort,part_role_code,share_kind_code,share_value,key_type_code,direct_unit_id) VALUES (90081,90071,1,'pre_deduction','pct_of_original',27,'direct',90016);
INSERT INTO alloc_rule_parts_immo (id,rule_id,sort,part_role_code,share_kind_code,key_type_code,metric_type_code,time_weighted) VALUES (90082,90071,2,'general','remainder','metric','billing_area',true);
\echo '#F01-k Müll nach Personen ohne Gaststaette; Sat 120 je teilnehmende Einheit'
INSERT INTO alloc_rules_immo (id,billing_group_id,cost_type_code,name,time_basis_code,valid_from) VALUES (90072,90001,'waste','Müll Personen','months','2024-01-01'),(90073,90001,'antenna','Sat je Einheit','months','2024-01-01');
INSERT INTO alloc_rule_parts_immo (id,rule_id,sort,part_role_code,share_kind_code,key_type_code,metric_type_code) VALUES (90083,90072,1,'general','remainder','metric','persons');
INSERT INTO alloc_rule_part_scopes_immo (part_id,unit_id,is_included,reason,valid_from) VALUES (90083,90011,false,'Gaststätte hat keinen Müllanteil','2024-01-01');
INSERT INTO alloc_rule_parts_immo (id,rule_id,sort,part_role_code,share_kind_code,key_type_code,flat_amount) VALUES (90084,90073,1,'general','remainder','flat_per_unit',120);
\echo '#F01-l Strom: Verteilung nach Anteil Zwischenzaehler, Gaststaette = Rest'
INSERT INTO alloc_rules_immo (id,billing_group_id,cost_type_code,name,time_basis_code,valid_from) VALUES (90074,90001,'electricity_resale','Strom nach Zählern','days','2024-01-01');
INSERT INTO alloc_rule_parts_immo (id,rule_id,sort,part_role_code,share_kind_code,key_type_code,meter_class_code,missing_meter_policy_code) VALUES (90085,90074,1,'general','remainder','consumption','electricity_unit','residual_to_unmetered');
\echo '#F01-m Abrechnung Kopf + Handkorrektur Gas +-1000'
INSERT INTO settlements_immo (id,billing_group_id,settlement_kind_code,owner_id,period_from,period_to,version_no,status_code,scenario) VALUES (90091,90001,'operating_costs',90001,'2024-01-01','2024-12-31',1,'draft','Nachbau Tabelle 2024');
INSERT INTO settlement_tenants_immo (id,settlement_id,unit_id,contract_id,party_id,use_from,use_to) VALUES (90101,90091,90011,90021,90002,'2024-01-01','2024-12-31'),(90102,90091,90013,NULL,90003,'2024-01-01','2024-12-31');
INSERT INTO settlement_adjustments_immo (settlement_id,adjustment_kind_code,cost_type_code,unit_id,contract_id,amount,pair_key,reason) VALUES
 (90091,'transfer','heating_fuel',90011,90021,1000,'GAS-2024-1','Handkorrektur laut Tabelle des Vermieters'),
 (90091,'transfer','heating_fuel',90013,NULL,-1000,'GAS-2024-1','Handkorrektur laut Tabelle des Vermieters');
INSERT INTO settlement_lines_immo (settlement_id,settlement_tenant_id,cost_type_code,unit_id,line_kind_code,key_type_code,key_value,key_total,time_share,basis_amount,amount,explanation) VALUES
 (90091,90101,'property_tax',90011,'cost_share','metric',223,458,1,1385.7444,674.86,'27 % Werkstatt vorab');
INSERT INTO settlement_prepayments_immo (settlement_tenant_id,period_from,period_to,amount_actual,amount_used) VALUES (90101,'2024-01-01','2024-12-31',13200,13200);
DO $$ BEGIN RAISE NOTICE 'OK 101-praxis-f01'; END $$;
ROLLBACK;
