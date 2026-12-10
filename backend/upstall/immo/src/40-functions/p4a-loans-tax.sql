-- p4a-loans-tax.sql: Paket P4, Teil A: Darlehensübersicht, Zinsbindungs-Radar, Umschuldungsvergleich, Sondertilgungsfenster, Grundbuch/Belastungen,
-- Erhaltungsaufwand § 82b, Anlage-V-Zuarbeit, Steuerlauf, Finanz-Dashboard. Alle Funktionen sind reine Lesefunktionen, außer den ausdrücklich genannten.

-- A  Darlehen -------------------------------------------------------------------------------------------------------------

-- Gültiger Konditionsabschnitt zum Stichtag
CREATE OR REPLACE FUNCTION immo_p4_loan_term(p_loan_id integer, p_on date) RETURNS loan_terms_immo LANGUAGE sql STABLE AS $$
    SELECT t FROM loan_terms_immo t WHERE t.loan_id = p_loan_id AND t.valid_from <= p_on AND (t.valid_to IS NULL OR t.valid_to >= p_on) ORDER BY t.valid_from DESC, t.id DESC LIMIT 1
$$;

-- Sondertilgungsfenster: Rahmen je Kalender- oder Darlehensjahr (Prozent der Darlehenssumme oder fester Betrag, der höhere gilt), bereits genutzt, Rest, Kosten.
-- Nutzlast: {loan_id, on?}
CREATE OR REPLACE FUNCTION immo_loan_special_window(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_id  integer := immo_pj_int(p, 'loan_id');
    v_on  date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE);
    l     loans_immo%ROWTYPE;
    t     loan_terms_immo%ROWTYPE;
    v_first date; v_ws date; v_we date; v_allow numeric; v_used numeric; v_nom numeric; v_per numeric; v_k integer; v_carry numeric := 0; v_i integer; v_u numeric;
BEGIN
    SELECT * INTO l FROM loans_immo WHERE contract_id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('loan_not_found', 'Darlehen nicht gefunden', jsonb_build_object('loan_id', v_id)); END IF;
    t := immo_p4_loan_term(v_id, v_on);
    IF t.id IS NULL THEN RETURN immo_ok(jsonb_build_object('loan_id', v_id, 'on', v_on, 'allowed', false, 'missing', jsonb_build_array('loan_term'))); END IF;
    v_nom := COALESCE(l.nominal_amount, 0);
    v_allow := GREATEST(COALESCE(t.special_repay_pct_pa, 0) * v_nom / 100, COALESCE(t.special_repay_amount_pa, 0));
    IF v_allow <= 0 THEN
        RETURN immo_ok(jsonb_build_object('loan_id', v_id, 'on', v_on, 'allowed', false, 'allowance', 0, 'rule_text', t.special_repay_rule_text, 'fee_pct', t.special_repay_fee_pct));
    END IF;
    IF COALESCE(t.special_repay_per_loan_year, false) THEN
        SELECT MIN(disbursed_on) INTO v_first FROM loan_disbursements_immo WHERE loan_id = v_id;
        v_first := COALESCE(v_first, t.valid_from);
        v_k := GREATEST(0, EXTRACT(year FROM age(v_on, v_first))::integer);
        v_ws := (v_first + make_interval(years => v_k))::date; v_we := (v_first + make_interval(years => v_k + 1))::date - 1;
    ELSE
        v_ws := make_date(EXTRACT(year FROM v_on)::integer, 1, 1); v_we := make_date(EXTRACT(year FROM v_on)::integer, 12, 31); v_k := 0;
    END IF;
    SELECT COALESCE(SUM(i.special_repay_amount), 0) INTO v_used FROM loan_installments_immo i WHERE i.loan_id = v_id AND i.due_on BETWEEN v_ws AND v_we AND COALESCE(i.is_planned, false) = false;
    IF COALESCE(t.special_repay_cumulative, false) THEN
        -- nicht genutzte Rahmen früherer Fenster werden vorgetragen
        SELECT COALESCE(SUM(v_allow), 0) - COALESCE((SELECT SUM(i.special_repay_amount) FROM loan_installments_immo i WHERE i.loan_id = v_id AND i.due_on < v_ws AND COALESCE(i.is_planned, false) = false), 0)
          INTO v_carry FROM generate_series(1, CASE WHEN COALESCE(t.special_repay_per_loan_year, false) THEN v_k ELSE 0 END);
        v_carry := GREATEST(v_carry, 0);
    END IF;
    RETURN immo_ok(jsonb_build_object('loan_id', v_id, 'on', v_on, 'allowed', true, 'window_from', v_ws, 'window_to', v_we, 'per_loan_year', COALESCE(t.special_repay_per_loan_year, false),
        'allowance', round(v_allow + v_carry, 2), 'carried_over', round(v_carry, 2), 'used', round(v_used, 2), 'remaining', round(GREATEST(v_allow + v_carry - v_used, 0), 2),
        'fee_pct', t.special_repay_fee_pct, 'notice_days', t.special_repay_notice_days, 'rule_text', t.special_repay_rule_text, 'next_window_from', v_we + 1));
END
$$;

-- Status eines Darlehens: Restschuld, Konditionsabschnitt, Zinsbindung, Sondertilgung, Sicherheiten, Objektanteile
CREATE OR REPLACE FUNCTION immo_loan_status(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'loan_id');
    v_on date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE);
    l loans_immo%ROWTYPE; t loan_terms_immo%ROWTYPE; v_bal jsonb; v_months integer;
