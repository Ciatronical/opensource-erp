-- ============================================================================
-- Paket 9d: Lücken aus dem Probelauf mit Bestandsdaten (Zeitbasis, Handkorrekturen, importierte Alt-Abrechnungen, zeitlich gemischte Umlagefähigkeit,
-- Befunde bei fehlender Angabe, Leistung). Wird nach allen anderen Dateien geladen; Funktionen hier dürfen frühere Fassungen ersetzen.
-- ============================================================================

-- ---------------------------------------------------------------------------------------------------------------------
-- Zeitlich gemischte Umlagefähigkeit (Aufgabe 7)
-- ---------------------------------------------------------------------------------------------------------------------

-- Umlagefähiger Anteil eines Abschnitts [p_from, p_to] für einen Vertrag und eine Kostenart. Die Umlagefähigkeit (Katalog cost_type_rules_immo mit Gültigkeit,
-- Vereinbarung lease_cost_agreements_immo mit Gültigkeit) ist eine Treppenfunktion der Zeit: der Abschnitt wird an den Gültigkeitsgrenzen zerlegt. Gewichtet wird je
-- Kostenposition der Abrechnung nach deren Leistungszeitraum (Tage der Position im Abschnitt), ohne Positionen nach Tagen. Ohne Grenze im Abschnitt gilt der Zustand
-- des Abschnittsendes (wie bisher). o_frac 1 = ganz umlagefähig, 0 = gar nicht; o_reason Grund des nicht umlagefähigen Teils; o_days_ok und o_days_total für den Rechenweg.
CREATE OR REPLACE FUNCTION immo_p9d_chargeable_part(p_sid integer, p_contract integer, p_cost_type text, p_from date, p_to date,
        OUT o_frac numeric, OUT o_reason text, OUT o_days_ok integer, OUT o_days_total integer) LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_cuts date[];
    v_marks date[];
    v_i integer;
    v_a date; v_b date;
    v_ok boolean; v_why text;
    v_segs jsonb := '[]'::jsonb;
    v_w numeric := 0; v_acc numeric := 0;
    it record;
    v_it_ok integer; v_it_tot integer;
BEGIN
    o_frac := 1; o_reason := NULL; o_days_ok := 0; o_days_total := 0;
    IF p_from IS NULL OR p_to IS NULL OR p_to < p_from THEN RETURN; END IF;
    o_days_total := (p_to - p_from) + 1;
    IF p_contract IS NULL THEN o_days_ok := o_days_total; RETURN; END IF;
    -- Grenzen innerhalb des Abschnitts
    SELECT COALESCE(array_agg(DISTINCT d ORDER BY d), '{}') INTO v_cuts FROM (
        SELECT r.valid_from AS d FROM cost_type_rules_immo r WHERE r.cost_type_code = p_cost_type
        UNION SELECT r.valid_to + 1 FROM cost_type_rules_immo r WHERE r.cost_type_code = p_cost_type AND r.valid_to IS NOT NULL
        UNION SELECT a.valid_from FROM lease_cost_agreements_immo a WHERE a.contract_id = p_contract AND a.cost_type_code = p_cost_type
        UNION SELECT a.valid_to + 1 FROM lease_cost_agreements_immo a WHERE a.contract_id = p_contract AND a.cost_type_code = p_cost_type AND a.valid_to IS NOT NULL) x
     WHERE x.d > p_from AND x.d <= p_to;
    IF cardinality(v_cuts) = 0 THEN
        SELECT c.o_ok, c.o_reason INTO v_ok, v_why FROM immo_p1_chargeable(p_contract, p_cost_type, p_to) c;
        IF v_ok THEN o_days_ok := o_days_total; ELSE o_frac := 0; o_reason := v_why; END IF;
        RETURN;
    END IF;
    v_marks := ARRAY[p_from] || v_cuts;
    FOR v_i IN 1 .. cardinality(v_marks) LOOP
        v_a := v_marks[v_i];
        v_b := CASE WHEN v_i < cardinality(v_marks) THEN v_marks[v_i + 1] - 1 ELSE p_to END;
        SELECT c.o_ok, c.o_reason INTO v_ok, v_why FROM immo_p1_chargeable(p_contract, p_cost_type, v_a) c;
        v_segs := v_segs || jsonb_build_object('a', v_a, 'b', v_b, 'ok', v_ok);
        IF v_ok THEN o_days_ok := o_days_ok + ((v_b - v_a) + 1); ELSIF o_reason IS NULL THEN o_reason := v_why; END IF;
    END LOOP;
    o_frac := o_days_ok::numeric / o_days_total;
    -- Gewichtung nach den Kostenpositionen der Abrechnung (Leistungszeitraum der Position)
    IF p_sid IS NOT NULL THEN
        FOR it IN SELECT (e ->> 'period_from')::date AS pf, (e ->> 'period_to')::date AS pt, abs((e ->> 'amount')::numeric) AS amt
                    FROM settlement_cost_totals_immo c CROSS JOIN LATERAL jsonb_array_elements(COALESCE(c.source_items, '[]'::jsonb)) e
                   WHERE c.settlement_id = p_sid AND c.cost_type_code = p_cost_type AND abs((e ->> 'amount')::numeric) > 0 LOOP
            SELECT COALESCE(sum(GREATEST(0, LEAST(LEAST(it.pt, p_to), (s ->> 'b')::date) - GREATEST(GREATEST(it.pf, p_from), (s ->> 'a')::date) + 1)) FILTER (WHERE (s ->> 'ok')::boolean), 0),
                   COALESCE(sum(GREATEST(0, LEAST(LEAST(it.pt, p_to), (s ->> 'b')::date) - GREATEST(GREATEST(it.pf, p_from), (s ->> 'a')::date) + 1)), 0)
              INTO v_it_ok, v_it_tot FROM jsonb_array_elements(v_segs) s;
            IF v_it_tot > 0 THEN v_w := v_w + it.amt; v_acc := v_acc + it.amt * v_it_ok / v_it_tot; END IF;
        END LOOP;
        IF v_w > 0 THEN o_frac := v_acc / v_w; END IF;
    END IF;
END
$$;
COMMENT ON FUNCTION immo_p9d_chargeable_part(integer, integer, text, date, date) IS 'Umlagefähiger Anteil eines Abschnitts für Vertrag und Kostenart: zerlegt an den Gültigkeitsgrenzen von Kostenartregel und Vereinbarung, gewichtet nach dem Leistungszeitraum der Kostenpositionen (Abrechnung p_sid); o_frac 1 = ganz, 0 = gar nicht umlagefähig';

-- ---------------------------------------------------------------------------------------------------------------------
-- Hilfen: Abrechnung für Handeingaben laden, Neuberechnung, Zusammenfassung
-- ---------------------------------------------------------------------------------------------------------------------

-- Abrechnung zum Schreiben von Handeingaben: sperrt die Zeile; festgeschrieben oder importiert ergibt IMMO_LOCKED
CREATE OR REPLACE FUNCTION immo_p9d_open_settlement(p_settlement_id integer) RETURNS settlements_immo LANGUAGE plpgsql AS $$
DECLARE s settlements_immo%ROWTYPE;
BEGIN
    s := immo_p1g_settlement_lock(p_settlement_id);
    IF COALESCE(s.is_locked, false) OR s.status_code NOT IN ('draft', 'calculated', 'confirmed') THEN
        PERFORM immo_raise('locked', 'Die Abrechnung ist festgeschrieben; Handeingaben sind nur bis zum Festschreiben möglich', jsonb_build_object('settlement_id', s.id, 'status', s.status_code));
    END IF;
    RETURN s;
END
$$;
COMMENT ON FUNCTION immo_p9d_open_settlement(integer) IS 'Lädt eine Abrechnung zum Schreiben von Handeingaben (Zeile gesperrt); festgeschrieben, importiert oder ersetzt ergibt IMMO_LOCKED';

-- Neuberechnung nach einer Handeingabe (Vorgabe: ja; recalculate = false überspringt sie); liefert die Summen der Abrechnung
CREATE OR REPLACE FUNCTION immo_p9d_after_edit(p_settlement_id integer, p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_recalc boolean := immo_pj_bool(p, 'recalculate', true); v_res jsonb; s settlements_immo%ROWTYPE;
BEGIN
    IF v_recalc THEN
        v_res := immo_settlement_calculate(p_settlement_id, jsonb_strip_nulls(jsonb_build_object('as_of', immo_pj_date(p, 'as_of'))));
    END IF;
    SELECT * INTO s FROM settlements_immo WHERE id = p_settlement_id;
    RETURN jsonb_build_object('recalculated', v_recalc, 'status_code', s.status_code,
        'totals', jsonb_build_object('total_costs', s.total_costs, 'tenant_share', s.total_tenant_share, 'landlord_share', s.total_landlord_share,
                                     'prepayments', s.total_prepayments, 'balance', s.total_balance),
        'findings', jsonb_build_object('blocking', s.finding_blocking_count, 'warning', s.finding_warning_count));
END
$$;
COMMENT ON FUNCTION immo_p9d_after_edit(integer, jsonb) IS 'Nach einer Handeingabe: Abrechnung neu berechnen (recalculate, Vorgabe true) und Summen zurückgeben';

-- ---------------------------------------------------------------------------------------------------------------------
-- Aufgabe 2: Handkorrektur der Vorauszahlung je Mieterzeile
-- ---------------------------------------------------------------------------------------------------------------------
-- {settlement_tenant_id, amount, reason, recalculate?, as_of?}: amount = Korrektur der Vorauszahlungen in EUR (positiv erhöht die angerechnete Vorauszahlung);
-- amount leer oder 0 löscht die Korrektur samt Begründung. Begründung Pflicht (Mindestlänge aus der Einstellung der Rechtsprüfung). Nur bis zum Festschreiben.
-- Die Neuberechnung behält die Korrektur; der Befund PREPAYMENT-MANUAL-CORRECTION bleibt.
CREATE OR REPLACE FUNCTION immo_settlement_prepay_correction_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_tid integer := immo_pj_int(p, 'settlement_tenant_id');
    t settlement_tenants_immo%ROWTYPE;
    s settlements_immo%ROWTYPE;
    v_amt numeric;
    v_reason text;
    v_clear boolean;
BEGIN
    IF v_tid IS NULL THEN PERFORM immo_raise('param', 'Die Mieterzeile fehlt', jsonb_build_object('field', 'settlement_tenant_id')); END IF;
    SELECT * INTO t FROM settlement_tenants_immo WHERE id = v_tid;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Mieterzeile nicht gefunden', jsonb_build_object('settlement_tenant_id', v_tid)); END IF;
    s := immo_p9d_open_settlement(t.settlement_id);
    IF p ->> 'amount' IS NOT NULL AND btrim(p ->> 'amount') <> '' THEN
        v_amt := immo_try_numeric(p ->> 'amount');
        IF v_amt IS NULL THEN PERFORM immo_raise('param', 'Der Betrag ist keine Zahl', jsonb_build_object('field', 'amount')); END IF;
    END IF;
    v_clear := v_amt IS NULL OR v_amt = 0;
    IF NOT v_clear THEN
        v_reason := immo_p1g_reason_check(immo_pj_text(p, 'reason'));
        IF abs(v_amt) > 99999999 THEN PERFORM immo_raise('param', 'Der Betrag ist zu groß', jsonb_build_object('field', 'amount')); END IF;
        IF EXISTS (SELECT 1 FROM recipient_kinds_immo rk WHERE rk.code = t.recipient_kind_code AND rk.is_landlord_side) OR t.contract_id IS NULL THEN
            PERFORM immo_raise('state', 'Für diese Zeile (Leerstand, Eigennutzung) gibt es keine Vorauszahlungen', jsonb_build_object('settlement_tenant_id', v_tid));
        END IF;
    END IF;
    UPDATE settlement_tenants_immo SET prepay_manual_corr = CASE WHEN v_clear THEN NULL ELSE round(v_amt, 2) END,
           prepay_manual_reason = CASE WHEN v_clear THEN NULL ELSE v_reason END WHERE id = v_tid;
    PERFORM immo_audit_event('prepay_correction', 'settlement', s.id, COALESCE(v_reason, 'Korrektur gelöscht'),
        jsonb_build_object('table', 'settlement_tenants_immo', 'settlement_tenant_id', v_tid, 'amount', CASE WHEN v_clear THEN NULL ELSE round(v_amt, 2) END, 'old_amount', t.prepay_manual_corr));
    RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'settlement_tenant_id', v_tid, 'cleared', v_clear) || immo_p9d_after_edit(s.id, p)
        || jsonb_build_object('tenant', (SELECT jsonb_build_object('prepay_manual_corr', x.prepay_manual_corr, 'prepay_manual_reason', x.prepay_manual_reason, 'prepay_used', x.prepay_used,
                                                                   'total_costs', x.total_costs, 'balance', x.balance, 'balance_payable', x.balance_payable)
                                           FROM settlement_tenants_immo x WHERE x.id = v_tid)));
