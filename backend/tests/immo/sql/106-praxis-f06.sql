-- 106-praxis-f06.sql: Praxis-Regressionstest F06 (frei erfundene Beispieldaten, angelehnt an typische Verwaltungsfälle)
\set VERBOSITY terse
BEGIN;
INSERT INTO parties_immo (id,party_type_code) VALUES (91001,'natural_person'),(91002,'natural_person'),(91003,'authority'),(91004,'company');
INSERT INTO party_names_immo (party_id,name_kind_code,name,valid_from) VALUES (91001,'legal','Max Mustermann','2020-01-01'),(91002,'legal','Uwe Meier','2000-01-01'),(91003,'legal','Gemeinde Musterdorf','2000-01-01'),(91004,'legal','Bank X','2000-01-01');
INSERT INTO owners_immo (id,party_id,short_name,valid_from) VALUES (91001,91001,'Musterverwaltung Max Mustermann','2000-01-01');
-- Kunden und Bankkonto des Tests (nur innerhalb der Transaktion)
INSERT INTO customer (id,name,taxzone_id,currency_id) SELECT x,'Testkunde '||x,(SELECT min(id) FROM tax_zones),(SELECT min(id) FROM currencies) FROM unnest(ARRAY[940001,940002,940003,940004]) x;
INSERT INTO bank_accounts (id,chart_id,sortkey) VALUES (940010,(SELECT min(id) FROM chart),940010);
\echo '#F06 Kaufvertrag-Dokument + KI-Extraktion + Uebernahme'
INSERT INTO plots_immo (id,code,name,valid_from) VALUES (91511,'KA','Kaufobjekt','2024-01-01');
INSERT INTO documents_immo (id,document_type_code,title,original_name,stored_path,mime_type,format_code,file_hash,page_count,ai_allowed,owner_id,main_entity_type,main_entity_id) VALUES (91501,'purchase_contract','Kaufvertrag Notar','kv.pdf','x/kv.pdf','application/pdf','pdf','abc',34,true,91001,'plot',91511);
INSERT INTO ai_consents_immo (id,consent_text_id,scope_code,employee_id,owner_id,accepted_at,valid_from) VALUES (91502,1,'document_upload',1,91001,now(),'2026-12-08');
INSERT INTO ai_jobs_immo (id,kind_code,status_code,assistant,provider_code,model,document_id,document_type_code,consent_id) VALUES (91503,'extract','done','immo','anthropic','claude-sonnet-5',91501,'purchase_contract',91502);
INSERT INTO ai_extractions_immo (id,job_id,document_id,document_type_code,kind_code,status_code,overall_confidence) VALUES (91504,91503,91501,'purchase_contract','extract','proposed',0.9);
INSERT INTO ai_extraction_proposals_immo (id,extraction_id,proposal_key,target_table,write_mode_code,label,decision_code) VALUES (91505,91504,'acq','acquisitions_immo','insert','Erwerb','pending');
INSERT INTO ai_extraction_fields_immo (extraction_id,proposal_id,field_key,data_type_code,value_text,confidence,source_page,source_quote,target_table,target_column,apply_state_code,is_legal_critical) VALUES (91504,91505,'purchase_price','decimal','412000.00',0.97,5,'Der Kaufpreis beträgt 412.000,00 EUR','acquisitions_immo','purchase_price','proposed',true),(91504,91505,'deed_date','date','2024-01-15',0.99,1,'Urkunde vom 15.01.2024','acquisitions_immo','deed_date','proposed',false);
\echo '#F06-b Uebernahme: Erwerb anlegen mit Herkunftsnachweis'
INSERT INTO acquisitions_immo (id,acquisition_kind_code,owner_id,deed_date,purchase_price,price_land,price_building,split_method_code,document_id,source_code) VALUES (91521,'purchase',91001,'2024-01-15',412000,100000,312000,'contract_stated',91501,'ai_confirmed');
INSERT INTO acquisition_objects_immo (acquisition_id,plot_id) VALUES (91521,91511);
INSERT INTO acquisition_costs_immo (acquisition_id,cost_type_code,amount,rate_pct,base_amount) VALUES (91521,'grunderwerbsteuer',20600,5.0,412000);
UPDATE ai_extraction_fields_immo SET decision_code='accepted', apply_state_code='applied', target_id=91521 WHERE extraction_id=91504;
UPDATE ai_extraction_proposals_immo SET decision_code='accepted', resulting_id=91521 WHERE id=91505;
\echo '#F06-c Dokument an mehrere Dinge (N:M) + Rolle'
INSERT INTO document_links_immo (document_id,entity_type,entity_id,role_code) VALUES (91501,'acquisition',91521,'contract_original'),(91501,'plot',91511,'evidence');
\echo '#F06-d Empfehlung aus Kreditvertrag'
INSERT INTO recommendations_immo (source_code,ai_job_id,category_code,entity_type,entity_id,title,reasoning,evidence) VALUES ('ai',91503,'loan','acquisition',91521,'Sondertilgung nutzen','x','{"page":12}');
DO $$ BEGIN RAISE NOTICE 'OK 106-praxis-f06'; END $$;
ROLLBACK;
