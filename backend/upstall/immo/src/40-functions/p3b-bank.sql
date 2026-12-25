-- ============================================================================
-- Paket 3 (Teil b): Tilgungsreihenfolge, Zahlungsplan, Hauptbuchbuchung, Buchen, Rückgängig, Rücklastschrift
-- Funktionsverträge C3 (Plan), C4 (Buchen), C5 (Rückgängig).
--
-- Entwurfsentscheidungen (Abweichungen vom Entwurf):
--   * Vorzeichen: payments_immo.amount trägt das Vorzeichen der Geldbewegung (Eingang positiv, Ausgang negativ). Die
--     Zuordnungen stehen in der Logik der Sollstellung (bezahlter Betrag, positiv); die Geldwirkung ist Zuordnung mal
--     Richtungsvorzeichen (Einnahmevertrag +1, Ausgabevertrag -1).
--   * Rücklastschrift: eigene Zahlung (is_chargeback) mit NEGATIVEN Zuordnungen auf dieselben Sollstellungen, die Ursprungs-
--     zahlung bleibt unverändert (statt reversed_at auf der Zuordnung). So bleibt die Historie lückenlos; der Cache der
--     Sollstellung stimmt wieder.
--   * Hauptbuch: Variante gl_cash (Einnahmen-Überschuss, Buchung beim Geldfluss). Die Variante ar_accrual (Forderungen) ist NICHT
--     umgesetzt. Stornierung einer Buchung = Gegenbuchung (gl.storno), die Verknüpfung zum Umsatz wird gelöst.
--   * Dritte Zahler: Deckt ein Zahler (Amt) nur bestimmte Sollstellungsarten, zahlt der Mieter zuerst die nicht gedeckten Arten
--     (z. B. Strom); der Rest wird nach § 366 BGB verteilt.
-- ============================================================================

-- Belegnummer des Geldkontos (Portierung von nextBelegnummer): fortlaufend je Konto und Jahr, Beleg-Kreis gesperrt
CREATE OR REPLACE FUNCTION immo_p3_next_beleg(p_chart_id integer, p_transdate date) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_year integer := COALESCE(extract(year FROM p_transdate)::integer, extract(year FROM CURRENT_DATE)::integer); v_next bigint;
BEGIN
    PERFORM pg_advisory_xact_lock(p_chart_id, v_year);
    WITH buchungen AS (
        SELECT a.source, a.memo, a.trans_id, g.reference, count(*) OVER () AS anzahl
          FROM acc_trans a LEFT JOIN gl g ON g.id = a.trans_id
         WHERE a.chart_id = p_chart_id AND extract(year FROM a.transdate) = v_year
    ), grenze AS (SELECT COALESCE(max(anzahl), 0) + 500 AS max_plausibel FROM buchungen)
    SELECT GREATEST(
            COALESCE(max(CASE WHEN b.reference ~ '^[0-9]{1,9}$' AND b.reference::bigint <= g.max_plausibel THEN b.reference::bigint END), 0),
            COALESCE(max(CASE WHEN b.source ~ '^[0-9]{1,9}$' AND b.source::bigint <= g.max_plausibel
                              AND NOT EXISTS (SELECT 1 FROM ar WHERE ar.id = b.trans_id AND ar.invnumber = b.source)
                              AND NOT EXISTS (SELECT 1 FROM ap WHERE ap.id = b.trans_id AND ap.invnumber = b.source) THEN b.source::bigint END), 0),
            COALESCE(max(CASE WHEN b.memo ~ '^Beleg [0-9]{1,9}' AND substring(b.memo FROM '^Beleg ([0-9]+)')::bigint <= g.max_plausibel
                              THEN substring(b.memo FROM '^Beleg ([0-9]+)')::bigint END), 0)) + 1
      INTO v_next
      FROM buchungen b CROSS JOIN grenze g GROUP BY g.max_plausibel;
    RETURN COALESCE(v_next, 1)::text;
END
$$;

-- Tilgungsbestimmung aus dem Verwendungszweck: Monat und Jahr, Kaution, Abrechnung, Mahnkosten
CREATE OR REPLACE FUNCTION immo_p3_designation(p_purpose text, p_on date) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    t     text := lower(COALESCE(p_purpose, ''));
    m     text[];
    v_mon integer; v_year integer; v_kinds text[] := ARRAY[]::text[];
    v_names text[] := ARRAY['januar','februar','märz|maerz','april','mai','juni','juli','august','september','oktober','november','dezember'];
    i integer;
BEGIN
    m := regexp_match(t, '(?<![0-9])(0?[1-9]|1[0-2])\s*[/.\-]\s*(20[0-9]{2})(?![0-9])');
    IF m IS NOT NULL THEN v_mon := m[1]::integer; v_year := m[2]::integer;
    ELSE
        m := regexp_match(t, '(?<![0-9])(20[0-9]{2})\s*[-/.]\s*(0?[1-9]|1[0-2])(?![0-9])');
        IF m IS NOT NULL THEN v_year := m[1]::integer; v_mon := m[2]::integer;
        ELSE
            FOR i IN 1..12 LOOP
                IF t ~ ('(^|[^a-zäöü])(' || v_names[i] || ')([^a-zäöü]|$)') THEN
                    v_mon := i;
                    m := regexp_match(t, '(?:' || v_names[i] || ')\s*(20[0-9]{2})');
                    v_year := COALESCE(m[1]::integer, extract(year FROM p_on)::integer);
                    -- ohne Jahresangabe: ein Monat, der mehr als zwei Monate nach dem Zahlungstag läge, gehört ins Vorjahr
                    IF m IS NULL AND make_date(v_year, v_mon, 1) > (p_on + interval '2 months')::date THEN v_year := v_year - 1; END IF;
                    EXIT;
                END IF;
            END LOOP;
        END IF;
    END IF;
    IF t ~ 'kaution' THEN v_kinds := array_append(v_kinds, 'deposit'); END IF;
    IF t ~ '(nebenkosten|betriebskosten|heizkosten)?abrechnung|nachzahlung|nachforderung' THEN v_kinds := array_append(v_kinds, 'settlement_result'); END IF;
    IF t ~ 'mahngeb|mahnkosten' THEN v_kinds := array_append(v_kinds, 'dunning_fee'); END IF;
    IF t ~ 'verzugszins|zinsen' THEN v_kinds := array_append(v_kinds, 'late_interest'); END IF;
    -- Laufende Zahlungen nach Art ("Strom", "Nebenkosten", "Stellplatz"): nur wenn der Zweck nicht zugleich die Miete oder Pacht nennt
    -- ("Miete und Strom" bestimmt keine einzelne Art) und keine Abrechnung oder Nachzahlung gemeint ist
    IF cardinality(v_kinds) = 0 AND t !~ 'miete|pacht' THEN
        IF t ~ 'strom' THEN v_kinds := array_append(v_kinds, 'utility_advance'); END IF;
        IF t ~ 'nebenkosten|betriebskosten|betreibskosten|betreibkosten|(^|[^a-zäöü])(nbk|nk|bk)([^a-zäöü]|$)' THEN v_kinds := v_kinds || ARRAY['nk_advance', 'hk_advance']; END IF;
        IF t ~ 'heizkosten|heizung' AND NOT v_kinds @> ARRAY['hk_advance'] THEN v_kinds := array_append(v_kinds, 'hk_advance'); END IF;
        IF t ~ 'stellplatz|parkplatz|schuppen|garage|carport' THEN v_kinds := array_append(v_kinds, 'ancillary_rent'); END IF;
    END IF;
    RETURN jsonb_build_object('month', CASE WHEN v_mon IS NOT NULL THEN make_date(v_year, v_mon, 1) END, 'kinds', to_jsonb(v_kinds));
END
$$;

