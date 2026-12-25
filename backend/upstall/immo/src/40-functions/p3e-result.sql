-- ============================================================================
-- Paket 3 (Teil e): Ergebnisrechnung, Gewinnanzeige, Liquidität, Kautionsprüfung, Eigentümerabrechnung, Verwalterhonorar, Rücklagen, Forderungen
-- Entwurfsentscheidungen:
--   * immo_pl rechnet je Grundlage aus genau EINER Quelle je Geschäftsvorfall: Ist = Zuordnungen der Zahlungen (Geldfluss, Steuerjahr nach
--     Zehn-Tage-Regel), Soll = Sollstellungen (Leistungszeitraum). Manuelle Posten (pl_entries_immo) und Belegbuchungen (pl_bookings_immo)
--     kommen dazu; Belegbuchungen, deren Hauptbuchbeleg schon aus einer Zahlung stammt, werden nicht doppelt gezählt (Regel PL-DOUBLE-COUNT).
--   * Gewinn = Summe der Ertragsarten minus Summe der Aufwandsarten mit shows_in_profit; Durchlaufposten (is_pass_through) bleiben enthalten
--     und werden zusätzlich ausgewiesen; Kennzahlen (is_kpi_only) und Bilanzposten bleiben draußen.
--   * Die Gewinnanzeige ruft immo_pl und liefert dieselbe Summe (kein zweiter Rechenweg).
-- ============================================================================

-- Zeilen der Ergebnisrechnung je Quelle: (Kategorie, Betrag netto, Quelle)
CREATE OR REPLACE FUNCTION immo_p3_pl_rows(p_owner_id integer, p_building_id integer, p_from date, p_to date, p_basis text) RETURNS TABLE (category_code text, amount numeric, source text) LANGUAGE plpgsql STABLE AS $$
DECLARE v_year_mode boolean; v_ten boolean;
BEGIN
    v_ten := COALESCE((SELECT l.apply_ten_day_rule FROM ledger_settings_immo l WHERE l.owner_id = p_owner_id AND l.valid_from <= p_to AND (l.valid_to IS NULL OR l.valid_to >= p_from) ORDER BY l.valid_from DESC LIMIT 1), true);
    v_year_mode := v_ten AND p_from = make_date(extract(year FROM p_from)::integer, 1, 1) AND p_to = make_date(extract(year FROM p_from)::integer, 12, 31);
    IF p_basis = 'cash' THEN
        RETURN QUERY
        SELECT a.pl_category_code, CASE WHEN p.direction_code = 'expense' THEN a.net_amount ELSE a.net_amount END, 'payment'::text
          FROM payment_allocations_immo a JOIN payments_immo p ON p.id = a.payment_id LEFT JOIN charges_immo ch ON ch.id = a.charge_id
         WHERE p.owner_id = p_owner_id AND p.status_code <> 'reversed' AND a.reversed_at IS NULL AND a.pl_category_code IS NOT NULL AND p.source_code <> 'write_off'
           AND (p_building_id IS NULL OR ch.building_id = p_building_id)
           AND CASE WHEN v_year_mode THEN a.tax_year = extract(year FROM p_from)::integer ELSE p.transdate BETWEEN p_from AND p_to END;
    ELSE
        RETURN QUERY
        SELECT ch.pl_category_code, COALESCE(ch.net_amount, ch.gross_amount), 'charge'::text
          FROM charges_immo ch
         WHERE ch.owner_id = p_owner_id AND ch.pl_category_code IS NOT NULL AND ch.status_code <> 'cancelled' AND ch.cancelled_at IS NULL
           AND ch.period_from BETWEEN p_from AND p_to AND (p_building_id IS NULL OR ch.building_id = p_building_id);
        -- stornierte Paare heben sich selbst auf; Gegen-Sollstellungen stehen mit Status cancelled außerhalb
    END IF;
    RETURN QUERY
    SELECT e.category_code, COALESCE(e.amount_net, e.amount_gross) * COALESCE(e.owner_share_pct, 100) / 100, 'entry'::text
      FROM pl_entries_immo e
     WHERE e.owner_id = p_owner_id AND (p_building_id IS NULL OR e.building_id = p_building_id)
       AND CASE WHEN p_basis = 'cash' THEN COALESCE(e.cash_date, e.period_from) BETWEEN p_from AND p_to ELSE e.period_from BETWEEN p_from AND p_to END;
    RETURN QUERY
    SELECT b.category_code, COALESCE(b.amount_net, b.amount_gross) * COALESCE(b.share_pct, 100) / 100, 'booking'::text
      FROM pl_bookings_immo b
     WHERE b.owner_id = p_owner_id AND NOT COALESCE(b.is_excluded, false) AND (p_building_id IS NULL OR b.building_id = p_building_id)
       AND (b.gl_id IS NULL OR NOT EXISTS (SELECT 1 FROM payments_immo px WHERE px.gl_id = b.gl_id AND px.status_code <> 'reversed'))
       AND CASE WHEN p_basis = 'cash' THEN COALESCE(b.cash_date, b.period_from) BETWEEN p_from AND p_to ELSE COALESCE(b.period_from, b.cash_date) BETWEEN p_from AND p_to END;
    -- Schuldzinsen aus den Darlehen (Quelle: immo_loan_interest_year), nie zusätzlich zu manuellen Posten, Belegbuchungen oder Zahlungen derselben Kategorie
    RETURN QUERY SELECT x.category_code, x.amount, x.source FROM immo_p3_loan_interest_rows(p_owner_id, p_building_id, p_from, p_to) x;
END
$$;

