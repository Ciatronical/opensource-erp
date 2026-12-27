-- ============================================================================
-- Paket 1 Schritt B (Abrechnungsgerüst, Kürzel s1): Rahmen, Segmente, Verbrauch, Kosten, Verteilung der kalten Betriebskosten,
-- Mieterzeilen und Saldo. Funktionsvertrag c4 und c5 in design/20-zaehler-kosten-abrechnung.md.
--
-- Rechenwerte kommen nie aus dem Funktionstext: Fristen und Zeitraumgrenzen aus immo_legal_param (fehlt ein Wert: IMMO_LEGAL_PARAM_MISSING),
-- Schlüssel, Teile, Zählerterme, Zuordnungen und Umlagefähigkeit aus den Regel- und Kostenartentabellen.
--
-- Andockstellen für die nachfolgenden Pakete (p1e-heating.sql, p1f-co2.sql ersetzen die Platzhalter per CREATE OR REPLACE):
--   immo_p1_step_heating(p_settlement_id integer) RETURNS jsonb   Schritt 5 (Heizkostenpool, Verteilung nach HeizkostenV)
--   immo_p1_step_co2(p_settlement_id integer) RETURNS jsonb       Schritt 6 (CO2-Kostenaufteilung)
-- Ablauf in immo_settlement_calculate: frame, segments, consumption, costs, heating, co2, distribute, tenants.
--
-- Plpgsql ist die Regel; LANGUAGE sql nur, wo keine Funktion einer späteren Datei gerufen wird.
-- ============================================================================

-- ---------------------------------------------------------------------------------------------------------------------
-- Hilfsfunktionen: Zeiteinheiten, Gruppenumfang, Nutzer einer Einheit, Befunde, Rechtsparameter
-- ---------------------------------------------------------------------------------------------------------------------

-- Zeiteinheiten eines Zeitraums nach Zeitbasis: Tage, ganze Monate (Teilmonate anteilig nach Tagen) oder halbe Monate (je Monat auf 0,5 gerundet)
CREATE OR REPLACE FUNCTION immo_p1_time_units(p_from date, p_to date, p_basis text DEFAULT 'days') RETURNS numeric LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v numeric := 0; m date; a date; b date; dim integer; frac numeric;
BEGIN
    IF p_from IS NULL OR p_to IS NULL OR p_to < p_from THEN RETURN 0; END IF;
    IF COALESCE(p_basis, 'days') = 'days' THEN RETURN (p_to - p_from + 1); END IF;
    m := date_trunc('month', p_from)::date;
    WHILE m <= p_to LOOP
        a := GREATEST(m, p_from);
        b := LEAST(((m + interval '1 month')::date - 1), p_to);
        dim := ((m + interval '1 month')::date - m);
        frac := (b - a + 1)::numeric / dim;
        IF p_basis = 'half_months' THEN frac := round(frac * 2) / 2; END IF;
        v := v + frac;
        m := (m + interval '1 month')::date;
    END LOOP;
    RETURN v;
END
$$;

-- Einheiten eines Abrechnungskreises an einem Stichtag (Mitglied als Einheit, Haus oder Grundstück, Einheit und Mitgliedschaft gültig)
CREATE OR REPLACE FUNCTION immo_p1_group_units(p_group integer, p_on date) RETURNS TABLE (unit_id integer) LANGUAGE sql STABLE AS $$
    SELECT u.id
      FROM units_immo u
     WHERE u.valid_from <= p_on AND (u.valid_to IS NULL OR u.valid_to >= p_on)
       AND EXISTS (SELECT 1 FROM billing_group_members_immo m
                    WHERE m.billing_group_id = p_group AND m.valid_from <= p_on AND (m.valid_to IS NULL OR m.valid_to >= p_on)
                      AND (m.unit_id = u.id OR m.building_id = u.building_id OR m.plot_id = u.plot_id))
     ORDER BY u.sort, u.id
$$;

-- Einheiten, die irgendwann im Zeitraum zum Abrechnungskreis gehören
CREATE OR REPLACE FUNCTION immo_p1_group_units_in(p_group integer, p_from date, p_to date) RETURNS TABLE (unit_id integer) LANGUAGE sql STABLE AS $$
    SELECT u.id
      FROM units_immo u
     WHERE u.valid_from <= p_to AND (u.valid_to IS NULL OR u.valid_to >= p_from)
       AND EXISTS (SELECT 1 FROM billing_group_members_immo m
                    WHERE m.billing_group_id = p_group AND m.valid_from <= p_to AND (m.valid_to IS NULL OR m.valid_to >= p_from)
                      AND (m.unit_id = u.id OR m.building_id = u.building_id OR m.plot_id = u.plot_id))
     ORDER BY u.sort, u.id
$$;

-- Häuser des Abrechnungskreises im Zeitraum (Mitglied als Haus oder Haus einer Mitgliedseinheit)
CREATE OR REPLACE FUNCTION immo_p1_group_buildings(p_group integer, p_from date, p_to date) RETURNS TABLE (building_id integer) LANGUAGE sql STABLE AS $$
    SELECT m.building_id FROM billing_group_members_immo m
     WHERE m.billing_group_id = p_group AND m.building_id IS NOT NULL AND m.valid_from <= p_to AND (m.valid_to IS NULL OR m.valid_to >= p_from)
    UNION
    SELECT u.building_id FROM units_immo u
     WHERE u.building_id IS NOT NULL AND u.id IN (SELECT x.unit_id FROM immo_p1_group_units_in(p_group, p_from, p_to) x)
$$;

-- Grundstücke des Abrechnungskreises im Zeitraum
CREATE OR REPLACE FUNCTION immo_p1_group_plots(p_group integer, p_from date, p_to date) RETURNS TABLE (plot_id integer) LANGUAGE sql STABLE AS $$
    SELECT m.plot_id FROM billing_group_members_immo m
     WHERE m.billing_group_id = p_group AND m.plot_id IS NOT NULL AND m.valid_from <= p_to AND (m.valid_to IS NULL OR m.valid_to >= p_from)
    UNION
    SELECT u.plot_id FROM units_immo u
     WHERE u.plot_id IS NOT NULL AND u.id IN (SELECT x.unit_id FROM immo_p1_group_units_in(p_group, p_from, p_to) x)
$$;

-- Messstellen im Umfang des Abrechnungskreises (Einheit, Haus, Grundstück oder Abrechnungskreis)
CREATE OR REPLACE FUNCTION immo_p1_group_points(p_group integer, p_from date, p_to date) RETURNS TABLE (point_id integer) LANGUAGE sql STABLE AS $$
    SELECT mp.id FROM meter_points_immo mp
     WHERE mp.valid_from <= p_to AND (mp.valid_to IS NULL OR mp.valid_to >= p_from)
       AND (mp.billing_group_id = p_group
            OR mp.unit_id IN (SELECT x.unit_id FROM immo_p1_group_units_in(p_group, p_from, p_to) x)
            OR mp.building_id IN (SELECT x.building_id FROM immo_p1_group_buildings(p_group, p_from, p_to) x)
            OR mp.plot_id IN (SELECT x.plot_id FROM immo_p1_group_plots(p_group, p_from, p_to) x))
$$;

-- Nutzer einer Einheit an einem Tag: ausdrückliche Belegung, sonst belegender Vertrag, sonst Leerstand (gleiche Rangfolge wie immo_unit_status).
-- o_kind ist die Empfängerart der Abrechnung (tenant, owner_use, vacancy, free_use, third), abgeleitet aus dem Belegungszustand.
CREATE OR REPLACE FUNCTION immo_p1_unit_user(p_unit integer, p_on date, OUT o_kind text, OUT o_status text, OUT o_contract integer, OUT o_party integer) LANGUAGE plpgsql STABLE AS $$
DECLARE
    o record; v_ct integer; st record;
BEGIN
    SELECT oc.* INTO o FROM occupancies_immo oc
     WHERE oc.unit_id = p_unit AND oc.valid_from <= p_on AND (oc.valid_to IS NULL OR oc.valid_to >= p_on)
     ORDER BY oc.valid_from DESC, oc.id DESC LIMIT 1;
    IF FOUND THEN
        o_status := o.occupancy_status_code; o_contract := o.contract_id; o_party := o.party_id;
    ELSE
        SELECT c.id INTO v_ct FROM contract_objects_immo co
          JOIN contracts_immo c ON c.id = co.contract_id
          JOIN contract_types_immo ct ON ct.code = c.contract_type_code
         WHERE co.unit_id = p_unit AND ct.occupies_object AND c.status_code NOT IN ('draft', 'offered', 'cancelled')
           AND co.valid_from <= p_on AND (co.valid_to IS NULL OR co.valid_to >= p_on)
           AND c.valid_from <= p_on AND (c.valid_to IS NULL OR c.valid_to >= p_on)
         ORDER BY c.valid_from DESC, c.id DESC LIMIT 1;
        IF v_ct IS NOT NULL THEN o_status := 'let'; o_contract := v_ct; ELSE o_status := 'vacant'; END IF;
    END IF;
    IF o_party IS NULL AND o_contract IS NOT NULL THEN
        SELECT cp.party_id INTO o_party FROM contract_parties_immo cp
         WHERE cp.contract_id = o_contract AND cp.role_type_code IN ('tenant', 'co_tenant', 'occupant')
           AND cp.valid_from <= p_on AND (cp.valid_to IS NULL OR cp.valid_to >= p_on)
         ORDER BY cp.is_primary DESC NULLS LAST, (cp.role_type_code = 'tenant') DESC, cp.id LIMIT 1;
    END IF;
    SELECT * INTO st FROM occupancy_statuses_immo WHERE code = o_status;
    o_kind := CASE
        WHEN o_status = 'let' THEN 'tenant'
        WHEN EXISTS (SELECT 1 FROM recipient_kinds_immo rk WHERE rk.code = o_status) THEN o_status
        WHEN COALESCE(st.counts_as_vacancy, false) THEN 'vacancy'
        WHEN COALESCE(st.landlord_bears_costs, false) THEN 'owner_use'
        WHEN COALESCE(st.is_let, false) THEN 'tenant'
        ELSE 'vacancy' END;
END
$$;

-- Rechtsparameter als Zahl; fehlt der Wert, wird nichts angenommen (IMMO_LEGAL_PARAM_MISSING)
CREATE OR REPLACE FUNCTION immo_p1_legal_num(p_key text, p_on date, p_owner integer DEFAULT NULL) RETURNS numeric LANGUAGE plpgsql STABLE AS $$
DECLARE v_val numeric;
BEGIN
    v_val := immo_legal_num(p_key, 'DE', p_on, '', p_owner);
    IF v_val IS NULL THEN
        PERFORM immo_raise('legal_param_missing', 'Der Rechtsparameter ' || p_key || ' hat zum Stichtag keinen Wert', jsonb_build_object('key', p_key, 'on', p_on));
    END IF;
    RETURN v_val;
END
$$;

-- Befund der Berechnung ablegen (Daten für die Regelfunktionen; siehe settlement_calc_findings_immo)
CREATE OR REPLACE FUNCTION immo_p1_finding_add(p_settlement_id integer, p_step text, p_rule_code text, p_severity text, p_message text,
        p_cost_type text DEFAULT NULL, p_unit integer DEFAULT NULL, p_contract integer DEFAULT NULL, p_point integer DEFAULT NULL,
        p_tenant integer DEFAULT NULL, p_amount numeric DEFAULT NULL, p_params jsonb DEFAULT NULL, p_legal_ref text DEFAULT NULL,
        p_consequence text DEFAULT NULL) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE v_id bigint; v_fp text;
BEGIN
    v_fp := md5(concat_ws('|', p_rule_code, p_cost_type, p_unit, p_contract, p_point, p_tenant, p_params::text));
    IF EXISTS (SELECT 1 FROM settlement_calc_findings_immo f WHERE f.settlement_id = p_settlement_id AND f.step_code = p_step AND f.rule_code = p_rule_code AND f.fingerprint = v_fp) THEN
        RETURN NULL;
    END IF;
    INSERT INTO settlement_calc_findings_immo (settlement_id, step_code, rule_code, severity_code, message, cost_type_code, unit_id, contract_id, meter_point_id,
            settlement_tenant_id, amount, params, legal_ref, consequence, fingerprint)
    VALUES (p_settlement_id, p_step, p_rule_code, COALESCE(p_severity, 'info'), immo_fmt_text(p_message), p_cost_type, p_unit, p_contract, p_point,
            p_tenant, p_amount, p_params, p_legal_ref, p_consequence, v_fp) RETURNING id INTO v_id;
    RETURN v_id;
END
$$;

-- Sind Heiz- und Warmwasserkosten des Abrechnungskreises nach der HeizkostenV zu verteilen? Gilt, solange keine Heizungskonfiguration die Anwendung ausschließt
-- (heizkostenv_applies = false mit Ausnahmetatbestand). Ohne Konfiguration gilt die Verordnung als anwendbar. Stichtag ist das Ende des Zeitraums.
CREATE OR REPLACE FUNCTION immo_p1_heating_applies(p_settlement_id integer) RETURNS boolean LANGUAGE plpgsql STABLE AS $$
DECLARE s settlements_immo%ROWTYPE; v_cfg heating_configs_immo%ROWTYPE;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_settlement_id;
    IF NOT FOUND THEN RETURN false; END IF;
    SELECT h.* INTO v_cfg FROM heating_configs_immo h
     WHERE h.valid_from <= s.period_to AND (h.valid_to IS NULL OR h.valid_to >= s.period_from)
       AND (h.billing_group_id = s.billing_group_id
            OR h.building_id IN (SELECT x.building_id FROM immo_p1_group_buildings(s.billing_group_id, s.period_from, s.period_to) x)
            OR h.plot_id IN (SELECT x.plot_id FROM immo_p1_group_plots(s.billing_group_id, s.period_from, s.period_to) x))
     ORDER BY (h.billing_group_id IS NOT NULL) DESC, h.valid_from DESC, h.id DESC LIMIT 1;
    IF NOT FOUND THEN RETURN true; END IF;
    RETURN COALESCE(v_cfg.heizkostenv_applies, true);
END
$$;

