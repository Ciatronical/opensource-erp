-- ============================================================================
-- Paket 1 Schritt F (Kürzel s6): CO2-Kostenaufteilung nach CO2KostAufG (Schritt 6 der Abrechnung)
--
-- Ersetzt den Platzhalter immo_p1_step_co2 des Abrechnungsgerüsts (p1b-settlement-core.sql).
-- Rechenwerte kommen nie aus dem Funktionstext: Stufen aus co2_stages_immo, Preise aus co2_prices_immo, Emissionsfaktoren aus
-- co2_emission_factors_immo, Heizwerte aus fuel_heating_values_immo, Schwellen und Prozentsätze aus immo_legal_param
-- (fehlt ein Wert: IMMO_LEGAL_PARAM_MISSING), Ausnahmen nach § 9 aus building_co2_settings_immo und co2_exemption_kinds_immo.
--
-- Ablauf je Abrechnung: Kostenpositionen mit CO2-Angaben (eigene Kostenart mit Heizkostenrolle co2_levy oder in den Brennstoffkosten
-- enthaltene CO2-Kosten) werden je Versorgungsgruppe (Heizungskonfiguration, Gebäude oder Einheit) zusammengefasst, der spezifische
-- Ausstoß je Quadratmeter und Jahr gebildet, in die Stufentabelle eingestuft und der Vermieteranteil bestimmt. Das Ergebnis steht in
-- settlement_co2_immo (Pflichtangaben für das Mieterblatt), die Beträge in settlement_lines_immo.
-- ============================================================================

-- ---------------------------------------------------------------------------------------------------------------------
-- Hilfsfunktionen
-- ---------------------------------------------------------------------------------------------------------------------

-- Zahl aus der API-Nutzlast (leer = NULL; falscher Typ ergibt IMMO_PARAM)
CREATE OR REPLACE FUNCTION immo_co2_num(p jsonb, k text) RETURNS numeric LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v text := NULLIF(btrim(p ->> k), '');
BEGIN
    IF v IS NULL THEN RETURN NULL; END IF;
    IF v !~ '^-?[0-9]{1,14}(\.[0-9]{1,6})?$' THEN
        PERFORM immo_raise('param', 'Der Wert muss eine Zahl sein', jsonb_build_object('field', k));
    END IF;
    RETURN v::numeric;
END
$$;

-- Stufe der Stufentabelle für einen spezifischen Ausstoß (von einschließlich, bis ausschließlich), gültig am Stichtag
CREATE OR REPLACE FUNCTION immo_co2_stage(p_model text, p_kg numeric, p_on date) RETURNS co2_stages_immo LANGUAGE plpgsql STABLE AS $$
DECLARE v co2_stages_immo%ROWTYPE;
BEGIN
    SELECT * INTO v FROM co2_stages_immo st
     WHERE st.model_code = p_model AND st.valid_from <= p_on AND (st.valid_to IS NULL OR st.valid_to >= p_on)
       AND st.from_kg <= p_kg AND (st.to_kg IS NULL OR p_kg < st.to_kg)
     ORDER BY st.valid_from DESC, st.id DESC LIMIT 1;
    RETURN v;
END
$$;

-- Emissionsfaktor (kg CO2 je kWh Heizwert) eines Brennstoffs am Stichtag; NULL, wenn nichts hinterlegt ist
CREATE OR REPLACE FUNCTION immo_co2_factor(p_medium text, p_on date) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT f.kg_per_kwh FROM co2_emission_factors_immo f
     WHERE f.medium_code = p_medium AND f.valid_from <= p_on AND (f.valid_to IS NULL OR f.valid_to >= p_on)
     ORDER BY (f.variant IS NULL) DESC, f.valid_from DESC, f.id DESC LIMIT 1
$$;

-- CO2-Preis je Tonne am Stichtag (co2_prices_immo); NULL, wenn für das Jahr nichts hinterlegt ist
CREATE OR REPLACE FUNCTION immo_co2_price(p_on date) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT p.price_per_t FROM co2_prices_immo p
     WHERE p.valid_from <= p_on AND (p.valid_to IS NULL OR p.valid_to >= p_on)
     ORDER BY p.valid_from DESC, p.id DESC LIMIT 1
$$;

-- Brennstoffmenge in kWh aus Menge und Einheit über den Heizwert (fuel_heating_values_immo); NULL, wenn die Einheit nicht passt
CREATE OR REPLACE FUNCTION immo_co2_kwh(p_medium text, p_qty numeric, p_unit text, p_on date) RETURNS numeric LANGUAGE plpgsql STABLE AS $$
DECLARE v numeric;
BEGIN
    IF p_medium IS NULL OR p_qty IS NULL OR p_unit IS NULL THEN RETURN NULL; END IF;
    SELECT h.heating_value INTO v FROM fuel_heating_values_immo h
     WHERE h.medium_code = p_medium AND h.unit_code = p_unit AND h.valid_from <= p_on AND (h.valid_to IS NULL OR h.valid_to >= p_on)
     ORDER BY (h.variant IS NULL) DESC, h.valid_from DESC, h.id LIMIT 1;
    RETURN p_qty * v;
END
$$;

-- Heizungskonfiguration, die für eine Versorgungsgruppe gilt (Haus vor Abrechnungskreis vor Grundstück)
CREATE OR REPLACE FUNCTION immo_co2_config(p_group integer, p_buildings integer[], p_from date, p_to date) RETURNS heating_configs_immo LANGUAGE plpgsql STABLE AS $$
DECLARE v heating_configs_immo%ROWTYPE;
BEGIN
    SELECT h.* INTO v FROM heating_configs_immo h
     WHERE h.valid_from <= p_to AND (h.valid_to IS NULL OR h.valid_to >= p_from)
       AND (h.billing_group_id = p_group OR h.building_id = ANY (COALESCE(p_buildings, '{}'::integer[]))
            OR h.plot_id IN (SELECT x.plot_id FROM immo_p1_group_plots(p_group, p_from, p_to) x))
     ORDER BY (h.building_id = ANY (COALESCE(p_buildings, '{}'::integer[]))) DESC NULLS LAST, (h.billing_group_id IS NOT NULL) DESC, h.valid_from DESC, h.id DESC LIMIT 1;
    RETURN v;
END
$$;

-- Bezugsfläche: Summe der Kennzahl über die Einheiten der Gebäude (oder nur der einen Einheit) am Stichtag; fehlt die Kennzahl, gilt die
-- nächste aus Wohnfläche, Abrechnungsfläche, beheizter Fläche, zuletzt die Kennzahl am Gebäude. o_residential ist der Teil in Wohneinheiten.
CREATE OR REPLACE FUNCTION immo_co2_area(p_buildings integer[], p_unit integer, p_metric text, p_on date,
        OUT o_total numeric, OUT o_residential numeric, OUT o_metric text, OUT o_share_total numeric, OUT o_share_resid numeric) LANGUAGE plpgsql STABLE AS $$
DECLARE m text;
BEGIN
    o_total := 0; o_residential := 0; o_metric := NULL; o_share_total := 0; o_share_resid := 0;
    -- Wohnanteil für die Nutzungsart: erste Kennzahl der Reihe, die für Einheiten vorliegt (Abrechnungsfläche, beheizte Fläche, Nutzfläche, Wohnfläche)
    FOREACH m IN ARRAY ARRAY['billing_area', 'heated_area', 'usable_area', 'living_area'] LOOP
        SELECT COALESCE(sum(um.value), 0), COALESCE(sum(um.value) FILTER (WHERE ut.counts_as_dwelling OR ut.usage_class_code = 'residential'), 0)
          INTO o_share_total, o_share_resid
          FROM units_immo u JOIN unit_types_immo ut ON ut.code = u.unit_type_code
          JOIN LATERAL (SELECT x.value FROM unit_metrics_immo x
                         WHERE x.unit_id = u.id AND x.metric_type_code = m AND x.valid_from <= p_on AND (x.valid_to IS NULL OR x.valid_to >= p_on)
                         ORDER BY x.valid_from DESC, x.id DESC LIMIT 1) um ON true
         WHERE u.valid_from <= p_on AND (u.valid_to IS NULL OR u.valid_to >= p_on)
           AND CASE WHEN p_unit IS NOT NULL THEN u.id = p_unit ELSE u.building_id = ANY (COALESCE(p_buildings, '{}'::integer[])) END;
        EXIT WHEN o_share_total > 0;
    END LOOP;
    FOREACH m IN ARRAY ARRAY[COALESCE(p_metric, 'living_area'), 'living_area', 'billing_area', 'heated_area'] LOOP
        SELECT COALESCE(sum(um.value), 0), COALESCE(sum(um.value) FILTER (WHERE ut.counts_as_dwelling OR ut.usage_class_code = 'residential'), 0)
          INTO o_total, o_residential
          FROM units_immo u JOIN unit_types_immo ut ON ut.code = u.unit_type_code
          JOIN LATERAL (SELECT x.value FROM unit_metrics_immo x
                         WHERE x.unit_id = u.id AND x.metric_type_code = m AND x.valid_from <= p_on AND (x.valid_to IS NULL OR x.valid_to >= p_on)
                         ORDER BY x.valid_from DESC, x.id DESC LIMIT 1) um ON true
         WHERE u.valid_from <= p_on AND (u.valid_to IS NULL OR u.valid_to >= p_on)
           AND CASE WHEN p_unit IS NOT NULL THEN u.id = p_unit ELSE u.building_id = ANY (COALESCE(p_buildings, '{}'::integer[])) END;
        IF o_total > 0 THEN o_metric := m; RETURN; END IF;
    END LOOP;
    IF p_unit IS NULL THEN
        FOREACH m IN ARRAY ARRAY[COALESCE(p_metric, 'living_area'), 'living_area', 'billing_area', 'heated_area'] LOOP
            SELECT COALESCE(sum(x.value), 0), COALESCE(sum(x.value) FILTER (WHERE bt.usage_class_code = 'residential'), 0)
              INTO o_total, o_residential
              FROM unit_metrics_immo x JOIN buildings_immo b ON b.id = x.building_id JOIN building_types_immo bt ON bt.code = b.building_type_code
             WHERE x.building_id = ANY (COALESCE(p_buildings, '{}'::integer[])) AND x.metric_type_code = m
               AND x.valid_from <= p_on AND (x.valid_to IS NULL OR x.valid_to >= p_on);
            IF o_total > 0 THEN o_metric := m; RETURN; END IF;
        END LOOP;
    END IF;
END
$$;

-- Einstufung eines Gebäudes (oder einer Gebäudegruppe): Nutzungsart (Wohngebäude oder Nichtwohngebäude nach überwiegender Nutzung),
-- Ausnahme nach § 9 und Abgrenzung des CO2-Preises aus den Gebäudeangaben, Kleinhausregel nach § 7 Abs. 2
CREATE OR REPLACE FUNCTION immo_co2_facts(p_buildings integer[], p_unit integer, p_total numeric, p_resid numeric, p_on date,
        OUT o_usage text, OUT o_usage_source text, OUT o_mixed boolean, OUT o_resid_pct numeric, OUT o_exemption text, OUT o_exemption_reason text,
        OUT o_exemption_factor numeric, OUT o_scope text, OUT o_small_house boolean, OUT o_dwellings integer) LANGUAGE plpgsql STABLE AS $$
DECLARE
    b   buildings_immo%ROWTYPE;
    st  building_co2_settings_immo%ROWTYPE;
    v_min numeric;
    v_max_dw numeric;
    v_owner integer;
    v_bid integer;