BEGIN
    SELECT * INTO l FROM loans_immo WHERE contract_id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('loan_not_found', 'Darlehen nicht gefunden', jsonb_build_object('loan_id', v_id)); END IF;
    t := immo_p4_loan_term(v_id, v_on);
    v_bal := immo_loan_balance(v_id, v_on);
    IF t.fixed_rate_until IS NOT NULL THEN v_months := (EXTRACT(year FROM age(t.fixed_rate_until, v_on)) * 12 + EXTRACT(month FROM age(t.fixed_rate_until, v_on)))::integer; END IF;
    RETURN immo_ok(jsonb_build_object('loan_id', v_id, 'on', v_on, 'loan_type_code', l.loan_type_code, 'nominal_amount', l.nominal_amount, 'balance', v_bal -> 'balance', 'balance_basis', v_bal ->> 'basis',
        'term', CASE WHEN t.id IS NULL THEN NULL ELSE jsonb_build_object('rate_nominal', t.rate_nominal, 'repayment_type_code', t.repayment_type_code, 'instalment_amount', t.instalment_amount,
            'initial_repayment_pct', t.initial_repayment_pct, 'fixed_rate_until', t.fixed_rate_until, 'is_variable_rate', t.is_variable_rate) END,
        'fixation_months_left', v_months, 'fixation_expired', COALESCE(t.fixed_rate_until < v_on, false),
        'special_window', immo_loan_special_window(jsonb_build_object('loan_id', v_id, 'on', v_on)) - 'ok',
        'collaterals', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', c.id, 'collateral_type_code', c.collateral_type_code, 'secured_amount', c.secured_amount, 'description', c.description) ORDER BY c.id), '[]'::jsonb)
                          FROM loan_collaterals_immo c WHERE c.loan_id = v_id AND (c.valid_to IS NULL OR c.valid_to >= v_on)),
        'object_shares', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', s.id, 'plot_id', s.plot_id, 'building_id', s.building_id, 'unit_id', s.unit_id, 'purpose_code', s.purpose_code,
                                'share_pct', s.share_pct, 'deductible_pct', s.deductible_pct) ORDER BY s.id), '[]'::jsonb)
                            FROM loan_object_shares_immo s WHERE s.loan_id = v_id AND (s.valid_to IS NULL OR s.valid_to >= v_on)),
        'warnings', COALESCE(v_bal -> 'warnings', '[]'::jsonb)));
END
$$;

-- Zinsbindungs-Radar (N-12): alle Darlehen, deren Zinsbindung in den nächsten p.months Monaten (Standard 12) endet oder bereits abgelaufen ist.
-- Ein Forward-Darlehen ist möglich, sobald die Restbindung höchstens loan.forward_lead_months beträgt.
CREATE OR REPLACE FUNCTION immo_loan_fix_radar(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_m integer := COALESCE(immo_pj_int(p, 'months'), 12);
    v_on date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE);
    v_own integer := immo_pj_int(p, 'owner_id');
    v_rows jsonb; v_fwd numeric := immo_p4_preq('loan.forward_lead_months', v_on);
BEGIN
    SELECT COALESCE(jsonb_agg(x ORDER BY (x ->> 'fixed_rate_until')::date), '[]'::jsonb) INTO v_rows FROM (
        SELECT jsonb_build_object('loan_id', l.contract_id, 'title', c.title, 'owner_id', c.owner_id, 'fixed_rate_until', t.fixed_rate_until, 'rate_nominal', t.rate_nominal,
               'balance', (immo_loan_balance(l.contract_id, v_on) ->> 'balance')::numeric,
               'days_left', t.fixed_rate_until - v_on, 'expired', t.fixed_rate_until < v_on,
               'forward_window_open', (t.fixed_rate_until - v_on) <= v_fwd * 30.4375 AND t.fixed_rate_until >= v_on, 'forward_lead_months', v_fwd,
               'status', CASE WHEN t.fixed_rate_until < v_on THEN 'expired' WHEN (t.fixed_rate_until - v_on) <= 183 THEN 'urgent' ELSE 'planning' END) AS x
          FROM loans_immo l JOIN contracts_immo c ON c.id = l.contract_id
          JOIN LATERAL immo_p4_loan_term(l.contract_id, v_on) t ON t.id IS NOT NULL
         WHERE c.contract_type_code = 'loan_in' AND COALESCE(t.is_variable_rate, false) = false AND t.fixed_rate_until IS NOT NULL
           AND t.fixed_rate_until <= (v_on + make_interval(months => v_m))::date AND (c.valid_to IS NULL OR c.valid_to >= v_on)
           AND (v_own IS NULL OR c.owner_id = v_own) AND COALESCE((immo_loan_balance(l.contract_id, v_on) ->> 'balance')::numeric, 0) > 0.005) q;
    RETURN immo_ok(jsonb_build_object('on', v_on, 'months', v_m, 'count', jsonb_array_length(v_rows), 'loans', v_rows));
END
$$;

