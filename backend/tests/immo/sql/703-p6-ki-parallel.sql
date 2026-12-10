-- 703-p6-ki-parallel.sql: Paket 6, zwei gleichzeitige Arbeiter holen KI-Aufträge ab (zwei psql-Sitzungen): kein Auftrag wird doppelt vergeben.
-- Diese Datei läuft ohne BEGIN/ROLLBACK, weil die Sitzungen die Daten der anderen sehen müssen; sie räumt am Ende selbst auf.
\set VERBOSITY terse
\set ON_ERROR_STOP on
\setenv PGHOST :HOST
\setenv PGPORT :PORT
\setenv PGUSER :USER
\setenv PGDATABASE :DBNAME
CREATE FUNCTION pg_temp.check_that(p_ok boolean, p_text text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN IF p_ok IS NOT TRUE THEN RAISE EXCEPTION '%', p_text; END IF; END
$f$;
CREATE FUNCTION pg_temp.cleanup() RETURNS void LANGUAGE plpgsql AS $f$
DECLARE v_o integer;
BEGIN
    SELECT id INTO v_o FROM owners_immo WHERE code = 'P6-PAR';
    IF v_o IS NOT NULL THEN
        DELETE FROM ai_jobs_immo WHERE document_id IN (SELECT id FROM documents_immo WHERE owner_id = v_o);
        DELETE FROM ai_call_logs_immo WHERE document_id IN (SELECT id FROM documents_immo WHERE owner_id = v_o);
        DELETE FROM document_access_logs_immo WHERE document_id IN (SELECT id FROM documents_immo WHERE owner_id = v_o);
        DELETE FROM document_links_immo WHERE document_id IN (SELECT id FROM documents_immo WHERE owner_id = v_o);
        DELETE FROM documents_immo WHERE owner_id = v_o;
        DELETE FROM owners_immo WHERE id = v_o;
    END IF;
    DELETE FROM party_names_immo WHERE name = 'Mustermann (Test P6 parallel)';
    DELETE FROM parties_immo WHERE note = 'P6-PAR';
END
$f$;
SELECT pg_temp.cleanup();
SELECT coalesce((SELECT 'ja' FROM settings_immo WHERE setting_code = 'ai_enabled' AND owner_id IS NULL AND building_id IS NULL LIMIT 1), 'nein') AS had_setting \gset
INSERT INTO settings_immo (setting_code, value_text, valid_from) SELECT 'ai_enabled', 'true', DATE '2020-01-01' WHERE :'had_setting' = 'nein';
UPDATE settings_immo SET value_text = 'true' WHERE setting_code = 'ai_enabled' AND owner_id IS NULL AND building_id IS NULL AND :'had_setting' = 'ja';
SELECT value_text AS old_value FROM settings_immo WHERE setting_code = 'ai_enabled' AND owner_id IS NULL AND building_id IS NULL ORDER BY id LIMIT 1 \gset
DO $$
DECLARE v_p integer; v_o integer; v_d integer; i integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    INSERT INTO parties_immo (party_type_code, note) VALUES ('natural_person', 'P6-PAR') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Mustermann (Test P6 parallel)', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'P6-PAR', 'Eigentümer parallel', 'own', DATE '2020-01-01') RETURNING id INTO v_o;
    FOR i IN 1..8 LOOP
        INSERT INTO documents_immo (document_type_code, title, file_hash, owner_id, is_demo, text_content, status_code, source_code, version_no, is_current)
        VALUES ('utility_invoice', 'Parallel ' || i, repeat(to_hex(i), 32), v_o, true, 'Text ' || i, 'uploaded', 'upload', 1, true) RETURNING id INTO v_d;
        PERFORM immo_ai_enqueue('extract', ARRAY[v_d], jsonb_build_object('owner_id', v_o, 'provider_code', 'local'));
    END LOOP;
END
$$;
SELECT pg_temp.check_that((SELECT count(*) FROM ai_jobs_immo j JOIN documents_immo d ON d.id = j.document_id JOIN owners_immo o ON o.id = d.owner_id WHERE o.code = 'P6-PAR' AND j.status_code = 'queued') = 8, 'acht Aufträge erwartet');
-- Arbeiter A hält seine Sperren drei Sekunden, Arbeiter B startet eine Sekunde später und darf nicht warten
\! rm -f /tmp/p6_claim_a.txt /tmp/p6_claim_b.txt; (echo "BEGIN; SELECT (SELECT coalesce(string_agg(j->>'job_id', ',' ORDER BY j->>'job_id'), '') FROM jsonb_array_elements(immo_ai_claim('wA', 4)->'jobs') j); SELECT pg_sleep(3); COMMIT;" | psql -X -q -At > /tmp/p6_claim_a.txt 2>&1) & (sleep 1; echo "BEGIN; SELECT (SELECT coalesce(string_agg(j->>'job_id', ',' ORDER BY j->>'job_id'), '') FROM jsonb_array_elements(immo_ai_claim('wB', 4)->'jobs') j); COMMIT;" | psql -X -q -At > /tmp/p6_claim_b.txt 2>&1) & wait
\set a `head -1 /tmp/p6_claim_a.txt`
\set b `head -1 /tmp/p6_claim_b.txt`
SELECT pg_temp.check_that(string_to_array(:'a', ',') IS NOT NULL AND cardinality(string_to_array(:'a', ',')) = 4, 'Arbeiter A: ' || :'a');
SELECT pg_temp.check_that(cardinality(string_to_array(:'b', ',')) = 4, 'Arbeiter B: ' || :'b');
SELECT pg_temp.check_that(NOT (string_to_array(:'a', ',') && string_to_array(:'b', ',')), 'Ein Auftrag wurde doppelt vergeben: ' || :'a' || ' / ' || :'b');
SELECT pg_temp.check_that((SELECT count(DISTINCT j.id) FROM ai_jobs_immo j JOIN documents_immo d ON d.id = j.document_id JOIN owners_immo o ON o.id = d.owner_id WHERE o.code = 'P6-PAR' AND j.status_code = 'running') = 8, 'alle acht Aufträge laufen');
SELECT pg_temp.check_that((SELECT count(*) FROM ai_jobs_immo j JOIN documents_immo d ON d.id = j.document_id JOIN owners_immo o ON o.id = d.owner_id WHERE o.code = 'P6-PAR' AND j.locked_by = 'wA') = 4
                          AND (SELECT count(*) FROM ai_jobs_immo j JOIN documents_immo d ON d.id = j.document_id JOIN owners_immo o ON o.id = d.owner_id WHERE o.code = 'P6-PAR' AND j.locked_by = 'wB') = 4, 'je vier Aufträge je Arbeiter');
SELECT pg_temp.cleanup();
DELETE FROM settings_immo WHERE setting_code = 'ai_enabled' AND owner_id IS NULL AND building_id IS NULL AND :'had_setting' = 'nein';
UPDATE settings_immo SET value_text = :'old_value' WHERE setting_code = 'ai_enabled' AND owner_id IS NULL AND building_id IS NULL AND :'had_setting' = 'ja';
DO $$ BEGIN RAISE NOTICE 'OK 703 zwei gleichzeitige Arbeiter vergeben keinen Auftrag doppelt'; END $$;