-- Zahlungsplan (C3): wie wird ein Betrag auf die offenen Sollstellungen verteilt?
-- Strategie statutory/designated: Tilgungsbestimmung, nicht gedeckte Arten (Dritter zahlt nur Teile), Kosten und Zinsen, Fälligkeit, Verzug, Alter,
-- bei gleichem Rang anteilig mit centgenauem Ausgleich. oldest_first und rent_first laufen der Reihe nach.
CREATE OR REPLACE FUNCTION immo_payment_plan(p_contract_id integer, p_amount numeric, p_on date DEFAULT CURRENT_DATE, p_purpose text DEFAULT NULL,
        p_payer_role text DEFAULT 'tenant', p_strategy text DEFAULT NULL, p_remainder text DEFAULT NULL, p_kinds text[] DEFAULT NULL, p_direction text DEFAULT 'income')
RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c        contracts_immo%ROWTYPE;
    s        ledger_settings_immo%ROWTYPE;
    v_strat  text; v_rem text;
    v_des    jsonb := immo_p3_designation(p_purpose, p_on);
    v_kinds  text[];
    v_left   numeric := p_amount;
    v_lines  jsonb := '[]'::jsonb;
    v_flags  text[] := ARRAY[]::text[];
    v_third  text[];
    g        record;
    e        jsonb;
    v_take   numeric; v_total numeric; v_share numeric; v_rest numeric;
    v_parts  numeric[]; v_open numeric[]; v_idx integer; v_n integer; v_best integer; v_bestfrac numeric; v_fr numeric[];
    v_cr     jsonb; v_role text;
    v_allocated numeric;
    v_months integer;
    v_tp_exists boolean;
    v_fit    bigint[];
    v_dk     text[];
    v_target date := date_trunc('month', p_on + 5)::date;
