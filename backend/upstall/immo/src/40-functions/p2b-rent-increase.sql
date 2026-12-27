-- P2b: Mieterhöhung (§§ 557 bis 561 BGB): Optionen, Vorgang anlegen, prüfen, versenden, Zustimmung erfassen, anwenden
--
-- Grundsätze (Entwurf 99, Korrektur F-29):
-- * Wartefrist (15 Monate, immo.558.wait_months) und Sperrfrist (ein Jahr nach der letzten Erhöhung, immo.558.lock_months) sind zwei
--   getrennte Flags am Änderungsgrund (change_reasons_immo.counts_for_558_waiting und counts_for_558_lock).
-- * Die Ausgangsmiete der Kappungsgrenze wird je gewähltem Wirksamkeitstermin neu berechnet (Miete am Tag vor "Wirksamkeit minus 36 Monate",
--   konservativ nach immo.558.cap_boundary_conservative).
-- * Höchstbeträge werden auf den Cent abgerundet (nie über die Grenze hinaus); die Grenze selbst wird nicht gerundet vorgehalten.
-- * Drittmittel nach § 558 Abs. 5: erlaubter Jahresbetrag der Erhöhung = Erhöhung mal 12 minus Kürzungsbetrag (8 Prozent der Drittmittel).
-- * Abweichung vom Entwurf: Schweigen gilt nie als Zustimmung; ein Verlangen mit abgelaufener Zustimmungsfrist (Status lapsed) wird nicht
--   angewendet, sondern verlangt die Zustimmung per Urteil (Erfassung als Zustimmung mit Grund), Quelle § 558b Abs. 2 BGB.

-- Spalten für die Kappungs- und Wartefristrechnung (intern)
-- Liefert die Eckdaten der Kappungsgrenze für einen Wirksamkeitstermin
CREATE OR REPLACE FUNCTION immo_p2_cap_for(p_contract integer, p_effective date, p_receipt date, p_unit integer, p_region text) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_years  numeric := immo_p4_preq('immo.558.cap_years', COALESCE(p_receipt, p_effective, CURRENT_DATE), NULL, p_region);
    v_cons   boolean := COALESCE(immo_legal_bool('immo.558.cap_boundary_conservative', p_region, p_receipt), true);
    v_add559 boolean := COALESCE(immo_legal_bool('immo.558.add_559_surcharges_to_cap', p_region, p_receipt), false);
    v_base_d date;
    v_base   numeric;
    v_note   text := NULL;
    v_pct    numeric;
    v_sur    numeric := 0;
    v_cap    numeric;
BEGIN
    v_base_d := immo_p2_add_months(p_effective, -(v_years * 12)::integer);
    IF v_cons THEN v_base_d := v_base_d - 1; END IF;      -- Randfall: eine Erhöhung genau am Stichtag zählt nicht zur Ausgangsmiete
    v_base := immo_p2_net_rent_on(p_contract, v_base_d);
    IF v_base IS NULL THEN
        -- Vertrag jünger als drei Jahre: die erste Miete des Vertrags
        SELECT SUM(immo_p2_monthly(i.amount, i.interval_code)) INTO v_base
          FROM contract_items_immo i JOIN contract_item_types_immo t ON t.code = i.item_type_code
         WHERE i.contract_id = p_contract AND NOT i.is_planned AND COALESCE(i.counts_as_net_cold_rent, t.is_net_cold_rent)
           AND i.valid_from = (SELECT MIN(i2.valid_from) FROM contract_items_immo i2 JOIN contract_item_types_immo t2 ON t2.code = i2.item_type_code
                                WHERE i2.contract_id = p_contract AND NOT i2.is_planned AND COALESCE(i2.counts_as_net_cold_rent, t2.is_net_cold_rent));
        v_note := 'first_rent_used';
    END IF;
    v_pct := immo_cap_pct(p_unit, p_receipt);
    IF v_add559 THEN
        -- Zuschläge nach § 559, die im Kappungszeitraum wirksam wurden (Betrag der Position minus Betrag der Vorgängerposition)
        SELECT COALESCE(SUM(immo_p2_monthly(i.amount, i.interval_code) - COALESCE(immo_p2_monthly(pr.amount, pr.interval_code), 0)), 0) INTO v_sur
          FROM contract_items_immo i LEFT JOIN contract_items_immo pr ON pr.id = i.predecessor_item_id
         WHERE i.contract_id = p_contract AND i.change_reason_code = 'sec_559' AND NOT i.is_planned AND i.valid_from > v_base_d AND i.valid_from <= p_effective;
    END IF;
    v_cap := v_base * (1 + v_pct / 100) + v_sur;
    RETURN jsonb_build_object('base_date', v_base_d, 'base_rent', round(v_base, 2), 'base_note', v_note, 'cap_pct', v_pct,
                              'surcharge_559', round(v_sur, 2), 'cap_max_exact', v_cap, 'cap_max', floor(v_cap * 100) / 100);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- immo_rent_increase_options: nächstmögliche Erhöhung nach § 558 BGB mit Höchstbetrag
-- ---------------------------------------------------------------------------------------------------------------------
-- Rechenkern; p_later schaltet die Suche nach dem besseren späteren Zeitpunkt ab (36 Kappungsrechnungen, für Sammelauswertungen über viele Verträge zu teuer)
CREATE OR REPLACE FUNCTION immo_p2_increase_options(p_contract integer, p_as_of date, p_effective_from date, p_later boolean) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_c        contracts_immo%ROWTYPE;
    v_l        leases_immo%ROWTYPE;
    v_as_of    date := COALESCE(p_as_of, CURRENT_DATE);
    v_unit     integer;
    v_region   text;
    v_model    text;
    v_model_ok boolean;
    v_blocked  jsonb := '[]'::jsonb;
    v_hard     boolean := false;
    v_hints    jsonb := '[]'::jsonb;
    v_wait     integer;
    v_lock     integer;
    v_off      integer;
    v_start    date;
    v_anchor   date;
    v_last_lock date;
    v_wmin     date;
    v_zlock    date;
    v_restr    date;
    v_wtarget  date;
    v_z        date;
    v_w        date;
    v_cur      numeric;
    v_area     numeric;
    v_cap      jsonb;
    v_comp     jsonb;
    v_vmax     numeric;
    v_vpm2     numeric;
    v_max      numeric;
    v_limit    text;
    v_ded      numeric := 0;
    v_max_pre  numeric;
    v_dates    jsonb;
    v_later    jsonb := NULL;
    v_k        integer;
    v_wk       date;
    v_capk     jsonb;
    v_maxk     numeric;
    v_rate     numeric;
    r          record;
