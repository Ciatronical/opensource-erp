-- P2d: Kündigung (§§ 573 bis 573d, 580a, 584 BGB, Sonderkündigungsrechte) und Kaution (§ 551 BGB)
-- Alle Fristen kommen aus notice_rules_immo, Rechtsparametern, Feiertagen und Vertragsdaten; nichts steht im Code.

-- ---------------------------------------------------------------------------------------------------------------------
-- Kündigungstermin
-- ---------------------------------------------------------------------------------------------------------------------

-- n-ter Werktag ab dem Monatsersten (Samstag zählt oder nicht, Feiertage des Gebiets)
CREATE OR REPLACE FUNCTION immo_p2_nth_workday(p_month_start date, p_n integer, p_region text, p_saturday boolean) RETURNS date LANGUAGE plpgsql STABLE AS $$
DECLARE d date := p_month_start - 1; n integer := GREATEST(COALESCE(p_n, 1), 1); g integer := 0;
BEGIN
    WHILE n > 0 AND g < 60 LOOP
        d := d + 1; g := g + 1;
        IF immo_is_workday(d, p_region, p_saturday) THEN n := n - 1; END IF;
    END LOOP;
    RETURN d;
END
$$;

-- erster Termin des Kündigungsrasters am oder nach dem Tag (Monatsende, Quartalsende, Halbjahresende, Jahresende, fester Tag)
CREATE OR REPLACE FUNCTION immo_p2_grid_next(p_from date, p_term text, p_ref_month integer, p_ref_day integer) RETURNS date LANGUAGE plpgsql STABLE AS $$
DECLARE s integer; d date;
BEGIN
    IF p_term IS NULL OR p_term = 'any_day' THEN RETURN p_from; END IF;
    IF p_term = 'fixed_day' AND p_ref_month IS NOT NULL AND p_ref_day IS NOT NULL THEN
        d := make_date(extract(year FROM p_from)::integer, p_ref_month, LEAST(p_ref_day, 28));
        IF p_ref_day > 28 THEN d := immo_p2_last_of(make_date(extract(year FROM p_from)::integer, p_ref_month, 1)); END IF;
        IF d < p_from THEN d := (d + interval '1 year')::date; END IF;
        RETURN d;
    END IF;
    SELECT t.period_months INTO s FROM notice_terms_immo t WHERE t.code = p_term;
    IF s IS NULL OR s < 1 THEN s := 1; END IF;
    d := immo_p2_last_of(make_date(extract(year FROM p_from)::integer, (ceil(extract(month FROM p_from) / s::numeric) * s)::integer, 1));
    IF d < p_from THEN d := immo_p2_last_of(immo_p2_add_months(immo_p2_first_of(d), s)); END IF;
    RETURN d;
END
$$;

-- spätester Zugang für ein Vertragsende: Zeitraum von n Monaten endet am Endtag, beginnt am Tag danach, Zugang am Tag davor
CREATE OR REPLACE FUNCTION immo_p2_latest_receipt(p_end date, p_months integer) RETURNS date LANGUAGE sql IMMUTABLE AS $$
    SELECT immo_p2_add_months(p_end + 1, -COALESCE(p_months, 0)) - 1
$$;