BEGIN
    SELECT * INTO c FROM contracts_immo WHERE id = p_contract_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vertrag nicht gefunden', jsonb_build_object('contract_id', p_contract_id)); END IF;
    IF p_amount IS NULL OR p_amount <= 0 THEN PERFORM immo_raise('amount_invalid', 'Der Betrag muss größer 0 sein', jsonb_build_object('amount', p_amount)); END IF;
    s := immo_ledger_setting(c.owner_id, p_on);
    v_strat := COALESCE(p_strategy, s.allocation_strategy_code, 'statutory');
    v_rem := COALESCE(p_remainder, s.default_remainder_code, 'credit');
    IF NOT EXISTS (SELECT 1 FROM allocation_strategies_immo WHERE code = v_strat) THEN PERFORM immo_raise('param', 'Unbekannte Tilgungsreihenfolge', jsonb_build_object('strategy', v_strat)); END IF;
    IF NOT EXISTS (SELECT 1 FROM remainder_handlings_immo WHERE code = v_rem) THEN PERFORM immo_raise('param', 'Unbekannte Restbehandlung', jsonb_build_object('remainder', v_rem)); END IF;
    v_kinds := p_kinds;

    -- Arten, die ein Dritter (Amt) deckt: der Mieter zahlt zuerst, was der Dritte nicht deckt
    SELECT array_agg(DISTINCT pk.charge_kind_code) INTO v_third
      FROM payer_accounts_immo pa JOIN payer_account_charge_kinds_immo pk ON pk.payer_account_id = pa.id
     WHERE pa.contract_id = p_contract_id AND pa.payer_role_code IN ('third_party', 'guarantor') AND pa.valid_from <= p_on AND (pa.valid_to IS NULL OR pa.valid_to >= p_on);
    v_tp_exists := v_third IS NOT NULL AND p_payer_role NOT IN ('third_party', 'guarantor');

    -- Stillschweigende Tilgungsbestimmung (§ 366 Abs. 1 BGB): Entspricht der Betrag genau den offenen Posten eines Monats, ist dieser Monat gemeint;
    -- bei mehreren passenden Monaten der, der dem Zahlungstag am nächsten liegt (Zahlung Ende November = Dezembermiete).
    -- Ein Teil der Posten eines Monats zählt nur, wenn er die Miete selbst enthält (Kaltmiete + Betriebskosten, der Strom kommt getrennt)
    -- oder der Zweck die Art nennt ("Strom"). Ein Betrag, der nur zufällig einer Vorauszahlung gleicht, bleibt bei der gesetzlichen Reihenfolge (§ 366 Abs. 2).
    -- Nennt der Zweck einen Monat oder eine Art, wird nur dort gesucht.
    -- Offene Kosten oder Zinsen gehen vor (§ 367 BGB): dann bleibt es bei der Reihenfolge unten.
    IF v_strat IN ('statutory', 'designated') AND NOT EXISTS (SELECT 1 FROM charges_immo ch WHERE ch.contract_id = p_contract_id AND ch.direction_code = p_direction
            AND ch.cancelled_at IS NULL AND ch.status_code = 'open' AND ch.allocation_rank < 20 AND ch.gross_amount - COALESCE(ch.allocated_amount, 0) > 0) THEN
        SELECT COALESCE(array_agg(k), ARRAY[]::text[]) INTO v_dk FROM jsonb_array_elements_text(v_des -> 'kinds') k;
        SELECT q.ids INTO v_fit
          FROM (SELECT ch.period_from, array_agg(ch.id ORDER BY ch.allocation_rank, ch.id) AS ids,
                       array_agg(ch.gross_amount - COALESCE(ch.allocated_amount, 0) ORDER BY ch.allocation_rank, ch.id) AS opens,
                       array_agg(ch.charge_kind_code IN ('rent', 'ancillary_rent', 'flat_rate', 'land_lease_income') ORDER BY ch.allocation_rank, ch.id) AS main
                  FROM charges_immo ch
                 WHERE ch.contract_id = p_contract_id AND ch.direction_code = p_direction AND ch.cancelled_at IS NULL AND ch.status_code = 'open'
                   AND ch.gross_amount - COALESCE(ch.allocated_amount, 0) > 0
                   AND (v_kinds IS NULL OR ch.charge_kind_code = ANY (v_kinds))
                   AND (cardinality(v_dk) = 0 OR ch.charge_kind_code = ANY (v_dk))
                   AND (v_des ->> 'month' IS NULL OR date_trunc('month', ch.period_from) = date_trunc('month', (v_des ->> 'month')::date))
                 GROUP BY ch.period_from HAVING count(*) <= 10) pm,
               LATERAL (SELECT array_agg(pm.ids[i]) AS ids, count(*) AS n, sum(pm.opens[i]) AS total, count(*) FILTER (WHERE pm.main[i]) AS n_main
                          FROM generate_series(1, (1 << cardinality(pm.ids)) - 1) m, generate_series(1, cardinality(pm.ids)) i
                         WHERE (m >> (i - 1)) & 1 = 1 GROUP BY m) q
         WHERE abs(q.total - p_amount) < 0.005
           AND (cardinality(v_dk) > 0 OR q.n = cardinality(pm.ids) OR (q.n_main > 0 AND q.n_main = (SELECT count(*) FROM unnest(pm.main) x WHERE x)))
         ORDER BY abs((extract(year FROM pm.period_from) - extract(year FROM v_target)) * 12 + extract(month FROM pm.period_from) - extract(month FROM v_target)),
                  pm.period_from, q.n DESC
         LIMIT 1;
    END IF;

    FOR g IN
        WITH cand AS (
            SELECT ch.id, ch.charge_kind_code AS kind, ch.gross_amount - COALESCE(ch.allocated_amount, 0) AS open, ch.due_date, ch.allocation_rank AS rk, ch.status_code,
                   ch.in_default_since, ch.chart_id, ch.tax_id, ch.net_amount, ch.gross_amount, ch.tax_amount, ch.pl_category_code, ch.period_from, ch.period_to, ch.tax_year,
                   (v_des ->> 'month' IS NOT NULL AND date_trunc('month', ch.period_from) = date_trunc('month', (v_des ->> 'month')::date)) AS des_month,
                   (ch.charge_kind_code IN (SELECT jsonb_array_elements_text(v_des -> 'kinds'))) AS des_kind,
                   (v_fit IS NOT NULL AND ch.id = ANY (v_fit)) AS des_fit
              FROM charges_immo ch
             WHERE ch.contract_id = p_contract_id AND ch.direction_code = p_direction AND ch.cancelled_at IS NULL
               AND ch.status_code NOT IN ('cancelled', 'written_off') AND ch.gross_amount - COALESCE(ch.allocated_amount, 0) > 0
               AND (v_kinds IS NULL OR ch.charge_kind_code = ANY (v_kinds))
        ), k AS (
            SELECT cand.*,
                   (CASE WHEN des_fit THEN 0 ELSE 1 END) AS t_fit,
                   (CASE WHEN v_strat IN ('statutory', 'designated') AND (des_month OR des_kind) THEN 0 ELSE 1 END) AS t_des,
                   (CASE WHEN v_tp_exists AND NOT (kind = ANY (v_third)) THEN 0 ELSE 1 END) AS t_tp,
                   (CASE WHEN v_strat IN ('statutory', 'designated') AND rk < 20 THEN 0 ELSE 1 END) AS t_cost,
                   (CASE WHEN due_date <= p_on THEN 0 ELSE 1 END) AS t_due,
                   (CASE WHEN in_default_since IS NOT NULL THEN 0 ELSE 1 END) AS t_def
              FROM cand
             WHERE status_code = 'open' OR (des_month OR des_kind)   -- gestundete, strittige, zurückgestellte nur bei ausdrücklicher Bestimmung
        ), o AS (
            SELECT k.*, CASE WHEN v_strat IN ('statutory', 'designated')
                        THEN dense_rank() OVER (ORDER BY t_fit, t_des, t_cost, t_due, t_tp, t_def, due_date)
                        ELSE row_number() OVER (ORDER BY CASE WHEN v_strat = 'rent_first' THEN rk END, due_date, rk, id) END AS grp,
                   row_number() OVER (ORDER BY t_fit, t_des, t_cost, t_due, t_tp, t_def, due_date, rk, id) AS ord
              FROM k
        )
        SELECT grp, sum(open) AS total, jsonb_agg(to_jsonb(o) - 'grp' ORDER BY ord) AS items FROM o GROUP BY grp ORDER BY grp
    LOOP
        EXIT WHEN v_left <= 0;
        v_total := g.total;
        v_n := jsonb_array_length(g.items);
        v_parts := ARRAY[]::numeric[]; v_open := ARRAY[]::numeric[]; v_fr := ARRAY[]::numeric[];
        IF v_left >= v_total OR v_n = 1 THEN
            FOR v_idx IN 0..v_n - 1 LOOP v_parts := v_parts || LEAST((g.items -> v_idx ->> 'open')::numeric, v_left); END LOOP;
            -- bei einem Posten höchstens der Rest
            IF v_n = 1 THEN v_parts[1] := LEAST(v_parts[1], v_left); END IF;
        ELSE
            -- anteilig nach Höhe, centgenau (größter Rest erhält die verbleibenden Cent)
            v_rest := v_left;
            FOR v_idx IN 0..v_n - 1 LOOP
                v_share := v_left * (g.items -> v_idx ->> 'open')::numeric / v_total;
                v_parts := v_parts || floor(v_share * 100) / 100;
                v_fr := v_fr || (v_share * 100 - floor(v_share * 100));
                v_rest := v_rest - floor(v_share * 100) / 100;
            END LOOP;
            WHILE v_rest >= 0.005 LOOP
                v_best := NULL; v_bestfrac := -1;
                FOR v_idx IN 1..v_n LOOP
                    IF v_fr[v_idx] > v_bestfrac AND v_parts[v_idx] < (g.items -> (v_idx - 1) ->> 'open')::numeric THEN v_best := v_idx; v_bestfrac := v_fr[v_idx]; END IF;
                END LOOP;
                EXIT WHEN v_best IS NULL;
                v_parts[v_best] := v_parts[v_best] + 0.01; v_fr[v_best] := -1; v_rest := v_rest - 0.01;
            END LOOP;
        END IF;
        FOR v_idx IN 0..v_n - 1 LOOP
            e := g.items -> v_idx;
            v_take := v_parts[v_idx + 1];
            CONTINUE WHEN v_take IS NULL OR v_take <= 0;
            v_lines := v_lines || jsonb_build_object('charge_id', (e ->> 'id')::bigint, 'kind', e ->> 'kind', 'amount', v_take, 'open_before', (e ->> 'open')::numeric,
                'open_after', (e ->> 'open')::numeric - v_take, 'chart_id', NULLIF(e ->> 'chart_id', '')::integer, 'tax_id', NULLIF(e ->> 'tax_id', '')::integer,
                'net', CASE WHEN COALESCE((e ->> 'gross_amount')::numeric, 0) = 0 THEN v_take ELSE round(v_take * (e ->> 'net_amount')::numeric / (e ->> 'gross_amount')::numeric, 2) END,
                'allocation_kind', CASE WHEN e ->> 'kind' IN ('deposit', 'deposit_refund') THEN 'deposit' WHEN e ->> 'kind' IN ('dunning_fee', 'late_interest') THEN 'fee'
                                        WHEN p_direction = 'expense' THEN 'charge' ELSE 'charge' END,
                'pl_category_code', e ->> 'pl_category_code', 'period_from', e ->> 'period_from', 'period_to', e ->> 'period_to', 'due_date', e ->> 'due_date',
                'tax_year', (e ->> 'tax_year')::integer, 'designated', (e ->> 'des_month')::boolean OR (e ->> 'des_kind')::boolean OR (e ->> 'des_fit')::boolean);
            v_left := v_left - v_take;
        END LOOP;
    END LOOP;
    -- Steueranteil je Zeile (Rest der Zeile)
    SELECT COALESCE(jsonb_agg(l || jsonb_build_object('tax', round((l ->> 'amount')::numeric - (l ->> 'net')::numeric, 2)) ORDER BY ord), '[]'::jsonb) INTO v_lines
      FROM jsonb_array_elements(v_lines) WITH ORDINALITY AS t(l, ord);

    v_allocated := p_amount - v_left;
    SELECT count(DISTINCT date_trunc('month', (l ->> 'period_from')::date)) INTO v_months FROM jsonb_array_elements(v_lines) l;
    IF v_months > 1 THEN v_flags := array_append(v_flags, 'multi_month'); END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v_lines) l WHERE (l ->> 'open_after')::numeric > 0) THEN v_flags := array_append(v_flags, 'partial'); END IF;
    IF p_payer_role IN ('third_party', 'guarantor') THEN v_flags := array_append(v_flags, 'third_party'); END IF;

    IF v_left > 0 THEN
        IF v_rem = 'refuse' THEN
            PERFORM immo_raise('overpayment', 'Der Betrag ist höher als die offenen Forderungen; bitte festlegen, was mit dem Rest geschehen soll', jsonb_build_object('remainder', v_left));
        END IF;
        v_role := CASE WHEN v_rem = 'credit' THEN 'tenant_credit' ELSE 'transit' END;
        v_cr := immo_posting_resolve(jsonb_build_object('owner_id', c.owner_id, 'account_role_code', v_role, 'on', p_on, 'contract_id', c.id));
        v_lines := v_lines || jsonb_build_object('charge_id', NULL, 'kind', v_role, 'amount', v_left, 'chart_id', NULLIF(v_cr ->> 'chart_id', '')::integer,
            'tax_id', NULL, 'net', v_left, 'tax', 0, 'allocation_kind', 'credit', 'remainder', true, 'remainder_handling', v_rem);
        v_flags := array_append(v_flags, 'overpaid');
    END IF;
    RETURN jsonb_build_object('contract_id', p_contract_id, 'strategy', v_strat, 'amount', p_amount, 'allocated', v_allocated, 'remainder', v_left, 'remainder_handling', v_rem,
                              'lines', v_lines, 'flags', to_jsonb(v_flags), 'designation', v_des, 'fit', v_fit IS NOT NULL);
END
$$;

