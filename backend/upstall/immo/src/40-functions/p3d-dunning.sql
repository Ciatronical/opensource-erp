-- ============================================================================
-- Paket 3 (Teil d): Mahnwesen – Verzug (§ 286 BGB), Verzugszinsen (§ 288 BGB, kalendertäglich act/365 mit Basiszins-Zeitreihe),
-- Mahnvorschläge, Mahnung anlegen, zurückziehen, Ratenplan und Stundung
-- Entwurfsentscheidungen:
--   * Basiszinssatz: jüngste Zeile market_rates_immo (rate_type_code base_rate) mit rate_date <= Tag; die Zeitreihe wird tagesgenau
--     in Teilzeiträume zerlegt (Wechsel zum 1.1. und 1.7.), Rundung erst auf die Summe.
--   * Verzug beginnt am Tag nach der Fälligkeit; beim Abrechnungsergebnis (Entgeltforderung ohne Kalendertag) 30 Tage nach Zugang
--     (§ 286 Abs. 3 BGB, Parameter immo.286.entgelt_days); unbekannter Zugang = nicht mahnbar (blocked_by delivery_unknown).
--   * Die Verzugspauschale (§ 288 Abs. 5 BGB, 40 Euro) gilt nur gegenüber Nichtverbrauchern und nie bei Wohnraum.
--   * Zinsen und Gebühren einer Mahnung werden als eigene Sollstellungen (late_interest, dunning_fee) angelegt, damit Zahlungen
--     sie nach § 367 BGB zuerst tilgen; bereits berechnete Zinsen werden bei der nächsten Mahnung abgezogen (keine Doppelzählung).
-- ============================================================================

-- Basiszinssatz am Tag (§ 247 BGB): jüngster Satz der Zeitreihe bis zum Tag
CREATE OR REPLACE FUNCTION immo_p3_base_rate(p_on date) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT value FROM market_rates_immo WHERE rate_type_code = 'base_rate' AND rate_date <= p_on ORDER BY rate_date DESC, id DESC LIMIT 1
$$;