-- Schuldzinsen aus Darlehen je Objektanteil als Zeilen der Ergebnisrechnung. Quelle ist immo_loan_interest_year (Bankbescheinigung vor Zahlungen vor Plan),
-- der abziehbare Anteil je Objekt, zeitanteilig auf den Zeitraum. Vorrang haben manuelle Posten (pl_entries_immo), Belegbuchungen (pl_bookings_immo) und
-- Zahlungszuordnungen derselben Kategorie im Zeitraum und für dasselbe Haus (oder ohne Hausbezug): dort entfällt die automatische Zeile (keine Doppelzählung).
CREATE OR REPLACE FUNCTION immo_p3_loan_interest_rows(p_owner_id integer, p_building_id integer, p_from date, p_to date) RETURNS TABLE (category_code text, amount numeric, source text) LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_cat text; l record; o jsonb; v_y integer; v_di jsonb; v_f numeric; v_b integer; v_y0 date; v_y1 date;
BEGIN
    SELECT c.code INTO v_cat FROM pl_categories_immo c WHERE c.tax_group_code = 'av_cost_interest' AND c.direction_code = 'expense' ORDER BY c.sort, c.code LIMIT 1;
    IF v_cat IS NULL THEN RETURN; END IF;
    FOR l IN SELECT ln.contract_id FROM loans_immo ln JOIN contracts_immo c ON c.id = ln.contract_id
              WHERE c.owner_id = p_owner_id AND c.contract_type_code = 'loan_in' AND c.valid_from <= p_to AND (c.valid_to IS NULL OR c.valid_to >= p_from) ORDER BY 1 LOOP
        FOR v_y IN EXTRACT(year FROM p_from)::integer .. EXTRACT(year FROM p_to)::integer LOOP
            v_y0 := make_date(v_y, 1, 1); v_y1 := make_date(v_y, 12, 31);
            v_f := (LEAST(v_y1, p_to) - GREATEST(v_y0, p_from) + 1)::numeric / (v_y1 - v_y0 + 1);
            BEGIN
                v_di := immo_loan_interest_year(l.contract_id, v_y, 'auto');
            EXCEPTION WHEN OTHERS THEN CONTINUE;
            END;
            FOR o IN SELECT value FROM jsonb_array_elements(COALESCE(v_di -> 'by_object', '[]'::jsonb)) LOOP
                v_b := COALESCE((o ->> 'building_id')::integer, (SELECT u.building_id FROM units_immo u WHERE u.id = (o ->> 'unit_id')::integer));
                IF p_building_id IS NOT NULL AND v_b IS DISTINCT FROM p_building_id THEN CONTINUE; END IF;
                IF COALESCE((o ->> 'deductible_interest')::numeric, 0) = 0 THEN CONTINUE; END IF;
                IF EXISTS (SELECT 1 FROM pl_entries_immo e WHERE e.owner_id = p_owner_id AND e.category_code = v_cat AND e.period_from <= LEAST(v_y1, p_to) AND e.period_to >= GREATEST(v_y0, p_from)
                              AND (v_b IS NULL OR (e.building_id IS NULL AND e.unit_id IS NULL AND e.plot_id IS NULL) OR e.building_id = v_b OR e.unit_id IN (SELECT u.id FROM units_immo u WHERE u.building_id = v_b)))
                   OR EXISTS (SELECT 1 FROM pl_bookings_immo b WHERE b.owner_id = p_owner_id AND b.category_code = v_cat AND NOT COALESCE(b.is_excluded, false)
                              AND COALESCE(b.cash_date, b.period_from) BETWEEN GREATEST(v_y0, p_from) AND LEAST(v_y1, p_to)
                              AND (v_b IS NULL OR (b.building_id IS NULL AND b.unit_id IS NULL AND b.plot_id IS NULL) OR b.building_id = v_b OR b.unit_id IN (SELECT u.id FROM units_immo u WHERE u.building_id = v_b)))
                   OR EXISTS (SELECT 1 FROM payment_allocations_immo a JOIN payments_immo p ON p.id = a.payment_id LEFT JOIN charges_immo ch ON ch.id = a.charge_id
                               WHERE p.owner_id = p_owner_id AND p.status_code <> 'reversed' AND a.reversed_at IS NULL AND a.pl_category_code = v_cat
                                 AND p.transdate BETWEEN GREATEST(v_y0, p_from) AND LEAST(v_y1, p_to) AND (v_b IS NULL OR ch.building_id IS NULL OR ch.building_id = v_b)) THEN
                    CONTINUE;
                END IF;
                category_code := v_cat; amount := (o ->> 'deductible_interest')::numeric * v_f; source := 'loan';
                RETURN NEXT;
            END LOOP;
        END LOOP;
    END LOOP;
END
$$;

-- Verdichtung einer Grundlage zu Kategorienzeilen und Summen
CREATE OR REPLACE FUNCTION immo_p3_pl_sum(p_owner_id integer, p_building_id integer, p_from date, p_to date, p_basis text) RETURNS jsonb LANGUAGE sql STABLE AS $$
    WITH r AS (SELECT category_code, sum(amount) AS amount FROM immo_p3_pl_rows(p_owner_id, p_building_id, p_from, p_to, p_basis) GROUP BY category_code),
         j AS (SELECT c.code, c.name, c.direction_code, c.shows_in_profit, c.is_pass_through, c.is_kpi_only, COALESCE(r.amount, 0) AS amount FROM r JOIN pl_categories_immo c ON c.code = r.category_code)
    SELECT jsonb_build_object(
        'lines', COALESCE(jsonb_agg(jsonb_build_object('category_code', code, 'name', name, 'direction', direction_code, 'amount', round(amount, 2), 'pass_through', is_pass_through,
                     'in_profit', shows_in_profit AND NOT is_kpi_only) ORDER BY direction_code DESC, code), '[]'::jsonb),
        'income', COALESCE(round(sum(amount) FILTER (WHERE direction_code = 'income' AND shows_in_profit AND NOT is_kpi_only), 2), 0),
        'expense', COALESCE(round(sum(amount) FILTER (WHERE direction_code = 'expense' AND shows_in_profit AND NOT is_kpi_only), 2), 0),
        'pass_through_income', COALESCE(round(sum(amount) FILTER (WHERE direction_code = 'income' AND is_pass_through), 2), 0),
        'pass_through_expense', COALESCE(round(sum(amount) FILTER (WHERE direction_code = 'expense' AND is_pass_through), 2), 0),
        'profit', COALESCE(round(sum(amount) FILTER (WHERE direction_code = 'income' AND shows_in_profit AND NOT is_kpi_only), 2), 0)
                  - COALESCE(round(sum(amount) FILTER (WHERE direction_code = 'expense' AND shows_in_profit AND NOT is_kpi_only), 2), 0))
      FROM j
$$;