-- Umschuldungs-/Anschlussvergleich. Nutzlast: {loan_id, switch_on?, market_rate_type?, offers:[{name, rate_pct, fixed_years, repayment_pct, fee_amount}], save?}
-- Marktzins aus der Zeitreihe market_rates_immo. Die Vorfälligkeitsschätzung ist ausdrücklich unverbindlich (Zinsmargenschaden ohne Abzinsung, ohne Bankabzüge).
CREATE OR REPLACE FUNCTION immo_loan_refinance_compare(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'loan_id');
    v_on date := COALESCE(immo_pj_date(p, 'switch_on'), CURRENT_DATE);
    t loan_terms_immo%ROWTYPE; v_bal numeric; v_rtype text := immo_pj_text(p, 'market_rate_type'); v_mr numeric; v_mrd date; v_left numeric; v_est numeric := 0; v_o jsonb; v_rows jsonb := '[]'::jsonb;
    v_h integer; v_b numeric; v_r numeric; v_m integer; v_i numeric; v_ti numeric; v_stay numeric; v_sb numeric; v_inst numeric; v_fee numeric; v_eid bigint; v_warn jsonb := '[]'::jsonb;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM loans_immo WHERE contract_id = v_id) THEN PERFORM immo_raise('loan_not_found', 'Darlehen nicht gefunden', jsonb_build_object('loan_id', v_id)); END IF;
    IF jsonb_typeof(p -> 'offers') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'offers') = 0 THEN PERFORM immo_raise('param', 'Mindestens ein Angebot erforderlich', jsonb_build_object('field', 'offers')); END IF;
    t := immo_p4_loan_term(v_id, v_on);
    IF t.id IS NULL THEN PERFORM immo_raise('param', 'Kein Konditionsabschnitt zum Stichtag', jsonb_build_object('loan_id', v_id)); END IF;
    v_bal := COALESCE((immo_loan_balance(v_id, v_on) ->> 'balance')::numeric, 0);
    v_left := CASE WHEN t.fixed_rate_until IS NOT NULL AND t.fixed_rate_until > v_on THEN (t.fixed_rate_until - v_on) / 365.25 ELSE 0 END;
    IF v_rtype IS NULL THEN
        v_rtype := (SELECT code FROM market_rate_types_immo WHERE active AND term_years IS NOT NULL ORDER BY abs(term_years - GREATEST(v_left, 1)), sort LIMIT 1);
    END IF;
    SELECT value, rate_date INTO v_mr, v_mrd FROM market_rates_immo WHERE rate_type_code = v_rtype AND rate_date <= v_on ORDER BY rate_date DESC LIMIT 1;
    IF v_mr IS NULL THEN
        v_warn := v_warn || jsonb_build_object('code', 'NO_MARKET_RATE', 'text', 'Kein Marktzins in der Zeitreihe, Vorfälligkeitsschätzung entfällt');
    ELSIF v_left > 0 THEN
        v_est := round(GREATEST(t.rate_nominal - v_mr, 0) / 100 * v_bal * v_left, 2);
    END IF;
    v_inst := COALESCE(t.instalment_amount, v_bal * (t.rate_nominal + COALESCE(t.initial_repayment_pct, 0)) / 100 / 12);
    FOR v_o IN SELECT x FROM jsonb_array_elements(p -> 'offers') x LOOP
        v_h := COALESCE(immo_p4_num(v_o, 'fixed_years'), 10)::integer * 12;
        v_r := COALESCE(immo_p4_num(v_o, 'rate_pct'), 0); v_fee := COALESCE(immo_p4_num(v_o, 'fee_amount'), 0);
        v_b := v_bal; v_ti := 0;
        v_inst := v_bal * (v_r + COALESCE(immo_p4_num(v_o, 'repayment_pct'), COALESCE(t.initial_repayment_pct, 0))) / 100 / 12;
        FOR v_m IN 1 .. v_h LOOP EXIT WHEN v_b <= 0.005; v_i := v_b * v_r / 100 / 12; v_ti := v_ti + v_i; v_b := v_b - LEAST(GREATEST(v_inst - v_i, 0), v_b); END LOOP;
        -- Vergleich: Weiterlaufen zum bisherigen Zins mit der bisherigen Rate über denselben Zeitraum
        v_sb := v_bal; v_stay := 0;
        FOR v_m IN 1 .. v_h LOOP EXIT WHEN v_sb <= 0.005; v_i := v_sb * t.rate_nominal / 100 / 12; v_stay := v_stay + v_i;
            v_sb := v_sb - LEAST(GREATEST(COALESCE(t.instalment_amount, v_bal * (t.rate_nominal + COALESCE(t.initial_repayment_pct, 0)) / 100 / 12) - v_i, 0), v_sb); END LOOP;
        v_rows := v_rows || jsonb_build_object('name', v_o ->> 'name', 'rate_pct', v_r, 'fixed_years', v_h / 12, 'instalment_monthly', round(v_inst, 2), 'interest_over_fixation', round(v_ti, 2), 'fee_amount', v_fee,
            'remaining_debt_at_end', round(GREATEST(v_b, 0), 2), 'stay_interest_same_period', round(v_stay, 2), 'stay_remaining_debt', round(GREATEST(v_sb, 0), 2),
            'saving_before_prepayment', round(v_stay - v_ti - v_fee, 2), 'saving_after_prepayment_estimate', round(v_stay - v_ti - v_fee - v_est, 2));
    END LOOP;
    IF immo_pj_bool(p, 'save', false) THEN
        INSERT INTO loan_prepayment_estimates_immo (loan_id, estimated_on, repay_on, method_code, amount, interest_used_pct, interest_source, is_binding, note)
        VALUES (v_id, CURRENT_DATE, v_on, 'margin_damage', v_est, v_mr, v_rtype, false, 'Unverbindliche Schätzung, Bankbescheid maßgeblich') RETURNING id INTO v_eid;
    END IF;
    RETURN immo_ok(jsonb_build_object('loan_id', v_id, 'switch_on', v_on, 'balance', v_bal, 'current_rate_pct', t.rate_nominal, 'fixed_rate_until', t.fixed_rate_until, 'market_rate_type', v_rtype,
        'market_rate_pct', v_mr, 'market_rate_date', v_mrd, 'prepayment_estimate', jsonb_build_object('amount', v_est, 'is_binding', false, 'note', 'Unverbindliche Schätzung (Zinsmargenschaden ohne Abzinsung), Bankbescheid maßgeblich'),
        'estimate_id', v_eid, 'offers', v_rows, 'warnings', v_warn));
