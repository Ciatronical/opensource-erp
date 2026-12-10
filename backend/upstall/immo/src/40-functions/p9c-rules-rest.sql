-- ============================================================================
-- Zusammenführung Stufe 2b (m2): die sechs letzten Prüfregeln ohne Funktion (Mietrecht, Mängel, Aufträge, Nummernkreise).
-- Signatur wie überall: (p_entity_id bigint, p_context jsonb) RETURNS jsonb, Rückgabe ein Array von Befunden.
-- Keine Fristen oder Quoten im Code: Fristen stehen als Daten an der Übergabe beziehungsweise am Mangel.
-- ============================================================================

-- Gebäude eines Mietvertrags (über die Objektzuordnung, direkt oder über die Einheit)
CREATE OR REPLACE FUNCTION immo_p9c_contract_buildings(p_contract_id integer) RETURNS integer[] LANGUAGE sql STABLE AS $$
    SELECT COALESCE(array_agg(DISTINCT COALESCE(co.building_id, u.building_id)) FILTER (WHERE COALESCE(co.building_id, u.building_id) IS NOT NULL), ARRAY[]::integer[])
      FROM contract_objects_immo co LEFT JOIN units_immo u ON u.id = co.unit_id
     WHERE co.contract_id = p_contract_id
$$;

