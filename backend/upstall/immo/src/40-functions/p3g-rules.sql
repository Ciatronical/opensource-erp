-- ============================================================================
-- Paket 3 (Teil g): Prüfregeln der Bereiche Sollstellung (CHG), Mahnwesen (DUN), Zahlung (PAY), Ergebnis (PL) und Minderung (RED)
-- Signatur wie in compliance_rules_immo.rule_function: (p_entity_id bigint, p_context jsonb) RETURNS jsonb
-- Rückgabe: Array von Befunden {message, details, fingerprint_parts, severity_code?}; leeres Array = in Ordnung
-- ============================================================================

-- Hilfsfunktion: ein Befund als Array
CREATE OR REPLACE FUNCTION immo_p3_finding(p_message text, p_details jsonb, p_fingerprint text, p_severity text DEFAULT NULL) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
    SELECT jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('message', p_message, 'details', p_details, 'fingerprint_parts', p_fingerprint, 'severity_code', p_severity)))
$$;

-- ----- CHG ------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_rule_chg_immutable(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE ch charges_immo%ROWTYPE;
BEGIN
    SELECT * INTO ch FROM charges_immo WHERE id = p_entity_id;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    IF ch.net_amount IS NOT NULL AND ch.tax_amount IS NOT NULL AND abs(ch.gross_amount - (ch.net_amount + ch.tax_amount)) > 0.01 THEN
        RETURN immo_p3_finding('Brutto entspricht nicht Netto plus Steuer; eine gebuchte Sollstellung wird nur durch Gegenbuchung korrigiert', jsonb_build_object('charge_id', ch.id, 'gross', ch.gross_amount, 'net', ch.net_amount, 'tax', ch.tax_amount), ch.id || ':sum');
    END IF;
    IF ch.status_code = 'cancelled' AND ch.reverses_charge_id IS NULL AND NOT EXISTS (SELECT 1 FROM charges_immo x WHERE x.reverses_charge_id = ch.id) AND (ch.allocated_amount IS NOT NULL OR ch.ar_id IS NOT NULL) THEN
        RETURN immo_p3_finding('Die Sollstellung ist storniert, aber es gibt keine Gegenbuchung', jsonb_build_object('charge_id', ch.id), ch.id || ':nocounter');
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_chg_vat_residential(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE ch charges_immo%ROWTYPE;
BEGIN
    SELECT * INTO ch FROM charges_immo WHERE id = p_entity_id;
    IF NOT FOUND OR COALESCE(ch.tax_amount, 0) = 0 OR ch.charge_kind_code IN ('dunning_fee', 'late_interest') THEN RETURN '[]'::jsonb; END IF;
    IF immo_p3_is_residential(ch.contract_id) THEN
        RETURN immo_p3_finding('Auf Wohnraummiete darf keine Umsatzsteuer ausgewiesen werden (§ 4 Nr. 12 UStG)', jsonb_build_object('charge_id', ch.id, 'contract_id', ch.contract_id, 'tax', ch.tax_amount), ch.id::text);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_chg_vat_option(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE ch charges_immo%ROWTYPE; c contracts_immo%ROWTYPE;
BEGIN
    SELECT * INTO ch FROM charges_immo WHERE id = p_entity_id;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO c FROM contracts_immo WHERE id = ch.contract_id;
    IF COALESCE(ch.tax_amount, 0) <> 0 AND NOT COALESCE(c.vat_option, false) AND NOT immo_p3_is_residential(ch.contract_id) AND ch.charge_kind_code NOT IN ('dunning_fee', 'late_interest', 'management_fee_income') THEN
        RETURN immo_p3_finding('Umsatzsteuer ist ausgewiesen, aber der Vertrag hat keine Option zur Steuerpflicht (§ 9 UStG)', jsonb_build_object('charge_id', ch.id, 'contract_id', ch.contract_id), ch.id || ':nooption');
    END IF;
    IF COALESCE(c.vat_option, false) AND (immo_p3_debtor_consumer(ch.contract_id) AND immo_p3_is_residential(ch.contract_id)) THEN
        RETURN immo_p3_finding('Die Option zur Umsatzsteuer ist bei Wohnraum oder Vermietung an Nichtunternehmer nicht zulässig', jsonb_build_object('charge_id', ch.id, 'contract_id', ch.contract_id), ch.id || ':optionres');
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_chg_deposit_not_revenue(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE ch charges_immo%ROWTYPE;
BEGIN
    SELECT * INTO ch FROM charges_immo WHERE id = p_entity_id;
    IF NOT FOUND OR ch.charge_kind_code IS NULL OR ch.charge_kind_code NOT IN ('deposit', 'deposit_refund') THEN RETURN '[]'::jsonb; END IF;
    IF ch.pl_category_code IS DISTINCT FROM 'deposit_flow' OR ch.account_role_code IS DISTINCT FROM 'deposit_liability' THEN
        RETURN immo_p3_finding('Eine Kaution ist kein Ertrag; sie gehört als Durchlaufposten auf das Kautionskonto', jsonb_build_object('charge_id', ch.id, 'pl_category', ch.pl_category_code, 'role', ch.account_role_code), ch.id::text);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_chg_deposit_limit(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE ch charges_immo%ROWTYPE; v_rent numeric; v_max numeric; v_n numeric;
BEGIN
    SELECT * INTO ch FROM charges_immo WHERE id = p_entity_id;
    IF NOT FOUND OR ch.charge_kind_code IS DISTINCT FROM 'deposit' OR NOT immo_p3_is_residential(ch.contract_id) THEN RETURN '[]'::jsonb; END IF;
    v_n := COALESCE(immo_legal_num('immo.551.max_months', 'DE', ch.period_from, '', ch.owner_id), 3);
    v_rent := COALESCE(immo_item_amount_on(ch.contract_id, 'net_cold_rent', ch.period_from), 0);
    v_max := v_rent * v_n;
    IF v_rent > 0 AND (SELECT COALESCE(sum(c2.gross_amount), 0) FROM charges_immo c2 WHERE c2.contract_id = ch.contract_id AND c2.charge_kind_code = 'deposit' AND c2.status_code <> 'cancelled' AND c2.cancelled_at IS NULL) > v_max + 0.005 THEN
        RETURN immo_p3_finding('Die Kaution übersteigt die gesetzliche Grenze von höchstens ' || v_n::text || ' Nettokaltmieten', jsonb_build_object('charge_id', ch.id, 'max', v_max, 'net_cold_rent', v_rent, 'months', v_n), ch.id::text);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_chg_groundrent_not_settled(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE ch charges_immo%ROWTYPE;
BEGIN
    SELECT * INTO ch FROM charges_immo WHERE id = p_entity_id;
    IF NOT FOUND OR ch.charge_kind_code IS NULL OR ch.charge_kind_code NOT IN ('land_lease_income', 'land_lease_expense') THEN RETURN '[]'::jsonb; END IF;
    IF EXISTS (SELECT 1 FROM charge_kinds_immo k WHERE k.code = ch.charge_kind_code AND k.include_in_settlement) THEN
        RETURN immo_p3_finding('Der Pachtzins ist keine umlagefähige Betriebskostenvorauszahlung und darf nicht in die Mieterabrechnung', jsonb_build_object('charge_id', ch.id), ch.id::text);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- ----- DUN ------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_rule_dun_default_required(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE d dunnings_immo%ROWTYPE; x record; v_ds record; v_bad jsonb := '[]'::jsonb;
BEGIN
    SELECT * INTO d FROM dunnings_immo WHERE id = p_entity_id;
    IF NOT FOUND OR COALESCE(d.interest_amount, 0) <= 0 THEN RETURN '[]'::jsonb; END IF;
    FOR x IN SELECT i.charge_id FROM dunning_items_immo i WHERE i.dunning_id = d.id AND i.item_kind_code = 'interest' LOOP
        SELECT * INTO v_ds FROM immo_p3_default_start(x.charge_id);
        IF v_ds.start_on IS NULL OR v_ds.start_on > d.dunning_date THEN v_bad := v_bad || to_jsonb(x.charge_id); END IF;
    END LOOP;
    IF jsonb_array_length(v_bad) > 0 THEN
        RETURN immo_p3_finding('Verzugszinsen sind berechnet, obwohl der Verzug noch nicht eingetreten oder nicht nachgewiesen ist (§ 286 BGB)', jsonb_build_object('dunning_id', d.id, 'charge_ids', v_bad), d.id::text);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_dun_interest_rate(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE d dunnings_immo%ROWTYPE; v_rule late_interest_rules_immo; v_exp numeric;
BEGIN
    SELECT * INTO d FROM dunnings_immo WHERE id = p_entity_id;
    IF NOT FOUND OR d.interest_rate_pct IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_rule := immo_p3_interest_rule(immo_p3_debtor_consumer(d.contract_id), d.dunning_date);
    v_exp := GREATEST(COALESCE(immo_p3_base_rate(d.dunning_date), 0) + COALESCE(v_rule.spread_pct, 0), 0);
    IF abs(d.interest_rate_pct - v_exp) > 0.01 THEN
        RETURN immo_p3_finding('Der angesetzte Zinssatz weicht vom gesetzlichen Satz ab (Basiszins plus Aufschlag nach § 288 BGB)', jsonb_build_object('dunning_id', d.id, 'applied', d.interest_rate_pct, 'expected', v_exp), d.id || ':' || d.interest_rate_pct::text);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_dun_flat_288_5(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE d dunnings_immo%ROWTYPE;
BEGIN
    SELECT * INTO d FROM dunnings_immo WHERE id = p_entity_id;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    IF EXISTS (SELECT 1 FROM dunning_items_immo i WHERE i.dunning_id = d.id AND i.item_kind_code = 'fee' AND i.description LIKE 'Verzugspauschale%')
       AND (immo_p3_debtor_consumer(d.contract_id) OR immo_p3_is_residential(d.contract_id)) THEN
        RETURN immo_p3_finding('Die Verzugspauschale von 40 Euro gilt nicht gegenüber Verbrauchern und nicht bei Wohnraum (§ 288 Abs. 5 BGB)', jsonb_build_object('dunning_id', d.id), d.id::text);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_dun_fee_residential(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE d dunnings_immo%ROWTYPE;
BEGIN
    SELECT * INTO d FROM dunnings_immo WHERE id = p_entity_id;
    IF NOT FOUND OR COALESCE(d.fee_amount, 0) <= 0 OR NOT immo_p3_is_residential(d.contract_id) THEN RETURN '[]'::jsonb; END IF;
    RETURN immo_p3_finding('Mahnkosten bei Wohnraum sind nur als nachgewiesener Verzugsschaden berechtigt (§§ 280, 286 BGB); Höhe und Nachweis prüfen', jsonb_build_object('dunning_id', d.id, 'fee', d.fee_amount), d.id::text);
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_dun_termination_threshold_res(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE d dunnings_immo%ROWTYPE;
BEGIN
    SELECT * INTO d FROM dunnings_immo WHERE id = p_entity_id;
    IF NOT FOUND OR NOT COALESCE(d.termination_threshold_reached, false) OR NOT immo_p3_is_residential(d.contract_id) THEN RETURN '[]'::jsonb; END IF;
    RETURN immo_p3_finding('Der Rückstand erreicht die Schwelle für eine fristlose Kündigung wegen Zahlungsverzugs (§ 543 Abs. 2 Nr. 3, § 569 Abs. 3 Nr. 1 BGB)', jsonb_build_object('dunning_id', d.id, 'arrears_months', d.arrears_months), d.id::text);
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_dun_schonfrist(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE d dunnings_immo%ROWTYPE; v_m numeric;
BEGIN
    SELECT * INTO d FROM dunnings_immo WHERE id = p_entity_id;
    IF NOT FOUND OR NOT COALESCE(d.termination_threshold_reached, false) OR NOT immo_p3_is_residential(d.contract_id) THEN RETURN '[]'::jsonb; END IF;
    v_m := COALESCE(immo_legal_num('immo.569.cure_months', 'DE', d.dunning_date, '', d.owner_id), 2);
    RETURN immo_p3_finding('Bei Wohnraum wird die Kündigung unwirksam, wenn der Rückstand binnen ' || v_m::text || ' Monaten nach Rechtshängigkeit des Räumungsanspruchs bezahlt wird (Schonfristzahlung)',
                           jsonb_build_object('dunning_id', d.id, 'cure_months', v_m), d.id::text);
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_dun_proof_of_delivery(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE d dunnings_immo%ROWTYPE;
BEGIN
    SELECT * INTO d FROM dunnings_immo WHERE id = p_entity_id;
    IF NOT FOUND OR d.status_code IS NULL OR d.status_code NOT IN ('issued', 'sent') THEN RETURN '[]'::jsonb; END IF;
    IF EXISTS (SELECT 1 FROM dunning_levels_immo l WHERE l.code = d.level_code AND l.needs_proof_of_delivery) AND d.dispatch_id IS NULL AND d.document_id IS NULL THEN
        RETURN immo_p3_finding('Für diese Stufe ist ein Zugangsnachweis nötig (Einwurf-Einschreiben oder Bote); es ist kein Versand erfasst', jsonb_build_object('dunning_id', d.id, 'level', d.level_code), d.id::text);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- ----- PAY ------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_rule_pay_alloc_order(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE p payments_immo%ROWTYPE; v_old record;
BEGIN
    SELECT * INTO p FROM payments_immo WHERE id = p_entity_id;
    IF NOT FOUND OR p.status_code = 'reversed' OR p.is_chargeback THEN RETURN '[]'::jsonb; END IF;
    SELECT x.id, x.due_date INTO v_old FROM charges_immo x
     WHERE x.contract_id = p.contract_id AND x.status_code = 'open' AND x.cancelled_at IS NULL AND x.direction_code = p.direction_code AND x.gross_amount - COALESCE(x.allocated_amount, 0) > 0 AND x.due_date <= p.transdate
       AND EXISTS (SELECT 1 FROM payment_allocations_immo a JOIN charges_immo c2 ON c2.id = a.charge_id WHERE a.payment_id = p.id AND a.reversed_at IS NULL AND c2.due_date > x.due_date AND c2.allocation_rank >= x.allocation_rank)
       AND NOT (immo_p3_designation(p.purpose_text, p.transdate) ->> 'month' IS NOT NULL)
     ORDER BY x.due_date LIMIT 1;
    IF v_old.id IS NOT NULL THEN
        RETURN immo_p3_finding('Die Zahlung tilgt jüngere Posten, obwohl ältere fällige Posten offen sind (§ 366 Abs. 2 BGB)', jsonb_build_object('payment_id', p.id, 'older_open_charge_id', v_old.id, 'older_due', v_old.due_date), p.id || ':' || v_old.id);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_pay_designation(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE p payments_immo%ROWTYPE; v_des jsonb; v_other integer;
BEGIN
    SELECT * INTO p FROM payments_immo WHERE id = p_entity_id;
    IF NOT FOUND OR p.status_code = 'reversed' OR p.is_chargeback THEN RETURN '[]'::jsonb; END IF;
    v_des := immo_p3_designation(p.purpose_text, p.transdate);
    IF v_des ->> 'month' IS NULL THEN RETURN '[]'::jsonb; END IF;
    SELECT count(*) INTO v_other FROM payment_allocations_immo a JOIN charges_immo c ON c.id = a.charge_id
     WHERE a.payment_id = p.id AND a.reversed_at IS NULL AND date_trunc('month', c.period_from) <> date_trunc('month', (v_des ->> 'month')::date) AND c.charge_kind_code NOT IN ('dunning_fee', 'late_interest');
    IF v_other > 0 THEN
        RETURN immo_p3_finding('Der Zahlende hat einen Monat bestimmt, die Zahlung wurde auch anderen Monaten zugeordnet (§ 366 Abs. 1 BGB)', jsonb_build_object('payment_id', p.id, 'designated_month', v_des ->> 'month', 'other_allocations', v_other), p.id::text);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_pay_overpay_credit(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE p payments_immo%ROWTYPE; v_cr numeric;
BEGIN
    SELECT * INTO p FROM payments_immo WHERE id = p_entity_id;
    IF NOT FOUND OR p.status_code = 'reversed' THEN RETURN '[]'::jsonb; END IF;
    SELECT COALESCE(sum(a.amount), 0) INTO v_cr FROM payment_allocations_immo a WHERE a.payment_id = p.id AND a.reversed_at IS NULL AND a.allocation_kind_code = 'credit' AND a.amount > 0;
    IF v_cr > 0 THEN
        RETURN immo_p3_finding('Überzahlung als Guthaben des Mieters geführt; verrechnen oder zurückzahlen', jsonb_build_object('payment_id', p.id, 'credit', v_cr), p.id::text);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_pay_closed_period(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE p payments_immo%ROWTYPE; v_cl record;
BEGIN
    SELECT * INTO p FROM payments_immo WHERE id = p_entity_id;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO v_cl FROM period_closings_immo c WHERE c.owner_id = p.owner_id AND c.status_code = 'closed' AND p.transdate BETWEEN c.period_from AND c.period_to AND c.closed_on IS NOT NULL AND p.booked_at::date > c.closed_on LIMIT 1;
    IF FOUND THEN
        RETURN immo_p3_finding('Die Zahlung wurde nach der Festschreibung des Zeitraums gebucht', jsonb_build_object('payment_id', p.id, 'closing_id', v_cl.id, 'closed_on', v_cl.closed_on), p.id::text);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_pay_sepa_prenotification(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE p payments_immo%ROWTYPE; v_ch record;
BEGIN
    SELECT * INTO p FROM payments_immo WHERE id = p_entity_id;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    SELECT c.id, c.due_date, c.created_at::date AS created INTO v_ch FROM payment_allocations_immo a JOIN charges_immo c ON c.id = a.charge_id
     WHERE a.payment_id = p.id AND c.sepa_mandate_id IS NOT NULL AND c.due_date - c.created_at::date < 5 ORDER BY c.id LIMIT 1;
    IF v_ch.id IS NOT NULL THEN
        RETURN immo_p3_finding('Zu einer Lastschrift fehlt die Vorankündigung mit ausreichender Frist (Pre-Notification); Frist prüfen', jsonb_build_object('payment_id', p.id, 'charge_id', v_ch.id, 'due_date', v_ch.due_date), p.id || ':' || v_ch.id);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- ----- PL -------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_rule_pl_double_count(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE b pl_bookings_immo%ROWTYPE;
BEGIN
    SELECT * INTO b FROM pl_bookings_immo WHERE id = p_entity_id;
    IF NOT FOUND OR COALESCE(b.is_excluded, false) THEN RETURN '[]'::jsonb; END IF;
    IF b.gl_id IS NOT NULL AND EXISTS (SELECT 1 FROM payments_immo p WHERE p.gl_id = b.gl_id AND p.status_code <> 'reversed') THEN
        RETURN immo_p3_finding('Der Buchungsbeleg stammt aus einer Zahlung der Immoabrechnung und würde in der Ergebnisrechnung doppelt zählen', jsonb_build_object('pl_booking_id', b.id, 'gl_id', b.gl_id), b.id || ':gl');
    END IF;
    IF (b.ap_id IS NOT NULL AND EXISTS (SELECT 1 FROM pl_bookings_immo x WHERE x.ap_id = b.ap_id AND x.owner_id = b.owner_id AND x.id <> b.id AND NOT COALESCE(x.is_excluded, false)))
       OR (b.ar_id IS NOT NULL AND EXISTS (SELECT 1 FROM pl_bookings_immo x WHERE x.ar_id = b.ar_id AND x.owner_id = b.owner_id AND x.id <> b.id AND NOT COALESCE(x.is_excluded, false))) THEN
        RETURN immo_p3_finding('Derselbe Beleg ist mehrfach in der Ergebnisrechnung enthalten', jsonb_build_object('pl_booking_id', b.id, 'ap_id', b.ap_id, 'ar_id', b.ar_id), b.id || ':dup');
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_pl_groundrent_in_pl(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE b pl_bookings_immo%ROWTYPE;
BEGIN
    SELECT * INTO b FROM pl_bookings_immo WHERE id = p_entity_id;
    IF NOT FOUND OR b.category_code IS NULL OR b.category_code NOT IN ('ground_rent_expense', 'rent_paid_expense') OR NOT COALESCE(b.is_excluded, false) THEN RETURN '[]'::jsonb; END IF;
    RETURN immo_p3_finding('Gezahlter Pachtzins ist als Werbungskosten oder Betriebsausgabe in der Ergebnisrechnung zu führen, nicht auszuschließen', jsonb_build_object('pl_booking_id', b.id, 'category', b.category_code), b.id::text);
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_pl_ownership_share(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE b pl_bookings_immo%ROWTYPE;
BEGIN
    SELECT * INTO b FROM pl_bookings_immo WHERE id = p_entity_id;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    IF b.share_pct IS NOT NULL AND (b.share_pct <= 0 OR b.share_pct > 100) THEN
        RETURN immo_p3_finding('Der Eigentumsanteil muss zwischen 0 und 100 Prozent liegen', jsonb_build_object('pl_booking_id', b.id, 'share_pct', b.share_pct), b.id || ':' || b.share_pct::text);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_pl_ten_day(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE b pl_bookings_immo%ROWTYPE; v_win integer; v_exp integer;
BEGIN
    SELECT * INTO b FROM pl_bookings_immo WHERE id = p_entity_id;
    IF NOT FOUND OR b.cash_date IS NULL OR b.period_from IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_win := COALESCE(immo_legal_num('tax.cash_window_days', 'DE', b.cash_date, '', b.owner_id), 10)::integer;
    v_exp := immo_p3_tax_year(b.cash_date, b.period_from, b.owner_id);
    IF extract(year FROM b.cash_date) <> extract(year FROM b.period_from) AND abs(b.cash_date - b.period_from) <= v_win AND COALESCE(b.tax_year, extract(year FROM b.cash_date)::integer) <> v_exp THEN
        RETURN immo_p3_finding('Regelmäßig wiederkehrende Zahlung um den Jahreswechsel: nach § 11 EStG zählt sie zum Jahr ' || v_exp::text, jsonb_build_object('pl_booking_id', b.id, 'cash_date', b.cash_date, 'expected_tax_year', v_exp), b.id || ':' || v_exp::text);
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- ----- RED (Entität: Mangel) ------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_rule_red_defect_notice(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r record;
BEGIN
    SELECT rr.id, rr.valid_from, rr.defect_notified_on INTO r FROM rent_reductions_immo rr WHERE rr.defect_id = p_entity_id AND (rr.defect_notified_on IS NULL OR rr.defect_notified_on > rr.valid_from) AND rr.status_code <> 'rejected' ORDER BY rr.id LIMIT 1;
    IF r.id IS NULL THEN RETURN '[]'::jsonb; END IF;
    RETURN immo_p3_finding('Die Minderung beginnt vor der Mängelanzeige oder die Anzeige fehlt; bis zur Anzeige besteht kein Minderungsrecht (§ 536c BGB)', jsonb_build_object('rent_reduction_id', r.id, 'valid_from', r.valid_from, 'notified_on', r.defect_notified_on), r.id::text);
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_red_no_waiver_res(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r record;
BEGIN
    SELECT rr.id INTO r FROM rent_reductions_immo rr WHERE rr.defect_id = p_entity_id AND immo_p3_is_residential(rr.contract_id) AND rr.reason_text ~* '(verzicht|ausgeschlossen|ausschluss|abbedungen)' ORDER BY rr.id LIMIT 1;
    IF r.id IS NULL THEN RETURN '[]'::jsonb; END IF;
    RETURN immo_p3_finding('Bei Wohnraum kann das Minderungsrecht nicht zum Nachteil des Mieters ausgeschlossen werden (§ 536 Abs. 4 BGB)', jsonb_build_object('rent_reduction_id', r.id), r.id::text);
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_red_base_gross(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r record;
BEGIN
    SELECT rr.id INTO r FROM rent_reductions_immo rr WHERE rr.defect_id = p_entity_id AND rr.base_code = 'net_cold_rent' AND immo_p3_is_residential(rr.contract_id) ORDER BY rr.id LIMIT 1;
    IF r.id IS NULL THEN RETURN '[]'::jsonb; END IF;
    RETURN immo_p3_finding('Die Minderung berechnet sich nach der Rechtsprechung aus der Bruttomiete (Miete einschließlich Nebenkostenvorauszahlungen), hier ist die Nettokaltmiete gewählt', jsonb_build_object('rent_reduction_id', r.id), r.id::text);
END
$$;

COMMENT ON FUNCTION immo_p3_finding(text, jsonb, text, text) IS 'Immo Zahlungen: baut einen einzelnen Prüfbefund als Array für die Regelfunktionen';
COMMENT ON FUNCTION immo_rule_chg_immutable(bigint, jsonb) IS 'Regel CHG-IMMUTABLE: gebuchte Sollstellungen sind unveränderbar, Summenabweichung oder Storno ohne Gegenbuchung';
COMMENT ON FUNCTION immo_rule_chg_vat_residential(bigint, jsonb) IS 'Regel CHG-VAT-RESIDENTIAL: keine Umsatzsteuer auf Wohnraummiete';
COMMENT ON FUNCTION immo_rule_chg_vat_option(bigint, jsonb) IS 'Regel CHG-VAT-OPTION: Steuer nur bei Option und nicht bei Wohnraum';
COMMENT ON FUNCTION immo_rule_chg_deposit_not_revenue(bigint, jsonb) IS 'Regel CHG-DEPOSIT-NOT-REVENUE: Kaution ist Durchlaufposten, kein Ertrag';
COMMENT ON FUNCTION immo_rule_chg_deposit_limit(bigint, jsonb) IS 'Regel CHG-DEPOSIT-LIMIT: Kaution höchstens drei Nettokaltmieten (Rechtsparameter immo.551.max_months)';
COMMENT ON FUNCTION immo_rule_chg_groundrent_not_settled(bigint, jsonb) IS 'Regel CHG-GROUNDRENT-NOT-SETTLED: Pachtzins nicht in die Mieterabrechnung';
COMMENT ON FUNCTION immo_rule_dun_default_required(bigint, jsonb) IS 'Regel DUN-DEFAULT-REQUIRED: Verzugszinsen nur bei eingetretenem Verzug';
COMMENT ON FUNCTION immo_rule_dun_interest_rate(bigint, jsonb) IS 'Regel DUN-INTEREST-RATE: Zinssatz entspricht Basiszins plus gesetzlichem Aufschlag';
COMMENT ON FUNCTION immo_rule_dun_flat_288_5(bigint, jsonb) IS 'Regel DUN-FLAT-288-5: keine Verzugspauschale gegenüber Verbrauchern und bei Wohnraum';
COMMENT ON FUNCTION immo_rule_dun_fee_residential(bigint, jsonb) IS 'Regel DUN-FEE-RESIDENTIAL: Mahnkosten bei Wohnraum nur als nachgewiesener Schaden';
COMMENT ON FUNCTION immo_rule_dun_termination_threshold_res(bigint, jsonb) IS 'Regel DUN-TERMINATION-THRESHOLD-RES: Kündigungsschwelle bei Wohnraum erreicht';
COMMENT ON FUNCTION immo_rule_dun_schonfrist(bigint, jsonb) IS 'Regel DUN-SCHONFRIST: Hinweis auf Schonfristzahlung bei Wohnraum';
COMMENT ON FUNCTION immo_rule_dun_proof_of_delivery(bigint, jsonb) IS 'Regel DUN-PROOF-OF-DELIVERY: Zugangsnachweis für Stufen, die ihn verlangen';
COMMENT ON FUNCTION immo_rule_pay_alloc_order(bigint, jsonb) IS 'Regel PAY-ALLOC-ORDER: Tilgungsreihenfolge nach § 366 Abs. 2 BGB';
COMMENT ON FUNCTION immo_rule_pay_designation(bigint, jsonb) IS 'Regel PAY-DESIGNATION: Tilgungsbestimmung des Zahlenden beachtet';
COMMENT ON FUNCTION immo_rule_pay_overpay_credit(bigint, jsonb) IS 'Regel PAY-OVERPAY-CREDIT: Überzahlung als Guthaben geführt';
COMMENT ON FUNCTION immo_rule_pay_closed_period(bigint, jsonb) IS 'Regel PAY-CLOSED-PERIOD: Buchung nach Festschreibung des Zeitraums';
COMMENT ON FUNCTION immo_rule_pay_sepa_prenotification(bigint, jsonb) IS 'Regel PAY-SEPA-PRENOTIFICATION: Vorankündigung der Lastschrift';
COMMENT ON FUNCTION immo_rule_pl_double_count(bigint, jsonb) IS 'Regel PL-DOUBLE-COUNT: keine Doppelzählung in der Ergebnisrechnung';
COMMENT ON FUNCTION immo_rule_pl_groundrent_in_pl(bigint, jsonb) IS 'Regel PL-GROUNDRENT-IN-PL: Pachtzins gehört in die Ergebnisrechnung';
COMMENT ON FUNCTION immo_rule_pl_ownership_share(bigint, jsonb) IS 'Regel PL-OWNERSHIP-SHARE: Eigentumsanteil gültig';
COMMENT ON FUNCTION immo_rule_pl_ten_day(bigint, jsonb) IS 'Regel PL-TEN-DAY: Zehn-Tage-Regel nach § 11 EStG';
COMMENT ON FUNCTION immo_rule_red_defect_notice(bigint, jsonb) IS 'Regel RED-DEFECT-NOTICE: Mängelanzeige vor Minderung';
COMMENT ON FUNCTION immo_rule_red_no_waiver_res(bigint, jsonb) IS 'Regel RED-NO-WAIVER-RES: Minderungsrecht bei Wohnraum nicht abdingbar';
COMMENT ON FUNCTION immo_rule_red_base_gross(bigint, jsonb) IS 'Regel RED-BASE-GROSS: Berechnungsgrundlage der Minderung ist die Bruttomiete';