BEGIN
    v_c := immo_p2_contract(p_contract);
    PERFORM immo_p2_chk_date(p_as_of, 'as_of'); PERFORM immo_p2_chk_date(p_effective_from, 'effective_from');
    IF NOT EXISTS (SELECT 1 FROM contract_types_immo t WHERE t.code = v_c.contract_type_code AND t.family_code = 'lease') THEN
        PERFORM immo_raise('not_a_lease', 'Der Vertrag ist kein Mietvertrag', jsonb_build_object('contract_id', p_contract, 'contract_type_code', v_c.contract_type_code));
    END IF;
    SELECT * INTO v_l FROM leases_immo WHERE contract_id = p_contract;
    v_unit := immo_p2_unit_of(p_contract, v_as_of);
    v_region := immo_p2_region_of_contract(p_contract, v_as_of);
    v_wait := immo_legal_num('immo.558.wait_months', v_region, v_as_of)::integer;
    v_lock := immo_legal_num('immo.558.lock_months', v_region, v_as_of)::integer;
    v_off  := immo_legal_num('immo.558.effective_month_offset', v_region, v_as_of)::integer;
    IF p_effective_from IS NOT NULL AND p_effective_from <> immo_p2_first_of(p_effective_from) THEN
        PERFORM immo_raise('param', 'Das Wirksamkeitsdatum muss der Erste eines Monats sein (§ 558b Abs. 1 BGB)', jsonb_build_object('effective_from', p_effective_from));
    END IF;

    -- 1. Sperrgründe
    SELECT t.rent_model_code, m.allows_sec_558 INTO v_model, v_model_ok
      FROM lease_terms_immo t JOIN rent_models_immo m ON m.code = t.rent_model_code
     WHERE t.contract_id = p_contract AND t.valid_from <= v_as_of AND (t.valid_to IS NULL OR t.valid_to >= v_as_of) ORDER BY t.valid_from DESC LIMIT 1;
    IF v_model IS NOT NULL AND NOT v_model_ok THEN
        v_blocked := v_blocked || jsonb_build_array(jsonb_build_object('code', 'excluded_' || v_model, 'hard', true, 'message', 'Das Mietmodell schließt eine Erhöhung nach § 558 BGB aus'));
        v_hard := true;
    END IF;
    IF COALESCE(v_l.usage_class_code, 'residential') <> 'residential' THEN
        v_blocked := v_blocked || jsonb_build_array(jsonb_build_object('code', 'not_residential', 'hard', true, 'message', 'Nur Wohnraum: bei Gewerbe gilt der Vertrag (Index, Staffel, Leistungsvorbehalt)'));
        v_hard := true;
    END IF;
    IF COALESCE(v_l.is_free_of_charge, false) THEN
        v_blocked := v_blocked || jsonb_build_array(jsonb_build_object('code', 'free_of_charge', 'hard', true, 'message', 'Unentgeltliche Überlassung: keine Miete, keine Erhöhung'));
        v_hard := true;
    END IF;
    IF COALESCE(v_l.is_price_bound, false) AND (v_l.price_bound_until IS NULL OR v_l.price_bound_until >= v_as_of) THEN
        v_blocked := v_blocked || jsonb_build_array(jsonb_build_object('code', 'price_bound', 'hard', true, 'until', v_l.price_bound_until, 'message', 'Preisgebundener Wohnraum: § 558 BGB gilt nicht'));
        v_hard := true;
    END IF;
    -- vereinbarte Erhöhungssperre: das Wirksamwerden muss nach der Sperre liegen
    FOR r IN SELECT lr.*, rt.name AS type_name FROM lease_restrictions_immo lr JOIN restriction_types_immo rt ON rt.code = lr.restriction_type_code
              WHERE lr.contract_id = p_contract AND rt.blocks_rent_increase AND (lr.valid_to IS NULL OR lr.valid_to >= v_as_of) LOOP
        IF r.valid_to IS NULL THEN
            v_blocked := v_blocked || jsonb_build_array(jsonb_build_object('code', 'restriction', 'hard', true, 'until', NULL, 'message', r.type_name || ' ohne Ende'));
            v_hard := true;
        ELSE
            v_blocked := v_blocked || jsonb_build_array(jsonb_build_object('code', 'restriction', 'hard', false, 'until', r.valid_to, 'message', r.type_name || ' bis ' || to_char(r.valid_to, 'DD.MM.YYYY')));
            v_restr := GREATEST(COALESCE(v_restr, r.valid_to), r.valid_to);
        END IF;
    END LOOP;

    -- Aktuelle Miete, Fläche
    v_cur := immo_p2_net_rent_on(p_contract, v_as_of);
    IF v_cur IS NULL THEN
        PERFORM immo_raise('no_rent', 'Im Vertrag ist am Stichtag keine Kaltmiete vereinbart', jsonb_build_object('contract_id', p_contract, 'as_of', v_as_of));
    END IF;
    v_area := immo_p2_area(p_contract, v_as_of);
    IF v_area IS NULL OR v_area <= 0 THEN
        PERFORM immo_raise('no_area', 'Für die Wohnung ist keine Wohnfläche erfasst', jsonb_build_object('contract_id', p_contract, 'unit_id', v_unit));
    END IF;

    -- 2. Anker der Wartefrist (letzte Änderung mit Kennzeichen) und der Sperrfrist (letzte Erhöhung nach § 558 oder Vereinbarung)
    SELECT GREATEST(v_c.valid_from, MIN(i.valid_from)) INTO v_start
      FROM contract_items_immo i JOIN contract_item_types_immo t ON t.code = i.item_type_code
     WHERE i.contract_id = p_contract AND NOT i.is_planned AND COALESCE(i.counts_as_net_cold_rent, t.is_net_cold_rent);
    SELECT MAX(i.valid_from) INTO v_anchor
      FROM contract_items_immo i JOIN contract_item_types_immo t ON t.code = i.item_type_code JOIN change_reasons_immo cr ON cr.code = i.change_reason_code
     WHERE i.contract_id = p_contract AND NOT i.is_planned AND COALESCE(i.counts_as_net_cold_rent, t.is_net_cold_rent) AND cr.counts_for_558_waiting;
    v_anchor := GREATEST(v_start, v_anchor);
    SELECT MAX(i.valid_from) INTO v_last_lock
      FROM contract_items_immo i JOIN contract_item_types_immo t ON t.code = i.item_type_code JOIN change_reasons_immo cr ON cr.code = i.change_reason_code
     WHERE i.contract_id = p_contract AND NOT i.is_planned AND COALESCE(i.counts_as_net_cold_rent, t.is_net_cold_rent) AND cr.counts_for_558_lock;

    -- 3. frühestes Wirksamwerden: 15 Monate unveränderte Miete, auf einen Monatsersten aufgerundet; Sperre nach dem Ende der Beschränkung
    v_wmin := immo_p2_add_months(v_anchor, v_wait);
    IF v_wmin <> immo_p2_first_of(v_wmin) THEN v_wmin := immo_p2_add_months(immo_p2_first_of(v_wmin), 1); END IF;
    v_zlock := CASE WHEN v_last_lock IS NOT NULL THEN immo_p2_add_months(v_last_lock, v_lock) END;
    v_wtarget := v_wmin;
    IF v_restr IS NOT NULL AND v_restr + 1 > v_wtarget THEN
        v_wtarget := immo_p2_first_of(v_restr + 1);
        IF v_wtarget < v_restr + 1 THEN v_wtarget := immo_p2_add_months(v_wtarget, 1); END IF;
    END IF;

    -- 4. frühester Zugang: der Zugang im Monat m wirkt zum Ersten von m plus drei
    v_z := GREATEST(v_as_of, COALESCE(v_zlock, v_as_of), immo_p2_add_months(v_wtarget, -v_off));
    v_w := immo_p2_add_months(immo_p2_first_of(v_z), v_off);
    IF p_effective_from IS NOT NULL THEN
        IF p_effective_from < v_w THEN
            v_blocked := v_blocked || jsonb_build_array(jsonb_build_object('code', 'effective_too_early', 'hard', true, 'earliest', v_w,
                           'message', 'Das gewünschte Wirksamkeitsdatum liegt vor dem frühesten möglichen Termin'));
            v_hard := true;
        ELSE
            v_w := p_effective_from;
            v_z := GREATEST(v_as_of, immo_p2_add_months(v_w, -v_off), COALESCE(v_zlock, v_as_of));
            IF immo_p2_add_months(immo_p2_first_of(v_z), v_off) <> v_w THEN
                v_blocked := v_blocked || jsonb_build_array(jsonb_build_object('code', 'effective_passed', 'hard', true,
                               'message', 'Der Zugang für das gewünschte Wirksamkeitsdatum ist nicht mehr rechtzeitig möglich'));
                v_hard := true;
            END IF;
        END IF;
    END IF;

    -- 5. Kappungsgrenze (Ausgangsmiete je Wirksamkeitstermin) und Vergleichsmiete
    v_cap := immo_p2_cap_for(p_contract, v_w, v_z, v_unit, v_region);
    v_comp := immo_comparative_rent_for(v_unit, v_as_of);
    IF COALESCE((v_comp ->> 'found')::boolean, false) THEN
        v_vpm2 := COALESCE(immo_p2_pj_num(v_comp, 'per_m2_high'), immo_p2_pj_num(v_comp, 'per_m2_mid'), immo_p2_pj_num(v_comp, 'per_m2_low'));
        v_vmax := floor(v_vpm2 * v_area * 100) / 100;
    ELSE
        v_hints := v_hints || to_jsonb('no_comparative_rent'::text);
    END IF;
    v_max := immo_p2_pj_num(v_cap, 'cap_max');
    v_limit := 'cap';
    IF v_vmax IS NOT NULL AND v_vmax < v_max THEN v_max := v_vmax; v_limit := 'comparative'; END IF;

    -- 6. Drittmittel (§ 558 Abs. 5 BGB): vom Jahresbetrag der Erhöhung wird der Kürzungsbetrag abgezogen
    v_rate := COALESCE(immo_legal_num('immo.559.rate_pct', v_region, v_as_of), 0);
    SELECT COALESCE(SUM(ma.subsidy_deduction), 0) * v_rate / 100 INTO v_ded
      FROM modernization_allocations_immo ma WHERE ma.contract_id = p_contract AND ma.subsidy_deduction IS NOT NULL AND ma.subsidy_deduction > 0;
    v_max_pre := v_max;
    IF v_max > v_cur THEN
        v_max := v_cur + floor(GREATEST((v_max - v_cur) * 12 - v_ded, 0) / 12 * 100) / 100;
        IF v_ded > 0 THEN v_hints := v_hints || to_jsonb('third_party_deduction'::text); END IF;
    END IF;
    IF v_max < v_cur THEN v_max := v_cur; v_limit := 'none'; END IF;
    IF v_max = v_cur AND v_limit <> 'none' THEN v_limit := 'none'; END IF;

    -- 7. Fristen aus dem Zugang
    v_dates := immo_rent_increase_dates(v_z, 'sec_558', v_region);

    -- 8. besser später: eine höhere Grenze bei späterem Zugang, wenn ältere Mieten aus dem Kappungszeitraum fallen
    IF p_later AND (NOT v_hard OR p_effective_from IS NOT NULL) THEN
        FOR v_k IN 1..36 LOOP
            v_wk := immo_p2_add_months(v_w, v_k);
            v_capk := immo_p2_cap_for(p_contract, v_wk, immo_p2_add_months(v_z, v_k), v_unit, v_region);
            v_maxk := immo_p2_pj_num(v_capk, 'cap_max');
            IF v_vmax IS NOT NULL AND v_vmax < v_maxk THEN v_maxk := v_vmax; END IF;
            IF v_maxk > v_max_pre AND v_maxk > v_cur THEN
                v_later := jsonb_build_object('receipt_from', immo_p2_first_of(immo_p2_add_months(v_z, v_k)), 'effective_from', v_wk, 'max_amount', v_maxk,
                                              'cap_base_rent', v_capk -> 'base_rent', 'cap_base_date', v_capk -> 'base_date');
                EXIT;
            END IF;
        END LOOP;
    END IF;

    v_hints := v_hints || jsonb_build_array('justification_required', 'all_tenants', 'consent_deadline', 'special_termination');
    IF COALESCE((v_comp ->> 'found')::boolean, false) AND COALESCE((v_comp ->> 'is_qualified')::boolean, false) THEN
        v_hints := v_hints || to_jsonb('qualified_rent_index_data_required'::text);
    END IF;
    IF v_cap ->> 'base_note' IS NOT NULL THEN v_hints := v_hints || to_jsonb(v_cap ->> 'base_note'); END IF;
    IF v_zlock IS NOT NULL AND v_zlock > v_as_of THEN v_hints := v_hints || to_jsonb('lock_period_running'::text); END IF;

    RETURN immo_ok(jsonb_build_object(
        'contract_id', p_contract, 'unit_id', v_unit, 'as_of', v_as_of, 'can_request', NOT v_hard, 'can_request_now', (NOT v_hard AND v_z <= v_as_of), 'blocked_until', CASE WHEN v_z > v_as_of THEN v_z END, 'blocked', v_blocked,
        'anchor', v_anchor, 'last_lock_change', v_last_lock, 'wait_months', v_wait, 'lock_months', v_lock,
        'min_effective_from', v_wmin, 'lock_receipt_from', v_zlock, 'restriction_until', v_restr,
        'earliest_receipt', v_z, 'earliest_effective_from', v_w,
        'current_rent', round(v_cur, 2), 'area_m2', v_area, 'current_per_m2', round(v_cur / v_area, 4),
        'cap_base_rent', v_cap -> 'base_rent', 'cap_base_date', v_cap -> 'base_date', 'cap_pct', v_cap -> 'cap_pct', 'cap_max', v_cap -> 'cap_max',
        'comparative_per_m2', v_vpm2, 'comparative_max', v_vmax, 'comparative', v_comp,
        'max_before_deduction', v_max_pre, 'third_party_deduction_annual', round(v_ded, 2),
        'max_amount', v_max, 'increase_amount', v_max - v_cur, 'increase_pct', round((v_max / v_cur - 1) * 100, 4),
        'limit_reason_code', v_limit,
        'consent_deadline', v_dates -> 'consent_deadline', 'suit_deadline', v_dates -> 'suit_deadline',
        'special_termination_until', v_dates -> 'special_termination_until', 'special_termination_end', v_dates -> 'special_termination_end',
        'better_later', v_later, 'hints', v_hints,
        'legal_params', jsonb_build_object('immo.558.wait_months', v_wait, 'immo.558.lock_months', v_lock, 'immo.558.cap_pct', v_cap -> 'cap_pct',
                                           'immo.558.effective_month_offset', v_off),
        'requires_legal_review', COALESCE((SELECT bool_or(lp.needs_review) FROM (
              SELECT (immo_legal_param('immo.558.cap_pct', v_region, v_as_of) ->> 'needs_review')::boolean AS needs_review) lp), false)));