BEGIN
    o_mixed := false; o_small_house := false; o_usage_source := 'area';
    v_bid := COALESCE((SELECT u.building_id FROM units_immo u WHERE u.id = p_unit), p_buildings[1]);
    SELECT s.* INTO st FROM building_co2_settings_immo s
     WHERE s.building_id = ANY (COALESCE(p_buildings, ARRAY[v_bid])) AND s.valid_from <= p_on AND (s.valid_to IS NULL OR s.valid_to >= p_on)
     ORDER BY (s.exemption_kind_code IS NOT NULL) DESC, s.valid_from DESC, s.id DESC LIMIT 1;
    o_scope := st.emission_scope_code;
    IF st.exemption_kind_code IS NOT NULL THEN
        o_exemption := st.exemption_kind_code; o_exemption_reason := st.exemption_reason;
        SELECT k.landlord_factor INTO o_exemption_factor FROM co2_exemption_kinds_immo k WHERE k.code = st.exemption_kind_code;
    END IF;
    IF COALESCE(p_total, 0) > 0 THEN
        o_resid_pct := round(100 * COALESCE(p_resid, 0) / p_total, 2);
        o_mixed := COALESCE(p_resid, 0) > 0 AND p_resid < p_total;
    END IF;
    IF st.usage_basis_code IN ('residential', 'non_residential') THEN
        o_usage := st.usage_basis_code; o_usage_source := 'setting';
    ELSIF o_resid_pct IS NOT NULL THEN
        v_min := immo_p1_legal_num('co2.mixed_use_residential_min_pct', p_on);
        o_usage := CASE WHEN o_resid_pct > v_min THEN 'residential' ELSE 'non_residential' END;
    ELSE
        SELECT * INTO b FROM buildings_immo WHERE id = v_bid;
        o_usage := CASE WHEN COALESCE((SELECT bt.usage_class_code FROM building_types_immo bt WHERE bt.code = b.building_type_code), 'residential') = 'residential'
                        THEN 'residential' ELSE 'non_residential' END;
        o_usage_source := 'building_type';
    END IF;
    -- Kleinhausregel: höchstens N Wohnungen, davon eine vom Eigentümer selbst genutzt (§ 7 Abs. 2)
    IF o_usage = 'residential' AND p_unit IS NULL THEN
        SELECT count(*) INTO o_dwellings FROM units_immo u JOIN unit_types_immo ut ON ut.code = u.unit_type_code
         WHERE u.building_id = ANY (COALESCE(p_buildings, '{}'::integer[])) AND ut.counts_as_dwelling
           AND u.valid_from <= p_on AND (u.valid_to IS NULL OR u.valid_to >= p_on);
        v_max_dw := immo_p1_legal_num('co2.small_house_max_dwellings', p_on);
        SELECT count(*) INTO v_owner FROM units_immo u JOIN unit_types_immo ut ON ut.code = u.unit_type_code
         WHERE u.building_id = ANY (COALESCE(p_buildings, '{}'::integer[])) AND ut.counts_as_dwelling
           AND u.valid_from <= p_on AND (u.valid_to IS NULL OR u.valid_to >= p_on)
           AND (SELECT x.o_kind FROM immo_p1_unit_user(u.id, p_on) x) = 'owner_use';
        o_small_house := o_dwellings > 0 AND o_dwellings <= v_max_dw AND v_owner > 0;
    END IF;
END
$$;