END
$$;

-- Darlehensübersicht über das Portfolio
CREATE OR REPLACE FUNCTION immo_loans_overview(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_on date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE);
    v_own integer := immo_pj_int(p, 'owner_id');
    v_rows jsonb; v_tot numeric;
BEGIN
    SELECT COALESCE(jsonb_agg(x ORDER BY (x ->> 'loan_id')::integer), '[]'::jsonb), COALESCE(SUM((x ->> 'balance')::numeric), 0) INTO v_rows, v_tot FROM (
        SELECT jsonb_build_object('loan_id', l.contract_id, 'title', c.title, 'owner_id', c.owner_id, 'loan_type_code', l.loan_type_code, 'direction', c.contract_type_code, 'nominal_amount', l.nominal_amount,
               'balance', COALESCE((immo_loan_balance(l.contract_id, v_on) ->> 'balance')::numeric, 0), 'rate_nominal', t.rate_nominal, 'fixed_rate_until', t.fixed_rate_until, 'instalment_amount', t.instalment_amount) AS x
          FROM loans_immo l JOIN contracts_immo c ON c.id = l.contract_id LEFT JOIN LATERAL immo_p4_loan_term(l.contract_id, v_on) t ON t.id IS NOT NULL
         WHERE (c.valid_to IS NULL OR c.valid_to >= v_on) AND (v_own IS NULL OR c.owner_id = v_own)) q;
    RETURN immo_ok(jsonb_build_object('on', v_on, 'count', jsonb_array_length(v_rows), 'total_balance', round(v_tot, 2), 'loans', v_rows));
END
$$;

-- B  Grundbuch und Belastungen --------------------------------------------------------------------------------------------

-- Grundbuchblätter, Flurstücke, Eintragungen und Belastungen eines Grundstücks oder Blatts (lesen)
CREATE OR REPLACE FUNCTION immo_land_register_read(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_sheet integer := immo_pj_int(p, 'sheet_id');
    v_plot integer := immo_pj_int(p, 'plot_id');
    v_on date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE);
    v_ids integer[];
BEGIN
    IF v_sheet IS NULL AND v_plot IS NULL THEN PERFORM immo_raise('param', 'Grundbuchblatt oder Grundstück erforderlich', jsonb_build_object('field', 'sheet_id')); END IF;
    IF v_sheet IS NOT NULL THEN v_ids := ARRAY[v_sheet];
    ELSE
        SELECT array_agg(DISTINCT s.id) INTO v_ids FROM land_register_sheets_immo s
         WHERE s.id IN (SELECT pc.sheet_id FROM land_register_parcels_immo pc WHERE pc.id IN (SELECT ao.parcel_id FROM acquisition_objects_immo ao WHERE ao.plot_id = v_plot AND ao.parcel_id IS NOT NULL))
            OR s.id IN (SELECT en.sheet_id FROM land_register_entries_immo en JOIN encumbrances_immo e ON e.land_register_entry_id = en.id WHERE e.plot_id = v_plot);
    END IF;
    RETURN immo_ok(jsonb_build_object('on', v_on,
        'sheets', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', s.id, 'court_name', s.court_name, 'cadastral_district', s.cadastral_district, 'sheet_no', s.sheet_no, 'as_of_date', s.as_of_date,
            'parcels', (SELECT COALESCE(jsonb_agg(jsonb_build_object('parcel_id', pc.parcel_id, 'bv_no', pc.bv_no, 'area_m2', pc.area_m2, 'land_use_text', pc.land_use_text) ORDER BY pc.bv_no, pc.id), '[]'::jsonb)
                          FROM land_register_parcels_immo pc WHERE pc.sheet_id = s.id AND (pc.valid_to IS NULL OR pc.valid_to >= v_on)),
            'entries', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', en.id, 'section_code', en.section_code, 'entry_no', en.entry_no, 'entry_type_code', en.entry_type_code, 'status_code', en.status_code,
                          'holder_text', en.holder_text, 'amount', en.amount, 'interest_rate', en.interest_rate, 'rank_no', en.rank_no, 'description', en.description) ORDER BY en.section_code, en.entry_no), '[]'::jsonb)
                          FROM land_register_entries_immo en WHERE en.sheet_id = s.id AND (en.valid_to IS NULL OR en.valid_to >= v_on))) ORDER BY s.id), '[]'::jsonb)
                    FROM land_register_sheets_immo s WHERE s.id = ANY (COALESCE(v_ids, ARRAY[]::integer[]))),
        'encumbrances', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', e.id, 'encumbrance_type_code', e.encumbrance_type_code, 'title', e.title, 'annual_amount', e.annual_amount, 'one_time_amount', e.one_time_amount,
                           'value_effect_amount', e.value_effect_amount, 'valid_from', e.valid_from, 'valid_to', e.valid_to) ORDER BY e.id), '[]'::jsonb)
                           FROM encumbrances_immo e WHERE (v_plot IS NULL OR e.plot_id = v_plot) AND (e.valid_to IS NULL OR e.valid_to >= v_on)),
        'collaterals', (SELECT COALESCE(jsonb_agg(jsonb_build_object('loan_id', c.loan_id, 'collateral_type_code', c.collateral_type_code, 'secured_amount', c.secured_amount, 'land_register_entry_id', c.land_register_entry_id) ORDER BY c.id), '[]'::jsonb)
                          FROM loan_collaterals_immo c WHERE c.land_register_entry_id IN (SELECT en.id FROM land_register_entries_immo en WHERE en.sheet_id = ANY (COALESCE(v_ids, ARRAY[]::integer[]))))));
