-- ============================================================================
-- Paket 1 (Teil i): API-Hüllen der Abrechnung (jsonb nach jsonb, über immo_api)
-- Jede Hülle prüft zuerst Recht und Geltungsbereich, liest Eingaben nur über immo_pj_* und gibt nie einen Rohfehler zurück.
-- ============================================================================

-- Geltungsbereich einer Anfrage aus den Verweisen der Nutzlast: kind = settlement | tenant | group | cost_item | objection | owner
-- Kostenposten ohne Haus oder Grundstück (nur Abrechnungskreis) gelten im Bereich des Eigentümers des Kreises.
CREATE OR REPLACE FUNCTION immo_p1i_scope(p jsonb, p_kind text) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_id bigint; v_scope jsonb := '{}'::jsonb; v_group integer; v_owner integer; v_b integer; v_pl integer; v_u integer;
BEGIN
    CASE p_kind
        WHEN 'settlement' THEN
            v_id := immo_pj_int(p, 'settlement_id');
            RETURN immo_entity_scope('settlement', v_id);
        WHEN 'tenant' THEN
            v_id := immo_pj_int(p, 'settlement_tenant_id');
            RETURN immo_entity_scope('settlement', (SELECT t.settlement_id FROM settlement_tenants_immo t WHERE t.id = v_id));
        WHEN 'objection' THEN
            v_id := immo_pj_int(p, 'objection_id');
            RETURN immo_entity_scope('settlement', (SELECT t.settlement_id FROM settlement_objections_immo o JOIN settlement_tenants_immo t ON t.id = o.settlement_tenant_id WHERE o.id = v_id));
        WHEN 'owner' THEN
            RETURN jsonb_strip_nulls(jsonb_build_object('owner_id', immo_pj_int(p, 'owner_id')));
        WHEN 'group' THEN
            v_group := immo_pj_int(p, 'billing_group_id');
            SELECT g.owner_id INTO v_owner FROM billing_groups_immo g WHERE g.id = v_group;
            RETURN jsonb_strip_nulls(jsonb_build_object('owner_id', v_owner));
        WHEN 'cost_item' THEN
            v_id := immo_pj_int(p, 'id');
            IF v_id IS NOT NULL AND EXISTS (SELECT 1 FROM cost_items_immo c WHERE c.id = v_id) THEN
                SELECT c.billing_group_id, c.building_id, c.plot_id, c.unit_id INTO v_group, v_b, v_pl, v_u FROM cost_items_immo c WHERE c.id = v_id;
            ELSE
                v_group := immo_pj_int(p, 'billing_group_id'); v_b := immo_pj_int(p, 'building_id'); v_pl := immo_pj_int(p, 'plot_id'); v_u := immo_pj_int(p, 'unit_id');
            END IF;
            IF v_b IS NULL AND v_u IS NOT NULL THEN SELECT u.building_id INTO v_b FROM units_immo u WHERE u.id = v_u; END IF;
            IF v_group IS NOT NULL THEN SELECT g.owner_id INTO v_owner FROM billing_groups_immo g WHERE g.id = v_group; END IF;
            RETURN jsonb_strip_nulls(jsonb_build_object('owner_id', v_owner, 'building_id', v_b, 'plot_id', v_pl));
        ELSE
            RETURN '{}'::jsonb;
    END CASE;
END
$$;

