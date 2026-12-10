-- 702-p6-ki-warteschlange.sql: Paket 6, KI-Warteschlange: Schalter, Einwilligung, Auftragsverarbeitung, gesperrte Dokumenttypen, Abholen, Wiederholung, Protokoll
\set VERBOSITY terse
BEGIN;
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
DO $$
DECLARE
    v_p integer; v_o integer; v_ext text; v jsonb; v_dok integer; v_gesperrt integer; v_miet integer; v_job bigint; v_job2 bigint; v_n integer; v_n0 integer; v_c jsonb;
    v_ext_ok boolean;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Mustermann (Test P6 KI)', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'P6-KI', 'Eigentümer KI', 'own', DATE '2020-01-01') RETURNING id INTO v_o;
    SELECT code INTO v_ext FROM ai_providers_immo WHERE is_external AND active ORDER BY sort, code LIMIT 1;
    v_dok := (immo_document_register(jsonb_build_object('file_hash', repeat('d1', 32), 'title', 'Stromrechnung', 'document_type_code', 'utility_invoice', 'owner_id', v_o, 'text_content', 'Rechnung Strom'))->>'document_id')::integer;
    v_gesperrt := (immo_document_register(jsonb_build_object('file_hash', repeat('d2', 32), 'title', 'Auskunft', 'document_type_code', 'credit_report', 'owner_id', v_o, 'text_content', 'Bonität'))->>'document_id')::integer;
    v_miet := (immo_document_register(jsonb_build_object('file_hash', repeat('d3', 32), 'title', 'Mietvertrag', 'document_type_code', 'lease_contract', 'owner_id', v_o, 'text_content', 'Mietvertrag Beginn 01.03.2026'))->>'document_id')::integer;
    SELECT count(*) INTO v_n0 FROM ai_jobs_immo;

    -- 1. Schalter aus: kein Auftrag
    DELETE FROM settings_immo WHERE setting_code = 'ai_enabled';
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_ai_enqueue('extract', ARRAY[%s], jsonb_build_object('owner_id', %s, 'provider_code', %L))$q$, v_dok, v_o, v_ext), 'IMMO_AI_DISABLED');
    INSERT INTO settings_immo (setting_code, value_text, valid_from) VALUES ('ai_enabled', 'true', DATE '2020-01-01');

    -- 2. Ohne Einwilligung: kein Auftrag (externer Anbieter)
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_ai_enqueue('extract', ARRAY[%s], jsonb_build_object('owner_id', %s, 'provider_code', %L))$q$, v_dok, v_o, v_ext), 'IMMO_AI_CONSENT_MISSING');
    -- 3. Mit Einwilligung, aber ohne Auftragsverarbeitung: kein Auftrag
    v := immo_ai_consent_accept(v_o, 'document_upload', false, 'Test');
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'Einwilligung: %', v; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_ai_enqueue('extract', ARRAY[%s], jsonb_build_object('owner_id', %s, 'provider_code', %L))$q$, v_dok, v_o, v_ext), 'IMMO_AI_AGREEMENT_MISSING');
    SELECT count(*) INTO v_n FROM ai_jobs_immo;
    IF v_n <> v_n0 THEN RAISE EXCEPTION 'Auftrag trotz fehlender Voraussetzung angelegt: % statt %', v_n, v_n0; END IF;
    RAISE NOTICE 'OK 702.1 Kein KI-Auftrag ohne Schalter, Einwilligung oder Auftragsverarbeitung';

    -- 4. Gesperrter Dokumenttyp wird nie eingereiht, auch mit allen Voraussetzungen
    PERFORM immo_ai_agreement_save(jsonb_build_object('owner_id', v_o, 'provider_code', v_ext, 'agreement_kind', 'avv', 'transfer_basis_code', 'scc', 'signed_on', '2026-01-01', 'valid_from', '2026-01-01'));
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_ai_enqueue('extract', ARRAY[%s], jsonb_build_object('owner_id', %s, 'provider_code', %L))$q$, v_gesperrt, v_o, v_ext), 'IMMO_TYPE_BLOCKED');
    SELECT count(*) INTO v_n FROM ai_jobs_immo WHERE document_id = v_gesperrt;
    IF v_n <> 0 THEN RAISE EXCEPTION 'Gesperrter Typ eingereiht'; END IF;
    -- Dokument gesperrt (Einzelsperre) ebenso
    UPDATE documents_immo SET ai_allowed = false WHERE id = v_dok;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_ai_enqueue('extract', ARRAY[%s], jsonb_build_object('owner_id', %s, 'provider_code', %L))$q$, v_dok, v_o, v_ext), 'IMMO_TYPE_BLOCKED');
    UPDATE documents_immo SET ai_allowed = true WHERE id = v_dok;
    RAISE NOTICE 'OK 702.2 Gesperrter Dokumenttyp nie eingereiht';

    -- 5. Dokumenttyp mit zusätzlicher Bestätigung
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_ai_enqueue('extract', ARRAY[%s], jsonb_build_object('owner_id', %s, 'provider_code', %L))$q$, v_miet, v_o, v_ext), 'IMMO_EXTRA_CONFIRMATION_REQUIRED');
    v := immo_ai_enqueue('extract', ARRAY[v_miet], jsonb_build_object('owner_id', v_o, 'provider_code', v_ext, 'confirm_extra', true));
    v_job2 := (v ->> 'job_id')::bigint;
    IF v_job2 IS NULL THEN RAISE EXCEPTION 'Auftrag Mietvertrag: %', v; END IF;
    RAISE NOTICE 'OK 702.3 Zusätzliche Bestätigung verlangt';

    -- 6. Einreihen, Doppelklick liefert denselben Auftrag
    v := immo_ai_enqueue('extract', ARRAY[v_dok], jsonb_build_object('owner_id', v_o, 'provider_code', v_ext));
    v_job := (v ->> 'job_id')::bigint;
    IF (v ->> 'duplicate')::boolean THEN RAISE EXCEPTION 'Erster Auftrag als Dublette'; END IF;
    v := immo_ai_enqueue('extract', ARRAY[v_dok], jsonb_build_object('owner_id', v_o, 'provider_code', v_ext));
    IF (v ->> 'job_id')::bigint <> v_job OR NOT (v ->> 'duplicate')::boolean THEN RAISE EXCEPTION 'Doppelklick: %', v; END IF;
    IF (SELECT status_code FROM ai_jobs_immo WHERE id = v_job) <> 'queued' OR (SELECT consent_id FROM ai_jobs_immo WHERE id = v_job) IS NULL THEN RAISE EXCEPTION 'Auftragszustand'; END IF;
    RAISE NOTICE 'OK 702.4 Einreihen mit Einwilligungsbezug, Doppelklick';

    -- 7. Abholen: genau ein Arbeiter je Auftrag, Prompt und Schema aus Daten
    v := immo_ai_claim('w1', 10);
    IF jsonb_array_length(v -> 'jobs') <> 2 THEN RAISE EXCEPTION 'Abholen w1: %', v; END IF;
    IF (v -> 'jobs' -> 0 ->> 'prompt') IS NULL OR (v -> 'jobs' -> 0 -> 'schema') IS NULL THEN RAISE EXCEPTION 'Prompt/Schema fehlen'; END IF;
    v := immo_ai_claim('w2', 10);
    IF jsonb_array_length(v -> 'jobs') <> 0 THEN RAISE EXCEPTION 'Zweiter Arbeiter bekam bereits vergebene Aufträge: %', v; END IF;
    IF (SELECT locked_by FROM ai_jobs_immo WHERE id = v_job) <> 'w1' OR (SELECT status_code FROM ai_jobs_immo WHERE id = v_job) <> 'running' THEN RAISE EXCEPTION 'Sperre'; END IF;
    RAISE NOTICE 'OK 702.5 Abholen: ein Arbeiter je Auftrag';

    -- 8. Ergebnis: Auslesung als Vorschlag; Aufrufprotokoll ohne Klartext, mit Einwilligung und Vertrag
    v := immo_ai_finish(v_job2, jsonb_build_object('ok', true, 'response', jsonb_build_object('fields', jsonb_build_array(
            jsonb_build_object('key', 'contract_start', 'value', '2026-03-01', 'confidence', 0.97, 'page', 1, 'quote', 'Mietvertrag Beginn 01.03.2026')))),
         jsonb_build_object('model', 'claude-sonnet-5', 'input_tokens', 1000, 'output_tokens', 200, 'request_hash', 'abc123'));
    IF v ->> 'status_code' <> 'done' THEN RAISE EXCEPTION 'Abschluss: %', v; END IF;
    SELECT * INTO v_c FROM (SELECT to_jsonb(l) AS x FROM ai_call_logs_immo l WHERE l.job_id = v_job2 ORDER BY l.id DESC LIMIT 1) s;
    IF v_c IS NULL OR v_c -> 'x' IS NOT NULL THEN NULL; END IF;
    v_c := (SELECT to_jsonb(l) FROM ai_call_logs_immo l WHERE l.job_id = v_job2 ORDER BY l.id DESC LIMIT 1);
    IF v_c ->> 'status' <> 'ok' OR v_c ->> 'consent_scope_code' <> 'document_upload' OR v_c ->> 'agreement_id' IS NULL OR v_c ->> 'consent_id' IS NULL THEN RAISE EXCEPTION 'Aufrufprotokoll: %', v_c; END IF;
    IF v_c::text LIKE '%Beginn 01.03.2026%' THEN RAISE EXCEPTION 'Klartext im Aufrufprotokoll'; END IF;
    IF NOT EXISTS (SELECT 1 FROM ai_extraction_fields_immo f JOIN ai_extractions_immo e ON e.id = f.extraction_id WHERE e.job_id = v_job2 AND f.field_key = 'contract_start' AND f.decision_code = 'pending') THEN RAISE EXCEPTION 'Vorschlag fehlt'; END IF;
    RAISE NOTICE 'OK 702.6 Ergebnis als Vorschlag, Protokoll ohne Klartext';

    -- 9. Fehler mit Wiederholung: next_attempt_at in der Zukunft, nicht sofort wieder abholbar
    v := immo_ai_finish(v_job, jsonb_build_object('ok', false, 'error_code', 'PROVIDER_BUSY', 'retry', true), '{}'::jsonb);
    IF v ->> 'status_code' <> 'queued' OR (SELECT next_attempt_at FROM ai_jobs_immo WHERE id = v_job) <= now() THEN RAISE EXCEPTION 'Wiederholung: %', v; END IF;
    IF jsonb_array_length(immo_ai_claim('w1', 10) -> 'jobs') <> 0 THEN RAISE EXCEPTION 'Wiederholung zu früh abgeholt'; END IF;
    UPDATE ai_jobs_immo SET next_attempt_at = now() - interval '1 minute' WHERE id = v_job;
    v := immo_ai_claim('w1', 10);
    IF jsonb_array_length(v -> 'jobs') <> 1 OR (SELECT attempt FROM ai_jobs_immo WHERE id = v_job) <> 2 THEN RAISE EXCEPTION 'Zweiter Versuch: %', v; END IF;
    RAISE NOTICE 'OK 702.7 Wiederholung mit next_attempt_at';

    -- 10. Hängender Arbeiter: Auftrag wird wieder eingereiht
    UPDATE ai_jobs_immo SET locked_at = now() - interval '2 hours' WHERE id = v_job;
    v_n := immo_ai_requeue_stale(); IF v_n < 1 OR (SELECT status_code FROM ai_jobs_immo WHERE id = v_job) NOT IN ('queued', 'error') THEN RAISE EXCEPTION 'Requeue: % %', v_n, (SELECT to_jsonb(j) FROM ai_jobs_immo j WHERE id = v_job); END IF;
    RAISE NOTICE 'OK 702.8 Hängender Auftrag wird wieder eingereiht';

    -- 11. Widerruf nach dem Einreihen: beim Abholen wird nichts geliefert
    UPDATE ai_jobs_immo SET status_code = 'queued', attempt = 0, locked_at = NULL, locked_by = NULL, next_attempt_at = now() WHERE id = v_job;
    PERFORM immo_ai_consent_revoke((SELECT id FROM ai_consents_immo WHERE owner_id = v_o AND revoked_at IS NULL ORDER BY id DESC LIMIT 1), 'Widerruf im Test');
    v := immo_ai_claim('w3', 10);
    IF jsonb_array_length(v -> 'jobs') <> 0 OR (SELECT status_code FROM ai_jobs_immo WHERE id = v_job) <> 'awaiting_consent' THEN RAISE EXCEPTION 'Widerruf wirkt nicht: %', v; END IF;
    RAISE NOTICE 'OK 702.9 Widerruf stoppt die Lieferung';
END
$$;
ROLLBACK;