END
$$;

-- C  Erhaltungsaufwand § 82b EStDV ------------------------------------------------------------------------------------

-- Jahresbetrag eines Erhaltungsaufwands: sofort abziehbar im Zahlungsjahr (§ 11 EStG), verteilt gleichmäßig auf 2 bis 5 Jahre ab dem Jahr der Zahlung (§ 82b EStDV)
CREATE OR REPLACE FUNCTION immo_p4_expenditure_year(p_id integer, p_year integer) RETURNS numeric LANGUAGE plpgsql STABLE AS $$
DECLARE c capital_expenditures_immo%ROWTYPE; v_pay integer; v_n integer;
BEGIN
    SELECT * INTO c FROM capital_expenditures_immo WHERE id = p_id;
    IF NOT FOUND OR COALESCE(c.is_planned, false) OR c.amount_net IS NULL THEN RETURN 0; END IF;
    v_pay := EXTRACT(year FROM COALESCE(c.paid_on, c.invoice_date, c.performed_to, c.performed_from))::integer;
    IF v_pay IS NULL THEN RETURN 0; END IF;
    IF c.class_code = 'immediate_deduction' THEN RETURN CASE WHEN p_year = v_pay THEN c.amount_net ELSE 0 END; END IF;
    IF c.class_code = 'distributed_82b' THEN
        v_n := COALESCE(c.distribution_years, 5);
        IF p_year BETWEEN COALESCE(c.distribution_start_year, v_pay) AND COALESCE(c.distribution_start_year, v_pay) + v_n - 1 THEN RETURN round(c.amount_net / v_n, 2); END IF;
    END IF;
    RETURN 0;
END
$$;

-- Verteilung nach § 82b festlegen und Plan ausgeben. Nutzlast: {expenditure_id, distribution_years (2 bis 5), start_year?}. Nur für Erhaltungsaufwand an Wohngebäuden zulässig; dies prüft der Benutzer.
CREATE OR REPLACE FUNCTION immo_expenditure_distribute(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'expenditure_id');
    v_n integer := immo_pj_int(p, 'distribution_years');
    c capital_expenditures_immo%ROWTYPE; v_y0 integer; v_plan jsonb;
BEGIN
    SELECT * INTO c FROM capital_expenditures_immo WHERE id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('expenditure_not_found', 'Aufwand nicht gefunden', jsonb_build_object('expenditure_id', v_id)); END IF;
    IF v_n IS NULL OR v_n NOT BETWEEN 2 AND 5 THEN PERFORM immo_raise('param', 'Die Verteilung ist auf 2 bis 5 Jahre beschränkt (§ 82b EStDV)', jsonb_build_object('distribution_years', v_n)); END IF;
    IF c.amount_net IS NULL THEN PERFORM immo_raise('param', 'Der Nettobetrag fehlt', jsonb_build_object('expenditure_id', v_id)); END IF;
    v_y0 := COALESCE(immo_pj_int(p, 'start_year'), EXTRACT(year FROM COALESCE(c.paid_on, c.invoice_date, c.performed_to, CURRENT_DATE))::integer);
    UPDATE capital_expenditures_immo SET class_code = 'distributed_82b', distribution_years = v_n, distribution_start_year = v_y0 WHERE id = v_id;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('year', y, 'amount', immo_p4_expenditure_year(v_id, y)) ORDER BY y), '[]'::jsonb) INTO v_plan FROM generate_series(v_y0, v_y0 + v_n - 1) y;
    RETURN immo_ok(jsonb_build_object('expenditure_id', v_id, 'distribution_years', v_n, 'start_year', v_y0, 'plan', v_plan, 'sum', round(c.amount_net, 2)));
END
$$;

-- D  Anlage-V-Zuarbeit, Steuerlauf, AfA-Lauf ---------------------------------------------------------------------------