-- Ist die Kostenart eine Heiz-/Warmwasserkostenart (Heizkostenrolle oder Abrechnungsart Heizung)?
CREATE OR REPLACE FUNCTION immo_p1_is_heating_cost_type(p_cost_type text) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT COALESCE((SELECT (ct.heating_role_code IS NOT NULL AND ct.heating_role_code <> 'none') OR ct.settlement_kind_code = 'heating'
                       FROM cost_types_immo ct WHERE ct.code = p_cost_type), false)
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- c4 Zeitsegmente
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_period_segments(p_billing_group_id integer, p_from date, p_to date, p_opts jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_sid     integer := NULLIF(p_opts ->> 'settlement_id', '')::integer;
    v_units   integer[]; v_bld integer[]; v_plots integer[]; v_pts integer[]; v_contracts integer[]; v_rules integer[]; v_parts integer[];
    v_segs    jsonb;
    v_days    integer;
BEGIN
    IF p_from IS NULL OR p_to IS NULL THEN PERFORM immo_raise('no_period', 'Der Zeitraum fehlt', jsonb_build_object('from', p_from, 'to', p_to)); END IF;
    IF p_to < p_from THEN PERFORM immo_raise('param', 'Das Ende liegt vor dem Beginn', jsonb_build_object('from', p_from, 'to', p_to)); END IF;
    IF NOT EXISTS (SELECT 1 FROM billing_groups_immo g WHERE g.id = p_billing_group_id) THEN
        PERFORM immo_raise('not_found', 'Abrechnungskreis nicht gefunden', jsonb_build_object('billing_group_id', p_billing_group_id));
    END IF;
    v_days := (p_to - p_from) + 1;
    SELECT COALESCE(array_agg(x.unit_id), '{}') INTO v_units FROM immo_p1_group_units_in(p_billing_group_id, p_from, p_to) x;
    SELECT COALESCE(array_agg(x.building_id), '{}') INTO v_bld FROM immo_p1_group_buildings(p_billing_group_id, p_from, p_to) x;
    SELECT COALESCE(array_agg(x.plot_id), '{}') INTO v_plots FROM immo_p1_group_plots(p_billing_group_id, p_from, p_to) x;
    SELECT COALESCE(array_agg(x.point_id), '{}') INTO v_pts FROM immo_p1_group_points(p_billing_group_id, p_from, p_to) x;
    SELECT COALESCE(array_agg(DISTINCT co.contract_id), '{}') INTO v_contracts FROM contract_objects_immo co WHERE co.unit_id = ANY (v_units);
    SELECT COALESCE(array_agg(r.id), '{}') INTO v_rules FROM alloc_rules_immo r
     WHERE r.billing_group_id = p_billing_group_id OR r.building_id = ANY (v_bld) OR r.plot_id = ANY (v_plots);
    SELECT COALESCE(array_agg(pt.id), '{}') INTO v_parts FROM alloc_rule_parts_immo pt WHERE pt.rule_id = ANY (v_rules);

    WITH arms(vf, vt, reason) AS (
        SELECT o.valid_from, o.valid_to, 'occupancy:' || o.id FROM occupancies_immo o WHERE o.unit_id = ANY (v_units)
        UNION ALL SELECT co.valid_from, co.valid_to, 'contract_object:' || co.id FROM contract_objects_immo co WHERE co.unit_id = ANY (v_units)
        UNION ALL SELECT c.valid_from, c.valid_to, 'contract:' || c.id FROM contracts_immo c WHERE c.id = ANY (v_contracts)
        UNION ALL SELECT a.valid_from, a.valid_to, 'cost_agreement:' || a.id FROM lease_cost_agreements_immo a WHERE a.contract_id = ANY (v_contracts)
        UNION ALL SELECT m.valid_from, m.valid_to, 'metric:' || m.id FROM unit_metrics_immo m WHERE m.unit_id = ANY (v_units) OR m.building_id = ANY (v_bld) OR m.plot_id = ANY (v_plots)
        UNION ALL SELECT d.valid_from, d.valid_to, 'device:' || d.id FROM meter_devices_immo d WHERE d.meter_point_id = ANY (v_pts)
        UNION ALL SELECT t.valid_from, t.valid_to, 'term:' || t.id FROM meter_terms_immo t WHERE t.parent_point_id = ANY (v_pts) OR t.child_point_id = ANY (v_pts)
        UNION ALL SELECT a.valid_from, a.valid_to, 'assignment:' || a.id FROM meter_assignments_immo a WHERE a.meter_point_id = ANY (v_pts)
        UNION ALL SELECT cv.valid_from, cv.valid_to, 'conversion:' || cv.id FROM meter_conversions_immo cv WHERE cv.meter_point_id = ANY (v_pts)
        UNION ALL SELECT r.valid_from, r.valid_to, 'rule:' || r.id FROM alloc_rules_immo r WHERE r.id = ANY (v_rules)
        UNION ALL SELECT sc.valid_from, sc.valid_to, 'rule_scope:' || sc.id FROM alloc_rule_part_scopes_immo sc WHERE sc.part_id = ANY (v_parts)
        UNION ALL SELECT w.valid_from, w.valid_to, 'rule_weight:' || w.id FROM alloc_rule_part_weights_immo w WHERE w.part_id = ANY (v_parts)
        UNION ALL SELECT h.valid_from, h.valid_to, 'heating_config:' || h.id FROM heating_configs_immo h
                   WHERE h.billing_group_id = p_billing_group_id OR h.building_id = ANY (v_bld) OR h.plot_id = ANY (v_plots)
        UNION ALL SELECT x.valid_from, x.valid_to, 'cost_transfer:' || x.id FROM cost_transfers_immo x
                   WHERE x.billing_group_id = p_billing_group_id OR x.building_id = ANY (v_bld) OR x.plot_id = ANY (v_plots)
        UNION ALL SELECT m.valid_from, m.valid_to, 'member:' || m.id FROM billing_group_members_immo m WHERE m.billing_group_id = p_billing_group_id
        UNION ALL SELECT u.valid_from, u.valid_to, 'unit:' || u.id FROM units_immo u WHERE u.id = ANY (v_units)
    ), cuts AS (
        SELECT v.d, a.reason
          FROM arms a CROSS JOIN LATERAL (VALUES (a.vf), (a.vt + 1)) v(d)
         WHERE v.d IS NOT NULL AND v.d > p_from AND v.d <= p_to
    ), pts AS (
        SELECT p_from AS d, '[]'::jsonb AS reasons
        UNION ALL
        SELECT c.d, jsonb_agg(DISTINCT c.reason) FROM cuts c GROUP BY c.d
    ), seg AS (
        SELECT d AS seg_from, COALESCE(lead(d) OVER (ORDER BY d) - 1, p_to) AS seg_to, reasons
          FROM pts
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object('no', rn, 'from', seg_from, 'to', seg_to, 'days', (seg_to - seg_from) + 1, 'reasons', reasons) ORDER BY rn), '[]'::jsonb)
      INTO v_segs
      FROM (SELECT s.*, row_number() OVER (ORDER BY s.seg_from) AS rn FROM seg s) q;

    IF v_sid IS NOT NULL THEN
        DELETE FROM settlement_lines_immo WHERE settlement_id = v_sid;
        DELETE FROM settlement_segments_immo WHERE settlement_id = v_sid;
        INSERT INTO settlement_segments_immo (settlement_id, segment_no, segment_from, segment_to, days, reasons)
        SELECT v_sid, (e ->> 'no')::integer, (e ->> 'from')::date, (e ->> 'to')::date, (e ->> 'days')::integer, e -> 'reasons'
          FROM jsonb_array_elements(v_segs) e;
    END IF;
    RETURN jsonb_build_object('segments', v_segs, 'period_days', v_days, 'billing_group_id', p_billing_group_id, 'from', p_from, 'to', p_to);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Schritt 1: Rahmen
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p1_step_frame(p_settlement_id integer, p_opts jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s         settlements_immo%ROWTYPE;
    g         billing_groups_immo%ROWTYPE;
    v_status  settlement_statuses_immo%ROWTYPE;
    v_profile text;
    v_months  numeric;
    v_deadline date;
    v_snapshot jsonb;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_settlement_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Abrechnung nicht gefunden', jsonb_build_object('settlement_id', p_settlement_id)); END IF;
    SELECT * INTO v_status FROM settlement_statuses_immo WHERE code = s.status_code;
    IF COALESCE(s.is_locked, false) OR NOT COALESCE(v_status.allows_recalc, false) THEN
        PERFORM immo_raise('locked', 'Abrechnung ist festgeschrieben', jsonb_build_object('settlement_id', s.id, 'status', s.status_code));
    END IF;
    IF s.period_from IS NULL OR s.period_to IS NULL OR s.period_to < s.period_from THEN
        PERFORM immo_raise('no_period', 'Der Abrechnungszeitraum fehlt oder ist ungültig', jsonb_build_object('settlement_id', s.id));
    END IF;
    SELECT * INTO g FROM billing_groups_immo WHERE id = s.billing_group_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Abrechnungskreis nicht gefunden', jsonb_build_object('billing_group_id', s.billing_group_id)); END IF;
    IF g.valid_from > s.period_to OR (g.valid_to IS NOT NULL AND g.valid_to < s.period_from) THEN
        PERFORM immo_raise('no_period', 'Die gemeinsame Abrechnung dieser Häuser gilt im Abrechnungszeitraum nicht', jsonb_build_object('billing_group_id', g.id, 'from', s.period_from, 'to', s.period_to));
    END IF;
    v_profile := COALESCE(NULLIF(btrim(s.calc_profile_code), ''), 'legal');
    v_months := immo_p1_legal_num('immo.556.settlement_deadline_months', s.period_to, s.owner_id);
    v_deadline := (s.period_to + make_interval(months => v_months::integer))::date;

    -- abgeleitete Zeilen ersetzen; Handangaben (settlement_adjustments_immo, Handfelder der Mieterzeilen) bleiben stehen
    DELETE FROM settlement_calc_findings_immo WHERE settlement_id = s.id;
    DELETE FROM settlement_lines_immo WHERE settlement_id = s.id;
    DELETE FROM settlement_prepayments_immo WHERE settlement_tenant_id IN (SELECT t.id FROM settlement_tenants_immo t WHERE t.settlement_id = s.id);
    DELETE FROM settlement_meter_values_immo WHERE settlement_id = s.id;
    DELETE FROM settlement_cost_totals_immo WHERE settlement_id = s.id;
    DELETE FROM settlement_segments_immo WHERE settlement_id = s.id;

    v_snapshot := jsonb_build_object('profile', v_profile, 'time_basis', COALESCE(s.time_basis_code, 'days'), 'costs_gross', COALESCE(s.costs_gross, true),
        'cost_principle', COALESCE(s.cost_principle_code, 'accrual_by_period'), 'calculated_on', CURRENT_DATE,
        'legal', jsonb_build_object('immo.556.settlement_deadline_months', v_months));
    UPDATE settlements_immo SET calc_profile_code = v_profile, deadline_on = v_deadline, params_snapshot = v_snapshot,
           time_basis_code = COALESCE(time_basis_code, 'days'), cost_principle_code = COALESCE(cost_principle_code, 'accrual_by_period')
     WHERE id = s.id;
    IF (SELECT cp.requires_confirmation FROM calc_profiles_immo cp WHERE cp.code = v_profile) THEN
        PERFORM immo_p1_finding_add(s.id, 'frame', 'CALC-PROFILE-REPLICA', 'info',
            'Das Rechenprofil bildet eine abweichende Praxis nach; jede Abweichung vom gesetzlichen Weg ist als Befund ausgewiesen und vor dem Festschreiben zu bestätigen',
            p_params => jsonb_build_object('profile', v_profile));
    END IF;
    RETURN jsonb_build_object('step', 'frame', 'profile', v_profile, 'deadline_on', v_deadline, 'period_days', (s.period_to - s.period_from) + 1,
        'time_basis', COALESCE(s.time_basis_code, 'days'), 'costs_gross', COALESCE(s.costs_gross, true));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Schritt 2: Segmente und Nutzer (Mieterzeilen)
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p1_step_segments(p_settlement_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s         settlements_immo%ROWTYPE;
    r         record;
    v_seg     jsonb;
    v_t       integer;
    v_claimed integer[] := '{}';
    v_days    integer;
    v_n       integer := 0;
    v_name    text;
    v_cno     text;
    v_ulabel  text;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_settlement_id;
    v_days := (s.period_to - s.period_from) + 1;
    v_seg := immo_period_segments(s.billing_group_id, s.period_from, s.period_to, jsonb_build_object('settlement_id', s.id));

    FOR r IN
        WITH su AS (
            SELECT g.segment_from, g.segment_to, u.unit_id, x.o_kind, x.o_contract, x.o_party
              FROM settlement_segments_immo g
              CROSS JOIN LATERAL immo_p1_group_units(s.billing_group_id, g.segment_from) u
              CROSS JOIN LATERAL immo_p1_unit_user(u.unit_id, g.segment_from) x
             WHERE g.settlement_id = s.id
        ), runs AS (
            SELECT su.*, CASE WHEN lag(su.segment_to) OVER w = su.segment_from - 1 AND lag(su.o_kind) OVER w = su.o_kind
                              AND lag(su.o_contract) OVER w IS NOT DISTINCT FROM su.o_contract THEN 0 ELSE 1 END AS newrun
              FROM su WINDOW w AS (PARTITION BY su.unit_id ORDER BY su.segment_from)
        ), isl AS (
            SELECT runs.*, sum(runs.newrun) OVER (PARTITION BY runs.unit_id ORDER BY runs.segment_from) AS run_no FROM runs
        )
        SELECT isl.unit_id, isl.o_kind AS kind, isl.o_contract AS contract_id, (array_agg(isl.o_party ORDER BY isl.segment_from))[1] AS party_id,
               min(isl.segment_from) AS use_from, max(isl.segment_to) AS use_to
          FROM isl GROUP BY isl.unit_id, isl.run_no, isl.o_kind, isl.o_contract
         ORDER BY min(isl.segment_from), isl.unit_id
    LOOP
        v_t := NULL;
        SELECT t.id INTO v_t FROM settlement_tenants_immo t
         WHERE t.settlement_id = s.id AND t.unit_id = r.unit_id AND t.contract_id IS NOT DISTINCT FROM r.contract_id
           AND t.recipient_kind_code = r.kind AND t.use_from = r.use_from AND NOT (t.id = ANY (v_claimed)) ORDER BY t.id LIMIT 1;
        IF v_t IS NULL THEN
            SELECT t.id INTO v_t FROM settlement_tenants_immo t
             WHERE t.settlement_id = s.id AND t.unit_id = r.unit_id AND t.contract_id IS NOT DISTINCT FROM r.contract_id
               AND t.recipient_kind_code = r.kind AND NOT (t.id = ANY (v_claimed)) ORDER BY abs(t.use_from - r.use_from), t.id LIMIT 1;
        END IF;
        v_name := CASE WHEN r.party_id IS NOT NULL THEN immo_party_name(r.party_id, r.use_from) END;
        SELECT c.contract_no INTO v_cno FROM contracts_immo c WHERE c.id = r.contract_id;
        SELECT COALESCE(immo_short_unit(u.id), COALESCE(u.unit_no || ' ', '') || u.name) INTO v_ulabel FROM units_immo u WHERE u.id = r.unit_id;
        IF v_t IS NULL THEN
            INSERT INTO settlement_tenants_immo (settlement_id, unit_id, contract_id, party_id, recipient_kind_code, use_from, use_to, use_days, period_days,
                    recipient_name, unit_label, contract_no)
            VALUES (s.id, r.unit_id, r.contract_id, r.party_id, r.kind, r.use_from, r.use_to, (r.use_to - r.use_from) + 1, v_days, v_name, v_ulabel, v_cno)
            RETURNING id INTO v_t;
        ELSE
            UPDATE settlement_tenants_immo SET party_id = r.party_id, use_from = r.use_from, use_to = r.use_to, use_days = (r.use_to - r.use_from) + 1,
                   period_days = v_days, recipient_name = v_name, unit_label = v_ulabel, contract_no = v_cno,
                   total_costs = NULL, total_tax = NULL, prepay_target = NULL, prepay_actual = NULL, prepay_used = NULL, balance = NULL, balance_payable = NULL,
                   deadline_on = NULL, claim_capped = false, cut_pct = NULL, cut_amount = NULL, co2_tenant_amount = NULL, co2_landlord_amount = NULL,
                   tax35a_labor_amount = NULL, new_prepay_amount = NULL, new_prepay_from = NULL, new_prepay_basis = NULL
             WHERE id = v_t;
        END IF;
        v_claimed := v_claimed || v_t;
        v_n := v_n + 1;
    END LOOP;
    -- Mieterzeilen, die es im neuen Ergebnis nicht mehr gibt (Zeilen sind bereits entfernt)
    DELETE FROM settlement_tenants_immo WHERE settlement_id = s.id AND NOT (id = ANY (v_claimed));
    RETURN jsonb_build_object('step', 'segments', 'segments', jsonb_array_length(v_seg -> 'segments'), 'tenants', v_n, 'period_days', v_days);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Schritt 3: Verbrauch je Messstelle und Segment
-- Schreibt settlement_meter_values_immo: je Messstelle mit Zuordnung eine Zeile für den ganzen Zeitraum (segment_id NULL) und je Segment eine Zeile.
-- Segmentwerte stammen aus den Ablesungen, wenn Anfang und Ende des Segments durch echte Stände belegt sind (basis_code reading), sonst wird der Rest
-- des Zeitraumverbrauchs zeitanteilig verteilt (basis_code time_share, is_estimated = true; die Verteilart je Regelteil wendet Schritt 7 an).
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p1_plaus_severity(p_code text, p_on date) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT COALESCE((SELECT r.severity_code FROM plausibility_rules_immo r WHERE r.code = p_code AND r.is_active AND r.valid_from <= p_on
                      ORDER BY r.valid_from DESC LIMIT 1), 'info')
$$;

CREATE OR REPLACE FUNCTION immo_p1_step_consumption(p_settlement_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s         settlements_immo%ROWTYPE;
    v_profile text;
    pt        record;
    sg        record;
    v_c       jsonb;
    v_cs      jsonb;
    v_f       text;
    v_nseg    integer;
    v_params  jsonb;
    v_tdays   numeric;
    v_qtot    numeric; v_ktot numeric;
    v_exact   numeric; v_exact_k numeric; v_rem numeric; v_rem_k numeric; v_ne_days numeric;
    v_n       integer := 0;
    v_est     boolean;
    v_seg_ids bigint[];
    v_q       numeric;
    v_exact_flag boolean;
    v_qs      jsonb := '[]'::jsonb;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_settlement_id;
    v_profile := COALESCE(s.calc_profile_code, 'legal');
    SELECT count(*) INTO v_nseg FROM settlement_segments_immo WHERE settlement_id = s.id;
    v_tdays := (s.period_to - s.period_from) + 1;
    FOR pt IN
        SELECT mp.id, mp.name, mp.estimate_params
          FROM meter_points_immo mp
         WHERE mp.id IN (SELECT x.point_id FROM immo_p1_group_points(s.billing_group_id, s.period_from, s.period_to) x)
           AND EXISTS (SELECT 1 FROM meter_assignments_immo ma
                        WHERE ma.meter_point_id = mp.id AND ma.valid_from <= s.period_to AND (ma.valid_to IS NULL OR ma.valid_to >= s.period_from)
                          AND ma.target_code NOT IN ('excluded', 'owner'))
         ORDER BY mp.id
    LOOP
        v_c := immo_point_consumption(pt.id, s.period_from, s.period_to, jsonb_build_object('profile', v_profile));
        v_qtot := (v_c ->> 'quantity')::numeric;
        v_ktot := (v_c ->> 'quantity_kwh')::numeric;
        v_est := COALESCE((v_c ->> 'is_estimated')::boolean, false);
        INSERT INTO settlement_meter_values_immo (settlement_id, meter_point_id, segment_id, quantity, quantity_kwh, unit_code, basis_code, is_estimated, detail)
        VALUES (s.id, pt.id, NULL, v_qtot, v_ktot, v_c ->> 'unit', v_c ->> 'basis', v_est,
                jsonb_build_object('from', s.period_from, 'to', s.period_to, 'terms', v_c -> 'terms', 'start', v_c -> 'start', 'end', v_c -> 'end',
                                   'residual_pct', v_c -> 'residual_pct', 'findings', v_c -> 'findings'));
        v_n := v_n + 1;
        FOR v_f IN SELECT jsonb_array_elements_text(COALESCE(v_c -> 'findings', '[]'::jsonb)) LOOP
            PERFORM immo_p1_finding_add(s.id, 'consumption', v_f, immo_p1_plaus_severity(v_f, s.period_to),
                'Messstelle ' || pt.name || ': ' || COALESCE((SELECT r.name FROM plausibility_rules_immo r WHERE r.code = v_f ORDER BY r.valid_from DESC LIMIT 1), v_f),
                p_point => pt.id, p_params => jsonb_build_object('code', v_f, 'quantity', v_qtot));
        END LOOP;

        -- Segmentwerte
        v_exact := 0; v_exact_k := 0; v_ne_days := 0;
        FOR sg IN SELECT g.id, g.segment_from, g.segment_to, g.days FROM settlement_segments_immo g WHERE g.settlement_id = s.id ORDER BY g.segment_no LOOP
            IF v_nseg = 1 THEN
                INSERT INTO settlement_meter_values_immo (settlement_id, meter_point_id, segment_id, quantity, quantity_kwh, unit_code, basis_code, is_estimated, detail)
                VALUES (s.id, pt.id, sg.id, v_qtot, v_ktot, v_c ->> 'unit', COALESCE(v_c ->> 'basis', 'none'), v_est, jsonb_build_object('exact', NOT v_est));
                CONTINUE;
            END IF;
            v_params := COALESCE(pt.estimate_params, '{}'::jsonb);
            v_cs := immo_point_consumption(pt.id, sg.segment_from, sg.segment_to,
                CASE WHEN (SELECT mp2.estimate_method_code FROM meter_points_immo mp2 WHERE mp2.id = pt.id) = 'scale_to_period'
                     THEN jsonb_build_object('profile', v_profile, 'target_days', round(COALESCE((v_params ->> 'target_days')::numeric, v_tdays) * sg.days / v_tdays, 4))
                     ELSE jsonb_build_object('profile', v_profile) END);
            v_exact_flag := (v_cs ->> 'quantity') IS NOT NULL AND NOT COALESCE((v_cs ->> 'is_estimated')::boolean, false) AND COALESCE(v_cs ->> 'basis', 'none') NOT IN ('none', 'scaled');
            INSERT INTO settlement_meter_values_immo (settlement_id, meter_point_id, segment_id, quantity, quantity_kwh, unit_code, basis_code, is_estimated, detail)
            VALUES (s.id, pt.id, sg.id, (v_cs ->> 'quantity')::numeric, (v_cs ->> 'quantity_kwh')::numeric, v_cs ->> 'unit',
                    CASE WHEN v_exact_flag THEN COALESCE(v_cs ->> 'basis', 'reading') ELSE 'time_share' END,
                    NOT v_exact_flag, jsonb_build_object('exact', v_exact_flag, 'days', sg.days, 'c2_basis', v_cs ->> 'basis'));
            IF v_exact_flag THEN
                v_exact := v_exact + (v_cs ->> 'quantity')::numeric;
                v_exact_k := v_exact_k + COALESCE((v_cs ->> 'quantity_kwh')::numeric, 0);
            ELSE
                v_ne_days := v_ne_days + sg.days;
            END IF;
        END LOOP;
        IF v_nseg > 1 THEN
            -- nicht belegte Segmente: Rest des Zeitraumverbrauchs zeitanteilig nach Tagen
            v_rem := GREATEST(COALESCE(v_qtot, 0) - v_exact, 0);
            v_rem_k := GREATEST(COALESCE(v_ktot, 0) - v_exact_k, 0);
            UPDATE settlement_meter_values_immo mv
               SET quantity = CASE WHEN v_qtot IS NULL THEN NULL ELSE v_rem * g.days / NULLIF(v_ne_days, 0) END,
                   quantity_kwh = CASE WHEN v_ktot IS NULL THEN NULL ELSE v_rem_k * g.days / NULLIF(v_ne_days, 0) END
              FROM settlement_segments_immo g
             WHERE mv.settlement_id = s.id AND mv.meter_point_id = pt.id AND mv.segment_id = g.id AND mv.basis_code = 'time_share';
        END IF;
    END LOOP;
    RETURN jsonb_build_object('step', 'consumption', 'points', v_n);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Schritt 4: Kosten des Zeitraums
-- Quellen: bestätigte Kostenbelege (cost_items_immo, manuell erfasst oder aus Eingangsrechnungen übernommen: ap_id) im Umfang des Abrechnungskreises.
-- Je Kostenart eine Zeile in settlement_cost_totals_immo: gross_total (Basisbetrag nach costs_gross), net_total, non_allocable_total (Anteil laut Beleg,
-- Abrechnungsweise nur informativ, nie umlagefähige Kostenart), allocable_total; source_items enthält die Stücke (Beleg, Aufteilung, Anteil im Zeitraum,
-- direkte Einheit, Lohnanteil, CO2- und Brennstoffangaben) als JSON-Liste für die Folgeschritte.
-- ---------------------------------------------------------------------------------------------------------------------

-- Ist eine Kostenart für irgendeine Nutzungsklasse umlagefähig (Katalogkennzeichen oder Sonderregel cost_type_rules_immo)?
CREATE OR REPLACE FUNCTION immo_p1_ct_allocable(p_cost_type text, p_usage_class text, p_on date) RETURNS boolean LANGUAGE plpgsql STABLE AS $$
DECLARE ct cost_types_immo%ROWTYPE; v boolean;
BEGIN
    SELECT * INTO ct FROM cost_types_immo WHERE code = p_cost_type;
    IF NOT FOUND THEN RETURN false; END IF;
    IF ct.billing_mode_code = 'info_only' THEN RETURN false; END IF;
    IF p_usage_class IS NOT NULL THEN
        SELECT r.allocable INTO v FROM cost_type_rules_immo r
         WHERE r.cost_type_code = p_cost_type AND r.usage_class_code = p_usage_class AND r.valid_from <= p_on AND (r.valid_to IS NULL OR r.valid_to >= p_on)
         ORDER BY r.valid_from DESC, r.id DESC LIMIT 1;
        IF FOUND THEN RETURN v; END IF;
        RETURN CASE WHEN p_usage_class IN ('residential', 'mixed', 'owner_occupied') THEN COALESCE(ct.allocable_residential, false) ELSE COALESCE(ct.allocable_commercial, false) END;
    END IF;
    -- ohne Nutzungsklasse: irgendeine Klasse
    IF COALESCE(ct.allocable_residential, false) OR COALESCE(ct.allocable_commercial, false) THEN RETURN true; END IF;
    RETURN EXISTS (SELECT 1 FROM cost_type_rules_immo r WHERE r.cost_type_code = p_cost_type AND r.allocable AND r.valid_from <= p_on AND (r.valid_to IS NULL OR r.valid_to >= p_on));
END
$$;

-- Basisbetrag einer Kostenposition für die Abrechnung (brutto abzüglich nicht abziehbarer Vorsteuer, oder netto); einzige Quelle für Berechnung und Vorschau
CREATE OR REPLACE FUNCTION immo_p1_item_base_amount(ci cost_items_immo, p_costs_gross boolean) RETURNS numeric LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p_costs_gross
                THEN COALESCE(ci.amount_gross, ci.amount_net + COALESCE(ci.tax_amount, ci.amount_net * COALESCE(ci.tax_rate, 0) / 100))
                     - COALESCE(ci.tax_amount, 0) * COALESCE(ci.input_tax_deduct_pct, 0) / 100
                ELSE COALESCE(ci.amount_net, ci.amount_gross - COALESCE(ci.tax_amount, 0)) END
$$;

-- Angesetzter Anteil einer Kostenposition im Abrechnungszeitraum: Abflussprinzip = ganz oder gar nicht (Zahlungs- bzw. Rechnungsdatum im Zeitraum),
-- sonst Tagesanteil des Leistungszeitraums. Einzige Quelle für Berechnung (Schritt 4) und Vorschau der Kostenpositionen vor der Berechnung.
CREATE OR REPLACE FUNCTION immo_p1_item_fraction(p_principle text, p_paid_on date, p_invoice_date date, p_item_from date, p_item_to date, p_from date, p_to date) RETURNS numeric LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p_principle = 'cash_basis' THEN (CASE WHEN COALESCE(p_paid_on, p_invoice_date) BETWEEN p_from AND p_to THEN 1 ELSE 0 END)::numeric
                ELSE GREATEST(0, (LEAST(p_item_to, p_to) - GREATEST(p_item_from, p_from) + 1))::numeric / ((p_item_to - p_item_from) + 1) END
$$;

CREATE OR REPLACE FUNCTION immo_p1_step_costs(p_settlement_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s         settlements_immo%ROWTYPE;
    v_units   integer[]; v_bld integer[]; v_plots integer[];
    v_n       integer := 0;
    r         record;
    v_total   numeric := 0;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_settlement_id;
    SELECT COALESCE(array_agg(x.unit_id), '{}') INTO v_units FROM immo_p1_group_units_in(s.billing_group_id, s.period_from, s.period_to) x;
    SELECT COALESCE(array_agg(x.building_id), '{}') INTO v_bld FROM immo_p1_group_buildings(s.billing_group_id, s.period_from, s.period_to) x;
    SELECT COALESCE(array_agg(x.plot_id), '{}') INTO v_plots FROM immo_p1_group_plots(s.billing_group_id, s.period_from, s.period_to) x;

    INSERT INTO settlement_cost_totals_immo (settlement_id, cost_type_code, gross_total, net_total, non_allocable_total, allocable_total, is_estimated, item_count, source_items, sort)
    WITH base AS (
        SELECT ci.*,
               COALESCE(NULLIF(ci.cost_principle_code, ''), s.cost_principle_code, 'accrual_by_period') AS prin,
               immo_p1_item_base_amount(ci, COALESCE(s.costs_gross, true)) AS base_amt,
               COALESCE(ci.amount_net, ci.amount_gross - COALESCE(ci.tax_amount, 0)) AS net_amt
          FROM cost_items_immo ci
          JOIN cost_item_statuses_immo st ON st.code = ci.status_code AND st.counts_in_settlement
    ), fr AS (
        SELECT b.*,
               immo_p1_item_fraction(b.prin, b.paid_on, b.invoice_date, b.period_from, b.period_to, s.period_from, s.period_to) AS frac,
               sign(b.base_amt) * LEAST(abs(b.base_amt), GREATEST(0, COALESCE(abs(b.non_allocable_amount), abs(b.base_amt) * COALESCE(b.non_allocable_pct, 0) / 100, 0))) AS nonalloc
          FROM base b
    ), pieces AS (
        SELECT f.id AS item_id, NULL::integer AS split_id, f.cost_type_code, f.base_amt AS pbase, f.net_amt AS pnet, f.nonalloc AS pnon, f.frac,
               f.unit_id AS direct_unit_id, f.billing_group_id, f.building_id, f.plot_id, f.unit_id, 1::numeric AS ratio, f
          FROM fr f WHERE NOT EXISTS (SELECT 1 FROM cost_item_splits_immo sp WHERE sp.cost_item_id = f.id)
        UNION ALL
        SELECT f.id, sp.id, sp.cost_type_code, f.base_amt * rt.ratio, f.net_amt * rt.ratio, f.nonalloc * rt.ratio, f.frac,
               sp.unit_id,
               CASE WHEN num_nonnulls(sp.plot_id, sp.billing_group_id, sp.building_id, sp.unit_id) > 0 THEN sp.billing_group_id ELSE f.billing_group_id END,
               CASE WHEN num_nonnulls(sp.plot_id, sp.billing_group_id, sp.building_id, sp.unit_id) > 0 THEN sp.building_id ELSE f.building_id END,
               CASE WHEN num_nonnulls(sp.plot_id, sp.billing_group_id, sp.building_id, sp.unit_id) > 0 THEN sp.plot_id ELSE f.plot_id END,
               CASE WHEN num_nonnulls(sp.plot_id, sp.billing_group_id, sp.building_id, sp.unit_id) > 0 THEN sp.unit_id ELSE f.unit_id END,
               rt.ratio, f
          FROM fr f JOIN cost_item_splits_immo sp ON sp.cost_item_id = f.id
          CROSS JOIN LATERAL (SELECT COALESCE(sp.share_pct / 100, sp.amount / NULLIF(f.base_amt, 0), 0) AS ratio) rt
    ), scoped AS (
        SELECT p.* FROM pieces p
         WHERE p.frac > 0
           AND (p.billing_group_id = s.billing_group_id OR p.building_id = ANY (v_bld) OR p.plot_id = ANY (v_plots) OR p.unit_id = ANY (v_units))
    ), typed AS (
        SELECT sc.*, ct.billing_mode_code,
               NOT (immo_p1_ct_allocable(sc.cost_type_code, NULL, s.period_to) OR immo_p1_ct_allocable(sc.cost_type_code, NULL, s.period_from)) AS never_allocable
          FROM scoped sc JOIN cost_types_immo ct ON ct.code = sc.cost_type_code
    )
    SELECT s.id, t.cost_type_code,
           round(sum(t.pbase * t.frac), 2),
           round(sum(t.pnet * t.frac), 2),
           round(sum(CASE WHEN t.never_allocable THEN t.pbase * t.frac ELSE t.pnon * t.frac END), 2),
           round(sum(t.pbase * t.frac), 2) - round(sum(CASE WHEN t.never_allocable THEN t.pbase * t.frac ELSE t.pnon * t.frac END), 2),
           bool_or(COALESCE((t.f).is_provisional, false)),
           count(DISTINCT t.item_id)::integer,
           jsonb_agg(jsonb_build_object('item_id', t.item_id, 'split_id', t.split_id, 'title', (t.f).title, 'invoice_no', (t.f).invoice_no, 'ap_id', (t.f).ap_id,
                'amount', round(t.pbase * t.frac, 2), 'non_allocable', round(CASE WHEN t.never_allocable THEN t.pbase * t.frac ELSE t.pnon * t.frac END, 2),
                'fraction', round(t.frac, 8), 'period_from', (t.f).period_from, 'period_to', (t.f).period_to, 'direct_unit_id', t.direct_unit_id,
                'is_provisional', COALESCE((t.f).is_provisional, false), 'labor_amount', round(COALESCE((t.f).labor_amount, 0) * t.ratio * t.frac, 2),
                'quantity', (t.f).quantity, 'quantity_unit', (t.f).quantity_unit_code, 'source_point_id', (t.f).source_point_id,
                'principle', (t.f).prin, 'days_total', ((t.f).period_to - (t.f).period_from) + 1,
                'days_in', GREATEST(0, LEAST((t.f).period_to, s.period_to) - GREATEST((t.f).period_from, s.period_from) + 1),
                'amount_full', round(t.pbase, 2), 'cash_date', COALESCE((t.f).paid_on, (t.f).invoice_date),
                'fuel_kwh', (t.f).fuel_kwh, 'co2_kg', round(COALESCE((t.f).co2_kg, 0) * t.ratio * t.frac, 3),
                'co2_cost_gross', round(COALESCE((t.f).co2_cost_gross, 0) * t.ratio * t.frac, 2), 'billing_mode', t.billing_mode_code)
                ORDER BY t.item_id, t.split_id),
           (SELECT ct2.sort FROM cost_types_immo ct2 WHERE ct2.code = t.cost_type_code)
      FROM typed t GROUP BY t.cost_type_code;
    GET DIAGNOSTICS v_n = ROW_COUNT;

    -- Hinweise zur Abgrenzung: Leistungszeitraum ragt über den Abrechnungszeitraum (nur anteilig angesetzt) und Abflussprinzip je Kostenposition
    FOR r IN SELECT x.cost_type_code, x.item_id, min(x.title) AS title, min(x.invoice_no) AS invoice_no, min(x.pfrom)::date AS pfrom, min(x.pto)::date AS pto,
                    min(x.days_total) AS days_total, min(x.days_in) AS days_in, sum(x.amount) AS amount_in, sum(x.amount_full) AS amount_full, bool_or(x.cash) AS cash, min(x.cash_date)::date AS cash_date
               FROM (SELECT c.cost_type_code, (e ->> 'item_id')::integer AS item_id, e ->> 'title' AS title, e ->> 'invoice_no' AS invoice_no, e ->> 'period_from' AS pfrom, e ->> 'period_to' AS pto,
                            (e ->> 'days_total')::integer AS days_total, (e ->> 'days_in')::integer AS days_in, (e ->> 'amount')::numeric AS amount, (e ->> 'amount_full')::numeric AS amount_full,
                            (e ->> 'principle') = 'cash_basis' AS cash, e ->> 'cash_date' AS cash_date
                       FROM settlement_cost_totals_immo c CROSS JOIN LATERAL jsonb_array_elements(COALESCE(c.source_items, '[]'::jsonb)) e WHERE c.settlement_id = s.id) x
              GROUP BY x.cost_type_code, x.item_id
             HAVING bool_or(x.cash) OR min(x.days_in) < min(x.days_total) ORDER BY x.cost_type_code, x.item_id LOOP
        IF r.cash THEN
            PERFORM immo_p1_finding_add(s.id, 'costs', 'COST-CASH-BASIS', 'info',
                'Kostenposition ' || COALESCE(r.title, r.invoice_no, r.item_id::text) || ' (' || r.cost_type_code || ') nach dem Abflussprinzip voll in diesem Zeitraum angesetzt (Betrag ' || immo_p1_fmt(r.amount_in, 2)
                || ' EUR, Datum ' || COALESCE(to_char(r.cash_date, 'DD.MM.YYYY'), 'fehlt') || '); Leistungszeitraum ' || to_char(r.pfrom, 'DD.MM.YYYY') || ' bis ' || to_char(r.pto, 'DD.MM.YYYY')
                || '. Das Abflussprinzip kann bei Betriebskosten zulässig sein, wenn es nicht zu Mehrbelastungen durch Mieterwechsel führt (BGH VIII ZR 49/07 lässt beide Methoden zu); bitte prüfen',
                p_cost_type => r.cost_type_code, p_amount => r.amount_in, p_params => jsonb_build_object('cost_item_id', r.item_id, 'cash_date', r.cash_date, 'amount_full', r.amount_full),
                p_legal_ref => 'BGH VIII ZR 49/07', p_consequence => 'Der Wechsel zwischen Abfluss- und Leistungsprinzip kann bei Mieterwechsel zu Mehrbelastungen führen; Auswahl begründen');
        ELSE
            PERFORM immo_p1_finding_add(s.id, 'costs', 'COST-PERIOD-PRORATED', 'info',
                'Kostenposition ' || COALESCE(r.title, r.invoice_no, r.item_id::text) || ' (' || r.cost_type_code || ') nur anteilig angesetzt: ' || r.days_in || ' von ' || r.days_total || ' Tagen, Betrag '
                || immo_p1_fmt(r.amount_in, 2) || ' von ' || immo_p1_fmt(r.amount_full, 2) || ' EUR (Leistungszeitraum ' || to_char(r.pfrom, 'DD.MM.YYYY') || ' bis ' || to_char(r.pto, 'DD.MM.YYYY')
                || '); die übrigen ' || (r.days_total - r.days_in) || ' Tage gehören zu einem anderen Abrechnungszeitraum',
                p_cost_type => r.cost_type_code, p_amount => r.amount_in,
                p_params => jsonb_build_object('cost_item_id', r.item_id, 'days_in', r.days_in, 'days_total', r.days_total, 'days_rest', r.days_total - r.days_in, 'amount_in', r.amount_in, 'amount_full', r.amount_full),
                p_legal_ref => '§ 556 Abs. 3 BGB; BGH VIII ZR 49/07', p_consequence => 'Anteilige Abgrenzung nach Tagen des Leistungszeitraums; der Rest wird in der Abrechnung des anderen Zeitraums angesetzt');
        END IF;
    END LOOP;
    FOR r IN SELECT c.id AS item_id, c.title, c.cost_type_code FROM cost_items_immo c JOIN cost_item_statuses_immo st ON st.code = c.status_code AND st.counts_in_settlement
              WHERE COALESCE(NULLIF(c.cost_principle_code, ''), s.cost_principle_code) = 'cash_basis' AND c.paid_on IS NULL AND c.invoice_date IS NULL
                AND (c.billing_group_id = s.billing_group_id OR c.building_id = ANY (v_bld) OR c.plot_id = ANY (v_plots) OR c.unit_id = ANY (v_units)) LOOP
        PERFORM immo_p1_finding_add(s.id, 'costs', 'COST-CASH-BASIS', 'warning',
            'Kostenposition ' || COALESCE(r.title, r.item_id::text) || ' (' || r.cost_type_code || ') soll nach dem Abflussprinzip angesetzt werden, hat aber weder Zahlungs- noch Rechnungsdatum und wird nicht angesetzt',
            p_cost_type => r.cost_type_code, p_params => jsonb_build_object('cost_item_id', r.item_id));
    END LOOP;

    FOR r IN SELECT c.cost_type_code, c.gross_total FROM settlement_cost_totals_immo c WHERE c.settlement_id = s.id AND c.is_estimated LOOP
        PERFORM immo_p1_finding_add(s.id, 'costs', 'cost_provisional', 'warning', 'Kostenart ' || r.cost_type_code || ' enthält vorläufige Belege',
            p_cost_type => r.cost_type_code, p_amount => r.gross_total);
    END LOOP;
    SELECT COALESCE(sum(c.gross_total), 0) INTO v_total FROM settlement_cost_totals_immo c WHERE c.settlement_id = s.id;
    RETURN jsonb_build_object('step', 'costs', 'cost_types', v_n, 'gross_total', v_total);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Schritt 5 und 6: Platzhalter. Die Pakete p1e-heating.sql und p1f-co2.sql ersetzen diese Funktionen (CREATE OR REPLACE).
-- Solange sie nicht ersetzt sind, werden Heiz- und Warmwasserkosten NICHT verteilt (Schritt 7 überspringt sie) und ein Befund legt das offen.
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p1_step_heating(p_settlement_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r record; v_n integer := 0; v_applies boolean;
BEGIN
    v_applies := immo_p1_heating_applies(p_settlement_id);
    IF v_applies THEN
        FOR r IN SELECT c.cost_type_code, c.allocable_total FROM settlement_cost_totals_immo c
                  WHERE c.settlement_id = p_settlement_id AND immo_p1_is_heating_cost_type(c.cost_type_code) AND COALESCE(c.allocable_total, 0) <> 0 LOOP
            v_n := v_n + 1;
            PERFORM immo_p1_finding_add(p_settlement_id, 'heating', 'HEATING-NOT-DISTRIBUTED', 'blocking',
                'Heizkosten noch nicht nach HeizkostenV verteilt: Kostenart ' || r.cost_type_code || ' (' || r.allocable_total || ' EUR) bleibt unverteilt',
                p_cost_type => r.cost_type_code, p_amount => r.allocable_total, p_legal_ref => '§§ 7 bis 9b HeizkostenV',
                p_consequence => 'Die Kosten sind in der Abrechnung nicht verteilt; Festschreiben erst nach Verteilung der Heizkosten');
        END LOOP;
    END IF;
    RETURN jsonb_build_object('step', 'heating', 'implemented', false, 'applies', v_applies, 'cost_types_pending', v_n);
END
$$;

CREATE OR REPLACE FUNCTION immo_p1_step_co2(p_settlement_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_n integer := 0; r record;
BEGIN
    FOR r IN SELECT c.cost_type_code, sum((e ->> 'co2_cost_gross')::numeric) AS co2_cost, sum((e ->> 'co2_kg')::numeric) AS co2_kg
               FROM settlement_cost_totals_immo c CROSS JOIN LATERAL jsonb_array_elements(COALESCE(c.source_items, '[]'::jsonb)) e
              WHERE c.settlement_id = p_settlement_id GROUP BY c.cost_type_code
             HAVING COALESCE(sum((e ->> 'co2_cost_gross')::numeric), 0) <> 0 OR COALESCE(sum((e ->> 'co2_kg')::numeric), 0) <> 0 LOOP
        v_n := v_n + 1;
        PERFORM immo_p1_finding_add(p_settlement_id, 'co2', 'CO2-NOT-SPLIT', 'warning',
            'CO2-Kosten noch nicht nach CO2KostAufG aufgeteilt: Kostenart ' || r.cost_type_code || ' (' || COALESCE(r.co2_cost, 0) || ' EUR, ' || COALESCE(r.co2_kg, 0) || ' kg)',
            p_cost_type => r.cost_type_code, p_amount => r.co2_cost, p_legal_ref => 'CO2KostAufG',
            p_consequence => 'Kürzungsrecht des Mieters, wenn die CO2-Kosten nicht aufgeteilt ausgewiesen werden');
    END LOOP;
    RETURN jsonb_build_object('step', 'co2', 'implemented', false, 'items_with_co2', v_n);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Schritt 7: Verteilung der nicht-heizungsbezogenen Kosten nach Schlüsseln (Daten: alloc_rules_immo und Teile)
-- ---------------------------------------------------------------------------------------------------------------------

-- Zahl für Erläuterungstexte (Dezimalkomma, ohne Tausendertrennung)
CREATE OR REPLACE FUNCTION immo_p1_fmt(p_value numeric, p_scale integer DEFAULT 2) RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p_value IS NULL THEN '' ELSE replace(trim(to_char(round(p_value, p_scale), 'FM999999999990' || CASE WHEN p_scale > 0 THEN '.' || repeat('0', p_scale) ELSE '' END)), '.', ',') END
$$;

-- Nutzungsklasse eines Vertrags (Mietvertragskopf, sonst nach Vertragsart)
CREATE OR REPLACE FUNCTION immo_p1_usage_class(p_contract integer) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN p_contract IS NULL THEN NULL ELSE COALESCE(
        (SELECT l.usage_class_code FROM leases_immo l WHERE l.contract_id = p_contract),
        (SELECT CASE c.contract_type_code WHEN 'lease_residential' THEN 'residential' WHEN 'lease_commercial' THEN 'commercial' END FROM contracts_immo c WHERE c.id = p_contract)) END
$$;

-- Faktor der Teilnahme einer Einheit am Regelteil (Scopes): keine Zeile = 1, nicht einbezogen = 0, sonst der Faktor; genauester Treffer gewinnt
CREATE OR REPLACE FUNCTION immo_p1_scope_factor(p_part integer, p_unit integer, p_contract integer, p_on date) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT COALESCE((
        SELECT CASE WHEN NOT COALESCE(sc.is_included, true) THEN 0 ELSE COALESCE(sc.factor, 1) END
          FROM alloc_rule_part_scopes_immo sc
         WHERE p_part IS NOT NULL AND sc.part_id = p_part AND sc.valid_from <= p_on AND (sc.valid_to IS NULL OR sc.valid_to >= p_on)
           AND (sc.unit_id IS NULL OR sc.unit_id = p_unit)
           AND (sc.contract_id IS NULL OR sc.contract_id = p_contract)
           AND (sc.unit_type_code IS NULL OR sc.unit_type_code = (SELECT u.unit_type_code FROM units_immo u WHERE u.id = p_unit))
           AND (sc.usage_class_code IS NULL OR sc.usage_class_code = immo_p1_usage_class(p_contract))
         ORDER BY (sc.contract_id IS NOT NULL) DESC, (sc.unit_id IS NOT NULL) DESC, (sc.unit_type_code IS NOT NULL) DESC, (sc.usage_class_code IS NOT NULL) DESC, sc.valid_from DESC, sc.id DESC
         LIMIT 1), 1)
$$;

-- Darf die Kostenart diesem Vertrag in Rechnung gestellt werden? o_reason: not_allocable_residential, not_allocable_commercial, not_agreed
CREATE OR REPLACE FUNCTION immo_p1_chargeable(p_contract integer, p_cost_type text, p_on date, OUT o_ok boolean, OUT o_reason text) LANGUAGE plpgsql STABLE AS $$
DECLARE v_class text; v_agreed boolean; v_clause boolean;
BEGIN
    o_ok := true; o_reason := NULL;
    IF p_contract IS NULL THEN RETURN; END IF;
    v_class := immo_p1_usage_class(p_contract);
    IF NOT immo_p1_ct_allocable(p_cost_type, v_class, p_on) THEN
        o_ok := false;
        o_reason := CASE WHEN v_class IN ('residential', 'mixed', 'owner_occupied') THEN 'not_allocable_residential' ELSE 'not_allocable_commercial' END;
        RETURN;
    END IF;
    SELECT a.is_agreed INTO v_agreed FROM lease_cost_agreements_immo a
     WHERE a.contract_id = p_contract AND a.cost_type_code = p_cost_type AND a.valid_from <= p_on AND (a.valid_to IS NULL OR a.valid_to >= p_on)
     ORDER BY a.valid_from DESC, a.id DESC LIMIT 1;
    IF FOUND THEN
        IF NOT COALESCE(v_agreed, true) THEN o_ok := false; o_reason := 'not_agreed'; END IF;
    ELSE
        SELECT COALESCE(ct.needs_contract_clause, false) INTO v_clause FROM cost_types_immo ct WHERE ct.code = p_cost_type;
        IF COALESCE(v_clause, false) THEN o_ok := false; o_reason := 'not_agreed'; END IF;
    END IF;
END
$$;

-- gültige Verteilregel (ohne Folgeregel) einer Kostenart an einem Tag: Profil, dann Geltungsbereich (Haus vor Abrechnungskreis vor Grundstück), dann neuester Beginn
CREATE OR REPLACE FUNCTION immo_p1_rule_at(p_sid integer, p_cost_type text, p_on date) RETURNS integer LANGUAGE plpgsql STABLE AS $$
DECLARE s settlements_immo%ROWTYPE; v_profile text; v_id integer;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_sid;
    v_profile := COALESCE(s.calc_profile_code, 'legal');
    SELECT r.id INTO v_id FROM alloc_rules_immo r
     WHERE r.cost_type_code = p_cost_type AND r.parent_rule_id IS NULL AND r.valid_from <= p_on AND (r.valid_to IS NULL OR r.valid_to >= p_on)
       AND r.calc_profile_code IN (v_profile, 'legal')
       AND (r.billing_group_id = s.billing_group_id
            OR r.building_id IN (SELECT x.building_id FROM immo_p1_group_buildings(s.billing_group_id, s.period_from, s.period_to) x)
            OR r.plot_id IN (SELECT x.plot_id FROM immo_p1_group_plots(s.billing_group_id, s.period_from, s.period_to) x))
     ORDER BY (r.calc_profile_code = v_profile) DESC, (r.building_id IS NOT NULL) DESC, (r.billing_group_id IS NOT NULL) DESC, r.valid_from DESC, r.id DESC LIMIT 1;
    RETURN v_id;
END
$$;

-- Kennzahlwert für den Schlüssel: Abrechnungs- und beheizte Fläche fallen ohne eigenen Wert auf Wohnfläche, dann Nutzfläche zurück (§ 556a Abs. 1 BGB: Wohnfläche ist der Grundsatz)
CREATE OR REPLACE FUNCTION immo_p1_key_metric(p_metric text, p_on date, p_unit integer) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT COALESCE(immo_metric_value(p_metric, p_on, p_unit),
                    CASE WHEN p_metric IN ('billing_area', 'heated_area') THEN COALESCE(immo_metric_value('living_area', p_on, p_unit), immo_metric_value('usable_area', p_on, p_unit)) END)
$$;

-- Schlüsselwerte je Mieterzeile für einen Regelteil.
-- Rückgabe: tenant_id (NULL = Allgemeinverbrauch, trägt der Vermieter), kd = Schlüsselwert, tnum/tden = Zeiteinheiten der Nutzung und des Fensters.
-- Zeitgewichtet (time_weighted): kd = Summe Wert mal Zeiteinheiten der Segmente; sonst fester Einheitenwert, aufgeteilt auf die Nutzer der Einheit nach Tagen.
-- Leerstand und Eigennutzung (Vermieterseite) tragen mit (landlord_bears) oder bleiben aus dem Schlüssel (spread_to_tenants).
CREATE OR REPLACE FUNCTION immo_p1_part_keys(p_sid integer, p_part alloc_rule_parts_immo, p_vacancy text, p_time_basis text, p_win_from date, p_win_to date, p_split text DEFAULT NULL)
RETURNS TABLE (tenant_id integer, kd numeric, tnum numeric, tden numeric) LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_key  text := p_part.key_type_code;
    v_tw   boolean := COALESCE(p_part.time_weighted, false);
    v_tb   text := COALESCE(p_part.time_basis_code, p_time_basis, 'days');
    v_vac  text := COALESCE(p_part.vacancy_mode_code, p_vacancy, 'landlord_bears');
    v_tden numeric := immo_p1_time_units(p_win_from, p_win_to, COALESCE(p_part.time_basis_code, p_time_basis, 'days'));
    v_split text := COALESCE(p_split, p_part.tenancy_split_code, 'by_days');
    v_thr  numeric := p_part.area_fallback_threshold_pct;
    v_pol  text := p_part.missing_meter_policy_code;
BEGIN
    IF v_key = 'metric' AND p_part.metric_type_code IS NULL THEN
        PERFORM immo_raise('param', 'Der Regelteil mit Schlüssel Kennzahl hat keine Kennzahl', jsonb_build_object('part_id', p_part.id));
    END IF;
    IF v_key IN ('metric', 'equal', 'fixed_weights', 'flat_per_unit') THEN
        RETURN QUERY
        WITH tg AS (
            SELECT t.id AS tid, t.unit_id AS uid, t.contract_id AS cid, rk.is_landlord_side AS ll, g.segment_from AS sf, g.days AS gd,
                   immo_p1_time_units(g.segment_from, g.segment_to, v_tb) AS tau,
                   immo_p1_scope_factor(p_part.id, t.unit_id, t.contract_id, g.segment_from) AS fac
              FROM settlement_tenants_immo t
              JOIN recipient_kinds_immo rk ON rk.code = t.recipient_kind_code
              JOIN settlement_segments_immo g ON g.settlement_id = t.settlement_id AND g.segment_from >= t.use_from AND g.segment_to <= t.use_to
                                              AND g.segment_from >= p_win_from AND g.segment_to <= p_win_to
             WHERE t.settlement_id = p_sid
        ), w AS (
            SELECT tg.*, tg.fac * CASE
                       WHEN v_key = 'metric' THEN COALESCE(immo_p1_key_metric(p_part.metric_type_code, tg.sf, tg.uid), 0)
                       WHEN v_key IN ('equal', 'flat_per_unit') THEN 1
                       ELSE COALESCE((SELECT x.weight FROM alloc_rule_part_weights_immo x
                                       WHERE x.part_id = p_part.id AND (x.unit_id = tg.uid OR x.contract_id = tg.cid)
                                         AND x.valid_from <= tg.sf AND (x.valid_to IS NULL OR x.valid_to >= tg.sf)
                                       ORDER BY (x.contract_id IS NOT NULL) DESC, x.valid_from DESC, x.id DESC LIMIT 1), 0) END AS wt
              FROM tg
        ), a AS (
            SELECT w.tid, w.uid, bool_or(w.ll) AS ll, sum(w.wt * w.tau) AS wtau, sum(w.wt * w.gd) AS wdays, sum(w.gd) AS days, sum(w.tau) AS tsum
              FROM w GROUP BY w.tid, w.uid
        ), u AS (
            SELECT a.*, sum(a.wdays) OVER (PARTITION BY a.uid) AS wd_u, sum(a.days) OVER (PARTITION BY a.uid) AS ad_u,
                   sum(a.days) FILTER (WHERE NOT a.ll) OVER (PARTITION BY a.uid) AS bd_u
              FROM a
        )
        SELECT u.tid,
               CASE WHEN u.ll AND v_vac = 'spread_to_tenants' THEN 0::numeric
                    WHEN v_tw THEN u.wtau
                    WHEN v_vac = 'spread_to_tenants' THEN (u.wd_u / NULLIF(u.ad_u, 0)) * u.days / NULLIF(u.bd_u, 0)
                    ELSE (u.wd_u / NULLIF(u.ad_u, 0)) * u.days / NULLIF(u.ad_u, 0) END,
               u.tsum, v_tden
          FROM u;
    ELSIF v_key = 'consumption' THEN
        RETURN QUERY
        WITH mv AS (
            SELECT m.meter_point_id AS pid, g.id AS gid, g.segment_from AS sf, g.segment_to AS st, g.days AS gd, m.basis_code AS bc, m.quantity AS q,
                   sum(m.quantity) FILTER (WHERE m.basis_code = 'time_share') OVER (PARTITION BY m.meter_point_id) AS remq,
                   CASE v_split WHEN 'by_months' THEN immo_p1_time_units(g.segment_from, g.segment_to, 'months')
                                WHEN 'by_degree_days' THEN immo_degree_share(g.segment_from - 1, g.segment_to, g.segment_to)
                                ELSE g.days::numeric END AS ws
              FROM settlement_meter_values_immo m
              JOIN settlement_segments_immo g ON g.id = m.segment_id
              JOIN meter_points_immo mp ON mp.id = m.meter_point_id
             WHERE m.settlement_id = p_sid AND mp.meter_class_code = p_part.meter_class_code
        ), mv2 AS (
            SELECT mv.*, CASE WHEN mv.bc = 'time_share' THEN mv.remq * mv.ws / NULLIF(sum(mv.ws) FILTER (WHERE mv.bc = 'time_share') OVER (PARTITION BY mv.pid), 0) ELSE mv.q END AS qq
              FROM mv
             WHERE mv.sf >= p_win_from AND mv.st <= p_win_to
        ), asg AS (
            -- Zuordnung je Messstelle und Segment: Einheit oder Verteilung nach Gewicht
            SELECT m.pid, m.gid, m.sf, m.qq, ma.target_code, ma.unit_id AS aunit,
                   CASE WHEN ma.target_code = 'spread'
                        THEN COALESCE(ma.weight, immo_metric_value(ma.weight_metric_type_code, m.sf, ma.unit_id), 0)
                             / NULLIF(sum(COALESCE(ma.weight, immo_metric_value(ma.weight_metric_type_code, m.sf, ma.unit_id), 0))
                                      FILTER (WHERE ma.target_code = 'spread') OVER (PARTITION BY m.pid, m.gid), 0)
                        ELSE 1 END AS share
              FROM mv2 m JOIN meter_assignments_immo ma ON ma.meter_point_id = m.pid AND ma.valid_from <= m.sf AND (ma.valid_to IS NULL OR ma.valid_to >= m.sf)
                                                       AND ma.target_code IN ('unit', 'spread', 'common', 'building', 'plot')
        ), tg AS (
            SELECT t.id AS tid, t.unit_id AS uid, rk.is_landlord_side AS ll, g.id AS gid, g.segment_from AS sf, g.days AS gd,
                   immo_p1_scope_factor(p_part.id, t.unit_id, t.contract_id, g.segment_from) AS fac,
                   (SELECT COALESCE(sum(x.qq * x.share), 0) FROM asg x WHERE x.gid = g.id AND x.target_code IN ('unit', 'spread') AND x.aunit = t.unit_id) AS cons,
                   EXISTS (SELECT 1 FROM asg x WHERE x.target_code IN ('unit', 'spread') AND x.aunit = t.unit_id) AS metered,
                   immo_metric_value(p_part.fallback_metric_type_code, g.segment_from, t.unit_id) AS fbm
              FROM settlement_tenants_immo t
              JOIN recipient_kinds_immo rk ON rk.code = t.recipient_kind_code
              JOIN settlement_segments_immo g ON g.settlement_id = t.settlement_id AND g.segment_from >= t.use_from AND g.segment_to <= t.use_to
                                              AND g.segment_from >= p_win_from AND g.segment_to <= p_win_to
             WHERE t.settlement_id = p_sid
        ), a AS (
            SELECT tg.tid, tg.uid, bool_or(tg.ll) AS ll, sum(tg.cons * tg.fac) AS kd0, bool_and(tg.metered) AS metered,
                   sum(COALESCE(tg.fbm, 0) * tg.fac * tg.gd) AS fm
              FROM tg GROUP BY tg.tid, tg.uid
        ), est AS (
            SELECT a.*,
                   sum(a.kd0) FILTER (WHERE a.metered AND NOT a.ll) OVER () AS kd_m, sum(a.fm) FILTER (WHERE a.metered AND NOT a.ll) OVER () AS fm_m,
                   sum(a.fm) FILTER (WHERE NOT a.metered AND NOT a.ll) OVER () AS fm_u, sum(a.fm) FILTER (WHERE NOT a.ll) OVER () AS fm_all
              FROM a
        )
        SELECT e.tid,
               CASE WHEN e.ll AND v_vac = 'spread_to_tenants' THEN 0::numeric
                    WHEN v_pol = 'metric_estimate' AND NOT e.metered THEN COALESCE(e.kd_m / NULLIF(e.fm_m, 0), 0) * e.fm
                    WHEN v_pol = 'area_fallback_all' AND v_thr IS NOT NULL AND COALESCE(e.fm_u, 0) / NULLIF(e.fm_all, 0) * 100 > v_thr THEN e.fm
                    ELSE e.kd0 END,
               0::numeric, v_tden
          FROM est e
        UNION ALL
        -- Allgemeinverbrauch (Zuordnung allgemein, Haus oder Grundstück) nur, wenn der Regelteil ihn einbezieht; trägt der Vermieter
        SELECT NULL::integer, COALESCE(sum(x.qq), 0), 0::numeric, v_tden
          FROM asg x WHERE COALESCE(p_part.include_common, false) AND x.target_code IN ('common', 'building', 'plot')
         HAVING COALESCE(p_part.include_common, false) AND COALESCE(sum(x.qq), 0) <> 0;
    ELSE
        RETURN;
    END IF;
END
$$;

-- Zeilen einfügen: Beträge je Zeile auf den Rundungsmaßstab; im gesetzlichen Profil wird der Rundungsrest der größten Zeile zugeschlagen
-- (Summe der Zeilen = Teilbetrag). p_rows ist eine JSON-Liste roher Zeilen. Rückgabe: Summe der eingefügten Beträge.
CREATE OR REPLACE FUNCTION immo_p1_emit_lines(p_sid integer, p_cost_type text, p_rows jsonb, p_scale integer, p_slice numeric, p_compensate boolean) RETURNS numeric LANGUAGE plpgsql AS $$
DECLARE v_sum numeric; v_raw numeric; v_label text;
BEGIN
    IF p_rows IS NULL OR jsonb_typeof(p_rows) <> 'array' OR jsonb_array_length(p_rows) = 0 THEN RETURN 0; END IF;
    SELECT ct.name INTO v_label FROM cost_types_immo ct WHERE ct.code = p_cost_type;
    SELECT COALESCE(sum((e ->> 'raw_amount')::numeric), 0) INTO v_raw FROM jsonb_array_elements(p_rows) e;
    WITH x AS (
        SELECT * FROM jsonb_to_recordset(p_rows) AS r(tenant_id integer, unit_id integer, contract_id integer, recipient_kind text, line_kind text, part_role text,
               key_type text, rule_part_id integer, key_value numeric, key_total numeric, key_unit text, time_share numeric, time_num numeric, time_den numeric,
               time_basis text, basis_amount numeric, raw_amount numeric, explanation text, is_estimated boolean, estimate_note text, key_label text, sort integer)
    ), r AS (
        SELECT x.*, round(x.raw_amount, p_scale) AS ra,
               CASE WHEN p_compensate AND p_slice IS NOT NULL AND abs(v_raw - p_slice) < 0.0001
                    THEN round(p_slice, p_scale) - sum(round(x.raw_amount, p_scale)) OVER () ELSE 0 END AS diff,
               row_number() OVER (ORDER BY abs(x.raw_amount) DESC, x.tenant_id NULLS LAST, x.unit_id NULLS LAST) AS rn
          FROM x
    ), ins AS (
        INSERT INTO settlement_lines_immo (settlement_id, settlement_tenant_id, cost_type_code, rule_part_id, unit_id, contract_id, recipient_kind_code, line_kind_code,
               part_role_code, key_type_code, key_value, key_total, key_unit_code, time_share, basis_amount, amount, explanation, is_estimated, estimate_note, sort,
               time_basis_code, time_numerator, time_denominator, key_label, cost_type_label)
        SELECT p_sid, r.tenant_id, p_cost_type, r.rule_part_id, r.unit_id, r.contract_id, r.recipient_kind, COALESCE(r.line_kind, 'cost_share'),
               r.part_role, r.key_type, r.key_value, r.key_total, r.key_unit, r.time_share, round(r.basis_amount, 2),
               r.ra + CASE WHEN r.rn = 1 THEN r.diff ELSE 0 END,
               r.explanation || CASE WHEN r.rn = 1 AND r.diff <> 0 THEN ' (Rundungsausgleich ' || immo_p1_fmt(r.diff, p_scale) || ')' ELSE '' END,
               COALESCE(r.is_estimated, false), r.estimate_note, COALESCE(r.sort, 0), r.time_basis, r.time_num, r.time_den, r.key_label, v_label
          FROM r
        RETURNING amount
    )
    SELECT COALESCE(sum(amount), 0) INTO v_sum FROM ins;
    RETURN v_sum;
END
$$;

-- Direktzurechnung eines Betrags an eine Einheit: die Nutzer der Einheit tragen nach Tagen ihrer Nutzung im Zeitraum (Vermieterseite: Leerstand, Eigennutzung)
CREATE OR REPLACE FUNCTION immo_p1_distribute_direct(p_sid integer, p_cost_type text, p_unit integer, p_amount numeric, p_from date, p_to date, p_scale integer,
        p_compensate boolean, p_part_id integer, p_part_role text, p_recipient_override text, p_profile text, p_explain text) RETURNS numeric LANGUAGE plpgsql AS $$
DECLARE v_rows jsonb; v_total numeric; v_sum numeric := 0; k record; v_ok boolean; v_why text; v_ll boolean;
BEGIN
    IF p_amount IS NULL OR p_amount = 0 THEN RETURN 0; END IF;
    SELECT sum(GREATEST(0, LEAST(t.use_to, p_to) - GREATEST(t.use_from, p_from) + 1)) INTO v_total FROM settlement_tenants_immo t WHERE t.settlement_id = p_sid AND t.unit_id = p_unit;
    IF COALESCE(v_total, 0) = 0 THEN
        -- Einheit nicht im Abrechnungskreis oder ohne Nutzer im Zeitraum: trägt der Vermieter
        v_rows := jsonb_build_array(jsonb_build_object('unit_id', p_unit, 'recipient_kind', 'owner_use', 'line_kind', 'owner_share', 'part_role', p_part_role, 'key_type', 'direct',
                  'rule_part_id', p_part_id, 'basis_amount', p_amount, 'raw_amount', p_amount, 'explanation', p_explain || ': Einheit ohne Nutzer im Zeitraum, Vermieter trägt', 'key_label', 'Direktzuordnung'));
        PERFORM immo_p1_finding_add(p_sid, 'distribute', 'direct_unit_not_used', 'warning', 'Die direkt zugeordnete Einheit hat im Zeitraum keinen Nutzer; der Betrag bleibt beim Vermieter',
            p_cost_type => p_cost_type, p_unit => p_unit, p_amount => p_amount);
        RETURN immo_p1_emit_lines(p_sid, p_cost_type, v_rows, p_scale, p_amount, false);
    END IF;
    SELECT jsonb_agg(jsonb_build_object(
               'tenant_id', CASE WHEN c.ok OR rk.is_landlord_side OR p_profile = 'replica' THEN t.id END,
               'unit_id', t.unit_id, 'contract_id', t.contract_id,
               'recipient_kind', CASE WHEN p_recipient_override IS NOT NULL THEN p_recipient_override WHEN NOT c.ok AND NOT rk.is_landlord_side AND p_profile <> 'replica' THEN 'owner_use' ELSE t.recipient_kind_code END,
               'line_kind', CASE WHEN p_part_role = 'pre_deduction' THEN 'pre_deduction'
                                 WHEN COALESCE(p_recipient_override, t.recipient_kind_code) = 'vacancy' THEN 'vacancy_share'
                                 WHEN COALESCE(p_recipient_override, t.recipient_kind_code) = 'owner_use' OR (NOT c.ok AND p_profile <> 'replica') THEN 'owner_share'
                                 ELSE 'direct_cost' END,
               'part_role', p_part_role, 'key_type', 'direct', 'rule_part_id', p_part_id, 'key_value', od.d, 'key_total', v_total,
               'time_share', od.d / ((p_to - p_from) + 1), 'time_num', od.d, 'time_den', (p_to - p_from) + 1, 'time_basis', 'days',
               'basis_amount', p_amount, 'raw_amount', p_amount * od.d / v_total * c.ratio,
               'explanation', p_explain || ': Einheit ' || COALESCE(t.unit_label, '') || ', ' || od.d || ' von ' || v_total || ' Tagen' || CASE WHEN NOT c.ok THEN ' (nicht umlagefähig oder nicht vereinbart: ' || c.why || ')' ELSE '' END
                              || CASE WHEN cp.f > 0 AND cp.f < 1 THEN ' (Anteil der Umlagefähigkeit ' || cp.dok || ' von ' || cp.dtot || ' Tagen)' ELSE '' END,
               'key_label', 'Direktzuordnung', 'sort', 0) ORDER BY t.use_from, t.id)
      INTO v_rows
      FROM settlement_tenants_immo t
      JOIN recipient_kinds_immo rk ON rk.code = t.recipient_kind_code
      CROSS JOIN LATERAL (SELECT GREATEST(0, LEAST(t.use_to, p_to) - GREATEST(t.use_from, p_from) + 1) AS d) od
      CROSS JOIN LATERAL (SELECT x.o_frac AS f, x.o_reason AS why0, x.o_days_ok AS dok, x.o_days_total AS dtot
                            FROM immo_p9d_chargeable_part(p_sid, t.contract_id, p_cost_type, GREATEST(t.use_from, p_from), LEAST(t.use_to, p_to)) x) cp
      CROSS JOIN LATERAL (SELECT (v.why IS NULL) AS ok, v.why, v.ratio FROM (VALUES (1, cp.f, NULL::text), (2, 1 - cp.f, cp.why0)) v(n, ratio, why)
                           WHERE (v.n = 1 AND cp.f > 0) OR (v.n = 2 AND cp.f < 1)) c
     WHERE t.settlement_id = p_sid AND t.unit_id = p_unit AND od.d > 0;
    FOR k IN SELECT t.id, t.contract_id, t.unit_id, c.why FROM settlement_tenants_immo t
              CROSS JOIN LATERAL (SELECT x.o_ok AS ok, x.o_reason AS why FROM immo_p1_chargeable(t.contract_id, p_cost_type, LEAST(t.use_to, p_to)) x) c
             WHERE t.settlement_id = p_sid AND t.unit_id = p_unit AND NOT c.ok AND t.use_from <= p_to AND t.use_to >= p_from LOOP
        PERFORM immo_p1_finding_add(p_sid, 'distribute', CASE WHEN k.why = 'not_agreed' THEN 'COST-NOT-AGREED' ELSE 'COST-NOT-ALLOCABLE-RESIDENTIAL' END,
            CASE WHEN p_profile = 'replica' THEN (CASE WHEN k.why = 'not_agreed' THEN 'warning' ELSE 'blocking' END) ELSE 'info' END,
            CASE WHEN p_profile = 'replica' THEN 'Kostenart ' || p_cost_type || ' wird dem Mieter berechnet, obwohl sie nicht umlagefähig oder nicht vereinbart ist'
                 ELSE 'Kostenart ' || p_cost_type || ' ist nicht umlagefähig oder nicht vereinbart; der Anteil bleibt beim Vermieter' END,
            p_cost_type => p_cost_type, p_unit => k.unit_id, p_contract => k.contract_id, p_tenant => k.id, p_params => jsonb_build_object('reason', k.why, 'profile', p_profile),
            p_legal_ref => CASE WHEN k.why = 'not_agreed' THEN '§ 556 Abs. 1 BGB' ELSE '§ 556 Abs. 1 BGB, § 2 BetrKV' END,
            p_consequence => 'Nur vereinbarte und umlagefähige Betriebskosten dürfen umgelegt werden');
    END LOOP;
    RETURN immo_p1_emit_lines(p_sid, p_cost_type, v_rows, p_scale, p_amount, p_compensate);
END
$$;

-- Verteilung eines Regelteils: Teilbetrag p_slice nach den Schlüsselwerten der Mieterzeilen im Fenster. Rückgabe: {assigned, landlord_side}
CREATE OR REPLACE FUNCTION immo_p1_distribute_part(p_sid integer, p_cost_type text, p_part alloc_rule_parts_immo, p_slice numeric, p_win_from date, p_win_to date,
        p_vacancy text, p_time_basis text, p_scale integer, p_profile text, p_implicit boolean) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_key   text := p_part.key_type_code;
    v_tw    boolean := COALESCE(p_part.time_weighted, false);
    v_vac   text := COALESCE(p_part.vacancy_mode_code, p_vacancy, 'landlord_bears');
    v_tb    text := COALESCE(p_part.time_basis_code, p_time_basis, 'days');
    v_rows  jsonb;
    v_tot   numeric;
    v_unit  text;
    v_label text;
    v_comp  boolean := (p_profile = 'legal');
    v_sum   numeric := 0;
    v_role  text := COALESCE(p_part.part_role_code, 'general');
    v_flat  numeric := p_part.flat_amount;
    v_tden  numeric := immo_p1_time_units(p_win_from, p_win_to, COALESCE(p_part.time_basis_code, p_time_basis, 'days'));
    k       record;
    v_np    integer := 0;
    v_pdays numeric := (p_win_to - p_win_from) + 1;
BEGIN
    IF v_key = 'direct' THEN
        IF p_part.direct_unit_id IS NULL THEN
            PERFORM immo_p1_finding_add(p_sid, 'distribute', 'rule_incomplete', 'blocking', 'Regelteil mit Direktzuordnung ohne Einheit; Betrag bleibt beim Vermieter', p_cost_type => p_cost_type, p_amount => p_slice);
            v_sum := immo_p1_emit_lines(p_sid, p_cost_type, jsonb_build_array(jsonb_build_object('recipient_kind', 'owner_use', 'line_kind', 'owner_share', 'part_role', v_role, 'key_type', 'direct',
                     'rule_part_id', p_part.id, 'basis_amount', p_slice, 'raw_amount', p_slice, 'explanation', 'Regelteil ohne direkte Einheit', 'key_label', 'Direktzuordnung')), p_scale, p_slice, false);
        ELSE
            v_sum := immo_p1_distribute_direct(p_sid, p_cost_type, p_part.direct_unit_id, p_slice, p_win_from, p_win_to, p_scale, v_comp, p_part.id, v_role,
                         p_part.direct_recipient_kind_code, p_profile, 'Direktzuordnung ' || immo_p1_fmt(p_slice, 2) || ' EUR');
        END IF;
        RETURN jsonb_build_object('assigned', v_sum);
    END IF;

    IF v_key = 'metric' THEN
        SELECT mt.name, mt.measure_unit_code INTO v_label, v_unit FROM metric_types_immo mt WHERE mt.code = p_part.metric_type_code;
    ELSIF v_key = 'consumption' THEN
        SELECT mc.name INTO v_label FROM meter_classes_immo mc WHERE mc.code = p_part.meter_class_code;
        SELECT mp.unit_code INTO v_unit FROM meter_points_immo mp WHERE mp.meter_class_code = p_part.meter_class_code ORDER BY mp.id LIMIT 1;
        v_label := 'Verbrauch ' || COALESCE(v_label, '');
    ELSE
        SELECT kt.name INTO v_label FROM alloc_key_types_immo kt WHERE kt.code = v_key;
    END IF;

    -- fehlende Kennzahlen melden (Wert 0 wäre sonst ein stiller Ausschluss)
    IF v_key = 'metric' THEN
        FOR k IN SELECT DISTINCT t.unit_id FROM settlement_tenants_immo t
                  WHERE t.settlement_id = p_sid AND immo_p1_key_metric(p_part.metric_type_code, GREATEST(t.use_from, p_win_from), t.unit_id) IS NULL
                    AND immo_p1_scope_factor(p_part.id, t.unit_id, t.contract_id, GREATEST(t.use_from, p_win_from)) > 0
                    -- nur Einheiten, deren Einheitenart die Kennzahl überhaupt führt (ein Schuppen hat keine Personenzahl, eine Werkstatt keine Abrechnungsfläche)
                    AND NOT (EXISTS (SELECT 1 FROM unit_type_metrics_immo m0 WHERE m0.metric_type_code = p_part.metric_type_code)
                             AND NOT EXISTS (SELECT 1 FROM unit_type_metrics_immo m1 JOIN units_immo uu ON uu.unit_type_code = m1.unit_type_code
                                              WHERE uu.id = t.unit_id AND m1.metric_type_code = p_part.metric_type_code))
                    AND t.use_from <= p_win_to AND t.use_to >= p_win_from LOOP
            PERFORM immo_p1_finding_add(p_sid, 'distribute', 'metric_missing', 'warning', 'Für die Einheit fehlt die Kennzahl ' || p_part.metric_type_code || ' (Schlüssel ' || p_cost_type || '); sie zählt mit Wert 0',
                p_cost_type => p_cost_type, p_unit => k.unit_id, p_params => jsonb_build_object('metric', p_part.metric_type_code));
        END LOOP;
    END IF;

    SELECT jsonb_agg(row_json ORDER BY ord), COALESCE(sum(kd), 0), count(*) FILTER (WHERE kd <> 0)
      INTO v_rows, v_tot, v_np
      FROM (
        SELECT q.kd, q.ord,
               jsonb_build_object(
                'tenant_id', q.out_tenant, 'unit_id', q.unit_id, 'contract_id', q.contract_id, 'recipient_kind', q.out_kind, 'line_kind', q.out_line_kind,
                'part_role', v_role, 'key_type', v_key, 'rule_part_id', p_part.id, 'key_value', q.kd, 'key_total', q.ktot, 'key_unit', v_unit,
                'time_share', CASE WHEN q.tden > 0 THEN q.tnum / q.tden END, 'time_num', q.tnum, 'time_den', q.tden, 'time_basis', v_tb,
                'basis_amount', CASE WHEN v_key = 'flat_per_unit' THEN v_flat ELSE p_slice END,
                'raw_amount', q.ratio * CASE WHEN v_key = 'flat_per_unit' THEN COALESCE(v_flat, 0) * (CASE WHEN v_tw THEN q.kd / NULLIF(v_tden, 0) ELSE q.kd END)
                                             WHEN q.ktot = 0 THEN 0 ELSE p_slice * q.kd / q.ktot END,
                'explanation', CASE WHEN v_key = 'flat_per_unit' THEN 'Festbetrag ' || immo_p1_fmt(v_flat, 2) || ' EUR je Einheit'
                                    ELSE immo_p1_fmt(p_slice, 2) || ' EUR mal ' || immo_p1_fmt(q.kd, 4) || ' von ' || immo_p1_fmt(q.ktot, 4) || ' (' || COALESCE(v_label, v_key) || ')' END
                              || CASE WHEN q.tden > 0 AND q.tnum <> q.tden THEN ', Zeitanteil ' || immo_p1_fmt(q.tnum, 2) || '/' || immo_p1_fmt(q.tden, 2) ELSE '' END
                              || CASE WHEN q.why IS NOT NULL THEN CASE WHEN p_profile = 'replica' THEN ' (nicht umlagefähig oder nicht vereinbart, trotzdem berechnet: ' ELSE ' (nicht umlagefähig oder nicht vereinbart, Vermieter trägt: ' END || q.why || ')' ELSE '' END
                              || CASE WHEN q.part_note IS NOT NULL THEN ' (' || q.part_note || ')' ELSE '' END,
                'key_label', COALESCE(v_label, v_key), 'sort', COALESCE(p_part.sort, 0)) AS row_json
          FROM (
            SELECT k2.kd, k2.tnum, k2.tden, k2.tenant_id, k2.ktot, c.ratio, c.part_note,
                   t.unit_id, t.contract_id, COALESCE(t.use_from, DATE '1900-01-01') AS ord,
                   c.why,
                   CASE WHEN k2.tenant_id IS NULL THEN NULL
                        WHEN c.why IS NOT NULL AND NOT rk.is_landlord_side AND p_profile <> 'replica' THEN NULL ELSE t.id END AS out_tenant,
                   CASE WHEN p_part.direct_recipient_kind_code IS NOT NULL THEN p_part.direct_recipient_kind_code
                        WHEN k2.tenant_id IS NULL THEN 'owner_use'
                        WHEN c.why IS NOT NULL AND NOT rk.is_landlord_side AND p_profile <> 'replica' THEN 'owner_use'
                        ELSE t.recipient_kind_code END AS out_kind,
                   CASE WHEN v_role = 'pre_deduction' THEN 'pre_deduction'
                        WHEN v_key = 'flat_per_unit' AND (k2.tenant_id IS NOT NULL AND NOT rk.is_landlord_side AND (c.why IS NULL OR p_profile = 'replica')) THEN 'flat_rate'
                        WHEN k2.tenant_id IS NULL OR (c.why IS NOT NULL AND NOT rk.is_landlord_side AND p_profile <> 'replica') THEN 'owner_share'
                        WHEN t.recipient_kind_code = 'vacancy' THEN 'vacancy_share'
                        WHEN t.recipient_kind_code = 'owner_use' THEN 'owner_share'
                        ELSE 'cost_share' END AS out_line_kind
              FROM (SELECT kk.*, sum(kk.kd) OVER () AS ktot FROM immo_p1_part_keys(p_sid, p_part, v_vac, p_time_basis, p_win_from, p_win_to) kk) k2
              LEFT JOIN settlement_tenants_immo t ON t.id = k2.tenant_id
              LEFT JOIN recipient_kinds_immo rk ON rk.code = t.recipient_kind_code
              LEFT JOIN LATERAL (SELECT x.o_frac AS f, x.o_reason AS why0, x.o_days_ok AS dok, x.o_days_total AS dtot
                                   FROM immo_p9d_chargeable_part(p_sid, t.contract_id, p_cost_type, GREATEST(t.use_from, p_win_from), LEAST(t.use_to, p_win_to)) x WHERE t.contract_id IS NOT NULL) cp ON true
              CROSS JOIN LATERAL (SELECT v.ratio, v.why, CASE WHEN COALESCE(cp.f, 1) > 0 AND COALESCE(cp.f, 1) < 1 THEN 'Anteil der Umlagefähigkeit ' || cp.dok || ' von ' || cp.dtot || ' Tagen' END AS part_note
                                    FROM (VALUES (1, COALESCE(cp.f, 1), NULL::text), (2, 1 - COALESCE(cp.f, 1), cp.why0)) v(n, ratio, why)
                                   WHERE (v.n = 1 AND COALESCE(cp.f, 1) > 0) OR (v.n = 2 AND COALESCE(cp.f, 1) < 1)) c
             WHERE k2.kd <> 0 OR v_key = 'flat_per_unit'
          ) q
      ) z;

    IF v_rows IS NULL OR v_np = 0 AND v_key <> 'flat_per_unit' THEN
        -- niemand nimmt am Schlüssel teil: der Teilbetrag bleibt beim Vermieter
        PERFORM immo_p1_finding_add(p_sid, 'distribute', 'key_no_participant', 'warning',
            'Für Kostenart ' || p_cost_type || ' hat kein Nutzer einen Schlüsselwert; der Betrag ' || immo_p1_fmt(p_slice, 2) || ' EUR bleibt beim Vermieter',
            p_cost_type => p_cost_type, p_amount => p_slice, p_params => jsonb_build_object('key_type', v_key, 'part_id', p_part.id));
        v_sum := immo_p1_emit_lines(p_sid, p_cost_type, jsonb_build_array(jsonb_build_object('recipient_kind', 'owner_use', 'line_kind', 'owner_share', 'part_role', v_role,
                 'key_type', v_key, 'rule_part_id', p_part.id, 'basis_amount', p_slice, 'raw_amount', p_slice, 'explanation', 'Kein Teilnehmer am Schlüssel, Vermieter trägt', 'key_label', COALESCE(v_label, v_key))), p_scale, p_slice, false);
        RETURN jsonb_build_object('assigned', v_sum, 'no_participant', true);
    END IF;

    -- Befunde zu Tenants, deren Kosten nicht umgelegt werden dürfen
    FOR k IN SELECT t.id, t.unit_id, t.contract_id, c.why, c.f, c.dok, c.dtot
               FROM settlement_tenants_immo t
               JOIN recipient_kinds_immo rk ON rk.code = t.recipient_kind_code AND NOT rk.is_landlord_side
               CROSS JOIN LATERAL (SELECT x.o_reason AS why, x.o_frac AS f, x.o_days_ok AS dok, x.o_days_total AS dtot
                                     FROM immo_p9d_chargeable_part(p_sid, t.contract_id, p_cost_type, GREATEST(t.use_from, p_win_from), LEAST(t.use_to, p_win_to)) x WHERE x.o_frac < 1) c
              WHERE t.settlement_id = p_sid AND t.use_from <= p_win_to AND t.use_to >= p_win_from
                AND EXISTS (SELECT 1 FROM immo_p1_part_keys(p_sid, p_part, v_vac, p_time_basis, p_win_from, p_win_to) kk WHERE kk.tenant_id = t.id AND kk.kd <> 0) LOOP
        IF k.f > 0 THEN
            PERFORM immo_p1_finding_add(p_sid, 'distribute', 'COST-ALLOCABILITY-SPLIT', 'info',
                'Kostenart ' || p_cost_type || ' ist nur zeitweise umlagefähig: ' || k.dok || ' von ' || k.dtot || ' Tagen des Nutzungsabschnitts (Anteil ' || immo_p1_fmt(k.f * 100, 2) || ' Prozent nach Leistungszeitraum der Kostenpositionen) werden umgelegt, der Rest trägt der Vermieter (' || k.why || ')',
                p_cost_type => p_cost_type, p_unit => k.unit_id, p_contract => k.contract_id, p_tenant => k.id,
                p_params => jsonb_build_object('days_chargeable', k.dok, 'days_total', k.dtot, 'fraction', round(k.f, 6), 'reason', k.why, 'profile', p_profile),
                p_legal_ref => '§ 556 Abs. 1 BGB, § 2 BetrKV', p_consequence => 'Die Kosten vor der Gültigkeitsgrenze der Regel werden umgelegt, die danach nicht; die Aufteilung folgt den Tagen der Leistungszeiträume');
            CONTINUE;
        END IF;
        PERFORM immo_p1_finding_add(p_sid, 'distribute', CASE WHEN k.why = 'not_agreed' THEN 'COST-NOT-AGREED' ELSE 'COST-NOT-ALLOCABLE-RESIDENTIAL' END,
            CASE WHEN p_profile = 'replica' THEN (CASE WHEN k.why = 'not_agreed' THEN 'warning' ELSE 'blocking' END) ELSE 'info' END,
            CASE WHEN p_profile = 'replica' THEN 'Kostenart ' || p_cost_type || ' wird dem Mieter berechnet, obwohl sie nicht umlagefähig oder nicht vereinbart ist'
                 ELSE 'Kostenart ' || p_cost_type || ' ist nicht umlagefähig oder nicht vereinbart; der Anteil bleibt beim Vermieter' END,
            p_cost_type => p_cost_type, p_unit => k.unit_id, p_contract => k.contract_id, p_tenant => k.id, p_params => jsonb_build_object('reason', k.why, 'profile', p_profile),
            p_legal_ref => CASE WHEN k.why = 'not_agreed' THEN '§ 556 Abs. 1 BGB' ELSE '§ 556 Abs. 1 BGB, § 2 BetrKV' END,
            p_consequence => 'Nur vereinbarte und umlagefähige Betriebskosten dürfen umgelegt werden');
    END LOOP;

    v_sum := immo_p1_emit_lines(p_sid, p_cost_type, v_rows, p_scale, p_slice, v_comp AND v_key <> 'flat_per_unit');
    IF v_key = 'flat_per_unit' AND abs(p_slice - v_sum) > 0.004 THEN
        PERFORM immo_p1_finding_add(p_sid, 'distribute', 'flat_rate_total_differs', 'info',
            'Festbeträge der Kostenart ' || p_cost_type || ' ergeben ' || immo_p1_fmt(v_sum, 2) || ' EUR gegen Kosten von ' || immo_p1_fmt(p_slice, 2) || ' EUR; der Unterschied bleibt beim Vermieter',
            p_cost_type => p_cost_type, p_amount => p_slice - v_sum);
        IF p_slice - v_sum > 0 THEN
            PERFORM immo_p1_emit_lines(p_sid, p_cost_type, jsonb_build_array(jsonb_build_object('recipient_kind', 'owner_use', 'line_kind', 'owner_share', 'part_role', v_role, 'key_type', v_key,
                    'rule_part_id', p_part.id, 'basis_amount', p_slice, 'raw_amount', p_slice - v_sum, 'explanation', 'Rest der Kosten über die Festbeträge hinaus, Vermieter trägt', 'key_label', COALESCE(v_label, v_key))), p_scale, NULL, false);
            v_sum := p_slice;
        END IF;
    END IF;

    -- Leerstand auf Mieter umgelegt: Abweichung vom gesetzlichen Weg
    IF v_vac = 'spread_to_tenants' AND EXISTS (SELECT 1 FROM settlement_tenants_immo t JOIN recipient_kinds_immo rk ON rk.code = t.recipient_kind_code
                                                 WHERE t.settlement_id = p_sid AND rk.is_landlord_side AND t.use_from <= p_win_to AND t.use_to >= p_win_from) THEN
        PERFORM immo_p1_finding_add(p_sid, 'distribute', 'VACANCY-ON-TENANTS', 'blocking',
            'Leerstand und Eigennutzung werden bei Kostenart ' || p_cost_type || ' auf die übrigen Mieter umgelegt', p_cost_type => p_cost_type,
            p_params => jsonb_build_object('vacancy_mode', v_vac, 'profile', p_profile, 'part_id', p_part.id), p_legal_ref => '§ 556a Abs. 1 BGB',
            p_consequence => 'Der Leerstandsanteil trägt der Vermieter; die Umlage auf Mieter ist eine Abweichung und muss bestätigt werden');
    END IF;
    RETURN jsonb_build_object('assigned', v_sum, 'key_total', v_tot);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Schritt 7: Verteilung der Nicht-Heizkosten nach Schlüsseln
-- ---------------------------------------------------------------------------------------------------------------------

-- Summen einer Kostenart aus den erzeugten Zeilen in die Kostensummen zurückschreiben (Vorwegabzug, Vermieteranteil, Mieteranteil)
CREATE OR REPLACE FUNCTION immo_p1_totals_update(p_sid integer, p_cost_type text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    UPDATE settlement_cost_totals_immo c
       SET pre_deduction_total = x.pre, adjusted_total = c.allocable_total - x.pre, landlord_total = x.ll, tenant_total = x.tt,
           key_text = COALESCE(c.key_text, x.keys)
      FROM (SELECT COALESCE(sum(l.amount) FILTER (WHERE l.line_kind_code = 'pre_deduction'), 0) AS pre,
                   COALESCE(sum(l.amount) FILTER (WHERE l.line_kind_code IN ('pre_deduction', 'owner_share', 'vacancy_share', 'co2_landlord') OR COALESCE(rk.is_landlord_side, false)), 0) AS ll,
                   COALESCE(sum(l.amount) FILTER (WHERE NOT (l.line_kind_code IN ('pre_deduction', 'owner_share', 'vacancy_share', 'co2_landlord') OR COALESCE(rk.is_landlord_side, false))), 0) AS tt,
                   string_agg(DISTINCT l.key_label, ', ') FILTER (WHERE l.key_label IS NOT NULL) AS keys
              FROM settlement_lines_immo l LEFT JOIN recipient_kinds_immo rk ON rk.code = l.recipient_kind_code
             WHERE l.settlement_id = p_sid AND l.cost_type_code = p_cost_type) x
     WHERE c.settlement_id = p_sid AND c.cost_type_code = p_cost_type;
END
$$;

-- Weiterberechnung eines Zählerverbrauchs (Abrechnungsart direct, Zuordnung mit Preisbildung): Verbrauch mal Preis je Mieterzeile.
-- Preis: invoice_average = Kosten der Kostenart geteilt durch die Verbrauchsmenge; fixed_tariff = fester Tarif, gedeckelt auf den Durchschnittspreis, wenn Belege vorliegen.
CREATE OR REPLACE FUNCTION immo_p1_distribute_resale(p_sid integer, p_cost_type text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s        settlements_immo%ROWTYPE;
    t        settlement_cost_totals_immo%ROWTYPE;
    v_profile text;
    v_qty    numeric;
    v_avg    numeric;
    v_rows   jsonb;
    v_sum    numeric := 0;
    k        record;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_sid;
    SELECT * INTO t FROM settlement_cost_totals_immo WHERE settlement_id = p_sid AND cost_type_code = p_cost_type;
    v_profile := COALESCE(s.calc_profile_code, 'legal');
    -- Gesamtmenge der zugeordneten Messstellen im Zeitraum (Grundlage des Durchschnittspreises)
    SELECT COALESCE(sum(m.quantity), 0) INTO v_qty
      FROM settlement_meter_values_immo m
     WHERE m.settlement_id = p_sid AND m.segment_id IS NOT NULL
       AND EXISTS (SELECT 1 FROM meter_assignments_immo ma WHERE ma.meter_point_id = m.meter_point_id AND ma.cost_type_code = p_cost_type
                      AND ma.valid_from <= s.period_to AND (ma.valid_to IS NULL OR ma.valid_to >= s.period_from));
    v_avg := CASE WHEN v_qty > 0 AND COALESCE(t.allocable_total, 0) > 0 THEN t.allocable_total / v_qty END;

    WITH mv AS (
        SELECT m.meter_point_id, g.segment_from AS sf, g.segment_to AS st, m.quantity AS q, COALESCE(m.is_estimated, false) AS est, m.unit_code,
               ma.id AS aid, COALESCE(ma.price_mode_code, 'invoice_average') AS pmode, ma.fixed_tariff, ma.tariff_is_gross, ma.tariff_tax_rate
          FROM settlement_meter_values_immo m
          JOIN settlement_segments_immo g ON g.id = m.segment_id
          JOIN meter_assignments_immo ma ON ma.meter_point_id = m.meter_point_id AND ma.cost_type_code = p_cost_type AND ma.target_code = 'unit'
                                        AND ma.valid_from <= g.segment_from AND (ma.valid_to IS NULL OR ma.valid_to >= g.segment_from)
         WHERE m.settlement_id = p_sid
    ), pr AS (
        SELECT mv.*,
               CASE WHEN mv.pmode = 'fixed_tariff' AND mv.fixed_tariff IS NOT NULL
                    THEN LEAST(mv.fixed_tariff * CASE WHEN COALESCE(s.costs_gross, true) AND NOT COALESCE(mv.tariff_is_gross, true) THEN 1 + COALESCE(mv.tariff_tax_rate, 0) / 100
                                                      WHEN NOT COALESCE(s.costs_gross, true) AND COALESCE(mv.tariff_is_gross, true) THEN 1 / (1 + COALESCE(mv.tariff_tax_rate, 0) / 100)
                                                      ELSE 1 END,
                               COALESCE(v_avg, mv.fixed_tariff * 1000000))
                    ELSE COALESCE(v_avg, 0) END AS price,
               (mv.pmode = 'fixed_tariff' AND mv.fixed_tariff IS NOT NULL AND v_avg IS NOT NULL AND v_avg < mv.fixed_tariff) AS capped,
               (SELECT a.unit_id FROM meter_assignments_immo a WHERE a.id = mv.aid) AS unit_id
          FROM mv
    ), tg AS (
        SELECT t2.id AS tid, t2.unit_id, t2.contract_id, t2.recipient_kind_code AS rkind, rk.is_landlord_side AS ll, t2.use_from, t2.use_to,
               p.aid, p.pmode, p.price, p.capped, p.fixed_tariff, p.unit_code, sum(p.q) AS q, bool_or(p.est) AS est
          FROM pr p
          JOIN settlement_tenants_immo t2 ON t2.settlement_id = p_sid AND t2.unit_id = p.unit_id AND t2.use_from <= p.sf AND t2.use_to >= p.st
          JOIN recipient_kinds_immo rk ON rk.code = t2.recipient_kind_code
         GROUP BY t2.id, t2.unit_id, t2.contract_id, t2.recipient_kind_code, rk.is_landlord_side, t2.use_from, t2.use_to, p.aid, p.pmode, p.price, p.capped, p.fixed_tariff, p.unit_code
    )
    SELECT jsonb_agg(jsonb_build_object(
               'tenant_id', CASE WHEN c.ok OR tg.ll OR v_profile = 'replica' THEN tg.tid END,
               'unit_id', tg.unit_id, 'contract_id', tg.contract_id,
               'recipient_kind', CASE WHEN NOT c.ok AND NOT tg.ll AND v_profile <> 'replica' THEN 'owner_use' ELSE tg.rkind END,
               'line_kind', CASE WHEN tg.rkind = 'vacancy' THEN 'vacancy_share' WHEN tg.ll OR (NOT c.ok AND v_profile <> 'replica') THEN 'owner_share' ELSE 'direct_cost' END,
               'part_role', 'general', 'key_type', 'consumption', 'key_value', tg.q, 'key_total', v_qty, 'key_unit', tg.unit_code,
               'basis_amount', t.allocable_total, 'raw_amount', tg.q * tg.price, 'is_estimated', tg.est,
               'estimate_note', CASE WHEN tg.est THEN 'Verbrauch hochgerechnet oder geschätzt' END,
               'explanation', 'Weiterberechnung ' || immo_p1_fmt(tg.q, 4) || ' ' || COALESCE(tg.unit_code, '') || ' mal ' || immo_p1_fmt(tg.price, 6) || ' EUR je Einheit ('
                              || CASE WHEN tg.pmode = 'fixed_tariff' THEN CASE WHEN tg.capped THEN 'fester Tarif, auf den Durchschnittspreis gedeckelt' ELSE 'fester Tarif' END
                                      ELSE 'Durchschnittspreis aus der Rechnung' END || ')'
                              || CASE WHEN NOT c.ok THEN ' (nicht vereinbart oder nicht umlagefähig: ' || c.why || ')' ELSE '' END,
               'key_label', 'Verbrauch', 'sort', 0) ORDER BY tg.use_from, tg.tid)
      INTO v_rows
      FROM tg CROSS JOIN LATERAL (SELECT x.o_ok AS ok, x.o_reason AS why FROM immo_p1_chargeable(tg.contract_id, p_cost_type, LEAST(tg.use_to, s.period_to)) x) c;

    FOR k IN
        WITH mv AS (
            SELECT m.meter_point_id, ma.id AS aid, ma.fixed_tariff, ma.price_mode_code AS pmode
              FROM meter_assignments_immo ma JOIN settlement_meter_values_immo m ON m.meter_point_id = ma.meter_point_id AND m.settlement_id = p_sid AND m.segment_id IS NOT NULL
             WHERE ma.cost_type_code = p_cost_type AND ma.target_code = 'unit' AND ma.valid_from <= s.period_to AND (ma.valid_to IS NULL OR ma.valid_to >= s.period_from)
             GROUP BY m.meter_point_id, ma.id, ma.fixed_tariff, ma.price_mode_code)
        SELECT mv.* FROM mv WHERE mv.pmode = 'fixed_tariff' AND mv.fixed_tariff IS NOT NULL AND v_avg IS NOT NULL AND v_avg < mv.fixed_tariff LOOP
        PERFORM immo_p1_finding_add(p_sid, 'distribute', 'RESALE-TARIFF-DEVIATION', 'warning',
            'Der feste Weiterberechnungspreis (' || immo_p1_fmt(k.fixed_tariff, 6) || ' EUR) liegt über dem Durchschnittspreis der Rechnungen (' || immo_p1_fmt(v_avg, 6) || ' EUR); berechnet wird der niedrigere Preis',
            p_cost_type => p_cost_type, p_point => k.meter_point_id, p_params => jsonb_build_object('fixed_tariff', k.fixed_tariff, 'average_price', round(v_avg, 6)),
            p_legal_ref => '§ 556 Abs. 1 BGB, Wirtschaftlichkeitsgebot', p_consequence => 'Mehr als die tatsächlichen Kosten darf nicht weiterberechnet werden');
    END LOOP;
    -- Klausel fehlt: die Weiterberechnung braucht eine Vereinbarung im Vertrag
    FOR k IN SELECT t2.id AS tid, t2.unit_id, t2.contract_id, c.why
               FROM settlement_tenants_immo t2 JOIN recipient_kinds_immo rk ON rk.code = t2.recipient_kind_code AND NOT rk.is_landlord_side
               CROSS JOIN LATERAL (SELECT x.o_reason AS why FROM immo_p1_chargeable(t2.contract_id, p_cost_type, LEAST(t2.use_to, s.period_to)) x WHERE NOT x.o_ok) c
              WHERE t2.settlement_id = p_sid AND v_rows IS NOT NULL
                AND EXISTS (SELECT 1 FROM jsonb_array_elements(v_rows) e WHERE (e ->> 'unit_id')::integer = t2.unit_id AND (e ->> 'contract_id')::integer IS NOT DISTINCT FROM t2.contract_id) LOOP
        PERFORM immo_p1_finding_add(p_sid, 'distribute', 'RESALE-WITHOUT-CLAUSE', CASE WHEN v_profile = 'replica' THEN 'blocking' ELSE 'warning' END,
            CASE WHEN v_profile = 'replica' THEN 'Die Weiterberechnung wird dem Mieter berechnet, obwohl der Vertrag keine Klausel dazu enthält'
                 ELSE 'Der Vertrag enthält keine Klausel zur Weiterberechnung dieser Kostenart; der Betrag bleibt beim Vermieter' END,
            p_cost_type => p_cost_type, p_unit => k.unit_id, p_contract => k.contract_id, p_tenant => k.tid, p_params => jsonb_build_object('reason', k.why),
            p_legal_ref => '§ 556 Abs. 1 BGB', p_consequence => 'Ohne vertragliche Vereinbarung sind Kosten nicht auf den Mieter übertragbar');
    END LOOP;
    v_sum := immo_p1_emit_lines(p_sid, p_cost_type, v_rows, 2, NULL, false);
    RETURN jsonb_build_object('assigned', v_sum, 'average_price', v_avg, 'quantity', v_qty);
END
$$;

-- Verteilung einer Kostenart: Direktstücke, dann je Regelfenster die Teile der Verteilregel (Vorwegabzug, Anteile, Rest)
CREATE OR REPLACE FUNCTION immo_p1_distribute_cost_type(p_sid integer, p_cost_type text, p_opts jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s        settlements_immo%ROWTYPE;
    ct       cost_types_immo%ROWTYPE;
    t        settlement_cost_totals_immo%ROWTYPE;
    v_profile text;
    v_direct numeric := 0;
    v_left   numeric;
    v_a      date;
    v_b      date;
    v_rule   integer;
    v_rrow   alloc_rules_immo%ROWTYPE;
    v_part   alloc_rule_parts_immo;
    v_ipart  alloc_rule_parts_immo;
    v_slice  numeric;
    v_wleft  numeric;
    v_wamt   numeric;
    v_scale  integer;
    v_vac    text;
    v_tb     text;
    v_rules  integer[] := '{}';
    v_last   integer;
    v_area   text;
    v_windows integer := 0;
    v_partial boolean := NOT COALESCE((p_opts ->> 'strict')::boolean, false) AND COALESCE((p_opts ->> 'partial')::boolean, true);
    d        record;
    bp       record;
    v_text   text;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_sid;
    SELECT * INTO ct FROM cost_types_immo WHERE code = p_cost_type;
    SELECT * INTO t FROM settlement_cost_totals_immo WHERE settlement_id = p_sid AND cost_type_code = p_cost_type;
    v_profile := COALESCE(s.calc_profile_code, 'legal');

    FOR d IN SELECT (e ->> 'direct_unit_id')::integer AS uid, sum((e ->> 'amount')::numeric - (e ->> 'non_allocable')::numeric) AS amt
               FROM jsonb_array_elements(COALESCE(t.source_items, '[]'::jsonb)) e WHERE e ->> 'direct_unit_id' IS NOT NULL
              GROUP BY (e ->> 'direct_unit_id')::integer HAVING sum((e ->> 'amount')::numeric - (e ->> 'non_allocable')::numeric) <> 0 LOOP
        v_direct := v_direct + immo_p1_distribute_direct(p_sid, p_cost_type, d.uid, d.amt, s.period_from, s.period_to, 2, v_profile = 'legal', NULL, 'general', NULL, v_profile,
                        'Direktkosten ' || immo_p1_fmt(d.amt, 2) || ' EUR');
    END LOOP;
    v_left := COALESCE(t.allocable_total, 0) - v_direct;

    v_a := s.period_from;
    WHILE v_a <= s.period_to AND abs(v_left) >= 0.005 LOOP
        v_rule := immo_p1_rule_at(p_sid, p_cost_type, v_a);
        -- Ende des Fensters: erster Tag, an dem eine andere Regel gilt
        v_b := s.period_to;
        FOR bp IN
            SELECT x.d FROM (
                SELECT r.valid_from AS d FROM alloc_rules_immo r
                 WHERE r.cost_type_code = p_cost_type AND r.parent_rule_id IS NULL AND r.calc_profile_code IN (v_profile, 'legal')
                   AND (r.billing_group_id = s.billing_group_id OR r.building_id IN (SELECT y.building_id FROM immo_p1_group_buildings(s.billing_group_id, s.period_from, s.period_to) y)
                        OR r.plot_id IN (SELECT y.plot_id FROM immo_p1_group_plots(s.billing_group_id, s.period_from, s.period_to) y))
                UNION
                SELECT r.valid_to + 1 FROM alloc_rules_immo r
                 WHERE r.cost_type_code = p_cost_type AND r.parent_rule_id IS NULL AND r.calc_profile_code IN (v_profile, 'legal') AND r.valid_to IS NOT NULL
                   AND (r.billing_group_id = s.billing_group_id OR r.building_id IN (SELECT y.building_id FROM immo_p1_group_buildings(s.billing_group_id, s.period_from, s.period_to) y)
                        OR r.plot_id IN (SELECT y.plot_id FROM immo_p1_group_plots(s.billing_group_id, s.period_from, s.period_to) y))
            ) x WHERE x.d > v_a AND x.d <= s.period_to ORDER BY x.d LOOP
            IF immo_p1_rule_at(p_sid, p_cost_type, bp.d) IS DISTINCT FROM v_rule THEN v_b := bp.d - 1; EXIT; END IF;
        END LOOP;
        v_wamt := CASE WHEN v_b >= s.period_to THEN v_left ELSE round(v_left * ((v_b - v_a) + 1) / ((s.period_to - v_a) + 1), 2) END;
        v_left := v_left - v_wamt;
        v_windows := v_windows + 1;
        v_last := v_rule;
        IF v_rule IS NOT NULL AND NOT (v_rule = ANY (v_rules)) THEN v_rules := v_rules || v_rule; END IF;

        IF v_rule IS NULL THEN
            -- keine Regel: Voreinstellung der Kostenart, sonst gesetzlicher Flächenschlüssel (§ 556a Abs. 1 BGB)
            v_area := (SELECT m.code FROM metric_types_immo m WHERE m.code = 'living_area');
            v_ipart := NULL;
            v_ipart.part_role_code := 'general';
            v_ipart.share_kind_code := 'remainder';
            v_ipart.time_weighted := false;
            v_ipart.tenancy_split_code := 'by_days';
            v_ipart.include_common := false;
            v_ipart.key_type_code := COALESCE(ct.default_key_type_code, 'metric');
            v_ipart.metric_type_code := CASE WHEN v_ipart.key_type_code = 'metric' THEN COALESCE(ct.default_metric_type_code, v_area) END;
            v_ipart.meter_class_code := CASE WHEN v_ipart.key_type_code = 'consumption' THEN ct.default_meter_class_code END;
            v_ipart.time_basis_code := ct.default_time_basis_code;
            IF (v_ipart.key_type_code = 'metric' AND v_ipart.metric_type_code IS NULL) OR (v_ipart.key_type_code = 'consumption' AND v_ipart.meter_class_code IS NULL)
               OR v_ipart.key_type_code IN ('fixed_weights', 'direct', 'flat_per_unit') THEN
                IF v_partial THEN
                    PERFORM immo_p1_finding_add(p_sid, 'distribute', 'RULE-MISSING', 'blocking',
                        'Für Kostenart ' || p_cost_type || ' gibt es keine Verteilregel (Betrag ' || immo_p1_fmt(v_wamt, 2) || ' EUR); die Kostenart bleibt unverteilt und beim Vermieter, bis eine Verteilregel angelegt ist',
                        p_cost_type => p_cost_type, p_amount => v_wamt, p_params => jsonb_build_object('window_from', v_a, 'window_to', v_b),
                        p_consequence => 'Festschreiben erst nach Behebung: Verteilregel für die Kostenart anlegen und neu berechnen');
                    PERFORM immo_p1_emit_lines(p_sid, p_cost_type, jsonb_build_array(jsonb_build_object('recipient_kind', 'owner_use', 'line_kind', 'owner_share', 'part_role', 'general',
                        'basis_amount', v_wamt, 'raw_amount', v_wamt, 'explanation', 'Keine Verteilregel, Vermieter trägt', 'key_label', 'ohne Regel')), 2, v_wamt, false);
                    v_a := v_b + 1; CONTINUE;
                END IF;
                PERFORM immo_raise('no_rule', 'Für diese Kostenart ist noch nicht festgelegt, wie sie auf die Wohnungen verteilt wird',
                    jsonb_build_object('cost_type', p_cost_type, 'settlement_id', p_sid));
            END IF;
            PERFORM immo_p1_finding_add(p_sid, 'distribute', CASE WHEN ct.default_key_type_code IS NULL THEN 'KEY-LEGAL-DEFAULT-AREA' ELSE 'KEY-FROM-COST-TYPE-DEFAULT' END,
                CASE WHEN ct.default_key_type_code IS NULL THEN 'warning' ELSE 'info' END,
                CASE WHEN ct.default_key_type_code IS NULL THEN 'Für Kostenart ' || p_cost_type || ' ist kein Schlüssel hinterlegt; es gilt der gesetzliche Flächenschlüssel'
                     ELSE 'Für Kostenart ' || p_cost_type || ' gibt es keine Verteilregel; es gilt der Schlüssel aus der Voreinstellung der Kostenart' END,
                p_cost_type => p_cost_type, p_params => jsonb_build_object('key_type', v_ipart.key_type_code, 'metric', v_ipart.metric_type_code),
                p_legal_ref => '§ 556a Abs. 1 BGB', p_consequence => 'Ohne Vereinbarung wird nach Wohnfläche umgelegt; eine abweichende Vereinbarung im Mietvertrag geht vor');
            PERFORM immo_p1_distribute_part(p_sid, p_cost_type, v_ipart, v_wamt, v_a, v_b, 'landlord_bears', COALESCE(s.time_basis_code, 'days'), 2, v_profile, true);
        ELSE
            SELECT * INTO v_rrow FROM alloc_rules_immo WHERE id = v_rule;
            v_scale := COALESCE(v_rrow.rounding_scale, 2);
            v_vac := COALESCE(v_rrow.vacancy_mode_code, 'landlord_bears');
            v_tb := COALESCE(v_rrow.time_basis_code, s.time_basis_code, 'days');
            v_wleft := v_wamt;
            FOR v_part IN SELECT * FROM alloc_rule_parts_immo WHERE rule_id = v_rule ORDER BY sort, id LOOP
                v_slice := CASE v_part.share_kind_code
                               WHEN 'pct_of_original' THEN round(v_wamt * COALESCE(v_part.share_value, 0) / 100, 2)
                               WHEN 'pct_of_remaining' THEN round(v_wleft * COALESCE(v_part.share_value, 0) / 100, 2)
                               WHEN 'fixed_amount' THEN COALESCE(v_part.share_value, 0)
                               ELSE v_wleft END;
                IF v_slice = 0 AND v_part.key_type_code <> 'flat_per_unit' THEN CONTINUE; END IF;
                v_wleft := v_wleft - v_slice;
                PERFORM immo_p1_distribute_part(p_sid, p_cost_type, v_part, v_slice, v_a, v_b, v_vac, v_tb, v_scale, v_profile, false);
            END LOOP;
            IF abs(v_wleft) >= 0.005 THEN
                PERFORM immo_p1_finding_add(p_sid, 'distribute', 'RULE-NO-REMAINDER', 'warning',
                    'Die Teile der Verteilregel von Kostenart ' || p_cost_type || ' verteilen nicht den ganzen Betrag; ' || immo_p1_fmt(v_wleft, 2) || ' EUR bleiben beim Vermieter',
                    p_cost_type => p_cost_type, p_amount => v_wleft, p_params => jsonb_build_object('rule_id', v_rule));
                PERFORM immo_p1_emit_lines(p_sid, p_cost_type, jsonb_build_array(jsonb_build_object('recipient_kind', 'owner_use', 'line_kind', 'owner_share', 'part_role', 'general',
                    'basis_amount', v_wamt, 'raw_amount', v_wleft, 'explanation', 'Rest der Verteilregel, Vermieter trägt', 'key_label', 'Rest')), 2, NULL, false);
            END IF;
            IF v_rrow.key_text IS NOT NULL THEN
                UPDATE settlement_cost_totals_immo SET key_text = COALESCE(key_text || '; ', '') || v_rrow.key_text WHERE settlement_id = p_sid AND cost_type_code = p_cost_type AND key_text IS DISTINCT FROM v_rrow.key_text;
            END IF;
        END IF;
        v_a := v_b + 1;
    END LOOP;

    IF array_length(v_rules, 1) > 1 THEN
        PERFORM immo_p1_finding_add(p_sid, 'distribute', 'KEY-CHANGED-MID-PERIOD', 'info',
            'Der Verteilschlüssel der Kostenart ' || p_cost_type || ' wechselt im Abrechnungszeitraum; die Kosten sind nach Tagen auf die Zeitfenster aufgeteilt',
            p_cost_type => p_cost_type, p_params => jsonb_build_object('rules', to_jsonb(v_rules)), p_legal_ref => '§ 6 Abs. 4 HeizkostenV, § 556a Abs. 2 BGB');
    END IF;
    -- Schlüssel weicht von der Vertragsvereinbarung ab
    IF v_last IS NOT NULL THEN
        FOR d IN SELECT t2.id AS tid, t2.unit_id, t2.contract_id, a.key_type_code AS ak, a.metric_type_code AS am
                   FROM settlement_tenants_immo t2 JOIN recipient_kinds_immo rk ON rk.code = t2.recipient_kind_code AND NOT rk.is_landlord_side
                   JOIN lease_cost_agreements_immo a ON a.contract_id = t2.contract_id AND a.cost_type_code = p_cost_type AND a.is_agreed AND a.key_type_code IS NOT NULL
                        AND a.valid_from <= LEAST(t2.use_to, s.period_to) AND (a.valid_to IS NULL OR a.valid_to >= GREATEST(t2.use_from, s.period_from))
                  WHERE t2.settlement_id = p_sid
                    AND NOT EXISTS (SELECT 1 FROM alloc_rule_parts_immo p WHERE p.rule_id = v_last AND p.key_type_code = a.key_type_code
                                       AND (a.metric_type_code IS NULL OR p.metric_type_code IS NOT DISTINCT FROM a.metric_type_code)) LOOP
            PERFORM immo_p1_finding_add(p_sid, 'distribute', 'KEY-DEVIATES-FROM-CONTRACT', 'warning',
                'Der Verteilschlüssel der Kostenart ' || p_cost_type || ' weicht von der Vereinbarung im Mietvertrag ab (vereinbart: ' || d.ak || COALESCE(' ' || d.am, '') || ')',
                p_cost_type => p_cost_type, p_unit => d.unit_id, p_contract => d.contract_id, p_tenant => d.tid,
                p_params => jsonb_build_object('agreed_key', d.ak, 'agreed_metric', d.am), p_legal_ref => '§ 556a Abs. 1 BGB',
                p_consequence => 'Der vereinbarte Schlüssel geht dem gesetzlichen vor; eine Abweichung kann die Abrechnung angreifbar machen');
        END LOOP;
    END IF;
    PERFORM immo_p1_totals_update(p_sid, p_cost_type);
    RETURN jsonb_build_object('cost_type', p_cost_type, 'direct', v_direct, 'windows', v_windows, 'rules', to_jsonb(v_rules));
END
$$;

-- Schritt 7: alle Kostenarten verteilen, außer Heizkosten (Schritt 5) und bereits von Schritt 5 oder 6 verteilten Kostenarten (tenant_total gesetzt)
CREATE OR REPLACE FUNCTION immo_p1_step_distribute(p_settlement_id integer, p_opts jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s        settlements_immo%ROWTYPE;
    c        record;
    v_heat   boolean;
    v_n      integer := 0;
    v_skip   jsonb := '[]'::jsonb;
    v_ct     cost_types_immo%ROWTYPE;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_settlement_id;
    v_heat := immo_p1_heating_applies(p_settlement_id);
    -- Kostenarten ohne Beleg, aber mit Weiterberechnung (Zähler mit Preis): Zeile für die Kostensumme anlegen
    INSERT INTO settlement_cost_totals_immo (settlement_id, cost_type_code, gross_total, net_total, non_allocable_total, allocable_total, item_count, sort)
    SELECT DISTINCT s.id, ma.cost_type_code, 0, 0, 0, 0, 0, ct.sort
      FROM immo_p1_group_points(s.billing_group_id, s.period_from, s.period_to) gp
      JOIN meter_assignments_immo ma ON ma.meter_point_id = gp.point_id AND ma.cost_type_code IS NOT NULL AND ma.target_code = 'unit'
                                    AND ma.valid_from <= s.period_to AND (ma.valid_to IS NULL OR ma.valid_to >= s.period_from)
      JOIN cost_types_immo ct ON ct.code = ma.cost_type_code AND ct.billing_mode_code = 'direct'
     WHERE NOT EXISTS (SELECT 1 FROM settlement_cost_totals_immo x WHERE x.settlement_id = s.id AND x.cost_type_code = ma.cost_type_code);
    FOR c IN SELECT * FROM settlement_cost_totals_immo WHERE settlement_id = s.id ORDER BY sort, cost_type_code LOOP
        SELECT * INTO v_ct FROM cost_types_immo WHERE code = c.cost_type_code;
        IF c.tenant_total IS NOT NULL THEN
            v_skip := v_skip || jsonb_build_object('cost_type', c.cost_type_code, 'reason', 'already_distributed');
            CONTINUE;
        END IF;
        IF v_heat AND immo_p1_is_heating_cost_type(c.cost_type_code) THEN
            v_skip := v_skip || jsonb_build_object('cost_type', c.cost_type_code, 'reason', 'heating');
            CONTINUE;
        END IF;
        IF v_ct.billing_mode_code = 'info_only' THEN
            UPDATE settlement_cost_totals_immo SET pre_deduction_total = 0, adjusted_total = allocable_total, landlord_total = 0, tenant_total = 0 WHERE id = c.id;
            v_skip := v_skip || jsonb_build_object('cost_type', c.cost_type_code, 'reason', 'info_only');
            CONTINUE;
        END IF;
        IF v_ct.billing_mode_code = 'direct' AND EXISTS (
               SELECT 1 FROM meter_assignments_immo ma JOIN immo_p1_group_points(s.billing_group_id, s.period_from, s.period_to) gp ON gp.point_id = ma.meter_point_id
                WHERE ma.cost_type_code = c.cost_type_code AND ma.target_code = 'unit' AND ma.valid_from <= s.period_to AND (ma.valid_to IS NULL OR ma.valid_to >= s.period_from)) THEN
            PERFORM immo_p1_distribute_resale(s.id, c.cost_type_code);
            PERFORM immo_p1_totals_update(s.id, c.cost_type_code);
            -- was nicht weiterberechnet wird, trägt der Vermieter (Differenz zu den Kosten)
            UPDATE settlement_cost_totals_immo SET landlord_total = allocable_total - tenant_total, adjusted_total = allocable_total WHERE id = c.id;
        ELSE
            PERFORM immo_p1_distribute_cost_type(s.id, c.cost_type_code, p_opts);
        END IF;
        v_n := v_n + 1;
    END LOOP;
    RETURN jsonb_build_object('step', 'distribute', 'cost_types_distributed', v_n, 'skipped', v_skip);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Schritt 8: Mieterzeilen und Saldo
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p1_step_tenants(p_settlement_id integer, p_opts jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s         settlements_immo%ROWTYPE;
    t         record;
    v_asof    date := COALESCE((p_opts ->> 'as_of')::date, CURRENT_DATE);
    v_total   numeric;
    v_soll    jsonb;
    v_ist     jsonb;
    v_mode    text;
    v_used    numeric;
    v_bal     numeric;
    v_capped  boolean;
    v_35a     numeric;
    v_n       integer := 0;
    v_adj     integer := 0;
    a         record;
    i         jsonb;
    v_ist_amt numeric;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_settlement_id;
    -- Handkorrekturen: eigene Zeilen je Mieter; die Erfassung bleibt in settlement_adjustments_immo und überlebt jede Neuberechnung
    FOR a IN SELECT x.*, (SELECT t2.id FROM settlement_tenants_immo t2 WHERE t2.settlement_id = s.id AND t2.contract_id = x.contract_id AND (x.unit_id IS NULL OR t2.unit_id = x.unit_id)
                           ORDER BY t2.use_from, t2.id LIMIT 1) AS tid
               FROM settlement_adjustments_immo x WHERE x.settlement_id = s.id ORDER BY x.id LOOP
        IF a.tid IS NULL THEN
            PERFORM immo_p1_finding_add(s.id, 'tenants', 'ADJUSTMENT-WITHOUT-TENANT', 'warning', 'Eine Handkorrektur gehört zu keinem Mieter dieser Abrechnung und wird nicht berücksichtigt',
                p_cost_type => a.cost_type_code, p_contract => a.contract_id, p_amount => a.amount, p_params => jsonb_build_object('adjustment_id', a.id));
            CONTINUE;
        END IF;
        INSERT INTO settlement_lines_immo (settlement_id, settlement_tenant_id, cost_type_code, unit_id, contract_id, recipient_kind_code, line_kind_code, amount, explanation, sort, key_label, cost_type_label)
        SELECT s.id, t2.id, a.cost_type_code, t2.unit_id, t2.contract_id, t2.recipient_kind_code, 'adjustment', a.amount,
               'Handkorrektur (' || COALESCE((SELECT k.name FROM adjustment_kinds_immo k WHERE k.code = a.adjustment_kind_code), a.adjustment_kind_code) || '): ' || a.reason, 900, 'Handkorrektur',
               (SELECT ct.name FROM cost_types_immo ct WHERE ct.code = a.cost_type_code)
          FROM settlement_tenants_immo t2 WHERE t2.id = a.tid;
        v_adj := v_adj + 1;
        PERFORM immo_p1_finding_add(s.id, 'tenants', 'MANUAL-ADJUSTMENT', 'info', 'Handkorrektur ' || immo_p1_fmt(a.amount, 2) || ' EUR: ' || a.reason,
            p_cost_type => a.cost_type_code, p_contract => a.contract_id, p_tenant => a.tid, p_amount => a.amount, p_params => jsonb_build_object('adjustment_id', a.id));
    END LOOP;

    FOR t IN SELECT st.*, rk.is_landlord_side AS ll FROM settlement_tenants_immo st JOIN recipient_kinds_immo rk ON rk.code = st.recipient_kind_code
              WHERE st.settlement_id = s.id ORDER BY st.use_from, st.id LOOP
        v_n := v_n + 1;
        SELECT COALESCE(sum(l.amount) FILTER (WHERE t.ll OR l.line_kind_code NOT IN ('pre_deduction', 'owner_share', 'vacancy_share', 'co2_landlord')), 0)
          INTO v_total FROM settlement_lines_immo l WHERE l.settlement_tenant_id = t.id;
        IF t.ll OR t.contract_id IS NULL THEN
            UPDATE settlement_tenants_immo SET total_costs = round(v_total, 2), prepay_target = NULL, prepay_actual = NULL, prepay_used = NULL, balance = NULL, balance_payable = NULL,
                   deadline_on = s.deadline_on, claim_capped = false,
                   co2_landlord_amount = (SELECT sum(l.amount) FROM settlement_lines_immo l WHERE l.settlement_tenant_id = t.id AND l.line_kind_code = 'co2_landlord'),
                   co2_tenant_amount = NULL, tax35a_labor_amount = NULL
             WHERE id = t.id;
            CONTINUE;
        END IF;
        v_soll := immo_prepayments_for_settlement(t.contract_id, t.use_from, t.use_to, 'soll', s.settlement_kind_code);
        -- die Ist-Sicht (Zahlungseingänge) steht im selben Ergebnis (amount_ist je Art, soll_vs_ist.ist): kein zweiter Aufruf mit der teuren Probe der Sollstellungen
        v_ist := jsonb_build_object('total_gross', v_soll -> 'soll_vs_ist' -> 'ist', 'by_kind', COALESCE(v_soll -> 'by_kind', '[]'::jsonb));
        v_mode := COALESCE(t.prepay_mode_code, 'contract_target');
        v_used := CASE WHEN v_mode = 'actual_payments' THEN (v_ist ->> 'total_gross')::numeric ELSE (v_soll ->> 'total_gross')::numeric END;
        FOR i IN SELECT value FROM jsonb_array_elements(COALESCE(v_soll -> 'by_kind', '[]'::jsonb)) LOOP
            SELECT COALESCE(sum((x ->> 'amount_ist')::numeric), 0) INTO v_ist_amt
              FROM jsonb_array_elements(COALESCE(v_ist -> 'by_kind', '[]'::jsonb)) x WHERE x ->> 'item_type' IS NOT DISTINCT FROM i ->> 'item_type';
            INSERT INTO settlement_prepayments_immo (settlement_tenant_id, period_from, period_to, settlement_kind_code, amount_target, amount_actual, amount_used)
            VALUES (t.id, t.use_from, t.use_to, NULLIF(i ->> 'settlement_kind_code', ''), (i ->> 'amount_gross')::numeric, v_ist_amt,
                    CASE WHEN v_mode = 'actual_payments' THEN v_ist_amt ELSE (i ->> 'amount_gross')::numeric END);
        END LOOP;
        v_used := COALESCE(v_used, 0) + COALESCE(t.prepay_manual_corr, 0);
        v_bal := round(v_total, 2) - v_used;
        v_capped := v_bal > 0 AND COALESCE(t.delivered_on, t.sent_on, v_asof) > s.deadline_on AND COALESCE(immo_p1_usage_class(t.contract_id), 'residential') IN ('residential', 'mixed');
        SELECT COALESCE(sum(lab.l * COALESCE(la.amt, 0) / NULLIF(c.allocable_total, 0)), 0) INTO v_35a
          FROM settlement_cost_totals_immo c
          CROSS JOIN LATERAL (SELECT COALESCE(sum((e ->> 'labor_amount')::numeric), 0) AS l FROM jsonb_array_elements(COALESCE(c.source_items, '[]'::jsonb)) e) lab
          LEFT JOIN LATERAL (SELECT sum(l.amount) AS amt FROM settlement_lines_immo l WHERE l.settlement_tenant_id = t.id AND l.cost_type_code = c.cost_type_code
                                AND l.line_kind_code NOT IN ('pre_deduction', 'owner_share', 'vacancy_share', 'co2_landlord', 'adjustment')) la ON true
         WHERE c.settlement_id = s.id;
        UPDATE settlement_tenants_immo SET total_costs = round(v_total, 2), prepay_mode_code = v_mode, prepay_target = (v_soll ->> 'total_gross')::numeric,
               prepay_actual = (v_ist ->> 'total_gross')::numeric, prepay_used = v_used, balance = v_bal, claim_capped = v_capped,
               balance_payable = CASE WHEN v_capped THEN 0 ELSE v_bal END, deadline_on = s.deadline_on,
               co2_landlord_amount = (SELECT sum(l.amount) FROM settlement_lines_immo l WHERE l.settlement_tenant_id = t.id AND l.line_kind_code = 'co2_landlord'),
               co2_tenant_amount = (SELECT sum(l.amount) FROM settlement_lines_immo l WHERE l.settlement_tenant_id = t.id AND l.part_role_code = 'co2' AND l.line_kind_code <> 'co2_landlord'),
               tax35a_labor_amount = NULLIF(round(v_35a, 2), 0)
         WHERE id = t.id;
        IF COALESCE(t.prepay_manual_corr, 0) <> 0 THEN
            PERFORM immo_p1_finding_add(s.id, 'tenants', 'PREPAYMENT-MANUAL-CORRECTION', 'warning',
                'Die Vorauszahlungen wurden von Hand um ' || immo_p1_fmt(t.prepay_manual_corr, 2) || ' EUR korrigiert: ' || COALESCE(t.prepay_manual_reason, ''),
                p_unit => t.unit_id, p_contract => t.contract_id, p_tenant => t.id, p_amount => t.prepay_manual_corr, p_legal_ref => '§ 556 Abs. 3 BGB');
        END IF;
        IF v_capped THEN
            PERFORM immo_p1_finding_add(s.id, 'tenants', 'CLAIM-CAPPED', 'warning',
                'Die Abrechnungsfrist ist abgelaufen; eine Nachzahlung von ' || immo_p1_fmt(v_bal, 2) || ' EUR kann nicht mehr gefordert werden',
                p_unit => t.unit_id, p_contract => t.contract_id, p_tenant => t.id, p_amount => v_bal, p_params => jsonb_build_object('deadline_on', s.deadline_on),
                p_legal_ref => '§ 556 Abs. 3 Satz 3 BGB', p_consequence => 'Nachforderungen sind nach Fristablauf ausgeschlossen, Guthaben bleiben bestehen');
        END IF;
        IF v_total <> 0 AND v_used = 0 THEN
            PERFORM immo_p1_finding_add(s.id, 'tenants', 'NO-PREPAYMENTS', 'info', 'Für den Mieter sind keine Vorauszahlungen im Zeitraum bekannt',
                p_unit => t.unit_id, p_contract => t.contract_id, p_tenant => t.id);
        END IF;
    END LOOP;
    RETURN jsonb_build_object('step', 'tenants', 'tenants', v_n, 'adjustments', v_adj);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Ablaufsteuerung
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_settlement_calculate(p_settlement_id integer, p_opts jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s        settlements_immo%ROWTYPE;
    v_steps  jsonb := '{}'::jsonb;
    v_tot    record;
    v_blk    integer; v_wrn integer; v_inf integer;
    v_cb     integer := 0; v_cw integer := 0;
    v_comp   jsonb;
    v_tenants jsonb;
    v_cts    jsonb;
BEGIN
    v_steps := v_steps || jsonb_build_object('frame', immo_p1_step_frame(p_settlement_id, p_opts));
    v_steps := v_steps || jsonb_build_object('segments', immo_p1_step_segments(p_settlement_id));
    v_steps := v_steps || jsonb_build_object('consumption', immo_p1_step_consumption(p_settlement_id));
    v_steps := v_steps || jsonb_build_object('costs', immo_p1_step_costs(p_settlement_id));
    v_steps := v_steps || jsonb_build_object('heating', immo_p1_step_heating(p_settlement_id));
    v_steps := v_steps || jsonb_build_object('co2', immo_p1_step_co2(p_settlement_id));
    v_steps := v_steps || jsonb_build_object('distribute', immo_p1_step_distribute(p_settlement_id, p_opts));
    v_steps := v_steps || jsonb_build_object('tenants', immo_p1_step_tenants(p_settlement_id, p_opts));

    SELECT * INTO s FROM settlements_immo WHERE id = p_settlement_id;
    SELECT COALESCE(sum(c.gross_total), 0) AS gross, COALESCE(sum(c.landlord_total), 0) + COALESCE(sum(c.non_allocable_total), 0) AS ll
      INTO v_tot FROM settlement_cost_totals_immo c WHERE c.settlement_id = s.id;
    UPDATE settlements_immo SET
           total_costs = v_tot.gross,
           total_tenant_share = (SELECT COALESCE(sum(t.total_costs), 0) FROM settlement_tenants_immo t JOIN recipient_kinds_immo rk ON rk.code = t.recipient_kind_code WHERE t.settlement_id = s.id AND NOT rk.is_landlord_side),
           total_landlord_share = v_tot.ll,
           total_prepayments = (SELECT COALESCE(sum(t.prepay_used), 0) FROM settlement_tenants_immo t WHERE t.settlement_id = s.id),
           total_balance = (SELECT COALESCE(sum(t.balance), 0) FROM settlement_tenants_immo t WHERE t.settlement_id = s.id),
           status_code = 'calculated', calculated_at = now(), calculated_by = immo_current_employee()
     WHERE id = s.id;

    -- Rechtsprüfung über die Regelfunktionen; die Befunde des Rechenwegs fließen über immo_rule_settlement_calc ein
    BEGIN
        v_comp := immo_compliance_run('settlement', s.id, 'manual');
    EXCEPTION WHEN OTHERS THEN
        v_comp := jsonb_build_object('ok', false, 'error', SQLERRM);
    END;
    SELECT count(*) FILTER (WHERE severity_code = 'blocking'), count(*) FILTER (WHERE severity_code = 'warning'), count(*) FILTER (WHERE severity_code = 'info')
      INTO v_cb, v_cw, v_inf FROM settlement_calc_findings_immo WHERE settlement_id = s.id;
    SELECT GREATEST(v_cb, COALESCE(count(*) FILTER (WHERE f.severity_code = 'blocking'), 0)), GREATEST(v_cw, COALESCE(count(*) FILTER (WHERE f.severity_code = 'warning'), 0))
      INTO v_blk, v_wrn FROM compliance_findings_immo f WHERE f.entity_type = 'settlement' AND f.entity_id = s.id AND f.status_code = 'open';
    UPDATE settlements_immo SET finding_blocking_count = v_blk, finding_warning_count = v_wrn WHERE id = s.id;

    SELECT jsonb_agg(jsonb_build_object('settlement_tenant_id', t.id, 'unit_id', t.unit_id, 'contract_id', t.contract_id, 'recipient_kind', t.recipient_kind_code, 'unit_label', t.unit_label,
               'name', t.recipient_name, 'use_from', t.use_from, 'use_to', t.use_to, 'total_costs', t.total_costs, 'prepay_used', t.prepay_used, 'balance', t.balance,
               'balance_payable', t.balance_payable, 'claim_capped', t.claim_capped) ORDER BY t.use_from, t.id)
      INTO v_tenants FROM settlement_tenants_immo t WHERE t.settlement_id = s.id;
    SELECT jsonb_agg(jsonb_build_object('cost_type', c.cost_type_code, 'gross_total', c.gross_total, 'non_allocable_total', c.non_allocable_total, 'allocable_total', c.allocable_total,
               'pre_deduction_total', c.pre_deduction_total, 'adjusted_total', c.adjusted_total, 'landlord_total', c.landlord_total, 'tenant_total', c.tenant_total,
               'key_text', c.key_text) || immo_p9d_key_info(c.settlement_id, c.cost_type_code) ORDER BY c.sort, c.cost_type_code)
      INTO v_cts FROM settlement_cost_totals_immo c WHERE c.settlement_id = s.id;
    SELECT * INTO s FROM settlements_immo WHERE id = p_settlement_id;
    RETURN jsonb_build_object('ok', true, 'settlement_id', s.id, 'status', s.status_code, 'profile', s.calc_profile_code, 'steps', v_steps,
        'totals', jsonb_build_object('total_costs', s.total_costs, 'tenant_share', s.total_tenant_share, 'landlord_share', s.total_landlord_share,
                                     'prepayments', s.total_prepayments, 'balance', s.total_balance),
        'findings', jsonb_build_object('blocking', s.finding_blocking_count, 'warning', s.finding_warning_count, 'calc_info', v_inf, 'compliance', v_comp),
        'tenants', COALESCE(v_tenants, '[]'::jsonb), 'cost_types', COALESCE(v_cts, '[]'::jsonb),
        'contract', jsonb_build_object(
            'before_step_5', jsonb_build_object(
                'settlement_segments_immo', 'Zeitsegmente des Zeitraums (segment_from, segment_to, days, reasons), lückenlos und tag-genau',
                'settlement_tenants_immo', 'Eine Zeile je Nutzungsabschnitt einer Einheit (Mieter, Leerstand, Eigennutzung; use_from, use_to, recipient_kind_code, contract_id); Handfelder prepay_manual_corr bleiben',
                'settlement_meter_values_immo', 'Verbrauch je Messstelle und Segment (quantity, basis_code time_share oder exact, is_estimated); Zeilen ohne segment_id sind die Gesamtwerte des Zeitraums',
                'settlement_cost_totals_immo', 'Eine Zeile je Kostenart mit allocable_total und source_items (item_id, amount, non_allocable, fuel_kwh, co2_kg, co2_cost_gross, labor_amount, quantity, direct_unit_id); Verteilfelder pre_deduction_total, adjusted_total, landlord_total, tenant_total sind noch NULL',
                'settlement_calc_findings_immo', 'Befunde der Schritte frame, segments, consumption und costs'),
            'step_5_6_must_write', jsonb_build_object(
                'lines', 'In settlement_lines_immo je Mieterzeile (settlement_tenant_id), Kostenart und Teil eine Zeile: line_kind_code cost_share, heating_cut oder co2_landlord, part_role_code heating_base, heating_consumption, hot_water_base, hot_water_consumption oder co2, amount gerundet, explanation, key_label; segment_id bleibt NULL; Vermieteranteil als Zeile mit recipient_kind_code der Vermieterseite',
                'totals', 'In settlement_cost_totals_immo der Heiz- und CO2-Kostenarten tenant_total UND landlord_total setzen (nicht NULL); Schritt 7 überspringt Kostenarten mit tenant_total gleich nicht NULL und alle Heizkostenarten, solange immo_p1_heating_applies wahr ist',
                'tenant_fields', 'co2_tenant_amount und co2_landlord_amount rechnet Schritt 8 aus den Zeilen (part_role_code co2, line_kind_code co2_landlord); Kürzungen (cut_pct, cut_amount) schreibt Schritt 5 oder 6 selbst auf settlement_tenants_immo; Schritt 8 überschreibt sie nicht',
                'findings', 'Befunde über immo_p1_finding_add(settlement_id, step, rule_code, severity, message, ...) in settlement_calc_findings_immo; rule_code in Großbuchstaben mit Bindestrich, Regelcode in compliance_rules_immo mit rule_function immo_rule_settlement_calc; der Platzhalterbefund HEATING-NOT-DISTRIBUTED und CO2-NOT-SPLIT entfällt, wenn die Verteilung stattfindet',
                'replace', 'immo_p1_step_heating(p_settlement_id int) und immo_p1_step_co2(p_settlement_id int) per CREATE OR REPLACE in p1e-heating.sql und p1f-co2.sql, Rückgabe jsonb mit Schlüssel step')),
        'calculated_at', s.calculated_at);
END
$$;

-- Befunde des Rechenwegs zu einem Regelcode (Befundcode in Großbuchstaben mit Bindestrich) als Antwort einer Prüfregel
CREATE OR REPLACE FUNCTION immo_p1_rule_findings(p_entity_id bigint, p_code text) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT COALESCE(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('message', f.message, 'details', COALESCE(f.params, '{}'::jsonb) || jsonb_build_object('amount', f.amount),
               'fingerprint_parts', f.fingerprint, 'severity_code', f.severity_code, 'legal_ref', f.legal_ref, 'consequence', f.consequence,
               'cost_type_code', f.cost_type_code, 'unit_id', f.unit_id, 'contract_id', f.contract_id, 'meter_point_id', f.meter_point_id)) ORDER BY f.id), '[]'::jsonb)
              FROM settlement_calc_findings_immo f
             WHERE f.settlement_id = p_entity_id
               AND (upper(replace(f.rule_code, '_', '-')) = p_code OR (p_code = 'CALC-CONSUMPTION' AND f.step_code = 'consumption')));
END
$$;

-- Prüfregel (allgemein): der Regelcode kommt aus dem Aufruf
CREATE OR REPLACE FUNCTION immo_rule_settlement_calc(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN immo_p1_rule_findings(p_entity_id, p_context ->> 'rule_code');
END
$$;

-- API-Hülle: Abrechnung berechnen (Recht settlement.calculate)
CREATE OR REPLACE FUNCTION immo_api_calculate_settlement(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_id integer := immo_pj_int(p, 'settlement_id');
BEGIN
    IF v_id IS NULL THEN PERFORM immo_raise('param', 'Die Abrechnung fehlt', jsonb_build_object('field', 'settlement_id')); END IF;
    PERFORM immo_api_check_entity('settlement.calculate', 'settlement', v_id);
    RETURN immo_api_wrap(immo_settlement_calculate(v_id, COALESCE(p -> 'opts', '{}'::jsonb)), 'result');
END
$$;

COMMENT ON FUNCTION immo_p1_totals_update(integer, text) IS 'Abrechnungsgerüst: schreibt Vorwegabzug, Vermieter- und Mieteranteil einer Kostenart aus den Zeilen in die Kostensummen';
COMMENT ON FUNCTION immo_p1_distribute_resale(integer, text) IS 'Abrechnungsgerüst: Weiterberechnung eines Zählerverbrauchs mit Preisbildung (Durchschnittspreis oder fester Tarif, gedeckelt auf den Durchschnittspreis)';
COMMENT ON FUNCTION immo_p1_distribute_cost_type(integer, text, jsonb) IS 'Abrechnungsgerüst: verteilt eine Kostenart (Direktstücke, Regelfenster, Regelteile mit Vorwegabzug und Rest; ohne Regel Voreinstellung der Kostenart oder gesetzlicher Flächenschlüssel; IMMO_NO_RULE ohne Möglichkeit)';
COMMENT ON FUNCTION immo_p1_step_distribute(integer, jsonb) IS 'Abrechnungsgerüst Schritt 7: Verteilung der Nicht-Heizkosten nach Schlüsseln; überspringt Heizkostenarten und bereits verteilte Kostenarten';
COMMENT ON FUNCTION immo_p1_step_tenants(integer, jsonb) IS 'Abrechnungsgerüst Schritt 8: Handkorrekturen, Vorauszahlungen, Saldo, Kappung nach Abrechnungsfrist, Lohnanteil nach § 35a, CO2-Felder';
COMMENT ON FUNCTION immo_settlement_calculate(integer, jsonb) IS 'Abrechnungsgerüst: berechnet eine Abrechnung in acht Schritten (Rahmen, Segmente, Verbrauch, Kosten, Heizung, CO2, Verteilung, Mieterzeilen); idempotent; liefert Ergebnis und Schnittstellenbeschreibung für die Heiz- und CO2-Schritte';
COMMENT ON FUNCTION immo_rule_settlement_calc(bigint, jsonb) IS 'Prüfregel: liefert die Befunde des Rechenwegs der Abrechnung zum Regelcode des Aufrufs';
COMMENT ON FUNCTION immo_api_calculate_settlement(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Berechnet eine Abrechnung neu; prüft zuerst das Recht settlement.calculate';

-- Prüfregeln der Abrechnung (Regelcodes der Basisdaten): geben die Befunde des Rechenwegs zum Code zurück
CREATE OR REPLACE FUNCTION immo_rule_cost_not_allocable_residential(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'COST-NOT-ALLOCABLE-RESIDENTIAL'); END
$$;
CREATE OR REPLACE FUNCTION immo_rule_cost_not_agreed(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'COST-NOT-AGREED'); END
$$;
CREATE OR REPLACE FUNCTION immo_rule_vacancy_on_tenants(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'VACANCY-ON-TENANTS'); END
$$;
CREATE OR REPLACE FUNCTION immo_rule_key_changed_mid_period(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'KEY-CHANGED-MID-PERIOD'); END
$$;
CREATE OR REPLACE FUNCTION immo_rule_key_deviates_from_contract(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'KEY-DEVIATES-FROM-CONTRACT'); END
$$;
CREATE OR REPLACE FUNCTION immo_rule_key_legal_default_area(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'KEY-LEGAL-DEFAULT-AREA'); END
$$;
CREATE OR REPLACE FUNCTION immo_rule_co2_not_split(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'CO2-NOT-SPLIT'); END
$$;
CREATE OR REPLACE FUNCTION immo_rule_prepayment_manual_correction(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'PREPAYMENT-MANUAL-CORRECTION'); END
$$;
CREATE OR REPLACE FUNCTION immo_rule_resale_tariff_deviation(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'RESALE-TARIFF-DEVIATION'); END
$$;
CREATE OR REPLACE FUNCTION immo_rule_resale_without_clause(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'RESALE-WITHOUT-CLAUSE'); END
$$;

COMMENT ON FUNCTION immo_p1_group_units(p_group integer, p_on date) IS 'Abrechnungsgerüst: Einheiten eines Abrechnungskreises an einem Stichtag (Mitglied als Einheit, Haus oder Grundstück, Einheit und Mitgliedschaft gültig)';
COMMENT ON FUNCTION immo_p1_group_units_in(p_group integer, p_from date, p_to date) IS 'Abrechnungsgerüst: Einheiten, die irgendwann im Zeitraum zum Abrechnungskreis gehören';
COMMENT ON FUNCTION immo_p1_group_buildings(p_group integer, p_from date, p_to date) IS 'Abrechnungsgerüst: Häuser des Abrechnungskreises im Zeitraum (Mitglied als Haus oder Haus einer Mitgliedseinheit)';
COMMENT ON FUNCTION immo_p1_group_plots(p_group integer, p_from date, p_to date) IS 'Abrechnungsgerüst: Grundstücke des Abrechnungskreises im Zeitraum';
COMMENT ON FUNCTION immo_p1_group_points(p_group integer, p_from date, p_to date) IS 'Abrechnungsgerüst: Messstellen im Umfang des Abrechnungskreises (Einheit, Haus, Grundstück oder Abrechnungskreis)';
COMMENT ON FUNCTION immo_p1_legal_num(p_key text, p_on date, p_owner integer) IS 'Abrechnungsgerüst: Rechtsparameter als Zahl; fehlt der Wert, wird nichts angenommen (IMMO_LEGAL_PARAM_MISSING)';
COMMENT ON FUNCTION immo_p1_is_heating_cost_type(p_cost_type text) IS 'Abrechnungsgerüst: Ist die Kostenart eine Heiz-/Warmwasserkostenart (Heizkostenrolle oder Abrechnungsart Heizung)?';
COMMENT ON FUNCTION immo_period_segments(p_billing_group_id integer, p_from date, p_to date, p_opts jsonb) IS 'Zeitsegmente einer Abrechnungsgruppe (Mieterwechsel, Leerstand, Flächenänderung, Personenwechsel, Zählerstände); mit settlement_id in den Optionen werden sie gespeichert';
COMMENT ON FUNCTION immo_p1_step_segments(p_settlement_id integer) IS 'Schritt 2: Segmente und Mieterzeilen (Nutzungsabschnitte je Einheit); Handfelder bleiben beim Neuberechnen erhalten';
COMMENT ON FUNCTION immo_p1_plaus_severity(p_code text, p_on date) IS 'Schwere einer Verbrauchs-Plausibilitätsregel zum Stichtag (aus den Daten, sonst Hinweis)';
COMMENT ON FUNCTION immo_p1_step_consumption(p_settlement_id integer) IS 'Schritt 3: Verbrauch je Messstelle und Segment (Zwischenablesung, sonst zeitanteilig)';
COMMENT ON FUNCTION immo_p1_ct_allocable(p_cost_type text, p_usage_class text, p_on date) IS 'Abrechnungsgerüst: Ist eine Kostenart für irgendeine Nutzungsklasse umlagefähig (Katalogkennzeichen oder Sonderregel cost_type_rules_immo)?';
COMMENT ON FUNCTION immo_p1_item_base_amount(cost_items_immo, boolean) IS 'Basisbetrag einer Kostenposition für die Abrechnung (brutto abzüglich nicht abziehbarer Vorsteuer, oder netto); Grundlage der Berechnung und der Vorschau';
COMMENT ON FUNCTION immo_p1_item_fraction(text, date, date, date, date, date, date) IS 'Angesetzter Anteil einer Kostenposition im Abrechnungszeitraum (Abflussprinzip: 1 oder 0, sonst Tagesanteil des Leistungszeitraums); Grundlage der Berechnung und der Vorschau';
COMMENT ON FUNCTION immo_p1_step_costs(p_settlement_id integer) IS 'Schritt 4: Kosten aus Belegen mit Leistungszeitraum-Abgrenzung, Umlagefähigkeit und Aufteilungen je Kostenart';
COMMENT ON FUNCTION immo_p1_step_co2(p_settlement_id integer) IS 'Schritt 6 (Platzhalter): CO2-Aufteilung; meldet CO2-NOT-SPLIT, bis p1f-co2.sql die Funktion ersetzt';
COMMENT ON FUNCTION immo_p1_fmt(p_value numeric, p_scale integer) IS 'Abrechnungsgerüst: Zahl für Erläuterungstexte (Dezimalkomma, ohne Tausendertrennung)';
COMMENT ON FUNCTION immo_p1_usage_class(p_contract integer) IS 'Abrechnungsgerüst: Nutzungsklasse eines Vertrags (Mietvertragskopf, sonst nach Vertragsart)';
COMMENT ON FUNCTION immo_p1_chargeable(p_contract integer, p_cost_type text, p_on date, OUT o_ok boolean, OUT o_reason text) IS 'Abrechnungsgerüst: Darf die Kostenart diesem Vertrag in Rechnung gestellt werden? o_reason: not_allocable_residential, not_allocable_commercial, not_agreed';
COMMENT ON FUNCTION immo_p1_rule_at(p_sid integer, p_cost_type text, p_on date) IS 'Abrechnungsgerüst: gültige Verteilregel (ohne Folgeregel) einer Kostenart an einem Tag: Profil, dann Geltungsbereich (Haus vor Abrechnungskreis vor Grundstück), dann neuester Beginn';
COMMENT ON FUNCTION immo_p1_distribute_direct(p_sid integer, p_cost_type text, p_unit integer, p_amount numeric, p_from date, p_to date, p_scale integer, p_compensate boolean, p_part_id integer, p_part_role text, p_recipient_override text, p_profile text, p_explain text) IS 'Abrechnungsgerüst: Direktzurechnung eines Betrags an eine Einheit: die Nutzer der Einheit tragen nach Tagen ihrer Nutzung im Zeitraum (Vermieterseite: Leerstand, Eigennutzung)';
COMMENT ON FUNCTION immo_p1_distribute_part(p_sid integer, p_cost_type text, p_part alloc_rule_parts_immo, p_slice numeric, p_win_from date, p_win_to date, p_vacancy text, p_time_basis text, p_scale integer, p_profile text, p_implicit boolean) IS 'Abrechnungsgerüst: Verteilung eines Regelteils: Teilbetrag p_slice nach den Schlüsselwerten der Mieterzeilen im Fenster. Rückgabe: {assigned, landlord_side}';
COMMENT ON FUNCTION immo_p1_time_units(p_from date, p_to date, p_basis text) IS 'Abrechnungsgerüst: Zeiteinheiten eines Zeitraums nach Zeitbasis: Tage, ganze Monate (Teilmonate anteilig nach Tagen) oder halbe Monate (je Monat auf 0,5 gerundet)';
COMMENT ON FUNCTION immo_p1_unit_user(p_unit integer, p_on date, OUT o_kind text, OUT o_status text, OUT o_contract integer, OUT o_party integer) IS 'Abrechnungsgerüst: Nutzer einer Einheit an einem Tag: ausdrückliche Belegung, sonst belegender Vertrag, sonst Leerstand (gleiche Rangfolge wie immo_unit_status). o_kind ist die Empfängerart der Abrechnung (tenant, owner_use, vacancy, free_use, third), abgeleitet aus dem Belegungszustand.';
COMMENT ON FUNCTION immo_p1_finding_add(p_settlement_id integer, p_step text, p_rule_code text, p_severity text, p_message text, p_cost_type text, p_unit integer, p_contract integer, p_point integer, p_tenant integer, p_amount numeric, p_params jsonb, p_legal_ref text, p_consequence text) IS 'Abrechnungsgerüst: Befund der Berechnung ablegen (Daten für die Regelfunktionen; siehe settlement_calc_findings_immo)';
COMMENT ON FUNCTION immo_p1_heating_applies(p_settlement_id integer) IS 'Abrechnungsgerüst: Sind Heiz- und Warmwasserkosten des Abrechnungskreises nach der HeizkostenV zu verteilen? Gilt, solange keine Heizungskonfiguration die Anwendung ausschließt (heizkostenv_applies = false mit Ausnahmetatbestand). Ohne Konfiguration gilt die Verordnung als anwendbar. Stichtag ist das Ende des Zeitraums.';
COMMENT ON FUNCTION immo_p1_step_frame(p_settlement_id integer, p_opts jsonb) IS 'Schritt 1: Rahmen (Abrechnung, Sperre, Zeitraum, Profil, Frist) und Löschen der abgeleiteten Zeilen';
COMMENT ON FUNCTION immo_p1_step_heating(p_settlement_id integer) IS 'Schritt 5 (Platzhalter): Heizkostenverteilung; meldet HEATING-NOT-DISTRIBUTED, bis p1e-heating.sql die Funktion ersetzt';
COMMENT ON FUNCTION immo_p1_scope_factor(p_part integer, p_unit integer, p_contract integer, p_on date) IS 'Abrechnungsgerüst: Faktor der Teilnahme einer Einheit am Regelteil (Scopes): keine Zeile = 1, nicht einbezogen = 0, sonst der Faktor; genauester Treffer gewinnt';
COMMENT ON FUNCTION immo_p1_part_keys(p_sid integer, p_part alloc_rule_parts_immo, p_vacancy text, p_time_basis text, p_win_from date, p_win_to date, p_split text) IS 'Abrechnungsgerüst: Schlüsselwerte je Mieterzeile für einen Regelteil. Rückgabe: tenant_id (NULL = Allgemeinverbrauch, trägt der Vermieter), kd = Schlüsselwert, tnum/tden = Zeiteinheiten der Nutzung und des Fensters. Zeitgewichtet (time_weighted): kd = Summe Wert mal Zeiteinheiten der Segmente; sonst fester Einheitenwert, aufgeteilt auf die Nutzer der Einheit nach Tagen. Leerstand und Eigennutzung (Vermieterseite) tragen mit (landlord_bears) oder bleiben aus dem Schlüssel (spread_to_tenants).';
COMMENT ON FUNCTION immo_p1_emit_lines(p_sid integer, p_cost_type text, p_rows jsonb, p_scale integer, p_slice numeric, p_compensate boolean) IS 'Abrechnungsgerüst: Zeilen einfügen: Beträge je Zeile auf den Rundungsmaßstab; im gesetzlichen Profil wird der Rundungsrest der größten Zeile zugeschlagen (Summe der Zeilen = Teilbetrag). p_rows ist eine JSON-Liste roher Zeilen. Rückgabe: Summe der eingefügten Beträge.';
COMMENT ON FUNCTION immo_p1_rule_findings(p_entity_id bigint, p_code text) IS 'Abrechnungsgerüst: Befunde des Rechenwegs zu einem Regelcode (Befundcode in Großbuchstaben mit Bindestrich) als Antwort einer Prüfregel';
COMMENT ON FUNCTION immo_rule_cost_not_allocable_residential(p_entity_id bigint, p_context jsonb) IS 'Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten';
COMMENT ON FUNCTION immo_rule_cost_not_agreed(p_entity_id bigint, p_context jsonb) IS 'Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten';
COMMENT ON FUNCTION immo_rule_vacancy_on_tenants(p_entity_id bigint, p_context jsonb) IS 'Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten';
COMMENT ON FUNCTION immo_rule_key_changed_mid_period(p_entity_id bigint, p_context jsonb) IS 'Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten';
COMMENT ON FUNCTION immo_rule_key_deviates_from_contract(p_entity_id bigint, p_context jsonb) IS 'Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten';
COMMENT ON FUNCTION immo_rule_key_legal_default_area(p_entity_id bigint, p_context jsonb) IS 'Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten';
COMMENT ON FUNCTION immo_rule_co2_not_split(p_entity_id bigint, p_context jsonb) IS 'Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten';
COMMENT ON FUNCTION immo_rule_prepayment_manual_correction(p_entity_id bigint, p_context jsonb) IS 'Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten';
COMMENT ON FUNCTION immo_rule_resale_tariff_deviation(p_entity_id bigint, p_context jsonb) IS 'Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten';
COMMENT ON FUNCTION immo_rule_resale_without_clause(p_entity_id bigint, p_context jsonb) IS 'Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode der Basisdaten';
COMMENT ON FUNCTION immo_p1_key_metric(text, date, integer) IS 'Abrechnungsgerüst: Kennzahlwert für den Schlüssel; Abrechnungsfläche und beheizte Fläche fallen ohne eigenen Wert auf Wohn-, dann Nutzfläche zurück';