-- Steuerjahr nach der Zehn-Tage-Regel (§ 11 EStG): regelmäßig wiederkehrende Beträge zählen zum Jahr der Fälligkeit, wenn sie binnen zehn Tagen um den Jahreswechsel fließen
CREATE OR REPLACE FUNCTION immo_p3_tax_year(p_on date, p_due date, p_owner_id integer) RETURNS integer LANGUAGE plpgsql STABLE AS $$
DECLARE v_n integer; v_b date;
BEGIN
    -- plpgsql statt sql: immo_legal_num steht in p5 (späte Bindung). Zehn-Tage-Regel: Zufluss UND Fälligkeit liegen beide im
    -- Fenster von n Tagen um den Jahreswechsel (bei n = 10 vom 22.12. bis 10.01.); dann zählt das Jahr der Fälligkeit.
    -- Der Abstand beider Tage darf also bis 2n - 1 Tage betragen, nicht nur n.
    IF p_due IS NULL OR p_on IS NULL OR extract(year FROM p_due) = extract(year FROM p_on) THEN RETURN extract(year FROM p_on)::integer; END IF;
    IF NOT COALESCE((SELECT l.apply_ten_day_rule FROM ledger_settings_immo l WHERE l.owner_id = p_owner_id AND l.valid_from <= p_on AND (l.valid_to IS NULL OR l.valid_to >= p_on) ORDER BY l.valid_from DESC LIMIT 1), true) THEN
        RETURN extract(year FROM p_on)::integer;
    END IF;
    v_n := COALESCE(immo_legal_num('tax.cash_window_days', 'DE', p_on, '', p_owner_id)::integer, 10);
    v_b := make_date(GREATEST(extract(year FROM p_on), extract(year FROM p_due))::integer, 1, 1);
    IF p_on BETWEEN v_b - v_n AND v_b + v_n - 1 AND p_due BETWEEN v_b - v_n AND v_b + v_n - 1 THEN RETURN extract(year FROM p_due)::integer; END IF;
    RETURN extract(year FROM p_on)::integer;
END
$$;

-- Kerngröße des Buchens: eine Zahlung (Teil des Umsatzes) für einen Vertrag samt Zuordnungen und Hauptbuchbuchung
CREATE OR REPLACE FUNCTION immo_p3_post_part(p_bank_transaction_id integer, p_contract_id integer, p_money numeric, p_plan jsonb, p_payer_role text DEFAULT 'tenant',
        p_payer_account_id integer DEFAULT NULL, p_method text DEFAULT 'manual', p_confidence numeric DEFAULT 1, p_suggestion_id bigint DEFAULT NULL,
        p_is_chargeback boolean DEFAULT false, p_reversal_of bigint DEFAULT NULL, p_employee_id integer DEFAULT NULL) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    bt       bank_transactions%ROWTYPE;
    c        contracts_immo%ROWTYPE;
    v_chart_bank integer;
    v_dir    text; v_sign integer;
    v_pay    bigint; v_gl integer; v_beleg text;
    l        record;
    v_remainder numeric := 0;
    v_on     date;
    v_label  text;
    v_aid    bigint; v_acc bigint;
    v_tax_chart integer; v_taxkey integer; v_link text; v_net numeric; v_tax numeric; v_money_alloc numeric;
    v_sum    numeric := 0;
    v_cnt    integer := 0;
BEGIN
    SELECT * INTO bt FROM bank_transactions WHERE id = p_bank_transaction_id;
    SELECT * INTO c FROM contracts_immo WHERE id = p_contract_id;
    v_on := bt.transdate;
    v_dir := (SELECT cty.direction_code FROM contract_types_immo cty WHERE cty.code = c.contract_type_code);
    v_sign := CASE WHEN COALESCE(v_dir, 'income') = 'expense' THEN -1 ELSE 1 END;
    SELECT chart_id INTO v_chart_bank FROM bank_accounts WHERE id = bt.local_bank_account_id;
    IF v_chart_bank IS NULL THEN PERFORM immo_raise('no_bank_chart', 'Dem Bankkonto ist kein Buchhaltungskonto zugewiesen', jsonb_build_object('bank_transaction_id', bt.id)); END IF;
    SELECT COALESCE(sum((x ->> 'amount')::numeric * CASE WHEN p_is_chargeback THEN -1 ELSE 1 END * v_sign), 0) INTO v_sum FROM jsonb_array_elements(p_plan -> 'lines') x;
    IF abs(v_sum - p_money) > 0.005 THEN
        PERFORM immo_raise('plan_sum', 'Die zugewiesenen Beträge ergeben nicht den Betrag der Zahlung', jsonb_build_object('plan_money', v_sum, 'money', p_money));
    END IF;
    SELECT COALESCE(sum((x ->> 'amount')::numeric), 0) INTO v_remainder FROM jsonb_array_elements(p_plan -> 'lines') x WHERE (x ->> 'remainder_handling') = 'open';

    INSERT INTO payments_immo (owner_id, contract_id, payer_party_id, payer_role_code, payer_account_id, direction_code, source_code, status_code, bank_transaction_id, bank_account_id,
            counterparty_iban, counterparty_name, purpose_text, end_to_end_id, transdate, value_date, amount, unallocated_amount, match_method_code, confidence, suggestion_id,
            posting_mode_code, tax_year, is_chargeback, reversal_of_payment_id, booked_at, booked_by)
    VALUES (c.owner_id, c.id, (SELECT party_id FROM payer_accounts_immo WHERE id = p_payer_account_id), p_payer_role, p_payer_account_id, COALESCE(v_dir, 'income'), 'bank', 'booked', bt.id, bt.local_bank_account_id,
            bt.remote_account_number, bt.remote_name, bt.purpose, bt.end_to_end_id, bt.transdate, bt.valutadate, p_money, v_remainder, p_method, p_confidence, p_suggestion_id,
            'gl_cash', extract(year FROM v_on)::integer, p_is_chargeback, p_reversal_of, now(), COALESCE(p_employee_id, immo_current_employee()))
    RETURNING id INTO v_pay;

    v_label := immo_p3_contract_label(c.id, v_on);
    v_beleg := immo_p3_next_beleg(v_chart_bank, v_on);
    INSERT INTO gl (reference, description, transdate, gldate, employee_id, taxincluded, notes)
    VALUES (v_beleg, left('Zahlung ' || COALESCE(v_label, c.contract_no, '') || ' ' || COALESCE(bt.purpose, ''), 250), v_on, CURRENT_DATE, p_employee_id, true,
            'Immoabrechnung Zahlung ' || v_pay)
    RETURNING id INTO v_gl;
    -- Bankbein: Geldeingang = Soll (negativ), Geldausgang = Haben (positiv)
    INSERT INTO acc_trans (trans_id, chart_id, amount, transdate, gldate, source, cleared, chart_link, tax_id, taxkey, memo)
    VALUES (v_gl, v_chart_bank, -p_money, v_on, CURRENT_DATE, v_beleg, false, (SELECT link FROM chart WHERE id = v_chart_bank), 0, 0, 'Beleg ' || v_beleg || ' · ' || COALESCE(v_label, ''))
    RETURNING acc_trans_id INTO v_acc;
    INSERT INTO bank_transaction_acc_trans (bank_transaction_id, acc_trans_id, gl_id) VALUES (bt.id, v_acc, v_gl);

    FOR l IN SELECT * FROM jsonb_to_recordset(p_plan -> 'lines') AS t(charge_id bigint, kind text, amount numeric, chart_id integer, tax_id integer, net numeric, tax numeric,
                                                                      allocation_kind text, pl_category_code text, period_from date, period_to date, due_date date, remainder_handling text) LOOP
        IF l.chart_id IS NULL THEN
            PERFORM immo_raise('no_account', 'Für diese Zahlung ist kein Buchhaltungskonto hinterlegt; bitte die Konten in den Einstellungen prüfen', jsonb_build_object('charge_id', l.charge_id, 'kind', l.kind));
        END IF;
        v_net := COALESCE(l.net, l.amount) * CASE WHEN p_is_chargeback THEN -1 ELSE 1 END;
        v_tax := COALESCE(l.tax, 0) * CASE WHEN p_is_chargeback THEN -1 ELSE 1 END;
        v_money_alloc := (l.amount * CASE WHEN p_is_chargeback THEN -1 ELSE 1 END);
        INSERT INTO payment_allocations_immo (payment_id, charge_id, allocation_kind_code, amount, chart_id, tax_id, net_amount, tax_amount, pl_category_code,
                accrual_period_from, accrual_period_to, tax_year, gl_id)
        VALUES (v_pay, l.charge_id, COALESCE(l.allocation_kind, 'charge'), v_money_alloc, l.chart_id, l.tax_id, v_net, v_tax, l.pl_category_code, l.period_from, l.period_to,
                immo_p3_tax_year(v_on, l.due_date, c.owner_id), v_gl)
        RETURNING id INTO v_aid;
        -- Gegenbein (Erlös/Aufwand) mit Nettobetrag, Steuerbein auf das Steuerkonto
        v_net := v_net * v_sign; v_tax := v_tax * v_sign;
        SELECT t.taxkey INTO v_taxkey FROM tax t WHERE t.id = l.tax_id;
        INSERT INTO acc_trans (trans_id, chart_id, amount, transdate, gldate, source, cleared, chart_link, tax_id, taxkey, memo)
        VALUES (v_gl, l.chart_id, v_net + CASE WHEN l.tax_id IS NULL THEN v_tax ELSE 0 END, v_on, CURRENT_DATE, v_beleg, false, (SELECT link FROM chart WHERE id = l.chart_id),
                COALESCE(l.tax_id, 0), COALESCE(v_taxkey, 0), 'Beleg ' || v_beleg || ' · ' || COALESCE(l.kind, ''))
        RETURNING acc_trans_id INTO v_acc;
        UPDATE payment_allocations_immo SET acc_trans_id = v_acc WHERE id = v_aid;
        INSERT INTO bank_transaction_acc_trans (bank_transaction_id, acc_trans_id, gl_id) VALUES (bt.id, v_acc, v_gl);
        IF l.tax_id IS NOT NULL AND v_tax <> 0 THEN
            SELECT t.chart_id INTO v_tax_chart FROM tax t WHERE t.id = l.tax_id;
            IF v_tax_chart IS NULL THEN PERFORM immo_raise('no_tax_account', 'Für den Steuersatz ist kein Steuerkonto hinterlegt', jsonb_build_object('tax_id', l.tax_id)); END IF;
            INSERT INTO acc_trans (trans_id, chart_id, amount, transdate, gldate, source, cleared, chart_link, tax_id, taxkey, memo)
            VALUES (v_gl, v_tax_chart, v_tax, v_on, CURRENT_DATE, v_beleg, false, (SELECT link FROM chart WHERE id = v_tax_chart), l.tax_id, COALESCE(v_taxkey, 0),
                    'Beleg ' || v_beleg || ' · Steuer')
            RETURNING acc_trans_id INTO v_acc;
            INSERT INTO bank_transaction_acc_trans (bank_transaction_id, acc_trans_id, gl_id) VALUES (bt.id, v_acc, v_gl);
        END IF;
        v_cnt := v_cnt + 1;
    END LOOP;
    -- Summe je Beleg muss null sein
    IF (SELECT abs(sum(amount)) FROM acc_trans WHERE trans_id = v_gl) > 0.005 THEN
        PERFORM immo_raise('gl_unbalanced', 'Die Buchung für die Buchhaltung geht nicht auf (Soll und Haben sind ungleich)', jsonb_build_object('gl_id', v_gl, 'sum', (SELECT sum(amount) FROM acc_trans WHERE trans_id = v_gl)));
    END IF;
    UPDATE payments_immo SET gl_id = v_gl, bank_booking_ref = v_beleg WHERE id = v_pay;
    RETURN v_pay;