-- Zuarbeit Anlage V je Eigentümer und Jahr (optional je Gebäude). Beträge je Gruppe der Anlage V; Zeilennummern kommen aus tax_form_lines_immo
-- (jahresabhängig als Daten), fehlen sie, steht die Gruppe unter missing_lines. Einnahmen nach Zufluss (Zahlungsverteilung mit Steuerjahr), AfA aus den Abschreibungsbasen,
-- Schuldzinsen aus den Darlehen (nur abziehbarer Anteil), Erhaltungsaufwand nach § 11 EStG und § 82b EStDV, Grundsteuer aus gezahlten Raten.
CREATE OR REPLACE FUNCTION immo_tax_annex_v(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_own integer := immo_pj_int(p, 'owner_id');
    v_yr  integer := immo_pj_int(p, 'tax_year');
    v_bld integer := immo_pj_int(p, 'building_id');
    v_g   jsonb := '{}'::jsonb; v_k text; v_a numeric; v_rows jsonb; v_miss jsonb := '[]'::jsonb; v_warn jsonb := '[]'::jsonb; v_inc numeric; v_cost numeric; v_l record; v_di jsonb; v_dep jsonb; v_form text := 'anlage_v';
BEGIN
    IF v_own IS NULL OR v_yr IS NULL OR v_yr NOT BETWEEN 1990 AND 2200 THEN PERFORM immo_raise('param', 'Eigentümer und Steuerjahr sind erforderlich', jsonb_build_object('field', 'owner_id')); END IF;
    IF NOT EXISTS (SELECT 1 FROM owners_immo WHERE id = v_own) THEN PERFORM immo_raise('owner_not_found', 'Eigentümer nicht gefunden', jsonb_build_object('owner_id', v_own)); END IF;
    -- Einnahmen und sonstige Kosten aus der Zahlungsverteilung; die berechneten Gruppen werden unten ersetzt
    FOR v_k, v_a IN
        SELECT pc.tax_group_code, SUM(pa.amount) FROM payment_allocations_immo pa JOIN payments_immo py ON py.id = pa.payment_id LEFT JOIN charges_immo ch ON ch.id = pa.charge_id
          JOIN pl_categories_immo pc ON pc.code = COALESCE(pa.pl_category_code, (SELECT k.pl_category_code FROM charge_kinds_immo k WHERE k.code = ch.charge_kind_code))
         WHERE py.owner_id = v_own AND COALESCE(pa.tax_year, EXTRACT(year FROM py.transdate)::integer) = v_yr AND pa.reversed_at IS NULL AND py.reversed_at IS NULL AND pc.tax_group_code IS NOT NULL
           AND pc.code NOT IN ('maintenance_expense', 'maintenance_distributed', 'interest_expense', 'property_tax_expense', 'depreciation_expense', 'financing_cost_expense')
           AND (v_bld IS NULL OR ch.building_id = v_bld)
         GROUP BY pc.tax_group_code
    LOOP
        v_g := v_g || jsonb_build_object(v_k, COALESCE((v_g ->> v_k)::numeric, 0) + v_a);
    END LOOP;
    -- AfA
    IF v_bld IS NULL THEN v_dep := immo_depreciation_year('owner', v_own, v_yr); ELSE v_dep := immo_depreciation_year('building', v_bld, v_yr); END IF;
    v_g := v_g || jsonb_build_object('av_cost_depreciation', (v_dep ->> 'total')::numeric);
    v_warn := v_warn || COALESCE(v_dep -> 'warnings', '[]'::jsonb);
    -- Schuldzinsen und Geldbeschaffungskosten: nur der abziehbare Anteil
    v_inc := 0; v_cost := 0;
    FOR v_l IN SELECT l.contract_id FROM loans_immo l JOIN contracts_immo c ON c.id = l.contract_id WHERE c.owner_id = v_own AND c.contract_type_code = 'loan_in' ORDER BY 1 LOOP
        v_di := immo_loan_interest_year(v_l.contract_id, v_yr, 'auto');
        IF v_bld IS NULL THEN
            v_inc := v_inc + COALESCE((v_di ->> 'deductible_total')::numeric, 0);
        ELSE
            v_inc := v_inc + COALESCE((SELECT SUM((o ->> 'deductible_interest')::numeric) FROM jsonb_array_elements(COALESCE(v_di -> 'by_object', '[]'::jsonb)) o WHERE (o ->> 'building_id')::integer = v_bld), 0);
        END IF;
        v_cost := v_cost + COALESCE((SELECT SUM((f ->> 'deductible_year')::numeric) FROM jsonb_array_elements(COALESCE(v_di -> 'fees', '[]'::jsonb)) f WHERE f ->> 'deductible_year' IS NOT NULL), 0);
        v_warn := v_warn || COALESCE(v_di -> 'warnings', '[]'::jsonb);
    END LOOP;
    v_g := v_g || jsonb_build_object('av_cost_interest', round(v_inc, 2), 'av_cost_financing', round(v_cost, 2));
    -- Erhaltungsaufwand
    v_g := v_g || jsonb_build_object(
        'av_cost_maintenance', COALESCE((SELECT SUM(immo_p4_expenditure_year(c.id, v_yr)) FROM capital_expenditures_immo c WHERE c.owner_id = v_own AND c.class_code = 'immediate_deduction' AND (v_bld IS NULL OR c.building_id = v_bld)), 0),
        'av_cost_distributed', COALESCE((SELECT SUM(immo_p4_expenditure_year(c.id, v_yr)) FROM capital_expenditures_immo c WHERE c.owner_id = v_own AND c.class_code = 'distributed_82b' AND (v_bld IS NULL OR c.building_id = v_bld)), 0));
    -- Grundsteuer (gezahlte Raten)
    IF v_bld IS NULL THEN
        v_g := v_g || jsonb_build_object('av_cost_property_tax', COALESCE((SELECT SUM(COALESCE(i.paid_amount, i.amount)) FROM property_tax_installments_immo i JOIN property_tax_assessments_immo a ON a.id = i.assessment_id
                                                                               WHERE a.owner_id = v_own AND EXTRACT(year FROM COALESCE(i.paid_on, i.due_on)) = v_yr), 0));
    ELSE
        v_warn := v_warn || jsonb_build_object('code', 'PROPERTY_TAX_OWNER_LEVEL', 'text', 'Grundsteuer wird nur je Eigentümer ausgewiesen, nicht je Gebäude');
    END IF;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('group_code', g.code, 'name', g.name, 'amount', round(COALESCE((v_g ->> g.code)::numeric, 0), 2),
              'line_no', (SELECT l.line_no FROM tax_form_lines_immo l WHERE l.form_code = v_form AND l.tax_year = v_yr AND l.group_code = g.code ORDER BY l.id LIMIT 1),
              'is_income', g.code LIKE 'av\_income%') ORDER BY g.sort), '[]'::jsonb) INTO v_rows FROM tax_form_groups_immo g WHERE g.form_code = v_form AND g.active;
    SELECT COALESCE(jsonb_agg(x ->> 'group_code'), '[]'::jsonb) INTO v_miss FROM jsonb_array_elements(v_rows) x WHERE x ->> 'line_no' IS NULL AND (x ->> 'amount')::numeric <> 0;
    SELECT COALESCE(SUM((x ->> 'amount')::numeric) FILTER (WHERE (x ->> 'is_income')::boolean), 0), COALESCE(SUM((x ->> 'amount')::numeric) FILTER (WHERE NOT (x ->> 'is_income')::boolean), 0) INTO v_inc, v_cost FROM jsonb_array_elements(v_rows) x;
    RETURN immo_ok(jsonb_build_object('owner_id', v_own, 'tax_year', v_yr, 'building_id', v_bld, 'lines', v_rows, 'income_total', round(v_inc, 2), 'costs_total', round(v_cost, 2), 'result', round(v_inc - v_cost, 2),
        'missing_lines', v_miss, 'warnings', v_warn, 'note', 'Zuarbeit, kein Steuerbescheid. Zeilennummern je Jahr als Daten, Plausibilitätsprüfung durch den Steuerberater.'));
