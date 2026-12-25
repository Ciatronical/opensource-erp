-- p4a-finance.sql: Paket P4, Teil A: Erwerb, Finanzierung, Steuer (Bereich 50, 81, 86)
--
-- Inhalt: Hilfen (Monatsaddition, 30/360, Rechtsparameter als Zahl), Darlehen (Tilgungsplan, Saldo, § 489 BGB, Jahreszinsen, Zerlegung
-- einer Bankzahlung), Anschaffungskosten und Kaufpreisaufteilung, AfA, anschaffungsnahe Herstellungskosten, Spekulationsfrist,
-- verbilligte Vermietung, Kennzahlen, Grundsteuerraten.
--
-- Abweichungen vom Entwurf (Schema gewinnt):
--  * Der Entwurf nennt acquisition_contract_date; im Schema ist acquisitions_immo.acquisition_date der Beurkundungstag nach § 23 EStG
--    (Spaltenkommentar). Die Spekulationsfrist läuft ab diesem Tag (F-34), nicht ab Eigentumsumschreibung.
--  * Die Vergleichsmiete steht im Schema in comparative_rents_immo (rent_per_m2_mid, service_charges_per_m2), nicht in local_comparative_rents_immo.
--  * Ein Vertragsabschnitt (loan_terms_immo) gilt für den ersten Zinstag einer Periode (Tag nach der vorigen Fälligkeit).
--  * Die Ausgabe der Tilgungsplanzeilen ist je Zeile auf Cent gerundet; Summen werden aus den ungerundeten Werten gebildet und auf
--    Cent gerundet. Die Differenz zwischen Summe der Zeilen und Summe steht als rounding_difference im Ergebnis.
--  * Laufzeit Testfall 1 des Entwurfs: der Entwurf nennt 28,64 Jahre, rechnerisch sind es 344 Raten (28,67 Jahre).
-- Regeln: Rechtswerte nur über immo_legal_param (nichts im Code), Fehler über immo_raise, Geld in numeric, Rundung am Ergebnis.

-- A  Hilfen --------------------------------------------------------------------------------------------------------------

-- Monatsaddition mit Monatsende-Regel (31.01. plus 1 Monat = 28./29.02.), § 188 Abs. 3 BGB
CREATE OR REPLACE FUNCTION immo_add_months(p_date date, p_months integer) RETURNS date LANGUAGE sql IMMUTABLE AS $$
    SELECT (p_date + make_interval(months => p_months))::date
$$;

-- Zahl aus einer Nutzlast; falscher Typ ergibt IMMO_PARAM statt PostgreSQL-Rohfehler
CREATE OR REPLACE FUNCTION immo_p4_num(p jsonb, k text) RETURNS numeric LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_t text := NULLIF(btrim(p ->> k), '');
BEGIN
    IF v_t IS NULL THEN RETURN NULL; END IF;
    IF v_t !~ '^-?[0-9]{1,15}(\.[0-9]{1,8})?$' THEN
        PERFORM immo_raise('param', 'Der Wert muss eine Zahl sein', jsonb_build_object('field', k));
    END IF;
    RETURN v_t::numeric;
END
$$;

-- Rechtsparameter als Zahl, Text, Datum (aus der Parametertabelle, nie aus dem Code); fehlt er, kommt NULL
CREATE OR REPLACE FUNCTION immo_p4_pnum(p_key text, p_on date DEFAULT CURRENT_DATE, p_owner integer DEFAULT NULL, p_region text DEFAULT 'DE') RETURNS numeric LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN NULLIF(immo_legal_param(p_key, COALESCE(p_region, 'DE'), COALESCE(p_on, CURRENT_DATE), '', p_owner, false) ->> 'value_numeric', '')::numeric;
END
$$;
CREATE OR REPLACE FUNCTION immo_p4_ptext(p_key text, p_on date DEFAULT CURRENT_DATE, p_owner integer DEFAULT NULL, p_region text DEFAULT 'DE') RETURNS text LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN NULLIF(immo_legal_param(p_key, COALESCE(p_region, 'DE'), COALESCE(p_on, CURRENT_DATE), '', p_owner, false) ->> 'value_text', '');
END
$$;
CREATE OR REPLACE FUNCTION immo_p4_pdate(p_key text, p_on date DEFAULT CURRENT_DATE, p_owner integer DEFAULT NULL, p_region text DEFAULT 'DE') RETURNS date LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN NULLIF(immo_legal_param(p_key, COALESCE(p_region, 'DE'), COALESCE(p_on, CURRENT_DATE), '', p_owner, false) ->> 'value_date', '')::date;
END
$$;

-- Pflicht-Rechtsparameter: fehlt der Wert zum Stichtag, ist das ein Fehler. Es wird nie ein gesetzlicher Wert aus dem Code angenommen.
CREATE OR REPLACE FUNCTION immo_p4_preq(p_key text, p_on date DEFAULT CURRENT_DATE, p_owner integer DEFAULT NULL, p_region text DEFAULT 'DE') RETURNS numeric LANGUAGE plpgsql STABLE AS $$
DECLARE v numeric := immo_p4_pnum(p_key, p_on, p_owner, p_region);
BEGIN
    IF v IS NULL THEN PERFORM immo_raise('legal_param_missing', 'Der Rechtsparameter hat zum Stichtag keinen Wert', jsonb_build_object('key', p_key, 'on', p_on)); END IF;
    RETURN v;
END $$;
CREATE OR REPLACE FUNCTION immo_p4_preq_text(p_key text, p_on date DEFAULT CURRENT_DATE, p_owner integer DEFAULT NULL, p_region text DEFAULT 'DE') RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE v text := immo_p4_ptext(p_key, p_on, p_owner, p_region);
BEGIN
    IF v IS NULL THEN PERFORM immo_raise('legal_param_missing', 'Der Rechtsparameter hat zum Stichtag keinen Wert', jsonb_build_object('key', p_key, 'on', p_on)); END IF;
    RETURN v;
END $$;
COMMENT ON FUNCTION immo_p4_preq(text, date, integer, text) IS 'Rechtsparameter als Zahl; fehlt der Wert zum Stichtag, wirft die Funktion IMMO_LEGAL_PARAM_MISSING';
COMMENT ON FUNCTION immo_p4_preq_text(text, date, integer, text) IS 'Rechtsparameter als Text; fehlt der Wert zum Stichtag, wirft die Funktion IMMO_LEGAL_PARAM_MISSING';

-- Tage nach der deutschen Zinsmethode 30/360 (Tag 31 wird 30, letzter Februartag zählt als 30)
CREATE OR REPLACE FUNCTION immo_p4_days360(p_a date, p_b date) RETURNS integer LANGUAGE sql IMMUTABLE AS $$
    SELECT ((EXTRACT(year FROM p_b)::integer - EXTRACT(year FROM p_a)::integer) * 360
          + (EXTRACT(month FROM p_b)::integer - EXTRACT(month FROM p_a)::integer) * 30
          + (x.d2 - x.d1))
      FROM (SELECT LEAST(CASE WHEN EXTRACT(month FROM p_a) = 2 AND p_a = (date_trunc('month', p_a) + interval '1 month - 1 day')::date THEN 30 ELSE EXTRACT(day FROM p_a)::integer END, 30) AS d1,
                   LEAST(CASE WHEN EXTRACT(month FROM p_b) = 2 AND p_b = (date_trunc('month', p_b) + interval '1 month - 1 day')::date THEN 30 ELSE EXTRACT(day FROM p_b)::integer END, 30) AS d2) x
$$;

-- Eigentümer des Darlehensvertrags (für Rechtsparameter und Rechteprüfung)
CREATE OR REPLACE FUNCTION immo_p4_loan_owner(p_loan_id integer) RETURNS integer LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT c.owner_id FROM contracts_immo c WHERE c.id = p_loan_id);
END
$$;

-- B  Darlehen ------------------------------------------------------------------------------------------------------------

-- Tilgungsplan als Funktion (nichts wird gespeichert). Eingaben: Konditionsabschnitte, Auszahlungen, Ereignisse (Sondertilgung), tatsächliche
-- Raten (ersetzen berechnete), Bankstände (Anker). Je Periode wird nach Zinstagen in Teilstücke geschnitten (Sondertilgung, Auszahlung,
-- Abschnittswechsel, bei act/act der Jahreswechsel).
CREATE OR REPLACE FUNCTION immo_loan_schedule(p_loan_id integer, p_until date DEFAULT NULL, p_include_planned boolean DEFAULT true) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_loan     loans_immo%ROWTYPE;
    v_start    date;
    v_src      text;
    v_bal      numeric := 0;
    v_bal_open numeric;
    v_anchor   loan_balances_immo%ROWTYPE;
    v_t        loan_terms_immo%ROWTYPE;
    v_ts       loan_terms_immo%ROWTYPE;
    v_rt       repayment_types_immo%ROWTYPE;
    v_im       interest_methods_immo%ROWTYPE;
    v_months   integer;
    v_ppy      numeric;
    v_first    date;
    v_due      date;
    v_from     date;
    v_k        integer := 0;
    v_n        integer := 0;
    v_mode     text;
    v_key      text;
    v_key_prev text := '';
    v_r        numeric := 0;
    v_tlin     numeric := 0;
    v_cp       record;
    v_a        date;
    v_b        date;
    v_basis    numeric;
    v_int      numeric;
    v_princ    numeric;
    v_spec     numeric;
    v_fee      numeric;
    v_disb_in  numeric;
    v_due_delta numeric;
    v_delta    numeric;
    v_act      loan_installments_immo%ROWTYPE;
    v_plan     loan_installments_immo%ROWTYPE;
    v_is_act   boolean;
    v_rows     jsonb := '[]'::jsonb;
    v_raw      jsonb := '[]'::jsonb;
    v_warn     jsonb := '[]'::jsonb;
    v_disb_cum numeric;
    v_first_disb date;
    v_warned_var boolean := false;
    v_warned_end boolean := false;
    v_warned_neg boolean := false;
    v_interval_code text;
    v_end      boolean := false;
    v_totals   jsonb;
    v_by_year  jsonb;
    v_sum_rows numeric;
    v_sum_exact numeric;
    v_tc       loan_terms_immo%ROWTYPE;
    v_anchor_bal numeric;