END
$$;
COMMENT ON FUNCTION immo_settlement_prepay_correction_set(jsonb) IS 'Handkorrektur der Vorauszahlung einer Mieterzeile setzen oder löschen {settlement_tenant_id, amount, reason, recalculate?}; Begründung Pflicht, nur bis zum Festschreiben; die Neuberechnung behält sie';

-- ---------------------------------------------------------------------------------------------------------------------
-- Aufgabe 3: Handkorrekturen (Paare und Einzelkorrekturen)
-- ---------------------------------------------------------------------------------------------------------------------

-- Mieterzeile einer Abrechnung für Korrekturen prüfen; liefert die Zeile
CREATE OR REPLACE FUNCTION immo_p9d_adjust_tenant(p_settlement_id integer, p_tenant_id integer, p_field text) RETURNS settlement_tenants_immo LANGUAGE plpgsql STABLE AS $$
DECLARE t settlement_tenants_immo%ROWTYPE;
BEGIN
    IF p_tenant_id IS NULL THEN PERFORM immo_raise('param', 'Die Mieterzeile fehlt', jsonb_build_object('field', p_field)); END IF;
    SELECT * INTO t FROM settlement_tenants_immo WHERE id = p_tenant_id;
    IF NOT FOUND OR t.settlement_id <> p_settlement_id THEN PERFORM immo_raise('not_found', 'Mieterzeile gehört nicht zu dieser Abrechnung', jsonb_build_object('field', p_field, 'settlement_tenant_id', p_tenant_id)); END IF;
    IF t.contract_id IS NULL OR EXISTS (SELECT 1 FROM recipient_kinds_immo rk WHERE rk.code = t.recipient_kind_code AND rk.is_landlord_side) THEN
        PERFORM immo_raise('state', 'Handkorrekturen gibt es nur für Mieterzeilen mit Vertrag (nicht für Leerstand oder Eigennutzung)', jsonb_build_object('field', p_field, 'settlement_tenant_id', p_tenant_id));
    END IF;
    RETURN t;
END
$$;
COMMENT ON FUNCTION immo_p9d_adjust_tenant(integer, integer, text) IS 'Prüft, dass eine Mieterzeile zur Abrechnung gehört und einen Vertrag hat (Voraussetzung für Handkorrekturen)';

-- Prüfung des Paar-Triggers sofort statt erst beim Abschluss der Transaktion (der Trigger ist aufschiebbar)
CREATE OR REPLACE FUNCTION immo_p9d_check_pairs() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    SET CONSTRAINTS trg_settlement_adjustments_immo_pair IMMEDIATE;
    SET CONSTRAINTS trg_settlement_adjustments_immo_pair DEFERRED;
END
$$;
COMMENT ON FUNCTION immo_p9d_check_pairs() IS 'Löst die aufgeschobene Summenprüfung der Korrekturpaare sofort aus (IMMO_ADJUSTMENT_PAIR bei Summe ungleich null)';

-- Zeile einer Korrektur für die Oberfläche
CREATE OR REPLACE FUNCTION immo_p9d_adjust_row(a settlement_adjustments_immo) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('id', a.id, 'adjustment_kind_code', a.adjustment_kind_code, 'amount', a.amount, 'cost_type_code', a.cost_type_code, 'unit_id', a.unit_id, 'contract_id', a.contract_id,
                              'settlement_tenant_id', t.id, 'recipient_name', t.recipient_name, 'unit_label', t.unit_label, 'contract_no', t.contract_no,
                              'reason', a.reason, 'contract_basis', a.contract_basis, 'pair_key', a.pair_key)
      FROM (SELECT 1) x LEFT JOIN LATERAL (SELECT t2.* FROM settlement_tenants_immo t2 WHERE t2.settlement_id = a.settlement_id AND t2.contract_id = a.contract_id
                                              AND (a.unit_id IS NULL OR t2.unit_id = a.unit_id) ORDER BY t2.use_from, t2.id LIMIT 1) t ON true
$$;

-- Paar anlegen, ändern oder löschen
-- anlegen: {settlement_id, from_settlement_tenant_id, to_settlement_tenant_id, amount (> 0), cost_type_code?, reason, contract_basis?, recalculate?}
--          Die Kosten wandern von Mieterzeile A nach B: A bekommt -Betrag, B +Betrag, die Summe des Paars ist null (Zeilenart Umbuchung).
-- ändern:  zusätzlich pair_key (aus der Liste); nicht genannte Felder bleiben
-- löschen: {settlement_id, pair_key, delete: true}
CREATE OR REPLACE FUNCTION immo_settlement_adjustment_pair_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s settlements_immo%ROWTYPE;
    v_key text := immo_pj_text(p, 'pair_key');
    v_del boolean := immo_pj_bool(p, 'delete', false);
    v_from integer := immo_pj_int(p, 'from_settlement_tenant_id');
    v_to integer := immo_pj_int(p, 'to_settlement_tenant_id');
    v_amt numeric;
    v_ct text;
    v_reason text;
    v_basis text;
    ta settlement_tenants_immo%ROWTYPE; tb settlement_tenants_immo%ROWTYPE;
    a1 settlement_adjustments_immo%ROWTYPE; a2 settlement_adjustments_immo%ROWTYPE;
    v_n integer;
    v_old jsonb;
BEGIN
    s := immo_p9d_open_settlement(immo_pj_int(p, 'settlement_id'));
    IF v_key IS NOT NULL THEN
        SELECT count(*) INTO v_n FROM settlement_adjustments_immo a WHERE a.settlement_id = s.id AND a.pair_key = v_key;
        IF v_n = 0 THEN PERFORM immo_raise('not_found', 'Paar nicht gefunden', jsonb_build_object('pair_key', v_key)); END IF;
        SELECT * INTO a1 FROM settlement_adjustments_immo a WHERE a.settlement_id = s.id AND a.pair_key = v_key AND a.amount < 0 ORDER BY a.id LIMIT 1;
        SELECT * INTO a2 FROM settlement_adjustments_immo a WHERE a.settlement_id = s.id AND a.pair_key = v_key AND a.id IS DISTINCT FROM a1.id ORDER BY a.id LIMIT 1;
        IF a1.id IS NULL THEN SELECT * INTO a1 FROM settlement_adjustments_immo a WHERE a.settlement_id = s.id AND a.pair_key = v_key ORDER BY a.id LIMIT 1;
                              SELECT * INTO a2 FROM settlement_adjustments_immo a WHERE a.settlement_id = s.id AND a.pair_key = v_key AND a.id <> a1.id ORDER BY a.id LIMIT 1; END IF;
        v_old := jsonb_build_array(immo_p9d_adjust_row(a1), immo_p9d_adjust_row(a2));
        IF v_del THEN
            DELETE FROM settlement_adjustments_immo WHERE settlement_id = s.id AND pair_key = v_key;
            PERFORM immo_audit_event('adjustment_delete', 'settlement', s.id, 'Paar gelöscht', jsonb_build_object('table', 'settlement_adjustments_immo', 'pair_key', v_key, 'rows', v_old));
            RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'pair_key', v_key, 'deleted', true) || immo_p9d_after_edit(s.id, p));
        END IF;
    ELSIF v_del THEN
        PERFORM immo_raise('param', 'Zum Löschen fehlt der Paarschlüssel', jsonb_build_object('field', 'pair_key'));
    END IF;
    -- Werte: bei Änderung die bisherigen übernehmen
    IF v_key IS NOT NULL THEN
        v_from := COALESCE(v_from, (SELECT t.id FROM settlement_tenants_immo t WHERE t.settlement_id = s.id AND t.contract_id = a1.contract_id AND (a1.unit_id IS NULL OR t.unit_id = a1.unit_id) ORDER BY t.use_from, t.id LIMIT 1));
        v_to := COALESCE(v_to, (SELECT t.id FROM settlement_tenants_immo t WHERE t.settlement_id = s.id AND t.contract_id = a2.contract_id AND (a2.unit_id IS NULL OR t.unit_id = a2.unit_id) ORDER BY t.use_from, t.id LIMIT 1));
        v_amt := COALESCE(CASE WHEN jsonb_exists(p, 'amount') THEN immo_try_numeric(p ->> 'amount') END, abs(a1.amount));
        v_ct := CASE WHEN jsonb_exists(p, 'cost_type_code') THEN immo_pj_text(p, 'cost_type_code') ELSE a1.cost_type_code END;
        v_reason := COALESCE(immo_pj_text(p, 'reason'), a1.reason);
        v_basis := CASE WHEN jsonb_exists(p, 'contract_basis') THEN immo_pj_text(p, 'contract_basis') ELSE a1.contract_basis END;
    ELSE
        v_amt := immo_try_numeric(p ->> 'amount');
        v_ct := immo_pj_text(p, 'cost_type_code');
        v_reason := immo_pj_text(p, 'reason');
        v_basis := immo_pj_text(p, 'contract_basis');
    END IF;
    IF v_amt IS NULL OR v_amt <= 0 THEN PERFORM immo_raise('param', 'Der Betrag muss größer als null sein (die Richtung ergibt sich aus von und nach)', jsonb_build_object('field', 'amount')); END IF;
    IF v_amt > 99999999 THEN PERFORM immo_raise('param', 'Der Betrag ist zu groß', jsonb_build_object('field', 'amount')); END IF;
    v_reason := immo_p1g_reason_check(v_reason);
    IF v_ct IS NOT NULL AND NOT EXISTS (SELECT 1 FROM cost_types_immo c WHERE c.code = v_ct) THEN PERFORM immo_raise('param', 'Unbekannte Kostenart', jsonb_build_object('field', 'cost_type_code')); END IF;
    ta := immo_p9d_adjust_tenant(s.id, v_from, 'from_settlement_tenant_id');
    tb := immo_p9d_adjust_tenant(s.id, v_to, 'to_settlement_tenant_id');
    IF ta.id = tb.id OR (ta.contract_id = tb.contract_id AND ta.unit_id = tb.unit_id) THEN
        PERFORM immo_raise('param', 'Von und nach müssen verschiedene Mieterzeilen sein', jsonb_build_object('field', 'to_settlement_tenant_id'));
    END IF;
    IF v_key IS NULL THEN
        v_key := 'pair-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 12);
        INSERT INTO settlement_adjustments_immo (settlement_id, adjustment_kind_code, cost_type_code, unit_id, contract_id, amount, pair_key, reason, contract_basis)
        VALUES (s.id, 'transfer', v_ct, ta.unit_id, ta.contract_id, -round(v_amt, 2), v_key, v_reason, v_basis),
               (s.id, 'transfer', v_ct, tb.unit_id, tb.contract_id, round(v_amt, 2), v_key, v_reason, v_basis);
    ELSE
        UPDATE settlement_adjustments_immo SET cost_type_code = v_ct, unit_id = ta.unit_id, contract_id = ta.contract_id, amount = -round(v_amt, 2), reason = v_reason, contract_basis = v_basis WHERE id = a1.id;
        UPDATE settlement_adjustments_immo SET cost_type_code = v_ct, unit_id = tb.unit_id, contract_id = tb.contract_id, amount = round(v_amt, 2), reason = v_reason, contract_basis = v_basis WHERE id = a2.id;
    END IF;
    PERFORM immo_p9d_check_pairs();
    PERFORM immo_audit_event(CASE WHEN v_old IS NULL THEN 'adjustment_save' ELSE 'adjustment_update' END, 'settlement', s.id, v_reason,
        jsonb_build_object('table', 'settlement_adjustments_immo', 'pair_key', v_key, 'amount', v_amt, 'from_settlement_tenant_id', ta.id, 'to_settlement_tenant_id', tb.id, 'old', v_old));
    RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'pair_key', v_key, 'created', v_old IS NULL,
        'rows', (SELECT jsonb_agg(immo_p9d_adjust_row(a) ORDER BY a.amount, a.id) FROM settlement_adjustments_immo a WHERE a.settlement_id = s.id AND a.pair_key = v_key)) || immo_p9d_after_edit(s.id, p));
