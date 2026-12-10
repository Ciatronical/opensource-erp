-- 103-praxis-f03.sql: Praxis-Regressionstest F03 (frei erfundene Beispieldaten, angelehnt an typische Verwaltungsfälle)
\set VERBOSITY terse
BEGIN;
INSERT INTO parties_immo (id,party_type_code) VALUES (91001,'natural_person'),(91002,'natural_person'),(91003,'authority'),(91004,'company');
INSERT INTO party_names_immo (party_id,name_kind_code,name,valid_from) VALUES (91001,'legal','Max Mustermann','2020-01-01'),(91002,'legal','Uwe Meier','2000-01-01'),(91003,'legal','Gemeinde Musterdorf','2000-01-01'),(91004,'legal','Bank X','2000-01-01');
INSERT INTO owners_immo (id,party_id,short_name,valid_from) VALUES (91001,91001,'Musterverwaltung Max Mustermann','2000-01-01');
-- Kunden und Bankkonto des Tests (nur innerhalb der Transaktion)
INSERT INTO customer (id,name,taxzone_id,currency_id) SELECT x,'Testkunde '||x,(SELECT min(id) FROM tax_zones),(SELECT min(id) FROM currencies) FROM unnest(ARRAY[940001,940002,940003,940004]) x;
INSERT INTO bank_accounts (id,chart_id,sortkey) VALUES (940010,(SELECT min(id) FROM chart),940010);
\echo '#F03 Beispielort Schuppen: Berger im Mietvertrag, Ost als eigener Pachtvertrag'
INSERT INTO parties_immo (id,party_type_code) VALUES (91101,'person_group'),(91102,'person_group');
INSERT INTO plots_immo (id,code,name,valid_from) VALUES (91111,'GZ34A','Dorfweg 5','2000-01-01');
INSERT INTO buildings_immo (id,name,building_type_code,valid_from) VALUES (91121,'MFH Dorfweg 5','apartment_building','2000-01-01');
INSERT INTO units_immo (id,building_id,name,unit_type_code,valid_from) VALUES (91131,91121,'WE Berger','apartment','2000-01-01'),(91132,91121,'WE Ost','apartment','2000-01-01'),(91133,91121,'Schuppen 1','shed','2000-01-01'),(91134,91121,'Stellplatz 1','parking','2000-01-01'),(91135,91121,'Stellplatz 2','parking','2000-01-01');
-- Variante A: Berger Schuppen im Mietvertrag
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (91141,'lease_residential',91001,'active','2016-07-01');
INSERT INTO contract_parties_immo (contract_id,party_id,role_type_code,is_primary,valid_from) VALUES (91141,91101,'tenant',true,'2016-07-01');
INSERT INTO contract_objects_immo (id,contract_id,unit_id,object_role_code,valid_from) VALUES (91151,91141,91131,'main','2016-07-01'),(91152,91141,91133,'optional_addon','2024-03-01');
INSERT INTO contract_items_immo (contract_id,item_type_code,contract_object_id,amount,change_reason_code,valid_from,valid_to) VALUES (91141,'net_cold_rent',91151,603.62,'contract','2016-07-01',NULL),(91141,'shed_rent',91152,30,'agreement','2024-03-01',NULL);
-- Variante B: Ost separater Pachtvertrag als Zusatz zum Mietvertrag
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (91142,'lease_residential',91001,'active','2022-04-01');
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,parent_contract_id,relation_code,valid_from) VALUES (91143,'land_lease_out',91001,'active',91142,'addendum','2024-02-23');
INSERT INTO contract_parties_immo (contract_id,party_id,role_type_code,is_primary,valid_from) VALUES (91142,91102,'tenant',true,'2022-04-01'),(91143,91102,'lessee',true,'2024-02-23');
INSERT INTO contract_objects_immo (contract_id,unit_id,object_role_code,valid_from) VALUES (91142,91132,'main','2022-04-01'),(91143,91133,'main','2024-02-23'),(91143,91134,'main','2024-02-23'),(91143,91135,'main','2024-02-23');
INSERT INTO contract_items_immo (contract_id,item_type_code,amount,valid_from) VALUES (91143,'land_lease_rent',70,'2024-02-23');
INSERT INTO land_leases_immo (contract_id,main_contract_id,follows_main_term,purpose_text) VALUES (91143,91142,true,'Schuppenbereich und 2 Pkw-Stellplätze');
\echo '#F03-b Wechsel Schuppen vom Mietvertrag in eigenen Pachtvertrag: Objekt im Mietvertrag schliessen, in Pacht oeffnen'
UPDATE contract_objects_immo SET valid_to='2024-12-31' WHERE id=91152;
SELECT 1;
\echo '#F03-c Doppelbelegung derselben Einheit durch zwei Vertraege wird erkannt?'
INSERT INTO contract_objects_immo (contract_id,unit_id,object_role_code,valid_from,is_exclusive) VALUES (91141,91133,'main','2025-01-01',true);
DO $$ BEGIN RAISE NOTICE 'OK 103-praxis-f03'; END $$;
ROLLBACK;