END
$$;

-- Abschluss des Umsatzes (Portierung _finalizeBankTransactionBooking) und Wiedereröffnung
CREATE OR REPLACE FUNCTION immo_p3_bank_finalize(p_bank_transaction_id integer, p_open boolean DEFAULT false) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF p_open THEN
        UPDATE bank_transactions SET cleared = false WHERE id = p_bank_transaction_id;
        INSERT INTO bank_transactions_ext (bank_transaction_id, match_status) VALUES (p_bank_transaction_id, 'unmatched')
            ON CONFLICT (bank_transaction_id) DO UPDATE SET match_status = EXCLUDED.match_status;
    ELSE
        DELETE FROM bank_transaction_matches WHERE bank_transaction_id = p_bank_transaction_id;
        UPDATE bank_transactions SET cleared = true WHERE id = p_bank_transaction_id;
        INSERT INTO bank_transactions_ext (bank_transaction_id, match_status) VALUES (p_bank_transaction_id, 'booked')
            ON CONFLICT (bank_transaction_id) DO UPDATE SET match_status = EXCLUDED.match_status;
    END IF;
END
$$;

-- Lernen: Zahler-Konto (IBAN) und Regel anlegen oder Treffer zählen
CREATE OR REPLACE FUNCTION immo_p3_learn(p_contract_id integer, p_bank_transaction_id integer, p_payer_role text, p_kinds text[] DEFAULT NULL) RETURNS integer LANGUAGE plpgsql AS $$
DECLARE bt bank_transactions%ROWTYPE; v_id integer; v_iban text;
BEGIN
    SELECT * INTO bt FROM bank_transactions WHERE id = p_bank_transaction_id;
    v_iban := upper(regexp_replace(COALESCE(bt.remote_account_number, ''), '\s', '', 'g'));
    IF v_iban = '' THEN RETURN NULL; END IF;
    SELECT id INTO v_id FROM payer_accounts_immo WHERE contract_id = p_contract_id AND upper(regexp_replace(COALESCE(iban, ''), '\s', '', 'g')) = v_iban AND valid_to IS NULL ORDER BY id LIMIT 1;
    IF v_id IS NULL THEN
        INSERT INTO payer_accounts_immo (contract_id, payer_role_code, iban, holder_name, is_learned, hit_count, last_hit_at, source_code, valid_from)
        VALUES (p_contract_id, p_payer_role, v_iban, bt.remote_name, true, 1, now(), 'import', bt.transdate) RETURNING id INTO v_id;
        IF p_kinds IS NOT NULL THEN
            INSERT INTO payer_account_charge_kinds_immo (payer_account_id, charge_kind_code) SELECT v_id, unnest(p_kinds);
        END IF;
    ELSE
        UPDATE payer_accounts_immo SET hit_count = COALESCE(hit_count, 0) + 1, last_hit_at = now() WHERE id = v_id;
    END IF;
    RETURN v_id;
END
$$;

-- Das Bankkonto des Umsatzes muss zum Eigentümer gehören (nur wenn der Eigentümer Bankkonten hinterlegt hat)
CREATE OR REPLACE FUNCTION immo_p3_assert_bank_owner(p_bank_account_id integer, p_on date, p_owner_id integer) RETURNS void LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM ledger_bank_accounts_immo WHERE owner_id = p_owner_id)
       AND NOT EXISTS (SELECT 1 FROM ledger_bank_accounts_immo l WHERE l.owner_id = p_owner_id AND l.bank_account_id = p_bank_account_id
                        AND l.valid_from <= p_on AND (l.valid_to IS NULL OR l.valid_to >= p_on)) THEN
        PERFORM immo_raise('wrong_bank_account', 'Das Bankkonto des Umsatzes gehört nicht zu diesem Eigentümer', jsonb_build_object('bank_account_id', p_bank_account_id, 'owner_id', p_owner_id));
    END IF;
END
$$;

-- Ist der Bankumsatz noch frei? Gebucht (cleared), im Hauptbuch verknüpft oder schon einem Vertrag zugeordnet gilt als belegt
CREATE OR REPLACE FUNCTION immo_p3_assert_bank_free(p_bank_transaction_id integer) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF COALESCE((SELECT cleared FROM bank_transactions WHERE id = p_bank_transaction_id), false)
       OR EXISTS (SELECT 1 FROM bank_transaction_acc_trans WHERE bank_transaction_id = p_bank_transaction_id)
       OR EXISTS (SELECT 1 FROM payments_immo WHERE bank_transaction_id = p_bank_transaction_id AND status_code <> 'reversed') THEN
        PERFORM immo_raise('bank_transaction_booked', 'Der Bankumsatz ist bereits verbucht oder einem anderen Vertrag zugewiesen', jsonb_build_object('bank_transaction_id', p_bank_transaction_id));
    END IF;