END
$$;
COMMENT ON FUNCTION immo_settlement_adjustment_pair_save(jsonb) IS 'Handkorrektur-Paar (Umbuchung zwischen zwei Mieterzeilen, Summe null) anlegen, ändern (pair_key) oder löschen (pair_key, delete); beide Zeilen entstehen in einer Anweisung, Begründung Pflicht, nur bis zum Festschreiben';

-- Einzelkorrektur anlegen, ändern oder löschen (Zeilenarten ohne Summe null: Zuschlag, Abzug, Rundung, Sonstige)
-- {settlement_id, id?, adjustment_kind_code, settlement_tenant_id, amount (mit Vorzeichen), cost_type_code?, reason, contract_basis?, delete?, recalculate?}
CREATE OR REPLACE FUNCTION immo_settlement_adjustment_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s settlements_immo%ROWTYPE;
    v_id integer := immo_pj_int(p, 'id');
    a settlement_adjustments_immo%ROWTYPE;
    t settlement_tenants_immo%ROWTYPE;
    v_kind text; v_amt numeric; v_ct text; v_reason text; v_basis text; v_tid integer;
BEGIN
    s := immo_p9d_open_settlement(immo_pj_int(p, 'settlement_id'));
    IF v_id IS NOT NULL THEN
        SELECT * INTO a FROM settlement_adjustments_immo x WHERE x.id = v_id AND x.settlement_id = s.id;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Korrektur nicht gefunden', jsonb_build_object('id', v_id)); END IF;
        IF a.pair_key IS NOT NULL THEN PERFORM immo_raise('state', 'Die Zeile gehört zu einem Paar; Paare werden nur gemeinsam geändert oder gelöscht (immoSettlementAdjustmentPairSave)', jsonb_build_object('pair_key', a.pair_key)); END IF;
        IF immo_pj_bool(p, 'delete', false) THEN
            DELETE FROM settlement_adjustments_immo WHERE id = v_id;
            PERFORM immo_audit_event('adjustment_delete', 'settlement', s.id, 'Korrektur gelöscht', jsonb_build_object('table', 'settlement_adjustments_immo', 'id', v_id, 'amount', a.amount));
            RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'id', v_id, 'deleted', true) || immo_p9d_after_edit(s.id, p));
        END IF;
    ELSIF immo_pj_bool(p, 'delete', false) THEN
        PERFORM immo_raise('param', 'Zum Löschen fehlt die Nummer der Korrektur', jsonb_build_object('field', 'id'));
    END IF;
    v_kind := COALESCE(immo_pj_text(p, 'adjustment_kind_code'), a.adjustment_kind_code);
    IF v_kind IS NULL OR NOT EXISTS (SELECT 1 FROM adjustment_kinds_immo k WHERE k.code = v_kind) THEN PERFORM immo_raise('param', 'Unbekannte Korrekturart', jsonb_build_object('field', 'adjustment_kind_code')); END IF;
    IF EXISTS (SELECT 1 FROM adjustment_kinds_immo k WHERE k.code = v_kind AND k.is_zero_sum) THEN
        PERFORM immo_raise('param', 'Diese Korrekturart ist eine Umbuchung zwischen zwei Mietern; sie wird als Paar gespeichert', jsonb_build_object('field', 'adjustment_kind_code'));
    END IF;
    v_amt := COALESCE(CASE WHEN jsonb_exists(p, 'amount') THEN immo_try_numeric(p ->> 'amount') END, a.amount);
    IF v_amt IS NULL OR v_amt = 0 OR abs(v_amt) > 99999999 THEN PERFORM immo_raise('param', 'Der Betrag fehlt, ist null oder zu groß', jsonb_build_object('field', 'amount')); END IF;
    v_tid := COALESCE(immo_pj_int(p, 'settlement_tenant_id'), (SELECT x.id FROM settlement_tenants_immo x WHERE x.settlement_id = s.id AND x.contract_id = a.contract_id AND (a.unit_id IS NULL OR x.unit_id = a.unit_id) ORDER BY x.use_from, x.id LIMIT 1));
    t := immo_p9d_adjust_tenant(s.id, v_tid, 'settlement_tenant_id');
    v_ct := CASE WHEN jsonb_exists(p, 'cost_type_code') THEN immo_pj_text(p, 'cost_type_code') ELSE a.cost_type_code END;
    IF v_ct IS NOT NULL AND NOT EXISTS (SELECT 1 FROM cost_types_immo c WHERE c.code = v_ct) THEN PERFORM immo_raise('param', 'Unbekannte Kostenart', jsonb_build_object('field', 'cost_type_code')); END IF;
    v_reason := immo_p1g_reason_check(COALESCE(immo_pj_text(p, 'reason'), a.reason));
    v_basis := CASE WHEN jsonb_exists(p, 'contract_basis') THEN immo_pj_text(p, 'contract_basis') ELSE a.contract_basis END;
    IF v_id IS NULL THEN
        INSERT INTO settlement_adjustments_immo (settlement_id, adjustment_kind_code, cost_type_code, unit_id, contract_id, amount, reason, contract_basis)
        VALUES (s.id, v_kind, v_ct, t.unit_id, t.contract_id, round(v_amt, 2), v_reason, v_basis) RETURNING id INTO v_id;
    ELSE
        UPDATE settlement_adjustments_immo SET adjustment_kind_code = v_kind, cost_type_code = v_ct, unit_id = t.unit_id, contract_id = t.contract_id, amount = round(v_amt, 2),
               reason = v_reason, contract_basis = v_basis WHERE id = v_id;
    END IF;
    PERFORM immo_audit_event('adjustment_save', 'settlement', s.id, v_reason, jsonb_build_object('table', 'settlement_adjustments_immo', 'id', v_id, 'amount', v_amt, 'settlement_tenant_id', t.id));
    RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'id', v_id, 'row', (SELECT immo_p9d_adjust_row(x) FROM settlement_adjustments_immo x WHERE x.id = v_id)) || immo_p9d_after_edit(s.id, p));
END
$$;
COMMENT ON FUNCTION immo_settlement_adjustment_save(jsonb) IS 'Einzelkorrektur (Zuschlag, Abzug, Rundung, Sonstige) einer Mieterzeile anlegen, ändern (id) oder löschen (id, delete); Umbuchungen nur als Paar; Begründung Pflicht, nur bis zum Festschreiben';

-- Liste der Korrekturen einer Abrechnung für die Oberfläche: Paare, Einzelkorrekturen, wählbare Mieterzeilen, Prüfstand der Summen
-- {settlement_id}
CREATE OR REPLACE FUNCTION immo_settlement_adjustments_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE s settlements_immo%ROWTYPE; v_pairs jsonb; v_singles jsonb; v_tenants jsonb; v_prepay jsonb;
BEGIN
    s := immo_p1g_settlement(immo_pj_int(p, 'settlement_id'));
    SELECT COALESCE(jsonb_agg(jsonb_build_object('pair_key', g.pair_key, 'amount', g.amount, 'cost_type_code', g.cost_type_code, 'reason', g.reason, 'contract_basis', g.contract_basis, 'sum', g.sum_amount,
               'from', g.from_row, 'to', g.to_row) ORDER BY g.first_id), '[]'::jsonb)
      INTO v_pairs
      FROM (SELECT a.pair_key, min(a.id) AS first_id, max(a.amount) AS amount, min(a.cost_type_code) AS cost_type_code, min(a.reason) AS reason, min(a.contract_basis) AS contract_basis, sum(a.amount) AS sum_amount,
                   (array_agg(immo_p9d_adjust_row(a) ORDER BY a.amount, a.id))[1] AS from_row, (array_agg(immo_p9d_adjust_row(a) ORDER BY a.amount DESC, a.id))[1] AS to_row
              FROM settlement_adjustments_immo a WHERE a.settlement_id = s.id AND a.pair_key IS NOT NULL GROUP BY a.pair_key) g;
    SELECT COALESCE(jsonb_agg(immo_p9d_adjust_row(a) ORDER BY a.id), '[]'::jsonb) INTO v_singles FROM settlement_adjustments_immo a WHERE a.settlement_id = s.id AND a.pair_key IS NULL;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('settlement_tenant_id', t.id, 'recipient_name', t.recipient_name, 'unit_label', t.unit_label, 'contract_id', t.contract_id, 'contract_no', t.contract_no,
               'use_from', t.use_from, 'use_to', t.use_to, 'total_costs', t.total_costs, 'balance', t.balance,
               'prepay_manual_corr', t.prepay_manual_corr, 'prepay_manual_reason', t.prepay_manual_reason) ORDER BY t.use_from, t.id), '[]'::jsonb)
      INTO v_tenants FROM settlement_tenants_immo t JOIN recipient_kinds_immo rk ON rk.code = t.recipient_kind_code AND NOT rk.is_landlord_side WHERE t.settlement_id = s.id AND t.contract_id IS NOT NULL;
    RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'editable', NOT COALESCE(s.is_locked, false) AND s.status_code IN ('draft', 'calculated', 'confirmed'),
        'pairs', v_pairs, 'singles', v_singles, 'tenants', v_tenants,
        'adjustment_kinds', (SELECT COALESCE(jsonb_agg(jsonb_build_object('code', k.code, 'name', k.name, 'is_zero_sum', k.is_zero_sum) ORDER BY k.sort), '[]'::jsonb) FROM adjustment_kinds_immo k)));
END
$$;
COMMENT ON FUNCTION immo_settlement_adjustments_list(jsonb) IS 'Korrekturen einer Abrechnung für die Oberfläche: Paare (von, nach, Betrag), Einzelkorrekturen, wählbare Mieterzeilen {settlement_id}';

