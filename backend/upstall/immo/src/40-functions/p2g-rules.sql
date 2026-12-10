-- P2g: Prüfregeln der Verträge, Mieterhöhungen und Kündigungen (Gruppen RENT, CONTRACT, LEASE, NOTICE, RI)
-- Jede Regelfunktion hat die Form f(p_entity_id bigint, p_context jsonb) und liefert eine Liste von Befunden
-- (message, details, fingerprint_parts, optional severity_code, subject_entity_type, subject_entity_id).
-- Alle Rechtswerte kommen aus Rechtsparametern; was nicht prüfbar ist, wird nicht als bestanden ausgewiesen.

-- Befund bauen
CREATE OR REPLACE FUNCTION immo_p2_fi(p_message text, p_details jsonb DEFAULT NULL, p_fingerprint text DEFAULT NULL) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
    SELECT jsonb_strip_nulls(jsonb_build_object('message', p_message, 'details', p_details, 'fingerprint_parts', p_fingerprint))
$$;

-- Stichtag der Rechtswerte eines Verlangens: Wirksamkeit, sonst Versand, sonst Entwurf, sonst heute
CREATE OR REPLACE FUNCTION immo_p2_ri_date(r rent_increases_immo) RETURNS date LANGUAGE sql IMMUTABLE AS $$
    SELECT COALESCE(r.effective_from, r.requested_effective_from, r.dispatched_on, r.drafted_on, r.calculated_on, CURRENT_DATE)
$$;

-- Zugangstag eines Verlangens für die Fristrechnung
CREATE OR REPLACE FUNCTION immo_p2_ri_receipt(r rent_increases_immo) RETURNS date LANGUAGE sql IMMUTABLE AS $$
    SELECT COALESCE(r.received_on, r.dispatched_on, r.drafted_on, r.calculated_on, CURRENT_DATE)
$$;

-- Ein Verlangen, das nicht mehr offen ist, wird nicht mehr geprüft
CREATE OR REPLACE FUNCTION immo_p2_ri_open(r rent_increases_immo) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
    SELECT r.status_code NOT IN ('effective', 'withdrawn', 'superseded', 'void')
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Mieterhöhung nach § 558 BGB
-- ---------------------------------------------------------------------------------------------------------------------

-- Wartefrist: Wirksamkeit nicht vor Ablauf von 15 Monaten unveränderter Miete (§ 558 Abs. 1 Satz 1 BGB)
CREATE OR REPLACE FUNCTION immo_rule_rent_558_wait(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer); o jsonb; v_eff date := COALESCE(r.effective_from, r.requested_effective_from);
BEGIN
    IF r.increase_kind_code <> 'sec_558' OR NOT immo_p2_ri_open(r) OR v_eff IS NULL THEN RETURN '[]'::jsonb; END IF;
    o := immo_rent_increase_options(r.contract_id, immo_p2_ri_receipt(r));
    IF o ->> 'min_effective_from' IS NOT NULL AND v_eff < (o ->> 'min_effective_from')::date THEN
        RETURN jsonb_build_array(immo_p2_fi('Die Miete war am Wirksamkeitstag noch keine ' || (o ->> 'wait_months') || ' Monate unverändert; frühestens zum ' || to_char((o ->> 'min_effective_from')::date, 'DD.MM.YYYY'),
            jsonb_build_object('effective_from', v_eff, 'min_effective_from', o -> 'min_effective_from', 'anchor', o -> 'anchor', 'wait_months', o -> 'wait_months'), 'wait:' || v_eff));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Sperrfrist: Zugang nicht vor Ablauf eines Jahres nach der letzten Erhöhung mit Sperrwirkung
CREATE OR REPLACE FUNCTION immo_rule_rent_558_lock(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer); o jsonb; v_rec date := immo_p2_ri_receipt(r);
BEGIN
    IF r.increase_kind_code <> 'sec_558' OR NOT immo_p2_ri_open(r) THEN RETURN '[]'::jsonb; END IF;
    o := immo_rent_increase_options(r.contract_id, v_rec);
    IF o ->> 'lock_receipt_from' IS NOT NULL AND v_rec < (o ->> 'lock_receipt_from')::date THEN
        RETURN jsonb_build_array(immo_p2_fi('Die Sperrfrist läuft noch: Der Zugang ist frühestens am ' || to_char((o ->> 'lock_receipt_from')::date, 'DD.MM.YYYY') || ' zulässig',
            jsonb_build_object('receipt_on', v_rec, 'lock_receipt_from', o -> 'lock_receipt_from', 'last_lock_change', o -> 'last_lock_change', 'lock_months', o -> 'lock_months'), 'lock:' || v_rec));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Kappungsgrenze (§ 558 Abs. 3 BGB), je Wirksamkeitsdatum neu gerechnet