END
$$;

CREATE OR REPLACE FUNCTION immo_rent_increase_options(p_contract integer, p_as_of date DEFAULT CURRENT_DATE, p_effective_from date DEFAULT NULL) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT immo_p2_increase_options(p_contract, p_as_of, p_effective_from, true)
$$;

COMMENT ON FUNCTION immo_p2_increase_options(integer, date, date, boolean) IS 'Immo P2: Rechenkern der Erhöhungsmöglichkeiten nach § 558 BGB; ohne Suche nach dem besseren späteren Zeitpunkt für Sammelauswertungen';
COMMENT ON FUNCTION immo_p2_cap_for(integer, date, date, integer, text) IS 'Immo P2: Eckdaten der Kappungsgrenze für einen Wirksamkeitstermin (Ausgangsmiete am Tag vor Wirksamkeit minus 36 Monate, Satz, Höchstmiete)';
COMMENT ON FUNCTION immo_rent_increase_options(integer, date, date) IS 'Immo: nächstmögliche Mieterhöhung nach § 558 BGB mit Sperrgründen, Wartefrist (15 Monate) und Sperrfrist (ein Jahr) als getrennte Flags, Kappungsgrenze je Wirksamkeitstermin, Vergleichsmiete, Drittmittelabzug und Hinweis auf besseren späteren Zeitpunkt';

-- ---------------------------------------------------------------------------------------------------------------------
-- Vorgang anlegen
-- ---------------------------------------------------------------------------------------------------------------------

-- Empfänger eines Verlangens: alle Mieter (Hauptmieter und Mitmieter), die am Tag Vertragspartei sind
CREATE OR REPLACE FUNCTION immo_p2_tenants(p_contract integer, p_on date) RETURNS TABLE (contract_party_id integer, party_id integer, address_id integer, is_primary boolean) LANGUAGE sql STABLE AS $$
    SELECT cp.id, cp.party_id, cp.address_id, COALESCE(cp.is_primary, false)
      FROM contract_parties_immo cp
     WHERE cp.contract_id = p_contract AND cp.role_type_code IN ('tenant', 'co_tenant', 'lessee')
       AND cp.valid_from <= p_on AND (cp.valid_to IS NULL OR cp.valid_to >= p_on)
     ORDER BY COALESCE(cp.is_primary, false) DESC, cp.id
$$;