-- Zinsberechnung kalendertäglich (actual/Jahresbasis) mit wechselndem Basiszins; Verzug von p_from (erster Zinstag) bis p_to (letzter Zinstag)
CREATE OR REPLACE FUNCTION immo_interest_calc(p_principal numeric, p_from date, p_to date, p_spread_pct numeric, p_basis integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    d date := p_from; v_seg_end date; v_next date; v_base numeric; v_rate numeric; v_days integer; v_sum numeric := 0; v_total_days integer := 0;
    v_segs jsonb := '[]'::jsonb; v_basis integer := COALESCE(p_basis, COALESCE(immo_legal_num('immo.288.day_count_basis', 'DE', p_to), 365)::integer);
BEGIN
    IF p_principal IS NULL OR p_from IS NULL OR p_to IS NULL OR p_to < p_from OR p_principal <= 0 THEN
        RETURN jsonb_build_object('interest', 0, 'days', 0, 'segments', '[]'::jsonb);
    END IF;
    WHILE d <= p_to LOOP
        v_base := immo_p3_base_rate(d);
        IF v_base IS NULL THEN PERFORM immo_raise('no_base_rate', 'Für den Zeitraum ist kein Basiszinssatz hinterlegt', jsonb_build_object('on', d)); END IF;
        SELECT min(rate_date) INTO v_next FROM market_rates_immo WHERE rate_type_code = 'base_rate' AND rate_date > d;
        v_seg_end := CASE WHEN v_next IS NULL OR v_next - 1 > p_to THEN p_to ELSE v_next - 1 END;
        v_rate := GREATEST(v_base + COALESCE(p_spread_pct, 0), 0);
        v_days := v_seg_end - d + 1;
        v_sum := v_sum + p_principal * v_rate / 100 * v_days / v_basis;
        v_total_days := v_total_days + v_days;
        v_segs := v_segs || jsonb_build_object('from', d, 'to', v_seg_end, 'days', v_days, 'base_rate_pct', v_base, 'rate_pct', v_rate);
        d := v_seg_end + 1;
    END LOOP;
    RETURN jsonb_build_object('interest', round(v_sum, 2), 'days', v_total_days, 'segments', v_segs, 'basis', v_basis, 'spread_pct', p_spread_pct);
END
$$;

-- Ist der Schuldner Verbraucher? Wohnraum (und gemischte Nutzung) gilt als Verbrauchervertrag, sonst natürliche Person ohne Gewerbemietbezug
CREATE OR REPLACE FUNCTION immo_p3_debtor_consumer(p_contract_id integer) RETURNS boolean LANGUAGE sql STABLE AS $$
    -- Reihenfolge: Gewerbemietvertrag ist nie Verbrauchervertrag (auch wenn der Mieter eine natürliche Person ist, Einzelunternehmer, § 14 BGB);
    -- sonst Nutzungsklasse des Mietverhältnisses (Wohnraum, gemischt); sonst natürliche Person als Mieter
    SELECT CASE WHEN (SELECT c.contract_type_code FROM contracts_immo c WHERE c.id = p_contract_id) = 'lease_commercial' THEN false
                ELSE COALESCE(
        (SELECT l.usage_class_code IN ('residential', 'mixed') FROM leases_immo l WHERE l.contract_id = p_contract_id),
        (SELECT p.party_type_code = 'natural_person' FROM contract_parties_immo cp JOIN parties_immo p ON p.id = cp.party_id JOIN contracts_immo c ON c.id = cp.contract_id
          LEFT JOIN owners_immo o ON o.id = c.owner_id
          WHERE cp.contract_id = p_contract_id AND cp.role_type_code = 'tenant' AND cp.party_id IS DISTINCT FROM o.party_id ORDER BY COALESCE(cp.is_primary, false) DESC, cp.id LIMIT 1),
        false) END
$$;

-- Ist Wohnraum? (für Gebühren und Kündigungsschwellen); der Vertragstyp Gewerbe schlägt eine versehentlich voreingestellte Nutzungsklasse
CREATE OR REPLACE FUNCTION immo_p3_is_residential(p_contract_id integer) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN (SELECT c.contract_type_code FROM contracts_immo c WHERE c.id = p_contract_id) = 'lease_commercial' THEN false
                ELSE COALESCE((SELECT l.usage_class_code IN ('residential', 'mixed') FROM leases_immo l WHERE l.contract_id = p_contract_id),
                    (SELECT c.contract_type_code = 'lease_residential' FROM contracts_immo c WHERE c.id = p_contract_id), false) END
$$;

-- Zinssatz-Regel: Verbraucher fünf Prozentpunkte, sonst neun (§ 288 Abs. 1, 2 BGB)
CREATE OR REPLACE FUNCTION immo_p3_interest_rule(p_consumer boolean, p_on date DEFAULT CURRENT_DATE) RETURNS late_interest_rules_immo LANGUAGE sql STABLE AS $$
    SELECT r.* FROM late_interest_rules_immo r WHERE r.active AND r.spread_pct IS NOT NULL AND r.debtor_is_consumer = p_consumer AND r.valid_from <= p_on AND (r.valid_to IS NULL OR r.valid_to >= p_on)
     ORDER BY r.valid_from DESC LIMIT 1
$$;

-- Verzugsbeginn einer Sollstellung: Tag, ab dem Zinsen laufen; NULL mit Grund, wenn (noch) kein Verzug eintreten kann
CREATE OR REPLACE FUNCTION immo_p3_default_start(p_charge_id bigint, OUT start_on date, OUT blocked_by text) RETURNS record LANGUAGE plpgsql STABLE AS $$
DECLARE ch charges_immo%ROWTYPE; v_deliv date; v_days integer;
BEGIN
    SELECT * INTO ch FROM charges_immo WHERE id = p_charge_id;
    IF NOT FOUND THEN blocked_by := 'not_found'; RETURN; END IF;
    IF ch.status_code IN ('disputed', 'deferred', 'on_hold') THEN blocked_by := ch.status_code; RETURN; END IF;
    IF ch.status_code IN ('cancelled', 'written_off') THEN blocked_by := ch.status_code; RETURN; END IF;
    IF ch.charge_kind_code = 'settlement_result' THEN
        SELECT st.delivered_on INTO v_deliv FROM settlement_tenants_immo st WHERE st.settlement_id = ch.settlement_id AND st.contract_id = ch.contract_id ORDER BY st.id LIMIT 1;
        IF v_deliv IS NULL THEN blocked_by := 'delivery_unknown'; RETURN; END IF;
        v_days := COALESCE(immo_legal_num('immo.286.entgelt_days', 'DE', v_deliv, '', ch.owner_id)::integer, 30);
        start_on := GREATEST(ch.due_date, v_deliv + v_days) + 1;
        RETURN;
    END IF;
    start_on := ch.due_date + 1;
END
$$;

-- Arrearsrechnung eines Vertrags zum Tag: rückständige Monatsmieten, nicht unerheblicher Rückstand, Kündigungsschwelle (§ 543, § 569 BGB)
CREATE OR REPLACE FUNCTION immo_p3_arrears(p_contract_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_open numeric; v_terms integer; v_month numeric; v_months numeric; v_res boolean; v_thr_terms integer; v_thr_months numeric; v_notsmall numeric; v_reached boolean := false;
    v_consec boolean;
BEGIN
    SELECT COALESCE(sum(ch.gross_amount - COALESCE(ch.allocated_amount, 0)), 0), count(DISTINCT date_trunc('month', ch.due_date))
      INTO v_open, v_terms
      FROM charges_immo ch JOIN charge_kinds_immo k ON k.code = ch.charge_kind_code
     WHERE ch.contract_id = p_contract_id AND ch.cancelled_at IS NULL AND ch.status_code IN ('open', 'disputed') AND k.counts_for_arrears AND ch.direction_code = 'income'
       AND ch.due_date < p_on AND ch.gross_amount - COALESCE(ch.allocated_amount, 0) > 0
       AND ch.charge_kind_code IN ('rent', 'ancillary_rent', 'nk_advance', 'hk_advance', 'utility_advance', 'flat_rate', 'land_lease_income');
    -- § 543 Abs. 2 Satz 1 Nr. 3 Buchst. a BGB verlangt ZWEI AUFEINANDER FOLGENDE Termine: zwei beliebige Monate mit Rückstand genügen nicht
    SELECT EXISTS (SELECT 1 FROM (SELECT DISTINCT date_trunc('month', ch.due_date)::date AS m
                                    FROM charges_immo ch JOIN charge_kinds_immo k ON k.code = ch.charge_kind_code
                                   WHERE ch.contract_id = p_contract_id AND ch.cancelled_at IS NULL AND ch.status_code IN ('open', 'disputed') AND k.counts_for_arrears AND ch.direction_code = 'income'
                                     AND ch.due_date < p_on AND ch.gross_amount - COALESCE(ch.allocated_amount, 0) > 0
                                     AND ch.charge_kind_code IN ('rent', 'ancillary_rent', 'nk_advance', 'hk_advance', 'utility_advance', 'flat_rate', 'land_lease_income')) a
                    WHERE EXISTS (SELECT 1 FROM (SELECT DISTINCT date_trunc('month', ch2.due_date)::date AS m
                                                   FROM charges_immo ch2 JOIN charge_kinds_immo k2 ON k2.code = ch2.charge_kind_code
                                                  WHERE ch2.contract_id = p_contract_id AND ch2.cancelled_at IS NULL AND ch2.status_code IN ('open', 'disputed') AND k2.counts_for_arrears AND ch2.direction_code = 'income'
                                                    AND ch2.due_date < p_on AND ch2.gross_amount - COALESCE(ch2.allocated_amount, 0) > 0
                                                    AND ch2.charge_kind_code IN ('rent', 'ancillary_rent', 'nk_advance', 'hk_advance', 'utility_advance', 'flat_rate', 'land_lease_income')) b
                                   WHERE b.m = (a.m + interval '1 month')::date)) INTO v_consec;
    -- Monatsmiete (Miete zuzüglich Vorauszahlungen) zum Tag
    SELECT COALESCE(sum(i.amount * CASE WHEN COALESCE(i.interval_code, 'monthly') = 'monthly' THEN 1 WHEN i.interval_code = 'quarterly' THEN 1.0 / 3 WHEN i.interval_code = 'half_yearly' THEN 1.0 / 6 WHEN i.interval_code = 'yearly' THEN 1.0 / 12 ELSE 0 END), 0)
      INTO v_month
      FROM contract_items_immo i JOIN contract_item_types_immo t ON t.code = i.item_type_code
     WHERE i.contract_id = p_contract_id AND NOT i.is_planned AND i.valid_from <= p_on AND (i.valid_to IS NULL OR i.valid_to >= p_on) AND (t.is_rent_component OR t.is_prepayment);
    v_months := CASE WHEN v_month > 0 THEN round(v_open / v_month, 2) ELSE NULL END;
    v_res := immo_p3_is_residential(p_contract_id);
    v_thr_terms := COALESCE(immo_legal_num('immo.543.arrears_installments', 'DE', p_on)::integer, 2);
    v_thr_months := COALESCE(immo_legal_num('immo.543.arrears_months', 'DE', p_on), 2);
    v_notsmall := CASE WHEN v_res THEN COALESCE(immo_legal_num('immo.569.arrears_notsmall_months', 'DE', p_on), 1) ELSE 0 END;
    IF v_months IS NOT NULL THEN
        v_reached := (v_terms >= v_thr_terms AND COALESCE(v_consec, false) AND v_months > v_notsmall) OR v_months >= v_thr_months;
    END IF;
    RETURN jsonb_build_object('open', v_open, 'terms', v_terms, 'monthly_rent', v_month, 'arrears_months', v_months, 'residential', v_res, 'threshold_reached', v_reached,
                              'threshold_terms', v_thr_terms, 'threshold_months', v_thr_months, 'notsmall_months', v_notsmall, 'consecutive_terms', COALESCE(v_consec, false));
END
$$;

-- Mahnvorschläge (C7): je Vertrag die nächste Mahnstufe samt Beträgen; gesperrte Posten mit Grund (strittig, gestundet, Zugang unbekannt)
CREATE OR REPLACE FUNCTION immo_dunning_candidates(p_owner_id integer DEFAULT NULL, p_contract_id integer DEFAULT NULL, p_on date DEFAULT CURRENT_DATE, p_min_open numeric DEFAULT 0.01) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c record; v_items jsonb := '[]'::jsonb; v_blocked jsonb; v_charges jsonb; v_last record; v_next record; v_open numeric; v_oldest date; v_days integer;
    v_consumer boolean; v_rule late_interest_rules_immo; v_int jsonb; v_int_total numeric; v_arrears jsonb; v_fee numeric; v_plan integer; x record; v_ds record; v_since date; v_all jsonb;
BEGIN
    FOR c IN
        SELECT ct.id AS contract_id, ct.owner_id, ct.contract_no FROM contracts_immo ct
         WHERE ct.status_code NOT IN ('draft', 'offered', 'cancelled') AND (p_owner_id IS NULL OR ct.owner_id = p_owner_id) AND (p_contract_id IS NULL OR ct.id = p_contract_id)
           AND EXISTS (SELECT 1 FROM charges_immo ch WHERE ch.contract_id = ct.id AND ch.due_date < p_on AND ch.cancelled_at IS NULL AND ch.direction_code = 'income'
                        AND ch.gross_amount - COALESCE(ch.allocated_amount, 0) >= p_min_open AND ch.status_code NOT IN ('cancelled', 'written_off'))
         ORDER BY ct.id
    LOOP
        v_consumer := immo_p3_debtor_consumer(c.contract_id);
        v_rule := immo_p3_interest_rule(v_consumer, p_on);
        v_charges := '[]'::jsonb; v_blocked := '[]'::jsonb; v_open := 0; v_oldest := NULL; v_int_total := 0;
        FOR x IN SELECT ch.id, ch.charge_kind_code, ch.due_date, ch.gross_amount - COALESCE(ch.allocated_amount, 0) AS open, ch.status_code, k.interest_bearing, k.counts_for_arrears
                   FROM charges_immo ch JOIN charge_kinds_immo k ON k.code = ch.charge_kind_code
                  WHERE ch.contract_id = c.contract_id AND ch.cancelled_at IS NULL AND ch.direction_code = 'income' AND ch.due_date < p_on
                    AND ch.gross_amount - COALESCE(ch.allocated_amount, 0) >= p_min_open AND ch.status_code NOT IN ('cancelled', 'written_off') ORDER BY ch.due_date, ch.id LOOP
            SELECT * INTO v_ds FROM immo_p3_default_start(x.id);
            IF v_ds.blocked_by IS NOT NULL THEN
                v_blocked := v_blocked || jsonb_build_object('charge_id', x.id, 'kind', x.charge_kind_code, 'open', x.open, 'blocked_by', v_ds.blocked_by);
                CONTINUE;
            END IF;
            IF NOT x.counts_for_arrears THEN CONTINUE; END IF;
            v_int := CASE WHEN x.interest_bearing AND x.charge_kind_code NOT IN ('late_interest', 'dunning_fee') AND v_rule.spread_pct IS NOT NULL AND v_ds.start_on <= p_on THEN immo_interest_calc(x.open, v_ds.start_on, p_on, v_rule.spread_pct) ELSE '{"interest": 0}'::jsonb END;
            v_open := v_open + x.open;
            v_int_total := v_int_total + (v_int ->> 'interest')::numeric;
            IF v_oldest IS NULL OR x.due_date < v_oldest THEN v_oldest := x.due_date; END IF;
            v_charges := v_charges || jsonb_build_object('charge_id', x.id, 'kind', x.charge_kind_code, 'open', x.open, 'due_date', x.due_date, 'days_overdue', p_on - x.due_date,
                                                         'default_since', v_ds.start_on, 'interest', (v_int ->> 'interest')::numeric);
        END LOOP;
        CONTINUE WHEN jsonb_array_length(v_charges) = 0 AND jsonb_array_length(v_blocked) = 0;
        v_days := p_on - v_oldest;
        SELECT d.id, d.level_code, d.dunning_date, lv.level_no INTO v_last FROM dunnings_immo d JOIN dunning_levels_immo lv ON lv.code = d.level_code
         WHERE d.contract_id = c.contract_id AND d.status_code <> 'cancelled' ORDER BY lv.level_no DESC, d.dunning_date DESC NULLS LAST LIMIT 1;
        SELECT lv.* INTO v_next FROM dunning_levels_immo lv WHERE lv.active AND lv.level_no > COALESCE(v_last.level_no, 0) ORDER BY lv.level_no LIMIT 1;
        v_plan := (SELECT pp.id FROM payment_plans_immo pp WHERE pp.contract_id = c.contract_id AND pp.status_code = 'active' ORDER BY pp.id DESC LIMIT 1);
        v_arrears := immo_p3_arrears(c.contract_id, p_on);
        -- fällig für die nächste Stufe: erste Stufe nach Tagen seit Fälligkeit, weitere nach Tagen seit der letzten Mahnung
        IF jsonb_array_length(v_charges) > 0 AND v_next.code IS NOT NULL AND
           ((v_last.id IS NULL AND v_days >= v_next.days_after_due) OR (v_last.id IS NOT NULL AND p_on - v_last.dunning_date >= v_next.days_after_due)) THEN
            v_fee := COALESCE(v_next.default_fee, 0);
            v_items := v_items || jsonb_build_object('contract_id', c.contract_id, 'party', immo_p3_contract_label(c.contract_id, p_on), 'level_code', v_next.code, 'level_no', v_next.level_no,
                'open', v_open, 'interest', v_int_total, 'fee', v_fee, 'total', v_open + v_int_total + v_fee, 'oldest_due', v_oldest, 'days_overdue', v_days, 'debtor_is_consumer', v_consumer,
                'interest_rule_code', v_rule.code, 'base_rate_pct', immo_p3_base_rate(p_on), 'charges', v_charges, 'blocked', v_blocked, 'payment_plan_id', v_plan,
                'arrears', v_arrears, 'last_level', v_last.level_code, 'warning', CASE WHEN v_plan IS NOT NULL THEN 'payment_plan_active' END);
        ELSIF jsonb_array_length(v_blocked) > 0 AND jsonb_array_length(v_charges) = 0 THEN
            v_items := v_items || jsonb_build_object('contract_id', c.contract_id, 'party', immo_p3_contract_label(c.contract_id, p_on), 'level_code', NULL, 'open', 0, 'blocked', v_blocked, 'charges', '[]'::jsonb);
        END IF;
    END LOOP;
    RETURN jsonb_build_object('on', p_on, 'count', jsonb_array_length(v_items), 'items', v_items);
END
$$;

-- Mahnung anlegen (C8): Posten, Zinsen (nur der noch nicht berechnete Teil), Gebühr; Sollstellungen für Zinsen und Gebühr
CREATE OR REPLACE FUNCTION immo_dunning_create(p_contract_id integer, p_level_code text, p_on date DEFAULT CURRENT_DATE, p_employee_id integer DEFAULT NULL, p_fee numeric DEFAULT NULL,
        p_charge_ids bigint[] DEFAULT NULL, p_pay_days integer DEFAULT 14) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    c contracts_immo%ROWTYPE; lv dunning_levels_immo%ROWTYPE; v_consumer boolean; v_rule late_interest_rules_immo; v_id integer; x record; v_ds record; v_int jsonb; v_amt numeric; v_prev numeric;
    v_principal numeric := 0; v_interest numeric := 0; v_fee numeric := 0; v_n integer := 0; v_last record; v_arrears jsonb; v_int_charge bigint; v_fee_charge bigint; v_exist integer; v_res boolean;
    v_flat numeric; v_proof boolean; v_to date;
BEGIN
    SELECT * INTO c FROM contracts_immo WHERE id = p_contract_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vertrag nicht gefunden', jsonb_build_object('contract_id', p_contract_id)); END IF;
    SELECT * INTO lv FROM dunning_levels_immo WHERE code = p_level_code AND active;
    IF NOT FOUND THEN PERFORM immo_raise('param', 'Unbekannte Mahnstufe', jsonb_build_object('level_code', p_level_code)); END IF;
    IF c.owner_id IS NULL THEN PERFORM immo_raise('no_owner', 'Der Vertrag hat keinen Eigentümer', jsonb_build_object('contract_id', p_contract_id)); END IF;
    IF p_employee_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee_id::text, true); END IF;
    IF immo_p3_period_locked(c.owner_id, p_on) THEN PERFORM immo_raise('period_closed', 'Der Zeitraum ist abgeschlossen und lässt sich nicht mehr ändern', jsonb_build_object('on', p_on)); END IF;
    SELECT id INTO v_exist FROM dunnings_immo WHERE contract_id = p_contract_id AND level_code = p_level_code AND dunning_date = p_on AND status_code <> 'cancelled' ORDER BY id LIMIT 1;
    IF v_exist IS NOT NULL THEN RETURN jsonb_build_object('dunning_id', v_exist, 'already_exists', true); END IF;
    IF EXISTS (SELECT 1 FROM payment_plans_immo WHERE contract_id = p_contract_id AND status_code = 'active' AND kind_code IN ('deferral', 'installments') AND valid_from <= p_on AND (valid_to IS NULL OR valid_to >= p_on))
       AND NOT lv.is_warning THEN
        -- Während eines Zahlungsplans wird nicht gemahnt (Plan zuerst beenden)
        PERFORM immo_raise('payment_plan_active', 'Für den Vertrag läuft eine Zahlungsvereinbarung; vor dem Mahnen bitte die Vereinbarung beenden oder verfallen lassen', jsonb_build_object('contract_id', p_contract_id));
    END IF;
    v_consumer := immo_p3_debtor_consumer(p_contract_id);
    v_res := immo_p3_is_residential(p_contract_id);
    v_rule := immo_p3_interest_rule(v_consumer, p_on);
    v_arrears := immo_p3_arrears(p_contract_id, p_on);
    SELECT d.id, d.dunning_date INTO v_last FROM dunnings_immo d WHERE d.contract_id = p_contract_id AND d.status_code <> 'cancelled' ORDER BY d.dunning_date DESC NULLS LAST, d.id DESC LIMIT 1;

    INSERT INTO dunnings_immo (contract_id, owner_id, debtor_party_id, level_code, status_code, previous_dunning_id, dunning_date, pay_by_date, interest_rule_code, base_rate_pct, interest_rate_pct,
            interest_to, debtor_is_consumer, arrears_months, termination_threshold_reached, issued_by)
    VALUES (p_contract_id, c.owner_id, (SELECT cp.party_id FROM contract_parties_immo cp WHERE cp.contract_id = c.id AND cp.role_type_code = 'tenant' ORDER BY COALESCE(cp.is_primary, false) DESC, cp.id LIMIT 1),
            p_level_code, 'issued', v_last.id, p_on, p_on + COALESCE(p_pay_days, 14), v_rule.code, immo_p3_base_rate(p_on),
            CASE WHEN v_rule.spread_pct IS NOT NULL THEN GREATEST(immo_p3_base_rate(p_on) + v_rule.spread_pct, 0) END, p_on, v_consumer,
            (v_arrears ->> 'arrears_months')::numeric, (v_arrears ->> 'threshold_reached')::boolean, COALESCE(p_employee_id, immo_current_employee()))
    RETURNING id INTO v_id;

    FOR x IN SELECT ch.*, ch.gross_amount - COALESCE(ch.allocated_amount, 0) AS open, k.interest_bearing
               FROM charges_immo ch JOIN charge_kinds_immo k ON k.code = ch.charge_kind_code
              WHERE ch.contract_id = p_contract_id AND ch.cancelled_at IS NULL AND ch.direction_code = 'income' AND ch.due_date < p_on AND k.counts_for_arrears
                AND ch.gross_amount - COALESCE(ch.allocated_amount, 0) >= 0.01 AND ch.status_code = 'open' AND (p_charge_ids IS NULL OR ch.id = ANY (p_charge_ids)) ORDER BY ch.due_date, ch.id LOOP
        SELECT * INTO v_ds FROM immo_p3_default_start(x.id);
        CONTINUE WHEN v_ds.blocked_by IS NOT NULL;
        v_n := v_n + 1;
        v_principal := v_principal + x.open;
        INSERT INTO dunning_items_immo (dunning_id, charge_id, item_kind_code, description, base_amount, amount) VALUES (v_id, x.id, 'principal', x.reference_text, x.gross_amount, x.open);
        IF lv.interest_applies AND x.interest_bearing AND x.charge_kind_code NOT IN ('late_interest', 'dunning_fee') AND v_rule.spread_pct IS NOT NULL AND v_ds.start_on <= p_on THEN
            v_int := immo_interest_calc(x.open, v_ds.start_on, p_on, v_rule.spread_pct);
            -- schon berechnete Zinsen derselben Hauptforderung abziehen
            SELECT COALESCE(sum(i.amount), 0) INTO v_prev FROM dunning_items_immo i JOIN dunnings_immo d ON d.id = i.dunning_id
             WHERE i.charge_id = x.id AND i.item_kind_code = 'interest' AND d.status_code <> 'cancelled' AND d.id <> v_id;
            v_amt := GREATEST((v_int ->> 'interest')::numeric - v_prev, 0);
            IF v_amt >= 0.01 THEN
                INSERT INTO dunning_items_immo (dunning_id, charge_id, item_kind_code, description, base_amount, interest_from, interest_to, interest_days, interest_rate_pct, amount)
                VALUES (v_id, x.id, 'interest', 'Verzugszinsen', x.open, v_ds.start_on, p_on, (v_int ->> 'days')::integer, (v_int -> 'segments' -> -1 ->> 'rate_pct')::numeric, v_amt);
                v_interest := v_interest + v_amt;
            END IF;
        END IF;
        IF lv.sets_default AND x.in_default_since IS NULL THEN UPDATE charges_immo SET in_default_since = v_ds.start_on WHERE id = x.id; END IF;
    END LOOP;
    IF v_n = 0 THEN
        DELETE FROM dunnings_immo WHERE id = v_id;
        PERFORM immo_raise('nothing_to_dun', 'Es gibt keine offenen Forderungen, die gemahnt werden können', jsonb_build_object('contract_id', p_contract_id));
    END IF;
    -- Gebühr: Vorgabe der Stufe oder übergeben; Verzugspauschale nur gegenüber Nichtverbrauchern und nie bei Wohnraum
    v_fee := COALESCE(p_fee, lv.default_fee, 0);
    IF v_fee > 0 THEN
        INSERT INTO dunning_items_immo (dunning_id, item_kind_code, description, amount) VALUES (v_id, 'fee', 'Mahngebühr', v_fee);
    END IF;
    IF lv.sets_default AND NOT v_consumer AND NOT v_res THEN
        SELECT flat_fee INTO v_flat FROM late_interest_rules_immo WHERE code = 'flat_fee_288_5' AND active AND valid_from <= p_on;
        IF COALESCE(v_flat, 0) > 0 AND NOT EXISTS (SELECT 1 FROM dunning_items_immo i JOIN dunnings_immo d ON d.id = i.dunning_id WHERE d.contract_id = p_contract_id AND i.item_kind_code = 'fee' AND i.description LIKE 'Verzugspauschale%' AND d.status_code <> 'cancelled') THEN
            INSERT INTO dunning_items_immo (dunning_id, item_kind_code, description, amount) VALUES (v_id, 'fee', 'Verzugspauschale § 288 Abs. 5 BGB', v_flat);
            v_fee := v_fee + v_flat;
        END IF;
    END IF;
    UPDATE dunnings_immo SET principal_amount = v_principal, interest_amount = v_interest, fee_amount = v_fee, total_amount = v_principal + v_interest + v_fee WHERE id = v_id;
    -- Sollstellungen für Zinsen und Gebühren (damit Zahlungen sie zuerst tilgen)
    IF v_interest >= 0.01 THEN
        v_int_charge := (immo_manual_charge_save(p_contract_id, 'late_interest', p_on, p_on, p_on + COALESCE(p_pay_days, 14), v_interest, 0, 'Verzugszinsen Mahnung ' || v_id, p_employee_id) ->> 'charge_id')::bigint;
        UPDATE charges_immo SET dunning_id = v_id, origin_code = 'dunning' WHERE id = v_int_charge;
    END IF;
    IF v_fee >= 0.01 THEN
        v_fee_charge := (immo_manual_charge_save(p_contract_id, 'dunning_fee', p_on, p_on, p_on + COALESCE(p_pay_days, 14), v_fee, 0, 'Mahngebühr Mahnung ' || v_id, p_employee_id) ->> 'charge_id')::bigint;
        UPDATE charges_immo SET dunning_id = v_id, origin_code = 'dunning' WHERE id = v_fee_charge;
    END IF;
    PERFORM immo_audit_event('insert', 'dunning', v_id, 'Mahnung ' || p_level_code, jsonb_build_object('contract_id', p_contract_id, 'total', v_principal + v_interest + v_fee));
    RETURN jsonb_build_object('dunning_id', v_id, 'level_code', p_level_code, 'principal', v_principal, 'interest', v_interest, 'fee', v_fee, 'total', v_principal + v_interest + v_fee,
                              'pay_by_date', p_on + COALESCE(p_pay_days, 14), 'interest_charge_id', v_int_charge, 'fee_charge_id', v_fee_charge, 'termination_threshold_reached', (v_arrears ->> 'threshold_reached')::boolean,
                              'arrears', v_arrears, 'already_exists', false);
END
$$;

-- Mahnung zurückziehen: Zins- und Gebührensollstellungen stornieren (sofern unbezahlt), verzugsbeginn zurücksetzen
CREATE OR REPLACE FUNCTION immo_dunning_withdraw(p_dunning_id integer, p_reason text, p_employee_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE d dunnings_immo%ROWTYPE; x record; v_cancelled integer := 0;
BEGIN
    IF p_reason IS NULL OR length(btrim(p_reason)) < 3 THEN PERFORM immo_raise('reason_required', 'Das Zurückziehen braucht eine Begründung'); END IF;
    SELECT * INTO d FROM dunnings_immo WHERE id = p_dunning_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Mahnung nicht gefunden', jsonb_build_object('dunning_id', p_dunning_id)); END IF;
    IF d.status_code = 'cancelled' THEN RETURN jsonb_build_object('dunning_id', d.id, 'already_cancelled', true); END IF;
    IF p_employee_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee_id::text, true); END IF;
    FOR x IN SELECT ch.id FROM charges_immo ch WHERE ch.dunning_id = d.id AND ch.status_code <> 'cancelled' AND ch.cancelled_at IS NULL AND ch.reverses_charge_id IS NULL LOOP
        IF COALESCE((SELECT allocated_amount FROM charges_immo WHERE id = x.id), 0) = 0 THEN
            PERFORM immo_charge_cancel(x.id, p_reason, p_employee_id);
            v_cancelled := v_cancelled + 1;
        END IF;
    END LOOP;
    UPDATE charges_immo ch SET in_default_since = NULL
      WHERE ch.id IN (SELECT i.charge_id FROM dunning_items_immo i WHERE i.dunning_id = d.id AND i.item_kind_code = 'principal')
        AND NOT EXISTS (SELECT 1 FROM dunning_items_immo i2 JOIN dunnings_immo d2 ON d2.id = i2.dunning_id JOIN dunning_levels_immo l2 ON l2.code = d2.level_code
                         WHERE i2.charge_id = ch.id AND i2.item_kind_code = 'principal' AND d2.id <> d.id AND d2.status_code <> 'cancelled' AND l2.sets_default);
    UPDATE dunnings_immo SET status_code = 'cancelled', note = COALESCE(note || E'\n', '') || 'Zurückgezogen: ' || p_reason WHERE id = d.id;
    PERFORM immo_audit_event('update', 'dunning', d.id, p_reason, jsonb_build_object('withdrawn', true));
    RETURN jsonb_build_object('dunning_id', d.id, 'cancelled_charges', v_cancelled, 'already_cancelled', false);
END
$$;

-- Mahnung als versendet markieren; erledigt, wenn alle Hauptposten beglichen sind
CREATE OR REPLACE FUNCTION immo_dunning_mark(p_dunning_id integer, p_status text, p_employee_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE d dunnings_immo%ROWTYPE; lv dunning_levels_immo%ROWTYPE;
BEGIN
    IF p_status NOT IN ('issued', 'sent', 'settled') THEN PERFORM immo_raise('param', 'Der Status muss issued, sent oder settled sein', jsonb_build_object('status', p_status)); END IF;
    SELECT * INTO d FROM dunnings_immo WHERE id = p_dunning_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Mahnung nicht gefunden', jsonb_build_object('dunning_id', p_dunning_id)); END IF;
    IF d.status_code = 'cancelled' THEN PERFORM immo_raise('dunning_cancelled', 'Die Mahnung ist zurückgezogen', jsonb_build_object('dunning_id', d.id)); END IF;
    SELECT * INTO lv FROM dunning_levels_immo WHERE code = d.level_code;
    IF p_status = 'sent' AND lv.needs_proof_of_delivery AND NOT EXISTS (SELECT 1 FROM dunnings_immo x WHERE x.id = d.id AND x.dispatch_id IS NOT NULL) THEN
        NULL;   -- Zustellnachweis ist nur ein Hinweis der Prüfregel DUN-PROOF-OF-DELIVERY, kein Sperrgrund
    END IF;
    UPDATE dunnings_immo SET status_code = p_status WHERE id = d.id;
    RETURN jsonb_build_object('dunning_id', d.id, 'status', p_status);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Zahlungsplan / Stundung (C8b)
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_payment_plan_create(p_contract_id integer, p_kind_code text, p_charge_ids bigint[], p_installments integer DEFAULT 1, p_first_due date DEFAULT CURRENT_DATE,
        p_interval_code text DEFAULT 'monthly', p_interest_rate_pct numeric DEFAULT NULL, p_signed boolean DEFAULT false, p_forfeits boolean DEFAULT true, p_default_after_missed integer DEFAULT 2,
        p_note text DEFAULT NULL, p_employee_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer; v_principal numeric; v_each numeric; v_left numeric; v_i integer; v_due date; v_months integer; c contracts_immo%ROWTYPE;
BEGIN
    SELECT * INTO c FROM contracts_immo WHERE id = p_contract_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vertrag nicht gefunden', jsonb_build_object('contract_id', p_contract_id)); END IF;
    IF NOT EXISTS (SELECT 1 FROM payment_plan_kinds_immo WHERE code = p_kind_code) THEN PERFORM immo_raise('param', 'Unbekannte Planart', jsonb_build_object('kind_code', p_kind_code)); END IF;
    IF p_charge_ids IS NULL OR array_length(p_charge_ids, 1) IS NULL THEN PERFORM immo_raise('param', 'Es sind keine Sollstellungen gewählt'); END IF;
    IF p_installments IS NULL OR p_installments < 1 OR p_installments > 120 THEN PERFORM immo_raise('param', 'Die Zahl der Raten muss zwischen 1 und 120 liegen', jsonb_build_object('installments', p_installments)); END IF;
    IF EXISTS (SELECT 1 FROM payment_plans_immo WHERE contract_id = p_contract_id AND status_code = 'active' AND kind_code = p_kind_code) THEN
        PERFORM immo_raise('plan_exists', 'Für den Vertrag läuft bereits eine Zahlungsvereinbarung dieser Art', jsonb_build_object('contract_id', p_contract_id));
    END IF;
    IF p_employee_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee_id::text, true); END IF;
    SELECT COALESCE(sum(ch.gross_amount - COALESCE(ch.allocated_amount, 0)), 0) INTO v_principal FROM charges_immo ch
     WHERE ch.id = ANY (p_charge_ids) AND ch.contract_id = p_contract_id AND ch.status_code IN ('open', 'deferred') AND ch.cancelled_at IS NULL;
    IF v_principal <= 0 THEN PERFORM immo_raise('nothing_open', 'Die gewählten Forderungen sind nicht offen'); END IF;
    v_months := COALESCE((SELECT months FROM billing_intervals_immo WHERE code = COALESCE(p_interval_code, 'monthly')), 1);
    v_each := floor(v_principal / p_installments * 100) / 100;
    INSERT INTO payment_plans_immo (contract_id, debtor_party_id, kind_code, status_code, principal_amount, installment_amount, interval_code, first_due_date, interest_rate_pct, agreed_on,
            signed_by_debtor, forfeits_on_default, default_after_missed, valid_from, note)
    VALUES (p_contract_id, (SELECT cp.party_id FROM contract_parties_immo cp WHERE cp.contract_id = c.id AND cp.role_type_code = 'tenant' ORDER BY COALESCE(cp.is_primary, false) DESC, cp.id LIMIT 1),
            p_kind_code, 'active', v_principal, v_each, COALESCE(p_interval_code, 'monthly'), p_first_due, p_interest_rate_pct, CURRENT_DATE, COALESCE(p_signed, false), COALESCE(p_forfeits, true),
            COALESCE(p_default_after_missed, 2), LEAST(CURRENT_DATE, p_first_due), p_note)
    RETURNING id INTO v_id;
    v_left := v_principal;
    FOR v_i IN 1..p_installments LOOP
        v_due := (p_first_due + ((v_i - 1) * v_months) * interval '1 month')::date;
        INSERT INTO payment_plan_installments_immo (payment_plan_id, seq, due_date, amount) VALUES (v_id, v_i, v_due, CASE WHEN v_i = p_installments THEN v_left ELSE v_each END);
        v_left := v_left - v_each;
    END LOOP;
    INSERT INTO payment_plan_charges_immo (payment_plan_id, charge_id, amount_covered)
        SELECT v_id, ch.id, ch.gross_amount - COALESCE(ch.allocated_amount, 0) FROM charges_immo ch WHERE ch.id = ANY (p_charge_ids) AND ch.contract_id = p_contract_id AND ch.status_code IN ('open', 'deferred') AND ch.cancelled_at IS NULL;
    UPDATE charges_immo SET status_code = 'deferred', payment_plan_id = v_id WHERE id IN (SELECT charge_id FROM payment_plan_charges_immo WHERE payment_plan_id = v_id);
    RETURN jsonb_build_object('payment_plan_id', v_id, 'principal', v_principal, 'installments', p_installments, 'installment_amount', v_each,
        'schedule', (SELECT jsonb_agg(jsonb_build_object('seq', seq, 'due_date', due_date, 'amount', amount) ORDER BY seq) FROM payment_plan_installments_immo WHERE payment_plan_id = v_id));
END
$$;

-- Plan-Überwachung: Raten verbuchen (aus tatsächlichen Zahlungen auf die Sollstellungen), verfallen lassen oder erfüllt melden
CREATE OR REPLACE FUNCTION immo_payment_plan_check(p_plan_id integer DEFAULT NULL, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE pl record; v_paid numeric; v_missed integer; v_res jsonb := '[]'::jsonb; v_status text; v_cov numeric;
BEGIN
    FOR pl IN SELECT * FROM payment_plans_immo WHERE status_code = 'active' AND (p_plan_id IS NULL OR id = p_plan_id) ORDER BY id LOOP
        -- bisher auf die gedeckten Sollstellungen gezahlt, seit Planbeginn (Tilgung der Raten der Reihe nach)
        SELECT COALESCE(sum(a.amount), 0) INTO v_paid FROM payment_allocations_immo a JOIN payments_immo p ON p.id = a.payment_id
         WHERE a.charge_id IN (SELECT charge_id FROM payment_plan_charges_immo WHERE payment_plan_id = pl.id) AND a.reversed_at IS NULL AND p.status_code <> 'reversed' AND p.transdate >= pl.valid_from;
        v_cov := v_paid;
        UPDATE payment_plan_installments_immo i SET paid_amount = LEAST(i.amount, GREATEST(v_cov - COALESCE((SELECT sum(j.amount) FROM payment_plan_installments_immo j WHERE j.payment_plan_id = i.payment_plan_id AND j.seq < i.seq), 0), 0)),
               paid_on = CASE WHEN v_cov - COALESCE((SELECT sum(j.amount) FROM payment_plan_installments_immo j WHERE j.payment_plan_id = i.payment_plan_id AND j.seq < i.seq), 0) >= i.amount THEN COALESCE(i.paid_on, p_on) ELSE NULL END
         WHERE i.payment_plan_id = pl.id;
        SELECT count(*) INTO v_missed FROM payment_plan_installments_immo WHERE payment_plan_id = pl.id AND due_date < p_on AND COALESCE(paid_amount, 0) < amount;
        v_status := 'active';
        IF NOT EXISTS (SELECT 1 FROM payment_plan_installments_immo WHERE payment_plan_id = pl.id AND COALESCE(paid_amount, 0) < amount) THEN
            v_status := 'completed';
        ELSIF pl.forfeits_on_default AND v_missed >= COALESCE(pl.default_after_missed, 2) THEN
            v_status := 'defaulted';
        END IF;
        IF v_status <> 'active' THEN
            UPDATE payment_plans_immo SET status_code = v_status, valid_to = p_on WHERE id = pl.id;
            -- Stundung endet: offene Sollstellungen werden wieder mahnfähig
            UPDATE charges_immo SET status_code = 'open' WHERE payment_plan_id = pl.id AND status_code = 'deferred';
        END IF;
        v_res := v_res || jsonb_build_object('payment_plan_id', pl.id, 'status', v_status, 'missed', v_missed, 'paid', v_paid);
    END LOOP;
    RETURN jsonb_build_object('on', p_on, 'plans', v_res);
END
$$;

CREATE OR REPLACE FUNCTION immo_payment_plan_cancel(p_plan_id integer, p_reason text, p_employee_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    IF p_reason IS NULL OR length(btrim(p_reason)) < 3 THEN PERFORM immo_raise('reason_required', 'Das Aufheben braucht eine Begründung'); END IF;
    IF p_employee_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee_id::text, true); END IF;
    UPDATE payment_plans_immo SET status_code = 'cancelled', valid_to = CURRENT_DATE, note = COALESCE(note || E'\n', '') || p_reason WHERE id = p_plan_id AND status_code IN ('active', 'draft');
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Plan nicht gefunden oder nicht mehr laufend', jsonb_build_object('payment_plan_id', p_plan_id)); END IF;
    UPDATE charges_immo SET status_code = 'open' WHERE payment_plan_id = p_plan_id AND status_code = 'deferred';
    RETURN jsonb_build_object('payment_plan_id', p_plan_id, 'status', 'cancelled');
END
$$;

COMMENT ON FUNCTION immo_p3_base_rate(date) IS 'Immo Zahlungen: Basiszinssatz am Tag (jüngster Satz der Zeitreihe market_rates_immo, base_rate)';
COMMENT ON FUNCTION immo_interest_calc(numeric, date, date, numeric, integer) IS 'Immo Zahlungen: Verzugszinsen kalendertäglich (actual/365) mit wechselndem Basiszins aus der Zeitreihe; liefert Zinsen, Tage und Teilzeiträume';
COMMENT ON FUNCTION immo_p3_debtor_consumer(integer) IS 'Immo Zahlungen: ist der Schuldner Verbraucher (Wohnraum oder natürliche Person), maßgeblich für den Zinssatz nach § 288 BGB';
COMMENT ON FUNCTION immo_p3_is_residential(integer) IS 'Immo Zahlungen: handelt es sich um Wohnraum (Gebühren, Pauschale, Kündigungsschwelle)';
COMMENT ON FUNCTION immo_p3_interest_rule(boolean, date) IS 'Immo Zahlungen: Verzugszins-Regel (Verbraucher 5, sonst 9 Prozentpunkte über dem Basiszins) zum Stichtag';
COMMENT ON FUNCTION immo_p3_default_start(bigint) IS 'Immo Zahlungen: Beginn des Verzugs einer Sollstellung (Tag nach Fälligkeit; Abrechnungsergebnis 30 Tage nach Zugang) oder Sperrgrund (strittig, gestundet, Zugang unbekannt)';
COMMENT ON FUNCTION immo_p3_arrears(integer, date) IS 'Immo Zahlungen: Rückstand eines Vertrags in Monatsmieten und Prüfung der Kündigungsschwellen (§ 543 Abs. 2 Nr. 3, § 569 Abs. 3 BGB)';
COMMENT ON FUNCTION immo_dunning_candidates(integer, integer, date, numeric) IS 'Immo Zahlungen: Mahnvorschläge je Vertrag mit nächster Stufe, Zinsen, Gebühr, gesperrten Posten (strittig, gestundet, Zugang unbekannt) und Hinweis auf Zahlungsplan';
COMMENT ON FUNCTION immo_dunning_create(integer, text, date, integer, numeric, bigint[], integer) IS 'Immo Zahlungen: legt eine Mahnung an (Posten, noch nicht berechnete Zinsen, Gebühr; Verzugspauschale nur gegenüber Nichtverbrauchern) samt Sollstellungen für Zinsen und Gebühr; idempotent je Stufe und Tag';
COMMENT ON FUNCTION immo_dunning_withdraw(integer, text, integer) IS 'Immo Zahlungen: zieht eine Mahnung zurück, storniert unbezahlte Zins- und Gebührensollstellungen und setzt den Verzugsbeginn zurück';
COMMENT ON FUNCTION immo_dunning_mark(integer, text, integer) IS 'Immo Zahlungen: setzt den Status einer Mahnung (ausgestellt, versendet, erledigt)';
COMMENT ON FUNCTION immo_payment_plan_create(integer, text, bigint[], integer, date, text, numeric, boolean, boolean, integer, text, integer) IS 'Immo Zahlungen: legt Ratenplan, Stundung oder Kostenübernahme an; die gedeckten Sollstellungen gelten als gestundet und werden nicht gemahnt';
COMMENT ON FUNCTION immo_payment_plan_check(integer, date) IS 'Immo Zahlungen: überwacht laufende Pläne (Raten aus Zahlungen, erfüllt, verfallen bei versäumten Raten; verfallene Pläne geben die Sollstellungen wieder frei)';
COMMENT ON FUNCTION immo_payment_plan_cancel(integer, text, integer) IS 'Immo Zahlungen: hebt einen Plan auf, die Sollstellungen sind wieder mahnfähig';