-- Kündigungstermin: frühestes Vertragsende, spätester Zugang für ein gewünschtes Ende, gewählte Regel, Hinweise.
-- p_side: lessee, lessor, both. p_kind: ordinary, extraordinary_notice (Sonderkündigung mit gesetzlicher Frist).
-- p_event_on: Zugang des auslösenden Ereignisses (Mieterhöhung, Modernisierungsankündigung) bei Sonderkündigungsrechten.
CREATE OR REPLACE FUNCTION immo_notice_date(p_contract integer, p_side text, p_receipt date, p_kind text DEFAULT 'ordinary', p_requested_end date DEFAULT NULL,
                                            p_rule_code text DEFAULT NULL, p_event_on date DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c        contracts_immo%ROWTYPE := immo_p2_contract(p_contract);
    l        leases_immo%ROWTYPE;
    r        notice_rules_immo%ROWTYPE;
    v_family text;
    v_usage  text;
    v_region text := immo_p2_region_of_contract(p_contract, COALESCE(p_receipt, CURRENT_DATE));
    v_start  date;
    v_tenure numeric;
    v_a      interval;
    v_months integer;
    v_term   text;
    v_source text := 'rule';
    v_cw     integer;
    v_base   date;
    v_cutoff date;
    v_earliest date;
    v_end    date;
    v_latest date;
    v_win_end date;
    v_in_win boolean := NULL;
    v_hints  jsonb := '[]'::jsonb;
    v_min_applied boolean := false;
    v_e      date;
    v_guard  integer := 0;
    v_stat_months integer;
    v_ys     integer;
BEGIN
    IF p_receipt IS NULL THEN
        PERFORM immo_raise('param', 'Der Zugang der Kündigung fehlt', jsonb_build_object('field', 'receipt'));
    END IF;
    PERFORM immo_p2_chk_date(p_receipt, 'receipt'); PERFORM immo_p2_chk_date(p_requested_end, 'requested_end'); PERFORM immo_p2_chk_date(p_event_on, 'event_on');
    IF p_side NOT IN ('lessee', 'lessor', 'both') THEN
        PERFORM immo_raise('param', 'Seite der Kündigung unbekannt', jsonb_build_object('field', 'side', 'value', p_side));
    END IF;
    SELECT * INTO l FROM leases_immo WHERE contract_id = p_contract;
    SELECT t.family_code INTO v_family FROM contract_types_immo t WHERE t.code = c.contract_type_code;
    v_usage := l.usage_class_code;
    v_start := COALESCE(l.handed_over_on, c.valid_from);
    v_a := age(p_receipt, v_start);
    v_tenure := round((extract(year FROM v_a) * 12 + extract(month FROM v_a) + extract(day FROM v_a) / 31.0) / 12.0, 4);   -- vier Stellen: 4 Jahre 11 Monate 30 Tage dürfen nicht auf 5,00 runden
    IF p_receipt < v_start THEN v_tenure := 0; END IF;

    -- Regel wählen: gewünschte Regel, sonst die genaueste passende (Nutzungsart, Vertragsfamilie, Seite, Mietdauer)
    SELECT * INTO r FROM notice_rules_immo n
     WHERE (p_rule_code IS NOT NULL AND n.code = p_rule_code)
        OR (p_rule_code IS NULL
            AND n.termination_kind_code = p_kind
            AND n.side_code IN (p_side, 'both')
            AND n.valid_from <= p_receipt AND (n.valid_to IS NULL OR n.valid_to >= p_receipt)
            AND (n.contract_family_code IS NULL OR n.contract_family_code = v_family)
            AND (n.usage_class_code IS NULL OR n.usage_class_code = v_usage)
            AND (n.region_code IS NULL OR n.region_code = v_region)
            AND COALESCE(n.tenancy_years_from, 0) <= v_tenure AND (n.tenancy_years_until IS NULL OR v_tenure < n.tenancy_years_until)
            AND NOT (n.termination_kind_code = 'ordinary' AND n.sort BETWEEN 11 AND 99))
     ORDER BY (n.usage_class_code IS NOT NULL) DESC, (n.contract_family_code IS NOT NULL) DESC, (n.side_code = p_side) DESC, COALESCE(n.tenancy_years_from, 0) DESC, n.sort DESC, n.id
     LIMIT 1;
    IF NOT FOUND THEN
        PERFORM immo_raise('notice_rule_missing', 'Für diesen Vertrag und diese Kündigungsart gibt es keine Kündigungsregel', jsonb_build_object('contract_id', p_contract, 'kind', p_kind, 'side', p_side));
    END IF;
    v_months := r.period_months;
    v_term := r.term_code;
    v_cw := COALESCE(r.cutoff_working_day, immo_p4_preq('immo.584.cutoff_working_day', p_receipt, NULL, v_region)::integer);

    -- vertragliche Kündigungsfrist: Wohnraum nur zugunsten des Mieters abweichend (§ 573c Abs. 4), Geschäftsraum und Pacht frei
    IF p_kind = 'ordinary' AND r.period_kind_code IN ('monthly_wd3', 'quarterly_wd3', 'half_year_wd3_year_end') THEN
        IF v_usage = 'residential' THEN
            v_stat_months := v_months;
            IF p_side = 'lessor' AND COALESCE(l.landlord_notice_months, 0) > COALESCE(v_months, 0) THEN
                v_months := l.landlord_notice_months; v_source := 'contract';
            END IF;
            IF c.notice_months IS NOT NULL AND p_side = 'lessee' AND c.notice_months > COALESCE(v_stat_months, 0) THEN
                v_hints := v_hints || jsonb_build_array(jsonb_build_object('code', 'agreement_void_573c4',
                    'text', 'Eine längere Kündigungsfrist des Mieters im Wohnraummietvertrag ist unwirksam (§ 573c Abs. 4 BGB); es gilt die gesetzliche Frist'));
            END IF;
            IF c.notice_months IS NOT NULL AND p_side = 'lessor' AND c.notice_months < COALESCE(v_stat_months, 0) THEN
                v_hints := v_hints || jsonb_build_array(jsonb_build_object('code', 'agreement_void_573c4',
                    'text', 'Eine kürzere Kündigungsfrist des Vermieters im Wohnraummietvertrag ist unwirksam (§ 573c Abs. 4 BGB); es gilt die gesetzliche Frist'));
            END IF;
        ELSIF c.notice_months IS NOT NULL THEN
            v_months := c.notice_months; v_term := COALESCE(c.notice_term_code, v_term, 'month_end'); v_source := 'contract';
        END IF;
    END IF;

    IF v_source = 'contract' AND v_usage IS DISTINCT FROM 'residential' THEN
        -- Raster aus dem Vertrag: spätester Zugang = Endtag + 1 Tag - n Monate - 1 Tag
        v_e := immo_p2_grid_next(immo_p2_last_of(p_receipt), v_term, c.notice_ref_month, c.notice_ref_day);
        WHILE immo_p2_latest_receipt(v_e, v_months) < p_receipt AND v_guard < 60 LOOP
            v_e := immo_p2_grid_next(v_e + 1, v_term, c.notice_ref_month, c.notice_ref_day);
            v_guard := v_guard + 1;
        END LOOP;
        v_earliest := v_e;
    ELSIF r.period_kind_code = 'monthly_wd3' THEN
        v_base := immo_p2_first_of(p_receipt);
        v_cutoff := immo_p2_nth_workday(v_base, v_cw, v_region, COALESCE(r.counts_saturday, true));
        IF p_receipt > v_cutoff THEN
            v_base := immo_p2_add_months(v_base, 1);
            v_cutoff := immo_p2_nth_workday(v_base, v_cw, v_region, COALESCE(r.counts_saturday, true));
        END IF;
        v_earliest := immo_p2_last_of(immo_p2_add_months(v_base, GREATEST(COALESCE(v_months, 3) - 1, 0)));
    ELSIF r.period_kind_code = 'quarterly_wd3' THEN
        v_base := make_date(extract(year FROM p_receipt)::integer, ((extract(month FROM p_receipt)::integer - 1) / 3) * 3 + 1, 1);
        v_cutoff := immo_p2_nth_workday(v_base, v_cw, v_region, COALESCE(r.counts_saturday, true));
        IF p_receipt > v_cutoff THEN
            v_base := immo_p2_add_months(v_base, 3);
            v_cutoff := immo_p2_nth_workday(v_base, v_cw, v_region, COALESCE(r.counts_saturday, true));
        END IF;
        v_earliest := immo_p2_last_of(immo_p2_add_months(v_base, 5));
    ELSIF r.period_kind_code = 'half_year_wd3_year_end' THEN
        -- § 584 Abs. 1 BGB: nur zum Schluss eines Pachtjahres (Beginn laut Vertrag, sonst Januar), Zugang bis zum dritten Werktag des letzten Halbjahres
        SELECT COALESCE(ll.lease_year_start_month, 1) INTO v_ys FROM land_leases_immo ll WHERE ll.contract_id = p_contract;
        v_ys := COALESCE(v_ys, 1);
        v_e := immo_p2_last_of(make_date(extract(year FROM p_receipt)::integer, CASE WHEN v_ys = 1 THEN 12 ELSE v_ys - 1 END, 1));
        IF v_e < p_receipt THEN v_e := immo_p2_last_of(immo_p2_add_months(immo_p2_first_of(v_e), 12)); END IF;
        LOOP
            v_cutoff := immo_p2_nth_workday(immo_p2_add_months(immo_p2_first_of(v_e), -5), v_cw, v_region, COALESCE(r.counts_saturday, true));
            EXIT WHEN p_receipt <= v_cutoff OR v_guard > 5;
            v_e := immo_p2_last_of(immo_p2_add_months(immo_p2_first_of(v_e), 12)); v_guard := v_guard + 1;
        END LOOP;
        v_earliest := v_e; v_guard := 0;
    ELSIF r.period_kind_code = 'monthly_day15' THEN
        v_base := immo_p2_first_of(p_receipt);
        IF extract(day FROM p_receipt)::integer > COALESCE(r.cutoff_working_day, 15) THEN v_base := immo_p2_add_months(v_base, 1); END IF;
        v_cutoff := make_date(extract(year FROM v_base)::integer, extract(month FROM v_base)::integer, COALESCE(r.cutoff_working_day, 15));
        v_earliest := immo_p2_last_of(immo_p2_add_months(v_base, COALESCE(v_months, 0)));
    ELSIF r.period_kind_code = 'event_window' THEN
        v_win_end := immo_p2_last_of(immo_p2_add_months(COALESCE(p_event_on, p_receipt),
                         COALESCE(r.window_months, (immo_legal_param('immo.561.window_months', v_region, p_receipt) ->> 'value_numeric')::integer, 2)));
        v_in_win := p_receipt <= v_win_end;
        v_earliest := immo_p2_last_of(immo_p2_add_months(p_receipt, COALESCE(v_months, 2)));
        IF NOT v_in_win THEN
            v_hints := v_hints || jsonb_build_array(jsonb_build_object('code', 'window_missed', 'text', 'Die Frist für die Sonderkündigung ist abgelaufen (Ablauf ' || to_char(v_win_end, 'DD.MM.YYYY') || ')'));
        END IF;
    ELSE
        v_earliest := immo_p2_last_of(immo_p2_add_months(immo_p2_first_of(p_receipt), COALESCE(v_months, 3)));
        v_hints := v_hints || jsonb_build_array(jsonb_build_object('code', 'period_kind_unknown', 'text', 'Die Fristart der Regel ist nicht berechenbar, bitte Termin prüfen'));
    END IF;

    -- Mindestlaufzeit und Kündigungsverzicht schieben das Ende nach hinten
    IF p_kind = 'ordinary' AND c.min_term_until IS NOT NULL AND v_earliest < c.min_term_until THEN
        v_earliest := immo_p2_grid_next(c.min_term_until, CASE WHEN v_source = 'contract' THEN v_term ELSE COALESCE(r.term_code, 'month_end') END, c.notice_ref_month, c.notice_ref_day);
        v_min_applied := true;
        v_hints := v_hints || jsonb_build_array(jsonb_build_object('code', 'min_term', 'text', 'Die Mindestlaufzeit bis ' || to_char(c.min_term_until, 'DD.MM.YYYY') || ' schiebt das Vertragsende nach hinten'));
    END IF;
    IF p_kind = 'ordinary' AND c.term_type_code = 'fixed_term' THEN
        v_hints := v_hints || jsonb_build_array(jsonb_build_object('code', 'fixed_term', 'text', 'Befristeter Vertrag: eine ordentliche Kündigung ist ausgeschlossen, das Vertragsende ist der Ablauf der Befristung'));
        IF c.valid_to IS NOT NULL THEN v_earliest := GREATEST(v_earliest, c.valid_to); END IF;
    END IF;

    -- gewünschtes Ende: nicht vor dem frühesten Termin, auf dem Raster
    v_end := v_earliest;
    IF p_requested_end IS NOT NULL THEN
        IF p_requested_end < v_earliest THEN
            v_hints := v_hints || jsonb_build_array(jsonb_build_object('code', 'requested_end_too_early',
                'text', 'Das gewünschte Ende ' || to_char(p_requested_end, 'DD.MM.YYYY') || ' ist zu früh; frühester Termin ist ' || to_char(v_earliest, 'DD.MM.YYYY')));
        ELSE
            v_end := p_requested_end;
            IF r.period_kind_code IN ('monthly_wd3', 'quarterly_wd3', 'half_year_wd3_year_end', 'event_window') AND v_source = 'rule'
               AND v_end <> immo_p2_last_of(v_end) THEN
                v_end := immo_p2_last_of(v_end);
                v_hints := v_hints || jsonb_build_array(jsonb_build_object('code', 'requested_end_moved', 'text', 'Das Ende wird auf das Monatsende gelegt'));
            END IF;
        END IF;
    END IF;

    -- spätester Zugang für das gewählte Ende (rückwärts)
    IF v_source = 'contract' AND v_usage IS DISTINCT FROM 'residential' THEN
        v_latest := immo_p2_latest_receipt(v_end, v_months);
    ELSIF r.period_kind_code = 'monthly_wd3' THEN
        v_latest := immo_p2_nth_workday(immo_p2_add_months(immo_p2_first_of(v_end), -(GREATEST(COALESCE(v_months, 3) - 1, 0))), v_cw, v_region, COALESCE(r.counts_saturday, true));
    ELSIF r.period_kind_code = 'quarterly_wd3' THEN
        v_latest := immo_p2_nth_workday(immo_p2_add_months(immo_p2_first_of(v_end), -5), v_cw, v_region, COALESCE(r.counts_saturday, true));
    ELSIF r.period_kind_code = 'half_year_wd3_year_end' THEN
        v_latest := immo_p2_nth_workday(immo_p2_add_months(immo_p2_first_of(v_end), -5), v_cw, v_region, COALESCE(r.counts_saturday, true));
    ELSIF r.period_kind_code = 'monthly_day15' THEN
        v_latest := make_date(extract(year FROM v_end)::integer, extract(month FROM v_end)::integer, COALESCE(r.cutoff_working_day, 15));
    ELSIF r.period_kind_code = 'event_window' THEN
        v_latest := LEAST(v_win_end, immo_p2_last_of(immo_p2_add_months(v_end, -COALESCE(v_months, 2))));
    END IF;

    RETURN jsonb_build_object(
        'contract_id', p_contract, 'side', p_side, 'kind', p_kind, 'receipt_on', p_receipt,
        'rule_id', r.id, 'rule_code', r.code, 'rule_name', r.name, 'legal_ref', r.legal_ref, 'source', v_source,
        'period_kind_code', r.period_kind_code, 'notice_months', v_months, 'term_code', v_term,
        'tenure_years', v_tenure, 'tenure_start', v_start, 'cutoff_on', v_cutoff,
        'earliest_end', v_earliest, 'end_date', v_end, 'latest_receipt_for_end', v_latest,
        'window_end', v_win_end, 'in_window', v_in_win, 'min_term_applied', v_min_applied,
        'reason_required', COALESCE(r.reason_required, false), 'form_code', r.form_code, 'hints', v_hints);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Kündigung anlegen und ändern
-- ---------------------------------------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_p2_term(p_termination integer) RETURNS terminations_immo LANGUAGE plpgsql STABLE AS $$
DECLARE v terminations_immo%ROWTYPE;
BEGIN
    SELECT * INTO v FROM terminations_immo WHERE id = p_termination;
    IF NOT FOUND THEN PERFORM immo_raise('termination_not_found', 'Kündigung nicht gefunden', jsonb_build_object('termination_id', p_termination)); END IF;
    RETURN v;
END
$$;

-- Kündigung anlegen oder ändern. Nutzlast: id (optional), contract_id, side_code, termination_kind_code, reason_code, reason_text, party_id,
-- contract_party_id, declared_on, dispatched_on, received_on, delivery_note, requested_end, form_code, status_code, warning_given_on,
-- arrears_amount, arrears_cured_on, objection_notice_given, objection_deadline, lease_option_id, cause_rent_increase_id, note
CREATE OR REPLACE FUNCTION immo_termination_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id    integer := immo_pj_int(p, 'id');
    t       terminations_immo%ROWTYPE;
    v_new   boolean := false;
    v_kind  text;
    v_side  text;
    v_n     jsonb;
    v_event date;
    v_status text;
BEGIN
    IF v_id IS NULL THEN
        v_new := true;
        IF immo_pj_int(p, 'contract_id') IS NULL THEN PERFORM immo_raise('param', 'Der Vertrag fehlt', jsonb_build_object('field', 'contract_id')); END IF;
        PERFORM immo_p2_contract(immo_pj_int(p, 'contract_id'));
        IF immo_pj_text(p, 'side_code') IS NULL THEN PERFORM immo_raise('param', 'Die Seite der Kündigung fehlt', jsonb_build_object('field', 'side_code')); END IF;
        INSERT INTO terminations_immo (contract_id, side_code, termination_kind_code)
        VALUES (immo_pj_int(p, 'contract_id'), immo_pj_text(p, 'side_code'), COALESCE(immo_pj_text(p, 'termination_kind_code'), 'ordinary'))
        RETURNING id INTO v_id;
    END IF;
    t := immo_p2_term(v_id);
    IF t.status_code IN ('effective', 'void') THEN
        PERFORM immo_raise('locked', 'Eine wirksame oder ungültige Kündigung wird nicht mehr geändert', jsonb_build_object('termination_id', v_id, 'status_code', t.status_code));
    END IF;
    v_status := COALESCE(immo_pj_text(p, 'status_code'), t.status_code);
    IF v_status = 'effective' THEN
        PERFORM immo_raise('param', 'Wirksam wird eine Kündigung nur über das Anwenden', jsonb_build_object('field', 'status_code'));
    END IF;
    UPDATE terminations_immo SET
        termination_kind_code = COALESCE(immo_pj_text(p, 'termination_kind_code'), termination_kind_code),
        side_code             = COALESCE(immo_pj_text(p, 'side_code'), side_code),
        reason_code           = CASE WHEN jsonb_exists(p, 'reason_code') THEN immo_pj_text(p, 'reason_code') ELSE reason_code END,
        reason_text           = CASE WHEN jsonb_exists(p, 'reason_text') THEN immo_pj_text(p, 'reason_text') ELSE reason_text END,
        party_id              = CASE WHEN jsonb_exists(p, 'party_id') THEN immo_pj_int(p, 'party_id') ELSE party_id END,
        contract_party_id     = CASE WHEN jsonb_exists(p, 'contract_party_id') THEN immo_pj_int(p, 'contract_party_id') ELSE contract_party_id END,
        declared_on           = CASE WHEN jsonb_exists(p, 'declared_on') THEN immo_pj_date(p, 'declared_on') ELSE declared_on END,
        dispatched_on         = CASE WHEN jsonb_exists(p, 'dispatched_on') THEN immo_pj_date(p, 'dispatched_on') ELSE dispatched_on END,
        received_on           = CASE WHEN jsonb_exists(p, 'received_on') THEN immo_pj_date(p, 'received_on') ELSE received_on END,
        delivery_note         = CASE WHEN jsonb_exists(p, 'delivery_note') THEN immo_pj_text(p, 'delivery_note') ELSE delivery_note END,
        requested_end         = CASE WHEN jsonb_exists(p, 'requested_end') THEN immo_pj_date(p, 'requested_end') ELSE requested_end END,
        form_code             = CASE WHEN jsonb_exists(p, 'form_code') THEN immo_pj_text(p, 'form_code') ELSE form_code END,
        warning_given_on      = CASE WHEN jsonb_exists(p, 'warning_given_on') THEN immo_pj_date(p, 'warning_given_on') ELSE warning_given_on END,
        arrears_amount        = CASE WHEN jsonb_exists(p, 'arrears_amount') THEN immo_p2_pj_num(p, 'arrears_amount') ELSE arrears_amount END,
        arrears_cured_on      = CASE WHEN jsonb_exists(p, 'arrears_cured_on') THEN immo_pj_date(p, 'arrears_cured_on') ELSE arrears_cured_on END,
        objection_notice_given = CASE WHEN jsonb_exists(p, 'objection_notice_given') THEN immo_pj_bool(p, 'objection_notice_given') ELSE objection_notice_given END,
        objection_deadline    = CASE WHEN jsonb_exists(p, 'objection_deadline') THEN immo_pj_date(p, 'objection_deadline') ELSE objection_deadline END,
        lease_option_id       = CASE WHEN jsonb_exists(p, 'lease_option_id') THEN immo_pj_int(p, 'lease_option_id') ELSE lease_option_id END,
        cause_rent_increase_id = CASE WHEN jsonb_exists(p, 'cause_rent_increase_id') THEN immo_pj_int(p, 'cause_rent_increase_id') ELSE cause_rent_increase_id END,
        cause_modernization_id = CASE WHEN jsonb_exists(p, 'cause_modernization_id') THEN immo_pj_int(p, 'cause_modernization_id') ELSE cause_modernization_id END,
        note                  = CASE WHEN jsonb_exists(p, 'note') THEN immo_pj_text(p, 'note') ELSE note END,
        extra                 = CASE WHEN jsonb_exists(p, 'party_ids') THEN COALESCE(extra, '{}'::jsonb) || jsonb_build_object('party_ids', p -> 'party_ids') ELSE extra END,
        status_code           = v_status
     WHERE id = v_id;
    t := immo_p2_term(v_id);

    -- Termin rechnen, sobald ein Zugang (oder die Erklärung) feststeht
    IF COALESCE(t.received_on, t.declared_on) IS NOT NULL AND t.termination_kind_code IN ('ordinary', 'extraordinary_notice') THEN
        v_kind := t.termination_kind_code; v_side := t.side_code;
        v_event := CASE WHEN t.cause_rent_increase_id IS NOT NULL THEN (SELECT COALESCE(received_on, dispatched_on) FROM rent_increases_immo WHERE id = t.cause_rent_increase_id) END;
        v_n := immo_notice_date(t.contract_id, v_side, COALESCE(t.received_on, t.declared_on), v_kind, t.requested_end,
                                CASE WHEN t.reason_code = 'special_rent_increase' THEN 'special_561'
                                     WHEN t.reason_code = 'special_modernization' THEN 'special_555e'
                                     WHEN t.reason_code = 'landlord_small_house' THEN 'res_lessor_573a' END, v_event);
        UPDATE terminations_immo SET notice_rule_id = (v_n ->> 'rule_id')::integer, notice_months = (v_n ->> 'notice_months')::integer,
               tenure_years = immo_p2_pj_num(v_n, 'tenure_years'), latest_receipt_for_end = (v_n ->> 'latest_receipt_for_end')::date,
               earliest_end = (v_n ->> 'earliest_end')::date, end_date = (v_n ->> 'end_date')::date,
               form_code = COALESCE(form_code, v_n ->> 'form_code'), calculation = v_n
         WHERE id = v_id;
    END IF;
    RETURN immo_ok(jsonb_build_object('termination_id', v_id, 'created', v_new, 'termination', (SELECT to_jsonb(x) FROM terminations_immo x WHERE x.id = v_id)));
END
$$;

-- Prüfung einer Kündigung (Regeln NOTICE-*)
CREATE OR REPLACE FUNCTION immo_termination_check(p_termination integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE t terminations_immo%ROWTYPE := immo_p2_term(p_termination); v_run jsonb;
BEGIN
    v_run := immo_compliance_run('termination', p_termination, 'manual', NULL);
    RETURN immo_ok(jsonb_build_object('termination_id', p_termination, 'can_apply', (v_run ->> 'can_finalize')::boolean, 'counts', v_run -> 'counts', 'findings', v_run -> 'findings'));
END
$$;

-- Kündigung anwenden: Vertragsende setzen, Positionen, Beteiligte und Gegenstände zum Endtag beenden, Fristen anlegen, Ereignis melden
CREATE OR REPLACE FUNCTION immo_termination_apply(p_termination integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    t       terminations_immo%ROWTYPE;
    c       contracts_immo%ROWTYPE;
    v_gate  jsonb;
    v_months integer;
    v_owner integer;
    v_dep   date;
BEGIN
    PERFORM 1 FROM terminations_immo WHERE id = p_termination FOR UPDATE;   -- gleichzeitiges Anwenden verhindern
    t := immo_p2_term(p_termination);
    IF t.status_code = 'effective' THEN PERFORM immo_raise('already_applied', 'Die Kündigung ist bereits angewendet', jsonb_build_object('termination_id', p_termination)); END IF;
    IF t.status_code IN ('draft', 'withdrawn', 'void') THEN
        PERFORM immo_raise('termination_status', 'Eine Kündigung ohne Versand oder Zugang kann nicht angewendet werden', jsonb_build_object('status_code', t.status_code));
    END IF;
    IF t.end_date IS NULL THEN PERFORM immo_raise('no_end_date', 'Das Vertragsende steht nicht fest', jsonb_build_object('termination_id', p_termination)); END IF;
    c := immo_p2_contract(t.contract_id);
    v_gate := immo_compliance_gate('termination', p_termination);
    IF NOT (v_gate ->> 'can_finalize')::boolean THEN
        PERFORM immo_raise('compliance_blocked', 'Die Kündigung kann noch nicht übernommen werden: Die Rechtsprüfung hat Punkte gefunden, die zuerst behoben werden müssen', jsonb_build_object('blocking', v_gate -> 'blocking'));
    END IF;
    PERFORM set_config('oserp.allow_locked_write', 'on', true);
    UPDATE contracts_immo SET valid_to = t.end_date, status_code = CASE WHEN t.end_date < CURRENT_DATE THEN 'ended' ELSE 'terminated' END WHERE id = t.contract_id;
    UPDATE contract_items_immo SET valid_to = t.end_date WHERE contract_id = t.contract_id AND (valid_to IS NULL OR valid_to > t.end_date) AND valid_from <= t.end_date;
    DELETE FROM contract_items_immo WHERE contract_id = t.contract_id AND valid_from > t.end_date AND COALESCE(is_planned, false);
    UPDATE contract_parties_immo SET valid_to = t.end_date WHERE contract_id = t.contract_id AND (valid_to IS NULL OR valid_to > t.end_date);
    UPDATE contract_objects_immo SET valid_to = t.end_date WHERE contract_id = t.contract_id AND (valid_to IS NULL OR valid_to > t.end_date);
    UPDATE lease_terms_immo SET valid_to = t.end_date WHERE contract_id = t.contract_id AND (valid_to IS NULL OR valid_to > t.end_date);
    PERFORM set_config('oserp.allow_locked_write', 'off', true);
    -- offene Mieterhöhungen und Stufen nach dem Ende entfallen
    UPDATE rent_increases_immo SET status_code = 'withdrawn', withdrawn_on = CURRENT_DATE, withdrawal_reason = 'Vertrag beendet'
     WHERE contract_id = t.contract_id AND status_code IN ('draft', 'calculated', 'approved') ;
    UPDATE terminations_immo SET status_code = 'effective', applied_at = now(), applied_by = immo_current_employee(),
           moved_out_on = COALESCE(moved_out_on, t.end_date) WHERE id = p_termination;
    -- Fristen: Vertragsende und Kautionsabrechnung
    v_owner := c.owner_id;
    v_months := COALESCE(immo_setting('deposit_return_months')::integer, 6);
    v_dep := immo_p2_add_months(t.end_date, v_months);
    UPDATE terminations_immo SET deposit_return_due_on = v_dep WHERE id = p_termination;
    DELETE FROM deadlines_immo WHERE entity_type = 'contract' AND entity_id = t.contract_id AND status_code = 'open' AND deadline_type_code IN ('contract_end', 'deposit_return') AND source_code = 'calculation';
    INSERT INTO deadlines_immo (entity_type, entity_id, owner_id, deadline_type_code, title, due_on, status_code, priority_code, legal_basis, is_legal_deadline, source_code)
    VALUES ('contract', t.contract_id, v_owner, 'contract_end', 'Vertragsende', t.end_date, 'open', 'normal', t.calculation ->> 'legal_ref', false, 'calculation');
    IF EXISTS (SELECT 1 FROM deposits_immo d WHERE d.contract_id = t.contract_id AND d.status_code NOT IN ('none_required', 'closed', 'returned')) THEN
        INSERT INTO deadlines_immo (entity_type, entity_id, owner_id, deadline_type_code, title, due_on, status_code, priority_code, is_legal_deadline, source_code)
        VALUES ('contract', t.contract_id, v_owner, 'deposit_return', 'Kaution abrechnen', v_dep, 'open', 'normal', false, 'calculation');
    END IF;
    PERFORM immo_process_signal('termination.applied', 'contract', t.contract_id, jsonb_build_object('termination_id', p_termination, 'end_date', t.end_date));
    RETURN immo_ok(jsonb_build_object('termination_id', p_termination, 'contract_id', t.contract_id, 'end_date', t.end_date, 'deposit_return_due_on', v_dep));
END
$$;

-- Kündigung zurücknehmen (vor Wirksamkeit)
CREATE OR REPLACE FUNCTION immo_termination_withdraw(p_termination integer, p_reason text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE t terminations_immo%ROWTYPE := immo_p2_term(p_termination);
BEGIN
    IF t.status_code IN ('effective', 'void') THEN PERFORM immo_raise('locked', 'Eine wirksame Kündigung kann nicht zurückgenommen werden', jsonb_build_object('status_code', t.status_code)); END IF;
    UPDATE terminations_immo SET status_code = 'withdrawn', note = COALESCE(NULLIF(btrim(p_reason), ''), note) WHERE id = p_termination;
    RETURN immo_ok(jsonb_build_object('termination_id', p_termination, 'status_code', 'withdrawn'));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Kaution (§ 551 BGB)
-- ---------------------------------------------------------------------------------------------------------------------

-- Wirkung einer Buchung auf den Kautionsbestand (Vorzeichen aus der Buchungsart, Korrektur hebt die Wirkung der Originalbuchung auf)
CREATE OR REPLACE FUNCTION immo_p2_deposit_effect(p_tx bigint) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN x.transaction_kind_code = 'correction'
                THEN -COALESCE((SELECT o.amount * k2.sign FROM deposit_transactions_immo o JOIN deposit_transaction_kinds_immo k2 ON k2.code = o.transaction_kind_code WHERE o.id = x.reverses_id), 0)
                ELSE x.amount * k.sign END
      FROM deposit_transactions_immo x JOIN deposit_transaction_kinds_immo k ON k.code = x.transaction_kind_code
     WHERE x.id = p_tx
$$;

-- Stand der Kaution zum Tag: vereinbart, gezahlt, Zinsen, zurückgezahlt, verrechnet, Bestand, Ratenplan, gesetzliche Grenze
CREATE OR REPLACE FUNCTION immo_deposit_status(p_deposit integer, p_as_of date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    d       deposits_immo%ROWTYPE;
    c       contracts_immo%ROWTYPE;
    v_paid  numeric; v_int numeric; v_ret numeric; v_off numeric; v_bal numeric; v_due numeric;
    v_end   date; v_lim date; v_months integer;
BEGIN
    SELECT * INTO d FROM deposits_immo WHERE id = p_deposit;
    IF NOT FOUND THEN PERFORM immo_raise('deposit_not_found', 'Kaution nicht gefunden', jsonb_build_object('deposit_id', p_deposit)); END IF;
    c := immo_p2_contract(d.contract_id);
    PERFORM immo_p2_chk_date(p_as_of, 'as_of');
    SELECT COALESCE(sum(immo_p2_deposit_effect(x.id)) FILTER (WHERE x.transaction_kind_code = 'payment_in' OR (x.transaction_kind_code = 'correction' AND o.transaction_kind_code = 'payment_in')), 0),
           COALESCE(sum(immo_p2_deposit_effect(x.id)) FILTER (WHERE x.transaction_kind_code = 'interest_credit' OR (x.transaction_kind_code = 'correction' AND o.transaction_kind_code = 'interest_credit')), 0),
           COALESCE(-sum(immo_p2_deposit_effect(x.id)) FILTER (WHERE x.transaction_kind_code = 'return_out' OR (x.transaction_kind_code = 'correction' AND o.transaction_kind_code = 'return_out')), 0),
           COALESCE(-sum(immo_p2_deposit_effect(x.id)) FILTER (WHERE x.transaction_kind_code IN ('offset_claim', 'guarantee_drawn') OR (x.transaction_kind_code = 'correction' AND o.transaction_kind_code IN ('offset_claim', 'guarantee_drawn'))), 0),
           COALESCE(sum(immo_p2_deposit_effect(x.id)), 0)
      INTO v_paid, v_int, v_ret, v_off, v_bal
      FROM deposit_transactions_immo x LEFT JOIN deposit_transactions_immo o ON o.id = x.reverses_id
     WHERE x.deposit_id = p_deposit AND x.booked_on <= p_as_of;
    SELECT COALESCE(sum(i.amount), 0) INTO v_due FROM deposit_installments_immo i WHERE i.deposit_id = p_deposit AND i.due_on <= p_as_of;
    v_end := c.valid_to;
    v_months := immo_p4_preq('immo.548.limitation_months', p_as_of, NULL, immo_p2_region_of_contract(d.contract_id))::integer;
    v_lim := CASE WHEN v_end IS NOT NULL THEN immo_p2_add_months(v_end, v_months) END;
    RETURN immo_ok(jsonb_build_object(
        'deposit_id', p_deposit, 'contract_id', d.contract_id, 'deposit_kind_code', d.deposit_kind_code, 'status_code', d.status_code, 'as_of', p_as_of,
        'amount_agreed', d.amount_agreed, 'legal_max_amount', d.legal_max_amount, 'over_legal_max', d.legal_max_amount IS NOT NULL AND d.amount_agreed > d.legal_max_amount,
        'paid', v_paid, 'interest', v_int, 'returned', v_ret, 'offset', v_off, 'balance', v_bal,
        'due_by_plan', v_due, 'overdue_amount', GREATEST(v_due - v_paid, 0), 'open_to_pay', GREATEST(d.amount_agreed - v_paid, 0),
        'installments', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', i.id, 'installment_no', i.installment_no, 'due_on', i.due_on, 'amount', i.amount) ORDER BY i.installment_no)
                                    FROM deposit_installments_immo i WHERE i.deposit_id = p_deposit), '[]'::jsonb),
        'limitation_ends_on', v_lim));
END
$$;

-- Kaution anlegen oder ändern; Höchstgrenze aus Grundmiete und Rechtsparameter (drei Monatsmieten ohne Nebenkosten)
CREATE OR REPLACE FUNCTION immo_deposit_upsert(p_contract integer, p jsonb) RETURNS integer LANGUAGE plpgsql AS $$
DECLARE
    v_id    integer := immo_pj_int(p, 'id');
    c       contracts_immo%ROWTYPE := immo_p2_contract(p_contract);
    v_start date := COALESCE(immo_pj_date(p, 'valid_from'), c.valid_from);
    v_base  numeric;
    v_max   numeric;
    v_mm    numeric;
    v_region text := immo_p2_region_of_contract(p_contract, v_start);
    v_amt   numeric;
BEGIN
    v_amt := COALESCE(immo_p2_pj_num(p, 'amount_agreed'), 0);
    IF v_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM deposits_immo WHERE id = v_id AND contract_id = p_contract) THEN
        PERFORM immo_raise('param', 'Die Kaution gehört nicht zu diesem Vertrag', jsonb_build_object('deposit_id', v_id, 'contract_id', p_contract));
    END IF;
    SELECT immo_p2_net_rent_on(p_contract, v_start) INTO v_base;
    v_mm := (immo_legal_param('immo.551.max_months', v_region, v_start) ->> 'value_numeric')::numeric;
    v_max := CASE WHEN v_base IS NOT NULL AND v_mm IS NOT NULL THEN round(v_base * v_mm, 2) END;
    IF v_id IS NULL THEN
        INSERT INTO deposits_immo (contract_id, deposit_kind_code, amount_agreed, valid_from, agreed_on)
        VALUES (p_contract, COALESCE(immo_pj_text(p, 'deposit_kind_code'), 'cash'), v_amt, v_start, immo_pj_date(p, 'agreed_on')) RETURNING id INTO v_id;
    END IF;
    UPDATE deposits_immo SET
        deposit_kind_code  = COALESCE(immo_pj_text(p, 'deposit_kind_code'), deposit_kind_code),
        amount_agreed      = CASE WHEN jsonb_exists(p, 'amount_agreed') THEN v_amt ELSE amount_agreed END,
        basis_months       = CASE WHEN jsonb_exists(p, 'basis_months') THEN immo_p2_pj_num(p, 'basis_months') ELSE basis_months END,
        basis_rent_amount  = v_base,
        legal_max_amount   = v_max,
        installments_count = COALESCE(immo_pj_int(p, 'installments_count'), installments_count),
        is_interest_bearing = CASE WHEN jsonb_exists(p, 'is_interest_bearing') THEN immo_pj_bool(p, 'is_interest_bearing') ELSE is_interest_bearing END,
        interest_rate_pct  = CASE WHEN jsonb_exists(p, 'interest_rate_pct') THEN immo_p2_pj_num(p, 'interest_rate_pct') ELSE interest_rate_pct END,
        deposit_account_id = CASE WHEN jsonb_exists(p, 'deposit_account_id') THEN immo_pj_int(p, 'deposit_account_id') ELSE deposit_account_id END,
        account_note       = CASE WHEN jsonb_exists(p, 'account_note') THEN immo_pj_text(p, 'account_note') ELSE account_note END,
        guarantor_party_id = CASE WHEN jsonb_exists(p, 'guarantor_party_id') THEN immo_pj_int(p, 'guarantor_party_id') ELSE guarantor_party_id END,
        guarantee_ref      = CASE WHEN jsonb_exists(p, 'guarantee_ref') THEN immo_pj_text(p, 'guarantee_ref') ELSE guarantee_ref END,
        guarantee_valid_until = CASE WHEN jsonb_exists(p, 'guarantee_valid_until') THEN immo_pj_date(p, 'guarantee_valid_until') ELSE guarantee_valid_until END,
        agreed_on          = CASE WHEN jsonb_exists(p, 'agreed_on') THEN immo_pj_date(p, 'agreed_on') ELSE agreed_on END,
        valid_from         = v_start,
        note               = CASE WHEN jsonb_exists(p, 'note') THEN immo_pj_text(p, 'note') ELSE note END
     WHERE id = v_id;
    -- Ratenplan: gleiche Raten, die erste mit Beginn des Mietverhältnisses (§ 551 Abs. 2 BGB), danach monatlich; nur solange nichts gezahlt ist
    IF NOT EXISTS (SELECT 1 FROM deposit_transactions_immo WHERE deposit_id = v_id) THEN
        DELETE FROM deposit_installments_immo WHERE deposit_id = v_id;
        INSERT INTO deposit_installments_immo (deposit_id, installment_no, due_on, amount)
        SELECT v_id, n, immo_p2_add_months(v_start, n - 1),
               CASE WHEN n < cnt THEN round(v_amt / cnt, 2) ELSE v_amt - round(v_amt / cnt, 2) * (cnt - 1) END
          FROM (SELECT d.installments_count AS cnt FROM deposits_immo d WHERE d.id = v_id) q, generate_series(1, GREATEST((SELECT installments_count FROM deposits_immo WHERE id = v_id), 1)) n
         WHERE v_amt > 0;
    END IF;
    UPDATE deposits_immo SET status_code = CASE WHEN deposit_kind_code = 'none' OR amount_agreed = 0 THEN 'none_required' ELSE status_code END WHERE id = v_id;
    RETURN v_id;
END
$$;

-- Schutz: Buchungen sind unveränderlich, Korrekturen nur über eine Gegenbuchung (reverses_id)
CREATE OR REPLACE FUNCTION immo_guard_deposit_transaction() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF current_setting('oserp.allow_locked_write', true) = 'on' THEN RETURN COALESCE(NEW, OLD); END IF;
    IF TG_OP = 'DELETE' THEN
        PERFORM immo_raise('deposit_transaction_immutable', 'Bewegungen auf der Kaution lassen sich nicht löschen; bitte die Korrektur als neue Bewegung erfassen', jsonb_build_object('transaction_id', OLD.id));
    END IF;
    IF (to_jsonb(NEW) - 'note' - 'document_id' - 'extra' - 'updated_at' - 'updated_by') IS DISTINCT FROM (to_jsonb(OLD) - 'note' - 'document_id' - 'extra' - 'updated_at' - 'updated_by') THEN
        PERFORM immo_raise('deposit_transaction_immutable', 'Bewegungen auf der Kaution lassen sich nicht nachträglich ändern; bitte die Korrektur als neue Bewegung erfassen', jsonb_build_object('transaction_id', OLD.id));
    END IF;
    RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS trg_deposit_transactions_immo_guard ON deposit_transactions_immo;
CREATE TRIGGER trg_deposit_transactions_immo_guard BEFORE UPDATE OR DELETE ON deposit_transactions_immo FOR EACH ROW EXECUTE FUNCTION immo_guard_deposit_transaction();

-- Status der Kaution nach einer Buchung nachziehen
CREATE OR REPLACE FUNCTION immo_p2_deposit_refresh(p_deposit integer) RETURNS void LANGUAGE plpgsql AS $$
DECLARE d deposits_immo%ROWTYPE; s jsonb; v_new text;
BEGIN
    SELECT * INTO d FROM deposits_immo WHERE id = p_deposit;
    IF d.status_code = 'none_required' THEN RETURN; END IF;
    s := immo_deposit_status(p_deposit, CURRENT_DATE + 36500);
    IF immo_p2_pj_num(s, 'returned') + immo_p2_pj_num(s, 'offset') > 0 AND immo_p2_pj_num(s, 'balance') <= 0 THEN
        v_new := CASE WHEN immo_p2_pj_num(s, 'returned') > 0 AND immo_p2_pj_num(s, 'offset') = 0 THEN 'returned' ELSE 'closed' END;
    ELSIF immo_p2_pj_num(s, 'returned') + immo_p2_pj_num(s, 'offset') > 0 THEN v_new := 'partially_returned';
    ELSIF immo_p2_pj_num(s, 'paid') >= d.amount_agreed AND d.amount_agreed > 0 THEN v_new := CASE WHEN d.status_code = 'return_due' THEN 'return_due' ELSE 'paid' END;
    ELSIF immo_p2_pj_num(s, 'paid') > 0 THEN v_new := 'partially_paid';
    ELSE v_new := CASE WHEN d.status_code = 'return_due' THEN 'return_due' ELSE 'agreed' END;
    END IF;
    UPDATE deposits_immo SET status_code = v_new,
           received_in_full_on = CASE WHEN immo_p2_pj_num(s, 'paid') >= amount_agreed AND amount_agreed > 0 THEN COALESCE(received_in_full_on, CURRENT_DATE) ELSE NULL END
     WHERE id = p_deposit;
END
$$;

-- Kautionsbuchung. Nutzlast: deposit_id, transaction_kind_code, booked_on, amount, installment_id, reverses_id, reason, interest_from, interest_to, interest_rate_pct, party_id, note
CREATE OR REPLACE FUNCTION immo_deposit_book(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    d       deposits_immo%ROWTYPE;
    v_kind  text := immo_pj_text(p, 'transaction_kind_code');
    v_amt   numeric := immo_p2_pj_num(p, 'amount');
    v_on    date := COALESCE(immo_pj_date(p, 'booked_on'), CURRENT_DATE);
    v_rev   bigint := immo_pj_bigint(p, 'reverses_id');
    v_id    bigint;
    v_bal   numeric;
    o       deposit_transactions_immo%ROWTYPE;
BEGIN
    SELECT * INTO d FROM deposits_immo WHERE id = immo_pj_int(p, 'deposit_id');
    IF NOT FOUND THEN PERFORM immo_raise('deposit_not_found', 'Kaution nicht gefunden', jsonb_build_object('deposit_id', immo_pj_int(p, 'deposit_id'))); END IF;
    IF v_kind IS NULL OR NOT EXISTS (SELECT 1 FROM deposit_transaction_kinds_immo k WHERE k.code = v_kind AND k.active) THEN
        PERFORM immo_raise('param', 'Buchungsart unbekannt', jsonb_build_object('field', 'transaction_kind_code', 'value', v_kind));
    END IF;
    IF v_kind = 'correction' THEN
        IF v_rev IS NULL THEN PERFORM immo_raise('param', 'Eine Korrektur braucht die ursprüngliche Buchung (reverses_id)', jsonb_build_object('field', 'reverses_id')); END IF;
        SELECT * INTO o FROM deposit_transactions_immo WHERE id = v_rev AND deposit_id = d.id;
        IF NOT FOUND THEN PERFORM immo_raise('param', 'Die zu korrigierende Buchung gehört nicht zu dieser Kaution', jsonb_build_object('reverses_id', v_rev)); END IF;
        IF o.transaction_kind_code = 'correction' OR EXISTS (SELECT 1 FROM deposit_transactions_immo x WHERE x.reverses_id = v_rev) THEN
            PERFORM immo_raise('param', 'Die Buchung ist selbst eine Korrektur oder bereits korrigiert', jsonb_build_object('reverses_id', v_rev));
        END IF;
        v_amt := o.amount;
        IF immo_pj_text(p, 'reason') IS NULL THEN PERFORM immo_raise('param', 'Eine Korrektur braucht eine Begründung', jsonb_build_object('field', 'reason')); END IF;
    ELSE
        IF v_amt IS NULL OR v_amt <= 0 THEN PERFORM immo_raise('param', 'Der Betrag muss größer als null sein', jsonb_build_object('field', 'amount')); END IF;
        IF v_rev IS NOT NULL THEN PERFORM immo_raise('param', 'Nur eine Korrektur verweist auf eine Buchung', jsonb_build_object('field', 'reverses_id')); END IF;
    END IF;
    IF v_kind IN ('return_out', 'offset_claim', 'guarantee_drawn') THEN
        v_bal := (immo_deposit_status(d.id, v_on) ->> 'balance')::numeric;
        IF v_kind <> 'guarantee_drawn' AND v_amt > v_bal THEN
            PERFORM immo_raise('deposit_overdraw', 'Mehr als der Kautionsbestand kann nicht zurückgezahlt oder verrechnet werden', jsonb_build_object('balance', v_bal, 'amount', v_amt));
        END IF;
    END IF;
    INSERT INTO deposit_transactions_immo (deposit_id, transaction_kind_code, booked_on, value_on, amount, installment_id, party_id, interest_from, interest_to, interest_rate_pct,
                                           tax_withheld, reverses_id, reason, document_id, note)
    VALUES (d.id, v_kind, v_on, immo_pj_date(p, 'value_on'), v_amt, immo_pj_int(p, 'installment_id'), immo_pj_int(p, 'party_id'), immo_pj_date(p, 'interest_from'),
            immo_pj_date(p, 'interest_to'), immo_p2_pj_num(p, 'interest_rate_pct'), immo_p2_pj_num(p, 'tax_withheld'), v_rev, immo_pj_text(p, 'reason'), immo_pj_int(p, 'document_id'), immo_pj_text(p, 'note'))
    RETURNING id INTO v_id;
    PERFORM immo_p2_deposit_refresh(d.id);
    PERFORM immo_process_signal('deposit.booked', 'contract', d.contract_id, jsonb_build_object('deposit_id', d.id, 'transaction_id', v_id, 'kind', v_kind));
    RETURN immo_ok(jsonb_build_object('transaction_id', v_id, 'status', immo_deposit_status(d.id, CURRENT_DATE + 36500)));
END
$$;

-- Zinsen der Kaution: einfache Verzinsung des Bestands je Zeitraum nach dem vereinbarten Satz; p_book legt die Gutschrift an (§ 551 Abs. 3 BGB: Zinsen stehen dem Mieter zu und erhöhen die Sicherheit)
CREATE OR REPLACE FUNCTION immo_deposit_interest(p_deposit integer, p_to date, p_book boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    d       deposits_immo%ROWTYPE;
    v_from  date;
    v_rate  numeric;
    v_sum   numeric := 0;
    v_seg   record;
    v_bal   numeric := 0;
    v_prev  date;
    v_days  integer;
    v_id    bigint;
BEGIN
    SELECT * INTO d FROM deposits_immo WHERE id = p_deposit;
    IF NOT FOUND THEN PERFORM immo_raise('deposit_not_found', 'Kaution nicht gefunden', jsonb_build_object('deposit_id', p_deposit)); END IF;
    PERFORM immo_p2_chk_date(p_to, 'to');
    v_rate := d.interest_rate_pct;
    IF NOT COALESCE(d.is_interest_bearing, true) OR v_rate IS NULL THEN
        RETURN immo_ok(jsonb_build_object('deposit_id', p_deposit, 'interest', 0, 'note', 'Kein Zinssatz vereinbart oder Kaution unverzinst'));
    END IF;
    v_from := COALESCE((SELECT max(interest_to) + 1 FROM deposit_transactions_immo WHERE deposit_id = p_deposit AND transaction_kind_code = 'interest_credit' AND NOT EXISTS (SELECT 1 FROM deposit_transactions_immo r WHERE r.reverses_id = deposit_transactions_immo.id)),
                       (SELECT min(booked_on) FROM deposit_transactions_immo WHERE deposit_id = p_deposit AND transaction_kind_code = 'payment_in'));
    IF v_from IS NULL OR v_from > p_to THEN RETURN immo_ok(jsonb_build_object('deposit_id', p_deposit, 'interest', 0, 'from', v_from, 'to', p_to)); END IF;
    -- Bestand zum Beginn, dann Abschnitte je Buchungstag
    v_bal := (immo_deposit_status(p_deposit, v_from - 1) ->> 'balance')::numeric;
    v_prev := v_from;
    FOR v_seg IN SELECT x.booked_on, sum(immo_p2_deposit_effect(x.id)) AS eff FROM deposit_transactions_immo x
                  WHERE x.deposit_id = p_deposit AND x.booked_on BETWEEN v_from AND p_to AND x.transaction_kind_code <> 'interest_credit'
                  GROUP BY x.booked_on ORDER BY x.booked_on LOOP
        v_days := v_seg.booked_on - v_prev;
        v_sum := v_sum + v_bal * v_rate / 100 * v_days / 365;
        v_bal := v_bal + v_seg.eff; v_prev := v_seg.booked_on;
    END LOOP;
    v_sum := v_sum + v_bal * v_rate / 100 * (p_to + 1 - v_prev) / 365;
    v_sum := round(GREATEST(v_sum, 0), 2);
    IF p_book AND v_sum > 0 THEN
        INSERT INTO deposit_transactions_immo (deposit_id, transaction_kind_code, booked_on, amount, interest_from, interest_to, interest_rate_pct)
        VALUES (p_deposit, 'interest_credit', p_to, v_sum, v_from, p_to, v_rate) RETURNING id INTO v_id;
        PERFORM immo_p2_deposit_refresh(p_deposit);
    END IF;
    RETURN immo_ok(jsonb_build_object('deposit_id', p_deposit, 'interest', v_sum, 'from', v_from, 'to', p_to, 'rate_pct', v_rate, 'booked_transaction_id', v_id));
END
$$;

-- Schlussabrechnung der Kaution: Forderungen werden verrechnet (nur bis zum Bestand), der Rest geht zurück; p_book legt die Buchungen an.
-- p_claims: [{"label": "...", "amount": 120.00}]
CREATE OR REPLACE FUNCTION immo_deposit_final_statement(p_deposit integer, p_as_of date, p_claims jsonb DEFAULT '[]'::jsonb, p_book boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    d       deposits_immo%ROWTYPE;
    v_int   jsonb;
    v_bal   numeric;
    v_claim numeric;
    v_off   numeric;
    v_ret   numeric;
    v_open  numeric;
    c       contracts_immo%ROWTYPE;
BEGIN
    SELECT * INTO d FROM deposits_immo WHERE id = p_deposit;
    IF NOT FOUND THEN PERFORM immo_raise('deposit_not_found', 'Kaution nicht gefunden', jsonb_build_object('deposit_id', p_deposit)); END IF;
    c := immo_p2_contract(d.contract_id);
    PERFORM immo_p2_chk_date(p_as_of, 'as_of');
    v_int := immo_deposit_interest(p_deposit, p_as_of, p_book);
    v_bal := (immo_deposit_status(p_deposit, p_as_of) ->> 'balance')::numeric;
    IF NOT p_book THEN v_bal := v_bal + COALESCE(immo_p2_pj_num(v_int, 'interest'), 0); END IF;
    SELECT COALESCE(sum(immo_p2_pj_num(x, 'amount')), 0) INTO v_claim FROM jsonb_array_elements(COALESCE(p_claims, '[]'::jsonb)) x;
    v_off := LEAST(v_claim, GREATEST(v_bal, 0));
    v_ret := GREATEST(v_bal - v_off, 0);
    v_open := v_claim - v_off;
    IF p_book THEN
        IF v_off > 0 THEN
            INSERT INTO deposit_transactions_immo (deposit_id, transaction_kind_code, booked_on, amount, reason) VALUES (p_deposit, 'offset_claim', p_as_of, v_off, 'Schlussabrechnung');
        END IF;
        IF v_ret > 0 THEN
            INSERT INTO deposit_transactions_immo (deposit_id, transaction_kind_code, booked_on, amount, reason) VALUES (p_deposit, 'return_out', p_as_of, v_ret, 'Schlussabrechnung');
        END IF;
        UPDATE deposits_immo SET final_statement_on = p_as_of WHERE id = p_deposit;
        PERFORM immo_p2_deposit_refresh(p_deposit);
        PERFORM immo_process_signal('deposit.final_statement', 'contract', d.contract_id, jsonb_build_object('deposit_id', p_deposit, 'returned', v_ret, 'offset', v_off));
    END IF;
    RETURN immo_ok(jsonb_build_object('deposit_id', p_deposit, 'as_of', p_as_of, 'balance_incl_interest', v_bal, 'claims_total', v_claim, 'offset', v_off, 'return_amount', v_ret,
                   'claims_open_after', v_open, 'interest', v_int -> 'interest', 'booked', p_book,
                   'limitation_ends_on', CASE WHEN c.valid_to IS NOT NULL THEN immo_p2_add_months(c.valid_to, immo_p4_preq('immo.548.limitation_months', p_as_of, NULL, immo_p2_region_of_contract(d.contract_id))::integer) END));
END
$$;

-- API-Hülle: Stand der Kaution {deposit_id | contract_id, as_of}
CREATE OR REPLACE FUNCTION immo_api_get_deposit_status(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_dep integer := immo_pj_int(p, 'deposit_id');
BEGIN
    IF v_dep IS NULL AND immo_pj_int(p, 'contract_id') IS NOT NULL THEN
        SELECT id INTO v_dep FROM deposits_immo WHERE contract_id = immo_pj_int(p, 'contract_id') ORDER BY valid_from DESC, id DESC LIMIT 1;
    END IF;
    IF v_dep IS NULL THEN PERFORM immo_raise('deposit_not_found', 'Keine Kaution vorhanden', NULL); END IF;
    PERFORM immo_api_check_entity('contract.read', 'contract', (SELECT contract_id FROM deposits_immo WHERE id = v_dep));
    RETURN immo_deposit_status(v_dep, COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE));
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

COMMENT ON FUNCTION immo_p2_nth_workday(date, integer, text, boolean) IS 'Immo Kündigung: n-ter Werktag ab dem Monatsersten (Samstag zählt oder nicht, Feiertage des Gebiets)';
COMMENT ON FUNCTION immo_p2_grid_next(date, text, integer, integer) IS 'Immo Kündigung: erster Termin des Kündigungsrasters (Monats-, Quartals-, Halbjahres-, Jahresende, fester Tag) am oder nach dem Tag';
COMMENT ON FUNCTION immo_p2_latest_receipt(date, integer) IS 'Immo Kündigung: spätester Zugang für ein Vertragsende bei einer Frist in Monaten (rückwärts gerechnet)';
COMMENT ON FUNCTION immo_notice_date(integer, text, date, text, date, text, date) IS 'Immo Kündigung: frühestes Vertragsende, spätester Zugang für ein gewünschtes Ende, Regelwahl (Wohnraum, Geschäftsraum, Pacht, Sonderkündigung), Karenztag und Samstagsregel nach Regeldatensatz, vertragliche Fristen, Mindestlaufzeit';
COMMENT ON FUNCTION immo_p2_term(integer) IS 'Immo Kündigung: liest die Kündigung oder wirft termination_not_found';
COMMENT ON FUNCTION immo_termination_save(jsonb) IS 'Immo Kündigung: legt eine Kündigung an oder ändert sie und rechnet den Termin, sobald Zugang oder Erklärung feststehen';
COMMENT ON FUNCTION immo_termination_check(integer) IS 'Immo Kündigung: führt die Prüfregeln NOTICE-* aus und meldet, ob die Kündigung angewendet werden darf';
COMMENT ON FUNCTION immo_termination_apply(integer) IS 'Immo Kündigung: setzt das Vertragsende, beendet Positionen, Beteiligte und Gegenstände, legt Fristen an und meldet termination.applied; nur nach dem Tor der Rechtsprüfung';
COMMENT ON FUNCTION immo_termination_withdraw(integer, text) IS 'Immo Kündigung: nimmt eine noch nicht wirksame Kündigung zurück';
COMMENT ON FUNCTION immo_p2_deposit_effect(bigint) IS 'Immo Kaution: Wirkung einer Buchung auf den Bestand (Vorzeichen aus der Buchungsart, Korrektur hebt die Originalbuchung auf)';
COMMENT ON FUNCTION immo_deposit_status(integer, date) IS 'Immo Kaution: vereinbart, gezahlt, Zinsen, zurückgezahlt, verrechnet, Bestand, Ratenplan, gesetzliche Höchstgrenze und Verjährungsende (§ 548 BGB)';
COMMENT ON FUNCTION immo_deposit_upsert(integer, jsonb) IS 'Immo Kaution: legt die Kaution eines Vertrags an oder ändert sie, rechnet die Höchstgrenze aus Grundmiete und Rechtsparameter und erzeugt den Ratenplan';
COMMENT ON FUNCTION immo_guard_deposit_transaction() IS 'Trigger: Kautionsbuchungen sind unveränderlich und werden nicht gelöscht; Korrekturen nur über eine Gegenbuchung';
COMMENT ON FUNCTION immo_p2_deposit_refresh(integer) IS 'Immo Kaution: zieht den Status der Kaution nach einer Buchung nach';
COMMENT ON FUNCTION immo_deposit_book(jsonb) IS 'Immo Kaution: bucht Einzahlung, Zinsen, Umbuchung, Rückzahlung, Verrechnung oder Korrektur; Rückzahlung und Verrechnung nur bis zum Bestand';
COMMENT ON FUNCTION immo_deposit_interest(integer, date, boolean) IS 'Immo Kaution: einfache Verzinsung des Bestands je Zeitraum nach vereinbartem Satz; auf Wunsch als Gutschrift gebucht';
COMMENT ON FUNCTION immo_deposit_final_statement(integer, date, jsonb, boolean) IS 'Immo Kaution: Schlussabrechnung mit Verrechnung der Forderungen bis zum Bestand und Rückzahlung des Rests; Vorschau oder Buchung';
COMMENT ON FUNCTION immo_api_get_deposit_status(jsonb) IS 'Immo API: Stand der Kaution eines Vertrags';
