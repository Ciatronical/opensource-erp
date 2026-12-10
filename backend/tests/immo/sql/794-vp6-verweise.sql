-- 794-vp6-verweise.sql: Gegenprüfung Paket 6, unbekannte Nummern, falsche Codes und Werte in gültig geformten Nutzlasten ergeben nur IMMO_-Fehler
\set VERBOSITY terse
BEGIN;
SELECT set_config('oserp.employee_id','1119',true);
DO $$
DECLARE r record; v_msg text;
BEGIN
 FOR r IN SELECT * FROM (VALUES
  ('immo_api_immo_documents_upload','{"file_hash":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","title":"x","owner_id":999999}'),
  ('immo_api_immo_documents_upload','{"file_hash":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaab","title":"x","main_entity_type":"contract","main_entity_id":999999}'),
  ('immo_api_immo_documents_upload','{"file_hash":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaac","title":"x","supersedes_id":99999}'),
  ('immo_api_immo_documents_upload','{"file_hash":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaad","title":"x","source_code":"zzz","page_count":99999999999}'),
  ('immo_api_immo_documents_upload','{"file_hash":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaae","title":"x","pages":[1,{"a":2},null]}'),
  ('immo_api_immo_documents_upload','{"file_hash":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaf","title":"x","meta":"str","structured_data":5,"received_at":"gestern"}'),
  ('immo_api_immo_documents_link','{"document_id":1,"entity_type":"contract","entity_id":999999,"role":"attachment"}'),
  ('immo_api_immo_deadlines_save','{"entity_type":"contract","entity_id":1,"due_on":"2027-01-01","assigned_employee_id":99999,"recommendation_id":99999}'),
  ('immo_api_immo_deadlines_save','{"entity_type":"contract","entity_id":1,"due_on":"2027-01-01","priority_code":"zzz","source_code":"zzz"}'),
  ('immo_api_immo_notes_save','{"entity_type":"contract","entity_id":1,"body":"x","kind":"zzz"}'),
  ('immo_api_immo_clarifications_create','{"topic_code":"data_conflict","question":"x","priority_code":"zzz"}'),
  ('immo_api_immo_clarifications_create','{"topic_code":"data_conflict","question":"x","process_step_instance_id":999999}'),
  ('immo_api_immo_communication_draft','{"body":"x","letter_type_code":"zzz"}'),
  ('immo_api_immo_communication_draft','{"body":"x","entity":{"contract_id":999999}}'),
  ('immo_api_immo_communication_send','{"communication_id":999999,"channel_code":"email"}'),
  ('immo_api_immo_party_channel_save','{"party_id":999999,"channel_code":"email","consent_status_code":"given"}'),
  ('immo_api_immo_party_channel_save','{"party_id":1,"channel_code":"zzz","consent_status_code":"given"}'),
  ('immo_api_immo_templates_save','{"code":"x","name":"y","body":"b","letter_type_code":"zzz"}'),
  ('immo_api_immo_ai_agreement_save','{"provider_code":"anthropic","document_id":999999}'),
  ('immo_api_immo_ai_agreement_save','{"provider_code":"anthropic","owner_id":999999}'),
  ('immo_api_immo_ai_consent_accept','{"owner_id":999999}'),
  ('immo_api_immo_communication_receive','{"entity":{"contract_id":999999},"subject":"x"}'),
  ('immo_api_immo_reminders_snooze','{"reminder_key":"x","until":"2030-01-01"}'),
  ('immo_api_immo_einvoice_propose','{"document_id":1,"data":{"invoice":{"service_from":"2025-01-01","service_to":"2025-12-31"},"amounts":{"net":1}},"context":{"supply_contract_id":999999}}'),
  ('immo_api_immo_einvoice_propose','{"document_id":1,"data":{"invoice":{"service_from":"2025-01-01","service_to":"2025-12-31","number":5},"amounts":{"net":1},"positions":[{"unit":"kWh","quantity":"x","unit_price":"y"}],"readings":[{"start_value":"a"},5]}}'),
  ('immo_api_immo_forms_prefill','{"form_code":"lease_create","entity":{"id":"abc"}}'),
  ('immo_api_immo_ai_consent_get','{"owner_id":999999,"scope":"zzz"}')
 ) t(fn,pl) LOOP
  BEGIN
    PERFORM immo_api(r.fn, r.pl::jsonb, 1119);
  EXCEPTION WHEN OTHERS THEN
    v_msg := SQLERRM;
    IF v_msg NOT LIKE 'IMMO\_%' THEN RAISE EXCEPTION 'Rohfehler: % % -> [%] %', r.fn, left(r.pl,90), SQLSTATE, left(v_msg,120); END IF;
  END;
 END LOOP;
 RAISE NOTICE 'OK 794-vp6-verweise (unbekannte Nummern und falsche Werte ergeben nur IMMO_-Fehler)';
END $$;
ROLLBACK;