-- Ergebnisrechnung (C12): Grundlage cash (Ist), accrual (Soll) oder both; Vorjahr und Hochrechnung auf Wunsch
CREATE OR REPLACE FUNCTION immo_pl(p_owner_id integer, p_from date, p_to date, p_basis text DEFAULT 'cash', p_building_id integer DEFAULT NULL, p_compare_prev boolean DEFAULT true, p_forecast boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_main jsonb; v_other jsonb; v_prev jsonb; v_fc jsonb; v_basis text := COALESCE(p_basis, 'cash'); v_open numeric; v_today date := CURRENT_DATE; v_ist jsonb;
BEGIN
    IF p_owner_id IS NULL OR p_from IS NULL OR p_to IS NULL OR p_to < p_from THEN PERFORM immo_raise('period_invalid', 'Eigentümer und gültiger Zeitraum sind Pflicht', jsonb_build_object('from', p_from, 'to', p_to)); END IF;
    IF v_basis NOT IN ('cash', 'accrual', 'both') THEN PERFORM immo_raise('param', 'Die Grundlage muss cash, accrual oder both sein', jsonb_build_object('basis', v_basis)); END IF;
    v_main := immo_p3_pl_sum(p_owner_id, p_building_id, p_from, p_to, CASE WHEN v_basis = 'both' THEN 'cash' ELSE v_basis END);
    IF v_basis = 'both' THEN v_other := immo_p3_pl_sum(p_owner_id, p_building_id, p_from, p_to, 'accrual'); END IF;
    IF p_compare_prev THEN
        v_prev := immo_p3_pl_sum(p_owner_id, p_building_id, (p_from - interval '1 year')::date, (p_to - interval '1 year')::date, CASE WHEN v_basis = 'both' THEN 'cash' ELSE v_basis END);
    END IF;
    IF p_forecast AND p_to > v_today THEN
        -- Hochrechnung: Ist bis heute plus noch offene Sollstellungen (netto) mit Fälligkeit im Rest des Zeitraums, getrennt nach Ertrag und Aufwand
        v_ist := immo_p3_pl_sum(p_owner_id, p_building_id, p_from, LEAST(v_today, p_to), 'cash');
        SELECT jsonb_build_object('income', COALESCE(sum(open_net) FILTER (WHERE direction_code = 'income' AND shows), 0), 'expense', COALESCE(sum(open_net) FILTER (WHERE direction_code = 'expense' AND shows), 0))
          INTO v_fc
          FROM (SELECT ch.direction_code, c.shows_in_profit AND NOT c.is_kpi_only AS shows,
                       (ch.gross_amount - COALESCE(ch.allocated_amount, 0)) * CASE WHEN ch.gross_amount = 0 THEN 1 ELSE COALESCE(ch.net_amount, ch.gross_amount) / ch.gross_amount END AS open_net
                  FROM charges_immo ch JOIN pl_categories_immo c ON c.code = ch.pl_category_code
                 WHERE ch.owner_id = p_owner_id AND ch.cancelled_at IS NULL AND ch.status_code IN ('open', 'deferred') AND ch.due_date > v_today AND ch.due_date <= p_to
                   AND (p_building_id IS NULL OR ch.building_id = p_building_id)) q;
        v_fc := jsonb_build_object('ist_to_date', (v_ist ->> 'profit')::numeric, 'expected_income', round((v_fc ->> 'income')::numeric, 2), 'expected_expense', round((v_fc ->> 'expense')::numeric, 2),
                   'profit', round((v_ist ->> 'profit')::numeric + (v_fc ->> 'income')::numeric - (v_fc ->> 'expense')::numeric, 2), 'as_of', v_today);
    END IF;
    RETURN jsonb_build_object('owner_id', p_owner_id, 'building_id', p_building_id, 'from', p_from, 'to', p_to, 'basis', v_basis, 'main', v_main, 'soll', v_other, 'prev_year', v_prev,
        'profit', (v_main ->> 'profit')::numeric, 'income', (v_main ->> 'income')::numeric, 'expense', (v_main ->> 'expense')::numeric,
        'prev_profit', (v_prev ->> 'profit')::numeric, 'forecast', v_fc,
        'landlord_shares', immo_p3_landlord_shares(p_owner_id, p_building_id, p_from, p_to));
END
$$;

-- Vermieteranteile aus festgeschriebenen Betriebskostenabrechnungen im Zeitraum (Leerstand, Eigennutzung, Vorwegabzug, CO2-Anteil des Vermieters, nicht
-- umlagefähige Kosten). Nur Auskunft zur Ergebnisrechnung: die Kosten selbst stehen schon als Aufwand in der Rechnung, die Summe wird nicht zusätzlich gezählt.
-- Quelle: settlement_lines_immo (Empfänger auf Vermieterseite oder Zeilenart Leerstand, Eigentümeranteil, CO2-Vermieter) und settlement_cost_totals_immo (nicht umlagefähig).
CREATE OR REPLACE FUNCTION immo_p3_landlord_shares(p_owner_id integer, p_building_id integer, p_from date, p_to date) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_lines jsonb; v_non jsonb; v_total numeric;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object('line_kind_code', q.line_kind_code, 'name', q.name, 'amount', round(q.amount, 2), 'settlements', q.n) ORDER BY q.line_kind_code), '[]'::jsonb)
      INTO v_lines
      FROM (SELECT l.line_kind_code, lk.name, sum(l.amount) AS amount, count(DISTINCT l.settlement_id) AS n
              FROM settlement_lines_immo l
              JOIN settlements_immo s ON s.id = l.settlement_id
              JOIN settlement_statuses_immo st ON st.code = s.status_code AND st.is_final AND st.is_active_version
              JOIN line_kinds_immo lk ON lk.code = l.line_kind_code
              LEFT JOIN recipient_kinds_immo rk ON rk.code = l.recipient_kind_code
              LEFT JOIN units_immo u ON u.id = l.unit_id
             WHERE s.owner_id = p_owner_id AND s.period_to BETWEEN p_from AND p_to
               AND (COALESCE(rk.is_landlord_side, false) OR l.line_kind_code IN ('vacancy_share', 'owner_share', 'co2_landlord'))
               AND l.settlement_tenant_id IS NULL
               AND (p_building_id IS NULL OR u.building_id = p_building_id)
             GROUP BY l.line_kind_code, lk.name) q;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('cost_type_code', t.cost_type_code, 'amount', round(t.amount, 2)) ORDER BY t.cost_type_code), '[]'::jsonb)
      INTO v_non
      FROM (SELECT c.cost_type_code, sum(c.non_allocable_total) AS amount
              FROM settlement_cost_totals_immo c JOIN settlements_immo s ON s.id = c.settlement_id
              JOIN settlement_statuses_immo st ON st.code = s.status_code AND st.is_final AND st.is_active_version
             WHERE s.owner_id = p_owner_id AND s.period_to BETWEEN p_from AND p_to AND p_building_id IS NULL AND COALESCE(c.non_allocable_total, 0) <> 0
             GROUP BY c.cost_type_code) t;
    SELECT COALESCE(sum((x ->> 'amount')::numeric), 0) INTO v_total FROM (SELECT value AS x FROM jsonb_array_elements(v_lines) UNION ALL SELECT value FROM jsonb_array_elements(v_non)) z;
    RETURN jsonb_build_object('lines', v_lines, 'non_allocable', v_non, 'total', round(v_total, 2), 'counted_in_profit', false,
                              'note', 'Auskunft aus festgeschriebenen Abrechnungen; die Kosten sind bereits als Aufwand enthalten');
END
$$;

