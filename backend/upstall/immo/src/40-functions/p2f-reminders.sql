-- P2f: Erinnerungen der Verträge und Mieten (A3) und Mietpotenzial je Einheit (I-011)
-- Die Erinnerungen werden berechnet, nicht gespeichert: Sobald der Vorgang erledigt ist (Mieterhöhung beantragt, Kündigung ausgesprochen,
-- Kaution abgerechnet, Staffel eingetreten), entfällt die Bedingung und damit die Erinnerung. Quellfunktionen im Vertrag von
-- immo_reminders_collect (p6d): f(p_as_of date, p_filter jsonb) liefert eine Liste von Objekten.

-- Verträge im Geltungsbereich des Filters: nur Einnahmenseite (Vermietung und Verpachtung), laufend oder gekündigt
CREATE OR REPLACE FUNCTION immo_p2_rem_scope(p_filter jsonb) RETURNS SETOF contracts_immo LANGUAGE plpgsql STABLE AS $$
BEGIN
    -- plpgsql statt sql: immo_pj_* stehen in p5 und werden erst zur Laufzeit gebunden (Bau in Namensreihenfolge)
    RETURN QUERY SELECT c.* FROM contracts_immo c JOIN contract_types_immo t ON t.code = c.contract_type_code
     WHERE t.family_code IN ('lease', 'land_lease') AND t.direction_code IN ('income', 'neutral')
       AND c.status_code IN ('active', 'terminated')
       AND (immo_pj_int(p_filter, 'owner_id') IS NULL OR c.owner_id = immo_pj_int(p_filter, 'owner_id'))
       AND (immo_pj_int(p_filter, 'contract_id') IS NULL OR c.id = immo_pj_int(p_filter, 'contract_id'))
       AND (immo_pj_text(p_filter, 'entity_type') IS DISTINCT FROM 'contract' OR immo_pj_int(p_filter, 'entity_id') IS NULL OR c.id = immo_pj_int(p_filter, 'entity_id'));
END
$$;