END
$$;

-- C4 Buchen: Plan (oder berechnet) → Zahlung, Zuordnung, Hauptbuch, Umsatz erledigt; wiederholbar ohne Doppelbuchung
CREATE OR REPLACE FUNCTION immo_payment_book(p_bank_transaction_id integer, p_contract_id integer, p_plan jsonb DEFAULT NULL, p_employee_id integer DEFAULT NULL,
        p_payer_role text DEFAULT 'tenant', p_payer_account_id integer DEFAULT NULL, p_method text DEFAULT 'manual', p_confidence numeric DEFAULT 1,
        p_suggestion_id bigint DEFAULT NULL, p_learn boolean DEFAULT true, p_purpose_override text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    bt     bank_transactions%ROWTYPE;
    c      contracts_immo%ROWTYPE;
    v_dir  text;
    v_plan jsonb := p_plan;
    v_pay  bigint;
    v_closed date;
    v_exist payments_immo%ROWTYPE;
    v_kinds text[];
    v_has_lba boolean;
BEGIN
    IF p_employee_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee_id::text, true); END IF;
    SELECT * INTO bt FROM bank_transactions WHERE id = p_bank_transaction_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Bankumsatz nicht gefunden', jsonb_build_object('bank_transaction_id', p_bank_transaction_id)); END IF;
    SELECT * INTO c FROM contracts_immo WHERE id = p_contract_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vertrag nicht gefunden', jsonb_build_object('contract_id', p_contract_id)); END IF;
    IF c.owner_id IS NULL THEN PERFORM immo_raise('no_owner', 'Der Vertrag hat keinen Eigentümer', jsonb_build_object('contract_id', p_contract_id)); END IF;

    SELECT * INTO v_exist FROM payments_immo WHERE bank_transaction_id = bt.id AND contract_id = c.id AND status_code <> 'reversed' LIMIT 1;
    IF FOUND THEN RETURN jsonb_build_object('payment_id', v_exist.id, 'already_booked', true, 'gl_id', v_exist.gl_id); END IF;
    -- Derselbe Umsatz darf nicht für einen ANDEREN Vertrag oder über den Standardweg des ERP (cleared, Verknüpfung zum Hauptbuch) schon gebucht sein:
    -- sonst entstünde dieselbe Geldbewegung zweimal im Hauptbuch
    PERFORM immo_p3_assert_bank_free(bt.id);

    -- Bankkonto gehört zum Eigentümer (nur wenn der Eigentümer Bankkonten hinterlegt hat)
    PERFORM immo_p3_assert_bank_owner(bt.local_bank_account_id, bt.transdate, c.owner_id);
    SELECT closedto INTO v_closed FROM defaults LIMIT 1;
    IF v_closed IS NOT NULL AND bt.transdate <= v_closed THEN
        PERFORM immo_raise('period_closed', 'Die Buchführung ist bis zu diesem Datum abgeschlossen', jsonb_build_object('transdate', bt.transdate, 'closedto', v_closed));
    END IF;
    IF immo_p3_period_locked(c.owner_id, bt.transdate) THEN
        PERFORM immo_raise('period_closed', 'Der Zeitraum ist bereits abgeschlossen', jsonb_build_object('transdate', bt.transdate));
    END IF;

    v_dir := COALESCE((SELECT cty.direction_code FROM contract_types_immo cty WHERE cty.code = c.contract_type_code), 'income');
    IF v_plan IS NULL THEN
        IF (bt.amount > 0 AND v_dir = 'expense') OR (bt.amount < 0 AND v_dir = 'income') THEN
            PERFORM immo_raise('direction_mismatch', 'Der Umsatz passt nicht zum Vertrag: Ein Geldeingang lässt sich keinem Vertrag zuweisen, aus dem Sie zahlen, und umgekehrt', jsonb_build_object('amount', bt.amount, 'direction', v_dir));
        END IF;
        IF p_payer_account_id IS NOT NULL THEN
            SELECT array_agg(charge_kind_code) INTO v_kinds FROM payer_account_charge_kinds_immo WHERE payer_account_id = p_payer_account_id;
        END IF;
        v_plan := immo_payment_plan(c.id, abs(bt.amount), bt.transdate, COALESCE(p_purpose_override, bt.purpose), p_payer_role, NULL, NULL, v_kinds, v_dir);
    END IF;
    v_pay := immo_p3_post_part(bt.id, c.id, bt.amount, v_plan, p_payer_role, p_payer_account_id, p_method, p_confidence, p_suggestion_id, false, NULL, p_employee_id);
    PERFORM immo_p3_bank_finalize(bt.id);
    IF p_suggestion_id IS NOT NULL THEN UPDATE payment_suggestions_immo SET status_code = 'accepted', payment_id = v_pay WHERE id = p_suggestion_id; END IF;
    UPDATE payment_suggestions_immo SET status_code = 'stale' WHERE bank_transaction_id = bt.id AND payment_id IS NULL AND status_code = 'open';
    IF p_learn THEN PERFORM immo_p3_learn(c.id, bt.id, p_payer_role, v_kinds); END IF;
    PERFORM immo_audit_event('insert', 'payment', v_pay, 'Zahlung gebucht', jsonb_build_object('bank_transaction_id', bt.id, 'contract_id', c.id, 'amount', bt.amount));
    RETURN jsonb_build_object('payment_id', v_pay, 'already_booked', false, 'gl_id', (SELECT gl_id FROM payments_immo WHERE id = v_pay), 'plan', v_plan,
                              'unallocated', (SELECT unallocated_amount FROM payments_immo WHERE id = v_pay));
END
$$;

-- Sammelzahlung: ein Umsatz, mehrere Verträge. p_parts = [{contract_id, amount}]; der Rest (Umsatz minus Teile) wird auf den ersten Vertrag als Guthaben gebucht
CREATE OR REPLACE FUNCTION immo_payment_book_multi(p_bank_transaction_id integer, p_parts jsonb, p_employee_id integer DEFAULT NULL, p_payer_role text DEFAULT 'tenant') RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    bt bank_transactions%ROWTYPE; x record; v_sum numeric := 0; v_ids jsonb := '[]'::jsonb; v_pay bigint; v_plan jsonb; v_c contracts_immo%ROWTYPE; v_dir text;
    v_closed date; v_first integer; v_abs numeric; v_n integer := 0;
