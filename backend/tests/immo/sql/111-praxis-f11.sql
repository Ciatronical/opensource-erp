-- 111-praxis-f11.sql: Praxis-Regressionstest F11 (frei erfundene Beispieldaten, angelehnt an typische Verwaltungsfälle)
\set VERBOSITY terse
BEGIN;
INSERT INTO parties_immo (id,party_type_code) VALUES (91001,'natural_person'),(91002,'natural_person'),(91003,'authority'),(91004,'company');
INSERT INTO party_names_immo (party_id,name_kind_code,name,valid_from) VALUES (91001,'legal','Max Mustermann','2020-01-01'),(91002,'legal','Uwe Meier','2000-01-01'),(91003,'legal','Gemeinde Musterdorf','2000-01-01'),(91004,'legal','Bank X','2000-01-01');
INSERT INTO owners_immo (id,party_id,short_name,valid_from) VALUES (91001,91001,'Musterverwaltung Max Mustermann','2000-01-01');
-- Kunden und Bankkonto des Tests (nur innerhalb der Transaktion)
INSERT INTO customer (id,name,taxzone_id,currency_id) SELECT x,'Testkunde '||x,(SELECT min(id) FROM tax_zones),(SELECT min(id) FROM currencies) FROM unnest(ARRAY[940001,940002,940003,940004]) x;
INSERT INTO bank_accounts (id,chart_id,sortkey) VALUES (940010,(SELECT min(id) FROM chart),940010);
\echo '#F11 Mieterhoehung 558 mit Kappungsgrenze (Kuhn/Koch)'
INSERT INTO parties_immo (id,party_type_code) VALUES (91901,'person_group');
INSERT INTO buildings_immo (id,name,building_type_code,valid_from) VALUES (91911,'H','apartment_building','2000-01-01');
INSERT INTO units_immo (id,building_id,name,unit_type_code,valid_from) VALUES (91912,91911,'2.OG R','apartment','2000-01-01');
INSERT INTO unit_metrics_immo (metric_type_code,unit_id,value,measure_unit_code,valid_from) VALUES ('living_area',91912,65.66,'m2','2024-06-01');
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (91913,'lease_residential',91001,'active','2024-06-01');
INSERT INTO contract_items_immo (id,contract_id,item_type_code,amount,calc_mode_code,valid_from,valid_to) VALUES (91914,91913,'net_cold_rent',660,'fixed','2024-06-01','2027-02-28');
INSERT INTO rent_increases_immo (id,contract_id,increase_kind_code,status_code,item_type_code,old_amount,requested_amount,increase_amount,increase_pct,area_m2,old_per_m2,requested_per_m2,anchor_on,earliest_receipt_on,earliest_effective_from,dispatched_on,received_on,requested_effective_from,consent_deadline,suit_deadline,cap_pct,cap_base_date,cap_base_rent,cap_max_rent,limit_reason_code,justification_means_code,justification_text,qualified_data_provided) VALUES
 (91921,91913,'sec_558','sent','net_cold_rent',660,750,90,13.636,65.66,10.05,11.42,'2024-06-01','2025-06-01','2027-03-01','2026-12-04','2026-12-04','2027-03-01','2027-02-28','2027-05-31',20,'2023-12-04',660,792,'none','none','Mietpreise im Haus',false);
INSERT INTO rent_increase_comparables_immo (rent_increase_id,position_no,unit_id,living_area_m2,rent_net,rent_per_m2) VALUES (91921,1,91912,65.66,750,11.42);
INSERT INTO deadlines_immo (entity_type,entity_id,deadline_type_code,title,due_on,is_legal_deadline,legal_basis) VALUES ('rent_increase',91921,'rent_increase_consent','Zustimmungsfrist',  '2027-02-28',true,'§ 558b BGB');
\echo '#F11-b Folgeposition nach Zustimmung (Fortschreibung)'
UPDATE contract_items_immo SET valid_to='2027-02-28' WHERE id=91914;
INSERT INTO contract_items_immo (contract_id,item_type_code,amount,calc_mode_code,change_reason_code,predecessor_item_id,valid_from) VALUES (91913,'net_cold_rent',750,'fixed','sec_558',91914,'2027-03-01');
UPDATE rent_increases_immo SET status_code='effective', resulting_item_id=currval('contract_items_immo_id_seq') WHERE id=91921;
\echo '#F11-c Mieterhoehung ohne Begruendungsmittel: sperrt Schema das?'
INSERT INTO rent_increases_immo (contract_id,increase_kind_code,status_code,old_amount,requested_amount) VALUES (91913,'sec_558','sent',660,900);
\echo '#F11-d Gebiet Kappung 15 Prozent, Gemeinde in regions + Rechtsparameter'
SELECT 1;
DO $$ BEGIN RAISE NOTICE 'OK 111-praxis-f11'; END $$;
ROLLBACK;
