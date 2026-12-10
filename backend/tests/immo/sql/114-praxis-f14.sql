-- 114-praxis-f14.sql: Praxis-Regressionstest F14 (frei erfundene Beispieldaten, angelehnt an typische Verwaltungsfälle)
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
\echo '#F14-a doppelte Zuordnung gleicher Zaehler -> gleiche Einheit ueberlappend'
INSERT INTO buildings_immo (id,name,building_type_code,valid_from) VALUES (94001,'B','mixed_use','2000-01-01');
INSERT INTO units_immo (id,building_id,name,unit_type_code,valid_from) VALUES (94002,94001,'U','apartment','2000-01-01');
INSERT INTO meter_points_immo (id,name,medium_code,point_kind_code,measure_mode_code,unit_code,unit_id,valid_from) VALUES (94003,'M','electricity','physical','cumulative','kwh',94002,'2000-01-01');
SELECT pg_temp.expect_fail($q$INSERT INTO meter_assignments_immo (meter_point_id,target_code,unit_id,valid_from) VALUES (94003,'unit',94002,'2000-01-01'),(94003,'unit',94002,'2000-01-01');$q$, 'berschneidet');
\echo '#F14-b zwei gleichzeitig gueltige Regeln fuer dieselbe Kostenart und Haus'
SELECT pg_temp.expect_fail($q$INSERT INTO alloc_rules_immo (building_id,cost_type_code,valid_from) VALUES (94001,'waste','2024-01-01'),(94001,'waste','2024-01-01');$q$, 'berschneidet');
\echo '#F14-c Darlehen Phasen ueberlappend'
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (94010,'loan_in',91001,'active','2016-03-01');
INSERT INTO loans_immo (contract_id,loan_type_code) VALUES (94010,'annuity_loan');
SELECT pg_temp.expect_fail($q$INSERT INTO loan_terms_immo (loan_id,phase_no,rate_nominal,valid_from) VALUES (94010,1,1.8,'2016-03-01'),(94010,2,3.9,'2020-03-01');$q$, 'berschneidet');
\echo '#F14-d Handkorrektur ohne Paar (Summe != 0) bei finaler Abrechnung'
INSERT INTO billing_groups_immo (id,name,billing_group_type_code,owner_id,valid_from) VALUES (94020,'G','building',91001,'2000-01-01');
INSERT INTO settlements_immo (id,billing_group_id,settlement_kind_code,period_from,period_to,version_no,status_code,is_locked) VALUES (94021,94020,'operating_costs','2024-01-01','2024-12-31',1,'final',true);
SELECT pg_temp.expect_fail($q$INSERT INTO settlement_adjustments_immo (settlement_id,adjustment_kind_code,amount,pair_key,reason) VALUES (94021,'transfer',1000,'X',' ');$q$, 'IMMO_LOCKED');
SELECT pg_temp.expect_fail($q$INSERT INTO settlement_adjustments_immo (settlement_id,adjustment_kind_code,amount,pair_key,reason) VALUES (94021,'transfer',1000,'X','Handkorrektur');$q$, 'IMMO_LOCKED');
\echo '#F14-e Finalisierte Abrechnung Zeile nachtraeglich aendern/loeschen'
SELECT pg_temp.expect_fail($q$DELETE FROM settlements_immo WHERE id=94021;$q$, 'IMMO_LOCKED');
\echo '#F14-f Zwei aktive Fassungen (supersedes) derselben Abrechnung'
SELECT pg_temp.expect_fail($q$INSERT INTO settlements_immo (id,billing_group_id,settlement_kind_code,period_from,period_to,version_no,status_code) VALUES (94022,94020,'operating_costs','2024-01-01','2024-12-31',1,'sent'),(94023,94020,'operating_costs','2024-01-01','2024-12-31',2,'sent');$q$, 'duplicate key');
\echo '#F14-g Kennzeichen bank purpose reserve'
INSERT INTO party_bank_accounts_immo (party_id,iban,purpose_code,valid_from) SELECT 1,'TESTKONTO-0','reserve','2020-01-01' WHERE false;
INSERT INTO parties_immo (id,party_type_code) VALUES (94030,'natural_person');
INSERT INTO party_bank_accounts_immo (party_id,iban,purpose_code,valid_from) VALUES (94030,'TESTKONTO-1','reserve','2020-01-01');
\echo '#F14-h Fehlercode-Register als Ablesung ohne numerischen Wert'
INSERT INTO meter_readings_immo (meter_point_id,reading_date,value,raw_text,reading_kind_code,source_code) VALUES (94003,'2026-01-01',NULL,'E4','read','photo_ai');
\echo '#F14-i Mieterhoehung negativ'
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (94040,'lease_residential',91001,'active','2023-01-01');
INSERT INTO rent_increases_immo (contract_id,increase_kind_code,status_code,old_amount,requested_amount,increase_amount) VALUES (94040,'agreement','effective',690,575.10,-114.90);
\echo '#F14-j Prozentuale Position ohne Betrag'
SELECT pg_temp.expect_fail($q$INSERT INTO contract_items_immo (contract_id,item_type_code,percent_rate,percent_base_item_type_code,calc_mode_code,valid_from) VALUES (94040,'management_fee_percent',8,'net_cold_rent','percent_of_item','2023-01-01');$q$, 'not-null');
\echo '#F14-k Einheit ohne Gebaeude nur auf Grundstueck (Stellplatz)'
INSERT INTO plots_immo (id,name,valid_from) VALUES (94050,'P','2000-01-01');
INSERT INTO units_immo (plot_id,name,unit_type_code,valid_from) VALUES (94050,'Stellplatz','parking','2000-01-01');
\echo '#F14-l Mieter ist zugleich Lieferant'
INSERT INTO parties_immo (id,party_type_code,customer_id,vendor_id) VALUES (94060,'natural_person',940002,NULL);
INSERT INTO parties_immo (id,party_type_code,customer_id,vendor_id) SELECT 94061,'natural_person',940002,v.id FROM vendor v LIMIT 1;
DO $$ BEGIN RAISE NOTICE 'OK 114-praxis-f14'; END $$;
ROLLBACK;