-- Gewinnanzeige (C13): Ampel und Vorjahresvergleich, Summe = immo_pl
CREATE OR REPLACE FUNCTION immo_profit_badge(p_owner_id integer, p_year integer DEFAULT NULL, p_building_id integer DEFAULT NULL, p_basis text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_year integer := COALESCE(p_year, extract(year FROM CURRENT_DATE)::integer); v_basis text; pl jsonb; v_profit numeric; v_prev numeric; v_light text; v_delta numeric;
BEGIN
    v_basis := COALESCE(p_basis, (SELECT CASE WHEN l.pl_basis_code = 'accrual' THEN 'accrual' ELSE 'cash' END FROM ledger_settings_immo l WHERE l.owner_id = p_owner_id AND l.valid_from <= make_date(v_year, 12, 31)
                                   AND (l.valid_to IS NULL OR l.valid_to >= make_date(v_year, 1, 1)) ORDER BY l.valid_from DESC LIMIT 1), 'cash');
    pl := immo_pl(p_owner_id, make_date(v_year, 1, 1), make_date(v_year, 12, 31), v_basis, p_building_id, true, v_year >= extract(year FROM CURRENT_DATE)::integer);
    v_profit := (pl ->> 'profit')::numeric;
    v_prev := (pl ->> 'prev_profit')::numeric;
    v_delta := v_profit - COALESCE(v_prev, 0);
    v_light := CASE WHEN v_profit < 0 THEN 'red' WHEN v_prev IS NOT NULL AND v_prev <> 0 AND v_profit < v_prev * 0.9 THEN 'amber' ELSE 'green' END;
    RETURN jsonb_build_object('owner_id', p_owner_id, 'year', v_year, 'basis', v_basis, 'profit', v_profit, 'income', (pl ->> 'income')::numeric, 'expense', (pl ->> 'expense')::numeric,
        'prev_year_profit', v_prev, 'delta', CASE WHEN v_prev IS NULL THEN NULL ELSE v_delta END,
        'delta_pct', CASE WHEN v_prev IS NULL OR v_prev = 0 THEN NULL ELSE round(v_delta / abs(v_prev) * 100, 1) END, 'traffic_light', v_light, 'forecast', pl -> 'forecast');
END
$$;

-- Liquiditätsvorschau (C14): 24 Monate aus offenen und künftigen Sollstellungen sowie erwarteten Einzelposten
CREATE OR REPLACE FUNCTION immo_liquidity_forecast(p_owner_id integer, p_months integer DEFAULT 24, p_from date DEFAULT NULL, p_opening numeric DEFAULT 0) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_start date := date_trunc('month', COALESCE(p_from, CURRENT_DATE))::date; v_rows jsonb; v_cum numeric := p_opening; m record; v_list jsonb := '[]'::jsonb; v_min numeric; v_min_month date;
BEGIN
    IF p_months IS NULL OR p_months < 1 OR p_months > 60 THEN PERFORM immo_raise('param', 'Die Zahl der Monate muss zwischen 1 und 60 liegen', jsonb_build_object('months', p_months)); END IF;
    FOR m IN
        WITH months AS (SELECT (v_start + (g * interval '1 month'))::date AS mon FROM generate_series(0, p_months - 1) g),
             ch AS (SELECT date_trunc('month', GREATEST(c.due_date, v_start))::date AS mon, c.direction_code, c.gross_amount - COALESCE(c.allocated_amount, 0) AS open
                      FROM charges_immo c WHERE c.owner_id = p_owner_id AND c.cancelled_at IS NULL AND c.status_code IN ('open', 'deferred') AND c.gross_amount - COALESCE(c.allocated_amount, 0) <> 0
                       AND c.due_date < (v_start + (p_months * interval '1 month'))::date),
             ex AS (SELECT date_trunc('month', GREATEST(e.expected_on, v_start))::date AS mon, e.flow_code, e.amount FROM expected_cash_items_immo e
                     WHERE e.owner_id = p_owner_id AND e.converted_payment_id IS NULL AND e.expected_on < (v_start + (p_months * interval '1 month'))::date)
        SELECT months.mon,
               COALESCE((SELECT sum(open) FROM ch WHERE ch.mon = months.mon AND ch.direction_code = 'income'), 0) + COALESCE((SELECT sum(amount) FROM ex WHERE ex.mon = months.mon AND ex.flow_code = 'in'), 0) AS inflow,
               COALESCE((SELECT sum(open) FROM ch WHERE ch.mon = months.mon AND ch.direction_code = 'expense'), 0) + COALESCE((SELECT sum(amount) FROM ex WHERE ex.mon = months.mon AND ex.flow_code = 'out'), 0) AS outflow
          FROM months ORDER BY months.mon
    LOOP
        v_cum := v_cum + m.inflow - m.outflow;
        IF v_min IS NULL OR v_cum < v_min THEN v_min := v_cum; v_min_month := m.mon; END IF;
        v_list := v_list || jsonb_build_object('month', m.mon, 'inflow', round(m.inflow, 2), 'outflow', round(m.outflow, 2), 'net', round(m.inflow - m.outflow, 2), 'cumulative', round(v_cum, 2));
    END LOOP;
    RETURN jsonb_build_object('owner_id', p_owner_id, 'from', v_start, 'months', v_list, 'opening', p_opening, 'lowest', round(v_min, 2), 'lowest_month', v_min_month, 'shortfall', COALESCE(v_min < 0, false));
END
$$;

-- Kautionskonto-Prüfer (C15): vereinbart, eingegangen, gesetzliche Grenze (§ 551 BGB), Abgleich mit dem Kautionskonto im Hauptbuch
CREATE OR REPLACE FUNCTION immo_deposit_check(p_owner_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    d record; v_items jsonb := '[]'::jsonb; v_held_total numeric := 0; v_ledger numeric; v_chart integer; v_findings jsonb; v_res jsonb;
BEGIN
    FOR d IN
        SELECT dp.*, c.contract_no, COALESCE(sum(CASE WHEN t.transaction_kind_code IN ('payment_in', 'interest_credit') THEN t.amount WHEN t.transaction_kind_code IN ('return_out', 'offset_claim') THEN -t.amount
                                                      WHEN t.transaction_kind_code = 'correction' THEN t.amount ELSE 0 END), 0) AS held
          FROM deposits_immo dp JOIN contracts_immo c ON c.id = dp.contract_id LEFT JOIN deposit_transactions_immo t ON t.deposit_id = dp.id AND t.booked_on <= p_on AND t.reverses_id IS NULL
         WHERE c.owner_id = p_owner_id AND dp.valid_from <= p_on AND (dp.valid_to IS NULL OR dp.valid_to >= p_on) GROUP BY dp.id, c.contract_no
    LOOP
        v_findings := '[]'::jsonb;
        IF d.legal_max_amount IS NOT NULL AND d.amount_agreed > d.legal_max_amount THEN v_findings := v_findings || jsonb_build_object('code', 'above_legal_max', 'agreed', d.amount_agreed, 'max', d.legal_max_amount); END IF;
        IF d.held > COALESCE(d.amount_agreed, 0) AND d.deposit_kind_code IS NOT NULL THEN v_findings := v_findings || jsonb_build_object('code', 'held_above_agreed', 'held', d.held); END IF;
        IF d.status_code IN ('agreed', 'partially_paid') AND d.agreed_on IS NOT NULL AND d.agreed_on < p_on - 90 AND d.held < COALESCE(d.amount_agreed, 0) THEN
            v_findings := v_findings || jsonb_build_object('code', 'overdue_payment', 'missing', COALESCE(d.amount_agreed, 0) - d.held);
        END IF;
        IF d.held > 0 AND d.deposit_account_id IS NULL AND d.erp_bank_account_id IS NULL THEN v_findings := v_findings || jsonb_build_object('code', 'no_separate_account'); END IF;
        v_held_total := v_held_total + d.held;
        v_items := v_items || jsonb_build_object('deposit_id', d.id, 'contract_id', d.contract_id, 'contract_no', d.contract_no, 'agreed', d.amount_agreed, 'held', d.held, 'status', d.status_code, 'findings', v_findings);
    END LOOP;
    -- Hauptbuch: Kautionsverbindlichkeit (Haben positiv)
    v_res := immo_posting_resolve(jsonb_build_object('owner_id', p_owner_id, 'account_role_code', 'deposit_liability', 'on', p_on));
    v_chart := NULLIF(v_res ->> 'chart_id', '')::integer;
    SELECT COALESCE(sum(a.amount), 0) INTO v_ledger FROM acc_trans a WHERE a.chart_id = v_chart AND a.transdate <= p_on;
    RETURN jsonb_build_object('owner_id', p_owner_id, 'on', p_on, 'deposits', v_items, 'held_total', v_held_total, 'ledger_balance', v_ledger, 'ledger_chart_accno', v_res ->> 'chart_accno',
        'difference', v_held_total - v_ledger,
        'ledger_note', 'Kautionskonto im Hauptbuch ist mandantenweit; die Differenz ist ein Hinweis, wenn mehrere Eigentümer dasselbe Konto nutzen');
END
$$;

-- Verwalterhonorar (C16): Berechnung nach Regel des Verwaltungsvertrags für den Zeitraum
CREATE OR REPLACE FUNCTION immo_management_fee_calc(p_contract_id integer, p_from date, p_to date) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c contracts_immo%ROWTYPE; r management_fee_rules_immo%ROWTYPE; v_basis numeric := 0; v_fee numeric; v_tax numeric; v_months numeric; v_units integer; v_bldgs integer[];
BEGIN
    SELECT * INTO c FROM contracts_immo WHERE id = p_contract_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vertrag nicht gefunden', jsonb_build_object('contract_id', p_contract_id)); END IF;
    SELECT * INTO r FROM management_fee_rules_immo WHERE contract_id = p_contract_id AND valid_from <= p_to AND (valid_to IS NULL OR valid_to >= p_from) ORDER BY valid_from DESC LIMIT 1;
    IF NOT FOUND THEN RETURN jsonb_build_object('contract_id', p_contract_id, 'fee_net', 0, 'fee_tax', 0, 'fee_gross', 0, 'rule', NULL); END IF;
    SELECT array_agg(DISTINCT COALESCE(co.building_id, u.building_id)) INTO v_bldgs FROM contract_objects_immo co LEFT JOIN units_immo u ON u.id = co.unit_id WHERE co.contract_id = p_contract_id;
    v_months := (extract(year FROM age(p_to + 1, p_from)) * 12 + extract(month FROM age(p_to + 1, p_from)));
    IF r.fee_basis_code IN ('net_cold_rent', 'target_rent') THEN
        SELECT COALESCE(sum(ch.net_amount), 0) INTO v_basis FROM charges_immo ch JOIN contracts_immo mc ON mc.id = ch.contract_id JOIN contract_types_immo t ON t.code = mc.contract_type_code
         WHERE ch.owner_id = c.owner_id AND ch.cancelled_at IS NULL AND ch.status_code <> 'cancelled' AND ch.direction_code = 'income' AND ch.period_from BETWEEN p_from AND p_to
           AND ch.charge_kind_code IN ('rent', 'ancillary_rent', 'land_lease_income') AND (v_bldgs IS NULL OR ch.building_id = ANY (v_bldgs));
    ELSIF r.fee_basis_code = 'gross_rent' THEN
        SELECT COALESCE(sum(ch.gross_amount), 0) INTO v_basis FROM charges_immo ch
         WHERE ch.owner_id = c.owner_id AND ch.cancelled_at IS NULL AND ch.status_code <> 'cancelled' AND ch.direction_code = 'income' AND ch.period_from BETWEEN p_from AND p_to
           AND ch.charge_kind_code IN ('rent', 'ancillary_rent', 'nk_advance', 'hk_advance', 'utility_advance', 'flat_rate') AND (v_bldgs IS NULL OR ch.building_id = ANY (v_bldgs));
    ELSIF r.fee_basis_code = 'collected_rent' THEN
        SELECT COALESCE(sum(a.net_amount), 0) INTO v_basis FROM payment_allocations_immo a JOIN payments_immo p ON p.id = a.payment_id JOIN charges_immo ch ON ch.id = a.charge_id
         WHERE p.owner_id = c.owner_id AND p.status_code <> 'reversed' AND a.reversed_at IS NULL AND p.transdate BETWEEN p_from AND p_to AND p.direction_code = 'income'
           AND ch.charge_kind_code IN ('rent', 'ancillary_rent', 'land_lease_income') AND (v_bldgs IS NULL OR ch.building_id = ANY (v_bldgs));
    ELSIF r.fee_basis_code = 'per_unit' THEN
        SELECT count(DISTINCT co.unit_id) INTO v_units FROM contract_objects_immo co WHERE co.contract_id = p_contract_id AND co.unit_id IS NOT NULL;
        v_basis := COALESCE(v_units, 0) * v_months;
    END IF;
    v_fee := CASE WHEN r.fee_basis_code = 'per_unit' THEN v_basis * COALESCE(r.per_unit_amount, r.rate, 0)
                  WHEN r.fee_basis_code = 'fixed' THEN COALESCE(r.per_unit_amount, r.rate, 0) * GREATEST(v_months, 1) / 12.0
                  WHEN r.fee_basis_code = 'per_year' THEN COALESCE(r.per_unit_amount, r.rate, 0) * GREATEST(v_months, 1) / 12.0
                  ELSE v_basis * COALESCE(r.rate, 0) / 100 END;
    IF r.min_amount IS NOT NULL THEN v_fee := GREATEST(v_fee, r.min_amount * CASE WHEN r.fee_basis_code IN ('per_unit', 'fixed', 'per_year') THEN 1 ELSE GREATEST(v_months, 1) END); END IF;
    IF r.max_amount IS NOT NULL THEN v_fee := LEAST(v_fee, r.max_amount * CASE WHEN r.fee_basis_code IN ('per_unit', 'fixed', 'per_year') THEN 1 ELSE GREATEST(v_months, 1) END); END IF;
    v_fee := round(v_fee, 2);
    v_tax := round(v_fee * COALESCE(r.tax_rate, 0) / 100, 2);
    RETURN jsonb_build_object('contract_id', p_contract_id, 'rule_id', r.id, 'basis_code', r.fee_basis_code, 'basis_amount', round(v_basis, 2), 'rate', r.rate, 'fee_net', v_fee, 'fee_tax', v_tax, 'fee_gross', v_fee + v_tax,
                              'retain_from_balance', COALESCE(r.retain_from_balance, false), 'months', v_months);
END
$$;

-- Eigentümerabrechnung (C17): Einnahmen, Kosten, Honorar, Auszahlung; ersetzt einen vorhandenen Entwurf desselben Zeitraums
CREATE OR REPLACE FUNCTION immo_owner_statement_create(p_owner_id integer, p_from date, p_to date, p_contract_id integer DEFAULT NULL, p_employee_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    pl jsonb; v_id integer; v_open numeric := 0; v_inc numeric; v_cost numeric; v_fee numeric := 0; v_payout numeric; v_no integer := 0; l jsonb; mc record; v_fc jsonb; v_prev integer; v_basis text := 'cash';
BEGIN
    IF p_owner_id IS NULL OR p_from IS NULL OR p_to IS NULL OR p_to < p_from THEN PERFORM immo_raise('period_invalid', 'Eigentümer und gültiger Zeitraum sind Pflicht', jsonb_build_object('from', p_from, 'to', p_to)); END IF;
    IF p_employee_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee_id::text, true); END IF;
    IF EXISTS (SELECT 1 FROM owner_statements_immo WHERE owner_id = p_owner_id AND period_from = p_from AND period_to = p_to AND contract_id IS NOT DISTINCT FROM p_contract_id AND status_code <> 'draft') THEN
        PERFORM immo_raise('statement_final', 'Für den Zeitraum gibt es schon eine fertiggestellte Abrechnung', jsonb_build_object('owner_id', p_owner_id));
    END IF;
    pl := immo_pl(p_owner_id, p_from, p_to, v_basis, NULL, false, false);
    v_inc := (pl ->> 'income')::numeric; v_cost := (pl ->> 'expense')::numeric;
    FOR mc IN SELECT c.id FROM contracts_immo c JOIN contract_types_immo t ON t.code = c.contract_type_code WHERE c.owner_id = p_owner_id AND t.code IN ('management_in', 'management_out')
                 AND c.status_code NOT IN ('draft', 'cancelled') AND c.valid_from <= p_to AND (c.valid_to IS NULL OR c.valid_to >= p_from) AND (p_contract_id IS NULL OR c.id = p_contract_id) LOOP
        v_fc := immo_management_fee_calc(mc.id, p_from, p_to);
        v_fee := v_fee + COALESCE((v_fc ->> 'fee_gross')::numeric, 0);
    END LOOP;
    SELECT id, closing_balance INTO v_prev, v_open FROM owner_statements_immo WHERE owner_id = p_owner_id AND contract_id IS NOT DISTINCT FROM p_contract_id AND period_to < p_from AND status_code IN ('final', 'sent', 'paid') ORDER BY period_to DESC LIMIT 1;
    v_open := COALESCE(v_open, 0);
    v_payout := GREATEST(v_open + v_inc - v_cost - v_fee, 0);
    SELECT id INTO v_id FROM owner_statements_immo WHERE owner_id = p_owner_id AND period_from = p_from AND period_to = p_to AND contract_id IS NOT DISTINCT FROM p_contract_id AND status_code = 'draft' LIMIT 1;
    IF v_id IS NULL THEN
        INSERT INTO owner_statements_immo (owner_id, contract_id, period_from, period_to, status_code, basis_code, opening_balance, income_total, cost_total, fee_total, payout_amount, closing_balance)
        VALUES (p_owner_id, p_contract_id, p_from, p_to, 'draft', v_basis, v_open, v_inc, v_cost, v_fee, v_payout, v_open + v_inc - v_cost - v_fee - v_payout) RETURNING id INTO v_id;
    ELSE
        DELETE FROM owner_statement_lines_immo WHERE statement_id = v_id;
        UPDATE owner_statements_immo SET opening_balance = v_open, income_total = v_inc, cost_total = v_cost, fee_total = v_fee, payout_amount = v_payout, closing_balance = v_open + v_inc - v_cost - v_fee - v_payout WHERE id = v_id;
    END IF;
    FOR l IN SELECT * FROM jsonb_array_elements(pl -> 'main' -> 'lines') LOOP
        CONTINUE WHEN NOT (l ->> 'in_profit')::boolean;
        v_no := v_no + 1;
        INSERT INTO owner_statement_lines_immo (statement_id, line_no, category_code, description, amount)
        VALUES (v_id, v_no, l ->> 'category_code', l ->> 'name', CASE WHEN l ->> 'direction' = 'expense' THEN -(l ->> 'amount')::numeric ELSE (l ->> 'amount')::numeric END);
    END LOOP;
    IF v_fee > 0 THEN v_no := v_no + 1; INSERT INTO owner_statement_lines_immo (statement_id, line_no, category_code, description, amount) VALUES (v_id, v_no, 'management_fee', 'Verwalterhonorar', -v_fee); END IF;
    RETURN jsonb_build_object('statement_id', v_id, 'income', v_inc, 'cost', v_cost, 'fee', v_fee, 'opening_balance', v_open, 'payout', v_payout, 'lines', v_no);
END
$$;

-- Rücklagen (C18)
CREATE OR REPLACE FUNCTION immo_reserve_balance(p_reserve_account_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT COALESCE(a.opening_balance, 0) + COALESCE((SELECT sum(CASE WHEN m.kind_code IN ('transfer_in', 'interest', 'correction_plus') THEN m.amount WHEN m.kind_code IN ('withdrawal', 'correction_minus') THEN -m.amount ELSE 0 END)
                                                         FROM reserve_movements_immo m WHERE m.reserve_account_id = a.id AND m.movement_date <= p_on), 0)
      FROM reserve_accounts_immo a WHERE a.id = p_reserve_account_id
$$;

CREATE OR REPLACE FUNCTION immo_reserve_movement_add(p_reserve_account_id integer, p_on date, p_amount numeric, p_kind_code text, p_note text DEFAULT NULL, p_employee_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE a reserve_accounts_immo%ROWTYPE; v_bal numeric; v_id bigint;
BEGIN
    SELECT * INTO a FROM reserve_accounts_immo WHERE id = p_reserve_account_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Rücklage nicht gefunden', jsonb_build_object('reserve_account_id', p_reserve_account_id)); END IF;
    IF p_amount IS NULL OR p_amount <= 0 THEN PERFORM immo_raise('amount_invalid', 'Der Betrag muss größer 0 sein', jsonb_build_object('amount', p_amount)); END IF;
    IF NOT EXISTS (SELECT 1 FROM reserve_movement_kinds_immo WHERE code = p_kind_code) THEN PERFORM immo_raise('param', 'Unbekannte Bewegungsart', jsonb_build_object('kind_code', p_kind_code)); END IF;
    IF p_employee_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee_id::text, true); END IF;
    IF a.owner_id IS NOT NULL AND immo_p3_period_locked(a.owner_id, p_on) THEN PERFORM immo_raise('period_closed', 'Der Zeitraum ist abgeschlossen und lässt sich nicht mehr ändern', jsonb_build_object('on', p_on)); END IF;
    v_bal := immo_reserve_balance(a.id, p_on);
    IF p_kind_code IN ('withdrawal', 'correction_minus') AND v_bal < p_amount THEN
        PERFORM immo_raise('reserve_insufficient', 'Die Rücklage reicht für die Entnahme nicht aus', jsonb_build_object('balance', v_bal, 'amount', p_amount));
    END IF;
    INSERT INTO reserve_movements_immo (reserve_account_id, movement_date, amount, kind_code, note) VALUES (a.id, p_on, p_amount, p_kind_code, p_note) RETURNING id INTO v_id;
    RETURN jsonb_build_object('movement_id', v_id, 'balance', immo_reserve_balance(a.id, CURRENT_DATE + 36500));
END
$$;

CREATE OR REPLACE FUNCTION immo_reserves_overview(p_owner_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('on', p_on, 'accounts', COALESCE(jsonb_agg(jsonb_build_object('reserve_account_id', a.id, 'name', a.name, 'building_id', a.building_id, 'balance', immo_reserve_balance(a.id, p_on),
              'target', a.target_amount, 'gap', CASE WHEN a.target_amount IS NULL THEN NULL ELSE a.target_amount - immo_reserve_balance(a.id, p_on) END) ORDER BY a.id), '[]'::jsonb))
      FROM reserve_accounts_immo a WHERE a.owner_id = p_owner_id AND a.valid_from <= p_on AND (a.valid_to IS NULL OR a.valid_to >= p_on)
$$;

-- Forderung anlegen oder ändern, Verjährungsende nach Regel (Vorschlag, Hemmung nicht abgebildet)
CREATE OR REPLACE FUNCTION immo_receivable_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id bigint := immo_pj_bigint(p, 'claim_id'); v_rule text := COALESCE(immo_pj_text(p, 'limitation_rule_code'), 'regular_195'); v_basis date := COALESCE(immo_pj_date(p, 'limitation_basis_on'), immo_pj_date(p, 'arose_on'));
    v_end date; v_amt numeric := immo_p3_num(p, 'amount'); v_contract integer := immo_pj_int(p, 'contract_id'); v_owner integer;
BEGIN
    IF v_amt IS NULL OR v_amt <= 0 THEN PERFORM immo_raise('amount_invalid', 'Der Betrag muss größer 0 sein', jsonb_build_object('amount', v_amt)); END IF;
    IF v_basis IS NULL THEN PERFORM immo_raise('param', 'Entstehungsdatum oder Fristbeginn fehlt'); END IF;
    v_end := immo_claim_limitation_end(v_rule, v_basis);
    SELECT owner_id INTO v_owner FROM contracts_immo WHERE id = v_contract;
    IF v_id IS NULL THEN
        INSERT INTO claims_immo (contract_id, party_id, owner_id, claim_type_code, direction_code, amount, reason_text, legal_basis, arose_on, asserted_on, limitation_rule_code, limitation_basis_on, limitation_ends_on, status_code, charge_id, note)
        VALUES (v_contract, immo_pj_int(p, 'party_id'), COALESCE(v_owner, immo_pj_int(p, 'owner_id')), COALESCE(immo_pj_text(p, 'claim_type_code'), 'damage'), COALESCE(immo_pj_text(p, 'direction_code'), 'receivable'), v_amt,
                immo_pj_text(p, 'reason_text'), immo_pj_text(p, 'legal_basis'), immo_pj_date(p, 'arose_on'), immo_pj_date(p, 'asserted_on'), v_rule, v_basis, v_end, COALESCE(immo_pj_text(p, 'status_code'), 'identified'),
                immo_pj_bigint(p, 'charge_id'), immo_pj_text(p, 'note')) RETURNING id INTO v_id;
    ELSE
        UPDATE claims_immo SET amount = v_amt, reason_text = COALESCE(immo_pj_text(p, 'reason_text'), reason_text), legal_basis = COALESCE(immo_pj_text(p, 'legal_basis'), legal_basis), asserted_on = COALESCE(immo_pj_date(p, 'asserted_on'), asserted_on),
               limitation_rule_code = v_rule, limitation_basis_on = v_basis, limitation_ends_on = v_end, status_code = COALESCE(immo_pj_text(p, 'status_code'), status_code), note = COALESCE(immo_pj_text(p, 'note'), note)
         WHERE id = v_id;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Forderung nicht gefunden', jsonb_build_object('claim_id', v_id)); END IF;
    END IF;
    RETURN jsonb_build_object('claim_id', v_id, 'limitation_ends_on', v_end, 'days_left', v_end - CURRENT_DATE);
END
$$;

-- Forderungen, deren Verjährung bald endet
CREATE OR REPLACE FUNCTION immo_receivables_limitation_due(p_owner_id integer DEFAULT NULL, p_within_days integer DEFAULT 90) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('within_days', p_within_days, 'claims', COALESCE(jsonb_agg(jsonb_build_object('claim_id', c.id, 'contract_id', c.contract_id, 'claim_type_code', c.claim_type_code, 'open', c.amount - COALESCE(c.amount_paid, 0),
              'limitation_ends_on', c.limitation_ends_on, 'days_left', c.limitation_ends_on - CURRENT_DATE, 'expired', c.limitation_ends_on < CURRENT_DATE) ORDER BY c.limitation_ends_on), '[]'::jsonb))
      FROM claims_immo c WHERE c.amount - COALESCE(c.amount_paid, 0) > 0 AND c.limitation_ends_on IS NOT NULL AND c.limitation_ends_on <= CURRENT_DATE + p_within_days
       AND (p_owner_id IS NULL OR c.owner_id = p_owner_id) AND c.status_code NOT IN ('paid', 'written_off', 'time_barred', 'offset')
$$;

-- Wächter für Zahlungen und manuelle Ergebnisposten: festgeschriebene Zeiträume sind gesperrt, gebuchte Zahlungen werden nur durch Rückgängig-Funktion geändert
CREATE OR REPLACE FUNCTION immo_guard_payment_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.gl_id IS NOT NULL OR EXISTS (SELECT 1 FROM payment_allocations_immo a WHERE a.payment_id = OLD.id) THEN
            PERFORM immo_raise('payment_immutable', 'Eine verbuchte Zahlung lässt sich nicht löschen, nur rückgängig machen', jsonb_build_object('payment_id', OLD.id));
        END IF;
        RETURN OLD;
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.owner_id IS NOT NULL AND immo_p3_period_locked(NEW.owner_id, NEW.transdate) THEN PERFORM immo_raise('period_closed', 'Der Zeitraum ist abgeschlossen und lässt sich nicht mehr ändern', jsonb_build_object('transdate', NEW.transdate)); END IF;
        RETURN NEW;
    END IF;
    IF (NEW.amount IS DISTINCT FROM OLD.amount OR NEW.transdate IS DISTINCT FROM OLD.transdate OR NEW.contract_id IS DISTINCT FROM OLD.contract_id OR NEW.bank_transaction_id IS DISTINCT FROM OLD.bank_transaction_id)
       AND (OLD.gl_id IS NOT NULL OR OLD.status_code = 'booked') THEN
        PERFORM immo_raise('payment_immutable', 'Betrag, Datum und Zuweisung einer verbuchten Zahlung lassen sich nicht ändern; bitte die Zahlung rückgängig machen und neu erfassen', jsonb_build_object('payment_id', OLD.id));
    END IF;
    RETURN NEW;
END
$$;

CREATE OR REPLACE FUNCTION immo_guard_pl_change() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_owner integer; v_on date;
BEGIN
    v_owner := CASE WHEN TG_OP = 'DELETE' THEN OLD.owner_id ELSE NEW.owner_id END;
    v_on := COALESCE(CASE WHEN TG_OP = 'DELETE' THEN OLD.cash_date ELSE NEW.cash_date END, CASE WHEN TG_OP = 'DELETE' THEN OLD.period_from ELSE NEW.period_from END);
    IF v_on IS NOT NULL AND immo_p3_period_locked(v_owner, v_on) THEN
        PERFORM immo_raise('period_closed', 'Der Zeitraum ist abgeschlossen; der Eintrag lässt sich nicht mehr ändern', jsonb_build_object('on', v_on));
    END IF;
    RETURN COALESCE(NEW, OLD);
END
$$;

DROP TRIGGER IF EXISTS trg_payments_immo_guard ON payments_immo;
CREATE TRIGGER trg_payments_immo_guard BEFORE INSERT OR UPDATE OR DELETE ON payments_immo FOR EACH ROW EXECUTE FUNCTION immo_guard_payment_change();
DROP TRIGGER IF EXISTS trg_pl_entries_immo_guard ON pl_entries_immo;
CREATE TRIGGER trg_pl_entries_immo_guard BEFORE INSERT OR UPDATE OR DELETE ON pl_entries_immo FOR EACH ROW EXECUTE FUNCTION immo_guard_pl_change();
DROP TRIGGER IF EXISTS trg_pl_bookings_immo_guard ON pl_bookings_immo;
CREATE TRIGGER trg_pl_bookings_immo_guard BEFORE INSERT OR UPDATE OR DELETE ON pl_bookings_immo FOR EACH ROW EXECUTE FUNCTION immo_guard_pl_change();

COMMENT ON FUNCTION immo_p3_pl_rows(integer, integer, date, date, text) IS 'Immo Zahlungen: Zeilen der Ergebnisrechnung aus genau einer Quelle je Geschäftsvorfall (Zahlungszuordnungen für Ist, Sollstellungen für Soll) plus manuelle Posten und Belegbuchungen ohne Doppelzählung';
COMMENT ON FUNCTION immo_p3_loan_interest_rows(integer, integer, date, date) IS 'Immo Zahlungen: Schuldzinsen aus Darlehen je Objektanteil (immo_loan_interest_year, abziehbarer Anteil, zeitanteilig); entfällt, wo manuelle Posten, Belegbuchungen oder Zahlungen derselben Kategorie vorliegen';
COMMENT ON FUNCTION immo_p3_landlord_shares(integer, integer, date, date) IS 'Immo Zahlungen: Vermieteranteile aus festgeschriebenen Abrechnungen (Leerstand, Eigennutzung, CO2, nicht umlagefähig) als Auskunft zur Ergebnisrechnung, nie zusätzlich in der Summe';
COMMENT ON FUNCTION immo_p3_pl_sum(integer, integer, date, date, text) IS 'Immo Zahlungen: verdichtet die Zeilen zu Kategorien und Summen (Ertrag, Aufwand, Durchlaufposten, Gewinn)';
COMMENT ON FUNCTION immo_pl(integer, date, date, text, integer, boolean, boolean) IS 'Immo Zahlungen: Ergebnisrechnung je Eigentümer (Ist, Soll oder beides) mit Vorjahr und Hochrechnung';
COMMENT ON FUNCTION immo_profit_badge(integer, integer, integer, text) IS 'Immo Zahlungen: Gewinnanzeige mit Ampel und Vorjahresvergleich; die Summe stammt aus immo_pl';
COMMENT ON FUNCTION immo_liquidity_forecast(integer, integer, date, numeric) IS 'Immo Zahlungen: Liquiditätsvorschau über bis zu 60 Monate aus offenen und künftigen Sollstellungen und erwarteten Einzelposten';
COMMENT ON FUNCTION immo_deposit_check(integer, date) IS 'Immo Zahlungen: Kautionsprüfer (vereinbart, eingegangen, gesetzliche Grenze nach § 551 BGB, Abgleich mit dem Kautionskonto im Hauptbuch)';
COMMENT ON FUNCTION immo_management_fee_calc(integer, date, date) IS 'Immo Zahlungen: Verwalterhonorar nach Regel des Verwaltungsvertrags (Prozent der Miete, je Einheit, Pauschale) mit Mindest- und Höchstbetrag und Umsatzsteuer';
COMMENT ON FUNCTION immo_owner_statement_create(integer, date, date, integer, integer) IS 'Immo Zahlungen: Eigentümerabrechnung (Einnahmen, Kosten, Honorar, Auszahlung) als Entwurf, ersetzt einen vorhandenen Entwurf desselben Zeitraums';
COMMENT ON FUNCTION immo_reserve_balance(integer, date) IS 'Immo Zahlungen: Stand einer Rücklage zum Tag (Anfangsbestand plus Bewegungen)';
COMMENT ON FUNCTION immo_reserve_movement_add(integer, date, numeric, text, text, integer) IS 'Immo Zahlungen: bucht eine Rücklagenbewegung; Entnahmen über den Bestand hinaus werden abgelehnt';
COMMENT ON FUNCTION immo_reserves_overview(integer, date) IS 'Immo Zahlungen: Rücklagen eines Eigentümers mit Stand und Lücke zum Ziel';
COMMENT ON FUNCTION immo_receivable_save(jsonb) IS 'Immo-API: Forderung anlegen oder ändern, Verjährungsende nach Regel {claim_id?, contract_id, claim_type_code, amount, arose_on, limitation_rule_code?, ...}';
COMMENT ON FUNCTION immo_receivables_limitation_due(integer, integer) IS 'Immo Zahlungen: Forderungen, deren Verjährung innerhalb der Tage endet oder schon abgelaufen ist';
COMMENT ON FUNCTION immo_guard_payment_change() IS 'Trigger: gebuchte Zahlungen sind unveränderbar (Betrag, Datum, Zuordnung) und werden nicht gelöscht; festgeschriebene Zeiträume sind gesperrt';
COMMENT ON FUNCTION immo_guard_pl_change() IS 'Trigger: manuelle Ergebnisposten und Belegbuchungen in festgeschriebenen Zeiträumen sind gesperrt';
