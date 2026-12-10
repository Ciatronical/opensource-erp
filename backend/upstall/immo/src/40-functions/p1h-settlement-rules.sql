-- ============================================================================
-- Paket 1 (Teil h): Prüfregeln des Abrechnungslebenszyklus
-- Signatur wie in compliance_rules_immo.rule_function: (p_entity_id bigint, p_context jsonb) RETURNS jsonb
-- Rückgabe: Array von Befunden; leeres Array = in Ordnung oder nicht prüfbar (fehlende Stammdaten werden nie als Verstoß gewertet).
-- Keine Rechtswerte im Code: Fristen und Schwellen kommen aus Rechtsparametern und Einstellungen.
-- ============================================================================

-- Kostensprung einer Kostenposition gegenüber dem Vorjahr (Schwelle: Einstellung warn_cost_jump_pct; Vergleich je Kostenart und Zuordnung)
CREATE OR REPLACE FUNCTION immo_rule_cost_jump_vs_prior_year(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c cost_items_immo%ROWTYPE; v_owner integer; v_thr numeric; v_cur numeric; v_prior numeric; v_pct numeric; v_pf date; v_pt date;
BEGIN
    SELECT * INTO c FROM cost_items_immo WHERE id = p_entity_id;
    IF NOT FOUND OR c.status_code = 'void' THEN RETURN '[]'::jsonb; END IF;
    IF c.billing_group_id IS NOT NULL THEN SELECT g.owner_id INTO v_owner FROM billing_groups_immo g WHERE g.id = c.billing_group_id; END IF;
    BEGIN
        v_thr := immo_setting_num('warn_cost_jump_pct', v_owner, NULL, c.period_to);
    EXCEPTION WHEN OTHERS THEN
        RETURN '[]'::jsonb;
    END;
    IF v_thr IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_pf := (c.period_from - interval '1 year')::date; v_pt := (c.period_to - interval '1 year')::date;
    SELECT COALESCE(sum(COALESCE(x.amount_gross, x.amount_net) * (LEAST(x.period_to, c.period_to) - GREATEST(x.period_from, c.period_from) + 1)::numeric / (x.period_to - x.period_from + 1)), 0)
      INTO v_cur
      FROM cost_items_immo x
     WHERE x.cost_type_code = c.cost_type_code AND x.status_code = 'confirmed' AND x.period_from <= c.period_to AND x.period_to >= c.period_from
       AND x.billing_group_id IS NOT DISTINCT FROM c.billing_group_id AND x.building_id IS NOT DISTINCT FROM c.building_id
       AND x.plot_id IS NOT DISTINCT FROM c.plot_id AND x.unit_id IS NOT DISTINCT FROM c.unit_id;
    SELECT COALESCE(sum(COALESCE(x.amount_gross, x.amount_net) * (LEAST(x.period_to, v_pt) - GREATEST(x.period_from, v_pf) + 1)::numeric / (x.period_to - x.period_from + 1)), 0)
      INTO v_prior
      FROM cost_items_immo x
     WHERE x.cost_type_code = c.cost_type_code AND x.status_code = 'confirmed' AND x.period_from <= v_pt AND x.period_to >= v_pf
       AND x.billing_group_id IS NOT DISTINCT FROM c.billing_group_id AND x.building_id IS NOT DISTINCT FROM c.building_id
       AND x.plot_id IS NOT DISTINCT FROM c.plot_id AND x.unit_id IS NOT DISTINCT FROM c.unit_id;
    IF v_prior = 0 THEN RETURN '[]'::jsonb; END IF;
    v_pct := (v_cur - v_prior) / abs(v_prior) * 100;
    IF abs(v_pct) > v_thr THEN
        RETURN immo_p3_finding('Die Kosten der Kostenart ' || COALESCE((SELECT t.name FROM cost_types_immo t WHERE t.code = c.cost_type_code), c.cost_type_code) || ' weichen um ' || round(v_pct, 1)
                   || ' Prozent vom Vorjahr ab (Schwelle ' || v_thr || ' Prozent); Preisvergleich dokumentieren',
            jsonb_build_object('cost_item_id', c.id, 'cost_type_code', c.cost_type_code, 'amount', round(v_cur, 2), 'prior_amount', round(v_prior, 2), 'change_pct', round(v_pct, 1), 'threshold_pct', v_thr),
            c.id || ':' || c.cost_type_code || ':' || c.period_from);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Hauswartkosten (Betriebskostenverordnung Nr. 14 aus der Kostenart) und eine zweite Kostenposition mit derselben Rechnung (Lieferant und Rechnungsnummer oder Buchungszeile) und gleichem Betrag
CREATE OR REPLACE FUNCTION immo_rule_hauswart_double_count(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c cost_items_immo%ROWTYPE; x record; v_res jsonb := '[]'::jsonb;
BEGIN
    SELECT i.* INTO c FROM cost_items_immo i JOIN cost_types_immo t ON t.code = i.cost_type_code WHERE i.id = p_entity_id AND t.betrkv_no = 14 AND i.status_code <> 'void';
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    FOR x IN SELECT o.id, o.cost_type_code, COALESCE(o.amount_gross, o.amount_net) AS amount FROM cost_items_immo o
              WHERE o.id <> c.id AND o.status_code <> 'void' AND o.cost_type_code <> c.cost_type_code AND o.period_from <= c.period_to AND o.period_to >= c.period_from
                AND ((c.ap_id IS NOT NULL AND o.ap_id = c.ap_id AND o.ap_line_no IS NOT DISTINCT FROM c.ap_line_no)
                     OR (c.vendor_id IS NOT NULL AND NOT immo_blank(c.invoice_no) AND o.vendor_id = c.vendor_id AND o.invoice_no = c.invoice_no
                         AND abs(COALESCE(o.amount_gross, o.amount_net, 0) - COALESCE(c.amount_gross, c.amount_net, 0)) < 0.01))
              ORDER BY o.id LOOP
        v_res := v_res || immo_p3_finding('Dieselbe Rechnung ist als Hauswart und als Kostenart ' || COALESCE((SELECT t.name FROM cost_types_immo t WHERE t.code = x.cost_type_code), x.cost_type_code) || ' angesetzt',
            jsonb_build_object('cost_item_id', c.id, 'other_cost_item_id', x.id, 'other_cost_type_code', x.cost_type_code, 'amount', x.amount), c.id || ':' || x.id);
    END LOOP;
    RETURN v_res;
END
$$;

-- Pauschale und Abrechnung für dieselbe Abrechnungsart im Vertrag derselben Mieterzeile
CREATE OR REPLACE FUNCTION immo_rule_flat_rate_with_settlement(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    s settlements_immo%ROWTYPE; r record; v_res jsonb := '[]'::jsonb;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_entity_id;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    FOR r IN SELECT DISTINCT st.id AS settlement_tenant_id, st.contract_id, f.settlement_kind_code
               FROM settlement_tenants_immo st
               JOIN contract_items_immo f ON f.contract_id = st.contract_id AND f.valid_from <= s.period_to AND (f.valid_to IS NULL OR f.valid_to >= s.period_from)
               JOIN contract_item_types_immo ft ON ft.code = f.item_type_code AND ft.is_flat_rate
               JOIN contract_items_immo p ON p.contract_id = st.contract_id AND p.settlement_kind_code = f.settlement_kind_code AND p.valid_from <= s.period_to AND (p.valid_to IS NULL OR p.valid_to >= s.period_from)
               JOIN contract_item_types_immo pt ON pt.code = p.item_type_code AND pt.is_prepayment
              WHERE st.settlement_id = s.id AND st.contract_id IS NOT NULL AND f.settlement_kind_code IS NOT NULL
              ORDER BY st.id, f.settlement_kind_code LOOP
        v_res := v_res || immo_p3_finding('Im ' || COALESCE(immo_label_contract(r.contract_id), 'Vertrag') || ' sind für die Abrechnungsart ' || COALESCE((SELECT k.name FROM settlement_kinds_immo k WHERE k.code = r.settlement_kind_code), r.settlement_kind_code) || ' Pauschale und Vorauszahlung mit Abrechnung vereinbart; beides zugleich ist nicht vorgesehen',
            jsonb_build_object('settlement_id', s.id, 'settlement_tenant_id', r.settlement_tenant_id, 'contract_id', r.contract_id, 'settlement_kind_code', r.settlement_kind_code),
            s.id || ':' || r.contract_id || ':' || r.settlement_kind_code);
    END LOOP;
    RETURN v_res;
END
$$;

-- Formprüfung des Mieterblatts (I-022): jede Mieterzeile mit fehlenden Pflichtangaben ergibt einen Befund je fehlender Angabe
CREATE OR REPLACE FUNCTION immo_rule_settlement_sheet_form_incomplete(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    t record; m jsonb; v_res jsonb := '[]'::jsonb;
BEGIN
    FOR t IN SELECT st.id, st.contract_id FROM settlement_tenants_immo st JOIN recipient_kinds_immo rk ON rk.code = st.recipient_kind_code AND NOT rk.is_landlord_side WHERE st.settlement_id = p_entity_id ORDER BY st.id LOOP
        FOR m IN SELECT x FROM jsonb_array_elements(immo_settlement_form_check(t.id) -> 'missing') x WHERE x ->> 'severity' = 'blocking' LOOP
            v_res := v_res || immo_p3_finding('Mieterblatt unvollständig: ' || (m ->> 'message'),
                jsonb_build_object('settlement_id', p_entity_id, 'settlement_tenant_id', t.id, 'contract_id', t.contract_id, 'form_code', m ->> 'code', 'cost_type_code', m ->> 'cost_type_code'),
                p_entity_id || ':' || t.id || ':' || (m ->> 'code') || ':' || COALESCE(m ->> 'cost_type_code', ''));
        END LOOP;
    END LOOP;
    RETURN v_res;
END
$$;

-- Neue Fassung nach Ablauf der Abrechnungsfrist zum Nachteil des Mieters (Nachforderung ausgeschlossen, § 556 Abs. 3 BGB): je Mieterzeile ein Befund
CREATE OR REPLACE FUNCTION immo_rule_correction_after_deadline(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    s settlements_immo%ROWTYPE; o settlements_immo%ROWTYPE; v_months integer; v_deadline date; v_asof date := COALESCE(immo_pj_date(p_context, 'as_of'), CURRENT_DATE); r record; v_res jsonb := '[]'::jsonb;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_entity_id;
    IF NOT FOUND OR s.supersedes_id IS NULL THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO o FROM settlements_immo WHERE id = s.supersedes_id;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    BEGIN
        v_months := immo_legal_num('immo.556.settlement_deadline_months', 'DE', s.period_to, '', s.owner_id)::integer;
    EXCEPTION WHEN OTHERS THEN
        RETURN '[]'::jsonb;
    END;
    IF v_months IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_deadline := (s.period_to + make_interval(months => v_months))::date;
    IF v_asof <= v_deadline THEN RETURN '[]'::jsonb; END IF;
    FOR r IN SELECT n.id, n.contract_id, n.unit_id, n.balance AS new_balance, a.balance AS old_balance
               FROM settlement_tenants_immo n
               JOIN settlement_tenants_immo a ON a.settlement_id = o.id AND a.unit_id = n.unit_id AND a.contract_id IS NOT DISTINCT FROM n.contract_id
              WHERE n.settlement_id = s.id AND n.balance IS NOT NULL AND a.balance IS NOT NULL AND n.balance - a.balance > 0.005 ORDER BY n.id LOOP
        v_res := v_res || immo_p3_finding('Die neue Fassung verschlechtert den Saldo von ' || COALESCE(immo_label_contract(r.contract_id), 'dem Mieter') || ' um ' || immo_fmt_money(r.new_balance - r.old_balance) || ' nach Ablauf der Frist (' || immo_fmt_date(v_deadline)
                   || '); die Mehrforderung ist bei Wohnraum ausgeschlossen, wenn der Vermieter die Verspätung zu vertreten hat',
            jsonb_build_object('settlement_id', s.id, 'supersedes_id', o.id, 'settlement_tenant_id', r.id, 'contract_id', r.contract_id, 'deadline', v_deadline,
                               'old_balance', r.old_balance, 'new_balance', r.new_balance, 'amount', round(r.new_balance - r.old_balance, 2)),
            s.id || ':' || r.id || ':' || v_deadline);
    END LOOP;
    RETURN v_res;
END
$$;

COMMENT ON FUNCTION immo_rule_cost_jump_vs_prior_year(bigint, jsonb) IS 'Regel: Kostenart einer Kostenposition weicht um mehr als die Einstellung warn_cost_jump_pct vom Vorjahr ab; ohne Vorjahr oder Schwelle nicht prüfbar';
COMMENT ON FUNCTION immo_rule_hauswart_double_count(bigint, jsonb) IS 'Regel: Hauswartposten (Nr. 14 der Kostenart) und andere Kostenart nutzen dieselbe Rechnung oder Buchungszeile';
COMMENT ON FUNCTION immo_rule_flat_rate_with_settlement(bigint, jsonb) IS 'Regel: Pauschale und Vorauszahlung mit Abrechnung derselben Abrechnungsart im selben Vertrag (§ 556 Abs. 2 BGB)';
COMMENT ON FUNCTION immo_rule_settlement_sheet_form_incomplete(bigint, jsonb) IS 'Regel: Formprüfung der Mieterblätter (Empfänger, Zeitraum, Gesamtkosten, Schlüssel, Anteil, Vorauszahlung, Saldo); je fehlender Pflichtangabe ein Befund';
COMMENT ON FUNCTION immo_rule_correction_after_deadline(bigint, jsonb) IS 'Regel: neue Fassung nach Fristablauf verschlechtert den Saldo eines Mieters (§ 556 Abs. 3 BGB); Frist aus dem Rechtsparameter';