BEGIN
    SELECT * INTO bt FROM bank_transactions WHERE id = p_bank_transaction_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Bankumsatz nicht gefunden', jsonb_build_object('bank_transaction_id', p_bank_transaction_id)); END IF;
    IF p_employee_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee_id::text, true); END IF;
    IF jsonb_typeof(p_parts) <> 'array' OR jsonb_array_length(p_parts) = 0 THEN PERFORM immo_raise('param', 'Die Teile der Sammelzahlung fehlen'); END IF;
    FOR x IN SELECT e FROM jsonb_array_elements(p_parts) e LOOP
        IF jsonb_typeof(x.e) <> 'object' OR immo_pj_int(x.e, 'contract_id') IS NULL OR COALESCE(immo_p3_num(x.e, 'amount'), 0) <= 0 THEN
            PERFORM immo_raise('param', 'Jeder Teil braucht contract_id und einen Betrag größer 0');
        END IF;
    END LOOP;
    SELECT COALESCE(sum(immo_p3_num(e, 'amount')), 0) INTO v_sum FROM jsonb_array_elements(p_parts) e;
    IF v_sum > abs(bt.amount) + 0.005 THEN PERFORM immo_raise('multi_sum', 'Die Teilbeträge sind zusammen höher als der Umsatz', jsonb_build_object('parts', v_sum, 'amount', bt.amount)); END IF;
    IF EXISTS (SELECT 1 FROM payments_immo WHERE bank_transaction_id = bt.id AND status_code <> 'reversed') THEN
        RETURN jsonb_build_object('already_booked', true, 'payment_ids', (SELECT jsonb_agg(id) FROM payments_immo WHERE bank_transaction_id = bt.id AND status_code <> 'reversed'));
    END IF;
    PERFORM immo_p3_assert_bank_free(bt.id);
    SELECT closedto INTO v_closed FROM defaults LIMIT 1;
    IF v_closed IS NOT NULL AND bt.transdate <= v_closed THEN PERFORM immo_raise('period_closed', 'Die Buchführung ist bis zu diesem Datum abgeschlossen', jsonb_build_object('closedto', v_closed)); END IF;
    FOR x IN SELECT immo_pj_int(e, 'contract_id') AS contract_id, immo_p3_num(e, 'amount') AS amount FROM jsonb_array_elements(p_parts) e LOOP
        v_n := v_n + 1;
        IF v_first IS NULL THEN v_first := x.contract_id; END IF;
        SELECT * INTO v_c FROM contracts_immo WHERE id = x.contract_id;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vertrag nicht gefunden', jsonb_build_object('contract_id', x.contract_id)); END IF;
        IF v_c.owner_id IS NULL THEN PERFORM immo_raise('no_owner', 'Der Vertrag hat keinen Eigentümer', jsonb_build_object('contract_id', x.contract_id)); END IF;
        PERFORM immo_p3_assert_bank_owner(bt.local_bank_account_id, bt.transdate, v_c.owner_id);
        v_dir := COALESCE((SELECT direction_code FROM contract_types_immo WHERE code = v_c.contract_type_code), 'income');
        v_plan := immo_payment_plan(x.contract_id, x.amount, bt.transdate, bt.purpose, p_payer_role, NULL, NULL, NULL, v_dir);
        v_pay := immo_p3_post_part(bt.id, x.contract_id, CASE WHEN v_dir = 'expense' THEN -x.amount ELSE x.amount END, v_plan, p_payer_role, NULL, 'manual', 1, NULL, false, NULL, p_employee_id);
        v_ids := v_ids || to_jsonb(v_pay);
    END LOOP;
    v_abs := abs(bt.amount) - v_sum;
    IF v_abs > 0.005 THEN
        -- Rest als Guthaben beim ersten Vertrag
        v_c := (SELECT c FROM contracts_immo c WHERE id = v_first);
        v_dir := COALESCE((SELECT direction_code FROM contract_types_immo WHERE code = v_c.contract_type_code), 'income');
        v_plan := jsonb_build_object('lines', jsonb_build_array(jsonb_build_object('charge_id', NULL, 'kind', 'tenant_credit', 'amount', v_abs,
                    'chart_id', NULLIF(immo_posting_resolve(jsonb_build_object('owner_id', v_c.owner_id, 'account_role_code', 'tenant_credit', 'on', bt.transdate)) ->> 'chart_id', '')::integer,
                    'net', v_abs, 'tax', 0, 'allocation_kind', 'credit')));
        -- das Unique (Umsatz, Vertrag) verbietet eine zweite Zahlung auf denselben Vertrag: Rest geht auf den ersten Vertrag nur, wenn dort keine Zahlung ist
        IF NOT EXISTS (SELECT 1 FROM payments_immo WHERE bank_transaction_id = bt.id AND contract_id = v_first AND status_code <> 'reversed') THEN
            v_pay := immo_p3_post_part(bt.id, v_first, CASE WHEN bt.amount < 0 THEN -v_abs ELSE v_abs END, v_plan, p_payer_role, NULL, 'manual', 1, NULL, false, NULL, p_employee_id);
            v_ids := v_ids || to_jsonb(v_pay);
        ELSE
            PERFORM immo_raise('multi_remainder', 'Die Teilbeträge ergeben nicht den Betrag des Umsatzes; bitte den Rest einem Vertrag zuweisen', jsonb_build_object('remainder', v_abs));
        END IF;
    END IF;
    PERFORM immo_p3_bank_finalize(bt.id);
    RETURN jsonb_build_object('already_booked', false, 'payment_ids', v_ids, 'parts', v_n);
END
$$;

-- C5 Rückgängig: Gegenbuchung im Hauptbuch, Zuordnungen aufgehoben, Umsatz wieder offen
CREATE OR REPLACE FUNCTION immo_payment_reverse(p_payment_id bigint, p_reason text, p_employee_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    p payments_immo%ROWTYPE;
    v_gl integer; v_new_gl integer; v_beleg text; r record; v_closed date;
BEGIN
    IF p_reason IS NULL OR length(btrim(p_reason)) < 3 THEN PERFORM immo_raise('reason_required', 'Das Rückgängigmachen braucht eine Begründung'); END IF;
    IF p_employee_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee_id::text, true); END IF;
    SELECT * INTO p FROM payments_immo WHERE id = p_payment_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Zahlung nicht gefunden', jsonb_build_object('payment_id', p_payment_id)); END IF;
    IF p.status_code = 'reversed' THEN RETURN jsonb_build_object('payment_id', p.id, 'already_reversed', true); END IF;
    SELECT closedto INTO v_closed FROM defaults LIMIT 1;
    IF v_closed IS NOT NULL AND p.transdate <= v_closed THEN PERFORM immo_raise('period_closed', 'Die Buchführung ist abgeschlossen, die Zahlung kann nicht rückgängig gemacht werden', jsonb_build_object('closedto', v_closed)); END IF;
    IF immo_p3_period_locked(p.owner_id, p.transdate) THEN PERFORM immo_raise('period_closed', 'Der Zeitraum ist abgeschlossen und lässt sich nicht mehr ändern', jsonb_build_object('transdate', p.transdate)); END IF;
    IF EXISTS (SELECT 1 FROM payments_immo x WHERE x.reversal_of_payment_id = p.id AND x.status_code <> 'reversed') THEN
        PERFORM immo_raise('has_chargeback', 'Zur Zahlung gibt es eine Rücklastschrift', jsonb_build_object('payment_id', p.id));
    END IF;
    v_gl := p.gl_id;
    IF v_gl IS NOT NULL THEN
        v_beleg := immo_p3_next_beleg((SELECT chart_id FROM bank_accounts WHERE id = p.bank_account_id), CURRENT_DATE);
        INSERT INTO gl (reference, description, transdate, gldate, employee_id, taxincluded, notes, storno, storno_id)
        SELECT v_beleg, left('Storno ' || g.description, 250), g.transdate, CURRENT_DATE, p_employee_id, true, 'Storno zu Beleg ' || g.reference || ': ' || p_reason, true, g.id FROM gl g WHERE g.id = v_gl
        RETURNING id INTO v_new_gl;
        INSERT INTO acc_trans (trans_id, chart_id, amount, transdate, gldate, source, cleared, chart_link, tax_id, taxkey, memo)
        SELECT v_new_gl, a.chart_id, -a.amount, a.transdate, CURRENT_DATE, v_beleg, false, a.chart_link, a.tax_id, a.taxkey, 'Storno ' || COALESCE(a.memo, '') FROM acc_trans a WHERE a.trans_id = v_gl;
        UPDATE gl SET storno = true WHERE id = v_gl;
        DELETE FROM bank_transaction_acc_trans WHERE gl_id = v_gl;
    END IF;
    UPDATE payment_allocations_immo SET reversed_at = now(), reversed_by = COALESCE(p_employee_id, immo_current_employee()) WHERE payment_id = p.id AND reversed_at IS NULL;
    UPDATE payments_immo SET status_code = 'reversed', reversed_at = now(), reversed_by = COALESCE(p_employee_id, immo_current_employee()), reverse_reason = p_reason WHERE id = p.id;
    IF p.bank_transaction_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM payments_immo x WHERE x.bank_transaction_id = p.bank_transaction_id AND x.status_code <> 'reversed') THEN
        PERFORM immo_p3_bank_finalize(p.bank_transaction_id, true);
    END IF;
    UPDATE payment_suggestions_immo SET status_code = 'open', payment_id = NULL WHERE payment_id = p.id;
    PERFORM immo_audit_event('update', 'payment', p.id, p_reason, jsonb_build_object('gl_id', v_gl, 'storno_gl_id', v_new_gl));
    RETURN jsonb_build_object('payment_id', p.id, 'storno_gl_id', v_new_gl, 'already_reversed', false);
