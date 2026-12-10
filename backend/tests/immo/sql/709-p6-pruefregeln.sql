-- 709-p6-pruefregeln.sql: Paket 6, Prüfregeln der Gruppen AI, DOC, LET/LETTER, DISPATCH/DELIVERY und CLARIFICATION: jede Regel einmal ausgelöst und einmal in Ordnung
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.hits(p_fn text, p_id bigint, p_ctx jsonb DEFAULT '{}'::jsonb) RETURNS integer LANGUAGE plpgsql AS $f$
DECLARE v jsonb;
BEGIN
    EXECUTE format('SELECT %I($1, $2)', p_fn) INTO v USING p_id, p_ctx;
    RETURN jsonb_array_length(v);
END
$f$;
CREATE FUNCTION pg_temp.expect(p_label text, p_fn text, p_id bigint, p_want integer, p_ctx jsonb DEFAULT '{}'::jsonb) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE v integer := pg_temp.hits(p_fn, p_id, p_ctx);
BEGIN
    IF v <> p_want THEN RAISE EXCEPTION 'Regel % (%): % Befunde, erwartet %', p_fn, p_label, v, p_want; END IF;
END
$f$;
DO $$
DECLARE
    v_p integer; v_o integer; v_ext text; v_dok integer; v_job bigint; v_x bigint; v_b integer; v_u integer; v_bg integer; v_s integer; v_ci integer; v jsonb; v_c integer; v_t integer;
    v_com bigint; v_dis bigint; v_cl bigint; v_f bigint; v_tpl bigint; v_agr integer; v_dok2 integer; v_n integer; v_del integer; v_term bigint;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM settings_immo WHERE setting_code IN ('ai_enabled', 'default_region_code');
    INSERT INTO settings_immo (setting_code, value_text, valid_from) VALUES ('ai_enabled', 'true', DATE '2020-01-01'), ('default_region_code', 'DE-BB', DATE '2020-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Eigentümer Regeln (Test P6)', DATE '2020-01-01');
    INSERT INTO party_addresses_immo (party_id, address_type_code, street, zipcode, city, valid_from) VALUES (v_p, 'main', 'Regelstraße 1', '15344', 'Strausberg', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'P6-RG', 'Eigentümer RG', 'own', DATE '2020-01-01') RETURNING id INTO v_o;
    SELECT code INTO v_ext FROM ai_providers_immo WHERE is_external AND active ORDER BY sort, code LIMIT 1;
    PERFORM immo_ai_consent_accept(v_o, 'document_upload', false, 'Test');
    v := immo_ai_agreement_save(jsonb_build_object('owner_id', v_o, 'provider_code', v_ext, 'agreement_kind', 'avv', 'transfer_basis_code', 'scc', 'signed_on', '2026-01-01', 'valid_from', '2026-01-01'));
    v_agr := (SELECT id FROM ai_processing_agreements_immo WHERE owner_id = v_o ORDER BY id DESC LIMIT 1);

    -- AI: Auslesung eines externen Anbieters mit rechtskritischem Feld und einem Zitat, das im Text fehlt
    v_dok := (immo_document_register(jsonb_build_object('file_hash', repeat('b1', 32), 'title', 'Mietvertrag Regeln', 'document_type_code', 'lease_contract', 'owner_id', v_o,
                'text_content', 'Mietbeginn 01.03.2026'))->>'document_id')::integer;
    v := immo_ai_enqueue('extract', ARRAY[v_dok], jsonb_build_object('owner_id', v_o, 'provider_code', v_ext, 'confirm_extra', true));
    v_job := (v ->> 'job_id')::bigint;
    PERFORM immo_ai_claim('w1', 3);
    PERFORM immo_ai_finish(v_job, jsonb_build_object('ok', true, 'response', jsonb_build_object('fields', jsonb_build_array(
        jsonb_build_object('key', 'contract_start', 'value', '2026-03-01', 'confidence', 0.9, 'page', 1, 'quote', 'Mietbeginn 01.03.2026'),
        jsonb_build_object('key', 'signed_on', 'value', '2026-02-15', 'confidence', 0.9, 'page', 1, 'quote', 'steht nirgends im Text')))), jsonb_build_object('model', 'm'));
    SELECT id INTO v_x FROM ai_extractions_immo WHERE job_id = v_job;
    PERFORM pg_temp.expect('in Ordnung', 'immo_rule_ai_consent_missing', v_x, 0);
    PERFORM pg_temp.expect('in Ordnung', 'immo_rule_ai_agreement_missing', v_x, 0);
    PERFORM pg_temp.expect('in Ordnung', 'immo_rule_ai_personal_data_type_blocked', v_x, 0);
    PERFORM pg_temp.expect('in Ordnung', 'immo_rule_ai_legal_field_auto_accepted', v_x, 0);
    PERFORM pg_temp.expect('Zitat fehlt', 'immo_rule_ai_quote_not_found', v_x, 1);
    PERFORM pg_temp.expect('in Ordnung', 'immo_rule_ai_suggestion_unconfirmed_used', v_x, 0);
    PERFORM immo_ai_consent_revoke((SELECT id FROM ai_consents_immo WHERE owner_id = v_o AND revoked_at IS NULL ORDER BY id DESC LIMIT 1), 'Test');
    PERFORM pg_temp.expect('Widerruf', 'immo_rule_ai_consent_missing', v_x, 1);
    UPDATE ai_processing_agreements_immo SET valid_from = DATE '2019-01-01', valid_to = DATE '2019-12-31' WHERE id = v_agr;
    PERFORM pg_temp.expect('Vertrag abgelaufen', 'immo_rule_ai_agreement_missing', v_x, 1);
    UPDATE documents_immo SET ai_allowed = false WHERE id = v_dok;
    PERFORM pg_temp.expect('Dokument gesperrt', 'immo_rule_ai_personal_data_type_blocked', v_x, 1);
    UPDATE ai_extraction_fields_immo SET decision_code = 'accepted', decided_by = NULL WHERE extraction_id = v_x AND field_key = 'contract_start';
    PERFORM pg_temp.expect('kritisches Feld ohne Entscheider', 'immo_rule_ai_legal_field_auto_accepted', v_x, 1);
    UPDATE ai_extraction_fields_immo SET decided_by = 1119 WHERE extraction_id = v_x AND field_key = 'contract_start';
    PERFORM pg_temp.expect('Entscheider gesetzt', 'immo_rule_ai_legal_field_auto_accepted', v_x, 0);
    UPDATE ai_extraction_fields_immo SET apply_state_code = 'applied', decision_code = 'pending' WHERE extraction_id = v_x AND field_key = 'signed_on';
    PERFORM pg_temp.expect('übernommen ohne Bestätigung', 'immo_rule_ai_suggestion_unconfirmed_used', v_x, 1);
    -- über den Prüflauf der Plattform: die Regeln werden für den Entitätstyp ai_extraction gefunden
    v := immo_compliance_run('ai_extraction', v_x, 'manual');
    IF NOT EXISTS (SELECT 1 FROM compliance_findings_immo f JOIN compliance_rules_immo r ON r.id = f.rule_id WHERE f.subject_entity_type = 'ai_extraction' AND f.subject_entity_id = v_x AND r.code = 'AI-CONSENT-MISSING') THEN
        RAISE EXCEPTION 'Prüflauf liefert den Befund nicht: %', left(v::text, 300);
    END IF;
    RAISE NOTICE 'OK 709.1 KI-Regeln: Einwilligung, Vertrag, gesperrter Typ, rechtskritisches Feld, Zitat, unbestätigte Übernahme; Prüflauf findet sie';

    -- DOC: Aufbewahrung, Löschung, Prüfwert, Belegpaket
    UPDATE documents_immo SET contains_personal_data = true, retention_until = CURRENT_DATE - 1, legal_hold = false WHERE id = v_dok;
    PERFORM pg_temp.expect('Frist abgelaufen', 'immo_rule_doc_personal_data_retention', v_dok, 1);
    UPDATE documents_immo SET retention_until = CURRENT_DATE + 30 WHERE id = v_dok;
    PERFORM pg_temp.expect('Frist läuft', 'immo_rule_doc_personal_data_retention', v_dok, 0);
    PERFORM pg_temp.expect('nicht gelöscht', 'immo_rule_doc_retention_deletion_blocked', v_dok, 0);
    UPDATE documents_immo SET deleted_at = now() WHERE id = v_dok;
    PERFORM pg_temp.expect('gelöscht trotz Frist', 'immo_rule_doc_retention_deletion_blocked', v_dok, 1);
    UPDATE documents_immo SET deleted_at = NULL WHERE id = v_dok;
    v_dok2 := (immo_document_register(jsonb_build_object('file_hash', repeat('b2', 32), 'title', 'Abrechnung final', 'document_type_code', 'other', 'owner_id', v_o))->>'document_id')::integer;
    PERFORM pg_temp.expect('kein festgeschriebener Stand', 'immo_rule_doc_finalized_document_changed', v_dok2, 0);
    INSERT INTO generated_documents_immo (document_id, entity_type, entity_id, revision, content_hash, is_final) VALUES (v_dok2, 'document', v_dok2, 1, repeat('c', 64), true);
    PERFORM pg_temp.expect('Prüfwert weicht ab', 'immo_rule_doc_finalized_document_changed', v_dok2, 1);
    UPDATE generated_documents_immo SET content_hash = (SELECT file_hash FROM documents_immo WHERE id = v_dok2) WHERE document_id = v_dok2;
    PERFORM pg_temp.expect('Prüfwert gleich', 'immo_rule_doc_finalized_document_changed', v_dok2, 0);
    INSERT INTO buildings_immo (name, building_type_code, valid_from) VALUES ('Haus Regeln', 'apartment_building', DATE '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO billing_groups_immo (name, billing_group_type_code, valid_from) VALUES ('Abrechnungskreis Regeln', 'building', DATE '2020-01-01') RETURNING id INTO v_bg;
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (v_bg, v_b, DATE '2020-01-01');
    INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, period_from, period_to) VALUES (v_bg, (SELECT code FROM settlement_kinds_immo ORDER BY sort LIMIT 1), DATE '2025-01-01', DATE '2025-12-31') RETURNING id INTO v_s;
    INSERT INTO cost_items_immo (cost_type_code, building_id, title, period_from, period_to, amount_net, amount_gross) VALUES ('lighting_common', v_b, 'Allgemeinstrom 2025', DATE '2025-01-01', DATE '2025-12-31', 100, 119) RETURNING id INTO v_ci;
    PERFORM pg_temp.expect('Beleg fehlt', 'immo_rule_doc_evidence_missing_for_settlement', v_s, 1, jsonb_build_object('entity_type', 'settlement'));
    v := immo_settlement_evidence_package(v_s);
    IF v -> 'missing' -> 0 ->> 'name' <> 'Allgemeinstrom 2025' THEN RAISE EXCEPTION 'Belegpaket missing: %', v; END IF;
    PERFORM immo_document_link(v_dok2, 'cost_item', v_ci, 'evidence');
    PERFORM pg_temp.expect('Beleg vorhanden', 'immo_rule_doc_evidence_missing_for_settlement', v_s, 0, jsonb_build_object('entity_type', 'settlement'));
    RAISE NOTICE 'OK 709.2 Dokument-Regeln: Aufbewahrung, Löschsperre, Prüfwert, Belegpaket der Abrechnung';

    -- LET/LETTER: Schreiben
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, status_code, valid_from, term_type_code) VALUES ('lease_residential', 'Vertrag Regeln', v_o, 'active', DATE '2025-01-01', 'open_ended') RETURNING id INTO v_c;
    v_t := (SELECT id FROM parties_immo ORDER BY id DESC LIMIT 1);
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t, 'Mieter Regeln', DATE '2020-01-01');
    INSERT INTO party_addresses_immo (party_id, address_type_code, street, zipcode, city, valid_from) VALUES (v_t, 'main', 'Mieterweg 3', '15344', 'Strausberg', DATE '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_t, 'tenant', true, DATE '2025-01-01');
    v := immo_communication_draft(jsonb_build_object('body', '<p>Hallo <%tenant_name%> <%free_note%></p>', 'subject', 'Test', 'letter_type_code', 'circular', 'ai', true, 'entity', jsonb_build_object('contract_id', v_c)));
    v_com := (v ->> 'communication_id')::bigint;
    PERFORM pg_temp.expect('KI-Entwurf ungeprüft', 'immo_rule_let_ai_draft_reviewed', v_com, 1);
    PERFORM pg_temp.expect('Platzhalter offen', 'immo_rule_letter_placeholder_unresolved', v_com, 1);
    PERFORM immo_communication_update(jsonb_build_object('communication_id', v_com, 'ai_reviewed', true, 'body_html', '<p>Hallo Mieter</p>'));
    PERFORM immo_communication_update(jsonb_build_object('communication_id', v_com, 'ai_reviewed', true));
    PERFORM pg_temp.expect('geprüft', 'immo_rule_let_ai_draft_reviewed', v_com, 0);
    PERFORM pg_temp.expect('Platzhalter aufgelöst', 'immo_rule_letter_placeholder_unresolved', v_com, 0);
    -- Vorlage nicht rechtlich geprüft, Schreibenart rechtlich relevant
    v_tpl := immo_template_save(jsonb_build_object('code', 'p6_regel', 'name', 'Regelvorlage', 'letter_type_code', 'termination_landlord', 'subject', 'Kündigung', 'body', '<p>Wir kündigen.</p>'));
    v := immo_communication_draft(jsonb_build_object('template_id', v_tpl, 'entity', jsonb_build_object('contract_id', v_c)));
    v_term := (v ->> 'communication_id')::bigint;
    PERFORM pg_temp.expect('Vorlage ungeprüft', 'immo_rule_letter_template_not_reviewed', v_term, 1);
    PERFORM immo_template_review(v_tpl::integer, 'Rechtsanwalt Muster');
    PERFORM pg_temp.expect('Vorlage geprüft', 'immo_rule_letter_template_not_reviewed', v_term, 0);
    PERFORM pg_temp.expect('Kündigung ohne Widerspruchshinweis', 'immo_rule_letter_termination_missing_objection_notice', v_term, 1);
    v := immo_communication_draft(jsonb_build_object('template_code', 'termination_landlord', 'entity', jsonb_build_object('contract_id', v_c, 'owner_id', v_o)));
    PERFORM pg_temp.expect('Hinweis enthalten', 'immo_rule_letter_termination_missing_objection_notice', (v ->> 'communication_id')::bigint, 0);
    PERFORM immo_communication_update(jsonb_build_object('communication_id', (v ->> 'communication_id')::bigint, 'channel_code', 'email'));
    PERFORM pg_temp.expect('Schriftform, Kanal ohne Schriftform', 'immo_rule_letter_written_form_required', (v ->> 'communication_id')::bigint, 1);
    PERFORM immo_communication_update(jsonb_build_object('communication_id', (v ->> 'communication_id')::bigint, 'channel_code', 'hand_delivery'));
    PERFORM pg_temp.expect('Schriftform, Übergabe von Hand', 'immo_rule_letter_written_form_required', (v ->> 'communication_id')::bigint, 0);
    -- Hinweistext: nur, wenn die Einstellung ihn verlangt
    PERFORM pg_temp.expect('Einstellung aus', 'immo_rule_let_disclaimer_present', v_com, 0);
    RAISE NOTICE 'OK 709.3 Schreiben-Regeln: KI-Entwurf, Platzhalter, Vorlage geprüft, Widerspruchshinweis, Schriftform';

    -- DISPATCH/DELIVERY
    INSERT INTO dispatches_immo (entity_type, entity_id, settlement_id, contract_id, party_id, channel_code, status_code, recipient_name, recipient_address, deadline_date, sent_at, delivery_proof_code)
        VALUES ('settlement', v_s, v_s, v_c, v_t, 'post_manual', 'sent', 'Mieter Regeln', 'Mieterweg 3, 15344 Strausberg', DATE '2026-12-31', '2027-01-15T10:00:00+01', 'none') RETURNING id INTO v_dis;
    PERFORM pg_temp.expect('Anschrift vollständig', 'immo_rule_dispatch_address_incomplete', v_dis, 0);
    PERFORM pg_temp.expect('Nachweis fehlt bei Frist', 'immo_rule_dispatch_proof_missing_for_deadline_letter', v_dis, 1);
    PERFORM pg_temp.expect('Zugang nach der Frist', 'immo_rule_dispatch_settlement_after_deadline', v_dis, 1);
    PERFORM pg_temp.expect('Zugang nicht belegt', 'immo_rule_delivery_proof_missing', v_dis, 1);
    UPDATE dispatches_immo SET delivery_proof_code = 'witness_statement', sent_at = '2026-12-20T10:00:00+01', legal_receipt_at = '2026-12-21T00:00:00+01' WHERE id = v_dis;
    PERFORM pg_temp.expect('Nachweis vorhanden', 'immo_rule_dispatch_proof_missing_for_deadline_letter', v_dis, 0);
    PERFORM pg_temp.expect('Zugang vor der Frist', 'immo_rule_dispatch_settlement_after_deadline', v_dis, 0);
    PERFORM pg_temp.expect('Zugang belegt', 'immo_rule_delivery_proof_missing', v_dis, 0);
    -- zweite Versandzeile (Entwurf) für die Kanalprüfungen, weil die versendete unveränderlich ist
    INSERT INTO dispatches_immo (entity_type, entity_id, contract_id, party_id, channel_code, status_code, recipient_name, recipient_address)
        VALUES ('contract', v_c, v_c, v_t, 'email', 'draft', 'Mieter Regeln', 'Mieterweg 3, 15344 Strausberg') RETURNING id INTO v_del;
    PERFORM pg_temp.expect('E-Mail ohne Einwilligung', 'immo_rule_dispatch_email_without_consent', v_del, 1);
    PERFORM immo_party_channel_save(jsonb_build_object('party_id', v_t, 'channel_code', 'email', 'consent_status_code', 'given'));
    PERFORM pg_temp.expect('E-Mail mit Einwilligung', 'immo_rule_dispatch_email_without_consent', v_del, 0);
    PERFORM pg_temp.expect('Brief: keine E-Mail-Regel', 'immo_rule_dispatch_email_without_consent', v_dis, 0);
    UPDATE dispatches_immo SET channel_code = 'post_manual', recipient_address = 'x' WHERE id = v_del;
    PERFORM pg_temp.expect('Anschrift unvollständig', 'immo_rule_dispatch_address_incomplete', v_del, 1);
    v_dis := v_del;
    PERFORM pg_temp.expect('Anschrift aktuell', 'immo_rule_dispatch_tenant_address_outdated', v_dis, 0);
    UPDATE dispatches_immo SET recipient_address_id = (SELECT id FROM party_addresses_immo WHERE party_id = v_t ORDER BY id LIMIT 1) WHERE id = v_dis;
    UPDATE party_addresses_immo SET valid_to = CURRENT_DATE - 10 WHERE party_id = v_t;
    PERFORM pg_temp.expect('Anschrift beendet', 'immo_rule_dispatch_tenant_address_outdated', v_dis, 1);
    RAISE NOTICE 'OK 709.4 Versand-Regeln: Anschrift, Einwilligung, Nachweis, Frist, veraltete Anschrift';

    -- CLARIFICATION
    v_cl := immo_clarification_create(jsonb_build_object('entity_type', 'contract', 'entity_id', v_c, 'topic_code', 'data_conflict', 'question', 'Sperrfrage', 'answer_type_code', 'text', 'blocks_finalize', true));
    PERFORM pg_temp.expect('offen und sperrend', 'immo_rule_clarification_open_blocking', v_cl, 1);
    PERFORM pg_temp.expect('Sperre an der Sache', 'immo_rule_clarification_blocks_entity', v_c, 1, jsonb_build_object('entity_type', 'contract'));
    PERFORM pg_temp.expect('Sperre im Umfeld: Haus ohne Vertrag', 'immo_rule_clarification_blocks_entity', v_b, 0, jsonb_build_object('entity_type', 'building'));
    PERFORM immo_clarification_answer(v_cl, '"erledigt"'::jsonb);
    PERFORM pg_temp.expect('beantwortet', 'immo_rule_clarification_open_blocking', v_cl, 0);
    PERFORM pg_temp.expect('keine Sperre mehr', 'immo_rule_clarification_blocks_entity', v_c, 0, jsonb_build_object('entity_type', 'contract'));
    RAISE NOTICE 'OK 709.5 Klärungs-Regeln: sperrend offen, an der Sache, nach Antwort frei';

    -- Vollständigkeit: jede aktive Regel der Gruppen hat eine Regelfunktion
    SELECT count(*) INTO v_n FROM compliance_rules_immo r WHERE r.active AND r.code ~ '^(AI|DOC|LET|LETTER|DISPATCH|DELIVERY|CLARIFICATION)-' AND to_regprocedure(r.rule_function || '(bigint,jsonb)') IS NULL;
    IF v_n <> 0 THEN RAISE EXCEPTION '% Regeln ohne Funktion', v_n; END IF;
    RAISE NOTICE 'OK 709.6 Jede Regel der Gruppen hat ihre Regelfunktion';
END
$$;
ROLLBACK;