-- Recht und Geltungsbereich: jeder Verweis des Geltungsbereichs (Eigentümer, Haus, Grundstück) muss einzeln erlaubt sein; ein erlaubter Verweis macht keinen fremden erlaubt
CREATE OR REPLACE FUNCTION immo_p1i_check(p_action text, p_scope jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE k text; v_any boolean := false;
BEGIN
    IF p_scope IS NULL OR jsonb_typeof(p_scope) <> 'object' THEN p_scope := '{}'::jsonb; END IF;
    FOREACH k IN ARRAY ARRAY['owner_id', 'building_id', 'plot_id'] LOOP
        IF p_scope ->> k IS NOT NULL THEN v_any := true; PERFORM immo_api_check(p_action, jsonb_build_object(k, p_scope -> k)); END IF;
    END LOOP;
    IF NOT v_any THEN PERFORM immo_api_check(p_action, '{}'::jsonb); END IF;
END
$$;
COMMENT ON FUNCTION immo_p1i_check(text, jsonb) IS 'Prüft Recht und Geltungsbereich einer Abrechnungs-Aktion für jeden Verweis (Eigentümer, Haus, Grundstück) einzeln';

-- Eine Nutzlast, die kein Objekt ist, wird einheitlich abgelehnt
CREATE OR REPLACE FUNCTION immo_p1i_object(p jsonb) RETURNS void LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN PERFORM immo_raise('param', 'Die Eingabe muss ein Objekt sein', jsonb_build_object('field', 'payload')); END IF;
END
$$;

-- Pflichtangabe Zahl
CREATE OR REPLACE FUNCTION immo_p1i_need_int(p jsonb, p_key text) RETURNS integer LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v integer := immo_pj_int(p, p_key);
BEGIN
    IF v IS NULL THEN PERFORM immo_raise('param', 'Eine Pflichtangabe fehlt', jsonb_build_object('field', p_key)); END IF;
    RETURN v;
END
$$;

-- ----- Lesen ---------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_suggest_settlement_period(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.read', immo_p1i_scope(p, 'group'));
    RETURN immo_api_wrap(immo_settlement_suggest_period(immo_p1i_need_int(p, 'billing_group_id'), COALESCE(immo_pj_text(p, 'settlement_kind_code'), 'operating_costs'), immo_pj_int(p, 'year')), 'period');
END $$;

CREATE OR REPLACE FUNCTION immo_api_get_cost_overview(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.read', immo_p1i_scope(p, 'group'));
    RETURN immo_api_wrap(immo_settlement_cost_overview(p), 'overview');
END $$;

CREATE OR REPLACE FUNCTION immo_api_get_settlement_precheck(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.read', immo_p1i_scope(p, 'settlement'));
    RETURN immo_api_wrap(immo_settlement_precheck(immo_p1i_need_int(p, 'settlement_id')), 'precheck');
END $$;

CREATE OR REPLACE FUNCTION immo_api_get_settlement(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.read', immo_p1i_scope(p, 'settlement'));
    RETURN immo_api_wrap(immo_settlement_get(p), 'settlement');
END $$;

CREATE OR REPLACE FUNCTION immo_api_get_settlement_cockpit(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.read', immo_p1i_scope(p, 'owner'));
    RETURN immo_api_wrap(immo_settlement_cockpit(p), 'cockpit');
END $$;

CREATE OR REPLACE FUNCTION immo_api_get_settlement_sheet(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_t integer;
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.read', immo_p1i_scope(p, 'settlement'));
    v_t := immo_pj_int(p, 'settlement_tenant_id');
    IF v_t IS NOT NULL AND NOT EXISTS (SELECT 1 FROM settlement_tenants_immo t WHERE t.id = v_t AND t.settlement_id = immo_pj_int(p, 'settlement_id')) THEN
        PERFORM immo_raise('not_found', 'Mieterzeile nicht gefunden', jsonb_build_object('settlement_tenant_id', v_t));
    END IF;
    RETURN immo_api_wrap(immo_settlement_sheet(immo_p1i_need_int(p, 'settlement_id'), v_t), 'sheet');
END $$;

CREATE OR REPLACE FUNCTION immo_api_get_settlement_form_check(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.read', immo_p1i_scope(p, 'tenant'));
    RETURN immo_api_wrap(immo_settlement_form_check(immo_p1i_need_int(p, 'settlement_tenant_id')), 'form_check');
END $$;

CREATE OR REPLACE FUNCTION immo_api_get_settlement_evidence(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.read', immo_p1i_scope(p, 'settlement'));
    RETURN immo_api_wrap(immo_settlement_evidence_for_tenant(p), 'evidence');
END $$;

CREATE OR REPLACE FUNCTION immo_api_get_settlement_deadlines(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.read', immo_p1i_scope(p, 'settlement'));
    RETURN immo_api_wrap(immo_settlement_deadlines(p), 'deadlines');
END $$;

-- Vergleich: beide Abrechnungen müssen im Geltungsbereich liegen
CREATE OR REPLACE FUNCTION immo_api_compare_settlements(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.read', immo_p1i_scope(p, 'settlement'));
    IF immo_pj_int(p, 'other_settlement_id') IS NOT NULL THEN
        PERFORM immo_p1i_check('settlement.read', immo_p1i_scope(jsonb_build_object('settlement_id', immo_pj_int(p, 'other_settlement_id')), 'settlement'));
    END IF;
    RETURN immo_api_wrap(immo_settlement_compare(p), 'comparison');
END $$;

-- ----- Anlegen und Kosten --------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_create_settlement(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.calculate', immo_p1i_scope(p, 'group'));
    RETURN immo_api_wrap(immo_settlement_create(p), 'settlement');
END $$;

CREATE OR REPLACE FUNCTION immo_api_create_settlement_year(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.calculate', immo_p1i_scope(p, 'owner'));
    RETURN immo_api_wrap(immo_settlement_create_year(p), 'year_run');
END $$;

CREATE OR REPLACE FUNCTION immo_api_save_cost_item(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('cost.write', immo_p1i_scope(p, 'cost_item'));
    RETURN immo_api_wrap(immo_cost_item_save(p), 'cost_item');
END $$;

CREATE OR REPLACE FUNCTION immo_api_delete_cost_item(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('cost.write', immo_p1i_scope(p, 'cost_item'));
    RETURN immo_api_wrap(immo_cost_item_delete(immo_p1i_need_int(p, 'id')), 'deleted');
END $$;

CREATE OR REPLACE FUNCTION immo_api_cost_item_from_ap(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('cost.write', immo_p1i_scope(p, 'cost_item'));
    RETURN immo_api_wrap(immo_cost_item_from_ap(p), 'cost_item');
END $$;

CREATE OR REPLACE FUNCTION immo_api_cost_item_from_proposal(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_owner integer;
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('cost.write', immo_p1i_scope(p, 'cost_item'));
    -- die Auslesung gehört über ihr Dokument zu einem Eigentümer: auch dieser muss im Geltungsbereich liegen
    FOR v_owner IN SELECT DISTINCT d.owner_id FROM ai_extractions_immo e JOIN documents_immo d ON d.id = e.document_id
                    WHERE e.id = immo_pj_bigint(p, 'extraction_id') AND d.owner_id IS NOT NULL LOOP
        PERFORM immo_p1i_check('cost.write', jsonb_build_object('owner_id', v_owner));
    END LOOP;
    RETURN immo_api_wrap(immo_cost_item_from_proposal(p), 'cost_item');
END $$;

-- ----- Berechnen, prüfen, festschreiben ------------------------------------------------------------------------------
-- Vorschlag § 560 Abs. 4 BGB: lesen, mit apply = true schreiben (dann Recht zum Berechnen)
CREATE OR REPLACE FUNCTION immo_api_get_prepayment_proposal(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p);
    PERFORM immo_p1i_check(CASE WHEN immo_pj_bool(p, 'apply', false) THEN 'settlement.calculate' ELSE 'settlement.read' END, immo_p1i_scope(p, 'settlement'));
    RETURN immo_api_wrap(immo_settlement_prepay_proposal(p), 'proposal');
END $$;

CREATE OR REPLACE FUNCTION immo_api_review_settlement(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.calculate', immo_p1i_scope(p, 'settlement'));
    RETURN immo_api_wrap(immo_settlement_review(immo_p1i_need_int(p, 'settlement_id')), 'review');
END $$;

-- Vorschau: mit save = true wird sie gespeichert (Recht zum Berechnen), sonst nur gelesen
CREATE OR REPLACE FUNCTION immo_api_forecast_settlement(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p);
    PERFORM immo_p1i_check(CASE WHEN immo_pj_bool(p, 'save', false) THEN 'settlement.calculate' ELSE 'settlement.read' END, immo_p1i_scope(p, 'group'));
    RETURN immo_api_wrap(immo_settlement_forecast(p), 'forecast');
END $$;

-- Festschreiben: {settlement_id, confirmations?: [{finding_id, reason}]}; der Benutzer ist der angemeldete Mitarbeiter
CREATE OR REPLACE FUNCTION immo_api_finalize_settlement(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_conf jsonb := COALESCE(p -> 'confirmations', '[]'::jsonb);
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.finalize', immo_p1i_scope(p, 'settlement'));
    IF jsonb_typeof(v_conf) <> 'array' THEN PERFORM immo_raise('param', 'Die Bestätigungen müssen eine Liste sein', jsonb_build_object('field', 'confirmations')); END IF;
    RETURN immo_api_wrap(immo_settlement_finalize(immo_p1i_need_int(p, 'settlement_id'), immo_current_employee(), v_conf), 'finalized');
END $$;

CREATE OR REPLACE FUNCTION immo_api_new_settlement_version(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.reopen', immo_p1i_scope(p, 'settlement'));
    RETURN immo_api_wrap(immo_settlement_new_version(immo_p1i_need_int(p, 'settlement_id'), immo_pj_text(p, 'reason'), COALESCE(p -> 'opts', '{}'::jsonb)), 'version');
END $$;

CREATE OR REPLACE FUNCTION immo_api_cancel_settlement(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.reopen', immo_p1i_scope(p, 'settlement'));
    RETURN immo_api_wrap(immo_settlement_cancel(immo_p1i_need_int(p, 'settlement_id'), immo_pj_text(p, 'reason'), immo_current_employee()), 'cancelled');
END $$;

-- ----- Zustellung, Einwendung, Abschluss -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_record_settlement_delivery(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.send', immo_p1i_scope(p, 'tenant'));
    RETURN immo_api_wrap(immo_settlement_record_delivery(p), 'delivery');
END $$;

CREATE OR REPLACE FUNCTION immo_api_excuse_settlement_deadline(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.finalize', immo_p1i_scope(p, 'tenant'));
    RETURN immo_api_wrap(immo_settlement_deadline_excuse(immo_p1i_need_int(p, 'settlement_tenant_id'), immo_pj_text(p, 'reason')), 'excuse');
END $$;

CREATE OR REPLACE FUNCTION immo_api_save_settlement_objection(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.send', immo_p1i_scope(p, 'tenant'));
    RETURN immo_api_wrap(immo_settlement_objection_save(p), 'objection');
END $$;

CREATE OR REPLACE FUNCTION immo_api_set_settlement_objection_status(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.send', immo_p1i_scope(p, 'objection'));
    RETURN immo_api_wrap(immo_settlement_objection_status(p), 'objection');
END $$;

CREATE OR REPLACE FUNCTION immo_api_close_settlement(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.send', immo_p1i_scope(p, 'settlement'));
    RETURN immo_api_wrap(immo_settlement_close(immo_p1i_need_int(p, 'settlement_id')), 'closed');
END $$;

COMMENT ON FUNCTION immo_api_suggest_settlement_period(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Zeitraumvorschlag für die Abrechnung eines Kreises; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_get_cost_overview(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Kostenübersicht je Kreis mit Vorjahresvergleich, Ausreißern und fehlenden Kostenarten; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_get_settlement_precheck(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Vollständigkeitsprüfung vor der Berechnung; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_get_settlement(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Abrechnung mit Kopf, Summen und Mieterzeilen lesen; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_get_settlement_cockpit(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Übersicht je Eigentümer und Jahr mit Status und Fristampel; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_get_settlement_sheet(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Mieterblatt mit allen Pflichtbestandteilen für den Ausdruck; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_get_settlement_form_check(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Formprüfung der Mieterabrechnung; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_get_settlement_evidence(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Belegeinsicht je Kostenart mit Schwärzungskennzeichen; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_get_settlement_deadlines(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Fristampel je Mieter (Abrechnungsfrist, Zugang, Einwendung, Verjährung); prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_compare_settlements(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Vergleich zweier Abrechnungen oder Fassungen; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_create_settlement(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Abrechnung für einen Kreis und Zeitraum anlegen; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_create_settlement_year(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Jahreslauf: Abrechnungen für alle Kreise eines Eigentümers anlegen; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_save_cost_item(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Kostenposition speichern; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_delete_cost_item(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Kostenposition löschen; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_cost_item_from_ap(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Kostenposition aus einer Eingangsrechnung übernehmen; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_cost_item_from_proposal(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Kostenposition aus einem Belegvorschlag übernehmen; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_get_prepayment_proposal(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Vorschlag neue Vorauszahlung nach § 560 Abs. 4 BGB; mit apply wird er auf die Mieterzeilen geschrieben; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_review_settlement(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Berechnete Abrechnung als geprüft markieren; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_forecast_settlement(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Vorschau der Abrechnung mitten im Jahr; mit save wird sie gespeichert; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_finalize_settlement(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Abrechnung festschreiben (Tor, Momentaufnahme, Sollstellung, Fristen); prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_new_settlement_version(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Neue Fassung einer festgeschriebenen Abrechnung mit Begründung; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_cancel_settlement(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Abrechnung stornieren; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_record_settlement_delivery(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Zustellung an den Mieter erfassen und Frist prüfen; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_excuse_settlement_deadline(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Verspätung als nicht zu vertreten bestätigen; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_save_settlement_objection(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Einwendung des Mieters erfassen; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_set_settlement_objection_status(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Status einer Einwendung führen; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_api_close_settlement(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Abrechnung abschließen; prüft zuerst Recht und Geltungsbereich';
COMMENT ON FUNCTION immo_p1i_scope(jsonb, text) IS 'Leitet den Geltungsbereich (Eigentümer, Haus, Grundstück) einer API-Anfrage der Abrechnung aus den Verweisen der Nutzlast ab';
COMMENT ON FUNCTION immo_p1i_object(jsonb) IS 'Lehnt Nutzlasten ab, die kein JSON-Objekt sind';
COMMENT ON FUNCTION immo_p1i_need_int(jsonb, text) IS 'Liest eine Pflichtangabe als ganze Zahl oder meldet IMMO_PARAM';