END
$$;

-- Rücklastschrift: eigene Zahlung mit negativen Zuordnungen auf dieselben Sollstellungen, optional mit Gebühr als Sollstellung
CREATE OR REPLACE FUNCTION immo_payment_chargeback(p_payment_id bigint, p_bank_transaction_id integer, p_fee numeric DEFAULT NULL, p_reason text DEFAULT NULL, p_employee_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    p payments_immo%ROWTYPE; bt bank_transactions%ROWTYPE; v_plan jsonb; v_new bigint; v_fee_id bigint; v_c contracts_immo%ROWTYPE; v_sign integer;
BEGIN
    IF p_employee_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee_id::text, true); END IF;
    SELECT * INTO p FROM payments_immo WHERE id = p_payment_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Zahlung nicht gefunden', jsonb_build_object('payment_id', p_payment_id)); END IF;
    IF p.status_code = 'reversed' OR p.is_chargeback THEN PERFORM immo_raise('chargeback_invalid', 'Die Zahlung ist bereits rückgängig gemacht oder selbst eine Rücklastschrift', jsonb_build_object('payment_id', p.id)); END IF;
    IF EXISTS (SELECT 1 FROM payments_immo WHERE reversal_of_payment_id = p.id AND status_code <> 'reversed') THEN
        RETURN jsonb_build_object('payment_id', p.id, 'already_charged_back', true);
    END IF;
    SELECT * INTO bt FROM bank_transactions WHERE id = p_bank_transaction_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Bankumsatz der Rücklastschrift nicht gefunden', jsonb_build_object('bank_transaction_id', p_bank_transaction_id)); END IF;
    SELECT * INTO v_c FROM contracts_immo WHERE id = p.contract_id;
    v_sign := CASE WHEN p.direction_code = 'expense' THEN -1 ELSE 1 END;
    IF abs(bt.amount + p.amount) > 0.005 THEN PERFORM immo_raise('chargeback_amount', 'Der Betrag der Rücklastschrift entspricht nicht der Ursprungszahlung', jsonb_build_object('payment', p.amount, 'bank', bt.amount)); END IF;
    SELECT jsonb_build_object('lines', COALESCE(jsonb_agg(jsonb_build_object('charge_id', a.charge_id, 'kind', COALESCE(ch.charge_kind_code, 'credit'), 'amount', a.amount * v_sign * v_sign, 'chart_id', a.chart_id, 'tax_id', a.tax_id,
                'net', a.net_amount, 'tax', a.tax_amount, 'allocation_kind', a.allocation_kind_code, 'pl_category_code', a.pl_category_code, 'period_from', a.accrual_period_from,
                'period_to', a.accrual_period_to, 'due_date', ch.due_date) ORDER BY a.id), '[]'::jsonb)) INTO v_plan
      FROM payment_allocations_immo a LEFT JOIN charges_immo ch ON ch.id = a.charge_id WHERE a.payment_id = p.id AND a.reversed_at IS NULL;
    v_new := immo_p3_post_part(bt.id, p.contract_id, bt.amount, v_plan, p.payer_role_code, p.payer_account_id, 'manual', 1, NULL, true, p.id, p_employee_id);
    PERFORM immo_p3_bank_finalize(bt.id);
    IF COALESCE(p_fee, 0) > 0 THEN
        v_fee_id := (immo_manual_charge_save(p.contract_id, 'dunning_fee', bt.transdate, bt.transdate, bt.transdate, p_fee, 0, 'Rücklastschriftgebühr', p_employee_id) ->> 'charge_id')::bigint;
    END IF;
    PERFORM immo_audit_event('insert', 'payment', v_new, COALESCE(p_reason, 'Rücklastschrift'), jsonb_build_object('original_payment_id', p.id, 'fee_charge_id', v_fee_id));
    RETURN jsonb_build_object('payment_id', v_new, 'original_payment_id', p.id, 'fee_charge_id', v_fee_id, 'already_charged_back', false);
END
$$;

COMMENT ON FUNCTION immo_p3_next_beleg(integer, date) IS 'Immo Zahlungen: nächste fortlaufende Belegnummer des Geldkontos im Jahr (Portierung von nextBelegnummer, mit Sperre je Konto und Jahr)';
COMMENT ON FUNCTION immo_p3_designation(text, date) IS 'Immo Zahlungen: Tilgungsbestimmung aus dem Verwendungszweck (Monat und Jahr, Kaution, Abrechnung, Mahnkosten, Zinsen)';
COMMENT ON FUNCTION immo_payment_plan(integer, numeric, date, text, text, text, text, text[], text) IS 'Immo Zahlungen: Verteilung eines Betrags auf offene Sollstellungen nach § 366/367 BGB (Bestimmung, nicht gedeckte Arten des Dritten, Kosten und Zinsen, Fälligkeit, Verzug, Alter; anteilig centgenau), Rest als Guthaben oder offen';
COMMENT ON FUNCTION immo_p3_tax_year(date, date, integer) IS 'Immo Zahlungen: Steuerjahr der Zuordnung nach der Zehn-Tage-Regel (§ 11 EStG, Parameter tax.cash_window_days)';
COMMENT ON FUNCTION immo_p3_post_part(integer, integer, numeric, jsonb, text, integer, text, numeric, bigint, boolean, bigint, integer) IS 'Immo Zahlungen: legt Zahlung, Zuordnungen und Hauptbuchbuchung (gl, acc_trans, Verknüpfung zum Umsatz) an; Summe je Beleg null';
COMMENT ON FUNCTION immo_p3_bank_finalize(integer, boolean) IS 'Immo Zahlungen: schließt den Bankumsatz ab (cleared, match_status booked) oder öffnet ihn wieder';
COMMENT ON FUNCTION immo_p3_learn(integer, integer, text, text[]) IS 'Immo Zahlungen: legt ein Zahler-Konto (IBAN) an oder zählt den Treffer, damit der Zahler künftig erkannt wird';
COMMENT ON FUNCTION immo_payment_book(integer, integer, jsonb, integer, text, integer, text, numeric, bigint, boolean, text) IS 'Immo Zahlungen: bucht einen Bankumsatz (Plan oder berechnet) als Zahlung mit Zuordnung und Hauptbuch; erneuter Aufruf liefert already_booked';
COMMENT ON FUNCTION immo_payment_book_multi(integer, jsonb, integer, text) IS 'Immo Zahlungen: Sammelzahlung, ein Umsatz wird auf mehrere Verträge verteilt';
COMMENT ON FUNCTION immo_payment_reverse(bigint, text, integer) IS 'Immo Zahlungen: macht eine Zahlung rückgängig (Gegenbuchung im Hauptbuch, Zuordnungen aufgehoben, Umsatz wieder offen)';
COMMENT ON FUNCTION immo_payment_chargeback(bigint, integer, numeric, text, integer) IS 'Immo Zahlungen: Rücklastschrift als Zahlung mit negativen Zuordnungen, optional Gebühr als Sollstellung';
COMMENT ON FUNCTION immo_p3_assert_bank_free(integer) IS 'Immo Zahlungen: verhindert die Doppelbuchung eines Bankumsatzes (cleared, Hauptbuchverknüpfung oder schon zugeordnet), auch über Verträge hinweg';
COMMENT ON FUNCTION immo_p3_assert_bank_owner(integer, date, integer) IS 'Immo Zahlungen: prüft, dass das Bankkonto des Umsatzes zum Eigentümer des Vertrags gehört (wenn Konten hinterlegt sind)';
