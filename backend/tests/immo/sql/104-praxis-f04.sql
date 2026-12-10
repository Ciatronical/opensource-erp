-- 104-praxis-f04.sql: Praxis-Regressionstest F04 (frei erfundene Beispieldaten, angelehnt an typische Verwaltungsfälle)
\set VERBOSITY terse
BEGIN;
INSERT INTO parties_immo (id,party_type_code) VALUES (91001,'natural_person'),(91002,'natural_person'),(91003,'authority'),(91004,'company');
INSERT INTO party_names_immo (party_id,name_kind_code,name,valid_from) VALUES (91001,'legal','Max Mustermann','2020-01-01'),(91002,'legal','Uwe Meier','2000-01-01'),(91003,'legal','Gemeinde Musterdorf','2000-01-01'),(91004,'legal','Bank X','2000-01-01');
INSERT INTO owners_immo (id,party_id,short_name,valid_from) VALUES (91001,91001,'Musterverwaltung Max Mustermann','2000-01-01');
-- Kunden und Bankkonto des Tests (nur innerhalb der Transaktion)
INSERT INTO customer (id,name,taxzone_id,currency_id) SELECT x,'Testkunde '||x,(SELECT min(id) FROM tax_zones),(SELECT min(id) FROM currencies) FROM unnest(ARRAY[940001,940002,940003,940004]) x;
INSERT INTO bank_accounts (id,chart_id,sortkey) VALUES (940010,(SELECT min(id) FROM chart),940010);
\echo '#F04 Mieterwechsel im Jahr mit Zwischenablesung (Beispielort 2. OG Rechts)'
INSERT INTO parties_immo (id,party_type_code) VALUES (91201,'company'),(91202,'person_group');
INSERT INTO buildings_immo (id,name,building_type_code,valid_from) VALUES (91221,'MFH Dorfweg 5','apartment_building','2000-01-01');
INSERT INTO units_immo (id,building_id,name,unit_type_code,valid_from) VALUES (91231,91221,'2. OG rechts','apartment','2000-01-01');
INSERT INTO billing_groups_immo (id,name,billing_group_type_code,owner_id,valid_from) VALUES (91241,'Beispielort BK','building',91001,'2000-01-01');
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from,valid_to) VALUES (91251,'lease_residential',91001,'ended','2024-05-27','2024-05-31'),(91252,'lease_residential',91001,'active','2024-06-01',NULL);
INSERT INTO contract_parties_immo (contract_id,party_id,role_type_code,valid_from,valid_to) VALUES (91251,91201,'tenant','2024-05-27','2024-05-31'),(91252,91202,'tenant','2024-06-01',NULL);
INSERT INTO contract_objects_immo (contract_id,unit_id,object_role_code,valid_from,valid_to) VALUES (91251,91231,'main','2024-05-27','2024-05-31'),(91252,91231,'main','2024-06-01',NULL);
INSERT INTO contract_items_immo (contract_id,item_type_code,amount,quantity,unit_price,calc_mode_code,valid_from,valid_to) VALUES (91251,'night_rate',150,5,30,'per_night','2024-05-27','2024-05-31'),(91252,'net_cold_rent',660,NULL,NULL,'fixed','2024-06-01',NULL);
INSERT INTO meter_points_immo (id,name,medium_code,meter_class_code,point_kind_code,measure_mode_code,unit_code,unit_id,valid_from) VALUES (91261,'WW 2.OG rechts','water_hot','water_hot','physical','cumulative','m3',91231,'2000-01-01');
INSERT INTO meter_devices_immo (id,meter_point_id,serial_no,calibration_year,valid_from) VALUES (91271,91261,'WW-233',2012,'2012-01-01');
INSERT INTO handovers_immo (id,unit_id,contract_id,kind_code,handover_on,party_id) VALUES (91281,91231,91252,'move_in','2024-06-10',91202);
INSERT INTO meter_readings_immo (id,meter_point_id,device_id,reading_date,value,reading_kind_code,source_code,contract_id) VALUES (91291,91261,91271,'2024-06-10',233.733,'interim_tenant','manual',91252);
INSERT INTO handover_readings_immo (handover_id,meter_point_id,meter_device_id,reading_value,measure_unit_code,reading_on,meter_reading_id) VALUES (91281,91261,91271,233.733,'m3','2024-06-10',91291);
\echo '#F04-b Vertragsbeginn 2024-06-01 aber Uebergabe/Zwischenablesung 2024-06-10: Segmentierung nutzt welches Datum?'
INSERT INTO occupancies_immo (unit_id,occupancy_status_code,contract_id,valid_from,valid_to) VALUES (91231,'let',91251,'2024-05-27','2024-05-31'),(91231,'vacant',NULL,'2024-06-01','2024-06-09'),(91231,'let',91252,'2024-06-10',NULL);
\echo '#F04-c Abrechnung: 2 Mieter zwei Zeilen je Wohnung'
INSERT INTO settlements_immo (id,billing_group_id,settlement_kind_code,period_from,period_to,version_no) VALUES (91301,91241,'operating_costs','2024-01-01','2024-12-31',1);
INSERT INTO settlement_tenants_immo (settlement_id,unit_id,contract_id,use_from,use_to) VALUES (91301,91231,91251,'2024-05-27','2024-05-31'),(91301,91231,91252,'2024-06-10','2024-12-31');
\echo '#F04-d Zeitanteil in Monaten (7 Monate / halbe Monate) in der Zeile'
INSERT INTO settlement_lines_immo (settlement_id,cost_type_code,unit_id,line_kind_code,time_share,key_value,key_total,amount) VALUES (91301,'property_tax',91231,'cost_share',0.5833,66,387,10);
DO $$ BEGIN RAISE NOTICE 'OK 104-praxis-f04'; END $$;
ROLLBACK;
