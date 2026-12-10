-- 790-vp6-api-fuzz.sql: Gegenprüfung Paket 6, jede API-Aktion der Domäne 40 mit kaputten Nutzlasten: nur IMMO_-Fehler, nie ein PostgreSQL-Rohfehler
\set VERBOSITY terse
BEGIN;
DO $$
DECLARE r record; pl jsonb; v_msg text; v_n int := 0; v_emp int; v_bad text := ''; v_seen text[] := '{}';
 pls jsonb[] := ARRAY['{}','null','[]','"x"','5','true',
  '{"id":"abc"}','{"id":-1}','{"id":1.5}','{"id":[1]}','{"id":{"a":1}}','{"id":999999999999}','{"id":null}',
  '{"document_id":"x"}','{"document_id":null,"entity_type":"contract","entity_id":"y"}','{"entity_type":"x","entity_id":1}','{"entity_type":null,"entity_id":null}','{"entity_type":5,"entity_id":"a"}',
  '{"file_hash":5}','{"file_hash":"zz","title":"x","document_type_code":"other"}','{"file_hash":null,"title":null}','{"title":[1],"document_type_code":{"a":1}}',
  '{"query":5}','{"query":null}','{"query":["a"]}','{"limit":"x"}','{"limit":-5}','{"offset":"x"}','{"from":"gestern"}','{"date":"2026-13-45"}','{"valid_from":"2026-02-30"}','{"valid_to":"x"}',
  '{"job_id":"q"}','{"worker":5}','{"worker":null}','{"result":"x"}','{"fields":"x"}','{"fields":5}','{"fields":[1,"a",null]}','{"fields":[{"field":null}]}','{"field_id":"x","value":[1]}',
  '{"extraction_id":"x"}','{"extraction_id":-2,"fields":[{"x":1}]}','{"fields":{"a":1},"extraction_id":1}','{"photo":"x"}','{"readings":"x"}','{"readings":[1,2]}','{"einvoice":"x"}','{"invoice":5}','{"vendor":[1],"invoice":{"service_from":"x"}}','{"positions":"x"}','{"positions":[1,{"quantity":"a"}]}',
  '{"form_code":5}','{"form_code":"nope","document_ids":"x"}','{"document_ids":[1,"a"]}','{"document_ids":5}',
  '{"settlement_id":"x"}','{"settlement_id":-1}','{"building_id":"1.5x"}','{"owner_id":"abc"}','{"unit_id":[]}',
  '{"code":null,"body":null}','{"code":5,"body":5}','{"body":"{{unbekannt}}","code":"t"}','{"template_id":"x"}','{"placeholders":"x"}','{"recipients":"x"}','{"recipients":[1,"a"]}','{"party_ids":"x"}','{"party_ids":[1,"x",null]}',
  '{"channel_code":5}','{"channel_code":"nope","party_id":1}','{"party_id":"x"}','{"party_id":-1}','{"draft_id":"x"}','{"communication_id":"x"}','{"batch_id":"q"}','{"status_code":5}','{"status_code":"nope"}',
  '{"answer":5}','{"answer":null,"id":1}','{"due_date":"morgen"}','{"due_date":"2026-02-30"}','{"days":"x"}','{"remind_at":"x"}','{"priority":"x"}','{"blocking":"vielleicht"}','{"snooze_until":"x"}',
  '{"text":5}','{"text":null}','{"note":[1]}','{"deadline_type_code":5}','{"deadline_type_code":"nope"}','{"trigger_date":"x"}','{"start_date":"x","days":5}',
  '{"role":5}','{"role":"nope"}','{"source_code":"nope"}','{"kind_code":"nope"}','{"confidence":"x"}','{"confidence":9}','{"confidence":-1}','{"max_attempts":"x"}','{"retry_seconds":"x"}','{"error":5}']::jsonb[];
BEGIN
 FOREACH v_emp IN ARRAY ARRAY[1119, 4242] LOOP
  IF v_emp = 1119 THEN PERFORM immo_user_scope_save(1119, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL); END IF;
  FOR r IN SELECT function_name FROM api_functions_immo WHERE sort BETWEEN 4001 AND 4999 AND active ORDER BY 1 LOOP
   FOREACH pl IN ARRAY pls LOOP
    v_n := v_n + 1;
    BEGIN
      PERFORM immo_api(r.function_name, pl, v_emp);
    EXCEPTION WHEN OTHERS THEN
      v_msg := SQLERRM;
      IF v_msg NOT LIKE 'IMMO\_%' AND NOT (r.function_name || SQLSTATE = ANY (v_seen)) THEN
        v_seen := v_seen || (r.function_name || SQLSTATE);
        v_bad := v_bad || format(E'\n%s %s (Mitarbeiter %s) -> [%s] %s', r.function_name, pl, v_emp, SQLSTATE, left(v_msg,120));
      END IF;
    END;
   END LOOP;
  END LOOP;
 END LOOP;
 IF v_bad <> '' THEN RAISE EXCEPTION 'Rohfehler statt IMMO_-Fehler: %', v_bad; END IF;
 IF v_n < 5000 THEN RAISE EXCEPTION 'Fuzz: nur % Aufrufe', v_n; END IF;
 RAISE NOTICE 'OK 790-vp6-api-fuzz (% Aufrufe)', v_n;
END $$;
ROLLBACK;
