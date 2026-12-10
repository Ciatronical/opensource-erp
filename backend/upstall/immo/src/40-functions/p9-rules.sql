-- ============================================================================
-- Zusammenführung Stufe 2 (merge2): Prüfregeln der Abrechnung, die nur Kopf- und Verbindungsdaten brauchen
-- Signatur wie in compliance_rules_immo.rule_function: (p_entity_id bigint, p_context jsonb) RETURNS jsonb, Rückgabe ein Array von Befunden.
-- Entität ist die Abrechnung (settlements_immo). Die Regeln, die den Rechenkern der Abrechnung brauchen (Schlüssel, Heizung, CO2, Kostenarten),
-- fehlen weiter, bis immo_settlement_calculate gebaut ist (siehe STATUS.md).
-- ============================================================================

-- Abrechnungszeitraum über zwölf Monate (§ 556 Abs. 3 Satz 1 BGB), Grenze aus dem Rechtsparameter
CREATE OR REPLACE FUNCTION immo_rule_settlement_period_over_12m(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE s settlements_immo%ROWTYPE; v_max integer;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_entity_id;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    v_max := immo_legal_num('immo.556.max_period_months', 'DE', s.period_to, '', s.owner_id)::integer;
    IF v_max IS NULL THEN RETURN '[]'::jsonb; END IF;
    IF s.period_to > (s.period_from + make_interval(months => v_max))::date - 1 THEN
        RETURN immo_p3_finding('Der Abrechnungszeitraum überschreitet die zulässige Länge von ' || v_max || ' Monaten',
            jsonb_build_object('settlement_id', s.id, 'period_from', s.period_from, 'period_to', s.period_to, 'max_months', v_max), s.id || ':' || s.period_from || ':' || s.period_to);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Abrechnung geht nach Ablauf der Frist zu oder ist nach Fristende noch nicht zugegangen (§ 556 Abs. 3 Satz 2 und 3 BGB); die Ausnahme
-- "Verspätung nicht zu vertreten" kann nur als bestätigte Abweichung festgehalten werden, deshalb ist der Befund eine Warnung mit Begründungspflicht.
CREATE OR REPLACE FUNCTION immo_rule_settlement_deadline_exceeded(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE s settlements_immo%ROWTYPE; t record; v_months integer; v_deadline date; v_res jsonb := '[]'::jsonb; v_asof date := COALESCE(immo_pj_date(p_context, 'as_of'), CURRENT_DATE);
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_entity_id;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    v_months := immo_legal_num('immo.556.settlement_deadline_months', 'DE', s.period_to, '', s.owner_id)::integer;
    IF v_months IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_deadline := (s.period_to + make_interval(months => v_months))::date;
    FOR t IN SELECT st.id, st.contract_id, st.delivered_on, immo_p1_usage_class(st.contract_id) AS usage FROM settlement_tenants_immo st JOIN recipient_kinds_immo rk ON rk.code = st.recipient_kind_code AND NOT rk.is_landlord_side
              WHERE st.settlement_id = s.id AND st.contract_id IS NOT NULL ORDER BY st.id LOOP
        -- importierte Alt-Abrechnung: ohne Zustelldatum unbekannt (Klärungspunkt statt Befund); nur belegt verspätet ist ein Befund
        IF (t.delivered_on IS NOT NULL AND t.delivered_on > v_deadline) OR (t.delivered_on IS NULL AND v_asof > v_deadline AND NOT COALESCE(s.is_imported, false)) THEN
            v_res := v_res || immo_p3_finding('Die Abrechnung für ' || COALESCE(immo_label_contract(t.contract_id), 'den Mieter') || ' ist nach Ablauf der Frist (' || immo_fmt_date(v_deadline) || ') zugegangen oder noch nicht zugegangen; Nachforderungen sind bei Wohnraum ausgeschlossen, es sei denn, der Vermieter hat die Verspätung nicht zu vertreten',
                jsonb_build_object('settlement_id', s.id, 'settlement_tenant_id', t.id, 'contract_id', t.contract_id, 'deadline', v_deadline, 'delivered_on', t.delivered_on), s.id || ':' || t.id || ':' || v_deadline,
                CASE WHEN t.usage IN ('residential', 'mixed') AND NOT COALESCE(s.is_imported, false) THEN NULL ELSE 'info' END);
        END IF;
    END LOOP;
    RETURN v_res;
END
$$;

-- Erinnerung vor Ablauf der Zustellfrist (Vorlauf aus der Prüfregel settlement_deadline_soon in Monaten)
CREATE OR REPLACE FUNCTION immo_rule_settlement_deadline_soon(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE s settlements_immo%ROWTYPE; v_months integer; v_lead numeric; v_deadline date; v_asof date := COALESCE(immo_pj_date(p_context, 'as_of'), CURRENT_DATE); v_open integer;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_entity_id;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    v_months := immo_legal_num('immo.556.settlement_deadline_months', 'DE', s.period_to, '', s.owner_id)::integer;
    SELECT r.threshold_value INTO v_lead FROM plausibility_rules_immo r WHERE r.code = 'settlement_deadline_soon' AND r.is_active ORDER BY r.valid_from DESC LIMIT 1;
    IF v_months IS NULL OR v_lead IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_deadline := (s.period_to + make_interval(months => v_months))::date;
    IF COALESCE(s.is_imported, false) THEN RETURN '[]'::jsonb; END IF;
    SELECT count(*) INTO v_open FROM settlement_tenants_immo st WHERE st.settlement_id = s.id AND st.delivered_on IS NULL;
    IF v_open > 0 AND v_asof <= v_deadline AND v_asof >= (v_deadline - make_interval(months => v_lead::integer))::date THEN
        RETURN immo_p3_finding('Die Zustellfrist der ' || immo_label_settlement(s.id) || ' endet am ' || immo_fmt_date(v_deadline) || '; noch nicht zugestellt: ' || v_open,
            jsonb_build_object('settlement_id', s.id, 'deadline', v_deadline, 'not_delivered', v_open), s.id || ':' || v_deadline);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Umbuchungen zwischen Mietern: je Paar (pair_key) muss die Summe null ergeben (Prüfung zusätzlich zum Trigger bei Altbeständen)
CREATE OR REPLACE FUNCTION immo_rule_adjustment_zero_sum_unbalanced(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE a record; v_res jsonb := '[]'::jsonb;
BEGIN
    FOR a IN SELECT pair_key, sum(amount) AS total FROM settlement_adjustments_immo WHERE settlement_id = p_entity_id AND pair_key IS NOT NULL GROUP BY pair_key HAVING abs(sum(amount)) > 0.004 LOOP
        v_res := v_res || immo_p3_finding('Die Umbuchung ' || a.pair_key || ' ergibt nicht null (Summe ' || immo_fmt_money(a.total) || ')',
            jsonb_build_object('settlement_id', p_entity_id, 'pair_key', a.pair_key, 'sum', a.total), p_entity_id || ':' || a.pair_key);
    END LOOP;
    RETURN v_res;
END
$$;

-- Umbuchung oder Korrektur ohne vertragliche Grundlage (Hinweis)
CREATE OR REPLACE FUNCTION immo_rule_adjustment_without_basis(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE a record; v_res jsonb := '[]'::jsonb;
BEGIN
    FOR a IN SELECT id, amount FROM settlement_adjustments_immo WHERE settlement_id = p_entity_id AND immo_blank(contract_basis) ORDER BY id LOOP
        v_res := v_res || immo_p3_finding('Die Handkorrektur über ' || immo_fmt_money(a.amount) || ' nennt keine vertragliche Grundlage',
            jsonb_build_object('settlement_id', p_entity_id, 'adjustment_id', a.id, 'amount', a.amount), p_entity_id || ':' || a.id);
    END LOOP;
    RETURN v_res;
END
$$;

-- Hochgerechnete oder geschätzte Werte: Kennzeichnung im Ausdruck erforderlich (Hinweis)
CREATE OR REPLACE FUNCTION immo_rule_settlement_estimated_values(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_n integer;
BEGIN
    SELECT count(*) INTO v_n FROM settlement_cost_totals_immo WHERE settlement_id = p_entity_id AND COALESCE(is_estimated, false);
    IF v_n > 0 THEN
        RETURN immo_p3_finding('Bei ' || v_n || ' Kostenart(en) beruhen Werte auf Schätzung oder Hochrechnung; im Ausdruck kennzeichnen',
            jsonb_build_object('settlement_id', p_entity_id, 'cost_types', v_n), p_entity_id::text);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Formale Mindestangaben (BGH): je Kostenart Gesamtkosten und erläuterter Schlüssel, je Mieter Anteil und Vorauszahlung
CREATE OR REPLACE FUNCTION immo_rule_settlement_formal_content(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE c record; v_res jsonb := '[]'::jsonb; v_t integer;
BEGIN
    FOR c IN SELECT t.id, t.cost_type_code FROM settlement_cost_totals_immo t WHERE t.settlement_id = p_entity_id AND (t.gross_total IS NULL OR immo_blank(t.key_text))
                AND (COALESCE(t.gross_total, 0) <> 0 OR EXISTS (SELECT 1 FROM settlement_lines_immo l WHERE l.settlement_id = t.settlement_id AND l.cost_type_code = t.cost_type_code AND l.amount <> 0)) ORDER BY t.id LOOP
        v_res := v_res || immo_p3_finding('Kostenart ' || COALESCE((SELECT ct.name FROM cost_types_immo ct WHERE ct.code = c.cost_type_code), c.cost_type_code) || ': Gesamtkosten oder erläuterter Verteilerschlüssel fehlen',
            jsonb_build_object('settlement_id', p_entity_id, 'cost_type_code', c.cost_type_code), p_entity_id || ':' || c.id);
    END LOOP;
    SELECT count(*) INTO v_t FROM settlement_tenants_immo st JOIN recipient_kinds_immo rk ON rk.code = st.recipient_kind_code AND NOT rk.is_landlord_side
     WHERE st.settlement_id = p_entity_id AND (st.total_costs IS NULL OR st.prepay_used IS NULL);
    IF v_t > 0 THEN
        v_res := v_res || immo_p3_finding(v_t || ' Mieterzeile(n) ohne Kostenanteil oder angerechnete Vorauszahlung',
            jsonb_build_object('settlement_id', p_entity_id, 'tenants', v_t), p_entity_id || ':tenants');
    END IF;
    RETURN v_res;
END
$$;

COMMENT ON FUNCTION immo_rule_settlement_period_over_12m(bigint, jsonb) IS 'Regel: Abrechnungszeitraum länger als der Rechtsparameter immo.556.max_period_months (zwölf Monate)';
COMMENT ON FUNCTION immo_rule_settlement_deadline_exceeded(bigint, jsonb) IS 'Regel: Abrechnung nach Ablauf der Zwölfmonatsfrist zugegangen oder noch nicht zugegangen (§ 556 Abs. 3 BGB); Ausnahme nur als bestätigte Abweichung';
COMMENT ON FUNCTION immo_rule_settlement_deadline_soon(bigint, jsonb) IS 'Regel: Zustellfrist der Abrechnung läuft im Vorlauf ab und es gibt noch nicht zugestellte Mieterzeilen';
COMMENT ON FUNCTION immo_rule_adjustment_zero_sum_unbalanced(bigint, jsonb) IS 'Regel: Handkorrekturen eines Paares ergeben nicht null';
COMMENT ON FUNCTION immo_rule_adjustment_without_basis(bigint, jsonb) IS 'Regel: Handkorrektur ohne vertragliche Grundlage';
COMMENT ON FUNCTION immo_rule_settlement_estimated_values(bigint, jsonb) IS 'Regel: Kostenarten mit geschätzten oder hochgerechneten Werten (Kennzeichnung im Ausdruck)';
COMMENT ON FUNCTION immo_rule_settlement_formal_content(bigint, jsonb) IS 'Regel: formale Mindestangaben der Abrechnung (Gesamtkosten, Schlüssel mit Erläuterung, Anteil, Vorauszahlung)';