END
$$;

-- Steuerlauf: speichert die Anlage-V-Zuarbeit als Lauf (tax_form_runs) mit den Zeilenbeträgen, soweit Zeilennummern als Daten vorhanden sind
CREATE OR REPLACE FUNCTION immo_tax_form_calculate(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_own integer := immo_pj_int(p, 'owner_id');
    v_yr  integer := immo_pj_int(p, 'tax_year');
    v_a   jsonb; v_ty integer; v_run integer; v_n integer := 0; x jsonb; v_grp text;
BEGIN
    v_a := immo_tax_annex_v(jsonb_build_object('owner_id', v_own, 'tax_year', v_yr));
    -- Das Steuerjahr hängt an der ersten Gruppe des Formulars (das Modell kennt keine Gruppe für das ganze Formular)
    SELECT code INTO v_grp FROM tax_form_groups_immo WHERE form_code = 'anlage_v' AND active ORDER BY sort LIMIT 1;
    SELECT id INTO v_ty FROM tax_years_immo WHERE owner_id = v_own AND tax_year = v_yr AND form_group_code = v_grp ORDER BY version_no DESC NULLS LAST, id DESC LIMIT 1;
    IF v_ty IS NULL THEN
        INSERT INTO tax_years_immo (owner_id, tax_year, form_group_code, status_code) VALUES (v_own, v_yr, v_grp, (SELECT code FROM tax_year_statuses_immo ORDER BY sort LIMIT 1)) RETURNING id INTO v_ty;
    END IF;
    IF EXISTS (SELECT 1 FROM tax_years_immo t JOIN tax_year_statuses_immo s ON s.code = t.status_code WHERE t.id = v_ty AND s.code IN ('locked', 'filed')) THEN
        PERFORM immo_raise('tax_year_finalized', 'Das Steuerjahr ist abgeschlossen', jsonb_build_object('owner_id', v_own, 'tax_year', v_yr));
    END IF;
    INSERT INTO tax_form_runs_immo (tax_year_id, form_year, state_hash, status_code, note) VALUES (v_ty, v_yr, md5(v_a::text), 'prepared', 'Anlage V Zuarbeit') RETURNING id INTO v_run;
    FOR x IN SELECT e FROM jsonb_array_elements(v_a -> 'lines') e WHERE e ->> 'line_no' IS NOT NULL LOOP
        INSERT INTO tax_form_results_immo (run_id, line_id, amount, derived_from)
        SELECT v_run, l.id, (x ->> 'amount')::numeric, jsonb_build_object('group_code', x ->> 'group_code') FROM tax_form_lines_immo l WHERE l.form_code = 'anlage_v' AND l.tax_year = v_yr AND l.group_code = x ->> 'group_code' ORDER BY l.id LIMIT 1;
        v_n := v_n + 1;
    END LOOP;
    RETURN immo_ok(jsonb_build_object('run_id', v_run, 'tax_year_id', v_ty, 'lines_written', v_n, 'annex', v_a));
END
$$;

-- AfA-Lauf eines Eigentümers und Jahres. Mit lock=true werden die Jahresbeträge festgeschrieben (danach unveränderlich)
CREATE OR REPLACE FUNCTION immo_depreciation_run(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_own integer := immo_pj_int(p, 'owner_id');
    v_yr  integer := immo_pj_int(p, 'tax_year');
    v_lock boolean := immo_pj_bool(p, 'lock', false);
    v_r jsonb; l jsonb; v_n integer := 0;
BEGIN
    IF v_own IS NULL OR v_yr IS NULL THEN PERFORM immo_raise('param', 'Eigentümer und Steuerjahr sind erforderlich', jsonb_build_object('field', 'owner_id')); END IF;
    v_r := immo_depreciation_year('owner', v_own, v_yr);
    IF v_lock THEN
        FOR l IN SELECT x FROM jsonb_array_elements(v_r -> 'lines') x LOOP
            IF NOT EXISTS (SELECT 1 FROM depreciation_entries_immo e WHERE e.base_id = (l ->> 'base_id')::integer AND e.tax_year = v_yr AND e.is_final) THEN
                PERFORM immo_depreciation_lock_year((l ->> 'base_id')::integer, v_yr, NULL); v_n := v_n + 1;
            END IF;
        END LOOP;
    END IF;
    RETURN immo_ok(v_r || jsonb_build_object('locked', v_lock, 'locked_now', v_n));
END
$$;

-- E  Finanz-Dashboard -------------------------------------------------------------------------------------------------

-- Kennzahlen des Portfolios eines Eigentümers (oder aller): Schulden, Zinsen des Jahres, Zinsbindungs-Radar, 15-Prozent-Überwachung, Beleihungsauslauf gegen kpi.ltv_warn_pct
CREATE OR REPLACE FUNCTION immo_finance_dashboard(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_own integer := immo_pj_int(p, 'owner_id');
    v_on  date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE);
    v_ov  jsonb; v_rd jsonb; v_int numeric := 0; v_l record; v_val numeric; v_ltv numeric; v_warn numeric; v_ank jsonb;
BEGIN
    v_ov := immo_loans_overview(jsonb_build_object('owner_id', v_own, 'on', v_on));
    v_rd := immo_loan_fix_radar(jsonb_build_object('owner_id', v_own, 'on', v_on, 'months', 12));
    FOR v_l IN SELECT l.contract_id FROM loans_immo l JOIN contracts_immo c ON c.id = l.contract_id WHERE c.contract_type_code = 'loan_in' AND (v_own IS NULL OR c.owner_id = v_own) LOOP
        v_int := v_int + COALESCE((immo_loan_interest_year(v_l.contract_id, EXTRACT(year FROM v_on)::integer, 'auto') ->> 'interest_total')::numeric, 0);
    END LOOP;
    SELECT COALESCE(SUM(a.purchase_price), 0) INTO v_val FROM acquisitions_immo a WHERE (v_own IS NULL OR a.owner_id = v_own) AND COALESCE(a.status_code, '') <> 'cancelled';
    v_ltv := CASE WHEN v_val > 0 THEN round((v_ov ->> 'total_balance')::numeric / v_val * 100, 2) END;
    v_warn := immo_p4_pnum('kpi.ltv_warn_pct', v_on, v_own);
    SELECT jsonb_build_object('watching', COUNT(*) FILTER (WHERE w.status_code = 'watching'), 'near_limit', COUNT(*) FILTER (WHERE w.status_code = 'near_limit'), 'exceeded', COUNT(*) FILTER (WHERE w.status_code = 'exceeded'))
      INTO v_ank FROM ank_watches_immo w JOIN acquisitions_immo a ON a.id = w.acquisition_id WHERE v_own IS NULL OR a.owner_id = v_own;
    RETURN immo_ok(jsonb_build_object('on', v_on, 'owner_id', v_own, 'loans_count', v_ov -> 'count', 'total_debt', v_ov -> 'total_balance', 'interest_this_year', round(v_int, 2),
        'purchase_value_total', v_val, 'ltv_pct', v_ltv, 'ltv_warn_pct', v_warn, 'ltv_warning', COALESCE(v_ltv > v_warn, false),
        'fix_radar_count', v_rd -> 'count', 'fix_radar', v_rd -> 'loans', 'ank_watches', v_ank));
END
$$;

COMMENT ON FUNCTION immo_p4_loan_term(integer, date) IS 'Gültiger Konditionsabschnitt eines Darlehens zum Stichtag';
COMMENT ON FUNCTION immo_loan_special_window(jsonb) IS 'Immo: Sondertilgungsfenster (Rahmen je Kalender- oder Darlehensjahr, genutzt, Rest, Kosten)';
COMMENT ON FUNCTION immo_loan_status(jsonb) IS 'Immo: Status eines Darlehens (Restschuld, Konditionen, Zinsbindung, Sondertilgung, Sicherheiten, Objektanteile)';
COMMENT ON FUNCTION immo_loan_fix_radar(jsonb) IS 'Immo: Zinsbindungs-Radar (N-12), Darlehen mit Zinsbindungsende in den nächsten Monaten';
COMMENT ON FUNCTION immo_loan_refinance_compare(jsonb) IS 'Immo: Umschuldungs- und Anschlussvergleich mit Marktzins-Zeitreihe und unverbindlicher Vorfälligkeitsschätzung';
COMMENT ON FUNCTION immo_loans_overview(jsonb) IS 'Immo: Darlehensübersicht des Portfolios';
COMMENT ON FUNCTION immo_land_register_read(jsonb) IS 'Immo: Grundbuchblätter, Eintragungen, Belastungen und Sicherheiten (lesen)';
COMMENT ON FUNCTION immo_p4_expenditure_year(integer, integer) IS 'Jahresbetrag eines Erhaltungsaufwands (sofort oder verteilt nach § 82b EStDV)';
COMMENT ON FUNCTION immo_expenditure_distribute(jsonb) IS 'Immo: Erhaltungsaufwand auf 2 bis 5 Jahre verteilen (§ 82b EStDV)';
COMMENT ON FUNCTION immo_tax_annex_v(jsonb) IS 'Immo: Anlage-V-Zuarbeit je Eigentümer und Jahr, Zeilenzuordnung aus Daten';
COMMENT ON FUNCTION immo_tax_form_calculate(jsonb) IS 'Immo: speichert die Anlage-V-Zuarbeit als Steuerlauf';
COMMENT ON FUNCTION immo_depreciation_run(jsonb) IS 'Immo: AfA-Lauf eines Eigentümers und Jahres, optional mit Festschreibung';
COMMENT ON FUNCTION immo_finance_dashboard(jsonb) IS 'Immo: Finanz-Dashboard (Schulden, Zinsen, Zinsbindungs-Radar, 15-Prozent-Überwachung, Beleihungsauslauf)';