BEGIN
    SELECT * INTO v_loan FROM loans_immo WHERE contract_id = p_loan_id;
    IF NOT FOUND THEN PERFORM immo_raise('loan_not_found', 'Darlehen nicht gefunden', jsonb_build_object('loan_id', p_loan_id)); END IF;

    -- Anker: jüngster Bankstand bis zum Ende des Plans
    SELECT * INTO v_anchor FROM loan_balances_immo b
     WHERE b.loan_id = p_loan_id AND (p_until IS NULL OR b.balance_date <= p_until)
     ORDER BY b.balance_date DESC, b.id DESC LIMIT 1;
    SELECT MIN(d.disbursed_on) INTO v_first_disb FROM loan_disbursements_immo d
     WHERE d.loan_id = p_loan_id AND (p_include_planned OR NOT COALESCE(d.is_planned, false));
    IF v_anchor.id IS NOT NULL THEN
        v_start := v_anchor.balance_date; v_bal := v_anchor.balance; v_src := 'balance_statement';
    ELSIF v_first_disb IS NOT NULL THEN
        v_start := v_first_disb;
        SELECT COALESCE(SUM(d.amount), 0) INTO v_bal FROM loan_disbursements_immo d
         WHERE d.loan_id = p_loan_id AND d.disbursed_on <= v_start AND (p_include_planned OR NOT COALESCE(d.is_planned, false));
        v_src := 'disbursement';
    ELSE
        SELECT * INTO v_ts FROM loan_terms_immo t WHERE t.loan_id = p_loan_id AND t.opening_balance IS NOT NULL ORDER BY t.valid_from LIMIT 1;
        IF NOT FOUND THEN
            PERFORM immo_raise('no_disbursement', 'Weder Auszahlung noch Bankstand noch Anfangssaldo vorhanden', jsonb_build_object('loan_id', p_loan_id));
        END IF;
        v_start := v_ts.valid_from; v_bal := v_ts.opening_balance; v_src := 'term_opening';
    END IF;
    v_anchor_bal := v_bal;

    -- erster gültiger Abschnitt (bestimmt den Ratenrhythmus)
    SELECT * INTO v_t FROM loan_terms_immo t WHERE t.loan_id = p_loan_id AND t.valid_from <= v_start + 1 AND (t.valid_to IS NULL OR t.valid_to >= v_start + 1)
     ORDER BY t.valid_from DESC LIMIT 1;
    IF NOT FOUND THEN
        SELECT * INTO v_t FROM loan_terms_immo t WHERE t.loan_id = p_loan_id ORDER BY t.valid_from LIMIT 1;
        IF NOT FOUND THEN PERFORM immo_raise('no_term', 'Zum Darlehen sind noch keine Konditionen erfasst', jsonb_build_object('loan_id', p_loan_id)); END IF;
    END IF;
    v_interval_code := COALESCE(v_t.instalment_interval_code, 'monthly');
    SELECT b.months INTO v_months FROM billing_intervals_immo b WHERE b.code = v_interval_code;
    IF v_months IS NULL OR v_months <= 0 THEN
        PERFORM immo_raise('term_incomplete', 'Der Ratenrhythmus ist unbekannt', jsonb_build_object('interval', v_interval_code));
    END IF;
    v_ppy := 12.0 / v_months;

    v_first := COALESCE(v_loan.first_instalment_on, (date_trunc('month', v_start) + interval '2 months - 1 day')::date);
    WHILE immo_add_months(v_first, v_k * v_months) <= v_start LOOP v_k := v_k + 1; END LOOP;

    v_from := v_start;
    v_disb_cum := v_bal;
    WHILE v_n < 600 AND v_bal >= 0.005 LOOP
        v_due := immo_add_months(v_first, v_k * v_months);
        v_k := v_k + 1;
        EXIT WHEN p_until IS NOT NULL AND v_due > p_until;

        -- Abschnitt der Periode (erster Zinstag), sonst der letzte vor dem Tag
        SELECT * INTO v_t FROM loan_terms_immo t WHERE t.loan_id = p_loan_id AND t.valid_from <= v_from + 1 AND (t.valid_to IS NULL OR t.valid_to >= v_from + 1)
         ORDER BY t.valid_from DESC LIMIT 1;
        IF NOT FOUND THEN
            SELECT * INTO v_t FROM loan_terms_immo t WHERE t.loan_id = p_loan_id AND t.valid_from <= v_from + 1 ORDER BY t.valid_from DESC LIMIT 1;
            IF NOT FOUND THEN SELECT * INTO v_t FROM loan_terms_immo t WHERE t.loan_id = p_loan_id ORDER BY t.valid_from LIMIT 1; END IF;
            IF NOT v_warned_end THEN
                v_warn := v_warn || jsonb_build_object('code', 'NO_FOLLOW_UP_TERM', 'text', 'Kein Anschlussabschnitt hinterlegt, die letzten Konditionen gelten fort');
                v_warned_end := true;
            END IF;
        END IF;
        IF v_t.rate_nominal IS NULL THEN
            PERFORM immo_raise('term_incomplete', 'In den Konditionen fehlt der Sollzins', jsonb_build_object('term_id', v_t.id, 'field', 'rate_nominal'));
        END IF;
        SELECT * INTO v_rt FROM repayment_types_immo r WHERE r.code = COALESCE(v_t.repayment_type_code, 'annuity');
        SELECT * INTO v_im FROM interest_methods_immo m WHERE m.code = COALESCE(v_t.interest_method_code, 'thirty_360');
        v_basis := CASE v_im.code WHEN 'act_365' THEN 365 ELSE 360 END;
        IF v_t.is_variable_rate AND v_t.valid_to IS NULL AND v_t.valid_from < v_due - 365 AND NOT v_warned_var THEN
            v_warn := v_warn || jsonb_build_object('code', 'RATE_NOT_UPDATED', 'text', 'Variabler Zins seit über zwölf Monaten unverändert, Anpassung prüfen');
            v_warned_var := true;
        END IF;

        -- Betriebsart der Periode (tilgungsfreie Anlaufzeit vor der eigentlichen Tilgungsart)
        v_mode := v_rt.formula_key;
        IF COALESCE(v_t.grace_months, 0) > 0 AND v_mode IN ('annuity_initial', 'annuity_fixed', 'linear')
           AND v_due <= immo_add_months(v_t.valid_from, v_t.grace_months) THEN
            v_mode := 'interest_only';
        END IF;

        v_bal_open := v_bal;
        v_disb_in := 0; v_spec := 0; v_int := 0; v_due_delta := 0;
        v_a := v_from;
        FOR v_cp IN
            SELECT q.d, SUM(q.delta) AS delta FROM (
                SELECT x.disbursed_on AS d, x.amount AS delta FROM loan_disbursements_immo x
                 WHERE x.loan_id = p_loan_id AND x.disbursed_on > v_from AND x.disbursed_on <= v_due AND (p_include_planned OR NOT COALESCE(x.is_planned, false))
                UNION ALL
                SELECT e.event_date, -e.amount FROM loan_events_immo e
                 WHERE e.loan_id = p_loan_id AND e.event_type_code = 'special_repayment' AND e.amount IS NOT NULL
                   AND e.event_date > v_from AND e.event_date <= v_due AND (p_include_planned OR NOT COALESCE(e.is_planned, false))
                UNION ALL
                SELECT t2.valid_from, 0::numeric FROM loan_terms_immo t2 WHERE t2.loan_id = p_loan_id AND t2.valid_from > v_from AND t2.valid_from < v_due
                UNION ALL
                SELECT make_date(y, 1, 1), 0::numeric FROM generate_series(EXTRACT(year FROM v_from)::integer + 1, EXTRACT(year FROM v_due)::integer) y
                 WHERE v_im.code = 'act_act' AND make_date(y, 1, 1) > v_from AND make_date(y, 1, 1) < v_due
                UNION ALL
                SELECT v_due, 0::numeric
            ) q GROUP BY q.d ORDER BY q.d
        LOOP
            v_b := v_cp.d;
            IF v_b > v_a THEN
                -- Zinsen des Teilstücks [a, b) mit dem Satz des ersten Zinstages
                SELECT * INTO v_tc FROM loan_terms_immo t WHERE t.loan_id = p_loan_id AND t.valid_from <= v_a + 1 ORDER BY t.valid_from DESC LIMIT 1;
                IF NOT FOUND THEN v_tc := v_t; END IF;
                IF v_im.code = 'thirty_360' THEN
                    v_int := v_int + v_bal * COALESCE(v_tc.rate_nominal, v_t.rate_nominal) / 100 * immo_p4_days360(v_a, v_b) / 360;
                ELSIF v_im.code = 'act_act' THEN
                    v_int := v_int + v_bal * COALESCE(v_tc.rate_nominal, v_t.rate_nominal) / 100 * (v_b - v_a)
                             / (CASE WHEN (make_date(EXTRACT(year FROM v_a)::integer, 12, 31) - make_date(EXTRACT(year FROM v_a)::integer, 1, 1)) = 365 THEN 366 ELSE 365 END);
                ELSE
                    v_int := v_int + v_bal * COALESCE(v_tc.rate_nominal, v_t.rate_nominal) / 100 * (v_b - v_a) / v_basis;
                END IF;
            END IF;
            IF v_cp.delta <> 0 THEN
                v_delta := CASE WHEN v_cp.delta < 0 THEN -LEAST(-v_cp.delta, v_bal) ELSE v_cp.delta END;
                IF v_b < v_due THEN
                    v_bal := v_bal + v_delta;
                    IF v_delta > 0 THEN v_disb_in := v_disb_in + v_delta; v_disb_cum := v_disb_cum + v_delta; ELSE v_spec := v_spec - v_delta; END IF;
                ELSE
                    v_due_delta := v_delta;
                END IF;
            END IF;
            v_a := v_b;
        END LOOP;
        IF v_due_delta > 0 THEN v_bal := v_bal + v_due_delta; v_disb_in := v_disb_in + v_due_delta; v_disb_cum := v_disb_cum + v_due_delta;
        ELSIF v_due_delta < 0 THEN v_bal := v_bal + v_due_delta; v_spec := v_spec - v_due_delta; END IF;

        -- Rate des Abschnitts bei Beginn (und bei Wechsel der Betriebsart) festlegen
        v_key := v_t.id || ':' || v_mode;
        IF v_key <> v_key_prev THEN
            IF v_mode = 'annuity_initial' THEN
                IF v_t.initial_repayment_pct IS NULL THEN
                    PERFORM immo_raise('term_incomplete', 'Die anfängliche Tilgung fehlt', jsonb_build_object('term_id', v_t.id, 'field', 'initial_repayment_pct'));
                END IF;
                v_r := (v_bal_open + v_disb_in) * (v_t.rate_nominal + v_t.initial_repayment_pct) / 100 / v_ppy;
            ELSIF v_mode = 'annuity_fixed' THEN
                IF v_t.instalment_amount IS NULL THEN
                    PERFORM immo_raise('term_incomplete', 'Die Ratenhöhe fehlt', jsonb_build_object('term_id', v_t.id, 'field', 'instalment_amount'));
                END IF;
                v_r := v_t.instalment_amount;
            ELSIF v_mode = 'linear' THEN
                IF v_t.principal_instalment_amount IS NULL AND v_t.initial_repayment_pct IS NULL THEN
                    PERFORM immo_raise('term_incomplete', 'Tilgungsbetrag oder Tilgungssatz fehlt', jsonb_build_object('term_id', v_t.id, 'field', 'principal_instalment_amount'));
                END IF;
                v_tlin := COALESCE(v_t.principal_instalment_amount, (v_bal_open + v_disb_in) * v_t.initial_repayment_pct / 100 / v_ppy);
            END IF;
            v_key_prev := v_key;
        END IF;

        -- Tilgung der Periode
        v_princ := 0;
        IF v_mode IN ('annuity_initial', 'annuity_fixed') THEN
            v_princ := GREATEST(v_r - v_int, 0);
            IF v_r < v_int AND NOT v_warned_neg THEN
                v_warn := v_warn || jsonb_build_object('code', 'RATE_BELOW_INTEREST', 'text', 'Die Rate deckt die Zinsen nicht, die Tilgung ist null');
                v_warned_neg := true;
            END IF;
        ELSIF v_mode = 'linear' THEN v_princ := v_tlin;
        ELSIF v_mode = 'plan' THEN
            SELECT * INTO v_plan FROM loan_installments_immo i WHERE i.loan_id = p_loan_id AND i.is_planned AND i.due_on = v_due ORDER BY i.id DESC LIMIT 1;
            v_princ := COALESCE(v_plan.principal_amount, 0);
        END IF;
        IF v_loan.final_due_on IS NOT NULL AND v_due >= v_loan.final_due_on THEN v_princ := v_bal; END IF;
        v_princ := LEAST(v_princ, v_bal);

        -- Bereitstellungszinsen auf den nicht ausgezahlten Teil
        v_fee := 0;
        IF v_t.commitment_fee_pct_pm IS NOT NULL AND v_loan.nominal_amount IS NOT NULL AND v_loan.nominal_amount > v_disb_cum
           AND v_first_disb IS NOT NULL AND v_from >= immo_add_months(v_first_disb, COALESCE(v_t.commitment_free_months, 0)) THEN
            v_fee := (v_loan.nominal_amount - v_disb_cum) * v_t.commitment_fee_pct_pm / 100 * v_months;
        END IF;

        -- tatsächliche Zeile ersetzt die Rechnung
        v_is_act := false;
        SELECT * INTO v_act FROM loan_installments_immo i WHERE i.loan_id = p_loan_id AND NOT COALESCE(i.is_planned, false) AND i.due_on = v_due ORDER BY i.id DESC LIMIT 1;
        IF FOUND THEN
            v_is_act := true;
            v_int := COALESCE(v_act.interest_amount, v_int);
            v_princ := COALESCE(v_act.principal_amount, v_princ);
            v_fee := COALESCE(v_act.fee_amount, v_fee);
            IF v_act.special_repay_amount IS NOT NULL THEN v_spec := v_act.special_repay_amount; END IF;
            IF v_act.balance_after IS NOT NULL THEN v_bal := v_act.balance_after + v_princ; END IF;   -- unten wird die Tilgung abgezogen
        END IF;

        v_bal := v_bal - v_princ;
        IF v_bal < 0.005 THEN v_bal := 0; v_end := true; END IF;
        v_n := v_n + 1;
        v_rows := v_rows || jsonb_build_object('n', v_n, 'due_on', v_due, 'period_from', v_from + 1, 'period_to', v_due,
            'interest', round(v_int, 2), 'principal', round(v_princ, 2), 'special_repay', round(v_spec, 2), 'fee', round(v_fee, 2),
            'instalment', round(v_int, 2) + round(v_princ, 2) + round(v_fee, 2), 'balance_after', round(v_bal, 2), 'term_id', v_t.id, 'is_actual', v_is_act);
        v_raw := v_raw || jsonb_build_object('due_on', v_due, 'interest', v_int, 'principal', v_princ, 'special', v_spec, 'fee', v_fee, 'balance', v_bal);
        v_from := v_due;
        EXIT WHEN v_end;
    END LOOP;

    SELECT jsonb_build_object('interest', round(COALESCE(SUM((x ->> 'interest')::numeric), 0), 2), 'principal', round(COALESCE(SUM((x ->> 'principal')::numeric), 0), 2),
                              'special_repay', round(COALESCE(SUM((x ->> 'special')::numeric), 0), 2), 'fee', round(COALESCE(SUM((x ->> 'fee')::numeric), 0), 2))
      INTO v_totals FROM jsonb_array_elements(v_raw) x;
    SELECT COALESCE(SUM((x ->> 'interest')::numeric + (x ->> 'principal')::numeric), 0) INTO v_sum_rows FROM jsonb_array_elements(v_rows) x;
    SELECT COALESCE(SUM((x ->> 'interest')::numeric + (x ->> 'principal')::numeric), 0) INTO v_sum_exact FROM jsonb_array_elements(v_raw) x;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('year', y.yr, 'interest', y.i, 'principal', y.p, 'special_repay', y.s, 'balance_end', y.b) ORDER BY y.yr), '[]'::jsonb) INTO v_by_year
      FROM (SELECT EXTRACT(year FROM (x ->> 'due_on')::date)::integer AS yr, round(SUM((x ->> 'interest')::numeric), 2) AS i, round(SUM((x ->> 'principal')::numeric), 2) AS p,
                   round(SUM((x ->> 'special')::numeric), 2) AS s, round((array_agg((x ->> 'balance')::numeric ORDER BY (x ->> 'due_on')::date DESC))[1], 2) AS b
              FROM jsonb_array_elements(v_raw) x GROUP BY 1) y;
    IF NOT v_end AND v_n >= 600 THEN v_warn := v_warn || jsonb_build_object('code', 'PLAN_TRUNCATED', 'text', 'Der Plan wurde nach 600 Raten abgeschnitten'); END IF;

    RETURN jsonb_build_object('loan_id', p_loan_id,
        'basis', jsonb_build_object('anchor_date', v_start, 'anchor_balance', round(v_anchor_bal, 2), 'anchor_source', v_src),
        'rows', v_rows, 'totals', v_totals, 'by_year', v_by_year, 'row_count', v_n, 'fully_repaid', v_end,
        'rounding_difference', round(v_sum_exact, 2) - v_sum_rows,
        'warnings', v_warn, 'missing', '[]'::jsonb, 'findings', '[]'::jsonb);
END
$$;

-- Restschuld zum Stichtag: Bankstand am Tag vor Plan; sonst letzte tatsächliche Zeile; sonst Plan ab Anker. Vor der ersten Auszahlung 0.
CREATE OR REPLACE FUNCTION immo_loan_balance(p_loan_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_bank  loan_balances_immo%ROWTYPE;
    v_s     jsonb;
    v_last  jsonb;
    v_bal   numeric;
    v_basis text;
    v_anchor date;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM loans_immo WHERE contract_id = p_loan_id) THEN
        PERFORM immo_raise('loan_not_found', 'Darlehen nicht gefunden', jsonb_build_object('loan_id', p_loan_id));
    END IF;
    SELECT * INTO v_bank FROM loan_balances_immo b WHERE b.loan_id = p_loan_id AND b.balance_date = p_on ORDER BY b.id DESC LIMIT 1;
    IF FOUND THEN
        RETURN jsonb_build_object('loan_id', p_loan_id, 'on', p_on, 'balance', v_bank.balance, 'basis', 'bank', 'anchor_date', v_bank.balance_date, 'planned_from', NULL, 'warnings', '[]'::jsonb);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM loan_disbursements_immo d WHERE d.loan_id = p_loan_id AND d.disbursed_on <= p_on)
       AND NOT EXISTS (SELECT 1 FROM loan_balances_immo b WHERE b.loan_id = p_loan_id AND b.balance_date <= p_on)
       AND NOT EXISTS (SELECT 1 FROM loan_terms_immo t WHERE t.loan_id = p_loan_id AND t.opening_balance IS NOT NULL AND t.valid_from <= p_on) THEN
        RETURN jsonb_build_object('loan_id', p_loan_id, 'on', p_on, 'balance', 0, 'basis', 'plan', 'anchor_date', NULL, 'planned_from', NULL, 'warnings', '[]'::jsonb);
    END IF;
    v_s := immo_loan_schedule(p_loan_id, p_on, false);
    v_anchor := (v_s -> 'basis' ->> 'anchor_date')::date;
    SELECT x INTO v_last FROM jsonb_array_elements(v_s -> 'rows') x WHERE (x ->> 'due_on')::date <= p_on ORDER BY (x ->> 'due_on')::date DESC LIMIT 1;
    IF v_last IS NULL THEN
        v_bal := (v_s -> 'basis' ->> 'anchor_balance')::numeric;
        v_basis := CASE WHEN v_s -> 'basis' ->> 'anchor_source' = 'balance_statement' THEN 'bank' ELSE 'plan' END;
    ELSE
        v_bal := (v_last ->> 'balance_after')::numeric;
        v_basis := CASE WHEN (v_last ->> 'is_actual')::boolean THEN 'actual' ELSE 'plan' END;
    END IF;
    RETURN jsonb_build_object('loan_id', p_loan_id, 'on', p_on, 'balance', v_bal, 'basis', v_basis, 'anchor_date', v_anchor,
        'planned_from', CASE WHEN v_basis = 'plan' THEN COALESCE((v_last ->> 'due_on')::date, v_anchor) ELSE NULL END, 'warnings', v_s -> 'warnings');