CREATE OR REPLACE FUNCTION immo_rule_rent_558_cap(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    r rent_increases_immo := immo_p2_ri(p_entity_id::integer);
    v_eff date := COALESCE(r.effective_from, r.requested_effective_from);
    v_unit integer; v_region text; cap jsonb; v_tol numeric;
BEGIN
    IF r.increase_kind_code <> 'sec_558' OR NOT immo_p2_ri_open(r) OR v_eff IS NULL OR r.requested_amount IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_unit := immo_p2_unit_of(r.contract_id, v_eff);
    v_region := immo_p2_region_of_contract(r.contract_id, v_eff);
    cap := immo_p2_cap_for(r.contract_id, v_eff, immo_p2_ri_receipt(r), v_unit, v_region);
    v_tol := COALESCE(immo_legal_num('immo.558.cap_tolerance_eur', v_region, v_eff), 0);
    IF r.requested_amount > immo_p2_pj_num(cap, 'cap_max') + v_tol THEN
        RETURN jsonb_build_array(immo_p2_fi('Die verlangte Miete ' || r.requested_amount || ' EUR übersteigt die Kappungsgrenze von ' || (cap ->> 'cap_max') || ' EUR (' || (cap ->> 'cap_pct') || ' Prozent in drei Jahren)',
            jsonb_build_object('requested_amount', r.requested_amount, 'cap_max', cap -> 'cap_max', 'cap_pct', cap -> 'cap_pct', 'base_rent', cap -> 'base_rent', 'base_date', cap -> 'base_date'), 'cap:' || r.requested_amount));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Obergrenze ortsübliche Vergleichsmiete (§ 558 Abs. 1 Satz 1 BGB)
CREATE OR REPLACE FUNCTION immo_rule_rent_558_over_comparative(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    r rent_increases_immo := immo_p2_ri(p_entity_id::integer);
    v_unit integer; comp jsonb; v_area numeric; v_vpm2 numeric; v_max numeric;
BEGIN
    IF r.increase_kind_code <> 'sec_558' OR NOT immo_p2_ri_open(r) OR r.requested_amount IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_unit := immo_p2_unit_of(r.contract_id, immo_p2_ri_date(r));
    comp := immo_comparative_rent_for(v_unit, immo_p2_ri_receipt(r));
    IF NOT COALESCE((comp ->> 'found')::boolean, false) THEN RETURN '[]'::jsonb; END IF;   -- keine Daten: die Regel COMPARABLES und JUSTIFICATION melden das
    v_area := COALESCE(r.area_m2, immo_p2_area(r.contract_id, immo_p2_ri_date(r)));
    v_vpm2 := COALESCE(immo_p2_pj_num(comp, 'per_m2_high'), immo_p2_pj_num(comp, 'per_m2_mid'), immo_p2_pj_num(comp, 'per_m2_low'));
    v_max := floor(v_vpm2 * v_area * 100) / 100;
    IF r.requested_amount > v_max THEN
        RETURN jsonb_build_array(immo_p2_fi('Die verlangte Miete ' || r.requested_amount || ' EUR liegt über der ortsüblichen Vergleichsmiete von ' || v_max || ' EUR',
            jsonb_build_object('requested_amount', r.requested_amount, 'comparative_max', v_max, 'per_m2', v_vpm2, 'area_m2', v_area), 'comp:' || r.requested_amount));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Begründungsmittel (§ 558a BGB): Pflicht, mit Angabe, worauf sich das Verlangen stützt
CREATE OR REPLACE FUNCTION immo_rule_rent_558_justification(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer);
BEGIN
    IF r.increase_kind_code <> 'sec_558' OR NOT immo_p2_ri_open(r) THEN RETURN '[]'::jsonb; END IF;
    IF r.justification_means_code IS NULL OR r.justification_means_code = 'none' THEN
        RETURN jsonb_build_array(immo_p2_fi('Das Verlangen hat kein Begründungsmittel (Mietspiegel, Mietdatenbank, Gutachten oder drei Vergleichswohnungen)', NULL, 'means_missing'));
    END IF;
    IF r.justification_means_code <> 'comparables' AND r.justification_ref IS NULL AND r.justification_text IS NULL THEN
        RETURN jsonb_build_array(immo_p2_fi('Zum Begründungsmittel fehlt die Fundstelle (Mietspiegel mit Feld, Datenbank, Gutachter)', jsonb_build_object('means', r.justification_means_code), 'means_ref'));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Vergleichswohnungen: mindestens drei, bestimmbar (§ 558a Abs. 2 Nr. 4 BGB)
CREATE OR REPLACE FUNCTION immo_rule_rent_558_comparables(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer); v_n integer; v_min integer;
BEGIN
    IF r.increase_kind_code <> 'sec_558' OR NOT immo_p2_ri_open(r) OR r.justification_means_code IS DISTINCT FROM 'comparables' THEN RETURN '[]'::jsonb; END IF;
    v_min := COALESCE(NULLIF(p_context #>> '{rule_params,min_comparables}', '')::integer, 3);
    SELECT count(*) INTO v_n FROM rent_increase_comparables_immo c WHERE c.rent_increase_id = r.id AND COALESCE(c.is_identifiable, true);
    IF v_n < v_min THEN
        RETURN jsonb_build_array(immo_p2_fi('Als Begründungsmittel sind mindestens ' || v_min || ' bestimmbare Vergleichswohnungen nötig, erfasst sind ' || v_n,
            jsonb_build_object('count', v_n, 'required', v_min), 'comparables:' || v_n));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Qualifizierter Mietspiegel: Angaben zum Mietspiegel sind auch dann mitzuteilen, wenn ein anderes Begründungsmittel gewählt wird (§ 558a Abs. 3 BGB)
CREATE OR REPLACE FUNCTION immo_rule_rent_558_qualified_data(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer); comp jsonb;
BEGIN
    IF r.increase_kind_code <> 'sec_558' OR NOT immo_p2_ri_open(r) THEN RETURN '[]'::jsonb; END IF;
    comp := immo_comparative_rent_for(immo_p2_unit_of(r.contract_id, immo_p2_ri_date(r)), immo_p2_ri_receipt(r));
    IF COALESCE((comp ->> 'found')::boolean, false) AND COALESCE((comp ->> 'is_qualified')::boolean, false)
       AND r.justification_means_code IS DISTINCT FROM 'rent_index_qualified' AND NOT COALESCE(r.qualified_data_provided, false) THEN
        RETURN jsonb_build_array(immo_p2_fi('Es gibt einen qualifizierten Mietspiegel; seine Angaben zur Wohnung sind im Verlangen mitzuteilen (§ 558a Abs. 3 BGB)',
            jsonb_build_object('comparative_rent_id', comp -> 'comparative_rent_id', 'means', r.justification_means_code), 'qualified'));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Alle Mieter müssen Empfänger sein (Mehrheit von Mietern)
CREATE OR REPLACE FUNCTION immo_rule_rent_558_all_tenants(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer); v_miss jsonb;
BEGIN
    IF NOT immo_p2_ri_open(r) OR r.increase_kind_code NOT IN ('sec_558', 'sec_559', 'sec_560_prepayment', 'sec_560_flat', 'agreement') THEN RETURN '[]'::jsonb; END IF;
    SELECT jsonb_agg(t.party_id) INTO v_miss FROM immo_p2_tenants(r.contract_id, immo_p2_ri_date(r)) t
     WHERE NOT EXISTS (SELECT 1 FROM rent_increase_recipients_immo x WHERE x.rent_increase_id = r.id AND x.contract_party_id = t.contract_party_id);
    IF v_miss IS NOT NULL THEN
        RETURN jsonb_build_array(immo_p2_fi('Das Verlangen muss an alle Mieter gehen; es fehlen Empfänger', jsonb_build_object('missing_party_ids', v_miss), 'tenants:' || v_miss::text));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Ausschluss durch Staffelmiete: während einer Staffel keine Erhöhung nach § 558 (§ 557a Abs. 2 Satz 2 BGB)
CREATE OR REPLACE FUNCTION immo_rule_rent_558_excluded_step(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer);
BEGIN
    IF r.increase_kind_code <> 'sec_558' OR NOT immo_p2_ri_open(r) THEN RETURN '[]'::jsonb; END IF;
    IF EXISTS (SELECT 1 FROM lease_steps_immo s WHERE s.contract_id = r.contract_id AND s.valid_from >= immo_p2_ri_date(r) - 1)
       OR EXISTS (SELECT 1 FROM lease_terms_immo t JOIN rent_models_immo m ON m.code = t.rent_model_code
                   WHERE t.contract_id = r.contract_id AND t.valid_from <= immo_p2_ri_date(r) AND (t.valid_to IS NULL OR t.valid_to >= immo_p2_ri_date(r)) AND m.code = 'graduated') THEN
        RETURN jsonb_build_array(immo_p2_fi('Der Vertrag hat eine Staffelmiete; eine Erhöhung nach § 558 BGB ist während der Staffel ausgeschlossen (§ 557a Abs. 2 Satz 2 BGB)', NULL, 'step'));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Ausschluss durch Indexmiete (§ 557b Abs. 2 BGB)
CREATE OR REPLACE FUNCTION immo_rule_rent_558_excluded_index(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer);
BEGIN
    IF r.increase_kind_code <> 'sec_558' OR NOT immo_p2_ri_open(r) THEN RETURN '[]'::jsonb; END IF;
    IF EXISTS (SELECT 1 FROM lease_index_clauses_immo k WHERE k.contract_id = r.contract_id AND k.valid_from <= immo_p2_ri_date(r) AND (k.valid_to IS NULL OR k.valid_to >= immo_p2_ri_date(r))) THEN
        RETURN jsonb_build_array(immo_p2_fi('Der Vertrag hat eine Indexklausel; eine Erhöhung nach § 558 BGB ist ausgeschlossen (§ 557b Abs. 2 BGB)', NULL, 'index'));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Vereinbarte Erhöhungssperre (Vereinbarung nach § 557 Abs. 3 BGB, z. B. Kündigungs- oder Erhöhungsausschluss)
CREATE OR REPLACE FUNCTION immo_rule_rent_558_excluded_restriction(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer); v_eff date := COALESCE(r.effective_from, r.requested_effective_from); v_x record;
BEGIN
    IF r.increase_kind_code <> 'sec_558' OR NOT immo_p2_ri_open(r) THEN RETURN '[]'::jsonb; END IF;
    FOR v_x IN SELECT lr.valid_from, lr.valid_to, rt.name FROM lease_restrictions_immo lr JOIN restriction_types_immo rt ON rt.code = lr.restriction_type_code
                WHERE lr.contract_id = r.contract_id AND rt.blocks_rent_increase AND (lr.valid_to IS NULL OR v_eff IS NULL OR lr.valid_to >= v_eff) AND (v_eff IS NULL OR lr.valid_from <= v_eff) LOOP
        RETURN jsonb_build_array(immo_p2_fi('Vereinbarte Sperre: ' || v_x.name || CASE WHEN v_x.valid_to IS NOT NULL THEN ' bis ' || to_char(v_x.valid_to, 'DD.MM.YYYY') ELSE ' ohne Ende' END,
            jsonb_build_object('valid_from', v_x.valid_from, 'valid_to', v_x.valid_to), 'restriction:' || COALESCE(v_x.valid_to::text, 'open')));
    END LOOP;
    RETURN '[]'::jsonb;
END
$$;

-- Preisgebundener Wohnraum: § 558 BGB gilt nicht
CREATE OR REPLACE FUNCTION immo_rule_rent_558_price_bound(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer); l leases_immo;
BEGIN
    IF r.increase_kind_code <> 'sec_558' OR NOT immo_p2_ri_open(r) THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO l FROM leases_immo WHERE contract_id = r.contract_id;
    IF COALESCE(l.is_price_bound, false) AND (l.price_bound_until IS NULL OR l.price_bound_until >= immo_p2_ri_date(r)) THEN
        RETURN jsonb_build_array(immo_p2_fi('Preisgebundener Wohnraum: die Miete richtet sich nach den Bindungen, nicht nach § 558 BGB', jsonb_build_object('price_bound_until', l.price_bound_until), 'price_bound'));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Schweigen ist keine Zustimmung: nach Ablauf der Zustimmungsfrist ohne Zustimmung bleibt nur die Klage (§ 558b Abs. 2 BGB)
CREATE OR REPLACE FUNCTION immo_rule_rent_558_silent_consent(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer);
BEGIN
    IF r.increase_kind_code <> 'sec_558' OR r.status_code NOT IN ('sent', 'delivered', 'partially_consented', 'refused', 'lapsed') THEN RETURN '[]'::jsonb; END IF;
    IF r.consent_deadline IS NOT NULL AND r.consent_deadline < CURRENT_DATE AND r.consent_received_on IS NULL THEN
        RETURN jsonb_build_array(immo_p2_fi('Die Zustimmungsfrist ist am ' || to_char(r.consent_deadline, 'DD.MM.YYYY') || ' abgelaufen; Schweigen gilt nicht als Zustimmung, die höhere Miete darf nur nach Klage auf Zustimmung (Frist bis ' || COALESCE(to_char(r.suit_deadline, 'DD.MM.YYYY'), 'offen') || ') gelten',
            jsonb_build_object('consent_deadline', r.consent_deadline, 'suit_deadline', r.suit_deadline), 'silent:' || r.consent_deadline));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Staffel und Index (§§ 557a, 557b BGB)
-- ---------------------------------------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_rule_rent_557a_step(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo; v_res jsonb := '[]'::jsonb; f jsonb;
BEGIN
    r := immo_p2_ri(p_entity_id::integer);
    IF r.increase_kind_code <> 'step' OR NOT immo_p2_ri_open(r) THEN RETURN '[]'::jsonb; END IF;
    FOR f IN SELECT e FROM jsonb_array_elements(immo_step_schedule(r.contract_id, immo_p2_ri_date(r)) -> 'findings') e WHERE e ->> 'severity' IN ('warn', 'warning') LOOP
        v_res := v_res || jsonb_build_array(immo_p2_fi(f ->> 'message', f, f ->> 'code' || ':' || COALESCE(f ->> 'step_no', '')));
    END LOOP;
    RETURN v_res;
END
$$;

-- Wohnraum mit Staffel: Kündigungsausschluss höchstens vier Jahre (§ 557a Abs. 3 BGB)
CREATE OR REPLACE FUNCTION immo_rule_rent_557a_termination_exclusion(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE c contracts_immo; v_max integer; v_years numeric;
BEGIN
    BEGIN
        c := immo_p2_contract(p_entity_id::integer);
    EXCEPTION WHEN OTHERS THEN
        c := immo_p2_contract((SELECT contract_id FROM rent_increases_immo WHERE id = p_entity_id));
    END;
    IF NOT EXISTS (SELECT 1 FROM lease_steps_immo s WHERE s.contract_id = c.id) OR c.min_term_until IS NULL
       OR NOT EXISTS (SELECT 1 FROM leases_immo l WHERE l.contract_id = c.id AND l.usage_class_code = 'residential') THEN RETURN '[]'::jsonb; END IF;
    v_max := immo_legal_num('immo.557a.max_termination_exclusion_years', immo_p2_region_of_contract(c.id), c.valid_from)::integer;
    v_years := (c.min_term_until - c.valid_from) / 365.25;
    IF v_max IS NOT NULL AND v_years > v_max THEN
        RETURN jsonb_build_array(immo_p2_fi('Bei Staffelmiete im Wohnraum ist ein Kündigungsausschluss nur bis ' || v_max || ' Jahre wirksam; vereinbart sind etwa ' || round(v_years, 1),
            jsonb_build_object('min_term_until', c.min_term_until, 'max_years', v_max), 'excl:' || c.min_term_until));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_rent_557b_index(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer); v jsonb; f jsonb; v_res jsonb := '[]'::jsonb;
BEGIN
    IF r.increase_kind_code <> 'index' OR NOT immo_p2_ri_open(r) OR r.lease_index_clause_id IS NULL THEN RETURN '[]'::jsonb; END IF;
    v := immo_index_rent(r.lease_index_clause_id, immo_p2_ri_receipt(r));
    IF v ->> 'new_value' IS NULL THEN
        v_res := v_res || jsonb_build_array(immo_p2_fi('Für den aktuellen Indexmonat liegt kein Wert vor; es wird nichts geschätzt', jsonb_build_object('series_code', v ->> 'series_code', 'new_month', v -> 'new_month'), 'index_missing'));
    ELSIF NOT COALESCE((v ->> 'threshold_reached')::boolean, false) THEN
        v_res := v_res || jsonb_build_array(immo_p2_fi('Die Schwelle der Indexklausel ist nicht erreicht', jsonb_build_object('change_pct', v -> 'change_pct', 'threshold', v -> 'threshold_value'), 'index_threshold'));
    END IF;
    IF r.requested_amount IS NOT NULL AND v ->> 'new_rent' IS NOT NULL AND r.requested_amount > immo_p2_pj_num(v, 'new_rent') THEN
        v_res := v_res || jsonb_build_array(immo_p2_fi('Die verlangte Miete übersteigt die Indexmiete von ' || (v ->> 'new_rent') || ' EUR', jsonb_build_object('requested_amount', r.requested_amount, 'index_rent', v -> 'new_rent'), 'index_over'));
    END IF;
    FOR f IN SELECT e FROM jsonb_array_elements(COALESCE(v -> 'findings', '[]'::jsonb)) e WHERE e ->> 'severity' IN ('warn', 'warning') LOOP
        v_res := v_res || jsonb_build_array(immo_p2_fi(f ->> 'message', f, 'ix:' || COALESCE(f ->> 'code', '')));
    END LOOP;
    RETURN v_res;
END
$$;

-- Gewerbe: Indexklausel nach Preisklauselgesetz, rechtliche Prüfung nötig
CREATE OR REPLACE FUNCTION immo_rule_rent_comm_index_prkg(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer); k lease_index_clauses_immo;
BEGIN
    IF r.increase_kind_code NOT IN ('index', 'commercial_review') OR NOT immo_p2_ri_open(r) THEN RETURN '[]'::jsonb; END IF;
    IF NOT EXISTS (SELECT 1 FROM leases_immo l WHERE l.contract_id = r.contract_id AND l.usage_class_code IS DISTINCT FROM 'residential') THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO k FROM lease_index_clauses_immo WHERE id = r.lease_index_clause_id;
    RETURN jsonb_build_array(immo_p2_fi('Indexklausel im Geschäftsraum: Wirksamkeit nach Preisklauselgesetz (Mindestlaufzeit, Genehmigungsfreiheit) und AGB-Kontrolle prüfen lassen',
        jsonb_build_object('clause_id', r.lease_index_clause_id, 'min_term_months', k.min_term_months, 'legal_review_on', k.legal_review_on), 'prkg'));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Modernisierung (§§ 559 bis 559e, 560 BGB)
-- ---------------------------------------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_p2_alloc(r rent_increases_immo) RETURNS modernization_allocations_immo LANGUAGE sql STABLE AS $$
    SELECT a.* FROM modernization_allocations_immo a WHERE a.id = r.modernization_allocation_id
$$;

CREATE OR REPLACE FUNCTION immo_rule_rent_559_cap(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer); a modernization_allocations_immo;
BEGIN
    IF r.increase_kind_code IS DISTINCT FROM 'sec_559' OR NOT immo_p2_ri_open(r) THEN RETURN '[]'::jsonb; END IF;
    a := immo_p2_alloc(r);
    IF a.id IS NULL THEN RETURN jsonb_build_array(immo_p2_fi('Zur Mieterhöhung wegen Modernisierung fehlt die Berechnung der Umlage', NULL, 'alloc_missing')); END IF;
    IF a.capped_monthly_increase IS NOT NULL AND r.increase_amount IS NOT NULL AND r.increase_amount > a.capped_monthly_increase + COALESCE(immo_legal_num('immo.558.cap_tolerance_eur', 'DE', immo_p2_ri_date(r)), 0) THEN
        RETURN jsonb_build_array(immo_p2_fi('Die Erhöhung ' || r.increase_amount || ' EUR übersteigt die Kappungsgrenze der Modernisierungsumlage von ' || a.capped_monthly_increase || ' EUR im Monat (§ 559 Abs. 3a BGB)',
            jsonb_build_object('increase_amount', r.increase_amount, 'capped_monthly_increase', a.capped_monthly_increase, 'cap_used_per_m2', a.cap_used_per_m2), 'cap559:' || r.increase_amount));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_rent_559_announcement(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer); a modernization_allocations_immo; m modernizations_immo; v_res jsonb := '[]'::jsonb; v_over numeric; v_delay integer;
BEGIN
    IF r.increase_kind_code <> 'sec_559' OR NOT immo_p2_ri_open(r) THEN RETURN '[]'::jsonb; END IF;
    a := immo_p2_alloc(r);
    IF a.id IS NULL THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO m FROM modernizations_immo WHERE id = a.modernization_id;
    IF m.announced_on IS NULL THEN
        v_res := v_res || jsonb_build_array(immo_p2_fi('Die Ankündigung der Modernisierung ist nicht erfasst (§ 555c BGB); ohne Ankündigung verschiebt sich die Wirksamkeit der Erhöhung (§ 559b Abs. 2 BGB)', jsonb_build_object('modernization_id', m.id), 'announce_missing'));
    END IF;
    v_over := immo_legal_num('immo.559b.overrun_pct', 'DE', immo_p2_ri_date(r));
    IF v_over IS NOT NULL AND COALESCE(a.overrun_pct, 0) > v_over THEN
        v_res := v_res || jsonb_build_array(immo_p2_fi('Die tatsächlichen Kosten liegen mehr als ' || v_over || ' Prozent über der Ankündigung: die Erhöhung wirkt später (§ 559b Abs. 2 Satz 2 BGB)', jsonb_build_object('overrun_pct', a.overrun_pct), 'overrun'));
    END IF;
    v_delay := immo_legal_num('immo.559b.delay_months', 'DE', immo_p2_ri_date(r))::integer;
    IF v_delay IS NOT NULL AND COALESCE(a.delayed_months, 0) > v_delay THEN
        v_res := v_res || jsonb_build_array(immo_p2_fi('Die Arbeiten haben sich um mehr als ' || v_delay || ' Monate verzögert: die Erhöhung wirkt später (§ 559b Abs. 2 BGB)', jsonb_build_object('delayed_months', a.delayed_months), 'delay'));
    END IF;
    RETURN v_res;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_rent_559_maintenance_deduction(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer); a modernization_allocations_immo; m modernizations_immo;
BEGIN
    IF r.increase_kind_code <> 'sec_559' OR NOT immo_p2_ri_open(r) THEN RETURN '[]'::jsonb; END IF;
    a := immo_p2_alloc(r);
    IF a.id IS NULL THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO m FROM modernizations_immo WHERE id = a.modernization_id;
    IF m.procedure_code = 'simplified' THEN RETURN '[]'::jsonb; END IF;   -- das vereinfachte Verfahren zieht pauschal ab
    IF m.maintenance_share_pct IS NULL AND m.maintenance_share_amount IS NULL AND a.maintenance_deduction IS NULL THEN
        RETURN jsonb_build_array(immo_p2_fi('Ein Anteil für ersparte Instandhaltung ist nicht angegeben; er ist von den Kosten abzuziehen (§ 559 Abs. 2 BGB), auch wenn er null ist, mit Begründung',
            jsonb_build_object('modernization_id', m.id), 'maintenance'));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_rent_559c_simplified(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer); a modernization_allocations_immo; m modernizations_immo; v_max numeric; v_block integer;
BEGIN
    IF r.increase_kind_code <> 'sec_559' OR NOT immo_p2_ri_open(r) THEN RETURN '[]'::jsonb; END IF;
    a := immo_p2_alloc(r);
    IF a.id IS NULL THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO m FROM modernizations_immo WHERE id = a.modernization_id;
    IF m.procedure_code IS DISTINCT FROM 'simplified' THEN RETURN '[]'::jsonb; END IF;
    v_max := immo_legal_num('immo.559c.max_cost', 'DE', immo_p2_ri_date(r));
    IF v_max IS NOT NULL AND COALESCE(m.total_cost, 0) > v_max THEN
        RETURN jsonb_build_array(immo_p2_fi('Das vereinfachte Verfahren gilt nur bis ' || v_max || ' EUR Kosten; erfasst sind ' || m.total_cost, jsonb_build_object('total_cost', m.total_cost, 'max_cost', v_max), 'simplified_cost'));
    END IF;
    v_block := immo_legal_num('immo.559c.block_years', 'DE', immo_p2_ri_date(r))::integer;
    IF v_block IS NOT NULL AND EXISTS (SELECT 1 FROM rent_increases_immo x WHERE x.contract_id = r.contract_id AND x.id <> r.id AND x.increase_kind_code = 'sec_559' AND x.modernization_allocation_id IS NOT NULL
         AND x.status_code IN ('effective', 'consented') AND x.effective_from > immo_p2_add_months(immo_p2_ri_date(r), -12 * v_block)
         AND EXISTS (SELECT 1 FROM modernization_allocations_immo a2 JOIN modernizations_immo m2 ON m2.id = a2.modernization_id WHERE a2.id = x.modernization_allocation_id AND m2.procedure_code = 'simplified')) THEN
        RETURN jsonb_build_array(immo_p2_fi('Das vereinfachte Verfahren war innerhalb der letzten ' || v_block || ' Jahre schon einmal genutzt', jsonb_build_object('block_years', v_block), 'simplified_block'));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_rent_559e_heating(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer); a modernization_allocations_immo; m modernizations_immo;
BEGIN
    IF r.increase_kind_code <> 'sec_559' OR NOT immo_p2_ri_open(r) THEN RETURN '[]'::jsonb; END IF;
    a := immo_p2_alloc(r);
    IF a.id IS NULL THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO m FROM modernizations_immo WHERE id = a.modernization_id;
    IF m.procedure_code = 'heating_559e' OR m.modernization_type_code = 'heating_system' THEN
        RETURN jsonb_build_array(immo_p2_fi('Heizungsmodernisierung: die Umlage nach § 559e BGB mit den Rechtsparametern prüfen; die Formel ist noch nicht abschließend bestätigt',
            jsonb_build_object('procedure_code', m.procedure_code, 'rate_pct', immo_legal_num('immo.559e.rate_pct', 'DE', immo_p2_ri_date(r))), 'heating559e'));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_rent_560_prepayment(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer);
BEGIN
    IF r.increase_kind_code <> 'sec_560_prepayment' OR NOT immo_p2_ri_open(r) THEN RETURN '[]'::jsonb; END IF;
    IF r.settlement_id IS NULL THEN
        RETURN jsonb_build_array(immo_p2_fi('Die Anpassung der Vorauszahlung braucht eine Abrechnung als Grundlage (§ 560 Abs. 4 BGB)', NULL, 'prepay_settlement'));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM settlements_immo s WHERE s.id = r.settlement_id AND s.status_code IN ('final', 'delivered', 'sent')) THEN
        RETURN jsonb_build_array(immo_p2_fi('Die Abrechnung, auf die sich die Anpassung stützt, ist noch nicht festgeschrieben', jsonb_build_object('settlement_id', r.settlement_id), 'prepay_draft'));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Beobachtungsliste: Gesetzesänderungen, die Rechtsparameter berühren (Parameter mit Prüfbedarf)
CREATE OR REPLACE FUNCTION immo_rule_ri_reform_watch(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer); v_keys text[] := ARRAY['immo.558.cap_pct', 'immo.558.wait_months', 'immo.558.lock_months', 'immo.559.rate_pct', 'immo.559.cap_eur_m2']; v_k text; v_bad text[] := ARRAY[]::text[]; p jsonb;
BEGIN
    IF NOT immo_p2_ri_open(r) THEN RETURN '[]'::jsonb; END IF;
    FOREACH v_k IN ARRAY v_keys LOOP
        p := immo_legal_param(v_k, immo_p2_region_of_contract(r.contract_id, immo_p2_ri_date(r)), immo_p2_ri_date(r));
        IF COALESCE((p ->> 'needs_review')::boolean, false) THEN v_bad := v_bad || v_k; END IF;
    END LOOP;
    IF cardinality(v_bad) > 0 THEN
        RETURN jsonb_build_array(immo_p2_fi('Rechtsparameter mit Prüfbedarf werden verwendet: ' || array_to_string(v_bad, ', ') || '; Gesetzeslage vor dem Versand prüfen', jsonb_build_object('keys', to_jsonb(v_bad)), array_to_string(v_bad, ',')));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Mietpreisbremse bei Mieterhöhung: Obergrenze Vergleichsmiete plus Satz, Ausnahmen (§§ 556d bis 556f BGB)
CREATE OR REPLACE FUNCTION immo_rule_lease_rent_cap_556d(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r rent_increases_immo := immo_p2_ri(p_entity_id::integer); l leases_immo; v_pct numeric; v_area numeric; v_lim numeric;
BEGIN
    IF NOT immo_p2_ri_open(r) OR r.requested_amount IS NULL THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO l FROM leases_immo WHERE contract_id = r.contract_id;
    IF NOT COALESCE(l.rent_cap_applicable, false) OR l.rent_cap_exemption_code IS NOT NULL OR l.rent_cap_reference_per_m2 IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_pct := immo_legal_num('immo.556d.cap_pct_over_comparative', immo_p2_region_of_contract(r.contract_id, immo_p2_ri_date(r)), immo_p2_ri_date(r));
    v_area := COALESCE(r.area_m2, immo_p2_area(r.contract_id, immo_p2_ri_date(r)));
    IF v_pct IS NULL OR v_area IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_lim := round(l.rent_cap_reference_per_m2 * (1 + v_pct / 100) * v_area, 2);
    IF r.requested_amount > v_lim THEN
        RETURN jsonb_build_array(immo_p2_fi('Die Wohnung unterliegt der Mietpreisbremse; die verlangte Miete übersteigt Vergleichsmiete plus ' || v_pct || ' Prozent (' || v_lim || ' EUR), ohne Ausnahme nicht zulässig',
            jsonb_build_object('requested_amount', r.requested_amount, 'limit', v_lim, 'reference_per_m2', l.rent_cap_reference_per_m2), 'cap556d:' || r.requested_amount));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Vertrag (Entität contract)
-- ---------------------------------------------------------------------------------------------------------------------

-- Zeitmietvertrag im Wohnraum: Befristungsgrund (§ 575 BGB) bei Vertragsschluss mitgeteilt
CREATE OR REPLACE FUNCTION immo_rule_contract_term_575(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE c contracts_immo := immo_p2_contract(p_entity_id::integer); l leases_immo; v_res jsonb := '[]'::jsonb;
BEGIN
    SELECT * INTO l FROM leases_immo WHERE contract_id = c.id;
    IF c.term_type_code IS DISTINCT FROM 'fixed_term' OR l.usage_class_code IS DISTINCT FROM 'residential' THEN RETURN '[]'::jsonb; END IF;
    IF c.valid_to IS NULL THEN v_res := v_res || jsonb_build_array(immo_p2_fi('Befristeter Wohnraumvertrag ohne Ende', NULL, 'term_end')); END IF;
    IF l.term_reason_code IS NULL THEN
        v_res := v_res || jsonb_build_array(immo_p2_fi('Befristeter Wohnraumvertrag ohne Befristungsgrund: nach § 575 BGB gilt er als unbefristet', NULL, 'term_reason'));
    ELSIF l.term_reason_declared_on IS NULL OR (c.signed_on IS NOT NULL AND l.term_reason_declared_on > c.signed_on) THEN
        v_res := v_res || jsonb_build_array(immo_p2_fi('Der Befristungsgrund muss bei Vertragsschluss schriftlich mitgeteilt sein (§ 575 Abs. 1 BGB); Datum der Mitteilung fehlt oder liegt danach',
            jsonb_build_object('signed_on', c.signed_on, 'declared_on', l.term_reason_declared_on), 'term_declared'));
    END IF;
    RETURN v_res;
END
$$;

-- Kaution: Höchstgrenze drei Monatsmieten ohne Nebenkosten (§ 551 Abs. 1 BGB)
CREATE OR REPLACE FUNCTION immo_rule_contract_deposit_max(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE d deposits_immo; v_res jsonb := '[]'::jsonb; v_cid integer := p_entity_id::integer;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM leases_immo l WHERE l.contract_id = v_cid AND l.usage_class_code = 'residential') THEN RETURN '[]'::jsonb; END IF;
    FOR d IN SELECT * FROM deposits_immo WHERE contract_id = v_cid AND status_code <> 'none_required' LOOP
        IF d.legal_max_amount IS NOT NULL AND d.amount_agreed > d.legal_max_amount THEN
            v_res := v_res || jsonb_build_array(immo_p2_fi('Die Kaution von ' || immo_fmt_money(d.amount_agreed) || ' bei ' || immo_label_contract(v_cid) || ' übersteigt die Höchstgrenze von ' || immo_fmt_money(d.legal_max_amount) || ' (§ 551 Abs. 1 BGB); der übersteigende Teil ist unwirksam',
                jsonb_build_object('deposit_id', d.id, 'amount_agreed', d.amount_agreed, 'legal_max_amount', d.legal_max_amount), 'max:' || d.id));
        END IF;
    END LOOP;
    RETURN v_res;
END
$$;

-- Kaution: höchstens drei gleiche Monatsraten, die erste mit Beginn des Mietverhältnisses (§ 551 Abs. 2 BGB)
CREATE OR REPLACE FUNCTION immo_rule_contract_deposit_installments(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE d deposits_immo; v_res jsonb := '[]'::jsonb; v_cid integer := p_entity_id::integer; v_max integer; c contracts_immo := immo_p2_contract(p_entity_id::integer); v_first date;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM leases_immo l WHERE l.contract_id = v_cid AND l.usage_class_code = 'residential') THEN RETURN '[]'::jsonb; END IF;
    v_max := immo_legal_num('immo.551.max_installments', immo_p2_region_of_contract(v_cid), c.valid_from)::integer;
    FOR d IN SELECT * FROM deposits_immo WHERE contract_id = v_cid AND status_code <> 'none_required' LOOP
        SELECT min(due_on) INTO v_first FROM deposit_installments_immo WHERE deposit_id = d.id;
        IF v_max IS NOT NULL AND COALESCE(d.installments_count, 1) > v_max THEN
            v_res := v_res || jsonb_build_array(immo_p2_fi('Die Kaution ist in ' || d.installments_count || ' Raten vereinbart; zulässig sind höchstens ' || v_max || ' (§ 551 Abs. 2 BGB)', jsonb_build_object('deposit_id', d.id, 'max', v_max), 'inst:' || d.id));
        END IF;
        IF v_first IS NOT NULL AND v_first > c.valid_from + 31 THEN
            v_res := v_res || jsonb_build_array(immo_p2_fi('Die erste Kautionsrate muss mit Beginn des Mietverhältnisses fällig sein', jsonb_build_object('deposit_id', d.id, 'first_due', v_first), 'first:' || d.id));
        END IF;
    END LOOP;
    RETURN v_res;
END
$$;

-- Kaution: getrennt vom Vermögen des Vermieters anlegen (§ 551 Abs. 3 BGB)
CREATE OR REPLACE FUNCTION immo_rule_contract_deposit_separate(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE d deposits_immo; v_res jsonb := '[]'::jsonb; v_cid integer := p_entity_id::integer;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM leases_immo l WHERE l.contract_id = v_cid AND l.usage_class_code = 'residential') THEN RETURN '[]'::jsonb; END IF;
    FOR d IN SELECT dd.* FROM deposits_immo dd JOIN deposit_kinds_immo k ON k.code = dd.deposit_kind_code
              WHERE dd.contract_id = v_cid AND dd.status_code IN ('partially_paid', 'paid', 'partially_returned') AND dd.deposit_account_id IS NULL AND dd.account_note IS NULL
                AND dd.deposit_kind_code = 'cash' LOOP
        v_res := v_res || jsonb_build_array(immo_p2_fi('Die Barkaution ist gezahlt, aber ein getrenntes Kautionskonto ist nicht erfasst (§ 551 Abs. 3 BGB)', jsonb_build_object('deposit_id', d.id), 'sep:' || d.id));
    END LOOP;
    RETURN v_res;
END
$$;

-- Kaution: nach Vertragsende abrechnen und zurückzahlen (Frist nach Einstellung)
CREATE OR REPLACE FUNCTION immo_rule_contract_deposit_return(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE c contracts_immo := immo_p2_contract(p_entity_id::integer); d deposits_immo; v_res jsonb := '[]'::jsonb; v_m integer := COALESCE(NULLIF(immo_setting('deposit_return_months'), '')::integer, 6); s jsonb;
BEGIN
    IF c.valid_to IS NULL OR c.valid_to >= CURRENT_DATE THEN RETURN '[]'::jsonb; END IF;
    FOR d IN SELECT * FROM deposits_immo WHERE contract_id = c.id AND status_code NOT IN ('none_required', 'closed', 'returned') AND final_statement_on IS NULL LOOP
        s := immo_deposit_status(d.id, CURRENT_DATE);
        IF immo_p2_pj_num(s, 'balance') > 0 AND immo_p2_add_months(c.valid_to, v_m) < CURRENT_DATE THEN
            v_res := v_res || jsonb_build_array(immo_p2_fi('Der Vertrag endete am ' || to_char(c.valid_to, 'DD.MM.YYYY') || '; die Kaution von ' || (s ->> 'balance') || ' EUR ist noch nicht abgerechnet',
                jsonb_build_object('deposit_id', d.id, 'balance', s -> 'balance', 'limitation_ends_on', s -> 'limitation_ends_on'), 'ret:' || d.id));
        END IF;
    END LOOP;
    RETURN v_res;
END
$$;

-- Schriftform bei Verträgen über ein Jahr (§ 550 BGB): ohne unterschriebenen Vertrag gilt er als unbefristet
CREATE OR REPLACE FUNCTION immo_rule_contract_550_form(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE c contracts_immo := immo_p2_contract(p_entity_id::integer);
BEGIN
    IF c.term_type_code IS NULL OR c.term_type_code NOT IN ('fixed_term', 'min_term_then_open') OR c.status_code NOT IN ('active', 'terminated', 'offered') OR c.signed_on IS NOT NULL THEN RETURN '[]'::jsonb; END IF;
    IF c.valid_to IS NULL AND c.min_term_until IS NULL THEN RETURN '[]'::jsonb; END IF;
    RETURN jsonb_build_array(immo_p2_fi('Befristeter Vertrag ohne Datum der Unterschrift: bei einer Laufzeit über ein Jahr verlangt § 550 BGB die Schriftform, sonst gilt er als unbefristet',
        jsonb_build_object('valid_from', c.valid_from, 'valid_to', c.valid_to, 'min_term_until', c.min_term_until), 'form550'));
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_contract_start_unsure(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE c contracts_immo := immo_p2_contract(p_entity_id::integer);
BEGIN
    IF COALESCE(c.valid_from_unsure, false) THEN
        RETURN jsonb_build_array(immo_p2_fi('Der Vertragsbeginn ist als unsicher gekennzeichnet; Fristen, Wartefrist und Kappungsgrenze beruhen auf diesem Datum', jsonb_build_object('valid_from', c.valid_from), 'start_unsure'));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Überschneidung: dieselbe Einheit ist im selben Zeitraum nicht an zwei Verträge vermietet
CREATE OR REPLACE FUNCTION immo_rule_lease_overlap(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE c contracts_immo := immo_p2_contract(p_entity_id::integer); v_x record; v_res jsonb := '[]'::jsonb;
BEGIN
    IF c.status_code IN ('cancelled') THEN RETURN '[]'::jsonb; END IF;
    FOR v_x IN
        SELECT DISTINCT o2.contract_id AS other_id, o1.unit_id FROM contract_objects_immo o1
          JOIN contract_objects_immo o2 ON o2.unit_id = o1.unit_id AND o2.contract_id <> o1.contract_id AND COALESCE(o2.is_exclusive, true)
          JOIN contracts_immo c2 ON c2.id = o2.contract_id AND c2.status_code NOT IN ('cancelled', 'draft', 'offered')
          JOIN contract_types_immo t2 ON t2.code = c2.contract_type_code AND t2.family_code = 'lease' AND t2.direction_code = 'income'
         WHERE o1.contract_id = c.id AND o1.unit_id IS NOT NULL AND COALESCE(o1.is_exclusive, true)
           AND o1.valid_from <= COALESCE(o2.valid_to, 'infinity'::date) AND o2.valid_from <= COALESCE(o1.valid_to, 'infinity'::date)
           AND c.valid_from <= COALESCE(c2.valid_to, 'infinity'::date) AND c2.valid_from <= COALESCE(c.valid_to, 'infinity'::date)
           AND EXISTS (SELECT 1 FROM contract_types_immo t1 WHERE t1.code = c.contract_type_code AND t1.direction_code = 'income' AND t1.family_code = 'lease')
    LOOP
        v_res := v_res || jsonb_build_array(immo_p2_fi('Die Einheit ' || immo_label_unit(v_x.unit_id) || ' ist im selben Zeitraum auch durch ' || immo_label_contract(v_x.other_id) || ' vermietet (' || immo_label_contract(c.id) || ')', jsonb_build_object('other_contract_id', v_x.other_id, 'unit_id', v_x.unit_id), 'overlap:' || v_x.other_id));
    END LOOP;
    RETURN v_res;
END
$$;

-- Umsatzsteuer-Option (§ 9 UStG): nur bei Geschäftsraum an Unternehmer, nicht bei Wohnraum
CREATE OR REPLACE FUNCTION immo_rule_lease_vat_option(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE c contracts_immo := immo_p2_contract(p_entity_id::integer); l leases_immo; t lease_terms_immo; v_res jsonb := '[]'::jsonb;
BEGIN
    SELECT * INTO l FROM leases_immo WHERE contract_id = c.id;
    SELECT * INTO t FROM lease_terms_immo WHERE contract_id = c.id AND valid_from <= CURRENT_DATE AND (valid_to IS NULL OR valid_to >= CURRENT_DATE) ORDER BY valid_from DESC LIMIT 1;
    IF COALESCE(c.vat_option, false) AND l.usage_class_code = 'residential' THEN
        v_res := v_res || jsonb_build_array(immo_p2_fi('Die Option zur Umsatzsteuer ist bei Wohnraum nicht möglich (§ 9 Abs. 2 UStG)', NULL, 'vat_residential'));
    END IF;
    IF COALESCE(c.vat_option, false) AND l.usage_class_code IS DISTINCT FROM 'residential' AND t.id IS NOT NULL AND t.vat_option_declared_on IS NULL THEN
        v_res := v_res || jsonb_build_array(immo_p2_fi('Option zur Umsatzsteuer ohne Datum der Erklärung', jsonb_build_object('lease_terms_id', t.id), 'vat_declared'));
    END IF;
    IF NOT COALESCE(c.vat_option, false) AND t.id IS NOT NULL AND t.vat_rate IS NOT NULL AND t.vat_rate > 0 AND l.usage_class_code = 'residential' THEN
        v_res := v_res || jsonb_build_array(immo_p2_fi('Wohnraummiete mit Umsatzsteuersatz erfasst, aber ohne Option', jsonb_build_object('vat_rate', t.vat_rate), 'vat_rate'));
    END IF;
    RETURN v_res;
END
$$;

-- Heizkostenverordnung: Anteil der verbrauchsabhängigen Kosten in der gesetzlichen Spanne
CREATE OR REPLACE FUNCTION immo_rule_lease_heating_rule(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE c contracts_immo := immo_p2_contract(p_entity_id::integer); t lease_terms_immo; v_min numeric; v_max numeric;
BEGIN
    SELECT * INTO t FROM lease_terms_immo WHERE contract_id = c.id AND valid_from <= CURRENT_DATE AND (valid_to IS NULL OR valid_to >= CURRENT_DATE) ORDER BY valid_from DESC LIMIT 1;
    IF t.heating_consumption_pct IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_min := immo_legal_num('heating.heating_consumption_share_min', immo_p2_region_of_contract(c.id), CURRENT_DATE);
    v_max := immo_legal_num('heating.heating_consumption_share_max', immo_p2_region_of_contract(c.id), CURRENT_DATE);
    IF (v_min IS NOT NULL AND t.heating_consumption_pct < v_min) OR (v_max IS NOT NULL AND t.heating_consumption_pct > v_max) THEN
        RETURN jsonb_build_array(immo_p2_fi('Der vereinbarte Verbrauchsanteil der Heizkosten von ' || t.heating_consumption_pct || ' Prozent liegt außerhalb der Spanne von ' || v_min || ' bis ' || v_max || ' Prozent (Heizkostenverordnung)',
            jsonb_build_object('heating_consumption_pct', t.heating_consumption_pct, 'min', v_min, 'max', v_max), 'heat:' || t.heating_consumption_pct));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Mietpreisbremse bei Staffelmiete: jede Stufe muss die Grenze einhalten (§ 556g Abs. 1 BGB)
CREATE OR REPLACE FUNCTION immo_rule_rent_556d_step(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE c contracts_immo := immo_p2_contract(p_entity_id::integer); l leases_immo; v_pct numeric; v_area numeric; v_lim numeric; v_x record; v_res jsonb := '[]'::jsonb;
BEGIN
    SELECT * INTO l FROM leases_immo WHERE contract_id = c.id;
    IF NOT COALESCE(l.rent_cap_applicable, false) OR l.rent_cap_exemption_code IS NOT NULL THEN RETURN '[]'::jsonb; END IF;
    IF NOT EXISTS (SELECT 1 FROM lease_steps_immo WHERE contract_id = c.id) THEN RETURN '[]'::jsonb; END IF;
    v_pct := immo_legal_num('immo.556d.cap_pct_over_comparative', immo_p2_region_of_contract(c.id), c.valid_from);
    v_area := immo_p2_area(c.id, c.valid_from);
    IF l.rent_cap_reference_per_m2 IS NULL OR v_pct IS NULL OR v_area IS NULL THEN
        RETURN jsonb_build_array(immo_p2_fi('Mietpreisbremse mit Staffelmiete: Vergleichsmiete oder Fläche fehlen, die Stufen sind nicht prüfbar', NULL, 'step556d_nodata'));
    END IF;
    v_lim := round(l.rent_cap_reference_per_m2 * (1 + v_pct / 100) * v_area, 2);
    FOR v_x IN SELECT s.step_no, s.amount FROM lease_steps_immo s WHERE s.contract_id = c.id AND s.amount IS NOT NULL AND s.amount > v_lim ORDER BY s.step_no LOOP
        v_res := v_res || jsonb_build_array(immo_p2_fi('Staffelstufe ' || v_x.step_no || ' mit ' || v_x.amount || ' EUR übersteigt die Grenze der Mietpreisbremse von ' || v_lim || ' EUR', jsonb_build_object('step_no', v_x.step_no, 'limit', v_lim), 'step556d:' || v_x.step_no));
    END LOOP;
    RETURN v_res;
END
$$;

-- Vormiete (§ 556e BGB): Ausnahme von der Mietpreisbremse nur mit Angabe und Mitteilung der Vormiete
CREATE OR REPLACE FUNCTION immo_rule_rent_556e_previous(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE c contracts_immo := immo_p2_contract(p_entity_id::integer); l leases_immo;
BEGIN
    SELECT * INTO l FROM leases_immo WHERE contract_id = c.id;
    IF l.rent_cap_exemption_code IS DISTINCT FROM 'previous_rent' THEN RETURN '[]'::jsonb; END IF;
    IF l.previous_rent_net IS NULL OR l.previous_rent_disclosed_on IS NULL THEN
        RETURN jsonb_build_array(immo_p2_fi('Ausnahme Vormiete: die Vormiete und der Tag der Mitteilung an den Mieter sind nicht vollständig erfasst (§ 556g Abs. 1a BGB)', jsonb_build_object('previous_rent_net', l.previous_rent_net, 'disclosed_on', l.previous_rent_disclosed_on), 'prev'));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Kündigung (Entität termination)
-- ---------------------------------------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_p2_term_resid(t terminations_immo) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM leases_immo l WHERE l.contract_id = t.contract_id AND l.usage_class_code = 'residential')
$$;

-- Berechtigtes Interesse (§ 573 BGB): Kündigung des Vermieters im Wohnraum braucht einen Grund
CREATE OR REPLACE FUNCTION immo_rule_notice_573_reason(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE t terminations_immo := immo_p2_term(p_entity_id::integer); r termination_reasons_immo; v_res jsonb := '[]'::jsonb;
BEGIN
    IF t.side_code IS DISTINCT FROM 'lessor' OR t.termination_kind_code IS DISTINCT FROM 'ordinary' OR NOT immo_p2_term_resid(t) OR t.status_code IN ('withdrawn', 'void') THEN RETURN '[]'::jsonb; END IF;
    IF t.reason_code IS NULL THEN RETURN jsonb_build_array(immo_p2_fi('Die Kündigung des Vermieters im Wohnraum braucht einen berechtigten Grund (§ 573 BGB)', NULL, 'reason_missing')); END IF;
    SELECT * INTO r FROM termination_reasons_immo WHERE code = t.reason_code;
    IF r.side_code NOT IN ('lessor', 'both') THEN
        v_res := v_res || jsonb_build_array(immo_p2_fi('Der gewählte Grund ist kein Kündigungsgrund des Vermieters', jsonb_build_object('reason_code', t.reason_code), 'reason_side'));
    END IF;
    IF r.requires_reason_text AND t.reason_text IS NULL THEN
        v_res := v_res || jsonb_build_array(immo_p2_fi('Das Kündigungsschreiben muss den Grund ausführen (§ 573 Abs. 3 BGB); die Begründung fehlt', jsonb_build_object('reason_code', t.reason_code), 'reason_text'));
    END IF;
    IF t.reason_code = 'landlord_own_use' AND NOT EXISTS (SELECT 1 FROM termination_needs_immo n WHERE n.termination_id = t.id) THEN
        v_res := v_res || jsonb_build_array(immo_p2_fi('Eigenbedarf: Bedarfsperson und Alternativwohnungen sind nicht erfasst', NULL, 'own_use_need'));
    END IF;
    RETURN v_res;
END
$$;

-- Form: Schriftform (§ 568 BGB) bzw. die Form der Regel
CREATE OR REPLACE FUNCTION immo_rule_notice_568_form(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE t terminations_immo := immo_p2_term(p_entity_id::integer); v_exp text;
BEGIN
    IF t.status_code IN ('draft', 'withdrawn', 'void') OR t.termination_kind_code IN ('mutual', 'expiry') THEN RETURN '[]'::jsonb; END IF;
    SELECT COALESCE(n.form_code, 'written_form') INTO v_exp FROM notice_rules_immo n WHERE n.id = t.notice_rule_id;
    v_exp := COALESCE(v_exp, 'written_form');
    IF t.form_code IS NULL OR (t.form_code <> v_exp AND NOT (v_exp = 'text_form' AND t.form_code = 'written_form')) THEN
        RETURN jsonb_build_array(immo_p2_fi('Die Kündigung braucht die Form "' || v_exp || '" (§ 568 BGB); erfasst ist ' || COALESCE(t.form_code, 'keine Angabe'), jsonb_build_object('form_code', t.form_code, 'expected', v_exp), 'form:' || COALESCE(t.form_code, 'none')));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Frist: das gewünschte Ende darf nicht vor dem frühesten Termin liegen; ohne Termin ist die Kündigung nicht anwendbar
CREATE OR REPLACE FUNCTION immo_rule_notice_period(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE t terminations_immo := immo_p2_term(p_entity_id::integer);
BEGIN
    IF t.status_code IN ('draft', 'withdrawn', 'void') OR t.termination_kind_code IN ('mutual', 'expiry', 'extraordinary_immediate') THEN RETURN '[]'::jsonb; END IF;
    IF t.end_date IS NULL OR t.earliest_end IS NULL THEN
        RETURN jsonb_build_array(immo_p2_fi('Das Vertragsende ist nicht berechnet (Zugang oder Regel fehlt)', NULL, 'period_missing'));
    END IF;
    IF t.requested_end IS NOT NULL AND t.requested_end < t.earliest_end THEN
        RETURN jsonb_build_array(immo_p2_fi('Das gewünschte Ende ' || to_char(t.requested_end, 'DD.MM.YYYY') || ' liegt vor dem frühesten Termin ' || to_char(t.earliest_end, 'DD.MM.YYYY'),
            jsonb_build_object('requested_end', t.requested_end, 'earliest_end', t.earliest_end), 'period:' || t.requested_end));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Zugangsnachweis: der Zugang entscheidet über die Frist
CREATE OR REPLACE FUNCTION immo_rule_notice_receipt_proof(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE t terminations_immo := immo_p2_term(p_entity_id::integer);
BEGIN
    IF t.status_code IN ('draft', 'withdrawn', 'void') OR t.termination_kind_code IN ('mutual', 'expiry') THEN RETURN '[]'::jsonb; END IF;
    IF t.received_on IS NULL THEN
        RETURN jsonb_build_array(immo_p2_fi('Der Zugang der Kündigung ist nicht festgehalten; die Frist rechnet ab dem Zugang, nicht ab dem Absenden', jsonb_build_object('declared_on', t.declared_on, 'dispatched_on', t.dispatched_on), 'receipt_missing'));
    END IF;
    IF t.delivery_note IS NULL AND t.dispatch_id IS NULL THEN
        RETURN jsonb_build_array(immo_p2_fi('Für den Zugang am ' || to_char(t.received_on, 'DD.MM.YYYY') || ' liegt kein Nachweis vor (Zustellung, Einwurf, Empfangsbekenntnis)', jsonb_build_object('received_on', t.received_on), 'receipt_proof'));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Hinweis auf Widerspruch und Härte (§ 574b Abs. 2 BGB)
CREATE OR REPLACE FUNCTION immo_rule_notice_574_objection(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE t terminations_immo := immo_p2_term(p_entity_id::integer);
BEGIN
    IF t.side_code IS DISTINCT FROM 'lessor' OR t.termination_kind_code IS DISTINCT FROM 'ordinary' OR NOT immo_p2_term_resid(t) OR t.status_code IN ('withdrawn', 'void') THEN RETURN '[]'::jsonb; END IF;
    IF t.objection_notice_given IS NOT TRUE THEN
        RETURN jsonb_build_array(immo_p2_fi('Im Kündigungsschreiben fehlt der Hinweis auf die Möglichkeit des Widerspruchs, seine Form und Frist (§ 574b Abs. 2 BGB); der Mieter kann dann noch im ersten Termin des Räumungsrechtsstreits widersprechen', NULL, 'objection_notice'));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- Fristlose Kündigung: Abmahnung, Zahlungsverzug und Nachholfrist (§ 543 Abs. 3, § 569 Abs. 3 BGB)
CREATE OR REPLACE FUNCTION immo_rule_notice_569_cure(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE t terminations_immo := immo_p2_term(p_entity_id::integer); r termination_reasons_immo; v_res jsonb := '[]'::jsonb; v_m integer;
BEGIN
    IF t.termination_kind_code IS DISTINCT FROM 'extraordinary_immediate' OR t.status_code IN ('withdrawn', 'void') THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO r FROM termination_reasons_immo WHERE code = t.reason_code;
    IF COALESCE(r.requires_warning, false) AND t.warning_given_on IS NULL THEN
        v_res := v_res || jsonb_build_array(immo_p2_fi('Vor der fristlosen Kündigung ist abzumahnen (§ 543 Abs. 3 BGB); die Abmahnung ist nicht erfasst', NULL, 'warning_missing'));
    END IF;
    IF t.reason_code = 'arrears_immediate' THEN
        IF t.arrears_amount IS NULL THEN
            v_res := v_res || jsonb_build_array(immo_p2_fi('Zahlungsverzug: der Rückstand ist nicht beziffert', NULL, 'arrears_missing'));
        END IF;
        v_m := immo_legal_num('immo.569.cure_months', immo_p2_region_of_contract(t.contract_id), COALESCE(t.declared_on, CURRENT_DATE))::integer;
        IF t.arrears_cured_on IS NOT NULL THEN
            v_res := v_res || jsonb_build_array(immo_p2_fi('Der Rückstand wurde am ' || to_char(t.arrears_cured_on, 'DD.MM.YYYY') || ' ausgeglichen; innerhalb von ' || COALESCE(v_m::text, 'der gesetzlichen Zahl von') || ' Monaten nach Rechtshängigkeit des Räumungsanspruchs wird die fristlose Kündigung unwirksam (§ 569 Abs. 3 Nr. 2 BGB)',
                jsonb_build_object('arrears_cured_on', t.arrears_cured_on, 'cure_months', v_m), 'cured'));
        END IF;
    END IF;
    RETURN v_res;
END
$$;

-- Alle Vertragsparteien: die Kündigung geht an alle Mieter beziehungsweise wird von allen unterzeichnet
CREATE OR REPLACE FUNCTION immo_rule_notice_all_parties(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE t terminations_immo := immo_p2_term(p_entity_id::integer); v_on date := COALESCE(t.received_on, t.declared_on, CURRENT_DATE); v_miss jsonb; v_ids jsonb := COALESCE(t.extra -> 'party_ids', '[]'::jsonb);
BEGIN
    IF t.termination_kind_code IN ('mutual', 'expiry') OR t.status_code IN ('withdrawn', 'void') THEN RETURN '[]'::jsonb; END IF;
    SELECT jsonb_agg(x.party_id) INTO v_miss FROM immo_p2_tenants(t.contract_id, v_on) x WHERE NOT (v_ids @> to_jsonb(x.party_id));
    IF v_miss IS NOT NULL AND (SELECT count(*) FROM immo_p2_tenants(t.contract_id, v_on)) > 1 THEN
        RETURN jsonb_build_array(immo_p2_fi('Mehrere Mieter: ' || CASE WHEN t.side_code = 'lessor' THEN 'die Kündigung muss allen zugehen' ELSE 'die Kündigung muss von allen unterzeichnet sein' END || '; erfasst sind nicht alle',
            jsonb_build_object('missing_party_ids', v_miss), 'parties:' || v_miss::text));
    END IF;
    RETURN '[]'::jsonb;
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Kommentare
-- ---------------------------------------------------------------------------------------------------------------------

COMMENT ON FUNCTION immo_p2_fi(text, jsonb, text) IS 'Immo Regeln: baut einen Befund (Meldung, Einzelheiten, Fingerabdruck) im Format der Prüfmaschine';
COMMENT ON FUNCTION immo_p2_ri_date(rent_increases_immo) IS 'Immo Regeln: Stichtag der Rechtswerte eines Verlangens (Wirksamkeit, Versand, Entwurf, sonst heute)';
COMMENT ON FUNCTION immo_p2_ri_receipt(rent_increases_immo) IS 'Immo Regeln: Zugangstag eines Verlangens für die Fristrechnung';
COMMENT ON FUNCTION immo_p2_ri_open(rent_increases_immo) IS 'Immo Regeln: wahr, solange das Verlangen nicht wirksam, zurückgenommen oder ersetzt ist';
COMMENT ON FUNCTION immo_p2_alloc(rent_increases_immo) IS 'Immo Regeln: die Umlageberechnung zu einer Mieterhöhung wegen Modernisierung';
COMMENT ON FUNCTION immo_p2_term_resid(terminations_immo) IS 'Immo Regeln: wahr bei Kündigung eines Wohnraummietvertrags';
COMMENT ON FUNCTION immo_rule_rent_558_wait(bigint, jsonb) IS 'Regel RENT-558-WAIT: Wirksamkeit erst nach 15 Monaten unveränderter Miete (§ 558 Abs. 1 BGB)';
COMMENT ON FUNCTION immo_rule_rent_558_lock(bigint, jsonb) IS 'Regel RENT-558-LOCK: Zugang erst nach Ablauf der Sperrfrist von einem Jahr nach der letzten sperrenden Änderung';
COMMENT ON FUNCTION immo_rule_rent_558_cap(bigint, jsonb) IS 'Regel RENT-558-CAP: Kappungsgrenze 20 oder 15 Prozent in drei Jahren, je Wirksamkeitsdatum neu gerechnet (§ 558 Abs. 3 BGB)';
COMMENT ON FUNCTION immo_rule_rent_558_over_comparative(bigint, jsonb) IS 'Regel RENT-558-OVER-COMPARATIVE: verlangte Miete über der ortsüblichen Vergleichsmiete';
COMMENT ON FUNCTION immo_rule_rent_558_justification(bigint, jsonb) IS 'Regel RENT-558-JUSTIFICATION: Begründungsmittel und Fundstelle nach § 558a BGB';
COMMENT ON FUNCTION immo_rule_rent_558_comparables(bigint, jsonb) IS 'Regel RENT-558-COMPARABLES: mindestens drei bestimmbare Vergleichswohnungen als Begründungsmittel';
COMMENT ON FUNCTION immo_rule_rent_558_qualified_data(bigint, jsonb) IS 'Regel RENT-558-QUALIFIED-DATA: Angaben des qualifizierten Mietspiegels sind mitzuteilen (§ 558a Abs. 3 BGB)';
COMMENT ON FUNCTION immo_rule_rent_558_all_tenants(bigint, jsonb) IS 'Regel RENT-558-ALL-TENANTS: das Verlangen geht an alle Mieter';
COMMENT ON FUNCTION immo_rule_rent_558_excluded_step(bigint, jsonb) IS 'Regel RENT-558-EXCLUDED-STEP: keine Erhöhung nach § 558 während einer Staffelmiete';
COMMENT ON FUNCTION immo_rule_rent_558_excluded_index(bigint, jsonb) IS 'Regel RENT-558-EXCLUDED-INDEX: keine Erhöhung nach § 558 bei Indexmiete';
COMMENT ON FUNCTION immo_rule_rent_558_excluded_restriction(bigint, jsonb) IS 'Regel RENT-558-EXCLUDED-RESTRICTION: vereinbarte Erhöhungssperre';
COMMENT ON FUNCTION immo_rule_rent_558_price_bound(bigint, jsonb) IS 'Regel RENT-558-PRICE-BOUND: preisgebundener Wohnraum';
COMMENT ON FUNCTION immo_rule_rent_558_silent_consent(bigint, jsonb) IS 'Regel RENT-558-SILENT-CONSENT: Schweigen nach Ablauf der Zustimmungsfrist ist keine Zustimmung';
COMMENT ON FUNCTION immo_rule_rent_557a_step(bigint, jsonb) IS 'Regel RENT-557A-STEP: Staffelmiete mit Jahresabstand und Euro-Betrag (§ 557a BGB)';
COMMENT ON FUNCTION immo_rule_rent_557a_termination_exclusion(bigint, jsonb) IS 'Regel RENT-557A-TERMINATION-EXCLUSION: Kündigungsausschluss bei Staffel höchstens vier Jahre';
COMMENT ON FUNCTION immo_rule_rent_557b_index(bigint, jsonb) IS 'Regel RENT-557B-INDEX: Indexmonat vorhanden, Schwelle erreicht, Indexmiete nicht überschritten (§ 557b BGB)';
COMMENT ON FUNCTION immo_rule_rent_comm_index_prkg(bigint, jsonb) IS 'Regel RENT-COMM-INDEX-PRKG: Indexklausel im Geschäftsraum rechtlich prüfen (Preisklauselgesetz)';
COMMENT ON FUNCTION immo_rule_rent_559_cap(bigint, jsonb) IS 'Regel RENT-559-CAP: Kappungsgrenze der Modernisierungsumlage (§ 559 Abs. 3a BGB)';
COMMENT ON FUNCTION immo_rule_rent_559_announcement(bigint, jsonb) IS 'Regel RENT-559-ANNOUNCEMENT: Ankündigung, Kostenüberschreitung und Verzögerung (§§ 555c, 559b BGB)';
COMMENT ON FUNCTION immo_rule_rent_559_maintenance_deduction(bigint, jsonb) IS 'Regel RENT-559-MAINTENANCE-DEDUCTION: Abzug ersparter Instandhaltung (§ 559 Abs. 2 BGB)';
COMMENT ON FUNCTION immo_rule_rent_559c_simplified(bigint, jsonb) IS 'Regel RENT-559C-SIMPLIFIED: vereinfachtes Verfahren nur bis zur Kostengrenze und ohne Wiederholung in der Sperrzeit';
COMMENT ON FUNCTION immo_rule_rent_559e_heating(bigint, jsonb) IS 'Regel RENT-559E-HEATING: Hinweis auf die Umlage der Heizungsmodernisierung nach § 559e BGB';
COMMENT ON FUNCTION immo_rule_rent_560_prepayment(bigint, jsonb) IS 'Regel RENT-560-PREPAYMENT: Anpassung der Vorauszahlung braucht eine festgeschriebene Abrechnung (§ 560 Abs. 4 BGB)';
COMMENT ON FUNCTION immo_rule_ri_reform_watch(bigint, jsonb) IS 'Regel RI-REFORM-WATCH: Rechtsparameter mit Prüfbedarf werden verwendet';
COMMENT ON FUNCTION immo_rule_lease_rent_cap_556d(bigint, jsonb) IS 'Regel LEASE-RENT-CAP-556D: Mietpreisbremse bei verlangter Miete (§ 556d BGB)';
COMMENT ON FUNCTION immo_rule_contract_term_575(bigint, jsonb) IS 'Regel CONTRACT-TERM-575: Befristungsgrund im Wohnraummietvertrag (§ 575 BGB)';
COMMENT ON FUNCTION immo_rule_contract_deposit_max(bigint, jsonb) IS 'Regel CONTRACT-DEPOSIT-MAX: Kaution höchstens drei Monatsmieten (§ 551 Abs. 1 BGB)';
COMMENT ON FUNCTION immo_rule_contract_deposit_installments(bigint, jsonb) IS 'Regel CONTRACT-DEPOSIT-INSTALLMENTS: höchstens drei Raten, die erste bei Mietbeginn (§ 551 Abs. 2 BGB)';
COMMENT ON FUNCTION immo_rule_contract_deposit_separate(bigint, jsonb) IS 'Regel CONTRACT-DEPOSIT-SEPARATE: getrennte Anlage der Kaution (§ 551 Abs. 3 BGB)';
COMMENT ON FUNCTION immo_rule_contract_deposit_return(bigint, jsonb) IS 'Regel CONTRACT-DEPOSIT-RETURN: Kaution nach Vertragsende abrechnen';
COMMENT ON FUNCTION immo_rule_contract_550_form(bigint, jsonb) IS 'Regel CONTRACT-550-FORM: Schriftform bei Verträgen über ein Jahr (§ 550 BGB)';
COMMENT ON FUNCTION immo_rule_contract_start_unsure(bigint, jsonb) IS 'Regel CONTRACT-START-UNSURE: Vertragsbeginn als unsicher gekennzeichnet';
COMMENT ON FUNCTION immo_rule_lease_overlap(bigint, jsonb) IS 'Regel LEASE-OVERLAP: dieselbe Einheit im selben Zeitraum an zwei Verträge vermietet';
COMMENT ON FUNCTION immo_rule_lease_vat_option(bigint, jsonb) IS 'Regel LEASE-VAT-OPTION: Umsatzsteuer-Option nur bei Geschäftsraum (§ 9 UStG)';
COMMENT ON FUNCTION immo_rule_lease_heating_rule(bigint, jsonb) IS 'Regel LEASE-HEATING-RULE: Verbrauchsanteil der Heizkosten in der Spanne der Heizkostenverordnung';
COMMENT ON FUNCTION immo_rule_rent_556d_step(bigint, jsonb) IS 'Regel RENT-556D-STEP: Staffelstufen und Mietpreisbremse (§ 556g BGB)';
COMMENT ON FUNCTION immo_rule_rent_556e_previous(bigint, jsonb) IS 'Regel RENT-556E-PREVIOUS: Ausnahme Vormiete mit Angabe und Mitteilung (§ 556e BGB)';
COMMENT ON FUNCTION immo_rule_notice_573_reason(bigint, jsonb) IS 'Regel NOTICE-573-REASON: berechtigtes Interesse und Begründung der Vermieterkündigung (§ 573 BGB)';
COMMENT ON FUNCTION immo_rule_notice_568_form(bigint, jsonb) IS 'Regel NOTICE-568-FORM: Form der Kündigung (§ 568 BGB)';
COMMENT ON FUNCTION immo_rule_notice_period(bigint, jsonb) IS 'Regel NOTICE-PERIOD: gewünschtes Ende nicht vor dem frühesten Termin';
COMMENT ON FUNCTION immo_rule_notice_receipt_proof(bigint, jsonb) IS 'Regel NOTICE-RECEIPT-PROOF: Nachweis des Zugangs der Kündigung';
COMMENT ON FUNCTION immo_rule_notice_574_objection(bigint, jsonb) IS 'Regel NOTICE-574-OBJECTION: Hinweis auf Widerspruch und Härte (§ 574b BGB)';
COMMENT ON FUNCTION immo_rule_notice_569_cure(bigint, jsonb) IS 'Regel NOTICE-569-CURE: Abmahnung, Zahlungsrückstand und Schonfrist bei fristloser Kündigung (§§ 543, 569 BGB)';
COMMENT ON FUNCTION immo_rule_notice_all_parties(bigint, jsonb) IS 'Regel NOTICE-ALL-PARTIES: Kündigung an alle oder von allen Mietern';
