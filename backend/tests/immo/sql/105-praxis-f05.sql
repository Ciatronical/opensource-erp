-- 105-praxis-f05.sql: Praxis-Regressionstest F05 (frei erfundene Beispieldaten, angelehnt an typische Verwaltungsfälle)
\set VERBOSITY terse
BEGIN;
INSERT INTO parties_immo (id,party_type_code) VALUES (91001,'natural_person'),(91002,'natural_person'),(91003,'authority'),(91004,'company');
INSERT INTO party_names_immo (party_id,name_kind_code,name,valid_from) VALUES (91001,'legal','Max Mustermann','2020-01-01'),(91002,'legal','Uwe Meier','2000-01-01'),(91003,'legal','Gemeinde Musterdorf','2000-01-01'),(91004,'legal','Bank X','2000-01-01');
INSERT INTO owners_immo (id,party_id,short_name,valid_from) VALUES (91001,91001,'Musterverwaltung Max Mustermann','2000-01-01');
-- Kunden und Bankkonto des Tests (nur innerhalb der Transaktion)
INSERT INTO customer (id,name,taxzone_id,currency_id) SELECT x,'Testkunde '||x,(SELECT min(id) FROM tax_zones),(SELECT min(id) FROM currencies) FROM unnest(ARRAY[940001,940002,940003,940004]) x;
INSERT INTO bank_accounts (id,chart_id,sortkey) VALUES (940010,(SELECT min(id) FROM chart),940010);
\echo '#F05 Darlehen mit zwei Zinsphasen'
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (91401,'loan_in',91001,'active','2016-03-01');
INSERT INTO contract_parties_immo (contract_id,party_id,role_type_code,is_primary,valid_from) VALUES (91401,91004,'lender',true,'2016-03-01'),(91401,91001,'borrower',true,'2016-03-01');
INSERT INTO loans_immo (contract_id,loan_type_code,nominal_amount,first_instalment_on) VALUES (91401,'annuity_loan',200000,'2016-04-30');
INSERT INTO loan_terms_immo (loan_id,phase_no,rate_nominal,fixed_rate_until,repayment_type_code,initial_repayment_pct,instalment_amount,valid_from,valid_to) VALUES (91401,1,1.85,'2026-02-28','annuity',2,666.67,'2016-03-01','2026-02-28'),(91401,2,3.90,'2036-02-29','annuity',2,900,'2026-03-01',NULL);
INSERT INTO loan_collaterals_immo (loan_id,collateral_type_code,secured_amount,valid_from) VALUES (91401,'land_charge',200000,'2016-03-01');
INSERT INTO loan_installments_immo (loan_id,due_on,interest_amount,principal_amount,total_amount,balance_after) VALUES (91401,'2016-04-30',308.33,358.34,666.67,199641.66);
INSERT INTO loan_events_immo (loan_id,event_type_code,event_date,amount) VALUES (91401,'special_repayment','2020-06-30',5000);
\echo '#F05-b Empfehlung Umschuldung / Frist Zinsbindung'
INSERT INTO deadlines_immo (entity_type,entity_id,deadline_type_code,title,due_on) VALUES ('contract',91401,'loan_fixed_rate_end','Zinsbindung endet','2026-02-28');
INSERT INTO recommendations_immo (source_code,category_code,entity_type,entity_id,title,saving_per_year) VALUES ('ai','loan','contract',91401,'Umschuldung prüfen',1200);
\echo '#F05-c Darlehen verteilt auf mehrere Objekte (Einzeldarlehen fuer 2 Haeuser)'
INSERT INTO buildings_immo (id,name,building_type_code,valid_from) VALUES (91421,'H1','single_family','2000-01-01'),(91422,'H2','single_family','2000-01-01');
INSERT INTO loan_object_shares_immo (loan_id,building_id,share_pct,valid_from) VALUES (91401,91421,60,'2016-03-01'),(91401,91422,40,'2016-03-01');
INSERT INTO contract_objects_immo (contract_id,building_id,object_role_code,valid_from) VALUES (91401,91421,'main','2016-03-01');
DO $$ BEGIN RAISE NOTICE 'OK 105-praxis-f05'; END $$;
ROLLBACK;