END
$$;

-- Kündigungsrecht des Darlehensnehmers nach § 489 BGB: Abs. 1 Nr. 2 (zehn Jahre nach vollständigem Empfang, sechs Monate Frist), Nr. 1
-- (Ende der Zinsbindung) und Abs. 2 (variabler Zins, drei Monate). Zwei Lesarten der Zehnjahresfrist: early (Standard, Wirkung an E plus zehn
-- Jahre, Erklärung bis sechs Monate davor) und strict (Erklärung erst nach zehn Jahren, Wirkung sechs Monate später); beide als Daten.
CREATE OR REPLACE FUNCTION immo_loan_489_date(p_loan_id integer, p_mode text DEFAULT NULL, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_owner   integer := immo_p4_loan_owner(p_loan_id);
    v_type    text;
    v_t       loan_terms_immo%ROWTYPE;
    v_mode    text;
    v_recv    date;
    v_new     date;
    v_ref     date;
    v_src     text;
    v_years   integer;
    v_nmonths integer;
    v_repay   integer;
    v_ten     date;
    v_early   date;
    v_late    date;
    v_eff     date;
    v_ref_kind text;
    v_bal     numeric;
    v_rate    numeric;
    v_mrate   numeric;
    v_save    numeric;
    v_fix     jsonb;
    v_var     jsonb;
    v_warn    jsonb := '[]'::jsonb;
    v_miss    jsonb := '[]'::jsonb;
    v_repay_until date;
    v_possible boolean;
    v_days    integer;
BEGIN
    SELECT c.contract_type_code INTO v_type FROM loans_immo l JOIN contracts_immo c ON c.id = l.contract_id WHERE l.contract_id = p_loan_id;
    IF NOT FOUND THEN PERFORM immo_raise('loan_not_found', 'Darlehen nicht gefunden', jsonb_build_object('loan_id', p_loan_id)); END IF;
    v_mode := COALESCE(NULLIF(btrim(p_mode), ''), immo_p4_ptext('loan.489_mode', p_on, v_owner), 'early');
    IF v_mode NOT IN ('early', 'strict') THEN PERFORM immo_raise('param', 'Unbekannter Modus (early oder strict)', jsonb_build_object('mode', p_mode)); END IF;
    v_years := immo_p4_preq('loan.489_term_years', p_on, v_owner)::integer;
    v_nmonths := immo_p4_preq('loan.489_notice_months', p_on, v_owner)::integer;
    v_repay := immo_p4_preq('loan.489_repay_days', p_on, v_owner)::integer;
    v_ref_kind := immo_p4_preq_text('loan.489_new_agreement_reference', p_on, v_owner);

    SELECT * INTO v_t FROM loan_terms_immo t WHERE t.loan_id = p_loan_id AND t.valid_from <= p_on AND (t.valid_to IS NULL OR t.valid_to >= p_on) ORDER BY t.valid_from DESC LIMIT 1;
    IF NOT FOUND THEN SELECT * INTO v_t FROM loan_terms_immo t WHERE t.loan_id = p_loan_id ORDER BY t.valid_from DESC LIMIT 1; END IF;
    v_rate := v_t.rate_nominal;

    v_var := NULL;
    IF v_t.is_variable_rate THEN
        v_var := jsonb_build_object('months', immo_p4_preq('loan.489_variable_notice_months', p_on, v_owner), 'rule', '§ 489 Abs. 2 BGB');
    END IF;
    IF v_t.fixed_rate_until IS NOT NULL AND v_t.fixed_rate_until >= p_on THEN
        v_fix := jsonb_build_object('date', v_t.fixed_rate_until, 'earliest_effective', v_t.fixed_rate_until,
                    'notice_months', immo_p4_preq('loan.489_fixation_end_notice_months', p_on, v_owner), 'rule', '§ 489 Abs. 1 Nr. 1 BGB');
    END IF;

    SELECT MAX(d.disbursed_on) INTO v_recv FROM loan_disbursements_immo d WHERE d.loan_id = p_loan_id AND NOT COALESCE(d.is_planned, false) AND d.disbursed_on <= p_on;
    SELECT MAX(CASE WHEN v_ref_kind = 'valid_from' THEN t.valid_from ELSE COALESCE(t.agreed_on, t.valid_from) END) INTO v_new
      FROM loan_terms_immo t WHERE t.loan_id = p_loan_id AND t.is_new_agreement AND COALESCE(t.agreed_on, t.valid_from) <= p_on;
    IF v_recv IS NULL THEN
        v_warn := v_warn || jsonb_build_object('code', 'NO_FULL_RECEIPT', 'text', 'Ohne tatsächliche Auszahlung gibt es kein Bezugsdatum');
        RETURN jsonb_build_object('loan_id', p_loan_id, 'applicable', false, 'reference_date', NULL, 'mode', v_mode, 'fixation_end', v_fix, 'variable_notice', v_var,
            'vfe_excluded', true, 'warnings', v_warn, 'missing', v_miss);
    END IF;
    IF v_new IS NOT NULL AND v_new > v_recv THEN v_ref := v_new; v_src := 'new_agreement'; ELSE v_ref := v_recv; v_src := 'full_receipt'; END IF;

    IF v_type <> 'loan_in' THEN
        v_warn := v_warn || jsonb_build_object('code', 'NOT_BORROWER', 'text', 'Das Kündigungsrecht nach § 489 BGB steht dem Darlehensnehmer zu (nur Darlehen vom Typ loan_in)');
        RETURN jsonb_build_object('loan_id', p_loan_id, 'applicable', false, 'reference_date', v_ref, 'mode', v_mode, 'fixation_end', v_fix, 'variable_notice', v_var,
            'vfe_excluded', true, 'warnings', v_warn, 'missing', v_miss);
    END IF;
    IF v_t.is_variable_rate THEN
        -- bei variablem Zins gilt § 489 Abs. 2 BGB (jederzeit, drei Monate); die Zehnjahresfrist ist nicht maßgeblich
        RETURN jsonb_build_object('loan_id', p_loan_id, 'applicable', false, 'reference_date', v_ref, 'reference_source', v_src, 'mode', v_mode,
            'fixation_end', NULL, 'variable_notice', v_var, 'notice_possible_today', true, 'vfe_excluded', true, 'warnings', v_warn, 'missing', v_miss);
    END IF;

    v_ten := immo_add_months(v_ref, v_years * 12);
    IF v_mode = 'early' THEN
        v_eff := v_ten; v_late := immo_add_months(v_eff, -v_nmonths); v_early := NULL;
        v_possible := p_on <= v_late; v_days := v_late - p_on;
    ELSE
        v_early := v_ten; v_eff := immo_add_months(v_early, v_nmonths); v_late := NULL;
        v_possible := p_on >= v_early; v_days := NULL;
    END IF;
    v_repay_until := v_eff + v_repay;

    v_bal := (immo_loan_balance(p_loan_id, v_eff) ->> 'balance')::numeric;
    SELECT m.value INTO v_mrate FROM market_rates_immo m WHERE m.rate_type_code = 'building_loan_10y' AND m.rate_date <= p_on ORDER BY m.rate_date DESC LIMIT 1;
    IF v_mrate IS NULL THEN
        SELECT m.value INTO v_mrate FROM market_rates_immo m WHERE m.rate_type_code = 'housing_loan_effective' AND m.rate_date <= p_on ORDER BY m.rate_date DESC LIMIT 1;
    END IF;
    IF v_mrate IS NOT NULL AND v_rate IS NOT NULL THEN
        v_save := round(v_bal * (v_rate - v_mrate) / 100, 2);
    ELSE
        v_save := NULL; v_miss := v_miss || to_jsonb('market_rate'::text);
    END IF;

    RETURN jsonb_build_object('loan_id', p_loan_id, 'applicable', true, 'reference_date', v_ref, 'reference_source', v_src, 'mode', v_mode,
        'ten_year_end', v_ten, 'earliest_notice_on', v_early, 'latest_notice_on', v_late, 'effective_on', v_eff, 'repay_until', v_repay_until,
        'balance_at_effective', round(v_bal, 2), 'rate_nominal', v_rate, 'market_rate', v_mrate, 'savings_year_est', v_save,
        'fixation_end', v_fix, 'variable_notice', v_var, 'notice_possible_today', v_possible, 'days_until_latest_notice', v_days,
        'vfe_excluded', true, 'legal_ref', '§ 489 Abs. 1 Nr. 2, Abs. 3 BGB', 'warnings', v_warn, 'missing', v_miss);
END
$$;

-- Schuldzinsen eines Jahres: Bankbescheinigung, tatsächlich gezahlt (§ 11 Abs. 2 EStG mit Zehn-Tage-Regel), Plan, periodengerecht
CREATE OR REPLACE FUNCTION immo_loan_interest_year(p_loan_id integer, p_year integer, p_basis text DEFAULT 'auto') RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_loan   loans_immo%ROWTYPE;
    v_basis  text := COALESCE(NULLIF(btrim(p_basis), ''), 'auto');
    v_bank   loan_balances_immo%ROWTYPE;
    v_int    numeric;
    v_princ  numeric := 0;
    v_spec   numeric := 0;
    v_cnt    integer := 0;
    v_used   text;
    v_s      jsonb;
    v_objs   jsonb;
    v_fees   jsonb := '[]'::jsonb;
    v_warn   jsonb := '[]'::jsonb;
    v_ded    numeric := 0;
    v_y0     date := make_date(p_year, 1, 1);
    v_y1     date := make_date(p_year, 12, 31);
    v_days   integer;
    v_tol    numeric;
    v_dis    numeric;
    v_fix_y  numeric;
    v_first  date;
    v_last_end date;
    v_sum_pct numeric;
    v_imm    boolean;
BEGIN
    SELECT * INTO v_loan FROM loans_immo WHERE contract_id = p_loan_id;
    IF NOT FOUND THEN PERFORM immo_raise('loan_not_found', 'Darlehen nicht gefunden', jsonb_build_object('loan_id', p_loan_id)); END IF;
    IF p_year IS NULL OR p_year NOT BETWEEN 1900 AND 2200 THEN PERFORM immo_raise('param', 'Das Jahr ist ungültig', jsonb_build_object('year', p_year)); END IF;
    IF v_basis NOT IN ('auto', 'bank', 'paid', 'plan', 'accrual') THEN PERFORM immo_raise('param', 'Unbekannte Basis', jsonb_build_object('basis', p_basis)); END IF;
    v_y0 := make_date(p_year, 1, 1); v_y1 := make_date(p_year, 12, 31); v_days := v_y1 - v_y0 + 1;

    SELECT * INTO v_bank FROM loan_balances_immo b WHERE b.loan_id = p_loan_id AND b.statement_year = p_year AND b.interest_year IS NOT NULL ORDER BY b.balance_date DESC, b.id DESC LIMIT 1;
    IF v_basis IN ('auto', 'bank') AND FOUND THEN
        v_int := v_bank.interest_year; v_used := 'bank'; v_princ := COALESCE(v_bank.principal_year, 0); v_spec := COALESCE(v_bank.special_repay_year, 0);
    END IF;
    IF v_int IS NULL AND v_basis IN ('auto', 'paid') THEN
        -- Zahlungstag zählt; bei regelmäßig wiederkehrenden Zahlungen bis zehn Tage um den Jahreswechsel zählt das Fälligkeitsjahr
        SELECT SUM(i.interest_amount), COALESCE(SUM(i.principal_amount), 0), COALESCE(SUM(i.special_repay_amount), 0), COUNT(*) INTO v_int, v_princ, v_spec, v_cnt
          FROM (SELECT i2.*, CASE WHEN i2.paid_on IS NOT NULL AND EXTRACT(year FROM i2.paid_on) <> EXTRACT(year FROM i2.due_on) AND abs(i2.paid_on - i2.due_on) <= 10
                                  THEN EXTRACT(year FROM i2.due_on)::integer ELSE EXTRACT(year FROM COALESCE(i2.paid_on, i2.due_on))::integer END AS eff_year
                  FROM loan_installments_immo i2 WHERE i2.loan_id = p_loan_id AND NOT COALESCE(i2.is_planned, false)) i
         WHERE i.eff_year = p_year;
        IF v_cnt > 0 AND v_int IS NOT NULL THEN v_used := 'paid'; ELSE v_int := NULL; v_princ := 0; v_spec := 0; END IF;
    END IF;
    IF v_int IS NULL AND v_basis IN ('auto', 'plan', 'accrual') THEN
        v_s := immo_loan_schedule(p_loan_id, v_y1, true);
        SELECT SUM((x ->> 'interest')::numeric), COALESCE(SUM((x ->> 'principal')::numeric), 0), COALESCE(SUM((x ->> 'special_repay')::numeric), 0) INTO v_int, v_princ, v_spec
          FROM jsonb_array_elements(v_s -> 'rows') x WHERE EXTRACT(year FROM (x ->> 'due_on')::date) = p_year;
        v_used := CASE WHEN v_basis = 'accrual' THEN 'accrual' ELSE 'plan' END;
        IF v_int IS NOT NULL THEN
            v_warn := v_warn || jsonb_build_object('code', 'LOAN-INTEREST-SOURCE', 'text', 'Zinsen aus dem Plan, nicht aus Bankbescheinigung oder Zahlungen');
        END IF;
    END IF;
    IF v_int IS NULL THEN v_int := 0; v_used := COALESCE(v_used, 'none'); v_warn := v_warn || jsonb_build_object('code', 'NO_DATA', 'text', 'Für das Jahr liegen keine Zinsdaten vor'); END IF;

    -- Verteilung auf Objekte, zeitanteilig nach Gültigkeit der Zuordnung im Jahr
    SELECT COALESCE(jsonb_agg(jsonb_build_object('plot_id', o.plot_id, 'building_id', o.building_id, 'unit_id', o.unit_id, 'share_pct', o.share_pct, 'deductible_pct', COALESCE(o.deductible_pct, 100),
               'weight', round(o.f, 6), 'interest', round(v_int * o.share_pct / 100 * o.f, 2),
               'deductible_interest', round(v_int * o.share_pct / 100 * o.f * COALESCE(o.deductible_pct, 100) / 100, 2)) ORDER BY o.id), '[]'::jsonb),
           COALESCE(SUM(v_int * o.share_pct / 100 * o.f * COALESCE(o.deductible_pct, 100) / 100), 0)
      INTO v_objs, v_ded
      FROM (SELECT s.*, ((LEAST(COALESCE(s.valid_to, v_y1), v_y1) - GREATEST(s.valid_from, v_y0) + 1))::numeric / v_days AS f
              FROM loan_object_shares_immo s WHERE s.loan_id = p_loan_id AND s.valid_from <= v_y1 AND (s.valid_to IS NULL OR s.valid_to >= v_y0) AND s.share_pct IS NOT NULL) o;
    IF v_objs = '[]'::jsonb THEN
        v_warn := v_warn || jsonb_build_object('code', 'NO_OBJECT_SHARE', 'text', 'Keine Objektzuordnung hinterlegt, Zinsen nur gesamt');
        v_ded := NULL;
    ELSE
        SELECT COALESCE(SUM(s.share_pct), 0) INTO v_sum_pct FROM loan_object_shares_immo s WHERE s.loan_id = p_loan_id AND s.valid_from <= v_y1 AND (s.valid_to IS NULL OR s.valid_to >= v_y1) AND s.share_pct IS NOT NULL;
        IF v_sum_pct > 100.0001 THEN v_warn := v_warn || jsonb_build_object('code', 'LOAN-SHARES-SUM', 'text', 'Die Anteile der Objekte übersteigen 100 Prozent'); END IF;
    END IF;

    -- Gebühren und Disagio
    SELECT COALESCE(jsonb_agg(jsonb_build_object('type', COALESCE(e.fee_type_code, 'fee'), 'amount', e.amount, 'deductible_year', e.amount, 'date', e.event_date) ORDER BY e.event_date), '[]'::jsonb) INTO v_fees
      FROM loan_events_immo e WHERE e.loan_id = p_loan_id AND e.event_type_code = 'fee' AND EXTRACT(year FROM e.event_date) = p_year AND e.amount IS NOT NULL AND NOT COALESCE(e.is_planned, false);
    IF COALESCE(v_loan.disbursement_discount_pct, 0) > 0 AND v_loan.nominal_amount IS NOT NULL THEN
        v_dis := round(v_loan.nominal_amount * v_loan.disbursement_discount_pct / 100, 2);
        SELECT MIN(d.disbursed_on) INTO v_first FROM loan_disbursements_immo d WHERE d.loan_id = p_loan_id AND NOT COALESCE(d.is_planned, false);
        SELECT MAX(t.fixed_rate_until) INTO v_last_end FROM loan_terms_immo t WHERE t.loan_id = p_loan_id;
        v_fix_y := CASE WHEN v_first IS NOT NULL AND v_last_end IS NOT NULL THEN round((v_last_end - v_first) / 365.25, 2) ELSE NULL END;
        v_imm := v_loan.disbursement_discount_pct <= immo_p4_preq('loan.disagio_immediate_max_pct', v_y1)
                 AND COALESCE(v_fix_y, 0) >= immo_p4_preq('loan.disagio_min_fixation_years', v_y1);
        IF v_imm THEN
            IF v_first IS NOT NULL AND EXTRACT(year FROM v_first) = p_year THEN
                v_fees := v_fees || jsonb_build_object('type', 'disagio', 'amount', v_dis, 'deductible_year', v_dis, 'mode', 'immediate');
            END IF;
        ELSIF v_first IS NOT NULL AND v_last_end IS NOT NULL AND v_last_end > v_first THEN
            v_warn := v_warn || jsonb_build_object('code', 'LOAN-DISAGIO-5PCT', 'text', 'Disagio über der Sofortgrenze oder Zinsbindung zu kurz: gleichmäßig über die Zinsbindung verteilen');
            IF v_first <= v_y1 AND v_last_end >= v_y0 THEN
                v_fees := v_fees || jsonb_build_object('type', 'disagio', 'amount', v_dis, 'mode', 'distributed',
                    'deductible_year', round(v_dis * (LEAST(v_last_end, v_y1) - GREATEST(v_first, v_y0) + 1)::numeric / (v_last_end - v_first + 1), 2));
            END IF;
        END IF;
    END IF;

    v_tol := immo_p4_pnum('loan.balance_tolerance_eur', v_y1);
    RETURN jsonb_build_object('loan_id', p_loan_id, 'year', p_year, 'basis', v_used, 'interest_total', round(v_int, 2),
        'deductible_total', round(v_ded, 2), 'private_total', CASE WHEN v_ded IS NULL THEN NULL ELSE round(v_int - v_ded, 2) END,
        'by_object', v_objs, 'fees', v_fees, 'principal_year', round(v_princ, 2), 'special_repay_year', round(v_spec, 2),
        'balance_tolerance_eur', v_tol, 'warnings', v_warn);
END
$$;

-- Zerlegung einer Bankzahlung in Zins, Tilgung und Gebühr (A12); schreibt nichts
CREATE OR REPLACE FUNCTION immo_loan_split_payment(p_loan_id integer, p_paid_on date, p_amount numeric, p_tolerance numeric DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_s     jsonb;
    v_row   jsonb;
    v_tol   numeric;
    v_inst  numeric;
    v_diff  numeric;
    v_right boolean;
    v_win   integer := 10;
BEGIN
    IF p_paid_on IS NULL OR p_amount IS NULL OR p_amount <= 0 THEN
        PERFORM immo_raise('param', 'Zahlungstag und positiver Betrag sind erforderlich', jsonb_build_object('paid_on', p_paid_on, 'amount', p_amount));
    END IF;
    v_tol := COALESCE(p_tolerance, immo_p4_pnum('loan.balance_tolerance_eur', p_paid_on), 1);
    v_s := immo_loan_schedule(p_loan_id, p_paid_on + 40, true);
    SELECT x INTO v_row FROM jsonb_array_elements(v_s -> 'rows') x WHERE abs((x ->> 'due_on')::date - p_paid_on) <= v_win
     ORDER BY abs((x ->> 'due_on')::date - p_paid_on), (x ->> 'due_on')::date LIMIT 1;
    IF v_row IS NULL THEN
        RETURN jsonb_build_object('matched', false, 'reason', 'NO_DUE_DATE', 'paid_on', p_paid_on, 'amount', p_amount);
    END IF;
    v_inst := (v_row ->> 'instalment')::numeric;
    v_diff := round(p_amount - v_inst, 2);
    SELECT EXISTS (SELECT 1 FROM loan_terms_immo t WHERE t.loan_id = p_loan_id AND t.valid_from <= p_paid_on AND (t.valid_to IS NULL OR t.valid_to >= p_paid_on)
                      AND (COALESCE(t.special_repay_pct_pa, 0) > 0 OR COALESCE(t.special_repay_amount_pa, 0) > 0)) INTO v_right;
    IF abs(v_diff) <= v_tol THEN
        RETURN jsonb_build_object('matched', true, 'installment_due_on', v_row ->> 'due_on', 'interest', (v_row ->> 'interest')::numeric, 'principal', (v_row ->> 'principal')::numeric,
            'special_repay', 0, 'fee', (v_row ->> 'fee')::numeric, 'balance_after', (v_row ->> 'balance_after')::numeric, 'difference', v_diff, 'tolerance', v_tol);
    END IF;
    RETURN jsonb_build_object('matched', false, 'installment_due_on', v_row ->> 'due_on', 'interest', (v_row ->> 'interest')::numeric, 'principal', (v_row ->> 'principal')::numeric,
        'special_repay', CASE WHEN v_diff > 0 AND v_right THEN v_diff ELSE 0 END, 'fee', (v_row ->> 'fee')::numeric, 'balance_after', (v_row ->> 'balance_after')::numeric,
        'difference', v_diff, 'tolerance', v_tol, 'special_repay_right', v_right,
        'hint', CASE WHEN v_diff > 0 AND v_right THEN 'Überzahlung: als Sondertilgung vorschlagen' WHEN v_diff > 0 THEN 'Überzahlung ohne vereinbartes Sondertilgungsrecht' ELSE 'Unterzahlung: Abweichung klären' END);
END
$$;

-- Bestätigte Bankzahlung in die tatsächlichen Raten schreiben (Zins, Tilgung, Sondertilgung); idempotent je Fälligkeit
CREATE OR REPLACE FUNCTION immo_loan_installment_confirm(p_loan_id integer, p_paid_on date, p_amount numeric, p_bank_transaction_id integer DEFAULT NULL, p_special_repay boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_split jsonb;
    v_id    bigint;
    v_spec  numeric;
BEGIN
    v_split := immo_loan_split_payment(p_loan_id, p_paid_on, p_amount);
    IF v_split ->> 'installment_due_on' IS NULL THEN
        PERFORM immo_raise('no_due_date', 'Keine passende Fälligkeit im Tilgungsplan', jsonb_build_object('paid_on', p_paid_on, 'amount', p_amount));
    END IF;
    IF NOT (v_split ->> 'matched')::boolean AND NOT p_special_repay THEN
        PERFORM immo_raise('payment_mismatch', 'Der Betrag weicht von der Rate ab; mit Sondertilgung bestätigen oder korrigieren', v_split);
    END IF;
    v_spec := COALESCE((v_split ->> 'special_repay')::numeric, 0);
    IF EXISTS (SELECT 1 FROM loan_installments_immo i WHERE i.loan_id = p_loan_id AND i.due_on = (v_split ->> 'installment_due_on')::date AND NOT COALESCE(i.is_planned, false)) THEN
        PERFORM immo_raise('already_booked', 'Für diese Fälligkeit liegt bereits eine tatsächliche Rate vor', jsonb_build_object('due_on', v_split ->> 'installment_due_on'));
    END IF;
    INSERT INTO loan_installments_immo (loan_id, due_on, paid_on, interest_amount, principal_amount, special_repay_amount, fee_amount, total_amount, balance_after, is_planned, bank_transaction_id, source_code)
    VALUES (p_loan_id, (v_split ->> 'installment_due_on')::date, p_paid_on, (v_split ->> 'interest')::numeric, (v_split ->> 'principal')::numeric, NULLIF(v_spec, 0),
            (v_split ->> 'fee')::numeric, p_amount, (v_split ->> 'balance_after')::numeric - v_spec, false, p_bank_transaction_id, 'manual')
    RETURNING id INTO v_id;
    RETURN immo_ok(jsonb_build_object('installment_id', v_id, 'split', v_split));
END
$$;

-- C  Anschaffungskosten, Aufteilung ---------------------------------------------------------------------------------------

-- Anschaffungskosten und Aufteilung auf Grund und Boden, Gebäude, Außenanlagen, Inventar; Finanzierungskosten gehören nie dazu
CREATE OR REPLACE FUNCTION immo_acquisition_basis(p_acquisition_id integer) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    a        acquisitions_immo%ROWTYPE;
    v_price  numeric;
    v_total  numeric;
    v_parts  numeric;
    v_land   numeric; v_bld numeric; v_out numeric; v_inv numeric;
    v_extra  numeric;
    v_incl   boolean;
    v_costs  jsonb := '[]'::jsonb;
    v_fin    jsonb := '[]'::jsonb;
    v_disp   jsonb := '[]'::jsonb;
    v_c      record;
    v_tb     numeric; v_tl numeric; v_to numeric; v_ti numeric;
    v_bl     numeric := 0; v_bb numeric := 0; v_bo numeric := 0; v_bi numeric := 0;
    v_warn   jsonb := '[]'::jsonb;
    v_find   jsonb := '[]'::jsonb;
    v_frac   numeric;
    v_have_split boolean;
BEGIN
    SELECT * INTO a FROM acquisitions_immo WHERE id = p_acquisition_id;
    IF NOT FOUND THEN PERFORM immo_raise('acquisition_not_found', 'Erwerb nicht gefunden', jsonb_build_object('acquisition_id', p_acquisition_id)); END IF;
    v_price := COALESCE(a.purchase_price, 0);
    v_extra := COALESCE(a.other_consideration_value, 0);
    v_total := v_price + v_extra;
    v_have_split := a.price_land IS NOT NULL OR a.price_building IS NOT NULL OR a.price_outdoor IS NOT NULL OR a.price_inventory IS NOT NULL;
    v_land := COALESCE(a.price_land, 0); v_bld := COALESCE(a.price_building, 0); v_out := COALESCE(a.price_outdoor, 0); v_inv := COALESCE(a.price_inventory, 0);
    v_parts := v_land + v_bld + v_out + v_inv;
    v_incl := COALESCE((a.extra ->> 'other_consideration_included')::boolean, true);

    IF NOT v_have_split THEN
        v_warn := v_warn || jsonb_build_object('code', 'ACQ-SPLIT-MISSING', 'text', 'Die Kaufpreisaufteilung fehlt, die Gebäudebasis kann nicht berechnet werden');
        v_find := v_find || jsonb_build_object('code', 'ACQ-SPLIT-MISSING', 'severity', 'warning');
    ELSIF abs(v_parts - v_price) > 0.01 THEN
        v_find := v_find || jsonb_build_object('code', 'ACQ-SPLIT-SUM', 'severity', 'blocking', 'parts', v_parts, 'purchase_price', v_price);
    END IF;

    -- sonstige Gegenleistung (z. B. Kapitalwert eines Wohnungsrechts) anteilig verteilen, wenn sie nicht schon in den Teilpreisen steckt
    IF v_have_split AND v_extra <> 0 AND NOT v_incl AND v_parts > 0 THEN
        v_land := v_land + v_extra * v_land / v_parts; v_bld := v_bld + v_extra * v_bld / v_parts;
        v_out := v_out + v_extra * v_out / v_parts; v_inv := v_inv + v_extra * v_inv / v_parts;
    END IF;

    v_bl := v_land; v_bb := v_bld; v_bo := v_out; v_bi := v_inv;
    FOR v_c IN
        SELECT c.*, t.is_acquisition_cost, t.is_financing_cost, t.is_disposal_cost, t.split_by_price_share
          FROM acquisition_costs_immo c JOIN acquisition_cost_types_immo t ON t.code = c.cost_type_code
         WHERE c.acquisition_id = p_acquisition_id ORDER BY c.id
    LOOP
        IF v_c.is_financing_cost THEN
            v_fin := v_fin || jsonb_build_object('type', v_c.cost_type_code, 'amount', v_c.amount);
            IF v_c.is_acquisition_cost THEN v_find := v_find || jsonb_build_object('code', 'ACQ-COST-FINANCING-AK', 'severity', 'warning', 'cost_type', v_c.cost_type_code); END IF;
            CONTINUE;
        ELSIF v_c.is_disposal_cost THEN
            v_disp := v_disp || jsonb_build_object('type', v_c.cost_type_code, 'amount', v_c.amount);
            CONTINUE;
        ELSIF NOT v_c.is_acquisition_cost THEN
            CONTINUE;
        END IF;
        IF v_c.building_share_pct IS NOT NULL THEN
            v_tb := v_c.amount * v_c.building_share_pct / 100; v_to := 0; v_ti := 0;
        ELSIF v_c.split_by_price_share AND v_have_split AND v_price > 0 THEN
            v_tb := v_c.amount * v_bld / v_price; v_to := v_c.amount * v_out / v_price; v_ti := v_c.amount * v_inv / v_price;
        ELSE
            v_tb := 0; v_to := 0; v_ti := 0;
        END IF;
        v_tl := v_c.amount - v_tb - v_to - v_ti;
        v_bl := v_bl + v_tl; v_bb := v_bb + v_tb; v_bo := v_bo + v_to; v_bi := v_bi + v_ti;
        v_costs := v_costs || jsonb_build_object('type', v_c.cost_type_code, 'amount', v_c.amount, 'to_land', round(v_tl, 2), 'to_building', round(v_tb, 2),
                       'to_outdoor', round(v_to, 2), 'to_inventory', round(v_ti, 2), 'is_estimated', COALESCE(v_c.is_estimated, false));
    END LOOP;

    -- Miteigentum: alle Werte mit dem Anteil multiplizieren
    v_frac := a.share_numerator::numeric / a.share_denominator;
    RETURN jsonb_build_object('acquisition_id', p_acquisition_id, 'price_total', round(v_total, 2),
        'split', jsonb_build_object('land', round(v_land * v_frac, 2), 'building', round(v_bld * v_frac, 2), 'outdoor', round(v_out * v_frac, 2), 'inventory', round(v_inv * v_frac, 2)),
        'costs', v_costs,
        'base', CASE WHEN NOT v_have_split THEN jsonb_build_object('land', NULL, 'building', NULL, 'outdoor', NULL, 'inventory', NULL)
                     ELSE jsonb_build_object('land', round(v_bl * v_frac, 2), 'building', round(v_bb * v_frac, 2), 'outdoor', round(v_bo * v_frac, 2), 'inventory', round(v_bi * v_frac, 2)) END,
        'costs_total', round((SELECT COALESCE(SUM((x ->> 'amount')::numeric), 0) FROM jsonb_array_elements(v_costs) x) * v_frac, 2),
        'financing_costs', v_fin, 'disposal_costs', v_disp,
        'share', jsonb_build_object('numerator', a.share_numerator, 'denominator', a.share_denominator),
        'warnings', v_warn, 'findings', v_find);
END
$$;

-- D  Abschreibung (AfA) --------------------------------------------------------------------------------------------------

-- Satz einer Abschreibungsbasis: eigener Satz, sonst Regelzeile nach Fertigstellungsjahr (F-34), nicht nach Anschaffung
CREATE OR REPLACE FUNCTION immo_p4_depr_rate(p_base_id integer) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    b      depreciation_bases_immo%ROWTYPE;
    v_rate depreciation_rates_immo%ROWTYPE;
    v_ref  date;
    v_cy   integer;
    v_note text;
BEGIN
    SELECT * INTO b FROM depreciation_bases_immo WHERE id = p_base_id;
    IF b.rate_pct IS NOT NULL THEN RETURN jsonb_build_object('rate_pct', b.rate_pct, 'source', 'base', 'rule_id', NULL, 'completion_year', b.completion_year); END IF;
    IF b.rate_rule_id IS NOT NULL THEN
        SELECT * INTO v_rate FROM depreciation_rates_immo WHERE id = b.rate_rule_id;
        IF FOUND AND v_rate.rate_pct IS NOT NULL THEN RETURN jsonb_build_object('rate_pct', v_rate.rate_pct, 'source', 'rule', 'rule_id', v_rate.id, 'completion_year', b.completion_year); END IF;
    END IF;
    v_cy := b.completion_year;
    IF v_cy IS NULL AND b.building_id IS NOT NULL THEN SELECT bu.year_built INTO v_cy FROM buildings_immo bu WHERE bu.id = b.building_id; END IF;
    FOR v_rate IN
        SELECT r.* FROM depreciation_rates_immo r
         WHERE r.method_code = b.method_code AND COALESCE(r.asset_type_code, b.asset_type_code) = b.asset_type_code AND r.rate_pct IS NOT NULL
         ORDER BY (r.asset_type_code IS NOT NULL) DESC, r.valid_from DESC, r.id
    LOOP
        IF v_rate.date_basis_code = 'completion' THEN
            v_ref := CASE WHEN v_cy IS NOT NULL THEN make_date(v_cy, 7, 1) ELSE b.start_date END;
        ELSE
            v_ref := b.start_date;
        END IF;
        CONTINUE WHEN v_ref IS NULL AND (v_rate.basis_from IS NOT NULL OR v_rate.basis_to IS NOT NULL);
        IF (v_rate.basis_from IS NULL OR v_ref >= v_rate.basis_from) AND (v_rate.basis_to IS NULL OR v_ref <= v_rate.basis_to) THEN
            IF v_cy IS NULL AND v_rate.date_basis_code = 'completion' THEN v_note := 'Fertigstellungsjahr unbekannt, Anschaffungsdatum als Ersatz'; END IF;
            RETURN jsonb_build_object('rate_pct', v_rate.rate_pct, 'source', 'rule', 'rule_id', v_rate.id, 'completion_year', v_cy, 'note', v_note);
        END IF;
    END LOOP;
    RETURN jsonb_build_object('rate_pct', NULL, 'source', 'none', 'rule_id', NULL, 'completion_year', v_cy);
END
$$;

-- Jahresbetrag einer Abschreibungsbasis, mit Lauf über die Vorjahre (degressiv braucht den Restbuchwert)
CREATE OR REPLACE FUNCTION immo_p4_depr_line(p_base_id integer, p_year integer) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    b       depreciation_bases_immo%ROWTYPE;
    m       depreciation_methods_immo%ROWTYPE;
    t       depreciation_asset_types_immo%ROWTYPE;
    par     depreciation_bases_immo%ROWTYPE;
    v_rate  jsonb;
    v_pct   numeric;
    v_base  numeric;
    v_y0    integer;
    v_y     integer;
    v_start date;
    v_months integer := 0;
    v_amt   numeric := 0;
    v_res   numeric;
    v_e     depreciation_entries_immo%ROWTYPE;
    v_src   text := 'computed';
    v_find  jsonb := '[]'::jsonb;
    v_warn  jsonb := '[]'::jsonb;
    v_life  numeric;
    v_locked boolean := false;
    v_endy  integer;
BEGIN
    SELECT * INTO b FROM depreciation_bases_immo WHERE id = p_base_id;
    IF NOT FOUND THEN PERFORM immo_raise('base_not_found', 'Abschreibungsbasis nicht gefunden', jsonb_build_object('base_id', p_base_id)); END IF;
    SELECT * INTO m FROM depreciation_methods_immo WHERE code = b.method_code;
    SELECT * INTO t FROM depreciation_asset_types_immo WHERE code = b.asset_type_code;
    IF b.parent_base_id IS NOT NULL THEN SELECT * INTO par FROM depreciation_bases_immo WHERE id = b.parent_base_id; END IF;
    v_start := COALESCE(b.start_date, b.valid_from);
    v_base := COALESCE(b.base_amount, par.base_amount, 0);
    v_endy := CASE WHEN b.valid_to IS NOT NULL THEN EXTRACT(year FROM b.valid_to)::integer ELSE NULL END;
    v_y0 := EXTRACT(year FROM v_start)::integer;
    v_rate := immo_p4_depr_rate(p_base_id);
    v_pct := (v_rate ->> 'rate_pct')::numeric;

    IF NOT COALESCE(t.is_depreciable, true) OR m.formula_key = 'none' THEN
        IF NOT COALESCE(t.is_depreciable, true) THEN
            v_find := v_find || jsonb_build_object('code', 'DEPR-BASE-LAND', 'severity', 'blocking', 'text', 'Grund und Boden wird nicht abgeschrieben');
        END IF;
        RETURN jsonb_build_object('base_id', p_base_id, 'label', b.label, 'asset_type_code', b.asset_type_code, 'method_code', b.method_code, 'base_amount', v_base,
            'rate_pct', NULL, 'months', 0, 'amount', 0, 'residual_end', v_base, 'source', 'none', 'locked', false, 'findings', v_find, 'warnings', v_warn);
    END IF;

    v_res := COALESCE(b.opening_residual_value, v_base);
    IF m.formula_key IN ('linear_rate', 'declining') AND v_pct IS NULL THEN
        v_warn := v_warn || jsonb_build_object('code', 'NO_RATE', 'text', 'Kein Abschreibungssatz gefunden (Regel oder Eintrag fehlt)');
    END IF;

    FOR v_y IN v_y0 .. p_year LOOP
        v_months := CASE WHEN v_endy IS NOT NULL AND v_y > v_endy THEN 0
                         ELSE (CASE WHEN v_endy IS NOT NULL AND v_y = v_endy THEN EXTRACT(month FROM b.valid_to)::integer ELSE 12 END)
                              - (CASE WHEN v_y = v_y0 THEN EXTRACT(month FROM v_start)::integer - 1 ELSE 0 END) END;
        v_src := 'computed'; v_locked := false;
        SELECT * INTO v_e FROM depreciation_entries_immo e WHERE e.base_id = p_base_id AND e.tax_year = v_y ORDER BY e.id DESC LIMIT 1;
        IF FOUND AND (v_e.is_override OR v_e.is_final) THEN
            v_amt := v_e.amount; v_src := 'entry'; v_locked := COALESCE(v_e.is_final, false);
            IF v_e.months IS NOT NULL THEN v_months := v_e.months; END IF;
            v_res := COALESCE(v_e.residual_value_end, v_res - v_amt);
        ELSE
            v_amt := 0;
            IF v_months > 0 THEN
                IF m.formula_key = 'linear_rate' THEN
                    v_amt := v_base * COALESCE(v_pct, 0) / 100 * v_months / 12;
                ELSIF m.formula_key = 'declining' THEN
                    v_amt := (CASE WHEN v_y = v_y0 THEN v_base ELSE v_res END) * COALESCE(v_pct, 0) / 100 * v_months / 12;
                ELSIF m.formula_key = 'linear_life' THEN
                    v_life := COALESCE(b.useful_life_years, t.default_useful_life_years);
                    IF v_life IS NULL OR v_life <= 0 THEN
                        IF v_y = p_year THEN v_warn := v_warn || jsonb_build_object('code', 'NO_USEFUL_LIFE', 'text', 'Die Nutzungsdauer fehlt'); END IF;
                    ELSE
                        v_amt := COALESCE(b.opening_residual_value, v_base) / v_life * v_months / 12;
                    END IF;
                ELSIF m.formula_key = 'additional_fixed_years' THEN
                    IF COALESCE(b.special_years, 0) > 0 AND v_y - v_y0 < b.special_years THEN
                        v_amt := v_base * COALESCE(b.special_rate_pct, v_pct, 0) / 100;
                    END IF;
                ELSIF m.formula_key = 'immediate' THEN
                    v_amt := CASE WHEN v_y = v_y0 THEN v_base ELSE 0 END;
                ELSIF m.formula_key = 'pool' THEN
                    v_amt := CASE WHEN v_y - v_y0 < 5 THEN v_base / 5 ELSE 0 END;
                END IF;
            END IF;
            v_amt := LEAST(v_amt, GREATEST(v_res, 0));
            v_res := v_res - v_amt;
        END IF;
    END LOOP;
    IF m.formula_key = 'declining' AND v_pct IS NOT NULL THEN
        v_find := v_find || jsonb_build_object('code', 'DEPR-DEGRESSIVE-CONDITIONS', 'severity', 'warning', 'text', 'Degressive Abschreibung nach § 7 Abs. 5a EStG nur bei Wohngebäuden im Gesetzesfenster, Voraussetzungen prüfen');
    END IF;
    IF m.formula_key = 'additional_fixed_years' THEN
        v_find := v_find || jsonb_build_object('code', 'DEPR-SPECIAL-7B', 'severity', 'warning', 'text', 'Sonderabschreibung: Voraussetzungen und Anrechnung auf die lineare AfA prüfen');
    END IF;
    IF b.rate_pct IS NOT NULL AND m.formula_key IN ('linear_rate', 'declining')
       AND EXISTS (SELECT 1 FROM depreciation_rates_immo r WHERE r.method_code = b.method_code AND r.rate_pct IS NOT NULL AND COALESCE(r.asset_type_code, b.asset_type_code) = b.asset_type_code)
       AND NOT EXISTS (SELECT 1 FROM depreciation_rates_immo r WHERE r.method_code = b.method_code AND r.rate_pct = b.rate_pct) THEN
        v_find := v_find || jsonb_build_object('code', 'DEPR-RATE-DEVIATION', 'severity', 'warning', 'text', 'Der Satz weicht vom gesetzlichen Satz ab (z. B. kürzere Nutzungsdauer nachgewiesen)');
    END IF;
    RETURN jsonb_build_object('base_id', p_base_id, 'label', b.label, 'asset_type_code', b.asset_type_code, 'method_code', b.method_code, 'base_amount', round(v_base, 2),
        'rate_pct', v_pct, 'rate_source', v_rate ->> 'source', 'completion_year', v_rate -> 'completion_year', 'months', v_months,
        'amount', round(v_amt, 2), 'residual_end', round(v_res, 2), 'source', v_src, 'locked', v_locked, 'findings', v_find, 'warnings', v_warn);
END
$$;

-- AfA je Strang für Eigentümer, Grundstück, Haus, Einheit, Erwerb oder eine einzelne Basis
CREATE OR REPLACE FUNCTION immo_depreciation_year(p_entity_type text, p_entity_id integer, p_year integer) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_lines jsonb := '[]'::jsonb;
    v_find  jsonb := '[]'::jsonb;
    v_warn  jsonb := '[]'::jsonb;
    v_b     record;
    v_l     jsonb;
    v_total numeric := 0;
BEGIN
    IF p_entity_type IS NULL OR p_entity_type NOT IN ('owner', 'plot', 'building', 'unit', 'depreciation_base', 'acquisition') THEN
        PERFORM immo_raise('param', 'Unbekannte Objektart (owner, plot, building, unit, depreciation_base, acquisition)', jsonb_build_object('entity_type', p_entity_type));
    END IF;
    IF p_entity_id IS NULL OR p_year IS NULL OR p_year NOT BETWEEN 1900 AND 2200 THEN
        PERFORM immo_raise('param', 'Objekt und Jahr sind erforderlich', jsonb_build_object('entity_id', p_entity_id, 'year', p_year));
    END IF;
    FOR v_b IN
        SELECT d.id FROM depreciation_bases_immo d
         WHERE CASE p_entity_type WHEN 'owner' THEN d.owner_id = p_entity_id WHEN 'plot' THEN d.plot_id = p_entity_id WHEN 'building' THEN d.building_id = p_entity_id
                                  WHEN 'unit' THEN d.unit_id = p_entity_id WHEN 'acquisition' THEN d.acquisition_id = p_entity_id ELSE d.id = p_entity_id END
           AND COALESCE(d.start_date, d.valid_from) <= make_date(p_year, 12, 31)
         ORDER BY d.id
    LOOP
        v_l := immo_p4_depr_line(v_b.id, p_year);
        v_lines := v_lines || v_l;
        v_total := v_total + (v_l ->> 'amount')::numeric;
        v_find := v_find || (v_l -> 'findings');
        v_warn := v_warn || (v_l -> 'warnings');
    END LOOP;
    RETURN jsonb_build_object('entity_type', p_entity_type, 'entity_id', p_entity_id, 'year', p_year, 'total', round(v_total, 2), 'lines', v_lines, 'warnings', v_warn, 'findings', v_find);
END
$$;

-- Jahr festschreiben: legt den Eintrag mit is_final an (danach unveränderlich, DEPR-YEAR-LOCKED)
CREATE OR REPLACE FUNCTION immo_depreciation_lock_year(p_base_id integer, p_year integer, p_amount numeric DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_l   jsonb;
    v_amt numeric;
    v_id  bigint;
BEGIN
    IF EXISTS (SELECT 1 FROM depreciation_entries_immo e WHERE e.base_id = p_base_id AND e.tax_year = p_year AND e.is_final) THEN
        PERFORM immo_raise('year_locked', 'Dieses Jahr ist bereits abgeschlossen', jsonb_build_object('base_id', p_base_id, 'year', p_year));
    END IF;
    DELETE FROM depreciation_entries_immo WHERE base_id = p_base_id AND tax_year = p_year AND NOT COALESCE(is_final, false);
    v_l := immo_p4_depr_line(p_base_id, p_year);
    v_amt := COALESCE(p_amount, (v_l ->> 'amount')::numeric);
    INSERT INTO depreciation_entries_immo (base_id, tax_year, amount, months, residual_value_end, is_override, is_final, source_code)
    VALUES (p_base_id, p_year, v_amt, NULLIF(v_l ->> 'months', '')::integer,
            (v_l ->> 'residual_end')::numeric + ((v_l ->> 'amount')::numeric - v_amt), p_amount IS NOT NULL AND p_amount <> (v_l ->> 'amount')::numeric, true, 'manual')
    RETURNING id INTO v_id;
    RETURN immo_ok(jsonb_build_object('entry_id', v_id, 'base_id', p_base_id, 'year', p_year, 'amount', v_amt));
END
$$;

-- Abschreibungsbasen eines Erwerbs aus der Kaufpreisaufteilung anlegen (Gebäude, Außenanlagen, Inventar; Grund und Boden ohne Abschreibung)
CREATE OR REPLACE FUNCTION immo_depreciation_base_create(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acq   integer := immo_pj_int(p_payload, 'acquisition_id');
    a       acquisitions_immo%ROWTYPE;
    v_basis jsonb;
    v_bid   integer;
    v_cy    integer := immo_pj_int(p_payload, 'completion_year');
    v_start date;
    v_made  jsonb := '[]'::jsonb;
    v_bld   integer;
    v_plot  integer;
    v_biz   boolean := immo_pj_bool(p_payload, 'is_business_asset', false);
    v_n     integer := 0;
BEGIN
    SELECT * INTO a FROM acquisitions_immo WHERE id = v_acq;
    IF NOT FOUND THEN PERFORM immo_raise('acquisition_not_found', 'Erwerb nicht gefunden', jsonb_build_object('acquisition_id', v_acq)); END IF;
    v_basis := immo_acquisition_basis(v_acq);
    IF (v_basis -> 'base' ->> 'building') IS NULL THEN PERFORM immo_raise('split_missing', 'Ohne Kaufpreisaufteilung kann keine Abschreibungsbasis angelegt werden', jsonb_build_object('acquisition_id', v_acq)); END IF;
    v_start := COALESCE(a.transfer_date, a.acquisition_date);
    IF v_start IS NULL THEN PERFORM immo_raise('param', 'Weder Übergangstag noch Anschaffungsdatum vorhanden', jsonb_build_object('acquisition_id', v_acq)); END IF;
    SELECT ao.building_id INTO v_bld FROM acquisition_objects_immo ao WHERE ao.acquisition_id = v_acq AND ao.building_id IS NOT NULL ORDER BY ao.id LIMIT 1;
    SELECT ao.plot_id INTO v_plot FROM acquisition_objects_immo ao WHERE ao.acquisition_id = v_acq AND ao.plot_id IS NOT NULL ORDER BY ao.id LIMIT 1;
    IF v_bld IS NULL AND v_plot IS NULL THEN
        PERFORM immo_raise('no_object', 'Zum Kauf ist weder ein Haus noch ein Grundstück angegeben', jsonb_build_object('acquisition_id', v_acq));
    END IF;
    IF v_cy IS NULL AND v_bld IS NOT NULL THEN SELECT b.year_built INTO v_cy FROM buildings_immo b WHERE b.id = v_bld; END IF;
    IF EXISTS (SELECT 1 FROM depreciation_bases_immo d WHERE d.acquisition_id = v_acq) THEN
        RETURN immo_ok(jsonb_build_object('created', '[]'::jsonb, 'count', 0, 'skipped', true, 'reason', 'Es gibt bereits Abschreibungsbasen zu diesem Erwerb'));
    END IF;
    IF (v_basis -> 'base' ->> 'land')::numeric > 0 THEN
        INSERT INTO depreciation_bases_immo (owner_id, acquisition_id, building_id, plot_id, label, asset_type_code, method_code, base_amount, start_date, source_code, valid_from)
        VALUES (a.owner_id, v_acq, v_bld, CASE WHEN v_bld IS NULL THEN v_plot END, 'Grund und Boden', 'land', 'none', (v_basis -> 'base' ->> 'land')::numeric, v_start, 'manual', v_start) RETURNING id INTO v_bid;
        v_made := v_made || to_jsonb(v_bid); v_n := v_n + 1;
    END IF;
    IF (v_basis -> 'base' ->> 'building')::numeric > 0 THEN
        INSERT INTO depreciation_bases_immo (owner_id, acquisition_id, building_id, plot_id, label, asset_type_code, method_code, base_amount, completion_year, start_date, source_code, valid_from)
        VALUES (a.owner_id, v_acq, v_bld, CASE WHEN v_bld IS NULL THEN v_plot END, 'Gebäude', CASE WHEN v_biz THEN 'building_business' ELSE 'building' END, 'linear_7_4', (v_basis -> 'base' ->> 'building')::numeric, v_cy, v_start, 'manual', v_start)
        RETURNING id INTO v_bid;
        v_made := v_made || to_jsonb(v_bid); v_n := v_n + 1;
    END IF;
    IF (v_basis -> 'base' ->> 'outdoor')::numeric > 0 THEN
        INSERT INTO depreciation_bases_immo (owner_id, acquisition_id, building_id, plot_id, label, asset_type_code, method_code, base_amount, start_date, source_code, valid_from)
        VALUES (a.owner_id, v_acq, v_bld, CASE WHEN v_bld IS NULL THEN v_plot END, 'Außenanlagen', 'outdoor', 'movable_linear', (v_basis -> 'base' ->> 'outdoor')::numeric, v_start, 'manual', v_start) RETURNING id INTO v_bid;
        v_made := v_made || to_jsonb(v_bid); v_n := v_n + 1;
    END IF;
    IF (v_basis -> 'base' ->> 'inventory')::numeric > 0 THEN
        INSERT INTO depreciation_bases_immo (owner_id, acquisition_id, building_id, plot_id, label, asset_type_code, method_code, base_amount, start_date, source_code, valid_from)
        VALUES (a.owner_id, v_acq, v_bld, CASE WHEN v_bld IS NULL THEN v_plot END, 'Inventar', 'movable', 'movable_linear', (v_basis -> 'base' ->> 'inventory')::numeric, v_start, 'manual', v_start) RETURNING id INTO v_bid;
        v_made := v_made || to_jsonb(v_bid); v_n := v_n + 1;
    END IF;
    RETURN immo_ok(jsonb_build_object('created', v_made, 'count', v_n, 'start_date', v_start, 'warnings',
        CASE WHEN (v_basis -> 'base' ->> 'inventory')::numeric > 0 OR (v_basis -> 'base' ->> 'outdoor')::numeric > 0
             THEN jsonb_build_array(jsonb_build_object('code', 'USEFUL_LIFE_NEEDED', 'text', 'Für Außenanlagen und Inventar die Nutzungsdauer laut AfA-Tabelle eintragen')) ELSE '[]'::jsonb END));
END
$$;

-- E  Anschaffungsnahe Herstellungskosten (§ 6 Abs. 1 Nr. 1a EStG) -----------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_ank_15pct(p_acquisition_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    a        acquisitions_immo%ROWTYPE;
    v_basis  jsonb;
    v_ak     numeric;
    v_from   date;
    v_to     date;
    v_thr    numeric;
    v_warnp  numeric;
    v_years  integer;
    v_cnt    numeric := 0;
    v_plan   numeric := 0;
    v_ratio  numeric;
    v_thr_amt numeric;
    v_status text;
    v_list   jsonb := '[]'::jsonb;
    v_find   jsonb := '[]'::jsonb;
    v_warn   jsonb := '[]'::jsonb;
    v_x      record;
    v_dt     date;
    v_bad    integer := 0;
BEGIN
    SELECT * INTO a FROM acquisitions_immo WHERE id = p_acquisition_id;
    IF NOT FOUND THEN PERFORM immo_raise('acquisition_not_found', 'Erwerb nicht gefunden', jsonb_build_object('acquisition_id', p_acquisition_id)); END IF;
    v_thr := immo_p4_preq('tax.ank_threshold_pct', p_on, a.owner_id);
    v_warnp := immo_p4_preq('tax.ank_warn_pct', p_on, a.owner_id);
    v_years := immo_p4_preq('tax.ank_window_years', p_on, a.owner_id)::integer;
    v_from := COALESCE(a.transfer_date, a.acquisition_date);
    IF a.transfer_date IS NULL THEN v_warn := v_warn || jsonb_build_object('code', 'NO_TRANSFER_DATE', 'text', 'Übergangstag fehlt, Anschaffungsdatum als Ersatz'); END IF;
    IF v_from IS NULL THEN PERFORM immo_raise('param', 'Weder Übergangstag noch Anschaffungsdatum vorhanden', jsonb_build_object('acquisition_id', p_acquisition_id)); END IF;
    v_to := immo_add_months(v_from, v_years * 12);
    v_basis := immo_acquisition_basis(p_acquisition_id);
    v_ak := (v_basis -> 'base' ->> 'building')::numeric;
    IF v_ak IS NULL OR v_ak <= 0 THEN
        RETURN jsonb_build_object('acquisition_id', p_acquisition_id, 'window_from', v_from, 'window_to', v_to, 'building_ak', NULL, 'status', 'unknown',
            'warnings', v_warn || jsonb_build_object('code', 'ACQ-SPLIT-MISSING', 'text', 'Ohne Kaufpreisaufteilung gibt es keine Gebäudeanschaffungskosten'), 'findings', '[]'::jsonb);
    END IF;
    v_thr_amt := round(v_ak * v_thr / 100, 2);
    FOR v_x IN
        SELECT c.*, ec.counts_for_ank_15pct FROM capital_expenditures_immo c
          LEFT JOIN expenditure_classes_immo ec ON ec.code = c.class_code
         WHERE c.acquisition_id = p_acquisition_id AND c.amount_net IS NOT NULL
           AND COALESCE(c.is_recurring_maintenance, false) = false AND COALESCE(c.is_extension, false) = false
           AND (c.class_code IS NULL OR COALESCE(ec.counts_for_ank_15pct, false) OR c.class_code = 'ank_production_cost')
         ORDER BY c.id
    LOOP
        v_dt := COALESCE(v_x.paid_on, v_x.invoice_date, v_x.performed_to, v_x.performed_from);
        IF v_dt IS NULL OR v_dt < v_from OR v_dt > v_to THEN CONTINUE; END IF;
        IF COALESCE(v_x.is_planned, false) AND v_dt >= p_on THEN
            v_plan := v_plan + v_x.amount_net;
        ELSE
            v_cnt := v_cnt + v_x.amount_net;
        END IF;
        IF v_x.class_code IN ('immediate_deduction', 'distributed_82b') THEN v_bad := v_bad + 1; END IF;
        v_list := v_list || jsonb_build_object('capex_id', v_x.id, 'title', v_x.title, 'amount_net', v_x.amount_net, 'date', v_dt, 'class_code', v_x.class_code, 'is_planned', COALESCE(v_x.is_planned, false));
    END LOOP;
    v_ratio := round(v_cnt / v_ak * 100, 2);
    v_status := CASE WHEN v_cnt > v_thr_amt THEN 'exceeded' WHEN v_cnt >= round(v_ak * v_warnp / 100, 2) THEN 'near' ELSE 'ok' END;
    IF v_status = 'near' THEN v_find := v_find || jsonb_build_object('code', 'ACQ-ANK-15PCT-NEAR', 'severity', 'warning'); END IF;
    IF v_status = 'exceeded' AND v_bad > 0 THEN v_find := v_find || jsonb_build_object('code', 'ACQ-ANK-15PCT-EXCEEDED', 'severity', 'blocking', 'count', v_bad); END IF;
    IF v_plan > 0 AND v_cnt + v_plan > v_thr_amt AND v_status <> 'exceeded' THEN
        v_warn := v_warn || jsonb_build_object('code', 'PLANNED_EXCEEDS', 'text', 'Mit den geplanten Maßnahmen wird die Grenze überschritten');
    END IF;
    RETURN jsonb_build_object('acquisition_id', p_acquisition_id, 'window_from', v_from, 'window_to', v_to, 'building_ak', v_ak, 'threshold_pct', v_thr,
        'threshold_amount', v_thr_amt, 'warn_pct', v_warnp, 'warn_amount', round(v_ak * v_warnp / 100, 2), 'counted', round(v_cnt, 2), 'counted_planned', round(v_plan, 2), 'ratio_pct', v_ratio,
        'status', v_status, 'remaining_before_exceeding', GREATEST(v_thr_amt - v_cnt, 0), 'suggested_class_code', CASE WHEN v_status = 'exceeded' THEN 'ank_production_cost' ELSE NULL END,
        'expenditures', v_list, 'days_to_window_end', v_to - p_on, 'warnings', v_warn, 'findings', v_find, 'legal_ref', '§ 6 Abs. 1 Nr. 1a EStG');
END
$$;

-- F  Spekulationsfrist (§ 23 EStG) ------------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_speculation_check(p_acquisition_id integer, p_on date DEFAULT CURRENT_DATE, p_sale_price numeric DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    a        acquisitions_immo%ROWTYPE;
    v_cur    acquisitions_immo%ROWTYPE;
    v_anchor date;
    v_years  integer;
    v_free   date;
    v_within boolean;
    v_own    boolean := false;
    v_unit   record;
    v_y      integer;
    v_all    boolean;
    v_gain   numeric;
    v_ak     numeric;
    v_afa    numeric := 0;
    v_cost   numeric := 0;
    v_thr    numeric;
    v_find   jsonb := '[]'::jsonb;
    v_depth  integer := 0;
    v_basis  jsonb;
    v_units  integer;
    v_from   date;
    v_to     date;
BEGIN
    SELECT * INTO a FROM acquisitions_immo WHERE id = p_acquisition_id;
    IF NOT FOUND THEN PERFORM immo_raise('acquisition_not_found', 'Erwerb nicht gefunden', jsonb_build_object('acquisition_id', p_acquisition_id)); END IF;
    v_cur := a;
    -- Rechtsnachfolge (unentgeltlicher Erwerb): der Anker ist der des Rechtsvorgängers
    WHILE v_cur.predecessor_acquisition_id IS NOT NULL AND v_depth < 20 LOOP
        SELECT * INTO v_cur FROM acquisitions_immo WHERE id = v_cur.predecessor_acquisition_id;
        EXIT WHEN NOT FOUND;
        v_depth := v_depth + 1;
    END LOOP;
    v_anchor := COALESCE(v_cur.acquisition_date, v_cur.deed_date);
    IF v_anchor IS NULL THEN
        RETURN jsonb_build_object('acquisition_id', p_acquisition_id, 'anchor_date', NULL, 'within_period', NULL, 'warnings',
            jsonb_build_array(jsonb_build_object('code', 'NO_ANCHOR', 'text', 'Das Datum des Kaufvertrags fehlt, die Frist kann nicht berechnet werden')), 'findings', '[]'::jsonb);
    END IF;
    v_years := immo_p4_preq('tax.speculation_years', p_on, a.owner_id)::integer;
    -- § 188 Abs. 2 BGB: die Frist endet am Tag der zehnten Wiederkehr, frei ab dem Folgetag; der Anschaffungstag zählt nicht mit
    v_free := immo_add_months(v_anchor, v_years * 12) + 1;
    v_within := p_on < v_free;

    -- Selbstnutzung im Verkaufsjahr und den beiden Vorjahren (alle Einheiten des Objekts)
    SELECT COUNT(DISTINCT u.id) INTO v_units
      FROM acquisition_objects_immo ao JOIN units_immo u ON u.id = ao.unit_id OR u.building_id = ao.building_id
     WHERE ao.acquisition_id = p_acquisition_id;
    IF v_units > 0 THEN
        v_all := true;
        -- § 23 Abs. 1 Nr. 1 Satz 3 EStG: ausschließlich eigene Wohnzwecke zwischen Anschaffung und Verkauf oder im Verkaufsjahr und den zwei Vorjahren.
        -- Je Jahr zählt nur der Zeitraum ab Besitzübergang (Jahre davor entfallen) und im Verkaufsjahr nur bis zum Verkaufstag (danach gehört die Einheit nicht mehr dazu).
        FOR v_y IN EXTRACT(year FROM p_on)::integer - 2 .. EXTRACT(year FROM p_on)::integer LOOP
            v_from := GREATEST(make_date(v_y, 1, 1), COALESCE(v_cur.transfer_date, v_anchor));
            v_to := LEAST(make_date(v_y, 12, 31), p_on);
            CONTINUE WHEN v_from > v_to;
            FOR v_unit IN SELECT DISTINCT u.id FROM acquisition_objects_immo ao JOIN units_immo u ON u.id = ao.unit_id OR u.building_id = ao.building_id WHERE ao.acquisition_id = p_acquisition_id LOOP
                IF NOT (immo_unit_status(v_unit.id, v_from) = 'owner_use' AND immo_unit_status(v_unit.id, v_to) = 'owner_use') THEN v_all := false; END IF;
            END LOOP;
        END LOOP;
        v_own := v_all;
    END IF;

    IF v_within THEN
        v_find := v_find || jsonb_build_object('code', CASE WHEN v_own THEN 'ACQ-SPEC-OWN-USE' ELSE 'ACQ-SPEC-PERIOD' END, 'severity', CASE WHEN v_own THEN 'info' ELSE 'warning' END, 'free_from', v_free);
    END IF;
    IF p_sale_price IS NOT NULL THEN
        v_basis := immo_acquisition_basis(p_acquisition_id);
        v_ak := COALESCE((v_basis ->> 'price_total')::numeric, 0) + COALESCE((v_basis ->> 'costs_total')::numeric, 0);
        SELECT COALESCE(SUM(e.amount), 0) INTO v_afa FROM depreciation_entries_immo e JOIN depreciation_bases_immo d ON d.id = e.base_id WHERE d.acquisition_id = p_acquisition_id AND e.tax_year <= EXTRACT(year FROM p_on)::integer;
        SELECT COALESCE(SUM((x ->> 'amount')::numeric), 0) INTO v_cost FROM jsonb_array_elements(v_basis -> 'disposal_costs') x;
        v_gain := round(p_sale_price - v_cost - (v_ak - v_afa), 2);
        v_thr := immo_p4_pnum('tax.speculation_threshold_eur', p_on, a.owner_id);
    END IF;
    RETURN jsonb_build_object('acquisition_id', p_acquisition_id, 'anchor_date', v_anchor, 'anchor_acquisition_id', v_cur.id, 'free_from', v_free, 'within_period', v_within,
        'own_use_exempt', v_own, 'days_remaining', CASE WHEN v_within THEN v_free - p_on ELSE 0 END, 'taxable', v_within AND NOT v_own,
        'gain_estimate', v_gain, 'threshold_eur', v_thr, 'depreciation_deducted', v_afa,
        'findings', v_find, 'warnings', '[]'::jsonb, 'legal_ref', '§ 23 Abs. 1 Nr. 1 EStG');
END
$$;

-- G  Verbilligte Vermietung (§ 21 Abs. 2 EStG) ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_own_use_rent_check(p_contract_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_c       contracts_immo%ROWTYPE;
    v_unit    integer;
    v_bld     integer;
    v_rent    numeric;
    v_area    numeric;
    v_local   comparative_rents_immo%ROWTYPE;
    v_market  numeric;
    v_ratio   numeric;
    v_full    numeric;
    v_split   numeric;
    v_class   text;
    v_find    jsonb := '[]'::jsonb;
    v_miss    jsonb := '[]'::jsonb;
BEGIN
    SELECT * INTO v_c FROM contracts_immo WHERE id = p_contract_id;
    IF NOT FOUND THEN PERFORM immo_raise('contract_not_found', 'Vertrag nicht gefunden', jsonb_build_object('contract_id', p_contract_id)); END IF;
    v_full := immo_p4_preq('tax.own_use_full_pct', p_on, v_c.owner_id);
    v_split := immo_p4_preq('tax.own_use_split_pct', p_on, v_c.owner_id);
    SELECT co.unit_id INTO v_unit FROM contract_objects_immo co WHERE co.contract_id = p_contract_id AND co.unit_id IS NOT NULL
       AND co.valid_from <= p_on AND (co.valid_to IS NULL OR co.valid_to >= p_on) ORDER BY co.valid_from DESC LIMIT 1;
    IF v_unit IS NOT NULL THEN SELECT u.building_id INTO v_bld FROM units_immo u WHERE u.id = v_unit; END IF;
    -- Miete einschließlich umlagefähiger Kosten: Kaltmiete plus Vorauszahlung auf Betriebs- und Heizkosten
    SELECT COALESCE(SUM(i.amount), 0) INTO v_rent FROM contract_items_immo i JOIN contract_item_types_immo t ON t.code = i.item_type_code
     WHERE i.contract_id = p_contract_id AND NOT i.is_planned AND i.valid_from <= p_on AND (i.valid_to IS NULL OR i.valid_to >= p_on)
       AND (COALESCE(t.is_net_cold_rent, false) OR COALESCE(i.counts_as_net_cold_rent, false) OR (COALESCE(t.is_prepayment, false) AND t.settlement_kind_code IN ('operating_costs', 'heating')));
    v_area := CASE WHEN v_unit IS NULL THEN NULL ELSE immo_metric_value('living_area', p_on, v_unit) END;
    SELECT l.* INTO v_local FROM comparative_rents_immo l
     WHERE (l.unit_id = v_unit OR (l.unit_id IS NULL AND l.building_id = v_bld))
       AND l.rent_per_m2_mid IS NOT NULL AND l.valid_from <= p_on AND (l.valid_to IS NULL OR l.valid_to >= p_on)
     ORDER BY (l.unit_id IS NOT NULL) DESC, l.valid_from DESC LIMIT 1;
    IF v_local.id IS NULL THEN v_miss := v_miss || to_jsonb('local_comparative_rent'::text); END IF;
    IF v_area IS NULL THEN v_miss := v_miss || to_jsonb('living_area'::text); END IF;
    IF v_local.id IS NULL OR v_area IS NULL OR v_area <= 0 THEN
        RETURN jsonb_build_object('contract_id', p_contract_id, 'unit_id', v_unit, 'rent_total', round(v_rent, 2), 'class', NULL, 'missing', v_miss, 'findings', v_find);
    END IF;
    v_market := (v_local.rent_per_m2_mid + COALESCE(v_local.service_charges_per_m2, 0)) * v_area;
    v_ratio := round(v_rent / v_market * 100, 2);
    v_class := CASE WHEN v_ratio >= v_full THEN 'full' WHEN v_ratio >= v_split THEN 'forecast' ELSE 'split' END;
    IF v_ratio < v_full THEN v_find := v_find || jsonb_build_object('code', 'TAX-RENT-BELOW-66', 'severity', 'warning'); END IF;
    IF v_ratio < v_split THEN v_find := v_find || jsonb_build_object('code', 'TAX-RENT-BELOW-50', 'severity', 'warning'); END IF;
    RETURN jsonb_build_object('contract_id', p_contract_id, 'unit_id', v_unit, 'living_area', v_area, 'rent_total', round(v_rent, 2), 'market_rent_total', round(v_market, 2),
        'ratio_pct', v_ratio, 'class', v_class, 'deductible_share_pct', CASE WHEN v_class = 'split' THEN v_ratio ELSE 100 END,
        'full_pct', v_full, 'split_pct', v_split, 'missing', v_miss, 'findings', v_find, 'legal_ref', '§ 21 Abs. 2 EStG');
END
$$;

-- H  Kennzahlen ----------------------------------------------------------------------------------------------------------

-- Kennzahlen aus gelieferten Werten (p_params) und, bei Erwerben, aus der Datenbank; fehlende Eingaben ergeben null und einen Eintrag in missing,
-- nie einen erfundenen Wert. p_params: rent_net_cold_year, purchase_price, closing_costs, non_allocable_costs, interest_year, principal_year,
-- loan_balance, market_value, loan_rate_pct, equity, loan_for_purchase, rent_target_year, living_area, dscr_min, ltv_warn_pct
CREATE OR REPLACE FUNCTION immo_kpis(p_entity_type text, p_entity_id integer, p_year integer, p_params jsonb DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    p        jsonb := COALESCE(p_params, '{}'::jsonb);
    v_rent   numeric := immo_p4_num(p, 'rent_net_cold_year');
    v_price  numeric := immo_p4_num(p, 'purchase_price');
    v_close  numeric := immo_p4_num(p, 'closing_costs');
    v_nonal  numeric := immo_p4_num(p, 'non_allocable_costs');
    v_int    numeric := immo_p4_num(p, 'interest_year');
    v_prin   numeric := immo_p4_num(p, 'principal_year');
    v_lbal   numeric := immo_p4_num(p, 'loan_balance');
    v_mv     numeric := immo_p4_num(p, 'market_value');
    v_lrate  numeric := immo_p4_num(p, 'loan_rate_pct');
    v_eq     numeric := immo_p4_num(p, 'equity');
    v_loan_buy numeric := immo_p4_num(p, 'loan_for_purchase');
    v_sollmiete numeric := immo_p4_num(p, 'rent_target_year');
    v_area   numeric := immo_p4_num(p, 'living_area');
    v_dscr_min numeric := immo_p4_num(p, 'dscr_min');
    v_ltv_warn numeric := immo_p4_num(p, 'ltv_warn_pct');
    v_basis  jsonb;
    v_miss   jsonb := '[]'::jsonb;
    v_noi    numeric; v_gross numeric; v_net numeric; v_factor numeric; v_eqr numeric; v_cf numeric; v_ltv numeric; v_dscr numeric; v_vac numeric; v_m2 numeric;
    v_owner  integer;
    v_on     date;
    v_neg_on boolean;
BEGIN
    IF p_entity_type IS NULL OR p_entity_type NOT IN ('owner', 'plot', 'building', 'unit', 'acquisition') THEN
        PERFORM immo_raise('param', 'Unbekannte Objektart', jsonb_build_object('entity_type', p_entity_type));
    END IF;
    IF p_year IS NULL OR p_year NOT BETWEEN 1900 AND 2200 THEN PERFORM immo_raise('param', 'Das Jahr ist ungültig', jsonb_build_object('year', p_year)); END IF;
    v_on := make_date(p_year, 12, 31);
    IF p_entity_type = 'acquisition' AND p_entity_id IS NOT NULL THEN
        SELECT a.owner_id INTO v_owner FROM acquisitions_immo a WHERE a.id = p_entity_id;
        IF v_price IS NULL OR v_close IS NULL THEN
            v_basis := immo_acquisition_basis(p_entity_id);
            IF v_price IS NULL THEN v_price := (v_basis ->> 'price_total')::numeric; END IF;
            IF v_close IS NULL THEN v_close := (v_basis ->> 'costs_total')::numeric; END IF;
        END IF;
    END IF;
    IF v_ltv_warn IS NULL THEN v_ltv_warn := immo_p4_pnum('kpi.ltv_warn_pct', v_on, v_owner); END IF;
    IF v_dscr_min IS NULL THEN v_dscr_min := immo_p4_pnum('kpi.dscr_min', v_on, v_owner); END IF;
    v_neg_on := COALESCE(immo_p4_ptext('kpi.neg_leverage_enabled', v_on, v_owner), 'true') = 'true';
    IF v_rent IS NULL THEN v_miss := v_miss || to_jsonb('rent_net_cold_year'::text); END IF;
    IF v_price IS NULL OR v_price <= 0 THEN v_miss := v_miss || to_jsonb('purchase_price'::text); END IF;
    IF v_nonal IS NULL THEN v_miss := v_miss || to_jsonb('non_allocable_costs'::text); END IF;

    IF v_rent IS NOT NULL AND v_price > 0 THEN
        v_gross := round(v_rent / v_price * 100, 2);
        v_factor := CASE WHEN v_rent > 0 THEN round(v_price / v_rent, 2) END;
    END IF;
    IF v_rent IS NOT NULL AND v_nonal IS NOT NULL THEN
        v_noi := v_rent - v_nonal;
        IF v_price > 0 THEN v_net := round(v_noi / (v_price + COALESCE(v_close, 0)) * 100, 2); END IF;
    END IF;
    IF v_eq IS NULL AND v_price > 0 AND v_loan_buy IS NOT NULL THEN v_eq := v_price + COALESCE(v_close, 0) - v_loan_buy; END IF;
    IF v_noi IS NOT NULL AND v_int IS NOT NULL AND v_eq IS NOT NULL AND v_eq > 0 THEN v_eqr := round((v_noi - v_int) / v_eq * 100, 2); END IF;
    IF v_noi IS NOT NULL AND v_int IS NOT NULL AND v_prin IS NOT NULL THEN v_cf := round(v_noi - v_int - v_prin, 2); END IF;
    IF v_lbal IS NOT NULL AND v_mv IS NOT NULL AND v_mv > 0 THEN v_ltv := round(v_lbal / v_mv * 100, 2); END IF;
    IF v_noi IS NOT NULL AND v_int IS NOT NULL AND v_prin IS NOT NULL AND (v_int + v_prin) > 0 THEN v_dscr := round(v_noi / (v_int + v_prin), 2); END IF;
    IF v_sollmiete IS NOT NULL AND v_sollmiete > 0 AND v_rent IS NOT NULL THEN v_vac := round((v_sollmiete - v_rent) / v_sollmiete * 100, 2); END IF;
    IF v_rent IS NOT NULL AND v_area IS NOT NULL AND v_area > 0 THEN v_m2 := round(v_rent / 12 / v_area, 2); END IF;
    RETURN jsonb_build_object('entity_type', p_entity_type, 'entity_id', p_entity_id, 'year', p_year,
        'inputs', jsonb_build_object('rent_net_cold_year', v_rent, 'purchase_price', v_price, 'closing_costs', v_close, 'non_allocable_costs', v_nonal, 'interest_year', v_int,
                  'principal_year', v_prin, 'loan_balance', v_lbal, 'market_value', v_mv, 'equity', v_eq),
        'kpis', jsonb_build_object('gross_yield_pct', v_gross, 'price_factor', v_factor, 'noi', v_noi, 'net_yield_pct', v_net, 'equity_return_pre_tax_pct', v_eqr,
                  'cashflow_pre_tax', v_cf, 'ltv_pct', v_ltv, 'dscr', v_dscr, 'vacancy_rate_pct', v_vac, 'rent_per_m2', v_m2),
        'flags', jsonb_build_object('ltv_high', CASE WHEN v_ltv IS NULL OR v_ltv_warn IS NULL THEN NULL ELSE v_ltv > v_ltv_warn END,
                  'dscr_low', CASE WHEN v_dscr IS NULL OR v_dscr_min IS NULL THEN NULL ELSE v_dscr < v_dscr_min END,
                  'neg_leverage', CASE WHEN v_lrate IS NULL OR v_net IS NULL OR NOT v_neg_on THEN NULL ELSE v_lrate > v_net END),
        'missing', v_miss, 'warnings', '[]'::jsonb);
END
$$;

-- I  Grundsteuer ----------------------------------------------------------------------------------------------------------

-- Raten aus einem Bescheid; idempotent, vorhandene Zeilen (auch bezahlte) bleiben unverändert. Jahresbetrag: Bescheidwert, sonst Berechnung
-- aus Wert, Messzahl und Hebesatz; Fälligkeiten aus dem Rechtsparameter tax.property_tax_due_dates
CREATE OR REPLACE FUNCTION immo_property_tax_generate_installments(p_assessment_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    a        property_tax_assessments_immo%ROWTYPE;
    v_year   integer;
    v_y0     integer;
    v_y1     integer;
    v_annual numeric;
    v_dates  text[];
    v_n      integer;
    v_each   numeric;
    v_amt    numeric;
    v_due    date;
    v_i      integer;
    v_created integer := 0;
    v_kept   integer := 0;
    v_years  jsonb := '[]'::jsonb;
    v_ins    jsonb;
    v_measure numeric;
    v_warn   jsonb := '[]'::jsonb;
BEGIN
    SELECT * INTO a FROM property_tax_assessments_immo WHERE id = p_assessment_id;
    IF NOT FOUND THEN PERFORM immo_raise('assessment_not_found', 'Grundsteuerbescheid nicht gefunden', jsonb_build_object('assessment_id', p_assessment_id)); END IF;
    IF COALESCE(a.is_tax_exempt, false) THEN
        RETURN immo_ok(jsonb_build_object('assessment_id', p_assessment_id, 'years', '[]'::jsonb, 'created', 0, 'kept', 0, 'warnings', jsonb_build_array(jsonb_build_object('code', 'TAX_EXEMPT', 'text', 'Der Bescheid ist steuerbefreit'))));
    END IF;
    v_y0 := EXTRACT(year FROM a.valid_from)::integer;
    v_y1 := LEAST(COALESCE(EXTRACT(year FROM a.valid_to)::integer, v_y0 + 1), EXTRACT(year FROM CURRENT_DATE)::integer + 1);
    v_dates := string_to_array(COALESCE(immo_p4_ptext('tax.property_tax_due_dates', a.valid_from, a.owner_id), '02-15,05-15,08-15,11-15'), ',');
    v_measure := CASE WHEN a.measure_amount IS NOT NULL THEN a.measure_amount
                      WHEN a.tax_value IS NOT NULL AND a.measure_rate_permille IS NOT NULL THEN a.tax_value * a.measure_rate_permille / 1000 * (1 - COALESCE(a.reduction_pct, 0) / 100) END;
    v_annual := COALESCE(a.annual_amount, CASE WHEN v_measure IS NOT NULL AND a.hebesatz_pct IS NOT NULL THEN round(v_measure * a.hebesatz_pct / 100, 2) END);
    IF v_annual IS NULL THEN
        RETURN immo_ok(jsonb_build_object('assessment_id', p_assessment_id, 'years', '[]'::jsonb, 'created', 0, 'kept', 0,
            'warnings', jsonb_build_array(jsonb_build_object('code', 'NO_AMOUNT', 'text', 'Weder Jahresbetrag noch Berechnungsgrundlage im Bescheid'))));
    END IF;
    FOR v_year IN v_y0 .. v_y1 LOOP
        v_ins := '[]'::jsonb;
        IF COALESCE(a.pays_yearly, false) THEN
            v_due := make_date(v_year, 7, 1);
            IF EXISTS (SELECT 1 FROM property_tax_installments_immo WHERE assessment_id = p_assessment_id AND due_on = v_due) THEN v_kept := v_kept + 1;
            ELSE INSERT INTO property_tax_installments_immo (assessment_id, due_on, amount) VALUES (p_assessment_id, v_due, v_annual); v_created := v_created + 1; END IF;
            v_ins := v_ins || jsonb_build_object('due_on', v_due, 'amount', v_annual);
        ELSE
            v_n := cardinality(v_dates);
            v_each := round(v_annual / v_n, 2);
            FOR v_i IN 1 .. v_n LOOP
                v_amt := CASE WHEN v_i = v_n THEN v_annual - v_each * (v_n - 1) ELSE v_each END;
                v_due := make_date(v_year, split_part(v_dates[v_i], '-', 1)::integer, split_part(v_dates[v_i], '-', 2)::integer);
                IF EXISTS (SELECT 1 FROM property_tax_installments_immo WHERE assessment_id = p_assessment_id AND due_on = v_due) THEN v_kept := v_kept + 1;
                ELSE INSERT INTO property_tax_installments_immo (assessment_id, due_on, amount) VALUES (p_assessment_id, v_due, v_amt); v_created := v_created + 1; END IF;
                v_ins := v_ins || jsonb_build_object('due_on', v_due, 'amount', v_amt);
            END LOOP;
        END IF;
        v_years := v_years || jsonb_build_object('year', v_year, 'annual_amount', v_annual, 'installments', v_ins);
    END LOOP;
    RETURN immo_ok(jsonb_build_object('assessment_id', p_assessment_id, 'years', v_years, 'created', v_created, 'kept', v_kept, 'warnings', v_warn));
END
$$;

-- Kommentare ---------------------------------------------------------------------------------------------------------------
COMMENT ON FUNCTION immo_add_months(date, integer) IS 'Monatsaddition mit Monatsende-Regel (31.01. plus 1 Monat gleich Monatsende), § 188 Abs. 3 BGB';
COMMENT ON FUNCTION immo_p4_num(jsonb, text) IS 'Sicherer Leser für Zahlen in Nutzlasten (falscher Typ ergibt IMMO_PARAM)';
COMMENT ON FUNCTION immo_p4_pnum(text, date, integer, text) IS 'Rechtsparameter als Zahl zum Stichtag (aus legal_params_immo, nie aus dem Code); fehlt er, NULL';
COMMENT ON FUNCTION immo_p4_ptext(text, date, integer, text) IS 'Rechtsparameter als Text zum Stichtag';
COMMENT ON FUNCTION immo_p4_pdate(text, date, integer, text) IS 'Rechtsparameter als Datum zum Stichtag';
COMMENT ON FUNCTION immo_p4_days360(date, date) IS 'Zinstage nach der deutschen Methode 30/360';
COMMENT ON FUNCTION immo_p4_loan_owner(integer) IS 'Eigentümer des Darlehensvertrags (für Rechtsparameter und Rechteprüfung)';
COMMENT ON FUNCTION immo_loan_schedule(integer, date, boolean) IS 'Immo: Tilgungsplan (Annuität, Raten, endfällig, tilgungsfrei, Sondertilgung, 30/360, act/360, act/365, act/act); tatsächliche Raten ersetzen berechnete; Bankstand als Anker; Zeilen auf Cent gerundet, Summen aus ungerundeten Werten';
COMMENT ON FUNCTION immo_loan_balance(integer, date) IS 'Immo: Restschuld zum Stichtag (Bankstand, tatsächliche Rate oder Plan)';
COMMENT ON FUNCTION immo_loan_489_date(integer, text, date) IS 'Immo: Kündigungsrecht nach § 489 BGB (zehn Jahre nach vollständigem Empfang in den Lesarten early und strict, Ende der Zinsbindung, variabler Zins); Marktzins nur als Hinweis; Ergebnis ist ein Vorschlag, die Rechtsprüfung bleibt beim Benutzer';
COMMENT ON FUNCTION immo_loan_interest_year(integer, integer, text) IS 'Immo: Schuldzinsen eines Jahres je Objekt (Bankbescheinigung vor Zahlungen vor Plan), Gebühren und Disagio';
COMMENT ON FUNCTION immo_loan_split_payment(integer, date, numeric, numeric) IS 'Immo: ordnet eine Bankzahlung einer Rate zu und teilt sie in Zins, Tilgung und Gebühr (schreibt nichts)';
COMMENT ON FUNCTION immo_loan_installment_confirm(integer, date, numeric, integer, boolean) IS 'Immo: schreibt eine bestätigte Bankzahlung als tatsächliche Rate (idempotent je Fälligkeit)';
COMMENT ON FUNCTION immo_acquisition_basis(integer) IS 'Immo: Anschaffungskosten und Aufteilung auf Grund und Boden, Gebäude, Außenanlagen, Inventar samt Nebenkosten; Finanzierungskosten sind nie enthalten';
COMMENT ON FUNCTION immo_p4_depr_rate(integer) IS 'Immo: Abschreibungssatz einer Basis (eigener Satz, Regelzeile nach Fertigstellungsjahr, F-34)';
COMMENT ON FUNCTION immo_p4_depr_line(integer, integer) IS 'Immo: Jahresbetrag einer Abschreibungsbasis mit Lauf über die Vorjahre (linear, degressiv, Nutzungsdauer, Sonder-AfA, sofort, Pool)';
COMMENT ON FUNCTION immo_depreciation_year(text, integer, integer) IS 'Immo: AfA je Strang für Eigentümer, Grundstück, Haus, Einheit, Erwerb oder Basis';
COMMENT ON FUNCTION immo_depreciation_lock_year(integer, integer, numeric) IS 'Immo: schreibt ein Abschreibungsjahr fest (danach unveränderlich)';
COMMENT ON FUNCTION immo_depreciation_base_create(jsonb) IS 'Immo: legt die Abschreibungsbasen eines Erwerbs aus der Kaufpreisaufteilung an (Grund und Boden ohne Abschreibung)';
COMMENT ON FUNCTION immo_ank_15pct(integer, date) IS 'Immo: anschaffungsnahe Herstellungskosten, 15-Prozent-Grenze innerhalb von drei Jahren nach Übergang (§ 6 Abs. 1 Nr. 1a EStG)';
COMMENT ON FUNCTION immo_speculation_check(integer, date, numeric) IS 'Immo: Spekulationsfrist § 23 EStG ab Datum des Kaufvertrags (F-34), mit Selbstnutzungsausnahme und Gewinnschätzung';
COMMENT ON FUNCTION immo_own_use_rent_check(integer, date) IS 'Immo: Entgeltlichkeit bei verbilligter Vermietung, § 21 Abs. 2 EStG, gegen die ortsübliche Miete';
COMMENT ON FUNCTION immo_kpis(text, integer, integer, jsonb) IS 'Immo: Kennzahlen (Brutto- und Nettorendite, Kaufpreisfaktor, Eigenkapitalrendite, Cashflow, Beleihungsauslauf, Schuldendienstdeckung); fehlende Eingaben ergeben null und missing';
COMMENT ON FUNCTION immo_property_tax_generate_installments(integer) IS 'Immo: erzeugt idempotent die Grundsteuerraten aus dem Bescheid';
