-- 113-praxis-f13.sql: Praxis-Regressionstest F13 (frei erfundene Beispieldaten, angelehnt an typische Verwaltungsfälle)
\set VERBOSITY terse
BEGIN;
-- Hilfsfunktion: die Anweisung MUSS abgelehnt werden (optional mit Textteil der Fehlermeldung)
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF p_fragment IS NOT NULL AND position(p_fragment IN SQLERRM) = 0 THEN
            RAISE EXCEPTION 'Falsche Ablehnung: % (erwartet: %)', SQLERRM, p_fragment;
        END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
INSERT INTO parties_immo (id,party_type_code) VALUES (91001,'natural_person'),(91002,'natural_person'),(91003,'authority'),(91004,'company');
INSERT INTO party_names_immo (party_id,name_kind_code,name,valid_from) VALUES (91001,'legal','Max Mustermann','2020-01-01'),(91002,'legal','Uwe Meier','2000-01-01'),(91003,'legal','Gemeinde Musterdorf','2000-01-01'),(91004,'legal','Bank X','2000-01-01');
INSERT INTO owners_immo (id,party_id,short_name,valid_from) VALUES (91001,91001,'Musterverwaltung Max Mustermann','2000-01-01');
-- Kunden und Bankkonto des Tests (nur innerhalb der Transaktion)
INSERT INTO customer (id,name,taxzone_id,currency_id) SELECT x,'Testkunde '||x,(SELECT min(id) FROM tax_zones),(SELECT min(id) FROM currencies) FROM unnest(ARRAY[940001,940002,940003,940004]) x;
INSERT INTO bank_accounts (id,chart_id,sortkey) VALUES (940010,(SELECT min(id) FROM chart),940010);
\echo '#F13-a zwei gleichzeitige net_cold_rent Positionen (Gaststaette + Saal getrennt) im selben Vertrag'
INSERT INTO buildings_immo (id,name,building_type_code,valid_from) VALUES (93001,'B','mixed_use','2000-01-01');
INSERT INTO units_immo (id,building_id,name,unit_type_code,valid_from) VALUES (93002,93001,'Gast','restaurant','2000-01-01'),(93003,93001,'Saal','hall','2000-01-01');
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (93004,'lease_commercial',91001,'active','2018-08-01');
INSERT INTO contract_objects_immo (id,contract_id,unit_id,object_role_code,valid_from) VALUES (93005,93004,93002,'main','2018-08-01'),(93006,93004,93003,'main','2018-08-01');
INSERT INTO contract_items_immo (contract_id,item_type_code,contract_object_id,amount,calc_mode_code,valid_from) VALUES (93004,'net_cold_rent',93005,900,'fixed','2018-08-01');
INSERT INTO contract_items_immo (contract_id,item_type_code,contract_object_id,amount,calc_mode_code,valid_from) VALUES (93004,'net_cold_rent',93006,400,'fixed','2018-08-01');
\echo '#F13-b zwei Stellplaetze im Vertrag je 35 EUR'
INSERT INTO contract_items_immo (contract_id,item_type_code,amount,calc_mode_code,valid_from) VALUES (93004,'parking_rent',35,'fixed','2018-08-01');
INSERT INTO contract_items_immo (contract_id,item_type_code,position_no,amount,calc_mode_code,valid_from) VALUES (93004,'parking_rent',2,35,'fixed','2018-08-01');
\echo '#F13-c Belegungs-Ueberschneidung Muster/Beispiel'
INSERT INTO occupancies_immo (unit_id,occupancy_status_code,valid_from,valid_to) VALUES (93002,'let','2025-08-01','2026-09-30');
SELECT pg_temp.expect_fail($q$INSERT INTO occupancies_immo (unit_id,occupancy_status_code,valid_from) VALUES (93002,'let','2026-09-01');$q$, 'berschneidet');
\echo '#F13-d Vertrag mit unbekanntem Beginn'
SELECT pg_temp.expect_fail($q$INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (93007,'lease_residential',91001,'active',NULL);$q$, 'not-null');
\echo '#F13-e Zwei Versionen desselben Vertrags (Fassung) + gueltig'
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from,parent_contract_id,relation_code) VALUES (93008,'lease_commercial',91001,'draft','2018-08-01',93004,'replacement');
\echo '#F13-f Fixed weights'
INSERT INTO alloc_rules_immo (id,building_id,cost_type_code,valid_from) VALUES (93010,93001,'heating_fuel','2024-01-01');
INSERT INTO alloc_rule_parts_immo (id,rule_id,key_type_code) VALUES (93011,93010,'fixed_weights');
INSERT INTO alloc_rule_part_weights_immo (part_id,unit_id,weight,valid_from) VALUES (93011,93002,0.487,'2024-01-01'),(93011,93003,0.513,'2024-01-01');
\echo '#F13-g Doc-Link auf nicht existierende Entitaet'
INSERT INTO documents_immo (id,document_type_code,title,stored_path,format_code,file_hash) VALUES (93020,'utility_invoice','Rechnung','r.xml','xrechnung_xml','h');
SELECT pg_temp.expect_fail($q$INSERT INTO document_links_immo (document_id,entity_type,entity_id,role_code) VALUES (93020,'unit',999999,'invoice');$q$, 'existiert nicht');
SELECT pg_temp.expect_fail($q$INSERT INTO document_links_immo (document_id,entity_type,entity_id,role_code) VALUES (93020,'meter_register',1,'invoice');$q$, 'existiert nicht');
SELECT pg_temp.expect_fail($q$INSERT INTO document_links_immo (document_id,entity_type,entity_id,role_code) VALUES (93020,'ap_invoice',1,'invoice');$q$, 'existiert nicht');
SELECT pg_temp.expect_fail($q$INSERT INTO document_links_immo (document_id,entity_type,entity_id,role_code) VALUES (93020,'supply_price',1,'invoice');$q$, 'existiert nicht');
\echo '#F13-h Unit Typ historisch'
UPDATE units_immo SET unit_type_code='apartment' WHERE id=93003;
\echo '#F13-i Klaerungspunkt'
INSERT INTO clarifications_immo (entity_type,entity_id,owner_id,topic_code,question,origin_code,answer_type_code,choices,priority_code,blocks_finalize,status_code,follow_up_kind_code,follow_up_target_table,follow_up_target_column) VALUES ('contract',93004,91001,'residual_electricity','Trägt die Gaststätte den gesamten Reststrom?','system','yes_no','["ja","nein"]','high',true,'open','set_field','alloc_rule_parts_immo','key_type_code');
\echo '#F13-j kostenbeleg mit ap-Rechnung (FK) und vendor'
SELECT pg_temp.expect_fail($q$INSERT INTO cost_items_immo (cost_type_code,building_id,ap_id,vendor_id,period_from,period_to,amount_gross,status_code) VALUES ('waste',93001,999999,999999,'2024-01-01','2024-12-31',10,'draft');$q$, 'foreign key');
\echo '#F13-k ap-Rechnung mehrere Kostenarten (Splits) + Haus'
\echo '#F13-l party gleicher customer zweimal'
SELECT pg_temp.expect_fail($q$INSERT INTO parties_immo (id,party_type_code,customer_id) VALUES (93030,'natural_person',940002),(93031,'natural_person',940002);$q$, 'duplicate key');
\echo '#F13-m Sperre Mieter Mindestlaufzeit; Vertrag Ende vor Beginn'
SELECT pg_temp.expect_fail($q$INSERT INTO contracts_immo (contract_type_code,owner_id,status_code,valid_from,valid_to) VALUES ('lease_residential',91001,'active','2024-05-01','2024-04-01');$q$, 'chk_contracts_immo_period');
\echo '#F13-n Raum und Fläche'
INSERT INTO rooms_immo (unit_id,room_type_code,name,valid_from) VALUES (93002,'kitchen','Küche','2000-01-01');
DO $$ BEGIN RAISE NOTICE 'OK 113-praxis-f13'; END $$;
ROLLBACK;