CREATE OR REPLACE FUNCTION immo_rent_increase_create(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_cid      integer := immo_pj_int(p_payload, 'contract_id');
    v_kind     text := COALESCE(immo_pj_text(p_payload, 'increase_kind_code'), 'sec_558');
    v_k        increase_kinds_immo%ROWTYPE;
    v_c        contracts_immo%ROWTYPE;
    v_receipt  date := COALESCE(immo_pj_date(p_payload, 'planned_receipt_on'), CURRENT_DATE);
    v_eff_req  date := immo_pj_date(p_payload, 'effective_from');
    v_opt      jsonb;
    v_req      numeric;
    v_reqm2    numeric;
    v_item_type text := COALESCE(immo_pj_text(p_payload, 'item_type_code'), 'net_cold_rent');
    v_pos      integer := COALESCE(immo_pj_int(p_payload, 'position_no'), 1);
    v_old      numeric;
    v_old_item contract_items_immo%ROWTYPE;
    v_area     numeric;
    v_region   text;
    v_unit     integer;
    v_id       integer;
    v_dates    jsonb;
    v_eff      date;
    v_calc     jsonb;
    v_ded      numeric;
    v_comp_id  integer;
    v_just     text;
    v_cmp      jsonb;
    v_alloc    integer := immo_pj_int(p_payload, 'modernization_allocation_id');
    v_step     integer := immo_pj_int(p_payload, 'lease_step_id');
    v_clause   integer := immo_pj_int(p_payload, 'lease_index_clause_id');
    v_sett     integer := immo_pj_int(p_payload, 'settlement_id');
    v_idx      jsonb;
    v_a        modernization_allocations_immo%ROWTYPE;
    v_s        lease_steps_immo%ROWTYPE;
    v_n        integer := 0;
    r          record;
BEGIN
    IF v_cid IS NULL THEN PERFORM immo_raise('param', 'Die Vertragsnummer fehlt', jsonb_build_object('field', 'contract_id')); END IF;
    v_c := immo_p2_contract(v_cid);
    PERFORM immo_p2_chk_date(v_receipt, 'planned_receipt_on'); PERFORM immo_p2_chk_date(v_eff_req, 'effective_from');
    SELECT * INTO v_k FROM increase_kinds_immo WHERE code = v_kind AND active;
    IF NOT FOUND THEN PERFORM immo_raise('increase_kind_unknown', 'Unbekannte Art der Mieterhöhung', jsonb_build_object('kind', v_kind)); END IF;
    v_unit := immo_p2_unit_of(v_cid, v_receipt);
    v_region := immo_p2_region_of_contract(v_cid, v_receipt);
    v_req := immo_p2_pj_num(p_payload, 'requested_amount');
    v_reqm2 := immo_p2_pj_num(p_payload, 'requested_per_m2');

    -- aktuelle Position der Miete oder Vorauszahlung
    SELECT * INTO v_old_item FROM contract_items_immo i
     WHERE i.contract_id = v_cid AND i.item_type_code = v_item_type AND i.position_no = v_pos AND NOT i.is_planned
       AND i.valid_from <= v_receipt AND (i.valid_to IS NULL OR i.valid_to >= v_receipt) ORDER BY i.valid_from DESC LIMIT 1;
    v_old := v_old_item.amount;

    IF v_kind = 'sec_558' THEN
        v_opt := immo_rent_increase_options(v_cid, v_receipt, v_eff_req);
        IF NOT (v_opt ->> 'can_request')::boolean THEN
            PERFORM immo_raise('increase_blocked', 'Eine Erhöhung nach § 558 BGB ist nicht möglich', jsonb_build_object('blocked', v_opt -> 'blocked'));
        END IF;
        v_area := immo_p2_pj_num(v_opt, 'area_m2');
        v_old := immo_p2_pj_num(v_opt, 'current_rent');
        IF v_req IS NULL AND v_reqm2 IS NOT NULL THEN v_req := round(v_reqm2 * v_area, 2); END IF;
        IF v_req IS NULL THEN v_req := immo_p2_pj_num(v_opt, 'max_amount'); END IF;
        IF v_req <= v_old THEN PERFORM immo_raise('param', 'Der verlangte Betrag muss über der bisherigen Miete liegen', jsonb_build_object('old_amount', v_old, 'requested_amount', v_req)); END IF;
        v_eff := (v_opt ->> 'earliest_effective_from')::date;
        v_dates := immo_rent_increase_dates((v_opt ->> 'earliest_receipt')::date, 'sec_558', v_region);
        v_calc := v_opt;
    ELSIF v_kind = 'sec_559' THEN
        IF v_alloc IS NULL THEN PERFORM immo_raise('param', 'Die Modernisierungsumlage der Wohnung fehlt', jsonb_build_object('field', 'modernization_allocation_id')); END IF;
        SELECT * INTO v_a FROM modernization_allocations_immo WHERE id = v_alloc;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Umlage nicht gefunden', jsonb_build_object('modernization_allocation_id', v_alloc)); END IF;
        IF v_a.unit_id IS DISTINCT FROM v_unit AND v_a.contract_id IS DISTINCT FROM v_cid THEN
            PERFORM immo_raise('param', 'Die Umlage gehört nicht zu diesem Vertrag', jsonb_build_object('modernization_allocation_id', v_alloc, 'contract_id', v_cid));
        END IF;
        v_calc := immo_modernization_calc(v_a.modernization_id, v_a.unit_id, v_receipt);
        v_old := immo_p2_net_rent_on(v_cid, v_receipt);
        v_req := v_old + COALESCE(immo_p2_pj_num(v_calc, 'final_monthly_increase'), 0);
        v_area := immo_p2_pj_num(v_calc, 'living_area_m2');
        v_eff := NULL;
        v_dates := immo_rent_increase_dates(v_receipt, 'sec_559', v_region);
        -- Verzögerung um sechs Monate bei fehlender oder fehlerhafter Ankündigung
        IF COALESCE((v_calc ->> 'delayed_months')::integer, 0) > 0 THEN
            v_dates := v_dates || jsonb_build_object('effective_from', immo_p2_add_months((v_dates ->> 'effective_from')::date, (v_calc ->> 'delayed_months')::integer));
        END IF;
        v_eff := (v_dates ->> 'effective_from')::date;
    ELSIF v_kind = 'step' THEN
        IF v_step IS NULL THEN PERFORM immo_raise('param', 'Die Staffelstufe fehlt', jsonb_build_object('field', 'lease_step_id')); END IF;
        SELECT * INTO v_s FROM lease_steps_immo WHERE id = v_step AND contract_id = v_cid;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Staffelstufe nicht gefunden', jsonb_build_object('lease_step_id', v_step)); END IF;
        v_item_type := v_s.item_type_code; v_pos := v_s.position_no;
        v_old := immo_p2_net_rent_on(v_cid, v_s.valid_from - 1);
        v_req := v_s.amount; v_eff := v_s.valid_from; v_area := immo_p2_area(v_cid, v_s.valid_from);
        v_dates := jsonb_build_object('effective_from', v_eff);
        v_calc := jsonb_build_object('step', to_jsonb(v_s));
    ELSIF v_kind = 'index' THEN
        IF v_clause IS NULL THEN PERFORM immo_raise('param', 'Die Indexklausel fehlt', jsonb_build_object('field', 'lease_index_clause_id')); END IF;
        IF NOT EXISTS (SELECT 1 FROM lease_index_clauses_immo WHERE id = v_clause AND contract_id = v_cid) THEN
            PERFORM immo_raise('param', 'Die Indexklausel gehört nicht zu diesem Vertrag', jsonb_build_object('lease_index_clause_id', v_clause, 'contract_id', v_cid));
        END IF;
        v_idx := immo_index_rent(v_clause, v_receipt, immo_pj_date(p_payload, 'index_ref_month'));
        IF jsonb_array_length(COALESCE(v_idx -> 'findings', '[]'::jsonb)) > 0 AND EXISTS (SELECT 1 FROM jsonb_array_elements(v_idx -> 'findings') f WHERE f ->> 'severity' = 'block') THEN
            PERFORM immo_raise('index_blocked', 'Die Indexanpassung ist nicht berechenbar', jsonb_build_object('findings', v_idx -> 'findings'));
        END IF;
        IF v_idx -> 'new_rent' = 'null'::jsonb OR v_idx ->> 'new_rent' IS NULL THEN
            PERFORM immo_raise('index_threshold_not_reached', 'Die Schwelle der Indexklausel ist nicht erreicht oder die Miete würde nicht steigen', jsonb_build_object('index', v_idx));
        END IF;
        SELECT cl.item_type_code, cl.position_no INTO v_item_type, v_pos FROM lease_index_clauses_immo cl WHERE cl.id = v_clause;
        v_old := immo_p2_pj_num(v_idx, 'current_rent'); v_req := immo_p2_pj_num(v_idx, 'new_rent'); v_eff := (v_idx ->> 'effective_from')::date;
        v_area := immo_p2_area(v_cid, v_receipt);
        v_dates := jsonb_build_object('effective_from', v_eff);
        v_calc := v_idx;
    ELSIF v_kind = 'sec_560_prepayment' THEN
        IF v_sett IS NULL THEN PERFORM immo_raise('param', 'Die Abrechnung fehlt', jsonb_build_object('field', 'settlement_id')); END IF;
        v_calc := immo_prepayment_adjustment_options(v_cid, v_sett, v_receipt);
        SELECT (x ->> 'item_type_code'), immo_p2_pj_num(x, 'proposal') INTO v_item_type, v_req
          FROM jsonb_array_elements(v_calc -> 'items') x WHERE (x ->> 'item_type_code') = COALESCE(immo_pj_text(p_payload, 'item_type_code'), x ->> 'item_type_code') LIMIT 1;
        v_req := COALESCE(immo_p2_pj_num(p_payload, 'requested_amount'), v_req);
        SELECT * INTO v_old_item FROM contract_items_immo i WHERE i.contract_id = v_cid AND i.item_type_code = v_item_type AND NOT i.is_planned
           AND i.valid_from <= v_receipt AND (i.valid_to IS NULL OR i.valid_to >= v_receipt) ORDER BY i.valid_from DESC LIMIT 1;
        v_old := v_old_item.amount; v_pos := COALESCE(v_old_item.position_no, 1);
        v_eff := (v_calc ->> 'effective_from')::date;
        v_dates := jsonb_build_object('effective_from', v_eff);
        v_area := immo_p2_area(v_cid, v_receipt);
    ELSE
        -- Vereinbarung, Betriebskostenpauschale, Neufestsetzung nach Leistungsvorbehalt: Betrag und Termin kommen vom Benutzer
        IF v_req IS NULL THEN PERFORM immo_raise('param', 'Der neue Betrag fehlt', jsonb_build_object('field', 'requested_amount')); END IF;
        v_eff := COALESCE(v_eff_req, immo_p2_add_months(immo_p2_first_of(v_receipt), COALESCE(v_k.effective_month_offset, 0)));
        v_dates := CASE WHEN v_k.effective_month_offset IS NOT NULL THEN immo_rent_increase_dates(v_receipt, v_kind, v_region) || jsonb_build_object('effective_from', v_eff)
                        ELSE jsonb_build_object('effective_from', v_eff) END;
        v_area := immo_p2_area(v_cid, v_receipt);
        v_calc := jsonb_build_object('kind', v_kind);
        IF v_old IS NULL THEN v_old := immo_p2_net_rent_on(v_cid, v_receipt); END IF;
    END IF;
    IF v_old IS NULL THEN PERFORM immo_raise('no_rent', 'Im Vertrag gibt es keinen laufenden Betrag, der geändert werden könnte', jsonb_build_object('item_type_code', v_item_type)); END IF;
    IF v_kind <> 'sec_558' AND v_eff_req IS NOT NULL AND v_kind NOT IN ('step', 'index') THEN
        v_eff := v_eff_req; v_dates := v_dates || jsonb_build_object('effective_from', v_eff_req);
    END IF;

    -- Begründungsmittel; Vergleichsmiete merken
    v_just := COALESCE(immo_pj_text(p_payload, 'justification_means_code'),
                       CASE WHEN v_kind = 'sec_558' AND COALESCE((v_calc -> 'comparative' ->> 'found')::boolean, false) THEN
                            (SELECT s.justification_means_code FROM comparative_rent_sources_immo s WHERE s.code = v_calc -> 'comparative' ->> 'source_kind') END,
                       CASE v_kind WHEN 'step' THEN 'step_clause' WHEN 'index' THEN 'index_clause' WHEN 'sec_559' THEN 'calculation'
                                   WHEN 'sec_560_prepayment' THEN 'settlement_reference' WHEN 'agreement' THEN 'none' END);
    v_comp_id := COALESCE(immo_pj_int(p_payload, 'comparative_rent_id'), (v_calc -> 'comparative' ->> 'comparative_rent_id')::integer);
    v_ded := COALESCE(immo_p2_pj_num(p_payload, 'third_party_deduction_annual'), immo_p2_pj_num(v_calc, 'third_party_deduction_annual'));

    INSERT INTO rent_increases_immo (contract_id, increase_kind_code, status_code, item_type_code, position_no, calculated_on, old_amount, requested_amount,
            increase_amount, increase_pct, area_m2, old_per_m2, requested_per_m2, anchor_on, earliest_receipt_on, earliest_effective_from, drafted_on,
            requested_effective_from, effective_from, consent_deadline, suit_deadline, special_termination_until, special_termination_end,
            cap_pct, cap_base_date, cap_base_rent, cap_max_rent, comparative_rent_id, comparative_per_m2, comparative_max_rent, limit_reason_code,
            third_party_deduction_annual, justification_means_code, justification_text, justification_ref, qualified_data_provided,
            lease_index_clause_id, index_base_month, index_base_value, index_new_month, index_new_value, index_change_pct, index_change_points,
            lease_step_id, modernization_allocation_id, settlement_id, predecessor_item_id, calculation, legal_snapshot, note)
    VALUES (v_cid, v_kind, 'draft', v_item_type, v_pos, CURRENT_DATE, v_old, v_req, v_req - v_old, round((v_req / NULLIF(v_old, 0) - 1) * 100, 4),
            v_area, CASE WHEN v_area > 0 THEN round(v_old / v_area, 4) END, CASE WHEN v_area > 0 THEN round(v_req / v_area, 4) END,
            (v_calc ->> 'anchor')::date, COALESCE((v_calc ->> 'earliest_receipt')::date, v_receipt), (v_calc ->> 'earliest_effective_from')::date, CURRENT_DATE,
            COALESCE(v_eff_req, v_eff), v_eff, (v_dates ->> 'consent_deadline')::date, (v_dates ->> 'suit_deadline')::date,
            (v_dates ->> 'special_termination_until')::date, (v_dates ->> 'special_termination_end')::date,
            immo_p2_pj_num(v_calc, 'cap_pct'), (v_calc ->> 'cap_base_date')::date, immo_p2_pj_num(v_calc, 'cap_base_rent'), immo_p2_pj_num(v_calc, 'cap_max'),
            v_comp_id, immo_p2_pj_num(v_calc, 'comparative_per_m2'), immo_p2_pj_num(v_calc, 'comparative_max'),
            CASE WHEN v_kind = 'sec_558' THEN v_calc ->> 'limit_reason_code' WHEN v_kind = 'step' THEN 'step' WHEN v_kind = 'index' THEN 'index' ELSE 'requested' END,
            v_ded, v_just, immo_pj_text(p_payload, 'justification_text'), immo_pj_text(p_payload, 'justification_ref'), (p_payload ->> 'qualified_data_provided')::boolean,
            v_clause, (v_calc ->> 'base_month')::date, immo_p2_pj_num(v_calc, 'base_value'), (v_calc ->> 'new_month')::date, immo_p2_pj_num(v_calc, 'new_value'),
            immo_p2_pj_num(v_calc, 'change_pct'), immo_p2_pj_num(v_calc, 'change_points'),
            v_step, v_alloc, v_sett, v_old_item.id, v_calc,
            jsonb_build_object('legal_params', v_calc -> 'legal_params', 'region_code', v_region, 'calculated_on', CURRENT_DATE),
            immo_pj_text(p_payload, 'note'))
    RETURNING id INTO v_id;

    -- Empfänger: alle Mieter, die am Tag Vertragspartei sind
    FOR r IN SELECT * FROM immo_p2_tenants(v_cid, v_receipt) LOOP
        INSERT INTO rent_increase_recipients_immo (rent_increase_id, contract_party_id, party_id, address_id, consent_status_code)
        VALUES (v_id, r.contract_party_id, r.party_id, r.address_id, CASE WHEN v_k.needs_consent THEN 'requested' ELSE 'not_required' END);
        v_n := v_n + 1;
    END LOOP;

    -- Vergleichswohnungen (§ 558a Abs. 2 Nr. 4 BGB)
    IF jsonb_typeof(p_payload -> 'comparables') = 'array' THEN
        INSERT INTO rent_increase_comparables_immo (rent_increase_id, position_no, unit_id, contract_id, is_own_stock, street, zipcode, city, location_text,
                                                    living_area_m2, year_built, equipment_note, rent_net, rent_per_m2, rent_since, is_identifiable, comparability_note)
        SELECT v_id, row_number() OVER (), NULLIF(c ->> 'unit_id', '')::integer, NULLIF(c ->> 'contract_id', '')::integer, COALESCE((c ->> 'is_own_stock')::boolean, false),
               c ->> 'street', c ->> 'zipcode', c ->> 'city', c ->> 'location_text', NULLIF(c ->> 'living_area_m2', '')::numeric, NULLIF(c ->> 'year_built', '')::integer,
               c ->> 'equipment_note', NULLIF(c ->> 'rent_net', '')::numeric, NULLIF(c ->> 'rent_per_m2', '')::numeric, NULLIF(c ->> 'rent_since', '')::date,
               COALESCE((c ->> 'is_identifiable')::boolean, true), c ->> 'comparability_note'
          FROM jsonb_array_elements(p_payload -> 'comparables') c;
    END IF;

    RETURN immo_ok(jsonb_build_object('rent_increase_id', v_id, 'status_code', 'draft', 'increase_kind_code', v_kind,
        'old_amount', v_old, 'requested_amount', v_req, 'effective_from', v_eff, 'consent_deadline', v_dates -> 'consent_deadline',
        'suit_deadline', v_dates -> 'suit_deadline', 'recipients', v_n, 'calculation', v_calc));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Prüfen (Rechtsprüfung), Versand, Zugang, Zustimmung, Anwenden
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p2_ri(p_increase integer) RETURNS rent_increases_immo LANGUAGE plpgsql STABLE AS $$
DECLARE v rent_increases_immo%ROWTYPE;
BEGIN
    SELECT * INTO v FROM rent_increases_immo WHERE id = p_increase;
    IF NOT FOUND THEN PERFORM immo_raise('rent_increase_not_found', 'Mieterhöhung nicht gefunden', jsonb_build_object('rent_increase_id', p_increase)); END IF;
    RETURN v;
END
$$;

-- erlaubte Statusübergänge: ab Versand sind Betrag, Termine und Begründung gesperrt (Trigger unten); hier die fachlichen Wechsel
CREATE OR REPLACE FUNCTION immo_p2_ri_status(p_increase integer, p_new text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    UPDATE rent_increases_immo SET status_code = p_new WHERE id = p_increase;
END
$$;

CREATE OR REPLACE FUNCTION immo_rent_increase_check(p_increase integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v      rent_increases_immo%ROWTYPE := immo_p2_ri(p_increase);
    v_run  jsonb;
    v_c    jsonb;
BEGIN
    v_run := immo_compliance_run('rent_increase', p_increase, 'manual', NULL);
    v_c := v_run -> 'counts';
    -- nach der Prüfung ohne sperrende und unbestätigte Befunde gilt der Entwurf als berechnet und geprüft
    IF v.status_code = 'draft' AND (v_c ->> 'blocking')::integer = 0 THEN
        PERFORM immo_p2_ri_status(p_increase, 'calculated');
    ELSIF v.status_code IN ('calculated', 'approved') AND (v_c ->> 'blocking')::integer > 0 THEN
        PERFORM immo_p2_ri_status(p_increase, 'draft');
    END IF;
    IF v.status_code IN ('draft', 'calculated') AND (v_run ->> 'can_finalize')::boolean AND (SELECT status_code FROM rent_increases_immo WHERE id = p_increase) = 'calculated' THEN
        NULL;
    END IF;
    RETURN immo_ok(jsonb_build_object('rent_increase_id', p_increase, 'status_code', (SELECT status_code FROM rent_increases_immo WHERE id = p_increase),
                                      'can_send', (v_run ->> 'can_finalize')::boolean, 'counts', v_c, 'findings', v_run -> 'findings', 'not_checked', v_run -> 'not_checked'));
END
$$;

-- Nach dem Versand: Fristen als Fristen-Einträge (Zustimmung, Klage), damit sie in den Erinnerungen erscheinen
CREATE OR REPLACE FUNCTION immo_p2_ri_deadlines(p_increase integer) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v rent_increases_immo%ROWTYPE := immo_p2_ri(p_increase);
    v_owner integer := (SELECT c.owner_id FROM contracts_immo c WHERE c.id = v.contract_id);
    v_id integer;
BEGIN
    -- vorhandene offene Fristen dieses Vorgangs ersetzen (Zugang kann sich später ändern)
    DELETE FROM deadlines_immo WHERE entity_type = 'rent_increase' AND entity_id = p_increase AND status_code = 'open' AND source_code = 'calculation';
    IF v.consent_deadline IS NOT NULL THEN
        INSERT INTO deadlines_immo (entity_type, entity_id, owner_id, deadline_type_code, title, due_on, status_code, priority_code, legal_basis, is_legal_deadline, source_code)
        VALUES ('rent_increase', p_increase, v_owner, 'rent_increase_consent', 'Zustimmungsfrist zur Mieterhöhung', v.consent_deadline, 'open', 'high', '§ 558b Abs. 2 BGB', true, 'calculation')
        RETURNING id INTO v_id;
    END IF;
    IF v.suit_deadline IS NOT NULL THEN
        INSERT INTO deadlines_immo (entity_type, entity_id, owner_id, deadline_type_code, title, due_on, status_code, priority_code, legal_basis, is_legal_deadline, source_code)
        VALUES ('rent_increase', p_increase, v_owner, 'rent_increase_action', 'Klagefrist auf Zustimmung', v.suit_deadline, 'open', 'high', '§ 558b Abs. 2 Satz 2 BGB', true, 'calculation');
    END IF;
    UPDATE rent_increases_immo SET deadline_id = v_id WHERE id = p_increase;
END
$$;

-- Zugang festhalten (letzter Zugang bei mehreren Mietern zählt); Fristen aus dem tatsächlichen Zugang neu rechnen
CREATE OR REPLACE FUNCTION immo_p2_ri_set_receipt(p_increase integer) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v       rent_increases_immo%ROWTYPE := immo_p2_ri(p_increase);
    v_last  date;
    v_all   boolean;
    v_d     jsonb;
    v_eff   date;
    v_region text := immo_p2_region_of_contract(v.contract_id);
BEGIN
    SELECT MAX(received_on), bool_and(received_on IS NOT NULL) INTO v_last, v_all FROM rent_increase_recipients_immo WHERE rent_increase_id = p_increase;
    IF v_last IS NULL OR NOT v_all THEN RETURN; END IF;
    v_d := immo_rent_increase_dates(v_last, CASE WHEN v.increase_kind_code IN ('sec_558', 'sec_559', 'index', 'sec_560_flat', 'sec_560_prepayment') THEN v.increase_kind_code ELSE 'sec_558' END, v_region);
    v_eff := (v_d ->> 'effective_from')::date;
    -- Das Wirksamwerden kann nie vor dem gesetzlichen Termin liegen: bei verspätetem Zugang rückt es nach hinten
    UPDATE rent_increases_immo SET received_on = v_last,
           effective_from = GREATEST(COALESCE(v.requested_effective_from, v_eff), v_eff),
           consent_deadline = CASE WHEN v.consent_deadline IS NOT NULL THEN (v_d ->> 'consent_deadline')::date END,
           suit_deadline = CASE WHEN v.suit_deadline IS NOT NULL THEN (v_d ->> 'suit_deadline')::date END,
           special_termination_until = CASE WHEN v.special_termination_until IS NOT NULL THEN (v_d ->> 'special_termination_until')::date END,
           special_termination_end = CASE WHEN v.special_termination_end IS NOT NULL THEN (v_d ->> 'special_termination_end')::date END,
           status_code = CASE WHEN status_code = 'sent' THEN 'delivered' ELSE status_code END
     WHERE id = p_increase;
    PERFORM immo_p2_ri_deadlines(p_increase);
END
$$;

CREATE OR REPLACE FUNCTION immo_rent_increase_send(p_increase integer, p_sent_on date DEFAULT CURRENT_DATE, p_received jsonb DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v      rent_increases_immo%ROWTYPE := immo_p2_ri(p_increase);
    v_gate jsonb;
    v_n    integer;
    r      jsonb;
BEGIN
    IF v.status_code NOT IN ('draft', 'calculated', 'approved') THEN
        PERFORM immo_raise('rent_increase_status', 'Das Verlangen wurde bereits versandt oder ist abgeschlossen', jsonb_build_object('status_code', v.status_code));
    END IF;
    SELECT count(*) INTO v_n FROM rent_increase_recipients_immo WHERE rent_increase_id = p_increase;
    IF v_n = 0 THEN PERFORM immo_raise('no_recipients', 'Kein Empfänger erfasst: alle Mieter müssen das Verlangen erhalten', jsonb_build_object('rent_increase_id', p_increase)); END IF;
    v_gate := immo_compliance_gate('rent_increase', p_increase);
    IF NOT (v_gate ->> 'can_finalize')::boolean THEN
        PERFORM immo_raise('compliance_blocked', 'Die Rechtsprüfung verhindert den Versand: bitte die gemeldeten Punkte beheben oder die Abweichungen bestätigen',
                           jsonb_build_object('blocking', v_gate -> 'blocking', 'warning_open', v_gate -> 'warning_open'));
    END IF;
    UPDATE rent_increase_recipients_immo SET sent_on = COALESCE(p_sent_on, CURRENT_DATE) WHERE rent_increase_id = p_increase;
    UPDATE rent_increases_immo SET status_code = 'sent', dispatched_on = COALESCE(p_sent_on, CURRENT_DATE) WHERE id = p_increase;
    -- bekannte Zugänge (z. B. persönliche Übergabe) je Mieter: [{party_id, received_on}]
    IF jsonb_typeof(p_received) = 'array' THEN
        FOR r IN SELECT value FROM jsonb_array_elements(p_received) LOOP
            UPDATE rent_increase_recipients_immo SET received_on = (r ->> 'received_on')::date, delivery_note = COALESCE(r ->> 'delivery_note', delivery_note)
             WHERE rent_increase_id = p_increase AND party_id = (r ->> 'party_id')::integer;
        END LOOP;
    END IF;
    PERFORM immo_p2_ri_deadlines(p_increase);
    PERFORM immo_p2_ri_set_receipt(p_increase);
    PERFORM immo_process_signal('rent_increase.sent', 'rent_increase', p_increase, jsonb_build_object('contract_id', v.contract_id));
    RETURN immo_ok(jsonb_build_object('rent_increase_id', p_increase, 'status_code', (SELECT status_code FROM rent_increases_immo WHERE id = p_increase), 'gate', v_gate));
END
$$;

-- Zugang und Zustimmung je Mieter erfassen; p_status given, refused oder revoked
CREATE OR REPLACE FUNCTION immo_rent_increase_consent(p_increase integer, p_party integer, p_status text DEFAULT 'given', p_on date DEFAULT CURRENT_DATE, p_amount numeric DEFAULT NULL, p_received_on date DEFAULT NULL, p_note text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v      rent_increases_immo%ROWTYPE := immo_p2_ri(p_increase);
    v_n    integer;
    v_giv  integer;
    v_ref  integer;
    v_new  text;
    v_amt  numeric;
BEGIN
    IF v.status_code NOT IN ('sent', 'delivered', 'partially_consented', 'refused', 'lapsed', 'consented') THEN
        PERFORM immo_raise('rent_increase_status', 'Zustimmung kann erst nach dem Versand erfasst werden', jsonb_build_object('status_code', v.status_code));
    END IF;
    IF p_status NOT IN ('given', 'refused', 'revoked', 'requested') THEN PERFORM immo_raise('param', 'Unbekannter Zustimmungsstatus', jsonb_build_object('status', p_status)); END IF;
    -- Eine Zustimmung kann nur auf den verlangten oder einen niedrigeren Betrag lauten, nie auf mehr (sonst würde die Kappung umgangen)
    IF p_status = 'given' AND p_amount IS NOT NULL AND (p_amount <= 0 OR (v.requested_amount >= v.old_amount AND p_amount > v.requested_amount)) THEN
        PERFORM immo_raise('param', 'Der zugestimmte Betrag darf den verlangten Betrag nicht übersteigen', jsonb_build_object('amount', p_amount, 'requested_amount', v.requested_amount));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM rent_increase_recipients_immo WHERE rent_increase_id = p_increase AND party_id = p_party) THEN
        PERFORM immo_raise('recipient_unknown', 'Die Person ist kein Empfänger dieses Verlangens', jsonb_build_object('party_id', p_party));
    END IF;
    UPDATE rent_increase_recipients_immo
       SET received_on = COALESCE(p_received_on, received_on),
           consent_status_code = p_status,
           consent_on = CASE WHEN p_status = 'given' THEN COALESCE(p_on, CURRENT_DATE) ELSE consent_on END,
           consent_amount = CASE WHEN p_status = 'given' THEN COALESCE(p_amount, v.requested_amount) ELSE NULL END,
           note = COALESCE(p_note, note)
     WHERE rent_increase_id = p_increase AND party_id = p_party;
    PERFORM immo_p2_ri_set_receipt(p_increase);

    -- Gesamtstand: alle Mieter müssen zustimmen (Gesamtschuldner)
    SELECT count(*), count(*) FILTER (WHERE consent_status_code = 'given'), count(*) FILTER (WHERE consent_status_code = 'refused'),
           min(consent_amount) FILTER (WHERE consent_status_code = 'given')
      INTO v_n, v_giv, v_ref, v_amt FROM rent_increase_recipients_immo WHERE rent_increase_id = p_increase;
    v_new := CASE WHEN v_giv = v_n THEN 'consented' WHEN v_giv > 0 THEN 'partially_consented' WHEN v_ref > 0 THEN 'refused'
                  ELSE (SELECT status_code FROM rent_increases_immo WHERE id = p_increase) END;
    IF v_new = 'consented' AND v_amt IS NOT NULL THEN
        UPDATE rent_increases_immo SET status_code = v_new, approved_amount = v_amt, consent_received_on = COALESCE(p_on, CURRENT_DATE) WHERE id = p_increase;
    ELSE
        UPDATE rent_increases_immo SET status_code = v_new WHERE id = p_increase;
    END IF;
    IF v_new = 'consented' THEN
        PERFORM immo_process_signal('rent_increase.consented', 'rent_increase', p_increase, jsonb_build_object('contract_id', v.contract_id, 'approved_amount', v_amt));
    ELSIF v_new = 'refused' THEN
        PERFORM immo_process_signal('rent_increase.refused', 'rent_increase', p_increase, jsonb_build_object('contract_id', v.contract_id));
    END IF;
    RETURN immo_ok(jsonb_build_object('rent_increase_id', p_increase, 'status_code', v_new, 'recipients', v_n, 'consented', v_giv, 'refused', v_ref, 'approved_amount', v_amt));
END
$$;

-- Zustimmungsfrist abgelaufen ohne Antwort markieren (Schweigen ist keine Zustimmung)
CREATE OR REPLACE FUNCTION immo_rent_increase_lapse(p_as_of date DEFAULT CURRENT_DATE) RETURNS integer LANGUAGE plpgsql AS $$
DECLARE v_n integer;
BEGIN
    UPDATE rent_increases_immo ri SET status_code = 'lapsed'
     WHERE ri.status_code IN ('sent', 'delivered', 'partially_consented', 'refused') AND ri.consent_deadline IS NOT NULL AND ri.consent_deadline < COALESCE(p_as_of, CURRENT_DATE)
       AND EXISTS (SELECT 1 FROM increase_kinds_immo k WHERE k.code = ri.increase_kind_code AND k.needs_consent);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN v_n;
END
$$;

-- Anwenden: neue Vertragsposition ab effective_from, Vorgängerposition endet am Vortag
CREATE OR REPLACE FUNCTION immo_rent_increase_apply(p_increase integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v       rent_increases_immo%ROWTYPE;
    v_k     increase_kinds_immo%ROWTYPE;
    v_old   contract_items_immo%ROWTYPE;
    v_new   integer;
    v_amt   numeric;
    v_gate  jsonb;
    v_nb    integer;
BEGIN
    -- Zeile sperren: zwei gleichzeitige Aufrufe dürfen die Position nicht doppelt anlegen (der zweite sieht danach den Status "wirksam")
    PERFORM 1 FROM rent_increases_immo WHERE id = p_increase FOR UPDATE;
    v := immo_p2_ri(p_increase);
    SELECT * INTO v_k FROM increase_kinds_immo WHERE code = v.increase_kind_code;
    IF v.applied_at IS NOT NULL OR v.status_code = 'effective' THEN
        PERFORM immo_raise('already_applied', 'Die Erhöhung wurde bereits angewendet', jsonb_build_object('rent_increase_id', p_increase, 'resulting_item_id', v.resulting_item_id));
    END IF;
    IF v.status_code IN ('withdrawn', 'superseded', 'void') THEN
        PERFORM immo_raise('rent_increase_status', 'Das Verlangen ist zurückgezogen, ersetzt oder unwirksam', jsonb_build_object('status_code', v.status_code));
    END IF;
    IF v_k.needs_consent THEN
        IF v.status_code <> 'consented' THEN
            PERFORM immo_raise('not_consented', 'Es liegt nicht die Zustimmung aller Mieter vor (Schweigen gilt nicht als Zustimmung; bei Fristablauf Zustimmungsklage, § 558b Abs. 2 BGB)',
                               jsonb_build_object('status_code', v.status_code));
        END IF;
        v_amt := COALESCE(v.approved_amount, v.requested_amount);
    ELSE
        -- Erklärungsrechte (§ 559, § 560, Index) und Staffel: wirksam durch Zugang beziehungsweise Zeitablauf
        IF v.increase_kind_code <> 'step' AND v.status_code NOT IN ('delivered', 'sent', 'consented', 'approved') THEN
            PERFORM immo_raise('not_delivered', 'Die Erklärung ist noch nicht versandt', jsonb_build_object('status_code', v.status_code));
        END IF;
        IF v.increase_kind_code <> 'step' AND v.received_on IS NULL THEN
            PERFORM immo_raise('not_delivered', 'Der Zugang der Erklärung ist nicht erfasst', jsonb_build_object('rent_increase_id', p_increase));
        END IF;
        v_amt := COALESCE(v.approved_amount, v.requested_amount);
    END IF;
    IF v.effective_from IS NULL THEN PERFORM immo_raise('no_effective_from', 'Kein Wirksamkeitsdatum', jsonb_build_object('rent_increase_id', p_increase)); END IF;
    -- Sperrende Befunde verhindern das Anwenden (Tor wie beim Versand, ohne neuen Lauf zu erzwingen)
    v_nb := (immo_compliance_counts('rent_increase', p_increase) ->> 'blocking')::integer;
    IF v_nb > 0 THEN
        v_gate := immo_compliance_gate('rent_increase', p_increase);
        IF NOT (v_gate ->> 'can_finalize')::boolean THEN
            PERFORM immo_raise('findings_block', 'Das kann noch nicht übernommen werden: Die Rechtsprüfung hat Punkte gefunden, die zuerst behoben werden müssen', jsonb_build_object('blocking', v_gate -> 'blocking'));
        END IF;
    END IF;

    IF v.increase_kind_code = 'step' THEN
        -- Die geplante Position der Stufe tritt ein
        UPDATE contract_items_immo SET is_planned = false WHERE id = (SELECT s.contract_item_id FROM lease_steps_immo s WHERE s.id = v.lease_step_id) RETURNING id INTO v_new;
        IF v_new IS NULL THEN PERFORM immo_raise('step_item_missing', 'Zu dieser Stufe der Staffelmiete ist im Vertrag kein Betrag geplant', jsonb_build_object('lease_step_id', v.lease_step_id)); END IF;
    ELSE
        SELECT * INTO v_old FROM contract_items_immo i
         WHERE i.contract_id = v.contract_id AND i.item_type_code = v.item_type_code AND i.position_no = v.position_no AND NOT i.is_planned
           AND i.valid_from < v.effective_from AND (i.valid_to IS NULL OR i.valid_to >= v.effective_from - 1) ORDER BY i.valid_from DESC LIMIT 1;
        IF NOT FOUND THEN PERFORM immo_raise('no_rent', 'Im Vertrag gibt es keinen laufenden Betrag, der geändert werden könnte', jsonb_build_object('item_type_code', v.item_type_code)); END IF;
        UPDATE contract_items_immo SET valid_to = v.effective_from - 1 WHERE id = v_old.id;
        INSERT INTO contract_items_immo (contract_id, item_type_code, position_no, contract_object_id, label, calc_mode_code, quantity, unit_price, metric_type_code, percent_rate,
                percent_base_item_type_code, amount, amount_is_gross, tax_rate, tax_id, currency, interval_code, due_rule_code, due_day, first_due_month, settlement_kind_code,
                counts_as_net_cold_rent, pl_category_code, change_reason_code, agreed_on, notified_on, predecessor_item_id, is_planned, source_code, valid_from, valid_to)
        VALUES (v_old.contract_id, v_old.item_type_code, v_old.position_no, v_old.contract_object_id, v_old.label, v_old.calc_mode_code, NULL, NULL, v_old.metric_type_code, NULL,
                v_old.percent_base_item_type_code, v_amt, v_old.amount_is_gross, v_old.tax_rate, v_old.tax_id, v_old.currency, v_old.interval_code, v_old.due_rule_code, v_old.due_day,
                v_old.first_due_month, v_old.settlement_kind_code, v_old.counts_as_net_cold_rent, v_old.pl_category_code, COALESCE(v_k.change_reason_code, 'agreement'),
                v.consent_received_on, v.received_on, v_old.id, false, v_old.source_code, v.effective_from, NULL)
        RETURNING id INTO v_new;
        -- § 559: Betrag in das Kappungskonto (3 beziehungsweise 2 Euro je Quadratmeter in sechs Jahren)
        IF v.increase_kind_code = 'sec_559' THEN
            INSERT INTO modernization_cap_entries_immo (contract_id, cap_kind_code, rent_increase_id, area_m2, monthly_amount, per_m2_amount, valid_from, valid_to)
            VALUES (v.contract_id, 'sec_559_3a', p_increase, v.area_m2, v_amt - v_old.amount, CASE WHEN COALESCE(v.area_m2, 0) > 0 THEN (v_amt - v_old.amount) / v.area_m2 ELSE 0 END,
                    v.effective_from, immo_p2_add_months(v.effective_from, (immo_p4_preq('immo.559.cap_years', v.effective_from, NULL, immo_p2_region_of_contract(v.contract_id)) * 12)::integer) - 1);
        END IF;
    END IF;
    UPDATE rent_increases_immo SET status_code = 'effective', resulting_item_id = v_new, applied_at = now(), applied_by = immo_current_employee(), approved_amount = v_amt WHERE id = p_increase;
    UPDATE deadlines_immo SET status_code = 'done', done_on = CURRENT_DATE WHERE entity_type = 'rent_increase' AND entity_id = p_increase AND status_code = 'open' AND deadline_type_code IN ('rent_increase_consent', 'rent_increase_action');
    PERFORM immo_process_signal('rent_increase.effective', 'rent_increase', p_increase, jsonb_build_object('contract_id', v.contract_id, 'item_id', v_new, 'amount', v_amt));
    RETURN immo_ok(jsonb_build_object('rent_increase_id', p_increase, 'status_code', 'effective', 'resulting_item_id', v_new, 'amount', v_amt, 'valid_from', v.effective_from));
END
$$;

-- Zurückziehen eines Verlangens
CREATE OR REPLACE FUNCTION immo_rent_increase_withdraw(p_increase integer, p_reason text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v rent_increases_immo%ROWTYPE := immo_p2_ri(p_increase);
BEGIN
    IF v.status_code IN ('effective', 'withdrawn', 'superseded', 'void') THEN
        PERFORM immo_raise('rent_increase_status', 'Das Verlangen kann nicht mehr zurückgezogen werden', jsonb_build_object('status_code', v.status_code));
    END IF;
    UPDATE rent_increases_immo SET status_code = 'withdrawn', withdrawn_on = CURRENT_DATE, withdrawal_reason = p_reason WHERE id = p_increase;
    UPDATE deadlines_immo SET status_code = 'cancelled' WHERE entity_type = 'rent_increase' AND entity_id = p_increase AND status_code = 'open';
    RETURN immo_ok(jsonb_build_object('rent_increase_id', p_increase, 'status_code', 'withdrawn'));
END
$$;

-- Statusmaschine und Sperre: ab Versand sind Betrag, Termine und Begründung unveränderlich (Entwurf 10 (c), Trigger)
CREATE OR REPLACE FUNCTION immo_guard_rent_increase() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_sent boolean;
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.status_code NOT IN ('draft', 'calculated', 'approved', 'withdrawn', 'void') THEN
            PERFORM immo_raise('locked', 'Ein versandtes Verlangen kann nicht gelöscht werden', jsonb_build_object('rent_increase_id', OLD.id));
        END IF;
        RETURN OLD;
    END IF;
    SELECT s.is_sent INTO v_sent FROM increase_statuses_immo s WHERE s.code = OLD.status_code;
    IF COALESCE(v_sent, false) AND current_setting('oserp.allow_locked_write', true) IS DISTINCT FROM 'on' THEN
        IF NEW.old_amount IS DISTINCT FROM OLD.old_amount OR NEW.requested_amount IS DISTINCT FROM OLD.requested_amount
           OR NEW.justification_means_code IS DISTINCT FROM OLD.justification_means_code OR NEW.justification_text IS DISTINCT FROM OLD.justification_text
           OR NEW.contract_id IS DISTINCT FROM OLD.contract_id OR NEW.increase_kind_code IS DISTINCT FROM OLD.increase_kind_code
           OR NEW.item_type_code IS DISTINCT FROM OLD.item_type_code OR NEW.position_no IS DISTINCT FROM OLD.position_no THEN
            PERFORM immo_raise('locked', 'Ab dem Versand sind Betrag, Position und Begründung gesperrt', jsonb_build_object('rent_increase_id', OLD.id, 'status_code', OLD.status_code));
        END IF;
    END IF;
    RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS trg_rent_increases_immo_guard ON rent_increases_immo;
CREATE TRIGGER trg_rent_increases_immo_guard BEFORE UPDATE OR DELETE ON rent_increases_immo FOR EACH ROW EXECUTE FUNCTION immo_guard_rent_increase();

COMMENT ON FUNCTION immo_p2_tenants(integer, date) IS 'Immo P2: Mieter eines Vertrags am Tag (Hauptmieter und Mitmieter) als Empfänger eines Verlangens';
COMMENT ON FUNCTION immo_rent_increase_create(jsonb) IS 'Immo: legt einen Erhöhungsvorgang an (§ 558, § 559, Staffel, Index, § 560, Vereinbarung) mit Rechenweg, Fristen, Empfängern aller Mieter und Vergleichswohnungen';
COMMENT ON FUNCTION immo_p2_ri(integer) IS 'Immo P2: Erhöhungsvorgang lesen, sonst IMMO_RENT_INCREASE_NOT_FOUND';
COMMENT ON FUNCTION immo_p2_ri_status(integer, text) IS 'Immo P2: Status eines Erhöhungsvorgangs setzen';
COMMENT ON FUNCTION immo_rent_increase_check(integer) IS 'Immo: Rechtsprüfung eines Erhöhungsvorgangs (Wartefrist, Sperrfrist, Kappung, Begründungsmittel, Empfänger, Modellausschlüsse); ohne sperrende Befunde gilt der Entwurf als berechnet';
COMMENT ON FUNCTION immo_p2_ri_deadlines(integer) IS 'Immo P2: legt die Fristen (Zustimmung, Klage) eines versandten Verlangens als Fristen-Einträge an';
COMMENT ON FUNCTION immo_p2_ri_set_receipt(integer) IS 'Immo P2: hält den Zugang fest (letzter Zugang zählt) und rechnet die Fristen aus dem tatsächlichen Zugang neu';
COMMENT ON FUNCTION immo_rent_increase_send(integer, date, jsonb) IS 'Immo: Versand eines Verlangens nach dem Tor der Rechtsprüfung; setzt Status, Fristen und meldet das Ereignis rent_increase.sent';
COMMENT ON FUNCTION immo_rent_increase_consent(integer, integer, text, date, numeric, date, text) IS 'Immo: erfasst Zugang und Zustimmung je Mieter; erst alle Zustimmungen ergeben den Status zugestimmt (Ereignis rent_increase.consented)';
COMMENT ON FUNCTION immo_rent_increase_lapse(date) IS 'Immo: setzt Verlangen mit abgelaufener Zustimmungsfrist auf lapsed (Schweigen ist keine Zustimmung)';
COMMENT ON FUNCTION immo_rent_increase_apply(integer) IS 'Immo: wendet einen Erhöhungsvorgang an (neue Vertragsposition ab Wirksamkeit, Vorgängerposition endet am Vortag); Ereignis rent_increase.effective';
COMMENT ON FUNCTION immo_rent_increase_withdraw(integer, text) IS 'Immo: zieht ein Verlangen zurück und beendet seine Fristen';
COMMENT ON FUNCTION immo_guard_rent_increase() IS 'Trigger: ab Versand sind Betrag, Position und Begründung eines Verlangens gesperrt';
