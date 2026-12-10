-- 107-praxis-f07.sql: Praxis-Regressionstest F07 (frei erfundene Beispieldaten, angelehnt an typische Verwaltungsfälle)
\set VERBOSITY terse
BEGIN;
INSERT INTO parties_immo (id,party_type_code) VALUES (91001,'natural_person'),(91002,'natural_person'),(91003,'authority'),(91004,'company');
INSERT INTO party_names_immo (party_id,name_kind_code,name,valid_from) VALUES (91001,'legal','Max Mustermann','2020-01-01'),(91002,'legal','Uwe Meier','2000-01-01'),(91003,'legal','Gemeinde Musterdorf','2000-01-01'),(91004,'legal','Bank X','2000-01-01');
INSERT INTO owners_immo (id,party_id,short_name,valid_from) VALUES (91001,91001,'Musterverwaltung Max Mustermann','2000-01-01');
-- Kunden und Bankkonto des Tests (nur innerhalb der Transaktion)
INSERT INTO customer (id,name,taxzone_id,currency_id) SELECT x,'Testkunde '||x,(SELECT min(id) FROM tax_zones),(SELECT min(id) FROM currencies) FROM unnest(ARRAY[940001,940002,940003,940004]) x;
INSERT INTO bank_accounts (id,chart_id,sortkey) VALUES (940010,(SELECT min(id) FROM chart),940010);
\echo '#F07 Sollstellung + Teilzahlung vom Amt + Zuordnung (Kramer/Nolte)'
INSERT INTO parties_immo (id,party_type_code) VALUES (91601,'person_group'),(91602,'authority');
INSERT INTO plots_immo (id,name,valid_from) VALUES (91611,'p','2000-01-01');
INSERT INTO buildings_immo (id,name,building_type_code,valid_from) VALUES (91621,'h','apartment_building','2000-01-01');
INSERT INTO units_immo (id,building_id,name,unit_type_code,valid_from) VALUES (91631,91621,'1S','apartment','2000-01-01');
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,payment_reference,due_rule_code,due_day,valid_from) VALUES (91641,'lease_residential',91001,'active','MV-1S','in_advance_first',3,'2017-11-01');
INSERT INTO contract_parties_immo (contract_id,party_id,role_type_code,is_primary,valid_from) VALUES (91641,91601,'tenant',true,'2017-11-01'),(91641,91602,'payer',false,'2017-11-01');
INSERT INTO contract_items_immo (id,contract_id,item_type_code,amount,calc_mode_code,valid_from) VALUES (91651,91641,'net_cold_rent',524.51,'fixed','2023-04-01'),(91652,91641,'prepayment_operating',325,'fixed','2023-04-01');
INSERT INTO payer_accounts_immo (contract_id,party_id,payer_role_code,iban,holder_name,expected_amount,valid_from) VALUES (91641,91602,'cost_bearer','TESTKONTO-1','Jobcenter',660.05,'2023-04-01'),(91641,91601,'tenant','TESTKONTO-2','Kramer',189.46,'2023-04-01');
INSERT INTO charge_runs_immo (id,owner_id,contract_id,period_from,period_to) VALUES (91661,91001,91641,'2024-01-01','2024-01-31');
INSERT INTO charges_immo (id,contract_id,contract_item_id,unit_id,party_id,direction_code,charge_kind_code,run_id,period_from,period_to,due_date,gross_amount) VALUES
 (91671,91641,91651,91631,91601,'income','rent',91661,'2024-01-01','2024-01-31','2024-01-03',524.51),
 (91672,91641,91652,91631,91601,'income','nk_advance',91661,'2024-01-01','2024-01-31','2024-01-03',325);
INSERT INTO bank_transactions (id,transdate,valutadate,amount,local_bank_account_id,currency_id) VALUES (940555,'2024-01-04','2024-01-04',660.05,940010,1);
INSERT INTO payments_immo (id,owner_id,contract_id,payer_party_id,payer_role_code,direction_code,source_code,bank_transaction_id,transdate,amount,counterparty_name,match_method_code,confidence) VALUES (91681,91001,91641,91602,'cost_bearer','income','bank',940555,'2024-01-04',660.05,'Jobcenter','payer_account',0.95);
INSERT INTO payment_allocations_immo (payment_id,charge_id,allocation_kind_code,amount) VALUES (91681,91671,'charge',524.51),(91681,91672,'charge',135.54);
INSERT INTO payments_immo (id,owner_id,contract_id,payer_party_id,payer_role_code,direction_code,source_code,transdate,amount,match_method_code) VALUES (91682,91001,91641,91601,'tenant','income','bank','2024-01-20',189.46,'payer_account');
INSERT INTO payment_allocations_immo (payment_id,charge_id,allocation_kind_code,amount) VALUES (91682,91672,'charge',189.46);
\echo '#F07-b Vorschlag zur Buchung per Klick (Bankabgleich)'
INSERT INTO bank_transactions (id,transdate,valutadate,amount,local_bank_account_id,currency_id) VALUES (940556,'2024-02-01','2024-02-01',100,940010,1);
INSERT INTO payment_suggestions_immo (bank_transaction_id,contract_id,owner_id,confidence,match_method_code,plan,remainder_code,status_code) VALUES (940556,91641,91001,0.9,'payer_account','{"alloc":[{"charge":91671,"amount":524.51}]}','credit','open');
\echo '#F07-c Ratenplan Nachzahlung 5 Raten + Zahlungsmoral'
INSERT INTO payment_plans_immo (id,contract_id,debtor_party_id,kind_code,principal_amount,installment_amount,first_due_date,valid_from) VALUES (91691,91641,91601,'installments',3932.89,786.58,'2024-03-01','2024-03-01');
INSERT INTO payment_plan_installments_immo (payment_plan_id,seq,due_date,amount) VALUES (91691,1,'2024-03-01',786.58);
\echo '#F07-d Mahnung'
INSERT INTO dunnings_immo (contract_id,level_code) VALUES (91641,'reminder');
DO $$ BEGIN RAISE NOTICE 'OK 107-praxis-f07'; END $$;
ROLLBACK;