-- Verteilgrundlage der Einheiten einer Versorgungsgruppe (Einheiten der Gebäude oder die eine Einheit); NULL = keine Einschränkung
CREATE OR REPLACE FUNCTION immo_co2_scope_units(p_buildings integer[], p_unit integer, p_on date) RETURNS integer[] LANGUAGE plpgsql STABLE AS $$
DECLARE v integer[];
BEGIN
    IF p_unit IS NOT NULL THEN RETURN ARRAY[p_unit]; END IF;
    IF p_buildings IS NULL OR cardinality(p_buildings) = 0 THEN RETURN NULL; END IF;
    SELECT array_agg(u.id) INTO v FROM units_immo u WHERE u.building_id = ANY (p_buildings);
    RETURN COALESCE(v, '{}'::integer[]);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Schritt 6: CO2-Kostenaufteilung
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p1_step_co2(p_settlement_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s          settlements_immo%ROWTYPE;
    v_profile  text;
    v_gbld     integer[];
    v_items    jsonb := '[]'::jsonb;
    it         record;
    g          record;
    c          record;
    r          record;
    cfg        heating_configs_immo%ROWTYPE;
    mdl        co2_models_immo%ROWTYPE;
    stg        co2_stages_immo%ROWTYPE;
    ar         record;
    f          record;
    v_bset     integer[];
    v_ord      integer := 0;
    v_ratio    numeric;
    v_unit_bld integer;
    v_medium   text;
    v_kwh      numeric;
    v_fac      numeric;
    v_cost     numeric;
    v_kgs      numeric;
    v_kgc      numeric;
    v_sep_c    numeric;
    v_emb_c    numeric;
    v_sep_a    numeric;
    v_no       integer := 0;
    v_model    text;
    v_reason   text;
    v_start    date;
    v_elig_from date;
    v_pdays    integer;
    v_edays    integer;
    v_ydays    integer;
    v_phi      numeric;
    v_dec      integer;
    v_kg       numeric;
    v_kgsrc    text;
    v_csrc     text;
    v_price    numeric;
    v_area     numeric;
    v_kgm2     numeric;
    v_tpct     numeric;
    v_lpct     numeric;
    v_lbase    numeric;
    v_tbase    numeric;
    v_factor   numeric;
    v_exc      text;
    v_split    boolean;
    v_computed boolean;
    v_l_sep    numeric;
    v_l_emb    numeric;
    v_l_tot    numeric;
    v_c_tot    numeric;
    v_scope    integer[];
    v_notes    jsonb;
    v_disc     jsonb;
    v_cut_units integer[] := '{}';
    v_cut_pct  numeric;
    v_n_split  integer := 0;
    v_n_total  integer := 0;
    v_w        numeric;
    v_rows     jsonb;
    v_rows_l   jsonb;
    v_level    integer;
    v_tot_ct   numeric;
    v_l_ct     numeric;
    v_sumw     numeric;
    v_lnk      text;
    v_expl     text;
    v_carve    numeric;
    v_diff     numeric;
    v_part     numeric;
    v_lpart    numeric;
    v_lcode    text;
    v_types    text[] := '{}';
    t          text;
    v_applied  boolean;
    v_group_id bigint;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_settlement_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('step', 'co2', 'implemented', true, 'groups', 0); END IF;
    v_profile := COALESCE(NULLIF(btrim(s.calc_profile_code), ''), 'legal');
    DELETE FROM settlement_co2_immo WHERE settlement_id = s.id;
    SELECT COALESCE(array_agg(x.building_id), '{}') INTO v_gbld FROM immo_p1_group_buildings(s.billing_group_id, s.period_from, s.period_to) x;

    -- 1. Kostenpositionen mit CO2-Bezug einsammeln (Kostenart mit Rolle co2_levy, Brennstoffpositionen und Positionen mit CO2-Angaben)
    FOR it IN
        SELECT c1.cost_type_code, ct.heating_role_code AS role, ct.medium_code AS ct_medium,
               (e ->> 'item_id')::integer AS item_id, NULLIF(e ->> 'split_id', '')::integer AS split_id,
               COALESCE((e ->> 'amount')::numeric, 0) AS amount, COALESCE((e ->> 'non_allocable')::numeric, 0) AS non_alloc,
               COALESCE((e ->> 'fraction')::numeric, 1) AS frac,
               COALESCE((e ->> 'co2_kg')::numeric, 0) AS kg, COALESCE((e ->> 'co2_cost_gross')::numeric, 0) AS cost,
               (e ->> 'fuel_kwh')::numeric AS fuel_kwh, (e ->> 'quantity')::numeric AS qty, e ->> 'quantity_unit' AS qty_unit,
               NULLIF(e ->> 'direct_unit_id', '')::integer AS direct_unit,
               ci.building_id AS ci_building, ci.co2_emission_factor AS ci_factor,
               COALESCE((SELECT mp.medium_code FROM meter_points_immo mp WHERE mp.id = ci.source_point_id),
                        (SELECT sc.medium_code FROM supply_contracts_immo sc WHERE sc.contract_id = ci.supply_contract_id)) AS ci_medium, ci.period_to AS ci_to, COALESCE(ci.amount_gross, ci.amount_net) AS ci_total
          FROM settlement_cost_totals_immo c1
          JOIN cost_types_immo ct ON ct.code = c1.cost_type_code
          CROSS JOIN LATERAL jsonb_array_elements(COALESCE(c1.source_items, '[]'::jsonb)) e
          JOIN cost_items_immo ci ON ci.id = (e ->> 'item_id')::integer
         WHERE c1.settlement_id = s.id
           AND (ct.heating_role_code IN ('co2_levy', 'fuel') OR COALESCE((e ->> 'co2_kg')::numeric, 0) > 0 OR COALESCE((e ->> 'co2_cost_gross')::numeric, 0) > 0)
         ORDER BY c1.sort, c1.cost_type_code, (e ->> 'item_id')::integer, NULLIF(e ->> 'split_id', '')::integer NULLS FIRST
    LOOP
        v_ord := v_ord + 1;
        IF it.direct_unit IS NOT NULL THEN
            SELECT u.building_id INTO v_unit_bld FROM units_immo u WHERE u.id = it.direct_unit;
            v_bset := ARRAY[v_unit_bld];
        ELSIF it.ci_building IS NOT NULL THEN
            v_bset := ARRAY[it.ci_building];
        ELSE
            v_bset := v_gbld;
        END IF;
        cfg := immo_co2_config(s.billing_group_id, v_bset, s.period_from, s.period_to);
        v_medium := COALESCE(it.ct_medium, it.ci_medium, cfg.fuel_medium_code,
                             (SELECT ht.medium_code FROM heating_types_immo ht WHERE ht.code = cfg.heating_type_code));
        v_ratio := CASE WHEN it.split_id IS NOT NULL AND COALESCE(it.ci_total, 0) <> 0 AND it.frac > 0 THEN LEAST(1, it.amount / (it.frac * it.ci_total)) ELSE 1 END;
        v_kwh := NULL; v_kgc := 0; v_kgs := it.kg; v_cost := 0; v_sep_a := 0;
        IF it.role = 'co2_levy' THEN
            v_cost := CASE WHEN it.cost > 0 THEN it.cost ELSE it.amount END;
            v_sep_a := it.amount - it.non_alloc;
        ELSE
            v_cost := it.cost;
        END IF;
        IF it.role = 'fuel' OR (it.role IS DISTINCT FROM 'co2_levy' AND (it.fuel_kwh IS NOT NULL OR it.qty IS NOT NULL)) THEN
            v_kwh := COALESCE(it.fuel_kwh * it.frac * v_ratio, immo_co2_kwh(v_medium, it.qty * it.frac * v_ratio, it.qty_unit, it.ci_to));
            v_fac := COALESCE(it.ci_factor, immo_co2_factor(v_medium, it.ci_to));
            IF v_kwh IS NOT NULL AND v_fac IS NOT NULL THEN v_kgc := v_kwh * v_fac; END IF;
        END IF;
        v_items := v_items || jsonb_build_object('ord', v_ord, 'ct', it.cost_type_code, 'cfg_id', cfg.id, 'direct_unit', it.direct_unit,
            'bkey', array_to_string(v_bset, ','), 'is_sep', it.role = 'co2_levy', 'sep_alloc', v_sep_a, 'cost_stated', v_cost,
            'kg_stated', v_kgs, 'kg_computed', v_kgc, 'kwh', v_kwh, 'ci_to', it.ci_to);
    END LOOP;

    IF jsonb_array_length(v_items) = 0 THEN
        RETURN jsonb_build_object('step', 'co2', 'implemented', true, 'groups', 0, 'split', 0);
    END IF;
    v_dec := immo_p1_legal_num('co2.stage_decimals', s.period_to, s.owner_id)::integer;
    v_cut_pct := NULL;
    v_pdays := (s.period_to - s.period_from) + 1;
    v_ydays := ((s.period_from + interval '1 year')::date - s.period_from);

    -- 2. je Versorgungsgruppe einstufen und aufteilen
    FOR g IN
        SELECT x.cfg_id, x.direct_unit, x.bkey, min(x.ord) AS ord,
               COALESCE(sum(x.sep_alloc), 0) AS sep_alloc,
               COALESCE(sum(x.cost_stated) FILTER (WHERE x.is_sep), 0) AS cost_sep_stated,
               COALESCE(sum(x.cost_stated) FILTER (WHERE NOT x.is_sep), 0) AS cost_emb_stated,
               COALESCE(sum(x.kg_stated), 0) AS kg_stated, COALESCE(sum(x.kg_computed), 0) AS kg_computed,
               sum(x.kwh) AS kwh, max(x.ci_to) AS to_on
          FROM jsonb_to_recordset(v_items) AS x(ord integer, ct text, cfg_id integer, direct_unit integer, bkey text, is_sep boolean, sep_alloc numeric,
                                                 cost_stated numeric, kg_stated numeric, kg_computed numeric, kwh numeric, ci_to date)
         GROUP BY x.cfg_id, x.direct_unit, x.bkey ORDER BY min(x.ord)
    LOOP
        v_no := v_no + 1; v_n_total := v_n_total + 1;
        v_bset := CASE WHEN g.bkey = '' THEN '{}'::integer[] ELSE string_to_array(g.bkey, ',')::integer[] END;
        SELECT * INTO cfg FROM heating_configs_immo WHERE id = g.cfg_id;
        v_notes := '[]'::jsonb; v_reason := NULL; v_split := false; v_computed := false; stg := NULL;
        v_kgm2 := NULL; v_tpct := 0; v_lpct := 0; v_lbase := NULL; v_tbase := NULL; v_factor := NULL; v_exc := NULL;
        v_l_sep := 0; v_l_emb := 0; v_l_tot := 0;

        -- Fläche, Nutzungsart, Ausnahmen
        SELECT * INTO ar FROM immo_co2_area(v_bset, g.direct_unit, cfg.co2_area_metric_code, s.period_to);
        v_area := ar.o_total;
        SELECT * INTO f FROM immo_co2_facts(v_bset, g.direct_unit, ar.o_share_total, ar.o_share_resid, s.period_to);

        -- Emissionen und Kosten: ausgewiesen vor berechnet
        IF g.kg_stated > 0 THEN v_kg := g.kg_stated; v_kgsrc := 'stated';
        ELSIF g.kg_computed > 0 THEN v_kg := g.kg_computed; v_kgsrc := 'computed'; v_computed := true;
        ELSE v_kg := 0; v_kgsrc := 'missing'; END IF;
        v_price := immo_co2_price(COALESCE(g.to_on, s.period_to));
        v_sep_c := g.cost_sep_stated; v_emb_c := g.cost_emb_stated; v_csrc := 'stated';
        IF v_sep_c + v_emb_c = 0 THEN
            IF v_kg > 0 AND v_price IS NOT NULL THEN
                v_emb_c := round(v_kg / 1000 * v_price, 2); v_csrc := 'computed'; v_computed := true;
            ELSE
                v_csrc := 'missing';
            END IF;
        END IF;
        v_c_tot := v_sep_c + v_emb_c;

        -- Modell
        v_start := (SELECT min(st.valid_from) FROM co2_stages_immo st);
        IF v_profile = 'replica' THEN v_model := 'none'; v_reason := 'profile_replica';
        ELSIF COALESCE(cfg.co2_tenant_self_supplied, false) THEN v_model := 'self_supplied_tenant'; v_reason := 'self_supplied';
        ELSIF cfg.co2_model_code IS NOT NULL THEN v_model := cfg.co2_model_code;
        ELSIF f.o_small_house THEN v_model := 'none'; v_reason := 'small_house';
        ELSIF f.o_scope IS NOT NULL AND NOT COALESCE((SELECT sc.is_covered FROM co2_emission_scopes_immo sc WHERE sc.code = f.o_scope), true) THEN v_model := 'none'; v_reason := 'not_covered';
        ELSIF f.o_usage = 'non_residential' THEN v_model := 'non_residential_half';
        ELSE v_model := 'residential_stages'; END IF;
        SELECT * INTO mdl FROM co2_models_immo WHERE code = v_model;
        IF v_reason IS NULL AND (NOT FOUND OR (NOT COALESCE(mdl.uses_stages, false) AND mdl.fixed_tenant_pct IS NULL)) THEN v_reason := 'model_none'; END IF;

        -- Zeitraum: nur der Teil ab Beginn der Stufentabelle wird aufgeteilt
        v_elig_from := CASE WHEN v_start IS NULL THEN NULL ELSE GREATEST(s.period_from, v_start) END;
        v_edays := CASE WHEN v_elig_from IS NULL OR v_elig_from > s.period_to THEN 0 ELSE (s.period_to - v_elig_from) + 1 END;
        v_phi := v_edays::numeric / v_pdays;
        IF v_reason IS NULL AND v_edays = 0 THEN v_reason := 'before_start'; END IF;

        -- Einstufung
        IF v_reason IS NULL THEN
            IF COALESCE(mdl.uses_stages, false) THEN
                IF COALESCE(v_area, 0) <= 0 OR v_kg <= 0 OR v_c_tot <= 0 THEN
                    v_reason := 'missing_data';
                ELSE
                    v_kgm2 := round(v_kg * v_phi / v_area * v_ydays / v_edays, v_dec);
                    stg := immo_co2_stage(v_model, v_kgm2, s.period_to);
                    IF stg.id IS NULL THEN v_reason := 'stage_missing';
                    ELSE v_tbase := stg.tenant_pct; v_lbase := stg.landlord_pct; END IF;
                END IF;
            ELSE
                IF v_c_tot <= 0 THEN v_reason := 'missing_data';
                ELSE
                    IF COALESCE(v_area, 0) > 0 AND v_kg > 0 THEN v_kgm2 := round(v_kg * v_phi / v_area * v_ydays / v_edays, v_dec); END IF;
                    v_tbase := mdl.fixed_tenant_pct; v_lbase := 100 - mdl.fixed_tenant_pct;
                END IF;
            END IF;
        END IF;
        IF v_reason IS NULL THEN
            v_split := true;
            v_factor := COALESCE(f.o_exemption_factor, 1); v_exc := f.o_exemption;
            v_lpct := round(v_lbase * v_factor, 4); v_tpct := 100 - v_lpct;
        END IF;

        -- Beträge: Vermieteranteil nur vom anwendbaren Zeitanteil
        IF v_split THEN
            v_l_sep := LEAST(round(v_sep_c * v_phi * v_lpct / 100, 2), g.sep_alloc);
            v_l_emb := round(v_emb_c * v_phi * v_lpct / 100, 2);
            v_l_tot := v_l_sep + v_l_emb;
            v_n_split := v_n_split + 1;
        END IF;

        v_scope := immo_co2_scope_units(v_bset, g.direct_unit, s.period_to);

        -- 3a. eigene CO2-Kostenposition: Beträge je Kostenart verteilen
        FOR c IN SELECT x.ct, sum(x.sep_alloc) AS alloc
                   FROM jsonb_to_recordset(v_items) AS x(ct text, cfg_id integer, direct_unit integer, bkey text, is_sep boolean, sep_alloc numeric)
                  WHERE x.is_sep AND x.cfg_id IS NOT DISTINCT FROM g.cfg_id AND x.direct_unit IS NOT DISTINCT FROM g.direct_unit AND x.bkey = g.bkey
                  GROUP BY x.ct ORDER BY x.ct
        LOOP
            v_tot_ct := c.alloc;
            v_l_ct := CASE WHEN g.sep_alloc <> 0 THEN round(v_l_sep * c.alloc / g.sep_alloc, 2) ELSE 0 END;
            IF v_tot_ct = 0 THEN CONTINUE; END IF;
            -- Verteilgrundlage: Brennstoffzeilen der Heizkostenverteilung, sonst alle Heizkostenzeilen, sonst Fläche mal Nutzungstage
            v_level := 1; v_rows := NULL;
            LOOP
                IF v_level <= 2 THEN
                    SELECT jsonb_agg(jsonb_build_object('tenant_id', q.tid, 'unit_id', q.unit_id, 'contract_id', q.contract_id, 'kind', q.kind, 'll', q.ll, 'w', q.w) ORDER BY q.tid),
                           sum(q.w)
                      INTO v_rows, v_sumw
                      FROM (SELECT st.id AS tid, st.unit_id, st.contract_id, st.recipient_kind_code AS kind, rk.is_landlord_side AS ll, sum(l.amount) AS w
                              FROM settlement_lines_immo l
                              JOIN settlement_tenants_immo st ON st.id = l.settlement_tenant_id
                              JOIN recipient_kinds_immo rk ON rk.code = st.recipient_kind_code
                              JOIN cost_types_immo lct ON lct.code = l.cost_type_code
                             WHERE l.settlement_id = s.id AND l.line_kind_code IN ('cost_share', 'vacancy_share', 'owner_share') AND COALESCE(l.part_role_code, '') <> 'co2'
                               AND l.amount > 0 AND (v_scope IS NULL OR st.unit_id = ANY (v_scope))
                               AND ((v_level = 1 AND lct.heating_role_code = 'fuel')
                                    OR (v_level = 2 AND immo_p1_is_heating_cost_type(l.cost_type_code) AND COALESCE(lct.heating_role_code, '') <> 'co2_levy'))
                             GROUP BY st.id, st.unit_id, st.contract_id, st.recipient_kind_code, rk.is_landlord_side) q;
                ELSE
                    SELECT jsonb_agg(jsonb_build_object('tenant_id', q.tid, 'unit_id', q.unit_id, 'contract_id', q.contract_id, 'kind', q.kind, 'll', q.ll, 'w', q.w) ORDER BY q.tid),
                           sum(q.w)
                      INTO v_rows, v_sumw
                      FROM (SELECT st.id AS tid, st.unit_id, st.contract_id, st.recipient_kind_code AS kind, rk.is_landlord_side AS ll,
                                   (st.use_to - st.use_from + 1) * COALESCE((SELECT am.o_total FROM immo_co2_area(NULL::integer[], st.unit_id, cfg.co2_area_metric_code, s.period_to) am), 0)
                                   AS w
                              FROM settlement_tenants_immo st JOIN recipient_kinds_immo rk ON rk.code = st.recipient_kind_code
                             WHERE st.settlement_id = s.id AND (v_scope IS NULL OR st.unit_id = ANY (v_scope))) q WHERE q.w > 0;
                    IF v_rows IS NULL THEN
                        SELECT jsonb_agg(jsonb_build_object('tenant_id', q.tid, 'unit_id', q.unit_id, 'contract_id', q.contract_id, 'kind', q.kind, 'll', q.ll, 'w', q.w) ORDER BY q.tid),
                               sum(q.w)
                          INTO v_rows, v_sumw
                          FROM (SELECT st.id AS tid, st.unit_id, st.contract_id, st.recipient_kind_code AS kind, rk.is_landlord_side AS ll, (st.use_to - st.use_from + 1)::numeric AS w
                                  FROM settlement_tenants_immo st JOIN recipient_kinds_immo rk ON rk.code = st.recipient_kind_code
                                 WHERE st.settlement_id = s.id AND (v_scope IS NULL OR st.unit_id = ANY (v_scope))) q;
                    END IF;
                END IF;
                EXIT WHEN v_rows IS NOT NULL OR v_level >= 3;
                v_level := v_level + 1;
            END LOOP;
            IF v_rows IS NULL OR COALESCE(v_sumw, 0) <= 0 THEN
                PERFORM immo_p1_finding_add(s.id, 'co2', 'CO2-LANDLORD-SHARE-UNAPPLIED', 'warning',
                    'Die CO2-Kosten der Kostenart ' || c.ct || ' (' || immo_p1_fmt(v_tot_ct) || ' EUR) konnten keinem Mieter zugeordnet werden',
                    p_cost_type => c.ct, p_amount => v_tot_ct, p_legal_ref => '§ 7 Abs. 1 CO2KostAufG',
                    p_consequence => 'Es gibt keine Nutzer in der Versorgungsgruppe; die Kosten bleiben unverteilt');
                CONTINUE;
            END IF;
            IF v_level = 3 THEN
                PERFORM immo_p1_finding_add(s.id, 'co2', 'CO2-TENANT-KEY-FALLBACK', 'info',
                    'Die Heizkostenverteilung lag nicht vor; der Mieteranteil der CO2-Kosten (' || c.ct || ') wurde nach Fläche und Nutzungstagen verteilt',
                    p_cost_type => c.ct, p_amount => v_tot_ct, p_legal_ref => '§ 7 Abs. 1 CO2KostAufG; §§ 6 bis 10 HeizkostenV');
            END IF;
            v_lnk := CASE v_level WHEN 1 THEN 'nach den Brennstoffkosten der Heizkostenverteilung' WHEN 2 THEN 'nach den Heizkosten der Heizkostenverteilung' ELSE 'nach Fläche und Nutzungstagen' END;
            -- Mieteranteil und Vermieteranteil je Zeile
            SELECT jsonb_agg(jsonb_build_object('tenant_id', (e ->> 'tenant_id')::integer, 'unit_id', (e ->> 'unit_id')::integer, 'contract_id', (e ->> 'contract_id')::integer,
                       'recipient_kind', e ->> 'kind',
                       'line_kind', CASE WHEN (e ->> 'll')::boolean THEN (CASE WHEN e ->> 'kind' = 'vacancy' THEN 'vacancy_share' ELSE 'owner_share' END) ELSE 'cost_share' END,
                       'part_role', 'co2', 'key_value', (e ->> 'w')::numeric, 'key_total', v_sumw, 'basis_amount', v_tot_ct,
                       'raw_amount', (v_tot_ct - v_l_ct) * (e ->> 'w')::numeric / v_sumw,
                       'explanation', 'CO2-Kosten ' || immo_p1_fmt(v_tot_ct) || ' EUR, davon Vermieteranteil ' || immo_p1_fmt(v_l_ct) || ' EUR (' || immo_p1_fmt(v_lpct) || ' Prozent), '
                                      || 'Mieteranteil ' || immo_p1_fmt(v_tot_ct - v_l_ct) || ' EUR ' || v_lnk || ': ' || immo_p1_fmt((e ->> 'w')::numeric, 2) || ' von ' || immo_p1_fmt(v_sumw, 2),
                       'key_label', 'CO2-Kosten nach Heizkostenverteilung', 'sort', 500) ORDER BY (e ->> 'tenant_id')::integer)
              INTO v_rows FROM jsonb_array_elements(v_rows) e;
            PERFORM immo_p1_emit_lines(s.id, c.ct, v_rows, 2, v_tot_ct - v_l_ct, true);
            IF v_l_ct <> 0 THEN
                SELECT jsonb_agg(jsonb_build_object('tenant_id', (e ->> 'tenant_id')::integer, 'unit_id', (e ->> 'unit_id')::integer, 'contract_id', (e ->> 'contract_id')::integer,
                           'recipient_kind', e ->> 'recipient_kind', 'line_kind', 'co2_landlord', 'part_role', 'co2',
                           'key_value', (e ->> 'key_value')::numeric, 'key_total', v_sumw, 'basis_amount', v_tot_ct,
                           'raw_amount', v_l_ct * (e ->> 'key_value')::numeric / v_sumw,
                           'explanation', 'Vermieteranteil an den CO2-Kosten ' || immo_p1_fmt(v_lpct) || ' Prozent (Stufe ' || COALESCE(immo_p1_fmt(v_kgm2, 1) || ' kg je Quadratmeter und Jahr', 'ohne Stufe') || '), nicht umlagefähig',
                           'key_label', 'CO2-Vermieteranteil', 'sort', 510) ORDER BY (e ->> 'tenant_id')::integer)
                  INTO v_rows_l FROM jsonb_array_elements(v_rows) e;
                PERFORM immo_p1_emit_lines(s.id, c.ct, v_rows_l, 2, v_l_ct, true);
            END IF;
            v_types := v_types || c.ct;
        END LOOP;

        -- 3b. in den Brennstoffkosten enthaltene CO2-Kosten herauslösen (nur bei Aufteilung)
        v_applied := true;
        IF v_split AND v_emb_c > 0 THEN
            v_carve := round(v_emb_c * v_phi, 2);
            SELECT jsonb_agg(jsonb_build_object('id', q.id, 'a', q.amount) ORDER BY q.id) INTO v_rows
              FROM (SELECT l.id, l.amount FROM settlement_lines_immo l JOIN cost_types_immo lct ON lct.code = l.cost_type_code
                     JOIN settlement_tenants_immo st ON st.id = l.settlement_tenant_id
                     WHERE l.settlement_id = s.id AND l.line_kind_code IN ('cost_share', 'vacancy_share', 'owner_share') AND COALESCE(l.part_role_code, '') <> 'co2'
                       AND l.amount > 0 AND lct.heating_role_code = 'fuel' AND (v_scope IS NULL OR st.unit_id = ANY (v_scope))) q;
            IF v_rows IS NULL THEN
                SELECT jsonb_agg(jsonb_build_object('id', q.id, 'a', q.amount) ORDER BY q.id) INTO v_rows
                  FROM (SELECT l.id, l.amount FROM settlement_lines_immo l JOIN cost_types_immo lct ON lct.code = l.cost_type_code
                         JOIN settlement_tenants_immo st ON st.id = l.settlement_tenant_id
                         WHERE l.settlement_id = s.id AND l.line_kind_code IN ('cost_share', 'vacancy_share', 'owner_share') AND COALESCE(l.part_role_code, '') <> 'co2'
                           AND l.amount > 0 AND immo_p1_is_heating_cost_type(l.cost_type_code) AND COALESCE(lct.heating_role_code, '') <> 'co2_levy'
                           AND (v_scope IS NULL OR st.unit_id = ANY (v_scope))) q;
            END IF;
            IF v_rows IS NULL THEN
                v_applied := false;
                PERFORM immo_p1_finding_add(s.id, 'co2', 'CO2-LANDLORD-SHARE-UNAPPLIED', 'warning',
                    'Der Vermieteranteil der CO2-Kosten (' || immo_p1_fmt(v_l_emb) || ' EUR) steckt in Brennstoffkosten, die nicht verteilt sind, und konnte nicht herausgenommen werden',
                    p_amount => v_l_emb, p_legal_ref => '§ 5 und § 7 Abs. 1 CO2KostAufG',
                    p_consequence => 'Die Heizkostenverteilung liegt nicht vor; nach der Verteilung muss der Vermieteranteil aus den Brennstoffkosten genommen werden');
            ELSE
                SELECT sum((e ->> 'a')::numeric) INTO v_sumw FROM jsonb_array_elements(v_rows) e;
                v_carve := LEAST(v_carve, v_sumw);
                -- Herauslösung je Zeile proportional zum Zeilenbetrag; Rundungsrest an die größte Zeile
                WITH x AS (
                    SELECT (e ->> 'id')::bigint AS id, (e ->> 'a')::numeric AS a, round(v_carve * (e ->> 'a')::numeric / v_sumw, 2) AS r0
                      FROM jsonb_array_elements(v_rows) e
                ), y AS (
                    SELECT x.id, x.a, x.r0 + CASE WHEN row_number() OVER (ORDER BY x.a DESC, x.id) = 1 THEN v_carve - sum(x.r0) OVER () ELSE 0 END AS r FROM x
                ), z AS (
                    SELECT y.id, y.a, y.r, round(y.r * v_lpct / 100, 2) AS l0 FROM y
                ), w AS (
                    SELECT z.id, z.a, z.r, z.l0 + CASE WHEN row_number() OVER (ORDER BY z.r DESC, z.id) = 1 THEN round(v_carve * v_lpct / 100, 2) - sum(z.l0) OVER () ELSE 0 END AS l FROM z
                ), upd AS (
                    UPDATE settlement_lines_immo ln SET amount = ln.amount - w.r,
                           explanation = COALESCE(ln.explanation, '') || ' (abzüglich enthaltener CO2-Kosten ' || immo_p1_fmt(w.r) || ' EUR)'
                      FROM w WHERE ln.id = w.id RETURNING ln.id
                ), ins_t AS (
                    INSERT INTO settlement_lines_immo (settlement_id, settlement_tenant_id, cost_type_code, unit_id, contract_id, recipient_kind_code, line_kind_code, part_role_code,
                           key_value, key_total, amount, basis_amount, explanation, sort, key_label, cost_type_label)
                    SELECT s.id, ln.settlement_tenant_id, ln.cost_type_code, ln.unit_id, ln.contract_id, ln.recipient_kind_code, ln.line_kind_code, 'co2',
                           w.a, v_sumw, w.r - w.l, v_carve,
                           'In den Brennstoffkosten enthaltene CO2-Kosten ' || immo_p1_fmt(w.r) || ' EUR, davon Mieteranteil ' || immo_p1_fmt(w.r - w.l) || ' EUR (Vermieteranteil '
                               || immo_p1_fmt(v_lpct) || ' Prozent)',
                           ln.sort + 1, 'CO2-Kosten im Brennstoff', ln.cost_type_label
                      FROM w JOIN settlement_lines_immo ln ON ln.id = w.id
                    RETURNING id
                )
                INSERT INTO settlement_lines_immo (settlement_id, settlement_tenant_id, cost_type_code, unit_id, contract_id, recipient_kind_code, line_kind_code, part_role_code,
                       key_value, key_total, amount, basis_amount, explanation, sort, key_label, cost_type_label)
                SELECT s.id, ln.settlement_tenant_id, ln.cost_type_code, ln.unit_id, ln.contract_id, ln.recipient_kind_code, 'co2_landlord', 'co2',
                       w.a, v_sumw, w.l, v_carve,
                       'Vermieteranteil an den in den Brennstoffkosten enthaltenen CO2-Kosten ' || immo_p1_fmt(v_lpct) || ' Prozent, nicht umlagefähig', ln.sort + 2,
                       'CO2-Vermieteranteil', ln.cost_type_label
                  FROM w JOIN settlement_lines_immo ln ON ln.id = w.id;
                FOR t IN SELECT DISTINCT l.cost_type_code FROM settlement_lines_immo l WHERE l.settlement_id = s.id AND l.part_role_code = 'co2' AND l.cost_type_code IS NOT NULL LOOP
                    v_types := v_types || t;
                END LOOP;
            END IF;
        END IF;

        -- Pflichtangaben für das Mieterblatt (§ 7 Abs. 3 CO2KostAufG) und Hinweise
        IF v_computed THEN
            v_notes := v_notes || to_jsonb('Emissionen oder Kosten sind berechnet und nicht auf der Brennstoffrechnung ausgewiesen'::text);
        END IF;
        IF v_edays < v_pdays AND v_edays > 0 THEN
            v_notes := v_notes || to_jsonb('Nur der Teil ab ' || to_char(v_elig_from, 'DD.MM.YYYY') || ' wird nach dem Gesetz aufgeteilt'::text);
        END IF;
        v_disc := jsonb_build_object('legal_ref', '§ 7 Abs. 3 CO2KostAufG', 'period_from', s.period_from, 'period_to', s.period_to,
            'model_code', v_model, 'model_name', mdl.name, 'usage_basis', f.o_usage, 'area_m2', v_area, 'area_metric', ar.o_metric,
            'co2_kg', round(v_kg, 3), 'co2_kg_source', v_kgsrc, 'co2_cost', v_c_tot, 'co2_cost_source', v_csrc,
            'kg_per_m2_year', v_kgm2, 'stage_from_kg', stg.from_kg, 'stage_to_kg', stg.to_kg, 'tenant_pct', v_tpct, 'landlord_pct', v_lpct,
            'exemption', v_exc, 'is_split', v_split, 'not_split_reason', v_reason, 'is_computed', v_computed, 'notes', v_notes,
            'complete', v_split OR v_reason IN ('small_house', 'not_covered', 'before_start', 'self_supplied'));

        INSERT INTO settlement_co2_immo (settlement_id, group_no, heating_config_id, building_ids, direct_unit_id, model_code, usage_basis_code, area_metric_code, area_m2,
               period_days, eligible_days, year_days, co2_kg, co2_kg_source, co2_cost, co2_cost_source, co2_cost_separate, co2_cost_embedded, fuel_kwh, co2_price_per_t,
               kg_per_m2_year, stage_id, stage_from_kg, stage_to_kg, tenant_pct_base, landlord_pct_base, exemption_kind_code, exemption_factor, landlord_pct, tenant_pct,
               landlord_amount, tenant_amount, is_split, not_split_reason, is_computed, disclosure, basis)
        VALUES (s.id, v_no, g.cfg_id, v_bset, g.direct_unit, v_model, f.o_usage, ar.o_metric, v_area, v_pdays, v_edays, v_ydays, round(v_kg, 3), v_kgsrc, v_c_tot, v_csrc,
               v_sep_c, v_emb_c, g.kwh, v_price, v_kgm2, stg.id, stg.from_kg, stg.to_kg, v_tbase, v_lbase, v_exc, v_factor, CASE WHEN v_split THEN v_lpct END,
               CASE WHEN v_split THEN v_tpct END, CASE WHEN v_split AND v_applied THEN v_l_tot ELSE NULL END, CASE WHEN v_split THEN v_c_tot - v_l_tot ELSE v_c_tot END,
               v_split, v_reason, v_computed, v_disc,
               jsonb_build_object('kg_stated', g.kg_stated, 'kg_computed', g.kg_computed, 'cost_separate_stated', g.cost_sep_stated, 'cost_embedded_stated', g.cost_emb_stated,
                   'eligible_fraction', round(v_phi, 8), 'resident_pct', f.o_resid_pct, 'usage_source', f.o_usage_source, 'small_house', f.o_small_house, 'dwellings', f.o_dwellings,
                   'emission_scope', f.o_scope, 'exemption_reason', f.o_exemption_reason, 'landlord_sep', v_l_sep, 'landlord_embedded', v_l_emb, 'applied', v_applied))
        RETURNING id INTO v_group_id;

        -- Befunde
        IF v_computed THEN
            PERFORM immo_p1_finding_add(s.id, 'co2', 'CO2-DATA-COMPUTED', 'info',
                'Die CO2-Angaben sind berechnet und nicht auf der Rechnung ausgewiesen (Emissionen ' || immo_p1_fmt(v_kg, 0) || ' kg: ' || v_kgsrc || ', Kosten ' || immo_p1_fmt(v_c_tot) || ' EUR: ' || v_csrc || ')',
                p_amount => v_c_tot, p_params => jsonb_build_object('group_no', v_no, 'co2_kg_source', v_kgsrc, 'co2_cost_source', v_csrc, 'co2_price_per_t', v_price),
                p_legal_ref => '§ 5 Abs. 1 und 2 CO2KostAufG', p_consequence => 'Die Brennstoffrechnung des Lieferanten sollte die Emissionen und CO2-Kosten ausweisen; berechnete Werte sind zu prüfen');
        END IF;
        IF f.o_mixed AND f.o_usage_source = 'area' THEN
            PERFORM immo_p1_finding_add(s.id, 'co2', 'CO2-BASIS-MIXED-USE', 'warning',
                'Mischnutzung: das Gebäude wurde nach der überwiegenden Nutzung (Wohnanteil ' || immo_p1_fmt(f.o_resid_pct) || ' Prozent) als ' ||
                CASE WHEN f.o_usage = 'residential' THEN 'Wohngebäude' ELSE 'Nichtwohngebäude' END || ' eingestuft',
                p_params => jsonb_build_object('group_no', v_no, 'resident_pct', f.o_resid_pct, 'usage_basis', f.o_usage), p_legal_ref => '§ 8 Abs. 1 CO2KostAufG',
                p_consequence => 'Die Nutzungsart kann in den CO2-Angaben des Gebäudes verbindlich festgelegt werden');
        END IF;
        IF v_split AND v_exc IS NOT NULL THEN
            PERFORM immo_p1_finding_add(s.id, 'co2', 'CO2-EXEMPTION-APPLIED', 'info',
                'Der Vermieteranteil wurde nach § 9 CO2KostAufG auf ' || immo_p1_fmt(v_lpct) || ' Prozent vermindert (' || v_exc || ')',
                p_params => jsonb_build_object('group_no', v_no, 'exemption', v_exc, 'factor', v_factor, 'reason', f.o_exemption_reason), p_legal_ref => '§ 9 CO2KostAufG',
                p_consequence => 'Der Vermieter muss dem Mieter die Umstände nachweisen');
        END IF;
        IF v_split AND v_model = 'non_residential_half' THEN
            PERFORM immo_p1_finding_add(s.id, 'co2', 'CO2-NON-RESIDENTIAL-HALF', 'info',
                'Das Gebäude dient nicht überwiegend dem Wohnen; die CO2-Kosten werden je zur Hälfte aufgeteilt',
                p_params => jsonb_build_object('group_no', v_no), p_legal_ref => '§ 8 Abs. 1 CO2KostAufG');
        END IF;
        IF v_reason = 'small_house' THEN
            PERFORM immo_p1_finding_add(s.id, 'co2', 'CO2-SMALL-HOUSE', 'info',
                'Wohngebäude mit höchstens ' || COALESCE(f.o_dwellings, 0) || ' Wohnungen, eine davon vom Vermieter bewohnt: keine Aufteilung, der Mieter trägt nach dem vereinbarten Verfahren',
                p_params => jsonb_build_object('group_no', v_no, 'dwellings', f.o_dwellings), p_legal_ref => '§ 7 Abs. 2 CO2KostAufG');
        ELSIF v_reason = 'not_covered' THEN
            PERFORM immo_p1_finding_add(s.id, 'co2', 'CO2-SCOPE-NOT-COVERED', 'info',
                'Der CO2-Preis fällt im Emissionshandel des Erzeugers an (' || f.o_scope || '); keine Aufteilung nach CO2KostAufG',
                p_params => jsonb_build_object('group_no', v_no, 'scope', f.o_scope), p_legal_ref => 'BEHG; TEHG');
        ELSIF v_reason = 'before_start' THEN
            PERFORM immo_p1_finding_add(s.id, 'co2', 'CO2-BEFORE-START', 'info',
                'Der Abrechnungszeitraum liegt vor dem Beginn der Aufteilung nach CO2KostAufG; die CO2-Kosten tragen allein die Mieter',
                p_params => jsonb_build_object('group_no', v_no, 'start', v_start), p_legal_ref => '§ 12 CO2KostAufG');
        ELSIF v_reason = 'self_supplied' THEN
            PERFORM immo_p1_finding_add(s.id, 'co2', 'CO2-SELF-SUPPLIED', 'info',
                'Der Mieter versorgt sich selbst mit Wärme; der Erstattungsanspruch gegen den Vermieter wird als eigener Vorgang geführt',
                p_params => jsonb_build_object('group_no', v_no), p_legal_ref => '§ 6 Abs. 2 und § 8 Abs. 2 CO2KostAufG');
        ELSIF v_reason = 'missing_data' AND COALESCE(v_c_tot, 0) = 0 AND COALESCE(v_kg, 0) = 0 THEN
            -- Fehlende Angabe ist kein Rechtsverstoß: ohne CO2-Kosten und ohne Emissionen gibt es nichts aufzuteilen, nur ein Hinweis
            PERFORM immo_p1_finding_add(s.id, 'co2', 'CO2-DATA-MISSING', 'info',
                'Für die CO2-Einstufung liegen keine Angaben vor (Fläche ' || COALESCE(immo_p1_fmt(v_area), 'fehlt') || ' Quadratmeter); es sind keine CO2-Kosten angefallen, eine Aufteilung entfällt',
                p_params => jsonb_build_object('group_no', v_no, 'area_m2', v_area, 'co2_kg', v_kg, 'co2_cost', v_c_tot), p_legal_ref => '§ 5 CO2KostAufG');
        ELSIF v_reason IS NOT NULL THEN
            PERFORM immo_p1_finding_add(s.id, 'co2', 'CO2-NOT-SPLIT', 'warning',
                'CO2-Kosten nicht nach CO2KostAufG aufgeteilt (' || v_reason || '): ' || immo_p1_fmt(v_c_tot) || ' EUR, ' || immo_p1_fmt(v_kg, 0) || ' kg',
                p_amount => v_c_tot, p_params => jsonb_build_object('group_no', v_no, 'reason', v_reason), p_legal_ref => '§ 5 bis § 7 CO2KostAufG',
                p_consequence => 'Kürzungsrecht des Mieters um drei Prozent seines Heizkostenanteils, wenn die Aufteilung oder die Pflichtangaben fehlen');
            PERFORM immo_p1_finding_add(s.id, 'co2', 'CO2-DISCLOSURE-MISSING', 'warning',
                'Die Pflichtangaben nach § 7 Abs. 3 CO2KostAufG (Anteil des Mieters, Einstufung, Berechnungsgrundlagen) fehlen',
                p_params => jsonb_build_object('group_no', v_no, 'reason', v_reason), p_legal_ref => '§ 7 Abs. 3 CO2KostAufG');
            IF v_reason IN ('missing_data', 'stage_missing') THEN
                PERFORM immo_p1_finding_add(s.id, 'co2', CASE WHEN v_reason = 'stage_missing' THEN 'CO2-STAGE-MISSING' ELSE 'CO2-DATA-MISSING' END, 'warning',
                    CASE WHEN v_reason = 'stage_missing' THEN 'Für den spezifischen Ausstoß ' || COALESCE(immo_p1_fmt(v_kgm2, 1), '') || ' kg je Quadratmeter und Jahr gibt es keine gültige Stufe'
                         ELSE 'Für die Einstufung fehlen Angaben: Fläche ' || COALESCE(immo_p1_fmt(v_area), 'fehlt') || ' Quadratmeter, Emissionen ' || immo_p1_fmt(v_kg, 0) || ' kg, Kosten ' || immo_p1_fmt(v_c_tot) || ' EUR' END,
                    p_params => jsonb_build_object('group_no', v_no, 'area_m2', v_area, 'co2_kg', v_kg, 'co2_cost', v_c_tot), p_legal_ref => '§ 5 CO2KostAufG');
            END IF;
            IF v_scope IS NULL THEN v_cut_units := v_cut_units || ARRAY(SELECT st.unit_id FROM settlement_tenants_immo st WHERE st.settlement_id = s.id);
            ELSE v_cut_units := v_cut_units || v_scope; END IF;
        END IF;
        IF v_reason IS DISTINCT FROM 'not_covered' AND (SELECT h.heating_type_code FROM heating_configs_immo h WHERE h.id = g.cfg_id) = 'district_heat' AND f.o_scope IS NULL THEN
            PERFORM immo_p1_finding_add(s.id, 'co2', 'CO2-SCOPE-UNKNOWN', 'warning',
                'Bei Fernwärme ist nicht geklärt, ob der CO2-Preis nach BEHG oder im EU-Emissionshandel anfällt',
                p_params => jsonb_build_object('group_no', v_no), p_legal_ref => '§ 1 CO2KostAufG; BEHG',
                p_consequence => 'Abgrenzung beim Wärmelieferanten erfragen und in den CO2-Angaben des Gebäudes eintragen');
        END IF;
    END LOOP;

    -- 4. Summen der CO2-Kostenarten (Schritt 7 überspringt sie, sobald Mieter- und Vermieteranteil gesetzt sind)
    FOR t IN SELECT DISTINCT x FROM unnest(v_types) AS x LOOP
        PERFORM immo_p1_totals_update(s.id, t);
    END LOOP;
    FOR r IN SELECT c1.cost_type_code FROM settlement_cost_totals_immo c1 JOIN cost_types_immo ct ON ct.code = c1.cost_type_code
              WHERE c1.settlement_id = s.id AND ct.heating_role_code = 'co2_levy' AND c1.tenant_total IS NULL LOOP
        PERFORM immo_p1_totals_update(s.id, r.cost_type_code);
    END LOOP;

    -- 5. Kürzungsrecht des Mieters (§ 7 Abs. 4): nur als Befund und Kürzungsfelder, die Zeilen bleiben unverändert
    IF cardinality(v_cut_units) > 0 THEN
        v_cut_pct := immo_p1_legal_num('heating.cut_co2_missing_pct', s.period_to, s.owner_id);
        FOR r IN SELECT st.id, st.unit_id, st.contract_id,
                        COALESCE((SELECT sum(l.amount) FROM settlement_lines_immo l
                                   WHERE l.settlement_tenant_id = st.id AND l.line_kind_code IN ('cost_share', 'vacancy_share', 'owner_share')
                                     AND immo_p1_is_heating_cost_type(l.cost_type_code)), 0) AS base
                   FROM settlement_tenants_immo st JOIN recipient_kinds_immo rk ON rk.code = st.recipient_kind_code
                  WHERE st.settlement_id = s.id AND NOT rk.is_landlord_side AND st.contract_id IS NOT NULL AND st.unit_id = ANY (v_cut_units) LOOP
            UPDATE settlement_tenants_immo SET cut_pct = COALESCE(cut_pct, 0) + v_cut_pct, cut_amount = COALESCE(cut_amount, 0) + round(r.base * v_cut_pct / 100, 2) WHERE id = r.id;
            -- ein Kürzungsrecht über 0,00 EUR (Mieter ohne Heizkostenanteil, z. B. reine Schuppenpacht) ist kein Befund; die Kürzungsfelder bleiben gesetzt
            IF round(r.base * v_cut_pct / 100, 2) > 0 THEN
            PERFORM immo_p1_finding_add(s.id, 'co2', 'CO2-CUT-RIGHT', 'warning',
                'Der Mieter darf seinen Heizkostenanteil um ' || immo_p1_fmt(v_cut_pct) || ' Prozent (' || immo_p1_fmt(round(r.base * v_cut_pct / 100, 2)) || ' EUR) kürzen, weil die CO2-Aufteilung fehlt',
                p_unit => r.unit_id, p_contract => r.contract_id, p_tenant => r.id, p_amount => round(r.base * v_cut_pct / 100, 2),
                p_params => jsonb_build_object('cut_pct', v_cut_pct, 'base', r.base), p_legal_ref => '§ 7 Abs. 4 CO2KostAufG',
                p_consequence => 'Kürzungsrecht des Mieters; die Zeilen der Abrechnung bleiben unverändert, cut_pct und cut_amount weisen das Recht aus');
            END IF;
        END LOOP;
    END IF;

    -- 6. offene Erstattungsansprüche selbstversorgender Mieter dieser Abrechnung
    FOR r IN SELECT cl.id, cl.contract_id, cl.unit_id, cl.claim_amount, cl.status_code, cl.deadline_on
               FROM co2_reimbursement_claims_immo cl
              WHERE cl.status_code IN ('open', 'accepted') AND cl.period_from <= s.period_to AND cl.period_to >= s.period_from
                AND EXISTS (SELECT 1 FROM settlement_tenants_immo st WHERE st.settlement_id = s.id AND st.contract_id = cl.contract_id) LOOP
        PERFORM immo_p1_finding_add(s.id, 'co2', 'CO2-CLAIM-OPEN', 'warning',
            'Offener Erstattungsanspruch des Mieters wegen Selbstversorgung: ' || COALESCE(immo_p1_fmt(r.claim_amount), 'offen') || ' EUR (Stand ' || r.status_code || ')',
            p_unit => r.unit_id, p_contract => r.contract_id, p_amount => r.claim_amount,
            p_params => jsonb_build_object('claim_id', r.id, 'deadline_on', r.deadline_on), p_legal_ref => '§ 6 Abs. 2 CO2KostAufG',
            p_consequence => 'Der Vermieter kann den Betrag mit der nächsten jährlichen Abrechnung verrechnen oder muss ihn spätestens zwölf Monate nach Anzeige erstatten');
    END LOOP;

    RETURN jsonb_build_object('step', 'co2', 'implemented', true, 'groups', v_n_total, 'split', v_n_split, 'cost_types', to_jsonb(v_types));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Pflichtangaben für das Mieterblatt (§ 7 Abs. 3 CO2KostAufG)
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_co2_disclosure(p_settlement_tenant_id integer) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    st  settlement_tenants_immo%ROWTYPE;
    v_groups jsonb;
    v_tenant numeric;
    v_ll numeric;
    v_complete boolean;
BEGIN
    SELECT * INTO st FROM settlement_tenants_immo WHERE id = p_settlement_tenant_id;
    IF NOT FOUND THEN
        PERFORM immo_raise('not_found', 'Mieterzeile nicht gefunden', jsonb_build_object('settlement_tenant_id', p_settlement_tenant_id));
    END IF;
    SELECT jsonb_agg(jsonb_build_object('group_no', c.group_no, 'building_ids', c.building_ids, 'direct_unit_id', c.direct_unit_id) || c.disclosure ORDER BY c.group_no),
           COALESCE(bool_and(COALESCE((c.disclosure ->> 'complete')::boolean, false)), true)
      INTO v_groups, v_complete
      FROM settlement_co2_immo c
     WHERE c.settlement_id = st.settlement_id
       AND (c.direct_unit_id IS NULL OR c.direct_unit_id = st.unit_id)
       AND (c.building_ids IS NULL OR cardinality(c.building_ids) = 0 OR EXISTS (SELECT 1 FROM units_immo u WHERE u.id = st.unit_id AND u.building_id = ANY (c.building_ids)));
    SELECT COALESCE(sum(l.amount) FILTER (WHERE l.line_kind_code <> 'co2_landlord'), 0), COALESCE(sum(l.amount) FILTER (WHERE l.line_kind_code = 'co2_landlord'), 0)
      INTO v_tenant, v_ll FROM settlement_lines_immo l WHERE l.settlement_tenant_id = st.id AND l.part_role_code = 'co2';
    RETURN jsonb_build_object('settlement_tenant_id', st.id, 'settlement_id', st.settlement_id, 'unit_id', st.unit_id, 'contract_id', st.contract_id,
        'tenant_co2_amount', v_tenant, 'landlord_co2_amount', v_ll, 'groups', COALESCE(v_groups, '[]'::jsonb),
        'has_co2', v_groups IS NOT NULL, 'complete', COALESCE(v_complete, true) AND v_groups IS NOT NULL,
        'cut_pct', st.cut_pct, 'cut_amount', st.cut_amount);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Erstattungsanspruch des selbstversorgenden Mieters (§ 6 Abs. 2 und § 8 Abs. 2 CO2KostAufG)
-- ---------------------------------------------------------------------------------------------------------------------

-- Berechnet den Anspruch aus der Rechnung des Lieferanten (ohne zu speichern)
CREATE OR REPLACE FUNCTION immo_co2_claim_calculate(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_contract integer := immo_pj_int(p, 'contract_id');
    v_unit     integer := immo_pj_int(p, 'unit_id');
    v_from     date := immo_pj_date(p, 'period_from');
    v_to       date := immo_pj_date(p, 'period_to');
    v_issued   date := immo_pj_date(p, 'invoice_issued_on');
    v_claimed  date := immo_pj_date(p, 'claimed_on');
    v_medium   text := immo_pj_text(p, 'fuel_medium_code');
    v_kwh      numeric := immo_co2_num(p, 'fuel_kwh');
    v_kg       numeric := immo_co2_num(p, 'co2_kg');
    v_cost     numeric := immo_co2_num(p, 'co2_cost');
    v_area     numeric := immo_co2_num(p, 'area_m2');
    v_own      boolean := immo_pj_bool(p, 'has_own_devices', false);
    v_comm     boolean := immo_pj_bool(p, 'commercial_use', false);
    v_comm_m   boolean := immo_pj_bool(p, 'commercial_use_measured', false);
    v_usage_in text := immo_pj_text(p, 'usage_basis_code');
    v_bld      integer;
    ar         record;
    f          record;
    mdl        co2_models_immo%ROWTYPE;
    stg        co2_stages_immo%ROWTYPE;
    v_model    text; v_kgsrc text; v_csrc text; v_usage text;
    v_start    date; v_elig date; v_pdays integer; v_edays integer; v_ydays integer; v_phi numeric; v_dec integer;
    v_kgm2     numeric; v_lbase numeric; v_factor numeric; v_lpct numeric; v_claim numeric; v_cut numeric := 0;
    v_deadline date; v_in_time boolean; v_price numeric; v_fac numeric; v_reason text; v_region text; v_ref date;
BEGIN
    IF v_contract IS NULL THEN PERFORM immo_raise('param', 'Der Mietvertrag fehlt', jsonb_build_object('field', 'contract_id')); END IF;
    IF v_from IS NULL OR v_to IS NULL OR v_issued IS NULL THEN
        PERFORM immo_raise('param', 'Lieferzeitraum und Datum der Lieferantenabrechnung sind nötig', jsonb_build_object('fields', jsonb_build_array('period_from', 'period_to', 'invoice_issued_on')));
    END IF;
    IF v_to < v_from THEN PERFORM immo_raise('param', 'Das Ende des Lieferzeitraums liegt vor dem Beginn', jsonb_build_object('field', 'period_to')); END IF;
    IF NOT EXISTS (SELECT 1 FROM contracts_immo c WHERE c.id = v_contract) THEN
        PERFORM immo_raise('not_found', 'Mietvertrag nicht gefunden', jsonb_build_object('contract_id', v_contract));
    END IF;
    IF v_unit IS NULL THEN
        SELECT co.unit_id INTO v_unit FROM contract_objects_immo co WHERE co.contract_id = v_contract ORDER BY (co.object_role_code = 'main') DESC, co.valid_from, co.id LIMIT 1;
    END IF;
    IF v_unit IS NULL THEN PERFORM immo_raise('param', 'Die Einheit des Mieters fehlt', jsonb_build_object('field', 'unit_id')); END IF;
    SELECT u.building_id INTO v_bld FROM units_immo u WHERE u.id = v_unit;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Einheit nicht gefunden', jsonb_build_object('unit_id', v_unit)); END IF;
    v_dec := immo_p1_legal_num('co2.stage_decimals', v_to)::integer;
    v_ref := v_to;

    -- Fläche der Einheit und Einstufung des Gebäudes
    SELECT * INTO ar FROM immo_co2_area(ARRAY[v_bld], v_unit, 'living_area', v_ref);
    IF v_area IS NULL THEN v_area := NULLIF(ar.o_total, 0); END IF;
    SELECT * INTO f FROM immo_co2_facts(ARRAY[v_bld], NULL::integer, (SELECT o_share_total FROM immo_co2_area(ARRAY[v_bld], NULL::integer, 'living_area', v_ref)),
                                        (SELECT o_share_resid FROM immo_co2_area(ARRAY[v_bld], NULL::integer, 'living_area', v_ref)), v_ref);
    v_usage := COALESCE(v_usage_in, f.o_usage);
    v_model := CASE WHEN v_usage = 'non_residential' THEN 'non_residential_half' ELSE 'residential_stages' END;
    SELECT * INTO mdl FROM co2_models_immo WHERE code = v_model;

    -- Emissionen und Kosten: ausgewiesen vor berechnet
    v_kgsrc := 'stated'; v_csrc := 'stated';
    IF v_kg IS NULL OR v_kg <= 0 THEN
        v_kgsrc := 'computed';
        IF v_kwh IS NULL THEN v_kwh := immo_co2_kwh(v_medium, immo_co2_num(p, 'fuel_quantity'), immo_pj_text(p, 'fuel_unit_code'), v_to); END IF;
        v_fac := immo_co2_factor(v_medium, v_to);
        IF v_kwh IS NOT NULL AND v_fac IS NOT NULL THEN v_kg := v_kwh * v_fac; ELSE v_kg := NULL; v_kgsrc := 'missing'; END IF;
    END IF;
    IF v_cost IS NULL OR v_cost <= 0 THEN
        v_price := immo_co2_price(v_to);
        IF v_kg IS NOT NULL AND v_price IS NOT NULL THEN v_cost := round(v_kg / 1000 * v_price, 2); v_csrc := 'computed'; ELSE v_cost := NULL; v_csrc := 'missing'; END IF;
    END IF;

    v_start := (SELECT min(st.valid_from) FROM co2_stages_immo st);
    v_pdays := (v_to - v_from) + 1;
    v_ydays := ((v_from + interval '1 year')::date - v_from);
    v_elig := CASE WHEN v_start IS NULL THEN NULL ELSE GREATEST(v_from, v_start) END;
    v_edays := CASE WHEN v_elig IS NULL OR v_elig > v_to THEN 0 ELSE (v_to - v_elig) + 1 END;
    v_phi := v_edays::numeric / v_pdays;

    IF v_edays = 0 THEN v_reason := 'before_start';
    ELSIF v_cost IS NULL THEN v_reason := 'missing_data';
    ELSIF COALESCE(mdl.uses_stages, false) THEN
        IF COALESCE(v_area, 0) <= 0 OR v_kg IS NULL OR v_kg <= 0 THEN v_reason := 'missing_data';
        ELSE
            v_kgm2 := round(v_kg * v_phi / v_area * v_ydays / v_edays, v_dec);
            stg := immo_co2_stage(v_model, v_kgm2, v_to);
            IF stg.id IS NULL THEN v_reason := 'stage_missing'; ELSE v_lbase := stg.landlord_pct; END IF;
        END IF;
    ELSE
        v_lbase := 100 - mdl.fixed_tenant_pct;
        IF COALESCE(v_area, 0) > 0 AND v_kg > 0 THEN v_kgm2 := round(v_kg * v_phi / v_area * v_ydays / v_edays, v_dec); END IF;
    END IF;
    IF v_reason IS NOT NULL THEN
        RETURN jsonb_build_object('claim_amount', NULL, 'not_computable_reason', v_reason, 'co2_kg', v_kg, 'co2_cost', v_cost, 'area_m2', v_area,
            'usage_basis', v_usage, 'model_code', v_model, 'eligible_days', v_edays, 'deadline_on', immo_deadline_compute(v_issued, 'co2kostaufg_6_2_claim', NULLIF(immo_setting('default_region_code'), '')));
    END IF;
    v_factor := COALESCE(f.o_exemption_factor, 1);
    v_lpct := round(v_lbase * v_factor, 4);
    v_claim := round(v_cost * v_phi * v_lpct / 100, 2);
    IF v_own THEN
        v_cut := immo_p1_legal_num('co2.own_devices_cut_pct', v_to);
        v_claim := round(v_claim * (1 - v_cut / 100), 2);
    END IF;
    IF v_comm AND NOT v_comm_m THEN
        v_claim := 0; v_reason := 'commercial_use_not_measured';
    END IF;
    v_region := NULLIF(immo_setting('default_region_code'), '');
    v_deadline := immo_deadline_compute(v_issued, 'co2kostaufg_6_2_claim', v_region);
    v_in_time := COALESCE(v_claimed, CURRENT_DATE) <= v_deadline;
    RETURN jsonb_build_object('claim_amount', v_claim, 'not_computable_reason', NULL, 'reduced_reason', v_reason, 'contract_id', v_contract, 'unit_id', v_unit, 'building_id', v_bld,
        'co2_kg', round(v_kg, 3), 'co2_kg_source', v_kgsrc, 'co2_cost', v_cost, 'co2_cost_source', v_csrc, 'area_m2', v_area, 'usage_basis', v_usage, 'model_code', v_model,
        'kg_per_m2_year', v_kgm2, 'stage_id', stg.id, 'stage_from_kg', stg.from_kg, 'stage_to_kg', stg.to_kg, 'landlord_pct_base', v_lbase, 'exemption_kind_code', f.o_exemption,
        'exemption_factor', v_factor, 'landlord_pct', v_lpct, 'own_devices_cut_pct', v_cut, 'eligible_days', v_edays, 'period_days', v_pdays, 'year_days', v_ydays,
        'deadline_on', v_deadline, 'is_in_time', v_in_time, 'is_computed', v_kgsrc = 'computed' OR v_csrc = 'computed');
END
$$;

-- Legt den Anspruch an oder ändert ihn; berechnet Einstufung und Frist neu. Verrechnete oder bezahlte Ansprüche sind nicht änderbar.
CREATE OR REPLACE FUNCTION immo_co2_claim_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id    integer := immo_pj_int(p, 'id');
    cl      co2_reimbursement_claims_immo%ROWTYPE;
    v_calc  jsonb;
    v_status text;
    v_dl    bigint;
    v_unit  integer;
    v_party integer := immo_pj_int(p, 'party_id');
BEGIN
    IF v_id IS NOT NULL THEN
        SELECT * INTO cl FROM co2_reimbursement_claims_immo WHERE id = v_id FOR UPDATE;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Erstattungsanspruch nicht gefunden', jsonb_build_object('id', v_id)); END IF;
        IF cl.status_code IN ('offset', 'paid') THEN
            PERFORM immo_raise('locked', 'Ein verrechneter oder bezahlter Anspruch ist nicht änderbar', jsonb_build_object('id', v_id, 'status', cl.status_code));
        END IF;
        p := jsonb_build_object('contract_id', cl.contract_id, 'unit_id', cl.unit_id, 'period_from', cl.period_from, 'period_to', cl.period_to, 'invoice_issued_on', cl.invoice_issued_on,
                'claimed_on', cl.claimed_on, 'fuel_medium_code', cl.fuel_medium_code, 'fuel_kwh', cl.fuel_kwh, 'co2_kg', cl.co2_kg, 'co2_cost', cl.co2_cost, 'area_m2', cl.area_m2,
                'has_own_devices', cl.has_own_devices, 'commercial_use', cl.commercial_use, 'commercial_use_measured', cl.commercial_use_measured) || p;
    END IF;
    v_calc := immo_co2_claim_calculate(p);
    IF v_calc ->> 'not_computable_reason' IS NOT NULL THEN
        PERFORM immo_raise('co2_data_missing', 'Der Anspruch ist nicht berechenbar: ' || (v_calc ->> 'not_computable_reason'), v_calc);
    END IF;
    v_unit := (v_calc ->> 'unit_id')::integer;
    v_status := CASE WHEN NOT (v_calc ->> 'is_in_time')::boolean THEN 'expired' ELSE COALESCE(cl.status_code, 'open') END;
    IF v_status = 'expired' AND cl.status_code IN ('accepted') THEN v_status := cl.status_code; END IF;
    IF v_id IS NULL THEN
        INSERT INTO co2_reimbursement_claims_immo (contract_id, unit_id, party_id, settlement_id, supplier_name, invoice_no, period_from, period_to, invoice_issued_on, claimed_on,
               fuel_medium_code, fuel_kwh, co2_kg, co2_kg_source, co2_cost, co2_cost_source, area_m2, usage_basis_code, model_code, kg_per_m2_year, stage_id, landlord_pct_base,
               exemption_kind_code, exemption_factor, landlord_pct, has_own_devices, own_devices_cut_pct, commercial_use, commercial_use_measured, claim_amount, deadline_on,
               is_in_time, status_code, basis, note)
        VALUES ((v_calc ->> 'contract_id')::integer, v_unit, v_party, immo_pj_int(p, 'settlement_id'), immo_pj_text(p, 'supplier_name'), immo_pj_text(p, 'invoice_no'),
               immo_pj_date(p, 'period_from'), immo_pj_date(p, 'period_to'), immo_pj_date(p, 'invoice_issued_on'), immo_pj_date(p, 'claimed_on'),
               immo_pj_text(p, 'fuel_medium_code'), immo_co2_num(p, 'fuel_kwh'), (v_calc ->> 'co2_kg')::numeric, v_calc ->> 'co2_kg_source', (v_calc ->> 'co2_cost')::numeric,
               v_calc ->> 'co2_cost_source', (v_calc ->> 'area_m2')::numeric, v_calc ->> 'usage_basis', v_calc ->> 'model_code', (v_calc ->> 'kg_per_m2_year')::numeric,
               (v_calc ->> 'stage_id')::integer, (v_calc ->> 'landlord_pct_base')::numeric, v_calc ->> 'exemption_kind_code', (v_calc ->> 'exemption_factor')::numeric,
               (v_calc ->> 'landlord_pct')::numeric, immo_pj_bool(p, 'has_own_devices', false), (v_calc ->> 'own_devices_cut_pct')::numeric,
               immo_pj_bool(p, 'commercial_use', false), immo_pj_bool(p, 'commercial_use_measured', false), (v_calc ->> 'claim_amount')::numeric,
               (v_calc ->> 'deadline_on')::date, (v_calc ->> 'is_in_time')::boolean, v_status, v_calc, immo_pj_text(p, 'note'))
        RETURNING id INTO v_id;
        IF v_status = 'open' AND (v_calc ->> 'deadline_on')::date >= CURRENT_DATE THEN
            BEGIN
                v_dl := immo_deadline_create(jsonb_build_object('entity_type', 'contract', 'entity_id', (v_calc ->> 'contract_id')::bigint, 'deadline_type_code', 'claim_limitation_end',
                        'title', 'CO2-Erstattung bei Selbstversorgung: Frist zur Geltendmachung', 'due_on', v_calc ->> 'deadline_on',
                        'legal_basis', '§ 6 Abs. 2 CO2KostAufG', 'is_legal_deadline', true, 'source_code', 'calculation'));
                UPDATE co2_reimbursement_claims_immo SET deadline_id = v_dl WHERE id = v_id;
            EXCEPTION WHEN OTHERS THEN
                v_dl := NULL;
            END;
        END IF;
    ELSE
        UPDATE co2_reimbursement_claims_immo SET party_id = COALESCE(v_party, party_id), settlement_id = COALESCE(immo_pj_int(p, 'settlement_id'), settlement_id),
               supplier_name = COALESCE(immo_pj_text(p, 'supplier_name'), supplier_name), invoice_no = COALESCE(immo_pj_text(p, 'invoice_no'), invoice_no),
               period_from = immo_pj_date(p, 'period_from'), period_to = immo_pj_date(p, 'period_to'), invoice_issued_on = immo_pj_date(p, 'invoice_issued_on'),
               claimed_on = immo_pj_date(p, 'claimed_on'), fuel_medium_code = immo_pj_text(p, 'fuel_medium_code'), fuel_kwh = immo_co2_num(p, 'fuel_kwh'),
               co2_kg = (v_calc ->> 'co2_kg')::numeric, co2_kg_source = v_calc ->> 'co2_kg_source', co2_cost = (v_calc ->> 'co2_cost')::numeric,
               co2_cost_source = v_calc ->> 'co2_cost_source', area_m2 = (v_calc ->> 'area_m2')::numeric, usage_basis_code = v_calc ->> 'usage_basis',
               model_code = v_calc ->> 'model_code', kg_per_m2_year = (v_calc ->> 'kg_per_m2_year')::numeric, stage_id = (v_calc ->> 'stage_id')::integer,
               landlord_pct_base = (v_calc ->> 'landlord_pct_base')::numeric, exemption_kind_code = v_calc ->> 'exemption_kind_code',
               exemption_factor = (v_calc ->> 'exemption_factor')::numeric, landlord_pct = (v_calc ->> 'landlord_pct')::numeric,
               has_own_devices = immo_pj_bool(p, 'has_own_devices', false), own_devices_cut_pct = (v_calc ->> 'own_devices_cut_pct')::numeric,
               commercial_use = immo_pj_bool(p, 'commercial_use', false), commercial_use_measured = immo_pj_bool(p, 'commercial_use_measured', false),
               claim_amount = (v_calc ->> 'claim_amount')::numeric, deadline_on = (v_calc ->> 'deadline_on')::date, is_in_time = (v_calc ->> 'is_in_time')::boolean,
               status_code = v_status, basis = v_calc, note = COALESCE(immo_pj_text(p, 'note'), note), updated_at = now()
         WHERE id = v_id;
    END IF;
    RETURN immo_ok(jsonb_build_object('claim', (SELECT to_jsonb(x) FROM co2_reimbursement_claims_immo x WHERE x.id = v_id), 'calculation', v_calc));
END
$$;

-- Entscheidung über den Anspruch: open nach accepted oder rejected; accepted nach offset (mit Abrechnung verrechnet) oder paid
CREATE OR REPLACE FUNCTION immo_co2_claim_decide(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id   integer := immo_pj_int(p, 'id');
    v_dec  text := immo_pj_text(p, 'decision');
    cl     co2_reimbursement_claims_immo%ROWTYPE;
    v_on   date := COALESCE(immo_pj_date(p, 'decided_on'), CURRENT_DATE);
    v_set  integer := immo_pj_int(p, 'settlement_id');
BEGIN
    IF v_id IS NULL OR v_dec IS NULL THEN PERFORM immo_raise('param', 'Anspruch (id) und Entscheidung (decision) sind nötig', jsonb_build_object('fields', jsonb_build_array('id', 'decision'))); END IF;
    IF v_dec NOT IN ('accepted', 'rejected', 'offset', 'paid') THEN
        PERFORM immo_raise('param', 'Unbekannte Entscheidung', jsonb_build_object('field', 'decision', 'allowed', jsonb_build_array('accepted', 'rejected', 'offset', 'paid')));
    END IF;
    SELECT * INTO cl FROM co2_reimbursement_claims_immo WHERE id = v_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Erstattungsanspruch nicht gefunden', jsonb_build_object('id', v_id)); END IF;
    IF (cl.status_code = 'open' AND v_dec IN ('accepted', 'rejected')) OR (cl.status_code = 'accepted' AND v_dec IN ('offset', 'paid')) THEN
        NULL;
    ELSE
        PERFORM immo_raise('invalid_state', 'Diese Entscheidung ist jetzt nicht mehr möglich', jsonb_build_object('status', cl.status_code, 'decision', v_dec));
    END IF;
    IF v_dec = 'offset' AND v_set IS NULL THEN PERFORM immo_raise('param', 'Für die Verrechnung ist die Abrechnung (settlement_id) nötig', jsonb_build_object('field', 'settlement_id')); END IF;
    UPDATE co2_reimbursement_claims_immo SET status_code = v_dec, decided_on = v_on,
           settled_on = CASE WHEN v_dec IN ('offset', 'paid') THEN v_on ELSE settled_on END,
           settled_in_settlement_id = CASE WHEN v_dec = 'offset' THEN v_set ELSE settled_in_settlement_id END, updated_at = now()
     WHERE id = v_id;
    IF v_dec IN ('rejected', 'offset', 'paid') AND cl.deadline_id IS NOT NULL THEN
        BEGIN PERFORM immo_deadline_done(cl.deadline_id, 'CO2-Erstattungsanspruch entschieden: ' || v_dec); EXCEPTION WHEN OTHERS THEN NULL; END;
    END IF;
    RETURN immo_ok(jsonb_build_object('claim', (SELECT to_jsonb(x) FROM co2_reimbursement_claims_immo x WHERE x.id = v_id)));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- API-Hüllen (Rechteprüfung zuerst, Eingaben nur über immo_pj_*)
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_co2_claim_calculate(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_c integer := immo_pj_int(p, 'contract_id');
BEGIN
    IF v_c IS NULL THEN PERFORM immo_raise('param', 'Der Mietvertrag fehlt', jsonb_build_object('field', 'contract_id')); END IF;
    PERFORM immo_api_check_entity('contract.read', 'contract', v_c);
    RETURN immo_ok(jsonb_build_object('calculation', immo_co2_claim_calculate(p)));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_co2_claim_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_c integer := immo_pj_int(p, 'contract_id'); v_id integer := immo_pj_int(p, 'id');
BEGIN
    IF v_id IS NOT NULL THEN
        v_c := (SELECT x.contract_id FROM co2_reimbursement_claims_immo x WHERE x.id = v_id);
    END IF;
    IF v_c IS NULL THEN PERFORM immo_raise('param', 'Der Mietvertrag fehlt', jsonb_build_object('field', 'contract_id')); END IF;
    PERFORM immo_api_check_entity('contract.write', 'contract', v_c);
    RETURN immo_co2_claim_save(p);
END
$$;

CREATE OR REPLACE FUNCTION immo_api_co2_claim_decide(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_id integer := immo_pj_int(p, 'id'); v_c integer;
BEGIN
    IF v_id IS NULL THEN PERFORM immo_raise('param', 'Der Anspruch fehlt', jsonb_build_object('field', 'id')); END IF;
    v_c := (SELECT x.contract_id FROM co2_reimbursement_claims_immo x WHERE x.id = v_id);
    IF v_c IS NULL THEN PERFORM immo_raise('not_found', 'Erstattungsanspruch nicht gefunden', jsonb_build_object('id', v_id)); END IF;
    PERFORM immo_api_check_entity('contract.write', 'contract', v_c);
    RETURN immo_co2_claim_decide(p);
END
$$;

CREATE OR REPLACE FUNCTION immo_api_co2_disclosure(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_t integer := immo_pj_int(p, 'settlement_tenant_id'); v_s integer;
BEGIN
    IF v_t IS NULL THEN PERFORM immo_raise('param', 'Die Mieterzeile fehlt', jsonb_build_object('field', 'settlement_tenant_id')); END IF;
    v_s := (SELECT x.settlement_id FROM settlement_tenants_immo x WHERE x.id = v_t);
    IF v_s IS NULL THEN PERFORM immo_raise('not_found', 'Mieterzeile nicht gefunden', jsonb_build_object('settlement_tenant_id', v_t)); END IF;
    PERFORM immo_api_check_entity('settlement.read', 'settlement', v_s);
    RETURN immo_ok(jsonb_build_object('disclosure', immo_co2_disclosure(v_t)));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Prüfregeln (Befunde des Rechenwegs)
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_rule_co2_disclosure_missing(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'CO2-DISCLOSURE-MISSING'); END
$$;

CREATE OR REPLACE FUNCTION immo_rule_co2_basis_mixed_use(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'CO2-BASIS-MIXED-USE'); END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Kommentare
-- ---------------------------------------------------------------------------------------------------------------------
COMMENT ON FUNCTION immo_co2_num(jsonb, text) IS 'Liest eine Zahl aus der API-Nutzlast der CO2-Funktionen; falscher Typ ergibt IMMO_PARAM';
COMMENT ON FUNCTION immo_co2_stage(text, numeric, date) IS 'CO2-Stufe der Stufentabelle für einen spezifischen Ausstoß (von einschließlich, bis ausschließlich), gültig am Stichtag';
COMMENT ON FUNCTION immo_co2_factor(text, date) IS 'Emissionsfaktor eines Brennstoffs in kg CO2 je kWh am Stichtag aus co2_emission_factors_immo';
COMMENT ON FUNCTION immo_co2_price(date) IS 'CO2-Preis je Tonne am Stichtag aus co2_prices_immo';
COMMENT ON FUNCTION immo_co2_kwh(text, numeric, text, date) IS 'Brennstoffmenge in kWh aus Menge und Einheit über den Heizwert (fuel_heating_values_immo)';
COMMENT ON FUNCTION immo_co2_config(integer, integer[], date, date) IS 'Heizungskonfiguration einer Versorgungsgruppe im Zeitraum (Haus vor Abrechnungskreis vor Grundstück)';
COMMENT ON FUNCTION immo_co2_area(integer[], integer, text, date) IS 'Bezugsfläche für die CO2-Einstufung: Summe der Flächenkennzahl über die Einheiten der Gebäude oder einer Einheit, mit dem Teil in Wohneinheiten';
COMMENT ON FUNCTION immo_co2_facts(integer[], integer, numeric, numeric, date) IS 'Gebäudeangaben der CO2-Einstufung: Nutzungsart nach überwiegender Nutzung, Ausnahme nach § 9, Abgrenzung des CO2-Preises, Kleinhausregel nach § 7 Abs. 2';
COMMENT ON FUNCTION immo_co2_scope_units(integer[], integer, date) IS 'Einheiten einer Versorgungsgruppe der CO2-Aufteilung (NULL = keine Einschränkung)';
COMMENT ON FUNCTION immo_p1_step_co2(integer) IS 'Abrechnungsschritt 6: CO2-Kostenaufteilung nach CO2KostAufG (Einstufung, Vermieteranteil, Mieteranteil als Zeilen, Pflichtangaben in settlement_co2_immo, Befunde)';
COMMENT ON FUNCTION immo_co2_disclosure(integer) IS 'Pflichtangaben der CO2-Aufteilung für das Mieterblatt einer Mieterzeile (§ 7 Abs. 3 CO2KostAufG): Einstufung, Berechnungsgrundlagen, Anteile';
COMMENT ON FUNCTION immo_co2_claim_calculate(jsonb) IS 'Berechnet den Erstattungsanspruch eines selbstversorgenden Mieters (§ 6 Abs. 2 CO2KostAufG) mit Einstufung, Vermieteranteil und Frist, ohne zu speichern';
COMMENT ON FUNCTION immo_co2_claim_save(jsonb) IS 'Legt einen CO2-Erstattungsanspruch an oder ändert ihn, berechnet Einstufung und Frist und legt die Frist im Fristenwesen an';
COMMENT ON FUNCTION immo_co2_claim_decide(jsonb) IS 'Setzt den Stand eines CO2-Erstattungsanspruchs (angenommen, abgelehnt, verrechnet, bezahlt)';
COMMENT ON FUNCTION immo_api_co2_claim_calculate(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Berechnet einen CO2-Erstattungsanspruch ohne zu speichern; prüft zuerst das Recht contract.read';
COMMENT ON FUNCTION immo_api_co2_claim_save(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Speichert einen CO2-Erstattungsanspruch; prüft zuerst das Recht contract.write';
COMMENT ON FUNCTION immo_api_co2_claim_decide(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Entscheidet über einen CO2-Erstattungsanspruch; prüft zuerst das Recht contract.write';
COMMENT ON FUNCTION immo_api_co2_disclosure(jsonb) IS 'API-Aktion (jsonb nach jsonb, über immo_api): Liefert die Pflichtangaben der CO2-Aufteilung einer Mieterzeile; prüft zuerst das Recht settlement.read';
COMMENT ON FUNCTION immo_rule_co2_disclosure_missing(bigint, jsonb) IS 'Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode CO2-DISCLOSURE-MISSING';
COMMENT ON FUNCTION immo_rule_co2_basis_mixed_use(bigint, jsonb) IS 'Prüfregel: liefert die Befunde des Rechenwegs zum Regelcode CO2-BASIS-MIXED-USE';
