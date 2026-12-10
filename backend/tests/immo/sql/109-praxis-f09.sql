-- 109-praxis-f09.sql: Praxis-Regressionstest F09 (frei erfundene Beispieldaten, angelehnt an typische Verwaltungsfälle)
\set VERBOSITY terse
BEGIN;
INSERT INTO parties_immo (id,party_type_code) VALUES (91001,'natural_person'),(91002,'natural_person'),(91003,'authority'),(91004,'company');
INSERT INTO party_names_immo (party_id,name_kind_code,name,valid_from) VALUES (91001,'legal','Max Mustermann','2020-01-01'),(91002,'legal','Uwe Meier','2000-01-01'),(91003,'legal','Gemeinde Musterdorf','2000-01-01'),(91004,'legal','Bank X','2000-01-01');
INSERT INTO owners_immo (id,party_id,short_name,valid_from) VALUES (91001,91001,'Musterverwaltung Max Mustermann','2000-01-01');
-- Kunden und Bankkonto des Tests (nur innerhalb der Transaktion)
INSERT INTO customer (id,name,taxzone_id,currency_id) SELECT x,'Testkunde '||x,(SELECT min(id) FROM tax_zones),(SELECT min(id) FROM currencies) FROM unnest(ARRAY[940001,940002,940003,940004]) x;
INSERT INTO bank_accounts (id,chart_id,sortkey) VALUES (940010,(SELECT min(id) FROM chart),940010);
\echo '#F09 Energieausweis + Nutzungsaenderung'
INSERT INTO buildings_immo (id,name,building_type_code,year_built,valid_from) VALUES (91801,'B23','mixed_use',1889,'2000-01-01');
INSERT INTO documents_immo (id,document_type_code,title,stored_path,format_code,file_hash) VALUES (91802,'energy_certificate','EA','e.pdf','pdf','x');
INSERT INTO energy_certificates_immo (id,building_id,scope_code,scale_code,kind_code,reason_code,registry_no,issuer_name,building_year,heater_year,net_floor_area_an,living_area,units_count,final_energy_kwh_m2,pe_kwh_m2,co2_kg_m2,efficiency_class_code,document_id,source_code,valid_from,valid_to) VALUES (91803,91801,'residential_part','GEG_2020','consumption','rental','DIBT-123','Aussteller',1889,2012,403.20,403.20,3,120,150,30,'E',91802,'document','2021-05-01','2031-04-30');
INSERT INTO energy_certificate_periods_immo (energy_certificate_id,energy_source_code,period_from,period_to,consumption_kwh) VALUES (91803,'natural_gas','2019-01-01','2019-12-31',94000),(91803,'natural_gas','2020-01-01','2020-12-31',95000);
INSERT INTO energy_certificate_recommendations_immo (energy_certificate_id,sort,component,measure) VALUES (91803,1,'Dach','Dämmung');
INSERT INTO deadlines_immo (entity_type,entity_id,deadline_type_code,title,due_on) VALUES ('energy_certificate',91803,'energy_cert_expiry','Energieausweis läuft ab','2031-04-30');
\echo '#F09-b Wohnflaeche des Energieausweises (Gebaeude-Teil) vs Einheit'
\echo '#F10 Nutzungsaenderung'
INSERT INTO units_immo (id,building_id,name,unit_type_code,valid_from) VALUES (91811,91801,'Saal','hall','2000-01-01');
INSERT INTO building_permits_immo (id,building_id,unit_id,permit_type_code,status_code,file_no,subject,applied_on,from_usage_class_code,to_usage_class_code,parking_required,parking_provided,parking_ransom_amount,valid_from) VALUES (91812,91801,91811,'use_change','granted','BA-1','Nutzungsänderung Saal in Wohnung','2025-03-01','commercial','residential',2,1,3000,'2025-03-01');
INSERT INTO document_links_immo (document_id,entity_type,entity_id,role_code) VALUES (91802,'building_permit',91812,'evidence');
\echo '#F10-b Einheit aendert Typ/Nutzung: unit_type ist nicht zeitlich -> wie wird Saal ab Datum Wohnung?'
UPDATE units_immo SET valid_to='2025-12-31' WHERE id=91811;
INSERT INTO units_immo (id,building_id,parent_unit_id,name,unit_type_code,valid_from) VALUES (91813,91801,91811,'Wohnung ex Saal','apartment','2026-01-01');
INSERT INTO structure_changes_immo (change_type_code,effective_date,building_id,payload) VALUES ('occupancy_change','2026-01-01',91801,'{"unit":91811}');
DO $$ BEGIN RAISE NOTICE 'OK 109-praxis-f09'; END $$;
ROLLBACK;