-- Erinnerung als Objekt im Vertrag der Sammelstelle
CREATE OR REPLACE FUNCTION immo_p2_rem_item(p_type text, p_contract contracts_immo, p_due date, p_priority text, p_amount numeric, p_text_key text, p_title text, p_params jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('entity_type', 'contract', 'entity_id', p_contract.id, 'reminder_type', p_type, 'due_on', p_due, 'priority', p_priority, 'amount', p_amount,
                              'text_key', p_text_key, 'title', p_title || ' (' || COALESCE(p_contract.contract_no, '#' || p_contract.id::text) || ')', 'owner_id', p_contract.owner_id,
                              'params', COALESCE(p_params, '{}'::jsonb) || jsonb_build_object('contract_id', p_contract.id),
                              'action', jsonb_build_object('route', 'immo-contract', 'entity_type', 'contract', 'entity_id', p_contract.id))
$$;

-- Vorlauf in Tagen: Angabe des Aufrufers (horizon_days), sonst Einstellung
CREATE OR REPLACE FUNCTION immo_p2_rem_horizon(p_filter jsonb, p_setting text) RETURNS integer LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN COALESCE(immo_pj_int(p_filter, 'horizon_days'), NULLIF(immo_setting(p_setting), '')::integer, 60);
END
$$;

-- Mieterhöhung nach § 558 BGB möglich: frühester Zugang liegt im Vorlauf, es gibt noch kein offenes Verlangen
CREATE OR REPLACE FUNCTION immo_due_rent_increase(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c   contracts_immo%ROWTYPE;
    o   jsonb;
    v_h integer := immo_p2_rem_horizon(p_filter, 'reminder_lead_days_rent');
    v_res jsonb := '[]'::jsonb;
BEGIN
    FOR c IN SELECT * FROM immo_p2_rem_scope(p_filter) x
              WHERE x.status_code = 'active' AND COALESCE((SELECT l.usage_class_code FROM leases_immo l WHERE l.contract_id = x.id), '') = 'residential'
                AND NOT EXISTS (SELECT 1 FROM rent_increases_immo r WHERE r.contract_id = x.id AND r.increase_kind_code = 'sec_558'
                                   AND r.status_code IN ('draft', 'calculated', 'approved', 'sent', 'delivered', 'partially_consented', 'consented')) LOOP
        BEGIN
            o := immo_p2_increase_options(c.id, p_as_of, NULL, false);
        EXCEPTION WHEN OTHERS THEN
            CONTINUE; -- Vertrag ohne Miete oder Fläche: keine Erinnerung berechenbar (sichtbar im Mietpotenzial als not_calculable)
        END;
        IF COALESCE((o ->> 'can_request')::boolean, false) AND (o ->> 'earliest_receipt')::date <= p_as_of + v_h AND COALESCE(immo_p2_pj_num(o, 'increase_amount'), 0) > 0 THEN
            v_res := v_res || jsonb_build_array(immo_p2_rem_item('rent_increase_possible', c, (o ->> 'earliest_receipt')::date, 'normal', immo_p2_pj_num(o, 'increase_amount'),
                'immo.reminder.rent_increase_possible', 'Mieterhöhung möglich',
                jsonb_build_object('current_rent', o -> 'current_rent', 'max_amount', o -> 'max_amount', 'increase_pct', o -> 'increase_pct', 'effective_from', o -> 'earliest_effective_from',
                                   'limit_reason_code', o -> 'limit_reason_code')));
        END IF;
    END LOOP;
    RETURN v_res;
END
$$;

-- Staffelstufe tritt im Vorlauf ein
CREATE OR REPLACE FUNCTION immo_due_rent_step(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c   contracts_immo%ROWTYPE;
    s   jsonb;
    v_h integer := immo_p2_rem_horizon(p_filter, 'reminder_lead_days_rent');
    v_res jsonb := '[]'::jsonb;
BEGIN
    FOR c IN SELECT x.* FROM immo_p2_rem_scope(p_filter) x WHERE EXISTS (SELECT 1 FROM lease_steps_immo st WHERE st.contract_id = x.id AND st.valid_from > p_as_of) LOOP
        FOR s IN SELECT e FROM jsonb_array_elements(immo_step_schedule(c.id, p_as_of) -> 'steps') e WHERE e ->> 'status' = 'planned' LOOP
            IF (s ->> 'valid_from')::date <= p_as_of + v_h THEN
                v_res := v_res || jsonb_build_array(immo_p2_rem_item('rent_step', c, (s ->> 'valid_from')::date, 'normal', immo_p2_pj_num(s, 'amount'), 'immo.reminder.rent_step', 'Staffelstufe',
                    jsonb_build_object('step_no', s -> 'step_no', 'amount', s -> 'amount', 'step_id', s -> 'step_id')));
            END IF;
        END LOOP;
    END LOOP;
    RETURN v_res;
END
$$;

-- Indexanpassung möglich: Schwelle erreicht, neue Miete höher, Wirksamkeit im Vorlauf, noch kein offenes Verlangen zur Klausel
CREATE OR REPLACE FUNCTION immo_due_rent_index(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c   contracts_immo%ROWTYPE;
    k   record;
    r   jsonb;
    v_h integer := immo_p2_rem_horizon(p_filter, 'reminder_lead_days_rent');
    v_res jsonb := '[]'::jsonb;
BEGIN
    FOR c IN SELECT x.* FROM immo_p2_rem_scope(p_filter) x WHERE x.status_code = 'active' LOOP
        FOR k IN SELECT id FROM lease_index_clauses_immo WHERE contract_id = c.id AND valid_from <= p_as_of AND (valid_to IS NULL OR valid_to >= p_as_of) LOOP
            IF EXISTS (SELECT 1 FROM rent_increases_immo ri WHERE ri.lease_index_clause_id = k.id AND ri.status_code IN ('draft', 'calculated', 'approved', 'sent', 'delivered', 'partially_consented', 'consented')) THEN CONTINUE; END IF;
            r := immo_index_rent(k.id, p_as_of);
            IF COALESCE((r ->> 'threshold_reached')::boolean, false) AND (r ->> 'new_rent') IS NOT NULL AND COALESCE(immo_p2_pj_num(r, 'increase_amount'), 0) > 0
               AND (r ->> 'effective_from')::date <= p_as_of + v_h THEN
                v_res := v_res || jsonb_build_array(immo_p2_rem_item('rent_index_due', c, (r ->> 'effective_from')::date, 'normal', immo_p2_pj_num(r, 'increase_amount'), 'immo.reminder.rent_index', 'Indexanpassung möglich',
                    jsonb_build_object('clause_id', k.id, 'change_pct', r -> 'change_pct', 'new_rent', r -> 'new_rent', 'current_rent', r -> 'current_rent', 'requires_legal_review', r -> 'requires_legal_review')));
            END IF;
        END LOOP;
    END LOOP;
    RETURN v_res;
END
$$;

-- Kündigungstermine: befristete und sich verlängernde Verträge (letzter Tag für die Kündigung zum Ablauf), Pacht und Geschäftsraum mit vertraglicher Frist
CREATE OR REPLACE FUNCTION immo_due_lease_notice(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c   contracts_immo%ROWTYPE;
    v_h integer := immo_p2_rem_horizon(p_filter, 'reminder_lead_days_lease');
    v_e date;
    v_last date;
    v_g integer;
    v_res jsonb := '[]'::jsonb;
    v_fam text;
    n   jsonb;
BEGIN
    FOR c IN SELECT x.* FROM immo_p2_rem_scope(p_filter) x WHERE x.status_code = 'active' AND x.notice_months IS NOT NULL LOOP
        SELECT t.family_code INTO v_fam FROM contract_types_immo t WHERE t.code = c.contract_type_code;
        v_e := NULL;
        IF c.term_type_code IN ('fixed_term', 'auto_renew') AND c.valid_to IS NOT NULL THEN
            v_e := c.valid_to;
            -- sich verlängernde Verträge: das Ende rückt um die Verlängerung nach, bis der Kündigungstag in der Zukunft liegt
            v_g := 0;
            WHILE c.term_type_code = 'auto_renew' AND c.renewal_months IS NOT NULL AND immo_p2_latest_receipt(v_e, c.notice_months) < p_as_of AND v_g < 100 LOOP
                v_e := immo_p2_last_of(immo_p2_add_months(v_e, c.renewal_months)); v_g := v_g + 1;
            END LOOP;
        ELSIF v_fam = 'land_lease' OR c.term_type_code = 'open_ended' THEN
            v_e := immo_p2_grid_next(immo_p2_last_of(p_as_of), COALESCE(c.notice_term_code, 'year_end'), c.notice_ref_month, c.notice_ref_day);
            v_g := 0;
            WHILE immo_p2_latest_receipt(v_e, c.notice_months) < p_as_of AND v_g < 60 LOOP
                v_e := immo_p2_grid_next(v_e + 1, COALESCE(c.notice_term_code, 'year_end'), c.notice_ref_month, c.notice_ref_day); v_g := v_g + 1;
            END LOOP;
        END IF;
        IF v_e IS NULL THEN CONTINUE; END IF;
        v_last := immo_p2_latest_receipt(v_e, c.notice_months);
        IF v_last >= p_as_of AND v_last <= p_as_of + v_h THEN
            v_res := v_res || jsonb_build_array(immo_p2_rem_item('termination_notice_date', c, v_last, 'high', NULL, 'immo.reminder.lease_notice',
                CASE WHEN v_fam = 'land_lease' THEN 'Letzter Kündigungstag Pacht' ELSE 'Letzter Kündigungstag' END,
                jsonb_build_object('contract_end', v_e, 'notice_months', c.notice_months, 'term_code', c.notice_term_code, 'family_code', v_fam)));
        END IF;
    END LOOP;
    -- Pacht auf unbestimmte Zeit ohne vertragliche Frist: es gilt § 584 BGB (Ende des Pachtjahres, Zugang bis zum dritten Werktag des letzten Halbjahres)
    FOR c IN SELECT x.* FROM immo_p2_rem_scope(p_filter) x JOIN contract_types_immo t ON t.code = x.contract_type_code AND t.family_code = 'land_lease'
              WHERE x.status_code = 'active' AND x.notice_months IS NULL AND COALESCE(x.term_type_code, 'open_ended') = 'open_ended' LOOP
        BEGIN
            n := immo_notice_date(c.id, 'both', p_as_of, 'ordinary');
        EXCEPTION WHEN OTHERS THEN
            CONTINUE;   -- keine Regel oder kein Pachtjahr berechenbar: keine Erinnerung
        END;
        v_last := (n ->> 'latest_receipt_for_end')::date;
        IF v_last IS NOT NULL AND v_last >= p_as_of AND v_last <= p_as_of + v_h THEN
            v_res := v_res || jsonb_build_array(immo_p2_rem_item('termination_notice_date', c, v_last, 'high', NULL, 'immo.reminder.lease_notice', 'Letzter Kündigungstag Pacht',
                jsonb_build_object('contract_end', n -> 'earliest_end', 'notice_months', n -> 'notice_months', 'family_code', 'land_lease', 'rule_code', n -> 'rule_code')));
        END IF;
    END LOOP;
    RETURN v_res;
END
$$;

-- Ende der Mindestlaufzeit (Kündigungsverzicht, Mindestdauer)
CREATE OR REPLACE FUNCTION immo_due_min_term_end(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(immo_p2_rem_item('min_term_end', c, c.min_term_until, 'normal', NULL, 'immo.reminder.min_term_end', 'Ende der Mindestlaufzeit', jsonb_build_object('min_term_until', c.min_term_until))), '[]'::jsonb)
      FROM immo_p2_rem_scope(p_filter) c
     WHERE c.status_code = 'active' AND c.min_term_until IS NOT NULL AND c.min_term_until >= p_as_of AND c.min_term_until <= p_as_of + immo_p2_rem_horizon(p_filter, 'reminder_lead_days_lease')
$$;

-- Optionsfrist: letzter Tag, die Option auszuüben (Ende des Vertrags minus Vorlauf der Option)
CREATE OR REPLACE FUNCTION immo_due_renewal_option(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c   contracts_immo%ROWTYPE;
    o   lease_options_immo%ROWTYPE;
    v_last date;
    v_h integer := immo_p2_rem_horizon(p_filter, 'reminder_lead_days_lease');
    v_res jsonb := '[]'::jsonb;
BEGIN
    FOR o IN SELECT lo.* FROM lease_options_immo lo WHERE lo.exercised_on IS NULL AND lo.notice_before_months IS NOT NULL AND COALESCE(lo.is_automatic, false) = false
                AND lo.contract_id IN (SELECT id FROM immo_p2_rem_scope(p_filter)) LOOP
        c := immo_p2_contract(o.contract_id);
        IF c.valid_to IS NULL THEN CONTINUE; END IF;
        v_last := immo_p2_latest_receipt(c.valid_to, o.notice_before_months);
        IF o.valid_to IS NOT NULL THEN v_last := LEAST(v_last, o.valid_to); END IF;
        IF v_last >= p_as_of AND v_last <= p_as_of + v_h THEN
            v_res := v_res || jsonb_build_array(immo_p2_rem_item('renewal_option', c, v_last, 'high', NULL, 'immo.reminder.renewal_option', 'Optionsfrist',
                jsonb_build_object('option_id', o.id, 'option_type_code', o.option_type_code, 'extension_months', o.extension_months, 'contract_end', c.valid_to)));
        END IF;
    END LOOP;
    RETURN v_res;
END
$$;

-- Kaution: Raten überfällig (zum Plan), Abrechnung nach Vertragsende fällig; entfällt mit der Schlussabrechnung
CREATE OR REPLACE FUNCTION immo_due_deposit_return(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    d   deposits_immo%ROWTYPE;
    c   contracts_immo%ROWTYPE;
    s   jsonb;
    v_m integer := COALESCE(NULLIF(immo_setting('deposit_return_months'), '')::integer, 6);
    v_h integer := immo_p2_rem_horizon(p_filter, 'reminder_lead_days_lease');
    v_due date;
    v_res jsonb := '[]'::jsonb;
BEGIN
    FOR d IN SELECT dd.* FROM deposits_immo dd WHERE dd.status_code NOT IN ('none_required', 'closed', 'returned')
                AND dd.contract_id IN (SELECT id FROM contracts_immo c2 JOIN contract_types_immo t ON t.code = c2.contract_type_code WHERE t.direction_code = 'income'
                                          AND (immo_pj_int(p_filter, 'owner_id') IS NULL OR c2.owner_id = immo_pj_int(p_filter, 'owner_id'))
                                          AND (immo_pj_int(p_filter, 'contract_id') IS NULL OR c2.id = immo_pj_int(p_filter, 'contract_id'))) LOOP
        c := immo_p2_contract(d.contract_id);
        s := immo_deposit_status(d.id, p_as_of);
        IF c.valid_to IS NOT NULL AND c.valid_to < p_as_of AND d.final_statement_on IS NULL AND immo_p2_pj_num(s, 'balance') > 0 THEN
            v_due := immo_p2_add_months(c.valid_to, v_m);
            IF v_due <= p_as_of + v_h THEN
                v_res := v_res || jsonb_build_array(immo_p2_rem_item('deposit_return', c, v_due, 'normal', immo_p2_pj_num(s, 'balance'), 'immo.reminder.deposit_return', 'Kaution abrechnen',
                    jsonb_build_object('deposit_id', d.id, 'balance', s -> 'balance', 'limitation_ends_on', s -> 'limitation_ends_on')));
            END IF;
        ELSIF (c.valid_to IS NULL OR c.valid_to >= p_as_of) AND immo_p2_pj_num(s, 'overdue_amount') > 0 THEN
            v_res := v_res || jsonb_build_array(immo_p2_rem_item('deposit_installment', c, (SELECT min(i.due_on) FROM deposit_installments_immo i WHERE i.deposit_id = d.id AND i.due_on <= p_as_of),
                'high', immo_p2_pj_num(s, 'overdue_amount'), 'immo.reminder.deposit_installment', 'Kautionsrate überfällig', jsonb_build_object('deposit_id', d.id, 'overdue_amount', s -> 'overdue_amount')));
        END IF;
    END LOOP;
    RETURN v_res;
END
$$;

-- Alle Erinnerungen der Verträge in einer Liste (für die Sammelstelle und für Auswertungen)
CREATE OR REPLACE FUNCTION immo_reminders_leases(p_today date DEFAULT CURRENT_DATE, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT immo_due_rent_increase(immo_p2_chk_date(COALESCE(p_today, CURRENT_DATE), 'as_of'), p_filter) || immo_due_rent_step(COALESCE(p_today, CURRENT_DATE), p_filter)
        || immo_due_rent_index(COALESCE(p_today, CURRENT_DATE), p_filter) || immo_due_lease_notice(COALESCE(p_today, CURRENT_DATE), p_filter)
        || immo_due_min_term_end(COALESCE(p_today, CURRENT_DATE), p_filter) || immo_due_renewal_option(COALESCE(p_today, CURRENT_DATE), p_filter)
        || immo_due_deposit_return(COALESCE(p_today, CURRENT_DATE), p_filter)
$$;

-- Mietpotenzial je Einheit (I-011): Ist-Miete, Höchstmiete nach § 558 (Kappung, Vergleichsmiete), Potenzial, frühester Termin; sortiert nach Termin (Kalender)
DROP VIEW IF EXISTS immo_rent_potential_v;
DROP FUNCTION IF EXISTS immo_rent_potential(date, jsonb);
CREATE OR REPLACE FUNCTION immo_rent_potential(p_as_of date DEFAULT CURRENT_DATE, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS TABLE (
    contract_id integer, unit_id integer, owner_id integer, building_id integer, current_rent numeric, current_per_m2 numeric, comparative_per_m2 numeric, max_amount numeric,
    potential_amount numeric, potential_pct numeric, can_request boolean, earliest_receipt date, earliest_effective_from date, limit_reason_code text, blocked jsonb, cap_pct numeric,
    can_request_now boolean, blocked_until date)
LANGUAGE plpgsql STABLE AS $$
DECLARE
    c contracts_immo%ROWTYPE;
    o jsonb;
BEGIN
    PERFORM immo_p2_chk_date(p_as_of, 'as_of');
    FOR c IN SELECT x.* FROM immo_p2_rem_scope(p_filter) x
              WHERE x.status_code = 'active' AND COALESCE((SELECT l.usage_class_code FROM leases_immo l WHERE l.contract_id = x.id), '') = 'residential' LOOP
        BEGIN
            o := immo_p2_increase_options(c.id, COALESCE(p_as_of, CURRENT_DATE), NULL, false);
        EXCEPTION WHEN OTHERS THEN
            -- Vertrag ohne Miete oder Fläche (oder fehlender Rechtsparameter): kein Potenzial berechenbar, aber sichtbar als Befund
            contract_id := c.id; unit_id := NULL; owner_id := c.owner_id; building_id := NULL; current_rent := NULL; current_per_m2 := NULL; comparative_per_m2 := NULL;
            max_amount := NULL; potential_amount := NULL; potential_pct := NULL; can_request := false; earliest_receipt := NULL; earliest_effective_from := NULL; cap_pct := NULL;
            limit_reason_code := 'not_calculable'; can_request_now := false; blocked_until := NULL;
            blocked := jsonb_build_array(jsonb_build_object('code', CASE WHEN SQLERRM LIKE 'IMMO\_%' THEN SQLERRM ELSE 'IMMO_CALCULATION_FAILED' END, 'message', SQLERRM));
            RETURN NEXT;
            CONTINUE;
        END;
        contract_id := c.id; unit_id := (o ->> 'unit_id')::integer; owner_id := c.owner_id;
        building_id := (SELECT u.building_id FROM units_immo u WHERE u.id = unit_id);
        current_rent := immo_p2_pj_num(o, 'current_rent'); current_per_m2 := immo_p2_pj_num(o, 'current_per_m2'); comparative_per_m2 := immo_p2_pj_num(o, 'comparative_per_m2');
        max_amount := immo_p2_pj_num(o, 'max_amount'); potential_amount := GREATEST(immo_p2_pj_num(o, 'increase_amount'), 0);
        potential_pct := CASE WHEN potential_amount > 0 THEN immo_p2_pj_num(o, 'increase_pct') ELSE 0 END;
        can_request := (o ->> 'can_request')::boolean; earliest_receipt := (o ->> 'earliest_receipt')::date; earliest_effective_from := (o ->> 'earliest_effective_from')::date;
        limit_reason_code := o ->> 'limit_reason_code'; blocked := o -> 'blocked'; cap_pct := immo_p2_pj_num(o, 'cap_pct');
        can_request_now := (o ->> 'can_request_now')::boolean; blocked_until := (o ->> 'blocked_until')::date;
        RETURN NEXT;
    END LOOP;
END
$$;

DROP VIEW IF EXISTS immo_rent_potential_v;
CREATE VIEW immo_rent_potential_v AS
    SELECT * FROM immo_rent_potential(CURRENT_DATE, '{}'::jsonb) ORDER BY earliest_receipt, contract_id;

COMMENT ON FUNCTION immo_p2_rem_scope(jsonb) IS 'Immo Erinnerungen: Verträge der Einnahmenseite (Miete, Pacht), laufend oder gekündigt, im Geltungsbereich des Filters';
COMMENT ON FUNCTION immo_p2_rem_item(text, contracts_immo, date, text, numeric, text, text, jsonb) IS 'Immo Erinnerungen: baut eine Erinnerung zu einem Vertrag im Format der Sammelstelle';
COMMENT ON FUNCTION immo_p2_rem_horizon(jsonb, text) IS 'Immo Erinnerungen: Vorlauf in Tagen aus dem Filter (horizon_days) oder der Einstellung';
COMMENT ON FUNCTION immo_due_rent_increase(date, jsonb) IS 'Erinnerungsquelle: Mieterhöhung nach § 558 BGB möglich (frühester Zugang im Vorlauf, kein offenes Verlangen); entfällt mit dem Verlangen';
COMMENT ON FUNCTION immo_due_rent_step(date, jsonb) IS 'Erinnerungsquelle: Staffelstufe tritt im Vorlauf ein; entfällt mit dem Eintritt';
COMMENT ON FUNCTION immo_due_rent_index(date, jsonb) IS 'Erinnerungsquelle: Indexanpassung möglich (Schwelle erreicht, Wirksamkeit im Vorlauf, kein offenes Verlangen zur Klausel)';
COMMENT ON FUNCTION immo_due_lease_notice(date, jsonb) IS 'Erinnerungsquelle: letzter Tag für die Kündigung (befristete und sich verlängernde Verträge, Pacht, Geschäftsraum mit vertraglicher Frist)';
COMMENT ON FUNCTION immo_due_min_term_end(date, jsonb) IS 'Erinnerungsquelle: Ende der Mindestlaufzeit oder des Kündigungsverzichts';
COMMENT ON FUNCTION immo_due_renewal_option(date, jsonb) IS 'Erinnerungsquelle: letzter Tag zur Ausübung einer Verlängerungsoption';
COMMENT ON FUNCTION immo_due_deposit_return(date, jsonb) IS 'Erinnerungsquelle: Kaution nach Vertragsende abrechnen und überfällige Kautionsraten; entfällt mit der Schlussabrechnung';
COMMENT ON FUNCTION immo_reminders_leases(date, jsonb) IS 'Immo Erinnerungen: alle Erinnerungen der Verträge in einer Liste';
COMMENT ON FUNCTION immo_rent_potential(date, jsonb) IS 'Immo Miete: Mietpotenzial je Einheit nach § 558 BGB (Kappung, Vergleichsmiete, Sperren) mit frühestem Termin, Grundlage des Kalenders (I-011)';
COMMENT ON VIEW immo_rent_potential_v IS 'Immo Miete: Mietpotenzial aller laufenden Wohnraumverträge zum heutigen Tag, nach frühestem Termin sortiert';