-- Wohnungsgeberbestätigung nicht fristgerecht (§ 19 BMG): Frist steht an der Übergabe (registration_due_on)
CREATE OR REPLACE FUNCTION immo_rule_registration_notice_14d(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE h record; v_res jsonb := '[]'::jsonb; v_asof date := COALESCE(immo_pj_date(p_context, 'as_of'), CURRENT_DATE);
BEGIN
    FOR h IN SELECT x.id, x.kind_code, x.handover_on, x.registration_due_on, x.registration_done_on FROM handovers_immo x
              WHERE x.contract_id = p_entity_id AND x.kind_code IN ('move_in', 'move_out') AND x.registration_due_on IS NOT NULL
                AND x.status_code <> 'void' ORDER BY x.id LOOP
        IF (h.registration_done_on IS NULL AND v_asof > h.registration_due_on) OR h.registration_done_on > h.registration_due_on THEN
            v_res := v_res || immo_p2_fi('Die Wohnungsgeberbestätigung zur Übergabe vom ' || to_char(h.handover_on, 'DD.MM.YYYY') || ' war bis ' || to_char(h.registration_due_on, 'DD.MM.YYYY')
                || CASE WHEN h.registration_done_on IS NULL THEN ' fällig und ist nicht ausgestellt' ELSE ' fällig und wurde erst am ' || to_char(h.registration_done_on, 'DD.MM.YYYY') || ' ausgestellt' END,
                jsonb_build_object('handover_id', h.id, 'kind', h.kind_code, 'due_on', h.registration_due_on, 'done_on', h.registration_done_on), h.id || ':' || h.registration_due_on);
        END IF;
    END LOOP;
    RETURN v_res;
END
$$;

-- Instandsetzung als umlagefähig gekennzeichnet (§ 556 BGB, § 1 Abs. 2 Nr. 2 BetrKV)
CREATE OR REPLACE FUNCTION immo_rule_work_order_repair_recoverable(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE w record; v_res jsonb := '[]'::jsonb; v_b integer[] := immo_p9c_contract_buildings(p_entity_id::integer);
BEGIN
    FOR w IN SELECT o.id, o.title, o.order_no FROM work_orders_immo o JOIN work_order_kinds_immo k ON k.code = o.kind_code
              WHERE k.is_maintenance AND o.status_code <> 'cancelled'
                AND (o.contract_id = p_entity_id OR (o.contract_id IS NULL AND o.building_id = ANY (v_b)))
                AND (COALESCE(o.is_recoverable, false) OR o.cost_bearer_code = 'tenant' OR COALESCE(o.tenant_share_pct, 0) > 0)
              ORDER BY o.id LOOP
        v_res := v_res || immo_p2_fi('Der Auftrag "' || w.title || '" ist Instandsetzung und als umlagefähig oder zulasten des Mieters gekennzeichnet; Instandsetzung ist keine Betriebskostenart',
            jsonb_build_object('work_order_id', w.id, 'order_no', w.order_no), w.id || ':repair');
    END LOOP;
    RETURN v_res;
END
$$;

-- Modernisierung: Mieterhöhung nach § 559 BGB prüfen (Hinweis, solange keine Modernisierungsmaßnahme erfasst ist)
CREATE OR REPLACE FUNCTION immo_rule_work_order_modernization_559(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE w record; v_res jsonb := '[]'::jsonb; v_b integer[] := immo_p9c_contract_buildings(p_entity_id::integer);
BEGIN
    FOR w IN SELECT o.id, o.title, o.order_no FROM work_orders_immo o JOIN work_order_kinds_immo k ON k.code = o.kind_code
              WHERE k.is_modernization AND o.status_code <> 'cancelled'
                AND (o.contract_id = p_entity_id OR (o.contract_id IS NULL AND o.building_id = ANY (v_b)))
                AND NOT EXISTS (SELECT 1 FROM modernizations_immo m WHERE m.building_id = COALESCE(o.building_id, (SELECT u.building_id FROM units_immo u WHERE u.id = o.unit_id)))
              ORDER BY o.id LOOP
        v_res := v_res || immo_p2_fi('Der Auftrag "' || w.title || '" ist eine Modernisierung; eine Umlage auf die Miete setzt Ankündigung und Maßnahme nach § 559 BGB voraus, es ist keine Modernisierungsmaßnahme erfasst',
            jsonb_build_object('work_order_id', w.id, 'order_no', w.order_no), w.id || ':559');
    END LOOP;
    RETURN v_res;
END
$$;

-- Mangelmeldung ohne Eingangsbestätigung (§ 536c BGB)
CREATE OR REPLACE FUNCTION immo_rule_defect_notice_ack(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE d record; v_res jsonb := '[]'::jsonb;
BEGIN
    FOR d IN SELECT x.id, x.title, x.reported_on, x.response_due_on FROM defects_immo x JOIN defect_statuses_immo s ON s.code = x.status_code
              WHERE x.contract_id = p_entity_id AND x.acknowledged_on IS NULL AND NOT COALESCE(s.is_final, false) AND x.status_code NOT IN ('rejected', 'remedied')
              ORDER BY x.id LOOP
        v_res := v_res || immo_p2_fi('Der Mangel "' || d.title || '" (gemeldet am ' || to_char(d.reported_on, 'DD.MM.YYYY') || ') ist nicht bestätigt'
            || CASE WHEN d.response_due_on IS NULL THEN ' und es ist keine Antwortfrist gesetzt' ELSE '; Antwort bis ' || to_char(d.response_due_on, 'DD.MM.YYYY') END,
            jsonb_build_object('defect_id', d.id, 'reported_on', d.reported_on, 'response_due_on', d.response_due_on), d.id || ':ack');
    END LOOP;
    RETURN v_res;
END
$$;

-- Mietminderung ohne Bezugsgröße oder Begründung (§ 536 BGB)
CREATE OR REPLACE FUNCTION immo_rule_defect_reduction_basis(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r record; v_res jsonb := '[]'::jsonb; v_missing text[];
BEGIN
    FOR r IN SELECT x.* FROM rent_reductions_immo x WHERE x.contract_id = p_entity_id AND x.status_code NOT IN ('rejected', 'settled') ORDER BY x.id LOOP
        v_missing := ARRAY[]::text[];
        IF r.base_code IS NULL THEN v_missing := v_missing || 'Bezugsgröße'::text; END IF;
        IF r.percent IS NULL AND r.fixed_amount IS NULL THEN v_missing := v_missing || 'Quote oder Betrag'::text; END IF;
        IF NULLIF(trim(COALESCE(r.reason_text, '')), '') IS NULL AND r.defect_id IS NULL THEN v_missing := v_missing || 'Begründung oder Mangel'::text; END IF;
        IF cardinality(v_missing) > 0 THEN
            v_res := v_res || immo_p2_fi('Die Mietminderung ab ' || to_char(r.valid_from, 'DD.MM.YYYY') || ' hat keine ' || array_to_string(v_missing, ', '),
                jsonb_build_object('rent_reduction_id', r.id, 'missing', to_jsonb(v_missing)), r.id || ':basis');
        END IF;
    END LOOP;
    RETURN v_res;
END
$$;

-- Lückenlose Belegnummern: Lücken in den vergebenen Nummern der Nummernkreise des Eigentümers (stornierte Nummern bleiben als storniert stehen)
CREATE OR REPLACE FUNCTION immo_rule_gobd_number_gapless(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE s settlements_immo%ROWTYPE; g record; v_res jsonb := '[]'::jsonb;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_entity_id;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    FOR g IN
        SELECT t.range_code, t.counter_key, t.prev_v, t.sequence_value
          FROM (SELECT n.range_code, n.counter_key, n.sequence_value, lag(n.sequence_value) OVER (PARTITION BY n.range_id, n.counter_key ORDER BY n.sequence_value) AS prev_v, r.step
                  FROM issued_numbers_immo n JOIN number_ranges_immo r ON r.id = n.range_id
                 WHERE r.owner_id IS NULL OR r.owner_id = s.owner_id) t
         WHERE t.prev_v IS NOT NULL AND t.sequence_value - t.prev_v > COALESCE(t.step, 1)
         ORDER BY t.range_code, t.counter_key, t.sequence_value LIMIT 20
    LOOP
        v_res := v_res || immo_p3_finding('Im Nummernkreis ' || g.range_code || COALESCE(' (' || NULLIF(g.counter_key, '') || ')', '') || ' fehlen Nummern zwischen ' || g.prev_v || ' und ' || g.sequence_value,
            jsonb_build_object('range_code', g.range_code, 'counter_key', g.counter_key, 'after', g.prev_v, 'before', g.sequence_value), g.range_code || ':' || g.counter_key || ':' || g.prev_v);
    END LOOP;
    RETURN v_res;
END
$$;

COMMENT ON FUNCTION immo_p9c_contract_buildings(integer) IS 'Immo Regeln: Gebäude eines Mietvertrags über die Objektzuordnung';
COMMENT ON FUNCTION immo_rule_registration_notice_14d(bigint, jsonb) IS 'Immo Regel REGISTRATION-NOTICE-14D: Wohnungsgeberbestätigung nach Ein- oder Auszug nicht innerhalb der an der Übergabe gespeicherten Frist ausgestellt';
COMMENT ON FUNCTION immo_rule_work_order_repair_recoverable(bigint, jsonb) IS 'Immo Regel WORK-ORDER-REPAIR-RECOVERABLE: Instandsetzungsauftrag als umlagefähig oder zulasten des Mieters gekennzeichnet';
COMMENT ON FUNCTION immo_rule_work_order_modernization_559(bigint, jsonb) IS 'Immo Regel WORK-ORDER-MODERNIZATION-559: Modernisierungsauftrag ohne erfasste Modernisierungsmaßnahme (Hinweis auf § 559 BGB)';
COMMENT ON FUNCTION immo_rule_defect_notice_ack(bigint, jsonb) IS 'Immo Regel DEFECT-NOTICE-ACK: Mangelmeldung ohne Eingangsbestätigung';
COMMENT ON FUNCTION immo_rule_defect_reduction_basis(bigint, jsonb) IS 'Immo Regel DEFECT-REDUCTION-BASIS: Mietminderung ohne Bezugsgröße, Quote oder Begründung';
COMMENT ON FUNCTION immo_rule_gobd_number_gapless(bigint, jsonb) IS 'Immo Regel GOBD-NUMBER-GAPLESS: Lücken in den vergebenen Belegnummern der Nummernkreise des Eigentümers';

-- Zählerstände der Abrechnung vollständig: Stand zum Stichtag fehlt oder stark hochgerechnet (Befunde der Verbrauchsermittlung, Schritt consumption)
CREATE OR REPLACE FUNCTION immo_rule_set_readings_complete(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE f record; v_res jsonb := '[]'::jsonb;
BEGIN
    FOR f IN SELECT x.id, x.rule_code, x.meter_point_id, x.message FROM settlement_calc_findings_immo x
              WHERE x.settlement_id = p_entity_id AND x.step_code = 'consumption' AND x.rule_code IN ('reading_missing_at_key_date', 'extrapolated_over_days')
              ORDER BY x.id LOOP
        v_res := v_res || immo_p3_finding(f.message, jsonb_build_object('settlement_id', p_entity_id, 'meter_point_id', f.meter_point_id, 'finding_rule', f.rule_code),
                                          p_entity_id || ':' || COALESCE(f.meter_point_id, 0) || ':' || f.rule_code);
    END LOOP;
    RETURN v_res;
END
$$;

COMMENT ON FUNCTION immo_rule_set_readings_complete(bigint, jsonb) IS 'Immo Regel SET-READINGS-COMPLETE: Zählerstände der Abrechnung vollständig (fehlender oder stark hochgerechneter Stand laut Verbrauchsermittlung)';