-- API-Hüllen -----------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_set_settlement_prepay_correction(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.calculate', immo_p1i_scope(p, 'tenant'));
    RETURN immo_api_wrap(immo_settlement_prepay_correction_set(p), 'correction');
END $$;

CREATE OR REPLACE FUNCTION immo_api_save_settlement_adjustment_pair(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.calculate', immo_p1i_scope(p, 'settlement'));
    RETURN immo_api_wrap(immo_settlement_adjustment_pair_save(p), 'pair');
END $$;

CREATE OR REPLACE FUNCTION immo_api_save_settlement_adjustment(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.calculate', immo_p1i_scope(p, 'settlement'));
    RETURN immo_api_wrap(immo_settlement_adjustment_save(p), 'adjustment');
END $$;

CREATE OR REPLACE FUNCTION immo_api_get_settlement_adjustments(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.read', immo_p1i_scope(p, 'settlement'));
    RETURN immo_api_wrap(immo_settlement_adjustments_list(p), 'adjustments');
END $$;

COMMENT ON FUNCTION immo_api_set_settlement_prepay_correction(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Handkorrektur der Vorauszahlung einer Mieterzeile setzen oder löschen; prüft Recht settlement.calculate';
COMMENT ON FUNCTION immo_api_save_settlement_adjustment_pair(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Korrekturpaar (Umbuchung zwischen zwei Mieterzeilen) anlegen, ändern oder löschen; prüft Recht settlement.calculate';
COMMENT ON FUNCTION immo_api_save_settlement_adjustment(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Einzelkorrektur anlegen, ändern oder löschen; prüft Recht settlement.calculate';
COMMENT ON FUNCTION immo_api_get_settlement_adjustments(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Liste der Korrekturen einer Abrechnung (Paare, Einzelne, wählbare Mieterzeilen); prüft Recht settlement.read';

-- ---------------------------------------------------------------------------------------------------------------------
-- Aufgabe 4: importierte Alt-Abrechnungen (aus der Zeit vor der Software, bereits zugestellt)
-- ---------------------------------------------------------------------------------------------------------------------
-- Eine importierte Abrechnung ist ein normaler Abrechnungskopf (settlements_immo) mit is_imported = true: sofort festgeschrieben (Status Zugegangen, wenn jede Mieterzeile
-- ein Zustelldatum hat, sonst Festgeschrieben), nur Summen je Mieterzeile in settlement_tenants_immo (Kostenanteil, Vorauszahlung, Saldo), keine Rechenzeilen, keine Sollstellung
-- (außer create_charges = true). Ohne Zustelldatum entsteht der Klärungspunkt "Wann wurde die Abrechnung zugestellt?" statt eines Fristalarms.
--
-- {billing_group_id, settlement_kind_code?, period_from, period_to, source?, document_id?, note?, delivered_on?, total_costs?, create_charges?, time_basis_code?,
--  tenants: [{contract_id, unit_id?, use_from?, use_to?, total_costs, prepay_total (oder prepayments), balance?, delivered_on?, sent_on?, recipient_name?, statement_document_id?, note?}]}
-- total_costs (Kopf) = Gesamtkosten des Abrechnungskreises laut Alt-Abrechnung (für Vorjahresvergleich); fehlt sie, bleibt sie leer.
CREATE OR REPLACE FUNCTION immo_settlement_import_legacy(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_group integer := immo_pj_int(p, 'billing_group_id');
    v_kind text := COALESCE(immo_pj_text(p, 'settlement_kind_code'), 'operating_costs');
    v_from date := immo_pj_date(p, 'period_from');
    v_to date := immo_pj_date(p, 'period_to');
    v_def_deliv date := immo_pj_date(p, 'delivered_on');
    v_source text := COALESCE(immo_pj_text(p, 'source'), immo_pj_text(p, 'import_source'));
    v_doc integer := immo_pj_int(p, 'document_id');
    v_charges boolean := immo_pj_bool(p, 'create_charges', false);
    v_list jsonb := p -> 'tenants';
    g billing_groups_immo%ROWTYPE;
    v_months numeric; v_objm numeric;
    v_deadline date;
    v_id integer;
    v_ov integer;
    v_item jsonb;
    v_n integer := 0; v_deliv_n integer := 0; v_open_n integer := 0;
    v_cid integer; v_uid integer; v_ufrom date; v_uto date;
    v_costs numeric; v_prepay numeric; v_bal numeric; v_given_bal numeric;
    v_deliv date; v_sent date; v_objuntil date; v_capped boolean;
    v_party integer; v_name text; v_ulabel text; v_cno text; v_kind_user text; v_ctr integer;
    v_warn jsonb := '[]'::jsonb;
    v_status text; v_hash text; v_cl bigint; v_ch jsonb;
    v_tot_costs numeric := 0; v_tot_pre numeric := 0; v_tot_bal numeric := 0;
    v_head_costs numeric;
    v_days integer;
BEGIN
    IF v_group IS NULL THEN PERFORM immo_raise('param', 'Der Abrechnungskreis fehlt', jsonb_build_object('field', 'billing_group_id')); END IF;
    SELECT * INTO g FROM billing_groups_immo WHERE id = v_group;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Abrechnungskreis nicht gefunden', jsonb_build_object('billing_group_id', v_group)); END IF;
    IF NOT EXISTS (SELECT 1 FROM settlement_kinds_immo k WHERE k.code = v_kind) THEN PERFORM immo_raise('param', 'Unbekannte Abrechnungsart', jsonb_build_object('field', 'settlement_kind_code')); END IF;
    IF v_from IS NULL OR v_to IS NULL THEN PERFORM immo_raise('param', 'Der Abrechnungszeitraum fehlt', jsonb_build_object('field', 'period_from')); END IF;
    IF v_to < v_from THEN PERFORM immo_raise('param', 'Das Ende des Zeitraums liegt vor dem Beginn', jsonb_build_object('field', 'period_to')); END IF;
    IF v_list IS NULL OR jsonb_typeof(v_list) <> 'array' OR jsonb_array_length(v_list) = 0 THEN PERFORM immo_raise('param', 'Die Mieterzeilen (tenants) fehlen', jsonb_build_object('field', 'tenants')); END IF;
    IF v_doc IS NOT NULL AND NOT EXISTS (SELECT 1 FROM documents_immo d WHERE d.id = v_doc) THEN PERFORM immo_raise('not_found', 'Dokument nicht gefunden', jsonb_build_object('field', 'document_id')); END IF;
    IF v_def_deliv IS NOT NULL AND v_def_deliv < v_to THEN PERFORM immo_raise('param', 'Das Zustelldatum liegt vor dem Ende des Abrechnungszeitraums', jsonb_build_object('field', 'delivered_on')); END IF;
    SELECT s.id INTO v_ov FROM settlements_immo s
     WHERE s.billing_group_id = v_group AND s.settlement_kind_code = v_kind AND s.status_code NOT IN ('cancelled', 'superseded') AND s.scenario IS NULL AND s.period_from <= v_to AND s.period_to >= v_from ORDER BY s.id LIMIT 1;
    IF v_ov IS NOT NULL THEN PERFORM immo_raise('overlap', 'Für diesen Abrechnungskreis gibt es im Zeitraum schon eine Abrechnung dieser Art', jsonb_build_object('settlement_id', v_ov)); END IF;
    v_months := immo_p1_legal_num('immo.556.settlement_deadline_months', v_to, g.owner_id);
    v_deadline := (v_to + make_interval(months => v_months::integer))::date;
    v_objm := immo_p1_legal_num('immo.556.objection_months', v_to, g.owner_id);
    v_head_costs := CASE WHEN jsonb_exists(p, 'total_costs') THEN immo_try_numeric(p ->> 'total_costs') END;
    IF jsonb_exists(p, 'total_costs') AND p -> 'total_costs' <> 'null'::jsonb AND v_head_costs IS NULL THEN PERFORM immo_raise('param', 'Die Gesamtkosten sind keine Zahl', jsonb_build_object('field', 'total_costs')); END IF;
    v_days := (v_to - v_from) + 1;

    INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, owner_id, period_from, period_to, calc_profile_code, status_code, time_basis_code, cost_principle_code, costs_gross,
            deadline_on, is_imported, import_source, import_document_id, params_snapshot, note)
    VALUES (v_group, v_kind, g.owner_id, v_from, v_to, 'legal', 'draft', COALESCE(immo_pj_text(p, 'time_basis_code'), 'days'), 'accrual_by_period', true,
            v_deadline, true, v_source, v_doc, jsonb_build_object('imported', true, 'source', v_source, 'imported_on', CURRENT_DATE,
                'legal', jsonb_build_object('immo.556.settlement_deadline_months', v_months)), immo_pj_text(p, 'note'))
    RETURNING id INTO v_id;

    FOR v_item IN SELECT value FROM jsonb_array_elements(v_list) LOOP
        IF jsonb_typeof(v_item) <> 'object' THEN PERFORM immo_raise('param', 'Eine Mieterzeile ist kein Objekt', jsonb_build_object('field', 'tenants')); END IF;
        v_cid := immo_pj_int(v_item, 'contract_id');
        IF v_cid IS NULL OR NOT EXISTS (SELECT 1 FROM contracts_immo c WHERE c.id = v_cid) THEN PERFORM immo_raise('param', 'Eine Mieterzeile nennt keinen bekannten Vertrag', jsonb_build_object('field', 'tenants.contract_id', 'contract_id', v_cid)); END IF;
        v_uid := COALESCE(immo_pj_int(v_item, 'unit_id'), (SELECT o.unit_id FROM contract_objects_immo o WHERE o.contract_id = v_cid AND o.unit_id IS NOT NULL ORDER BY (o.object_role_code = 'main') DESC, o.id LIMIT 1));
        IF v_uid IS NULL OR NOT EXISTS (SELECT 1 FROM units_immo u WHERE u.id = v_uid) THEN PERFORM immo_raise('param', 'Für den Vertrag ist keine Einheit bekannt; unit_id angeben', jsonb_build_object('field', 'tenants.unit_id', 'contract_id', v_cid)); END IF;
        v_ufrom := COALESCE(immo_pj_date(v_item, 'use_from'), v_from);
        v_uto := COALESCE(immo_pj_date(v_item, 'use_to'), v_to);
        IF v_uto < v_ufrom OR v_ufrom < v_from OR v_uto > v_to THEN PERFORM immo_raise('param', 'Der Nutzungszeitraum der Mieterzeile liegt außerhalb des Abrechnungszeitraums', jsonb_build_object('field', 'tenants.use_from', 'contract_id', v_cid)); END IF;
        v_costs := immo_try_numeric(COALESCE(v_item ->> 'total_costs', v_item ->> 'cost_share'));
        IF v_costs IS NULL THEN PERFORM immo_raise('param', 'Der Kostenanteil der Mieterzeile fehlt', jsonb_build_object('field', 'tenants.total_costs', 'contract_id', v_cid)); END IF;
        v_given_bal := immo_try_numeric(v_item ->> 'balance');
        v_prepay := immo_try_numeric(COALESCE(v_item ->> 'prepay_total', v_item ->> 'prepayments'));
        IF v_prepay IS NULL AND v_given_bal IS NULL THEN PERFORM immo_raise('param', 'Vorauszahlungen oder Saldo der Mieterzeile fehlen', jsonb_build_object('field', 'tenants.prepay_total', 'contract_id', v_cid)); END IF;
        IF v_prepay IS NULL THEN v_prepay := v_costs - v_given_bal; END IF;
        v_bal := COALESCE(v_given_bal, v_costs - v_prepay);
        IF abs(v_costs - v_prepay - v_bal) > 0.02 THEN
            v_warn := v_warn || jsonb_build_object('code', 'BALANCE-MISMATCH', 'contract_id', v_cid, 'message', 'Kostenanteil minus Vorauszahlung ergibt nicht den angegebenen Saldo; der angegebene Saldo wurde übernommen',
                                                  'computed', round(v_costs - v_prepay, 2), 'given', v_bal);
        END IF;
        v_deliv := COALESCE(immo_pj_date(v_item, 'delivered_on'), v_def_deliv);
        v_sent := COALESCE(immo_pj_date(v_item, 'sent_on'), v_deliv);
        IF v_deliv IS NOT NULL AND v_deliv < v_to THEN PERFORM immo_raise('param', 'Das Zustelldatum liegt vor dem Ende des Abrechnungszeitraums', jsonb_build_object('field', 'tenants.delivered_on', 'contract_id', v_cid)); END IF;
        v_objuntil := CASE WHEN v_deliv IS NOT NULL THEN (v_deliv + make_interval(months => v_objm::integer))::date END;
        v_capped := v_deliv IS NOT NULL AND v_bal > 0 AND v_deliv > v_deadline AND COALESCE(immo_p1_usage_class(v_cid), 'residential') IN ('residential', 'mixed');
        v_ctr := NULL; v_party := NULL;
        SELECT x.o_party, x.o_contract INTO v_party, v_ctr FROM immo_p1_unit_user(v_uid, v_uto) x;
        IF v_ctr IS DISTINCT FROM v_cid THEN v_party := NULL; END IF;
        -- ohne Angabe und ohne Belegung: Hauptmieter des Vertrags zum Ende des Nutzungszeitraums
        IF v_party IS NULL THEN v_party := immo_p9e_contract_tenant(v_cid, v_uto); END IF;
        v_name := COALESCE(immo_pj_text(v_item, 'recipient_name'), CASE WHEN v_party IS NOT NULL THEN immo_party_name(v_party, v_uto) END);
        SELECT COALESCE(u.unit_no || ' ', '') || u.name INTO v_ulabel FROM units_immo u WHERE u.id = v_uid;
        SELECT c.contract_no INTO v_cno FROM contracts_immo c WHERE c.id = v_cid;
        v_n := v_n + 1;
        IF v_deliv IS NOT NULL THEN v_deliv_n := v_deliv_n + 1; ELSE v_open_n := v_open_n + 1; END IF;
        INSERT INTO settlement_tenants_immo (settlement_id, unit_id, contract_id, party_id, recipient_kind_code, use_from, use_to, use_days, period_days, total_costs, prepay_mode_code,
               prepay_used, prepay_actual, balance, balance_payable, deadline_on, claim_capped, delivery_status_code, sent_on, delivered_on, objection_until, statement_document_id,
               recipient_name, unit_label, contract_no, note)
        VALUES (v_id, v_uid, v_cid, v_party, 'tenant', v_ufrom, v_uto, (v_uto - v_ufrom) + 1, v_days, round(v_costs, 2), 'contract_target',
               round(v_prepay, 2), round(v_prepay, 2), round(v_bal, 2), CASE WHEN v_capped THEN 0 ELSE round(v_bal, 2) END, v_deadline, v_capped,
               CASE WHEN v_deliv IS NOT NULL THEN 'delivered' WHEN v_sent IS NOT NULL THEN 'sent' ELSE 'pending' END, v_sent, v_deliv, v_objuntil, immo_pj_int(v_item, 'statement_document_id'),
               v_name, v_ulabel, v_cno, immo_pj_text(v_item, 'note'));
        v_tot_costs := v_tot_costs + round(v_costs, 2); v_tot_pre := v_tot_pre + round(v_prepay, 2); v_tot_bal := v_tot_bal + round(v_bal, 2);
    END LOOP;

    v_status := CASE WHEN v_open_n = 0 THEN 'delivered' ELSE 'final' END;
    UPDATE settlements_immo SET total_costs = v_head_costs, total_tenant_share = v_tot_costs,
           total_landlord_share = CASE WHEN v_head_costs IS NOT NULL THEN v_head_costs - v_tot_costs END,
           total_prepayments = v_tot_pre, total_balance = v_tot_bal,
           is_locked = true, status_code = v_status, finalized_at = now(), finalized_by = immo_current_employee(), calculated_at = now(), calculated_by = immo_current_employee()
     WHERE id = v_id;
    PERFORM set_config('oserp.allow_locked_write', 'on', true);
    v_hash := immo_p1g_snapshot_hash(v_id);
    UPDATE settlements_immo SET snapshot_hash = v_hash WHERE id = v_id;
    PERFORM set_config('oserp.allow_locked_write', 'off', true);
    IF v_open_n > 0 THEN
        v_cl := immo_clarification_create(jsonb_build_object('topic_code', 'delivery_date', 'entity_type', 'settlement', 'entity_id', v_id, 'owner_id', g.owner_id,
            'question', 'Wann wurde die importierte Abrechnung ' || to_char(v_from, 'DD.MM.YYYY') || ' bis ' || to_char(v_to, 'DD.MM.YYYY') || ' dem Mieter zugestellt?',
            'explanation', 'Für ' || v_open_n || ' Mieterzeile(n) fehlt das Zustelldatum; ohne Datum lässt sich nicht beurteilen, ob die Abrechnungsfrist (' || to_char(v_deadline, 'DD.MM.YYYY') || ') eingehalten wurde. Die Abrechnung gilt bis zur Klärung als erledigt.',
            'dedupe_key', 'import-delivery:' || v_id, 'origin_code', 'import', 'blocks_finalize', false, 'answer_type_code', 'date'));
    END IF;
    PERFORM immo_audit_event('import_legacy', 'settlement', v_id, COALESCE(v_source, 'Import einer Alt-Abrechnung'),
        jsonb_build_object('table', 'settlements_immo', 'tenants', v_n, 'delivered', v_deliv_n, 'document_id', v_doc, 'snapshot_hash', v_hash));
    IF v_charges THEN v_ch := immo_charges_from_settlement(v_id, immo_current_employee()); END IF;
    RETURN immo_ok(jsonb_build_object('settlement_id', v_id, 'settlement', immo_p1g_head(v_id), 'tenants', v_n, 'delivered', v_deliv_n, 'delivery_unknown', v_open_n,
        'deadline_on', v_deadline, 'clarification_id', v_cl, 'charges', v_ch, 'warnings', v_warn, 'totals', jsonb_build_object('total_costs', v_head_costs, 'tenant_share', v_tot_costs,
        'prepayments', v_tot_pre, 'balance', v_tot_bal)));
END
$$;
COMMENT ON FUNCTION immo_settlement_import_legacy(jsonb) IS 'Importiert eine Alt-Abrechnung aus der Zeit vor der Software: Kopf mit is_imported, Summen je Mieterzeile, sofort festgeschrieben, ohne Rechenzeilen und ohne Sollstellung (create_charges = true erzeugt sie); ohne Zustelldatum entsteht der Klärungspunkt "Wann zugestellt?"';

CREATE OR REPLACE FUNCTION immo_api_immo_settlement_import_legacy(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.finalize', immo_p1i_scope(p, 'group'));
    RETURN immo_api_wrap(immo_settlement_import_legacy(p), 'import');
END $$;
COMMENT ON FUNCTION immo_api_immo_settlement_import_legacy(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): importiert eine Alt-Abrechnung (bereits zugestellt, nur Summen je Mieter); prüft Recht settlement.finalize für den Abrechnungskreis';

-- Zustelldatum einer importierten Mieterzeile nachtragen (beantwortet den Klärungspunkt "Wann zugestellt?")
-- {settlement_tenant_id, delivered_on, sent_on?}; nur für importierte Abrechnungen (sonst immoRecordSettlementDelivery)
CREATE OR REPLACE FUNCTION immo_settlement_import_delivery(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_tid integer := immo_pj_int(p, 'settlement_tenant_id');
    t settlement_tenants_immo%ROWTYPE; s settlements_immo%ROWTYPE;
    v_deliv date := immo_pj_date(p, 'delivered_on'); v_sent date := immo_pj_date(p, 'sent_on');
    v_objm numeric; v_open integer; v_late boolean;
BEGIN
    IF v_tid IS NULL THEN PERFORM immo_raise('param', 'Die Mieterzeile fehlt', jsonb_build_object('field', 'settlement_tenant_id')); END IF;
    SELECT * INTO t FROM settlement_tenants_immo WHERE id = v_tid;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Mieterzeile nicht gefunden', jsonb_build_object('settlement_tenant_id', v_tid)); END IF;
    s := immo_p1g_settlement_lock(t.settlement_id);
    IF NOT COALESCE(s.is_imported, false) THEN PERFORM immo_raise('state', 'Nur für importierte Abrechnungen; sonst die Zustellung über die Zustellerfassung buchen', jsonb_build_object('settlement_id', s.id)); END IF;
    IF v_deliv IS NULL THEN PERFORM immo_raise('param', 'Das Zustelldatum fehlt', jsonb_build_object('field', 'delivered_on')); END IF;
    IF v_deliv < s.period_to THEN PERFORM immo_raise('param', 'Das Zustelldatum liegt vor dem Ende des Abrechnungszeitraums', jsonb_build_object('field', 'delivered_on')); END IF;
    IF v_sent IS NOT NULL AND v_sent > v_deliv THEN PERFORM immo_raise('param', 'Der Zugang liegt vor der Absendung', jsonb_build_object('field', 'sent_on')); END IF;
    v_objm := immo_p1_legal_num('immo.556.objection_months', s.period_to, s.owner_id);
    v_late := v_deliv > COALESCE(t.deadline_on, s.deadline_on) AND t.balance > 0 AND COALESCE(immo_p1_usage_class(t.contract_id), 'residential') IN ('residential', 'mixed');
    PERFORM set_config('oserp.allow_locked_write', 'on', true);
    UPDATE settlement_tenants_immo SET delivered_on = v_deliv, sent_on = COALESCE(v_sent, sent_on, v_deliv), delivery_status_code = 'delivered',
           objection_until = (v_deliv + make_interval(months => v_objm::integer))::date, claim_capped = v_late, balance_payable = CASE WHEN v_late THEN 0 ELSE balance END WHERE id = v_tid;
    SELECT count(*) INTO v_open FROM settlement_tenants_immo x WHERE x.settlement_id = s.id AND x.contract_id IS NOT NULL AND x.delivered_on IS NULL;
    IF v_open = 0 THEN UPDATE settlements_immo SET status_code = 'delivered' WHERE id = s.id; END IF;
    PERFORM set_config('oserp.allow_locked_write', 'off', true);
    IF v_open = 0 THEN
        UPDATE clarifications_immo SET status_code = 'answered', answered_at = now(), answer_text = to_char(v_deliv, 'DD.MM.YYYY'), answer_value = to_jsonb(v_deliv::text)
         WHERE dedupe_key = 'import-delivery:' || s.id AND status_code IN ('open', 'snoozed');
    END IF;
    RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'settlement_tenant_id', v_tid, 'delivered_on', v_deliv, 'deadline_on', COALESCE(t.deadline_on, s.deadline_on), 'late', v_deliv > COALESCE(t.deadline_on, s.deadline_on),
        'claim_capped', v_late, 'open_deliveries', v_open, 'status', (SELECT status_code FROM settlements_immo WHERE id = s.id)));
END
$$;
COMMENT ON FUNCTION immo_settlement_import_delivery(jsonb) IS 'Trägt das Zustelldatum einer Mieterzeile einer importierten Abrechnung nach (Frist fristgerecht oder verspätet, Klärungspunkt erledigt) {settlement_tenant_id, delivered_on, sent_on?}';

CREATE OR REPLACE FUNCTION immo_api_immo_settlement_import_delivery(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.finalize', immo_p1i_scope(p, 'tenant'));
    RETURN immo_api_wrap(immo_settlement_import_delivery(p), 'delivery');
END $$;
COMMENT ON FUNCTION immo_api_immo_settlement_import_delivery(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Zustelldatum einer importierten Alt-Abrechnung nachtragen; prüft Recht settlement.finalize';

-- ---------------------------------------------------------------------------------------------------------------------
-- Aufgabe 6: Kostenpositionen mit angesetztem Anteil (Leistungszeitraum über den Abrechnungszeitraum hinaus)
-- ---------------------------------------------------------------------------------------------------------------------
-- Positionen einer berechneten Abrechnung mit angesetztem Anteil: Beträge, Tage im und außerhalb des Zeitraums, Rest
CREATE OR REPLACE FUNCTION immo_p9d_settlement_cost_items_core(p_settlement_id integer) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('cost_type_code', y.cost_type_code, 'cost_item_id', y.item_id, 'title', y.title, 'invoice_no', y.invoice_no,
               'period_from', y.pfrom, 'period_to', y.pto, 'principle', y.principle, 'days_total', y.days_total, 'days_in', y.days_in, 'days_rest', y.days_total - y.days_in,
               'amount_applied', round(y.amount, 2), 'amount_full', round(y.amount_full, 2), 'amount_rest', round(y.amount_full - y.amount, 2),
               'fraction', CASE WHEN y.amount_full <> 0 THEN round(y.amount / y.amount_full, 8) END,
               'is_prorated', y.principle <> 'cash_basis' AND y.days_in < y.days_total, 'cash_date', y.cash_date) ORDER BY y.cost_type_code, y.item_id), '[]'::jsonb)
      FROM (SELECT x.cost_type_code, x.item_id, min(x.title) AS title, min(x.invoice_no) AS invoice_no, min(x.pfrom) AS pfrom, min(x.pto) AS pto, min(x.principle) AS principle,
                   min(x.days_total) AS days_total, min(x.days_in) AS days_in, sum(x.amount) AS amount, sum(x.amount_full) AS amount_full, min(x.cash_date) AS cash_date
              FROM (SELECT c.cost_type_code, (e ->> 'item_id')::integer AS item_id, e ->> 'title' AS title, e ->> 'invoice_no' AS invoice_no, e ->> 'period_from' AS pfrom, e ->> 'period_to' AS pto,
                           e ->> 'principle' AS principle, (e ->> 'days_total')::integer AS days_total, (e ->> 'days_in')::integer AS days_in, (e ->> 'amount')::numeric AS amount,
                           (e ->> 'amount_full')::numeric AS amount_full, e ->> 'cash_date' AS cash_date
                      FROM settlement_cost_totals_immo c CROSS JOIN LATERAL jsonb_array_elements(COALESCE(c.source_items, '[]'::jsonb)) e WHERE c.settlement_id = p_settlement_id) x
             GROUP BY x.cost_type_code, x.item_id) y
$$;
COMMENT ON FUNCTION immo_p9d_settlement_cost_items_core(integer) IS 'Kostenpositionen einer berechneten Abrechnung mit angesetztem Anteil, Tagen im Zeitraum, Resttagen und Restbetrag (Kern der Anzeige der anteiligen Abgrenzung)';

-- Verteilerschlüssel einer Kostenart so, wie er gerechnet wurde: Name, Einheit (Symbol) und beides zusammen, z. B. Wohnfläche (m²)
CREATE OR REPLACE FUNCTION immo_p9d_key_info(p_settlement_id integer, p_cost_type text) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('key_label', x.lbl, 'key_unit', x.sym, 'key_unit_code', x.uc,
                              'key_label_full', CASE WHEN x.lbl IS NULL THEN NULL WHEN x.sym IS NULL THEN x.lbl ELSE x.lbl || ' (' || x.sym || ')' END)
      FROM (SELECT COALESCE(NULLIF((SELECT string_agg(DISTINCT l.key_label, ', ') FROM settlement_lines_immo l
                                     WHERE l.settlement_id = p_settlement_id AND l.cost_type_code = p_cost_type AND l.key_label IS NOT NULL
                                       AND l.line_kind_code IN ('cost_share', 'direct_cost', 'owner_share', 'vacancy_share')), ''),
                            (SELECT c.key_text FROM settlement_cost_totals_immo c WHERE c.settlement_id = p_settlement_id AND c.cost_type_code = p_cost_type)) AS lbl,
                   (SELECT COALESCE(mu.symbol, mu.name) FROM measure_units_immo mu WHERE mu.code = u.uc) AS sym, u.uc
              FROM (SELECT COALESCE((SELECT min(l.key_unit_code) FROM settlement_lines_immo l WHERE l.settlement_id = p_settlement_id AND l.cost_type_code = p_cost_type AND l.key_unit_code IS NOT NULL),
                                    (SELECT c.key_unit_code FROM settlement_cost_totals_immo c WHERE c.settlement_id = p_settlement_id AND c.cost_type_code = p_cost_type)) AS uc) u) x
$$;
COMMENT ON FUNCTION immo_p9d_key_info(integer, text) IS 'Tatsächlich verwendeter Verteilerschlüssel einer Kostenart der Abrechnung: key_label, key_unit (Symbol), key_unit_code, key_label_full (Name und Einheit)';

-- Kostenpositionen für die Oberfläche: Kern plus Bezeichnung, Kostenart, umlagefähiger Betrag, Schlüssel, Beleg
CREATE OR REPLACE FUNCTION immo_p9d_settlement_cost_items(p_settlement_id integer) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(b.j || jsonb_build_object(
               'id', (b.j ->> 'cost_item_id')::integer, 'cost_type_name', ct.name, 'label', b.j ->> 'title', 'amount', b.j -> 'amount_applied',
               'allocable_share', round((b.j ->> 'amount_applied')::numeric * COALESCE(tot.allocable_total / NULLIF(tot.gross_total, 0), 1), 2),
               'allocation_key', jsonb_build_object('code', k.code, 'name', k.name),
               'has_document', (ci.document_id IS NOT NULL OR ci.ai_extraction_id IS NOT NULL OR ci.ap_id IS NOT NULL), 'document_id', ci.document_id, 'ap_id', ci.ap_id)
               ORDER BY b.j ->> 'cost_type_code', (b.j ->> 'cost_item_id')::integer), '[]'::jsonb)
      FROM jsonb_array_elements(immo_p9d_settlement_cost_items_core(p_settlement_id)) b(j)
      LEFT JOIN cost_items_immo ci ON ci.id = (b.j ->> 'cost_item_id')::integer
      LEFT JOIN cost_types_immo ct ON ct.code = b.j ->> 'cost_type_code'
      LEFT JOIN settlement_cost_totals_immo tot ON tot.settlement_id = p_settlement_id AND tot.cost_type_code = b.j ->> 'cost_type_code'
      LEFT JOIN LATERAL (SELECT l.key_type_code AS code, l.key_label AS name FROM settlement_lines_immo l
                          WHERE l.settlement_id = p_settlement_id AND l.cost_type_code = b.j ->> 'cost_type_code' AND l.key_type_code IS NOT NULL
                          ORDER BY l.id LIMIT 1) k ON true
$$;
COMMENT ON FUNCTION immo_p9d_settlement_cost_items(integer) IS 'Kostenpositionen einer berechneten Abrechnung für die Oberfläche: id, Kostenart (Code, Name), Bezeichnung, Betrag, Zeitraum, umlagefähiger Betrag, Verteilerschlüssel, Beleg, anteilige Abgrenzung (is_prorated, days_in, days_total, amount_rest)';

-- Positionen eines Kreises im Zeitraum (vor der Berechnung): gleiche Felder, nach Leistungszeitraum oder Abflussprinzip
CREATE OR REPLACE FUNCTION immo_p9d_cost_item_rows(p_group integer, p_from date, p_to date) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('cost_type_code', y.cost_type_code, 'cost_item_id', y.id, 'title', y.title, 'invoice_no', y.invoice_no,
               'period_from', y.period_from, 'period_to', y.period_to, 'principle', y.principle, 'days_total', y.days_total, 'days_in', y.days_in, 'days_rest', y.days_total - y.days_in,
               'amount_applied', round(y.amt * y.frac, 2), 'amount_full', round(y.amt, 2), 'amount_rest', round(y.amt - y.amt * y.frac, 2), 'fraction', round(y.frac, 8),
               'is_prorated', y.principle <> 'cash_basis' AND y.days_in < y.days_total) ORDER BY y.cost_type_code, y.id), '[]'::jsonb)
      FROM (SELECT c.cost_type_code, c.id, c.title, c.invoice_no, c.period_from, c.period_to, COALESCE(NULLIF(c.cost_principle_code, ''), 'accrual_by_period') AS principle,
                   (c.period_to - c.period_from) + 1 AS days_total,
                   GREATEST(0, LEAST(c.period_to, p_to) - GREATEST(c.period_from, p_from) + 1) AS days_in, COALESCE(c.amount_gross, c.amount_net) AS amt,
                   CASE WHEN COALESCE(NULLIF(c.cost_principle_code, ''), 'accrual_by_period') = 'cash_basis' THEN (CASE WHEN COALESCE(c.paid_on, c.invoice_date) BETWEEN p_from AND p_to THEN 1 ELSE 0 END)::numeric
                        ELSE GREATEST(0, LEAST(c.period_to, p_to) - GREATEST(c.period_from, p_from) + 1)::numeric / ((c.period_to - c.period_from) + 1) END AS frac
              FROM immo_p1g_group_items(p_group, p_from, p_to) c WHERE c.status_code = 'confirmed') y
$$;
COMMENT ON FUNCTION immo_p9d_cost_item_rows(integer, date, date) IS 'Kostenpositionen eines Abrechnungskreises im Zeitraum mit angesetztem Anteil und Resttagen (Leistungszeitraum oder Abflussprinzip)';

-- ---------------------------------------------------------------------------------------------------------------------
-- Eigentümerweite Fristenliste der Abrechnungen (je Haus und Jahr, auch ohne Abrechnung)
-- {owner_id?, as_of?, year?} -> {as_of, rows:[{settlement_id|null, building_id, building_name, owner_id, period_from, period_to, status_code, deadline_on, days_left,
--  delivered_count, tenant_count, ampel (red|yellow|green|done), todo_count, is_imported, late_count, deadline_state (done|late|delivery_unknown|overdue|soon|ok), deadline_state_text}],
-- counts:{red,yellow,green,done}}; days_left ist bei importierten Abrechnungen ohne vollständiges Zustelldatum null
-- Jahre: year, sonst das letzte abgelaufene Jahr zum Stichtag und jedes Jahr mit einer noch nicht erledigten Abrechnung. Ein Haus mit umlagefähigem
-- Mietverhältnis (Vorauszahlung mit Abrechnungsbezug) im Jahr, aber ohne Abrechnung, erscheint mit settlement_id null und der Frist aus dem Rechtsparameter.
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_settlement_deadline_overview(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_owner  integer := immo_pj_int(p, 'owner_id');
    v_asof   date := COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE);
    v_year   integer := immo_pj_int(p, 'year');
    v_rows   jsonb;
    v_bld    integer := immo_pj_int(p, 'building_id');
BEGIN
    WITH sb AS (
        -- vorhandene Abrechnungen mit ihren Häusern (je Haus eine Zeile; letzte Fassung gewinnt)
        SELECT DISTINCT ON (b.building_id, s.period_from, s.period_to)
               s.id AS settlement_id, s.billing_group_id, b.building_id, g.owner_id, s.period_from, s.period_to, s.status_code, s.deadline_on, COALESCE(s.is_imported, false) AS is_imported
          FROM settlements_immo s
          JOIN billing_groups_immo g ON g.id = s.billing_group_id
          CROSS JOIN LATERAL immo_p1_group_buildings(s.billing_group_id, s.period_from, s.period_to) b
         WHERE s.status_code NOT IN ('cancelled', 'superseded')
           AND s.scenario IS NULL   -- Szenarien (Vergleichs- und Probeläufe) sind keine gültige Abrechnung und gehören nicht in die Fristenliste
           AND (v_owner IS NULL OR g.owner_id = v_owner)
           AND (v_bld IS NULL OR b.building_id = v_bld)
           AND (v_year IS NULL OR extract(year FROM s.period_to)::integer = v_year)
         ORDER BY b.building_id, s.period_from, s.period_to, s.version_no DESC, s.id DESC
    ), sb_t AS (
        SELECT sb.*,
               (SELECT count(*) FROM settlement_tenants_immo t JOIN recipient_kinds_immo rk ON rk.code = t.recipient_kind_code
                 WHERE t.settlement_id = sb.settlement_id AND t.contract_id IS NOT NULL AND NOT rk.is_landlord_side)::integer AS tenant_count,
               (SELECT count(*) FROM settlement_tenants_immo t JOIN recipient_kinds_immo rk ON rk.code = t.recipient_kind_code
                 WHERE t.settlement_id = sb.settlement_id AND t.contract_id IS NOT NULL AND NOT rk.is_landlord_side AND t.delivered_on IS NOT NULL)::integer AS delivered_count,
               (SELECT count(*) FROM settlement_tenants_immo t JOIN recipient_kinds_immo rk ON rk.code = t.recipient_kind_code
                 WHERE t.settlement_id = sb.settlement_id AND t.contract_id IS NOT NULL AND NOT rk.is_landlord_side AND t.delivered_on IS NOT NULL
                   AND t.delivered_on > COALESCE(t.deadline_on, sb.deadline_on, (sb.period_to + make_interval(months => COALESCE(immo_p4_pnum('immo.556.settlement_deadline_months', sb.period_to, sb.owner_id)::integer, 12)))::date))::integer AS late_count
          FROM sb
         WHERE v_year IS NOT NULL OR extract(year FROM sb.period_to)::integer = extract(year FROM v_asof)::integer - 1
            OR sb.status_code NOT IN ('final', 'sent', 'delivered')
    ), years AS (
        SELECT DISTINCT extract(year FROM period_to)::integer AS y FROM sb_t
        UNION SELECT COALESCE(v_year, extract(year FROM v_asof)::integer - 1)
    ), missing AS (
        -- Häuser mit umlagefähigem Mietverhältnis im Jahr, aber ohne Abrechnung
        SELECT NULL::integer AS settlement_id, (SELECT m.billing_group_id FROM billing_group_members_immo m JOIN billing_groups_immo bg ON bg.id = m.billing_group_id
                 WHERE (m.building_id = bld.building_id OR m.unit_id IN (SELECT u2.id FROM units_immo u2 WHERE u2.building_id = bld.building_id))
                   AND bg.owner_id IS NOT DISTINCT FROM bld.owner_id AND m.valid_from <= make_date(y.y, 12, 31) AND (m.valid_to IS NULL OR m.valid_to >= make_date(y.y, 1, 1))
                 ORDER BY m.valid_from DESC, m.id LIMIT 1) AS billing_group_id, bld.building_id, bld.owner_id, make_date(y.y, 1, 1) AS period_from, make_date(y.y, 12, 31) AS period_to, NULL::text AS status_code,
               NULL::date AS deadline_on, false AS is_imported, 0 AS tenant_count, 0 AS delivered_count, 0 AS late_count
          FROM years y
          CROSS JOIN LATERAL (
              SELECT DISTINCT COALESCE(o.building_id, u.building_id) AS building_id, c0.owner_id
                FROM contracts_immo c0
                JOIN contract_objects_immo o ON o.contract_id = c0.id
                LEFT JOIN units_immo u ON u.id = o.unit_id
               WHERE c0.status_code NOT IN ('cancelled', 'draft')
                 AND c0.valid_from <= make_date(y.y, 12, 31) AND (c0.valid_to IS NULL OR c0.valid_to >= make_date(y.y, 1, 1))
                 AND COALESCE(o.building_id, u.building_id) IS NOT NULL
                 AND (v_owner IS NULL OR c0.owner_id = v_owner)
                 AND (v_bld IS NULL OR COALESCE(o.building_id, u.building_id) = v_bld)
                 AND EXISTS (SELECT 1 FROM contract_items_immo i JOIN contract_item_types_immo it ON it.code = i.item_type_code
                              WHERE i.contract_id = c0.id AND it.is_settlement_relevant AND i.valid_from <= make_date(y.y, 12, 31) AND (i.valid_to IS NULL OR i.valid_to >= make_date(y.y, 1, 1)))
          ) bld
         WHERE NOT EXISTS (SELECT 1 FROM sb x WHERE x.building_id = bld.building_id AND x.period_from <= make_date(y.y, 12, 31) AND x.period_to >= make_date(y.y, 1, 1))
    ), allrows AS (
        SELECT settlement_id, billing_group_id, building_id, owner_id, period_from, period_to, status_code, deadline_on, is_imported, tenant_count, delivered_count, late_count FROM sb_t
        UNION ALL
        SELECT settlement_id, billing_group_id, building_id, owner_id, period_from, period_to, status_code, deadline_on, is_imported, tenant_count, delivered_count, late_count FROM missing
    ), calc AS (
        SELECT a.*,
               COALESCE(a.deadline_on, (a.period_to + make_interval(months => COALESCE(immo_p4_pnum('immo.556.settlement_deadline_months', a.period_to, a.owner_id)::integer, 12)))::date) AS dl,
               CASE WHEN a.settlement_id IS NULL THEN 1
                    -- festgeschriebene oder versendete Abrechnung (auch importierte): es gibt nichts mehr festzuschreiben; offen sind nur Fragen, die an der Abrechnung selbst hängen (z. B. Zustelldatum)
                    WHEN a.status_code IN ('final', 'sent', 'delivered') THEN
                         (SELECT count(*) FROM clarifications_immo c WHERE c.entity_type = 'settlement' AND c.entity_id = a.settlement_id
                             AND c.status_code IN (SELECT cs.code FROM clarification_statuses_immo cs WHERE cs.is_open))::integer
                    ELSE (SELECT count(*) FROM settlement_calc_findings_immo f WHERE f.settlement_id = a.settlement_id AND f.severity_code = 'blocking')::integer
                         + jsonb_array_length(immo_clarification_blockers('settlement', a.settlement_id))::integer END AS todo_count
          FROM allrows a
    ), amp AS (
        SELECT c.*,
               -- importierte Alt-Abrechnung ohne Zustelldatum: keine Restzeit, keine Überfälligkeit (das Zustelldatum fehlt nur)
               CASE WHEN c.is_imported AND c.delivered_count < c.tenant_count THEN NULL ELSE (c.dl - v_asof)::integer END AS days_left,
               CASE WHEN c.tenant_count > 0 AND c.delivered_count = c.tenant_count THEN CASE WHEN c.late_count > 0 THEN 'late' ELSE 'done' END
                    WHEN c.is_imported AND c.tenant_count > 0 THEN 'delivery_unknown'
                    WHEN c.is_imported THEN 'delivery_unknown'
                    WHEN c.dl < v_asof THEN 'overdue'
                    WHEN c.dl - v_asof < 90 THEN 'soon'
                    ELSE 'ok' END AS deadline_state,
               CASE WHEN c.tenant_count > 0 AND c.delivered_count = c.tenant_count THEN 'done'
                    WHEN c.is_imported THEN 'yellow'
                    WHEN c.dl - v_asof < 30 THEN 'red'
                    WHEN c.dl - v_asof < 90 THEN 'yellow'
                    ELSE 'green' END AS ampel
          FROM calc c
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object('settlement_id', m.settlement_id, 'billing_group_id', m.billing_group_id, 'building_id', m.building_id, 'building_name', COALESCE(immo_short_building(m.building_id), bd.name), 'owner_id', m.owner_id,
               'period_from', m.period_from, 'period_to', m.period_to, 'status_code', m.status_code, 'deadline_on', m.dl, 'days_left', m.days_left,
               'delivered_count', m.delivered_count, 'tenant_count', m.tenant_count, 'ampel', m.ampel, 'todo_count', m.todo_count, 'is_imported', m.is_imported,
               'deadline_state', m.deadline_state, 'late_count', m.late_count,
               'deadline_state_text', CASE m.deadline_state WHEN 'delivery_unknown' THEN 'Zustelldatum fehlt' WHEN 'late' THEN 'nach Fristablauf zugestellt' WHEN 'done' THEN 'zugestellt'
                                                           WHEN 'overdue' THEN 'Frist überschritten' WHEN 'soon' THEN 'Frist läuft bald ab' ELSE 'Frist läuft' END)
               ORDER BY CASE m.ampel WHEN 'red' THEN 1 WHEN 'yellow' THEN 2 WHEN 'green' THEN 3 ELSE 4 END, m.dl, m.building_id), '[]'::jsonb)
      INTO v_rows
      FROM amp m JOIN buildings_immo bd ON bd.id = m.building_id;
    RETURN immo_ok(jsonb_build_object('as_of', v_asof, 'rows', v_rows,
        'counts', jsonb_build_object('red', (SELECT count(*) FROM jsonb_array_elements(v_rows) r WHERE r ->> 'ampel' = 'red'),
                                     'yellow', (SELECT count(*) FROM jsonb_array_elements(v_rows) r WHERE r ->> 'ampel' = 'yellow'),
                                     'green', (SELECT count(*) FROM jsonb_array_elements(v_rows) r WHERE r ->> 'ampel' = 'green'),
                                     'done', (SELECT count(*) FROM jsonb_array_elements(v_rows) r WHERE r ->> 'ampel' = 'done'))));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_get_settlement_deadline_overview(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.read', immo_p1i_scope(p, 'owner'));
    RETURN immo_api_wrap(immo_settlement_deadline_overview(p), 'deadline_overview');
END $$;

COMMENT ON FUNCTION immo_settlement_deadline_overview(jsonb) IS '{owner_id?, as_of?, year?}: Fristenliste der Abrechnungen je Haus und Jahr (§ 556 Abs. 3 BGB) mit Ampel (red, yellow, green, done), auch für Häuser mit umlagefähigem Mietverhältnis ohne Abrechnung (settlement_id null)';
COMMENT ON FUNCTION immo_api_get_settlement_deadline_overview(jsonb) IS 'API-Aktion getSettlementDeadlineOverview (jsonb nach jsonb, über immo_api): eigentümerweite Fristenliste der Abrechnungen; prüft zuerst Recht und Geltungsbereich';

-- ---------------------------------------------------------------------------------------------------------------------
-- Eingangsrechnungen zum Übernehmen als Kostenposten (nur Standardtabellen ap und vendor)
-- {search?, vendor_id?, date_from?, date_to?, limit? (Standard 50, höchstens 500), only_unassigned? (Standard true)}
-- -> {rows:[{ap_id, invnumber, vendor_name, transdate, amount, netamount, already_assigned}]}
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_incoming_invoices_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_search text := NULLIF(btrim(COALESCE(immo_pj_text(p, 'search'), '')), '');
    v_vendor integer := immo_pj_int(p, 'vendor_id');
    v_from   date := immo_pj_date(p, 'date_from');
    v_to     date := immo_pj_date(p, 'date_to');
    v_limit  integer := LEAST(GREATEST(COALESCE(immo_pj_int(p, 'limit'), 50), 1), 500);
    v_only   boolean := COALESCE(immo_pj_bool(p, 'only_unassigned', true), true);
    v_rows   jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.transdate DESC NULLS LAST, x.ap_id DESC), '[]'::jsonb) INTO v_rows
      FROM (SELECT a.id AS ap_id, a.invnumber, v.name AS vendor_name, a.transdate, a.amount, a.netamount,
                   EXISTS (SELECT 1 FROM cost_items_immo c WHERE c.ap_id = a.id AND c.status_code <> 'void') AS already_assigned
              FROM ap a LEFT JOIN vendor v ON v.id = a.vendor_id
             WHERE COALESCE(a.storno, false) = false
               AND (v_vendor IS NULL OR a.vendor_id = v_vendor)
               AND (v_from IS NULL OR a.transdate >= v_from) AND (v_to IS NULL OR a.transdate <= v_to)
               AND (v_search IS NULL OR a.invnumber ILIKE '%' || replace(replace(v_search, '%', ''), '_', '') || '%' OR v.name ILIKE '%' || replace(replace(v_search, '%', ''), '_', '') || '%')
               AND (NOT v_only OR NOT EXISTS (SELECT 1 FROM cost_items_immo c WHERE c.ap_id = a.id AND c.status_code <> 'void'))
             ORDER BY a.transdate DESC NULLS LAST, a.id DESC LIMIT v_limit) x;
    RETURN immo_ok(jsonb_build_object('rows', v_rows));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_list_incoming_invoices(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.read', immo_p1i_scope(p, 'owner'));
    RETURN immo_api_wrap(immo_incoming_invoices_list(p), 'incoming_invoices');
END $$;

COMMENT ON FUNCTION immo_incoming_invoices_list(jsonb) IS '{search?, vendor_id?, date_from?, date_to?, limit?, only_unassigned?}: Eingangsrechnungen (ap, vendor) zum Übernehmen als Kostenposten mit Kennzeichen already_assigned';
COMMENT ON FUNCTION immo_api_list_incoming_invoices(jsonb) IS 'API-Aktion listIncomingInvoices (jsonb nach jsonb, über immo_api): Eingangsrechnungen zur Auswahl; prüft zuerst Recht und Geltungsbereich';

-- ---------------------------------------------------------------------------------------------------------------------
-- Gesetzlicher Rechenweg gegen bisherige Praxis (Profil replica) je Mieter und Kostenart, ohne bleibende Szenario-Abrechnung:
-- beide Profile werden in einer Subtransaktion als Szenarien gerechnet; eine Ausnahme am Ende rollt alles zurück, das Ergebnis reist im Detail der Ausnahme
-- {settlement_id} -> {settlement_id, tenants:[{settlement_tenant_id, name, legal_result, replica_result, diff, legal_balance, replica_balance,
--    lines:[{cost_type_code, cost_type_name, legal_amount, replica_amount, diff}]}], totals:{legal_result, replica_result, diff}}
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_settlement_compare_practice(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s       settlements_immo%ROWTYPE := immo_p1g_settlement(immo_pj_int(p, 'settlement_id'));
    v_scen  text := 'vergleich-' || substr(md5(random()::text || clock_timestamp()::text), 1, 10);
    v_prof  text;
    v_id    integer;
    v_ids   jsonb := '{}'::jsonb;
    v_res   jsonb;
    v_det   text;
BEGIN
    BEGIN
        FOREACH v_prof IN ARRAY ARRAY['legal', 'replica'] LOOP
            v_res := immo_settlement_create(jsonb_build_object('billing_group_id', s.billing_group_id, 'settlement_kind_code', s.settlement_kind_code,
                        'period_from', s.period_from, 'period_to', s.period_to, 'calc_profile_code', v_prof, 'scenario', v_scen || '-' || v_prof,
                        'time_basis_code', s.time_basis_code, 'cost_principle_code', s.cost_principle_code));
            v_id := COALESCE((v_res ->> 'settlement_id')::integer, (v_res #>> '{settlement,id}')::integer, (v_res ->> 'id')::integer);
            PERFORM immo_settlement_calculate(v_id, '{}'::jsonb);
            v_ids := v_ids || jsonb_build_object(v_prof, v_id);
        END LOOP;
        v_res := jsonb_build_object('settlement_id', s.id, 'tenants', COALESCE((
            SELECT jsonb_agg(jsonb_build_object('settlement_tenant_id', b.id, 'name', b.recipient_name, 'unit_label', b.unit_label,
                       'legal_result', COALESCE(lt.total_costs, 0), 'replica_result', COALESCE(rt.total_costs, 0), 'diff', COALESCE(rt.total_costs, 0) - COALESCE(lt.total_costs, 0),
                       'legal_balance', lt.balance, 'replica_balance', rt.balance,
                       'lines', COALESCE((SELECT jsonb_agg(jsonb_build_object('cost_type_code', k.ct, 'cost_type_name', COALESCE(cn.name, k.ct), 'legal_amount', COALESCE(k.la, 0), 'replica_amount', COALESCE(k.ra, 0),
                                                                         'diff', COALESCE(k.ra, 0) - COALESCE(k.la, 0)) ORDER BY k.ct)
                                            FROM (SELECT COALESCE(a.ct, c.ct) AS ct, a.amt AS la, c.amt AS ra
                                                    FROM (SELECT l.cost_type_code AS ct, sum(l.amount) AS amt FROM settlement_lines_immo l LEFT JOIN recipient_kinds_immo rk ON rk.code = l.recipient_kind_code
                                                           WHERE l.settlement_tenant_id = lt.id AND NOT (l.line_kind_code IN ('pre_deduction', 'owner_share', 'vacancy_share', 'co2_landlord') OR COALESCE(rk.is_landlord_side, false))
                                                           GROUP BY l.cost_type_code) a
                                                    FULL JOIN (SELECT l.cost_type_code AS ct, sum(l.amount) AS amt FROM settlement_lines_immo l LEFT JOIN recipient_kinds_immo rk ON rk.code = l.recipient_kind_code
                                                           WHERE l.settlement_tenant_id = rt.id AND NOT (l.line_kind_code IN ('pre_deduction', 'owner_share', 'vacancy_share', 'co2_landlord') OR COALESCE(rk.is_landlord_side, false))
                                                           GROUP BY l.cost_type_code) c ON c.ct = a.ct) k
                                            LEFT JOIN cost_types_immo cn ON cn.code = k.ct), '[]'::jsonb))
                       ORDER BY b.use_from, b.id)
              FROM settlement_tenants_immo b
              LEFT JOIN settlement_tenants_immo lt ON lt.settlement_id = (v_ids ->> 'legal')::integer AND lt.contract_id IS NOT DISTINCT FROM b.contract_id AND lt.unit_id IS NOT DISTINCT FROM b.unit_id AND lt.use_from IS NOT DISTINCT FROM b.use_from
              LEFT JOIN settlement_tenants_immo rt ON rt.settlement_id = (v_ids ->> 'replica')::integer AND rt.contract_id IS NOT DISTINCT FROM b.contract_id AND rt.unit_id IS NOT DISTINCT FROM b.unit_id AND rt.use_from IS NOT DISTINCT FROM b.use_from
             WHERE b.settlement_id = s.id AND b.contract_id IS NOT NULL), '[]'::jsonb));
        v_res := v_res || jsonb_build_object('totals', jsonb_build_object(
            'legal_result', COALESCE((SELECT sum((t ->> 'legal_result')::numeric) FROM jsonb_array_elements(v_res -> 'tenants') t), 0),
            'replica_result', COALESCE((SELECT sum((t ->> 'replica_result')::numeric) FROM jsonb_array_elements(v_res -> 'tenants') t), 0),
            'diff', COALESCE((SELECT sum((t ->> 'diff')::numeric) FROM jsonb_array_elements(v_res -> 'tenants') t), 0)));
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'IMMO_P9D_COMPARE', DETAIL = v_res::text;
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM <> 'IMMO_P9D_COMPARE' THEN RAISE; END IF;
        GET STACKED DIAGNOSTICS v_det = PG_EXCEPTION_DETAIL;
        RETURN immo_ok(v_det::jsonb);
    END;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_compare_settlement_practice(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_p1i_check('settlement.read', immo_p1i_scope(p, 'settlement'));
    RETURN immo_api_wrap(immo_settlement_compare_practice(p), 'practice_comparison');
END $$;

COMMENT ON FUNCTION immo_settlement_compare_practice(jsonb) IS '{settlement_id}: gesetzlicher Rechenweg gegen die bisherige Praxis (Profil replica) je Mieter und Kostenart; beide Profile werden als Szenario in einer Subtransaktion gerechnet und verworfen, es bleibt nichts zurück';
COMMENT ON FUNCTION immo_api_compare_settlement_practice(jsonb) IS 'API-Aktion compareSettlementPractice (jsonb nach jsonb, über immo_api): Vergleich gesetzlich gegen bisherige Praxis ohne bleibende Szenario-Abrechnung; prüft zuerst Recht und Geltungsbereich';

-- ---------------------------------------------------------------------------------------------------------------------
-- Zählerbaum einer Einheit oder eines Grundstücks (Wurzeln: Messstellen der Einheit oder des Grundstücks, die in keinem Term Kind sind)
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_meter_tree_scope(p_unit_id integer, p_plot_id integer, p_on date DEFAULT NULL, p_to date DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_on    date := COALESCE(p_on, CURRENT_DATE);
    v_roots jsonb := '[]'::jsonb;
    r       record;
BEGIN
    IF p_unit_id IS NULL AND p_plot_id IS NULL THEN PERFORM immo_raise('param', 'Einheit oder Grundstück fehlt', jsonb_build_object('field', 'unit_id,plot_id')); END IF;
    FOR r IN SELECT p.id FROM meter_points_immo p
              WHERE ((p_unit_id IS NOT NULL AND p.unit_id = p_unit_id) OR (p_plot_id IS NOT NULL AND p.plot_id = p_plot_id))
                AND p.valid_from <= v_on AND (p.valid_to IS NULL OR p.valid_to >= v_on)
                AND NOT EXISTS (SELECT 1 FROM meter_terms_immo mt WHERE mt.child_point_id = p.id AND mt.valid_from <= v_on AND (mt.valid_to IS NULL OR mt.valid_to >= v_on))
              ORDER BY p.sort, p.id LOOP
        v_roots := v_roots || immo_meter_tree_node(r.id, v_on, p_to, 1, 0);
    END LOOP;
    RETURN immo_ok(jsonb_build_object('tree', v_roots));
END
$$;
COMMENT ON FUNCTION immo_meter_tree_scope(integer, integer, date, date) IS 'Zählerbaum für eine Einheit oder ein Grundstück: Wurzeln sind ihre Messstellen, die in keinem Term Kind sind';

-- ---------------------------------------------------------------------------------------------------------------------
-- Eigentümer in einem Aufruf anlegen: Person, Name, Anschrift und Eigentümer atomar
-- {name, party_kind (Code aus party_types_immo), short_name?, management_kind? (Code aus management_types_immo, Standard own), party_id? (vorhandene Person), code?,
--  valid_from?, address? {street, zipcode, city, country?, care_of?, address_line2?, address_type_code?}} -> {owner_id, party_id}
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_owner_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_party integer := immo_pj_int(p, 'party_id');
    v_name  text := NULLIF(btrim(COALESCE(immo_pj_text(p, 'name'), '')), '');
    v_type  text := immo_pj_text(p, 'party_kind');
    v_mgmt  text := COALESCE(immo_pj_text(p, 'management_kind'), 'own');
    v_short text := immo_pj_text(p, 'short_name');
    v_from  date := COALESCE(immo_pj_date(p, 'valid_from'), CURRENT_DATE);
    v_addr  jsonb := CASE WHEN jsonb_typeof(p -> 'address') = 'object' THEN p -> 'address' END;
    v_owner integer;
BEGIN
    IF v_party IS NULL AND v_name IS NULL THEN PERFORM immo_raise('param', 'Name oder vorhandene Person fehlt', jsonb_build_object('field', 'name,party_id')); END IF;
    IF NOT EXISTS (SELECT 1 FROM management_types_immo WHERE code = v_mgmt) THEN PERFORM immo_raise('param', 'Unbekannte Verwaltungsart', jsonb_build_object('field', 'management_kind')); END IF;
    IF v_party IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM parties_immo WHERE id = v_party) THEN PERFORM immo_raise('not_found', 'Person nicht gefunden', jsonb_build_object('party_id', v_party)); END IF;
        SELECT o.id INTO v_owner FROM owners_immo o WHERE o.party_id = v_party AND (o.valid_to IS NULL OR o.valid_to >= CURRENT_DATE) ORDER BY o.id LIMIT 1;
        IF v_owner IS NOT NULL THEN PERFORM immo_raise('duplicate', 'Für diese Person gibt es schon einen Eigentümer', jsonb_build_object('owner_id', v_owner, 'party_id', v_party)); END IF;
        IF v_name IS NULL THEN SELECT n.name INTO v_name FROM party_names_immo n WHERE n.party_id = v_party ORDER BY n.valid_to IS NULL DESC, n.id LIMIT 1; END IF;
    ELSE
        IF v_type IS NULL THEN PERFORM immo_raise('param', 'Die Personenart fehlt', jsonb_build_object('field', 'party_kind')); END IF;
        IF NOT EXISTS (SELECT 1 FROM party_types_immo WHERE code = v_type) THEN PERFORM immo_raise('param', 'Unbekannte Personenart', jsonb_build_object('field', 'party_kind', 'party_kind', v_type)); END IF;
        INSERT INTO parties_immo (party_type_code) VALUES (v_type) RETURNING id INTO v_party;
        INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (v_party, 'legal', v_name, v_from);
    END IF;
    IF v_addr IS NOT NULL AND (immo_pj_text(v_addr, 'street') IS NOT NULL OR immo_pj_text(v_addr, 'city') IS NOT NULL OR immo_pj_text(v_addr, 'zipcode') IS NOT NULL) THEN
        INSERT INTO party_addresses_immo (party_id, address_type_code, care_of, street, address_line2, zipcode, city, country, valid_from)
        VALUES (v_party, COALESCE(immo_pj_text(v_addr, 'address_type_code'), 'main'), immo_pj_text(v_addr, 'care_of'), immo_pj_text(v_addr, 'street'), immo_pj_text(v_addr, 'address_line2'),
                immo_pj_text(v_addr, 'zipcode'), immo_pj_text(v_addr, 'city'), immo_pj_text(v_addr, 'country'), v_from);
    END IF;
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from)
    VALUES (v_party, immo_pj_text(p, 'code'), COALESCE(v_short, v_name), v_mgmt, v_from) RETURNING id INTO v_owner;
    RETURN immo_ok(jsonb_build_object('owner_id', v_owner, 'party_id', v_party));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_save_owner(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM immo_p1i_object(p); PERFORM immo_api_check('masterdata.write', '{}'::jsonb, true);
    RETURN immo_api_wrap(immo_owner_save(p), 'owner');
END $$;

COMMENT ON FUNCTION immo_owner_save(jsonb) IS '{name, party_kind, short_name?, management_kind?, party_id?, code?, valid_from?, address?}: legt Person, Namen, Anschrift und Eigentümer in einem Schritt an; liefert owner_id und party_id';
COMMENT ON FUNCTION immo_api_save_owner(jsonb) IS 'API-Aktion saveOwner (jsonb nach jsonb, über immo_api): Eigentümer atomar anlegen; Recht masterdata.write (global) wie das Anlegen über entitySave';
