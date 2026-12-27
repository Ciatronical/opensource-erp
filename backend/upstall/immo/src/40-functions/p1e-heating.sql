-- ============================================================================
-- Paket 1 Schritt E (Kürzel s5): Heiz- und Warmwasserkosten nach HeizkostenV (Schritt 5 der Abrechnung).
-- Ersetzt den Platzhalter immo_p1_step_heating des Abrechnungsgerüsts (p1b-settlement-core.sql) per CREATE OR REPLACE.
--
-- Ablauf: Heizungskonfiguration (heating_configs_immo) und Kostenübertrag (cost_transfers_immo) bestimmen, wie die Kosten des Betriebs der zentralen Anlage
-- getrennt (§ 9: gemessene Wärmemenge, Formel nach Volumen, Flächenformel, fester Satz, Faktor je m3) und nach § 7 und § 8 verteilt werden
-- (Verbrauchsanteil und Grundanteil, Nutzergruppen nach § 5 Abs. 7, Nutzerwechsel nach § 9b, Schätzung nach § 9a, Ausnahmen nach § 11, Kürzung nach § 12).
-- Alle Rechtswerte stammen aus immo_legal_param (immo_p1_legal_num wirft IMMO_LEGAL_PARAM_MISSING); keine Zahl der Verordnung steht im Funktionstext.
--
-- Ergebnisablage (Andock-Vertrag des Gerüsts): Zeilen in settlement_lines_immo je Mieterzeile, Ergebniskostenart (Heizung, Warmwasser) und Teil
-- (heating_base, heating_consumption, hot_water_base, hot_water_consumption); Kostensummen der Quellkostenarten und der Ergebniskostenarten
-- mit tenant_total und landlord_total; Kürzung (cut_pct, cut_amount) auf settlement_tenants_immo. Der Rechenweg steht je Zeile in explanation
-- und je Ergebniskostenart als JSON-Objekt (item_type heating_calc) in source_items.
--
-- Konfigurationsschlüssel in heating_configs_immo.extra (alles optional): base_metric (Kennzahl des Grundanteils), energy_basis (gross oder net),
-- vacancy_mode (spread_to_tenants: Leerstand bleibt aus dem Flächenschlüssel, sonst trägt ihn der Vermieter), fuel_variant, hw_area_metric, estimate_method (prior_year oder average_units), replica_heating (area oder consumption), apply_cut_in_statement (true:
-- Kürzung als negative Zeile), user_groups (Liste {code, name, unit_ids, building_id, usage_class, meter_point_id}), consumption_info_provided (false).
-- ============================================================================

-- Heizungskonfiguration des Abrechnungskreises am Ende des Zeitraums (id NULL: keine)
CREATE OR REPLACE FUNCTION immo_p1_heat_cfg(p_sid integer) RETURNS heating_configs_immo LANGUAGE plpgsql STABLE AS $$
DECLARE s settlements_immo%ROWTYPE; v_cfg heating_configs_immo%ROWTYPE;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_sid;
    SELECT h.* INTO v_cfg FROM heating_configs_immo h
     WHERE h.valid_from <= s.period_to AND (h.valid_to IS NULL OR h.valid_to >= s.period_from)
       AND (h.billing_group_id = s.billing_group_id
            OR h.building_id IN (SELECT x.building_id FROM immo_p1_group_buildings(s.billing_group_id, s.period_from, s.period_to) x)
            OR h.plot_id IN (SELECT x.plot_id FROM immo_p1_group_plots(s.billing_group_id, s.period_from, s.period_to) x))
     ORDER BY (h.billing_group_id IS NOT NULL) DESC, h.valid_from DESC, h.id DESC LIMIT 1;
    RETURN v_cfg;
END
$$;

-- Ausnahmetatbestand nach § 11 (Katalog heating_exemptions_immo, Rechtsgrundlage beginnt mit § 11): Verteilung nach Fläche ohne Kürzungsrecht
CREATE OR REPLACE FUNCTION immo_p1_heat_exempt11(p_code text) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT COALESCE((SELECT e.legal_ref LIKE '§ 11%' FROM heating_exemptions_immo e WHERE e.code = p_code), false)
$$;

-- Gesamtwert einer Messstelle im Abrechnungszeitraum (Zeile aus Schritt 3, sonst direkt berechnet); o_kwh bevorzugt die Energiemenge
CREATE OR REPLACE FUNCTION immo_p1_heat_point_total(p_sid integer, p_point integer, OUT o_qty numeric, OUT o_kwh numeric, OUT o_unit text, OUT o_est boolean, OUT o_found boolean)
LANGUAGE plpgsql STABLE AS $$
DECLARE s settlements_immo%ROWTYPE; m record; c jsonb;
BEGIN
    o_found := false;
    IF p_point IS NULL THEN RETURN; END IF;
    SELECT * INTO s FROM settlements_immo WHERE id = p_sid;
    SELECT mv.quantity AS q, mv.quantity_kwh AS k, mv.unit_code AS u, mv.is_estimated AS e INTO m
      FROM settlement_meter_values_immo mv WHERE mv.settlement_id = p_sid AND mv.meter_point_id = p_point AND mv.segment_id IS NULL;
    IF FOUND THEN
        o_qty := m.q; o_kwh := m.k; o_unit := m.u; o_est := COALESCE(m.e, false); o_found := true;
    ELSE
        c := immo_point_consumption(p_point, s.period_from, s.period_to, jsonb_build_object('profile', COALESCE(s.calc_profile_code, 'legal')));
        o_qty := (c ->> 'quantity')::numeric; o_kwh := (c ->> 'quantity_kwh')::numeric; o_unit := c ->> 'unit';
        o_est := COALESCE((c ->> 'is_estimated')::boolean, false); o_found := true;
    END IF;
    IF o_kwh IS NULL AND o_unit = 'kwh' THEN o_kwh := o_qty; END IF;
END
$$;

-- Brennstoffenergie des Zeitraums für die Trennung nach § 9: Reihenfolge Lagerverbrauch mal Heizwert, Angabe kWh auf den Belegen, Energiemenge der
-- zugeordneten Brennstoffzähler, Menge mal Heizwert aus fuel_heating_values_immo (Heizwert Hi, Erdgas Ersatzwert aus dem Rechtsparameter).
-- o_basis: gross (Brennwertbezug) oder net (Heizwert); o_price: mittlerer Preis je Mengeneinheit des Brennstoffs
CREATE OR REPLACE FUNCTION immo_p1_heat_fuel_energy(p_sid integer, p_cfg heating_configs_immo, p_pool_types text[], OUT o_kwh numeric, OUT o_basis text, OUT o_source text,
        OUT o_qty numeric, OUT o_unit text, OUT o_price numeric, OUT o_consumed_qty numeric)
LANGUAGE plpgsql STABLE AS $$
DECLARE
    s        settlements_immo%ROWTYPE;
    v_medium text; v_basis text; v_hi numeric; v_variant text; v_stock integer; v_cons jsonb;
    v_amt    numeric; v_q numeric; v_u text;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_sid;
    v_medium := COALESCE(p_cfg.fuel_medium_code, (SELECT ht.medium_code FROM heating_types_immo ht WHERE ht.code = p_cfg.heating_type_code));
    v_basis := COALESCE(NULLIF(p_cfg.extra ->> 'energy_basis', ''), CASE WHEN v_medium = 'gas' THEN 'gross' ELSE 'net' END);
    v_variant := NULLIF(p_cfg.extra ->> 'fuel_variant', '');
    -- Belegmengen der Brennstoffarten
    SELECT sum((e ->> 'quantity')::numeric) FILTER (WHERE (e ->> 'quantity') IS NOT NULL),
           sum((e ->> 'amount')::numeric) FILTER (WHERE (e ->> 'quantity') IS NOT NULL),
           (array_agg(e ->> 'quantity_unit') FILTER (WHERE (e ->> 'quantity') IS NOT NULL))[1],
           (array_agg((e ->> 'source_point_id')::integer) FILTER (WHERE (e ->> 'source_point_id') IS NOT NULL))[1]
      INTO v_q, v_amt, v_u, v_stock
      FROM settlement_cost_totals_immo c CROSS JOIN LATERAL jsonb_array_elements(COALESCE(c.source_items, '[]'::jsonb)) e
     WHERE c.settlement_id = p_sid AND c.cost_type_code = ANY (p_pool_types) AND COALESCE(e ->> 'item_type', '') <> 'heating_calc';
    o_qty := v_q; o_unit := v_u; o_price := CASE WHEN COALESCE(v_q, 0) > 0 THEN v_amt / v_q END;
    -- Heizwert Hi je Mengeneinheit
    IF v_u IS NOT NULL THEN
        SELECT f.heating_value INTO v_hi FROM fuel_heating_values_immo f
         WHERE f.medium_code = v_medium AND f.unit_code = v_u AND f.valid_from <= s.period_to AND (f.valid_to IS NULL OR f.valid_to >= s.period_to)
         ORDER BY (f.variant IS NOT DISTINCT FROM v_variant) DESC, (f.variant IS NULL) DESC, f.id LIMIT 1;
        IF v_hi IS NULL AND v_medium = 'gas' AND v_u = 'm3' THEN v_hi := immo_p1_legal_num('heating.default_gas_heating_value', s.period_to, s.owner_id); END IF;
    END IF;
    -- (0) Lagerbrennstoff: Verbrauch aus Anfangsbestand, Zukäufen und Endbestand
    IF v_stock IS NOT NULL AND EXISTS (SELECT 1 FROM meter_points_immo mp WHERE mp.id = v_stock AND mp.measure_mode_code = 'stock') AND v_hi IS NOT NULL THEN
        v_cons := immo_point_consumption(v_stock, s.period_from, s.period_to, jsonb_build_object('profile', COALESCE(s.calc_profile_code, 'legal')));
        IF (v_cons ->> 'quantity') IS NOT NULL THEN
            o_consumed_qty := (v_cons ->> 'quantity')::numeric;
            o_kwh := o_consumed_qty * v_hi; o_basis := 'net'; o_source := 'stock';
            RETURN;
        END IF;
    END IF;
    -- (1) kWh-Angabe auf den Belegen
    SELECT sum((e ->> 'fuel_kwh')::numeric) INTO o_kwh
      FROM settlement_cost_totals_immo c CROSS JOIN LATERAL jsonb_array_elements(COALESCE(c.source_items, '[]'::jsonb)) e
     WHERE c.settlement_id = p_sid AND c.cost_type_code = ANY (p_pool_types) AND COALESCE(e ->> 'item_type', '') <> 'heating_calc' AND (e ->> 'fuel_kwh') IS NOT NULL;
    IF COALESCE(o_kwh, 0) > 0 THEN o_basis := v_basis; o_source := 'invoice_kwh'; RETURN; END IF;
    -- (2) Energiemenge der zugeordneten Brennstoffzähler
    SELECT sum(mv.quantity_kwh) INTO o_kwh
      FROM settlement_meter_values_immo mv
     WHERE mv.settlement_id = p_sid AND mv.segment_id IS NULL AND mv.quantity_kwh IS NOT NULL
       AND EXISTS (SELECT 1 FROM meter_assignments_immo ma WHERE ma.meter_point_id = mv.meter_point_id AND ma.cost_type_code = ANY (p_pool_types)
                      AND ma.valid_from <= s.period_to AND (ma.valid_to IS NULL OR ma.valid_to >= s.period_from));
    IF COALESCE(o_kwh, 0) > 0 THEN o_basis := v_basis; o_source := 'meter'; RETURN; END IF;
    -- (3) Menge mal Heizwert Hi
    IF COALESCE(v_q, 0) > 0 AND v_hi IS NOT NULL THEN o_kwh := v_q * v_hi; o_basis := 'net'; o_source := 'quantity_hi'; RETURN; END IF;
    o_kwh := NULL; o_basis := NULL; o_source := NULL;
END
$$;

-- Trennung der Kosten einer verbundenen Anlage in Heizung und Warmwasser nach § 9 HeizkostenV.
-- Rückgabe: {method, share (Anteil des Warmwassers am Pool), ww_amount, q_kwh, e_kwh, details, findings}; share NULL, wenn die Trennung nicht möglich ist
CREATE OR REPLACE FUNCTION immo_p1_heat_split(p_sid integer, p_cfg heating_configs_immo, p_pool numeric, p_pool_types text[], p_transfer cost_transfers_immo) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s        settlements_immo%ROWTYPE;
    v_profile text;
    v_method text; v_explicit text;
    v_fe     record;
    v_num    record; v_den record; v_vol record;
    v_point_num integer; v_point_den integer; v_point_vol integer;
    v_q      numeric; v_e numeric; v_share numeric; v_cost numeric;
    v_tw     numeric; v_cold numeric; v_f numeric; v_corr numeric; v_corr_txt text;
    v_area   numeric; v_per_m2 numeric; v_days numeric; v_ydays numeric; v_metric text;
    v_factor numeric; v_det jsonb := '{}'::jsonb; v_pct numeric;
    v_medium text; v_is_hp boolean; v_is_dh boolean;
    v_deadline date;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_sid;
    v_profile := COALESCE(s.calc_profile_code, 'legal');
    v_explicit := COALESCE(p_transfer.method_code, p_cfg.hw_method_code);
    v_point_num := COALESCE(p_transfer.point_num_id, p_cfg.hw_heat_point_id);
    v_point_den := COALESCE(p_transfer.point_den_id, p_cfg.heat_total_point_id);
    v_point_vol := COALESCE(NULLIF(p_transfer.params ->> 'volume_point_id', '')::integer, p_cfg.hw_volume_point_id);
    v_medium := COALESCE(p_cfg.fuel_medium_code, (SELECT ht.medium_code FROM heating_types_immo ht WHERE ht.code = p_cfg.heating_type_code));
    SELECT COALESCE(ht.is_heat_pump, false) INTO v_is_hp FROM heating_types_immo ht WHERE ht.code = p_cfg.heating_type_code;
    v_is_dh := COALESCE(v_medium = 'district_heat', false);
    v_deadline := immo_legal_date('heating.hw_heat_meter_deadline', 'DE', s.period_to, '', s.owner_id);

    -- Verfahren: im gesetzlichen Profil hat die gemessene Wärmemenge Vorrang (§ 9 Abs. 2 Nr. 1), sonst gilt das hinterlegte Verfahren
    SELECT * INTO v_num FROM immo_p1_heat_point_total(p_sid, v_point_num);
    IF v_point_num IS NOT NULL AND (v_num.o_kwh IS NOT NULL) AND (v_explicit IS NULL OR v_explicit = 'meter_ratio' OR v_profile = 'legal') THEN
        v_method := 'meter_ratio';
    ELSE
        v_method := v_explicit;
        IF v_method IS NULL OR v_method = 'meter_ratio' THEN
            v_method := CASE WHEN v_point_vol IS NOT NULL THEN 'formula_volume' WHEN p_cfg.hw_fixed_pct IS NOT NULL OR p_transfer.pct IS NOT NULL THEN 'pct' ELSE 'formula_area' END;
        END IF;
    END IF;
    IF v_method <> 'meter_ratio' AND v_method NOT IN ('pct') AND v_deadline IS NOT NULL AND v_deadline <= s.period_to AND NOT immo_p1_heat_exempt11(p_cfg.exemption_code) THEN
        PERFORM immo_p1_finding_add(p_sid, 'heating', 'HOTWATER-HEAT-METER-MISSING', 'warning',
            'Die Wärmemenge des Warmwassers wird nicht gemessen; die Trennung erfolgt nach dem Verfahren ' || v_method,
            p_cost_type => p_pool_types[1], p_params => jsonb_build_object('method', v_method, 'deadline', v_deadline), p_legal_ref => '§ 9 Abs. 2 HeizkostenV',
            p_consequence => 'Bei verbundenen Anlagen ist die Wärmemenge des Warmwassers mit einem Wärmezähler zu erfassen; die Formel ist nur eine Ausnahme');
    END IF;

    -- Korrekturfaktor der Formel (Konfiguration, sonst Wärmepumpe, Fernwärme, Erdgas mit Brennwertbezug)
    SELECT * INTO v_fe FROM immo_p1_heat_fuel_energy(p_sid, p_cfg, p_pool_types);
    v_corr := 1; v_corr_txt := 'ohne Korrektur';
    IF p_cfg.hw_correction_factor IS NOT NULL THEN
        v_corr := p_cfg.hw_correction_factor; v_corr_txt := 'Faktor ' || immo_p1_fmt(v_corr, 4) || ' laut Konfiguration';
    ELSIF COALESCE(p_cfg.is_monovalent_heat_pump, false) THEN
        v_corr := immo_p1_legal_num('heating.hw_factor_heat_pump_mono', s.period_to, s.owner_id); v_corr_txt := 'Faktor ' || immo_p1_fmt(v_corr, 4) || ' monovalente Wärmepumpe';
    ELSIF v_is_dh THEN
        v_corr := 1 / immo_p1_legal_num('heating.hw_divisor_commercial_supply', s.period_to, s.owner_id); v_corr_txt := 'geteilt durch ' || immo_p1_fmt(1 / v_corr, 4) || ' bei Wärmelieferung';
    ELSIF v_medium = 'gas' AND v_fe.o_basis = 'gross' THEN
        v_corr := immo_p1_legal_num('heating.hw_factor_condensing_gas', s.period_to, s.owner_id); v_corr_txt := 'Faktor ' || immo_p1_fmt(v_corr, 4) || ' bei Brennwertbezug';
    END IF;

    v_e := v_fe.o_kwh;
    IF v_method = 'meter_ratio' THEN
        v_q := v_num.o_kwh;
        IF v_point_den IS NOT NULL THEN
            SELECT * INTO v_den FROM immo_p1_heat_point_total(p_sid, v_point_den);
            v_e := v_den.o_kwh;
            v_det := jsonb_build_object('denominator', 'heat_total_meter');
        ELSE
            v_det := jsonb_build_object('denominator', 'fuel_energy', 'fuel_source', v_fe.o_source);
        END IF;
        v_share := v_q / NULLIF(v_e, 0);
        v_det := v_det || jsonb_build_object('text', 'Wärmemenge Warmwasser ' || immo_p1_fmt(v_q, 2) || ' kWh von ' || immo_p1_fmt(v_e, 2) || ' kWh');
    ELSIF v_method = 'formula_volume' THEN
        SELECT * INTO v_vol FROM immo_p1_heat_point_total(p_sid, v_point_vol);
        v_f := immo_p1_legal_num('heating.hw_energy_factor', s.period_to, s.owner_id);
        v_cold := immo_p1_legal_num('heating.hw_cold_water_temp_c', s.period_to, s.owner_id);
        v_tw := COALESCE(p_cfg.hw_temp_c, immo_p1_legal_num('heating.hw_default_temp_c', s.period_to, s.owner_id));
        IF v_vol.o_qty IS NOT NULL THEN
            v_q := v_f * v_vol.o_qty * (v_tw - v_cold) * v_corr;
            v_share := v_q / NULLIF(v_e, 0);
        END IF;
        v_det := jsonb_build_object('volume_m3', v_vol.o_qty, 'tw', v_tw, 'cold', v_cold, 'factor', v_f, 'correction', v_corr, 'fuel_source', v_fe.o_source,
                 'text', 'Q = ' || immo_p1_fmt(v_f, 2) || ' mal ' || immo_p1_fmt(v_vol.o_qty, 3) || ' m³ mal (' || immo_p1_fmt(v_tw, 1) || ' minus ' || immo_p1_fmt(v_cold, 1) || ') K, ' || v_corr_txt
                         || ' = ' || immo_p1_fmt(v_q, 2) || ' kWh von ' || immo_p1_fmt(v_e, 2) || ' kWh');
    ELSIF v_method = 'formula_area' THEN
        v_metric := COALESCE(NULLIF(p_cfg.extra ->> 'hw_area_metric', ''), 'living_area');
        SELECT COALESCE(sum(immo_metric_value(v_metric, s.period_from, x.unit_id)), 0) INTO v_area FROM immo_p1_group_units_in(s.billing_group_id, s.period_from, s.period_to) x;
        v_per_m2 := immo_p1_legal_num('heating.hw_area_kwh_per_m2', s.period_to, s.owner_id);
        v_days := (s.period_to - s.period_from) + 1;
        v_ydays := (make_date(extract(year FROM s.period_to)::integer + 1, 1, 1) - make_date(extract(year FROM s.period_to)::integer, 1, 1));
        v_q := v_per_m2 * v_area * v_days / v_ydays * v_corr;
        v_share := v_q / NULLIF(v_e, 0);
        v_det := jsonb_build_object('area_m2', v_area, 'kwh_per_m2', v_per_m2, 'days', v_days, 'year_days', v_ydays, 'correction', v_corr, 'fuel_source', v_fe.o_source,
                 'text', 'Q = ' || immo_p1_fmt(v_per_m2, 2) || ' kWh/m² mal ' || immo_p1_fmt(v_area, 2) || ' m² mal ' || immo_p1_fmt(v_days, 0) || '/' || immo_p1_fmt(v_ydays, 0) || ' Tage, ' || v_corr_txt
                         || ' = ' || immo_p1_fmt(v_q, 2) || ' kWh von ' || immo_p1_fmt(v_e, 2) || ' kWh');
        PERFORM immo_p1_finding_add(p_sid, 'heating', 'HOTWATER-FORMULA-AREA', 'warning',
            'Die Wärmemenge des Warmwassers wird mit ' || immo_p1_fmt(v_per_m2, 0) || ' kWh je Quadratmeter geschätzt (' || immo_p1_fmt(v_q, 2) || ' kWh)',
            p_cost_type => p_pool_types[1], p_params => jsonb_build_object('area_m2', v_area, 'q_kwh', v_q), p_legal_ref => '§ 9 Abs. 2 HeizkostenV',
            p_consequence => 'Die Flächenformel ist nur zulässig, wenn weder Wärmezähler noch Warmwasserzähler eingebaut werden können');
    ELSIF v_method = 'pct' THEN
        v_pct := COALESCE(p_transfer.pct, p_cfg.hw_fixed_pct);
        v_share := v_pct / 100;
        v_det := jsonb_build_object('pct', v_pct, 'text', 'fester Anteil Warmwasser ' || immo_p1_fmt(v_pct, 2) || ' Prozent');
    ELSIF v_method = 'factor_per_m3' THEN
        SELECT * INTO v_vol FROM immo_p1_heat_point_total(p_sid, v_point_vol);
        v_factor := (p_transfer.params ->> 'factor')::numeric;
        IF v_vol.o_qty IS NOT NULL AND v_factor IS NOT NULL AND v_fe.o_price IS NOT NULL THEN
            v_cost := v_vol.o_qty * v_factor * v_fe.o_price;
            v_share := v_cost / NULLIF(p_pool, 0);
        END IF;
        v_det := jsonb_build_object('volume_m3', v_vol.o_qty, 'factor', v_factor, 'price', v_fe.o_price,
                 'text', immo_p1_fmt(v_vol.o_qty, 3) || ' m³ Warmwasser mal ' || immo_p1_fmt(v_factor, 4) || ' mal ' || immo_p1_fmt(v_fe.o_price, 5) || ' EUR je ' || COALESCE(v_fe.o_unit, 'Einheit') || ' = ' || immo_p1_fmt(v_cost, 2) || ' EUR');
    ELSE
        v_det := jsonb_build_object('text', 'Verfahren ' || COALESCE(v_method, '') || ' ohne Rechenvorschrift');
    END IF;

    IF v_share IS NULL THEN
        IF v_e IS NULL OR v_e = 0 THEN
            PERFORM immo_p1_finding_add(p_sid, 'heating', 'HEATING-FUEL-ENERGY-MISSING', 'blocking',
                'Für die Trennung von Heizung und Warmwasser fehlt die Brennstoffenergie des Zeitraums (Verfahren ' || v_method || ')',
                p_cost_type => p_pool_types[1], p_params => jsonb_build_object('method', v_method), p_legal_ref => '§ 9 HeizkostenV',
                p_consequence => 'Warmwasser kann nicht abgetrennt werden; die gesamten Kosten bleiben bei der Heizung');
        ELSE
            PERFORM immo_p1_finding_add(p_sid, 'heating', 'HOTWATER-SPLIT-MISSING', 'warning',
                'Die Messwerte für die Trennung von Heizung und Warmwasser fehlen (Verfahren ' || v_method || ')',
                p_cost_type => p_pool_types[1], p_params => jsonb_build_object('method', v_method), p_legal_ref => '§ 9 HeizkostenV',
                p_consequence => 'Warmwasser kann nicht abgetrennt werden; die gesamten Kosten bleiben bei der Heizung');
        END IF;
        RETURN jsonb_build_object('method', v_method, 'share', NULL, 'ww_amount', 0, 'details', v_det);
    END IF;
    v_share := LEAST(GREATEST(v_share, 0), 1);
    RETURN jsonb_build_object('method', v_method, 'share', v_share, 'ww_amount', round(p_pool * v_share, 2), 'q_kwh', v_q, 'e_kwh', v_e, 'e_basis', v_fe.o_basis,
                              'fuel_source', v_fe.o_source, 'details', v_det);
END
$$;

-- Gradtagsgewicht eines Zeitraums (Anfang ausgeschlossen, Ende eingeschlossen) für die Aufteilung ohne Zwischenablesung (§ 9b Abs. 2 HeizkostenV).
-- Werte der Wetterstation der Messstelle (degree_days_immo), sonst die Monatsanteile der Tabelle degree_day_shares_immo; ein Anteil für mehrere Monate
-- (z. B. Juni bis August) wird gleichmäßig auf diese Monate verteilt, innerhalb des Monats gleichmäßig je Tag.
CREATE OR REPLACE FUNCTION immo_p1_degree_weight(p_from date, p_to date, p_on date, p_station integer DEFAULT NULL) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT COALESCE(sum(
        COALESCE((SELECT dd.value FROM degree_days_immo dd WHERE p_station IS NOT NULL AND dd.station_id = p_station AND dd.month_start = date_trunc('month', g.d)::date LIMIT 1),
                 (SELECT sh.permille / (sh.month_to - sh.month_from + 1) FROM degree_day_shares_immo sh
                   WHERE extract(month FROM g.d)::integer BETWEEN sh.month_from AND sh.month_to AND sh.region_code IS NULL
                     AND sh.valid_from <= p_on AND (sh.valid_to IS NULL OR sh.valid_to >= p_on) ORDER BY sh.valid_from DESC LIMIT 1))
        / extract(day FROM (date_trunc('month', g.d) + interval '1 month' - interval '1 day'))), 0)
      FROM generate_series(p_from + 1, p_to, interval '1 day') g(d)
$$;

-- Verbrauch der Nutzungsabschnitte für Heizung (Wärmezähler, Heizkostenverteiler) oder Warmwasser (Warmwasserzähler).
-- Nicht durch Zwischenablesung belegte Segmente erhalten den Rest des Zeitraumverbrauchs: Heizung nach Gradtagszahlen, Warmwasser nach Zeit (§ 9b HeizkostenV).
-- o_np = Messstellen der Einheit, o_nn = davon ohne Wert oder mit über die Plausibilitätsgrenze hinaus hochgerechnetem Endstand (Geräteausfall, § 9a), o_exact = alle Segmente durch Ablesungen belegt
CREATE OR REPLACE FUNCTION immo_p1_heat_cons(p_sid integer, p_kind text, p_ct text)
RETURNS TABLE (o_tenant integer, o_unit integer, o_qty numeric, o_np integer, o_nn integer, o_exact boolean, o_uc text, o_pids integer[]) LANGUAGE plpgsql STABLE AS $$
DECLARE s settlements_immo%ROWTYPE;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_sid;
    RETURN QUERY
    WITH cls AS (
        SELECT mc.code FROM meter_classes_immo mc
         WHERE mc.medium_code = (SELECT mc2.medium_code FROM meter_classes_immo mc2 WHERE mc2.code = (SELECT ct.default_meter_class_code FROM cost_types_immo ct WHERE ct.code = p_ct))
    ), asg AS (
        SELECT ma.meter_point_id AS pid, ma.target_code AS tc, ma.unit_id AS au, ma.weight AS wgt, ma.weight_metric_type_code AS wm, ma.valid_from AS vf, ma.valid_to AS vt, mp.unit_code AS muc
          FROM meter_assignments_immo ma JOIN meter_points_immo mp ON mp.id = ma.meter_point_id
         WHERE ma.target_code IN ('unit', 'spread') AND ma.valid_from <= s.period_to AND (ma.valid_to IS NULL OR ma.valid_to >= s.period_from)
           AND (ma.cost_type_code = p_ct OR (ma.cost_type_code IS NULL AND mp.meter_class_code IN (SELECT cls.code FROM cls)))
    ), tot AS (
        SELECT mv0.meter_point_id AS pid, mv0.quantity AS qt, jsonb_exists(COALESCE(mv0.detail -> 'findings', '[]'::jsonb), 'extrapolated_over_days') AS bad FROM settlement_meter_values_immo mv0 WHERE mv0.settlement_id = p_sid AND mv0.segment_id IS NULL
    ), mv AS (
        SELECT m.meter_point_id AS pid, g.id AS gid, g.segment_from AS sf, g.segment_to AS st, g.days AS dd, m.quantity AS q, COALESCE((m.detail ->> 'exact')::boolean, false) AS ex,
               CASE WHEN p_kind = 'heating' THEN immo_p1_degree_weight(g.segment_from - 1, g.segment_to, s.period_to, mp0.degree_day_station_id) ELSE g.days::numeric END AS wt
          FROM settlement_meter_values_immo m JOIN settlement_segments_immo g ON g.id = m.segment_id JOIN meter_points_immo mp0 ON mp0.id = m.meter_point_id
         WHERE m.settlement_id = p_sid
    ), ex2 AS (
        SELECT mv.*, tot.qt,
               sum(CASE WHEN mv.ex THEN mv.q ELSE 0 END) OVER (PARTITION BY mv.pid) AS exq,
               sum(CASE WHEN NOT mv.ex THEN mv.wt ELSE 0 END) OVER (PARTITION BY mv.pid) AS sumwt,
               sum(CASE WHEN NOT mv.ex THEN mv.dd ELSE 0 END) OVER (PARTITION BY mv.pid) AS sumwd
          FROM mv JOIN tot ON tot.pid = mv.pid
    ), sq AS (
        SELECT e.pid, e.gid, e.sf, e.st, e.ex,
               CASE WHEN e.qt IS NULL THEN NULL
                    WHEN e.ex THEN e.q
                    WHEN e.sumwt > 0 THEN GREATEST(e.qt - e.exq, 0) * e.wt / e.sumwt
                    ELSE GREATEST(e.qt - e.exq, 0) * e.dd / NULLIF(e.sumwd, 0) END AS q
          FROM ex2 e
    ), ua AS (
        SELECT sq.pid, sq.gid, sq.sf, sq.st, sq.q, sq.ex, a.au,
               CASE WHEN a.tc = 'spread'
                    THEN COALESCE(a.wgt, immo_metric_value(a.wm, sq.sf, a.au), 0)
                         / NULLIF(sum(COALESCE(a.wgt, immo_metric_value(a.wm, sq.sf, a.au), 0)) OVER (PARTITION BY sq.pid, sq.gid), 0)
                    ELSE 1 END AS sh
          FROM sq JOIN asg a ON a.pid = sq.pid AND a.vf <= sq.sf AND (a.vt IS NULL OR a.vt >= sq.sf)
    )
    SELECT t.id, t.unit_id, a.qty, COALESCE(b.np, 0), COALESCE(b.nn, 0), COALESCE(a.ex, false), b.uc, b.pids
      FROM settlement_tenants_immo t
      LEFT JOIN LATERAL (SELECT sum(u.q * u.sh) AS qty, bool_and(u.ex) AS ex FROM ua u WHERE u.au = t.unit_id AND u.sf >= t.use_from AND u.st <= t.use_to) a ON true
      LEFT JOIN LATERAL (SELECT count(DISTINCT x.pid)::integer AS np, (count(DISTINCT x.pid) FILTER (WHERE tt.qt IS NULL OR tt.bad))::integer AS nn, min(x.muc) AS uc, array_agg(DISTINCT x.pid) AS pids
                           FROM asg x LEFT JOIN tot tt ON tt.pid = x.pid WHERE x.au = t.unit_id) b ON true
     WHERE t.settlement_id = p_sid;
END
$$;

-- Zeilen eines Teils (Grundanteil nach Fläche oder Verbrauchsanteil) für die Mitglieder einer Nutzergruppe erzeugen.
-- p_members: JSON-Liste der Mieterzeilen mit tid, unit_id, contract_id, rkind, base_w, tnum, cq (Verbrauch), est, exact.
-- Rückgabe: {assigned, key_total, price (Teilbetrag je Schlüsseleinheit)}
CREATE OR REPLACE FUNCTION immo_p1_heat_emit(p_sid integer, p_ct text, p_members jsonb, p_slice numeric, p_part_role text, p_mode text, p_label text, p_tden numeric,
        p_tb text, p_scale integer, p_comp boolean, p_key_unit text, p_key_label text, p_note text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_tot numeric; v_rows jsonb; v_sum numeric := 0; v_price numeric; v_role_txt text;
BEGIN
    IF p_slice IS NULL OR p_slice = 0 THEN RETURN jsonb_build_object('assigned', 0, 'key_total', 0, 'price', NULL); END IF;
    SELECT COALESCE(sum(CASE WHEN p_mode = 'base' THEN x.base_w ELSE x.cq END), 0) INTO v_tot
      FROM jsonb_to_recordset(p_members) AS x(tid integer, base_w numeric, cq numeric);
    IF v_tot = 0 THEN
        PERFORM immo_p1_finding_add(p_sid, 'heating', 'KEY-NO-PARTICIPANT', 'warning',
            p_label || ': Für den Teilbetrag ' || immo_p1_fmt(p_slice, 2) || ' EUR hat kein Nutzer einen Schlüsselwert; der Betrag bleibt beim Vermieter',
            p_cost_type => p_ct, p_amount => p_slice, p_params => jsonb_build_object('part_role', p_part_role));
        v_sum := immo_p1_emit_lines(p_sid, p_ct, jsonb_build_array(jsonb_build_object('recipient_kind', 'owner_use', 'line_kind', 'owner_share', 'part_role', p_part_role,
                 'key_type', CASE WHEN p_mode = 'base' THEN 'metric' ELSE 'consumption' END, 'basis_amount', p_slice, 'raw_amount', p_slice,
                 'explanation', p_label || ': kein Teilnehmer am Schlüssel, Vermieter trägt', 'key_label', p_key_label)), p_scale, p_slice, false);
        RETURN jsonb_build_object('assigned', v_sum, 'key_total', 0, 'price', NULL);
    END IF;
    v_price := p_slice / v_tot;
    SELECT jsonb_agg(jsonb_build_object(
               'tenant_id', x.tid, 'unit_id', x.unit_id, 'contract_id', x.contract_id, 'recipient_kind', x.rkind,
               'line_kind', CASE x.rkind WHEN 'vacancy' THEN 'vacancy_share' WHEN 'owner_use' THEN 'owner_share' ELSE 'cost_share' END,
               'part_role', p_part_role, 'key_type', CASE WHEN p_mode = 'base' THEN 'metric' ELSE 'consumption' END,
               'key_value', CASE WHEN p_mode = 'base' THEN x.base_w ELSE x.cq END, 'key_total', v_tot, 'key_unit', p_key_unit,
               'time_share', CASE WHEN p_tden > 0 THEN x.tnum / p_tden END, 'time_num', x.tnum, 'time_den', p_tden, 'time_basis', p_tb,
               'basis_amount', p_slice, 'raw_amount', p_slice * (CASE WHEN p_mode = 'base' THEN x.base_w ELSE x.cq END) / v_tot,
               'is_estimated', CASE WHEN p_mode = 'base' THEN false ELSE COALESCE(x.est, false) END,
               'estimate_note', CASE WHEN p_mode <> 'base' AND COALESCE(x.est, false) THEN 'Verbrauch geschätzt nach § 9a HeizkostenV' END,
               'explanation', p_label
                   || CASE WHEN p_mode = 'base' THEN ' Grundkosten: ' ELSE ' Verbrauchskosten: ' END || immo_p1_fmt(p_slice, 2) || ' EUR mal '
                   || immo_p1_fmt(CASE WHEN p_mode = 'base' THEN x.base_w ELSE x.cq END, CASE WHEN p_mode = 'base' THEN 2 ELSE 3 END) || ' von ' || immo_p1_fmt(v_tot, CASE WHEN p_mode = 'base' THEN 2 ELSE 3 END)
                   || ' (' || p_key_label || CASE WHEN p_key_unit IS NOT NULL THEN ', ' || p_key_unit ELSE '' END || ')'
                   || CASE WHEN p_mode <> 'base' THEN ', Preis ' || immo_p1_fmt(v_price, 6) || ' EUR je Einheit' ELSE '' END
                   || CASE WHEN p_tden > 0 AND x.tnum <> p_tden THEN ', Zeitanteil ' || immo_p1_fmt(x.tnum, 2) || '/' || immo_p1_fmt(p_tden, 2) ELSE '' END
                   || CASE WHEN p_mode <> 'base' AND NOT COALESCE(x.exact, true) AND x.nuse > 1
                           THEN CASE WHEN p_part_role LIKE 'hot_water%' THEN ', ohne Zwischenablesung nach Zeit aufgeteilt (§ 9b)' ELSE ', ohne Zwischenablesung nach Gradtagszahlen aufgeteilt (§ 9b)' END ELSE '' END
                   || COALESCE(p_note, ''),
               'key_label', p_key_label, 'sort', CASE WHEN p_mode = 'base' THEN 10 ELSE 20 END) ORDER BY x.use_from, x.tid)
      INTO v_rows
      FROM jsonb_to_recordset(p_members) AS x(tid integer, unit_id integer, contract_id integer, rkind text, base_w numeric, tnum numeric, cq numeric, est boolean, exact boolean, use_from date, nuse integer)
     WHERE (CASE WHEN p_mode = 'base' THEN x.base_w ELSE x.cq END) <> 0;
    v_sum := immo_p1_emit_lines(p_sid, p_ct, v_rows, p_scale, p_slice, p_comp);
    RETURN jsonb_build_object('assigned', v_sum, 'key_total', v_tot, 'price', v_price);
END
$$;

-- Verteilung eines Kostentopfs (Heizung oder Warmwasser) auf die Mieterzeilen nach § 7 und § 8 HeizkostenV.
-- Rückgabe: {mode, reason, share_pct, assigned, groups, cut15 (Mieterzeilen mit Kürzungsrecht wegen nicht verbrauchsabhängiger Abrechnung), prices, estimated_units}
CREATE OR REPLACE FUNCTION immo_p1_heat_bucket(p_sid integer, p_kind text, p_ct text, p_amount numeric, p_cfg heating_configs_immo) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s         settlements_immo%ROWTYPE;
    v_profile text;
    v_comp    boolean;
    v_scale   integer := 2;
    v_tb      text;
    v_tden    numeric;
    v_label   text;
    v_role_b  text; v_role_c text;
    v_metric  text; v_metric_name text; v_metric_unit text;
    v_pct     numeric; v_pmin numeric; v_pmax numeric; v_pmand numeric; v_mand boolean; v_c numeric;
    v_force   text; v_force_why text;
    v_t       jsonb; v_t2 jsonb;
    v_groups  jsonb := '[]'::jsonb; v_use_groups boolean := false;
    g         record; k record;
    v_mem     jsonb;
    v_ttl     numeric; v_etot numeric; v_ag numeric; v_sum_ag numeric := 0; v_max_g text; v_max_e numeric := -1;
    v_mode    text; v_why text;
    v_dev     integer; v_nmem integer;
    v_est_area numeric; v_all_area numeric; v_limit numeric;
    v_ba      numeric; v_ca numeric; v_sumc numeric; v_sumb numeric;
    v_res     jsonb; v_assigned numeric := 0; v_cut15 jsonb := '[]'::jsonb; v_prices jsonb := '[]'::jsonb; v_est jsonb := '[]'::jsonb; v_gdone jsonb := '[]'::jsonb;
    v_int     numeric; v_cn integer; v_uc text; v_nuc integer;
    v_prev    numeric; v_pmeth text; v_pid integer;
    v_modes   text[] := '{}';
    v_cons_unit text; v_ex_name text;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_sid;
    v_profile := COALESCE(s.calc_profile_code, 'legal');
    v_comp := (v_profile = 'legal');
    v_tb := COALESCE(s.time_basis_code, 'days');
    v_tden := immo_p1_time_units(s.period_from, s.period_to, v_tb);
    SELECT ct.name INTO v_label FROM cost_types_immo ct WHERE ct.code = p_ct;
    v_label := COALESCE(v_label, p_ct);
    v_role_b := CASE WHEN p_kind = 'heating' THEN 'heating_base' ELSE 'hot_water_base' END;
    v_role_c := CASE WHEN p_kind = 'heating' THEN 'heating_consumption' ELSE 'hot_water_consumption' END;

    -- Maßstab des Grundanteils: Konfiguration, Grundteil der Verteilregel, Voreinstellung der Kostenart (Wohnfläche, beheizte Fläche, umbauter Raum)
    v_metric := NULLIF(p_cfg.extra ->> 'base_metric', '');
    IF v_metric IS NULL THEN
        SELECT pt.metric_type_code INTO v_metric FROM alloc_rule_parts_immo pt WHERE pt.rule_id = immo_p1_rule_at(p_sid, p_ct, s.period_to) AND pt.part_role_code = v_role_b AND pt.key_type_code = 'metric' ORDER BY pt.sort LIMIT 1;
    END IF;
    IF v_metric IS NULL THEN SELECT ct.default_metric_type_code INTO v_metric FROM cost_types_immo ct WHERE ct.code = p_ct; END IF;
    IF v_metric IS NULL THEN PERFORM immo_raise('no_rule', 'Für die Verteilung der Heizkosten fehlt die Angabe, wonach der Grundanteil verteilt wird (zum Beispiel Wohnfläche)', jsonb_build_object('cost_type', p_ct)); END IF;
    SELECT mt.name, mt.measure_unit_code INTO v_metric_name, v_metric_unit FROM metric_types_immo mt WHERE mt.code = v_metric;

    -- Verbrauchsanteil (§ 7 Abs. 1, § 8 Abs. 1) mit Spanne und zwingender Quote
    v_pct := CASE WHEN p_kind = 'hot_water' THEN COALESCE(p_cfg.hw_consumption_share_pct, p_cfg.consumption_share_pct) ELSE p_cfg.consumption_share_pct END;
    v_pmin := immo_p1_legal_num(CASE WHEN p_kind = 'hot_water' THEN 'heating.hotwater_consumption_share_min' ELSE 'heating.heating_consumption_share_min' END, s.period_to, s.owner_id);
    v_pmax := immo_p1_legal_num(CASE WHEN p_kind = 'hot_water' THEN 'heating.hotwater_consumption_share_max' ELSE 'heating.heating_consumption_share_max' END, s.period_to, s.owner_id);
    v_mand := p_kind = 'heating' AND COALESCE(p_cfg.wsvo1994_not_met, false) AND COALESCE(p_cfg.pipes_mostly_insulated, false)
              AND COALESCE((SELECT m.is_fossil_fuel AND m.is_heating_fuel FROM media_immo m
                             WHERE m.code = COALESCE(p_cfg.fuel_medium_code, (SELECT ht.medium_code FROM heating_types_immo ht WHERE ht.code = p_cfg.heating_type_code))), false);
    IF v_mand THEN
        v_pmand := immo_p1_legal_num('heating.consumption_share_mandatory_pct', s.period_to, s.owner_id);
        IF v_pct IS DISTINCT FROM v_pmand THEN
            PERFORM immo_p1_finding_add(p_sid, 'heating', 'HEATING-70PCT-REQUIRED', CASE WHEN v_profile = 'legal' THEN 'warning' ELSE 'blocking' END,
                'Für das Gebäude gilt ein zwingender Verbrauchsanteil von ' || immo_p1_fmt(v_pmand, 0) || ' Prozent; hinterlegt ist ' || COALESCE(immo_p1_fmt(v_pct, 2), 'nichts')
                || CASE WHEN v_profile = 'legal' THEN '; angewandt wurden ' || immo_p1_fmt(v_pmand, 0) || ' Prozent' ELSE '' END,
                p_cost_type => p_ct, p_params => jsonb_build_object('configured', v_pct, 'mandatory', v_pmand, 'profile', v_profile), p_legal_ref => '§ 7 Abs. 1 Satz 2 HeizkostenV',
                p_consequence => 'Kürzungsrecht des Mieters nach § 12 Abs. 1 HeizkostenV, wenn der vorgeschriebene Verbrauchsanteil unterschritten wird');
            IF v_profile = 'legal' THEN v_pct := v_pmand; END IF;
        END IF;
    END IF;
    IF v_pct IS NOT NULL AND (v_pct < v_pmin OR v_pct > v_pmax) THEN
        PERFORM immo_p1_finding_add(p_sid, 'heating', 'HEATING-SHARE-OUT-OF-RANGE', 'blocking',
            'Der Verbrauchsanteil ' || immo_p1_fmt(v_pct, 2) || ' Prozent liegt außerhalb der zulässigen Spanne von ' || immo_p1_fmt(v_pmin, 0) || ' bis ' || immo_p1_fmt(v_pmax, 0) || ' Prozent',
            p_cost_type => p_ct, p_params => jsonb_build_object('share', v_pct, 'min', v_pmin, 'max', v_pmax), p_legal_ref => CASE WHEN p_kind = 'hot_water' THEN '§ 8 Abs. 1 HeizkostenV' ELSE '§ 7 Abs. 1 HeizkostenV' END,
            p_consequence => 'Die Verteilung weicht von der Verordnung ab; Kürzungsrecht nach § 12 Abs. 1 HeizkostenV möglich');
    END IF;
    v_c := COALESCE(v_pct, 0) / 100;

    -- Vorgaben für die ganze Verteilung: Ausnahme § 11, nachgestellte Praxis, fehlender Verbrauchsanteil
    v_force := NULL;
    IF immo_p1_heat_exempt11(p_cfg.exemption_code) THEN
        SELECT e.name INTO v_ex_name FROM heating_exemptions_immo e WHERE e.code = p_cfg.exemption_code;
        v_force := 'exemption'; v_force_why := v_ex_name;
        PERFORM immo_p1_finding_add(p_sid, 'heating', 'HEATING-EXEMPTION-11', 'info', v_label || ': Die Kosten werden wegen der Ausnahme "' || COALESCE(v_ex_name, '') || '" nach Fläche verteilt', p_cost_type => p_ct,
            p_params => jsonb_build_object('exemption', p_cfg.exemption_code), p_legal_ref => '§ 11 HeizkostenV',
            p_consequence => 'Die Kosten werden nach dem Maßstab des Grundanteils verteilt; ein Kürzungsrecht besteht nicht');
    ELSIF v_profile = 'replica' AND COALESCE(NULLIF(p_cfg.extra ->> 'replica_heating', ''), 'area') = 'area' THEN
        v_force := 'replica'; v_force_why := 'nachgestellte Praxis: Verteilung nach Fläche trotz anwendbarer Verordnung';
    ELSIF v_pct IS NULL THEN
        v_force := 'share_missing'; v_force_why := 'Verbrauchsanteil nicht festgelegt';
        PERFORM immo_p1_finding_add(p_sid, 'heating', 'HEATING-SHARE-MISSING', 'blocking', 'Der Verbrauchsanteil der Heizungskonfiguration fehlt; ' || v_label || ' wurde nach Fläche verteilt',
            p_cost_type => p_ct, p_legal_ref => '§ 7 Abs. 1 HeizkostenV', p_consequence => 'Konfiguration ergänzen und neu berechnen');
    END IF;

    -- Mieterzeilen mit Fläche, Zeit und Verbrauch
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'tid', t.id, 'unit_id', t.unit_id, 'contract_id', t.contract_id, 'rkind', t.recipient_kind_code, 'll', rk.is_landlord_side, 'use_from', t.use_from, 'use_to', t.use_to,
               'base_w', CASE WHEN rk.is_landlord_side AND COALESCE(p_cfg.extra ->> 'vacancy_mode', '') = 'spread_to_tenants' THEN 0 ELSE bw.w END, 'tnum', bw.tn, 'area', COALESCE(immo_metric_value(v_metric, GREATEST(t.use_from, s.period_from), t.unit_id), 0),
               'qty', c.o_qty, 'np', c.o_np, 'nn', c.o_nn, 'exact', c.o_exact, 'uc', c.o_uc, 'pids', to_jsonb(c.o_pids),
               'unit_type', u.unit_type_code, 'building_id', u.building_id, 'usage', immo_p1_usage_class(t.contract_id), 'unit_label', t.unit_label,
               'nuse', (SELECT count(*) FROM settlement_tenants_immo t3 WHERE t3.settlement_id = t.settlement_id AND t3.unit_id = t.unit_id)) ORDER BY t.use_from, t.id), '[]'::jsonb)
      INTO v_t
      FROM settlement_tenants_immo t
      JOIN recipient_kinds_immo rk ON rk.code = t.recipient_kind_code
      JOIN units_immo u ON u.id = t.unit_id
      LEFT JOIN immo_p1_heat_cons(p_sid, p_kind, p_ct) c ON c.o_tenant = t.id
      CROSS JOIN LATERAL (SELECT COALESCE(sum(COALESCE(immo_metric_value(v_metric, g2.segment_from, t.unit_id), 0) * immo_p1_time_units(g2.segment_from, g2.segment_to, v_tb)), 0) AS w,
                                 COALESCE(sum(immo_p1_time_units(g2.segment_from, g2.segment_to, v_tb)), 0) AS tn
                            FROM settlement_segments_immo g2 WHERE g2.settlement_id = p_sid AND g2.segment_from >= t.use_from AND g2.segment_to <= t.use_to) bw
     WHERE t.settlement_id = p_sid;
    IF jsonb_array_length(v_t) = 0 THEN RETURN jsonb_build_object('mode', 'none', 'assigned', 0, 'cut15', '[]'::jsonb); END IF;

    -- Nutzergruppen (§ 5 Abs. 7): ausdrücklich in der Konfiguration oder je Haus mit Gruppenzähler (mindestens zwei Häuser)
    IF v_force IS NULL AND p_kind = 'heating' THEN
        IF jsonb_typeof(p_cfg.extra -> 'user_groups') = 'array' AND jsonb_array_length(p_cfg.extra -> 'user_groups') > 0 THEN
            v_groups := p_cfg.extra -> 'user_groups';
        ELSE
            SELECT COALESCE(jsonb_agg(jsonb_build_object('code', 'building_' || x.bid, 'name', COALESCE(b.name, 'Haus ' || x.bid), 'building_id', x.bid, 'meter_point_id', x.pid) ORDER BY x.bid), '[]'::jsonb)
              INTO v_groups
              FROM (SELECT DISTINCT ma.building_id AS bid, ma.meter_point_id AS pid
                      FROM meter_assignments_immo ma JOIN meter_points_immo mp ON mp.id = ma.meter_point_id
                     WHERE ma.target_code = 'building' AND ma.building_id IS NOT NULL AND ma.valid_from <= s.period_to AND (ma.valid_to IS NULL OR ma.valid_to >= s.period_from)
                       AND (ma.cost_type_code = p_ct OR (ma.cost_type_code IS NULL AND mp.meter_class_code IN
                              (SELECT mc.code FROM meter_classes_immo mc WHERE mc.medium_code = (SELECT mc2.medium_code FROM meter_classes_immo mc2 WHERE mc2.code = (SELECT ct.default_meter_class_code FROM cost_types_immo ct WHERE ct.code = p_ct))
                                   AND mc.code = mp.meter_class_code)))) x
              LEFT JOIN buildings_immo b ON b.id = x.bid;
            IF jsonb_array_length(v_groups) < 2 THEN v_groups := '[]'::jsonb; END IF;
        END IF;
    END IF;
    IF jsonb_array_length(v_groups) > 0 THEN
        -- Gruppenwerte: Wärmemenge je Gruppe aus dem Gruppenzähler
        v_ttl := 0; v_etot := 0;
        SELECT jsonb_agg(jsonb_build_object('gkey', COALESCE(gg.code, 'g' || ge.ord), 'name', gg.name, 'unit_ids', gg.unit_ids, 'building_id', gg.building_id, 'usage_class', gg.usage_class,
                         'point_id', gg.meter_point_id, 'e', (SELECT COALESCE(pt.o_kwh, CASE WHEN pt.o_unit = 'kwh' THEN pt.o_qty END) FROM immo_p1_heat_point_total(p_sid, gg.meter_point_id) pt)) ORDER BY ge.ord)
          INTO v_groups
          FROM jsonb_array_elements(v_groups) WITH ORDINALITY AS ge(ev, ord), LATERAL jsonb_to_record(ge.ev) AS gg(code text, name text, unit_ids jsonb, building_id integer, usage_class text, meter_point_id integer);
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(v_groups) AS gg(e numeric) WHERE gg.e IS NULL) THEN
            PERFORM immo_p1_finding_add(p_sid, 'heating', 'HEATING-GROUP-METER-MISSING', 'blocking',
                'Für die Vorverteilung auf Nutzergruppen fehlt der Wärmemengenwert mindestens einer Gruppe (' || v_label || ')', p_cost_type => p_ct,
                p_params => v_groups, p_legal_ref => '§ 5 Abs. 7 HeizkostenV', p_consequence => 'Ohne Gruppenwerte keine Vorverteilung; die Kosten werden ohne Gruppen verteilt');
            v_groups := '[]'::jsonb;
        ELSE
            v_use_groups := true;
        END IF;
    END IF;
    -- Zuordnung der Mieterzeilen zu den Gruppen
    IF v_use_groups THEN
        SELECT jsonb_agg(to_jsonb(x) || jsonb_build_object('gkey', COALESCE((SELECT gg.gkey FROM jsonb_array_elements(v_groups) WITH ORDINALITY AS ge2(ev, ord), LATERAL jsonb_to_record(ge2.ev) AS gg(gkey text, unit_ids jsonb, building_id integer, usage_class text)
                          WHERE (gg.unit_ids IS NOT NULL AND gg.unit_ids @> to_jsonb(x.unit_id)) OR gg.building_id = x.building_id OR (gg.usage_class IS NOT NULL AND gg.usage_class = x.usage)
                          ORDER BY ge2.ord LIMIT 1), 'rest')) ORDER BY x.use_from, x.tid)
          INTO v_t2
          FROM jsonb_to_recordset(v_t) AS x(tid integer, unit_id integer, building_id integer, usage text, use_from date, contract_id integer, rkind text, ll boolean, use_to date, base_w numeric, tnum numeric,
                                            area numeric, qty numeric, np integer, nn integer, exact boolean, uc text, pids jsonb, unit_type text, unit_label text, nuse integer);
        v_t := v_t2;
        SELECT COALESCE(sum(gg.e), 0) INTO v_etot FROM jsonb_to_recordset(v_groups) AS gg(e numeric);
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(v_t) AS x(gkey text) WHERE x.gkey = 'rest') THEN
            -- Rest: Gesamtwärmemenge der Anlage minus Gruppenwerte, sonst Summe der Einzelwerte der übrigen Einheiten
            SELECT COALESCE(pt.o_kwh, CASE WHEN pt.o_unit = 'kwh' THEN pt.o_qty END) INTO v_ttl FROM immo_p1_heat_point_total(p_sid, p_cfg.heat_total_point_id) pt;
            IF v_ttl IS NOT NULL AND v_ttl - v_etot > 0 THEN
                v_ttl := v_ttl - v_etot;
            ELSE
                SELECT sum(x.qty), count(DISTINCT x.uc) INTO v_ttl, v_nuc FROM jsonb_to_recordset(v_t) AS x(gkey text, qty numeric, uc text) WHERE x.gkey = 'rest' AND x.uc = 'kwh';
                IF COALESCE(v_ttl, 0) <= 0 THEN
                    PERFORM immo_p1_finding_add(p_sid, 'heating', 'HEATING-GROUP-METER-MISSING', 'blocking',
                        'Einheiten außerhalb der Nutzergruppen haben keinen Wärmemengenwert für die Vorverteilung (' || v_label || ')', p_cost_type => p_ct,
                        p_legal_ref => '§ 5 Abs. 7 HeizkostenV', p_consequence => 'Die Kosten werden ohne Gruppen verteilt');
                    v_use_groups := false;
                END IF;
            END IF;
            IF v_use_groups THEN
                v_groups := v_groups || jsonb_build_object('gkey', 'rest', 'name', 'übrige Einheiten', 'e', v_ttl);
                v_etot := v_etot + v_ttl;
            END IF;
        END IF;
    END IF;
    IF NOT v_use_groups THEN
        SELECT jsonb_agg(to_jsonb(x) || jsonb_build_object('gkey', 'all') ORDER BY x.use_from, x.tid) INTO v_t2
          FROM jsonb_to_recordset(v_t) AS x(tid integer, unit_id integer, building_id integer, usage text, use_from date, contract_id integer, rkind text, ll boolean, use_to date, base_w numeric, tnum numeric,
                                            area numeric, qty numeric, np integer, nn integer, exact boolean, uc text, pids jsonb, unit_type text, unit_label text, nuse integer);
        v_t := v_t2;
        v_groups := jsonb_build_array(jsonb_build_object('gkey', 'all', 'name', NULL, 'e', NULL));
        v_etot := NULL;
    END IF;

    -- Betrag je Gruppe: nach Wärmemenge der Gruppe, Rundungsrest an die größte Gruppe
    FOR g IN SELECT x.gkey, x.name, x.e FROM jsonb_to_recordset(v_groups) AS x(gkey text, name text, e numeric) LOOP
        v_ag := CASE WHEN v_use_groups THEN round(p_amount * g.e / NULLIF(v_etot, 0), v_scale) ELSE p_amount END;
        v_sum_ag := v_sum_ag + COALESCE(v_ag, 0);
        IF v_use_groups AND g.e > v_max_e THEN v_max_e := g.e; v_max_g := g.gkey; END IF;
        v_gdone := v_gdone || jsonb_build_object('gkey', g.gkey, 'name', g.name, 'e_kwh', g.e, 'amount', v_ag);
    END LOOP;
    IF v_use_groups AND v_sum_ag <> p_amount THEN
        SELECT jsonb_agg(CASE WHEN e ->> 'gkey' = v_max_g THEN jsonb_set(e, '{amount}', to_jsonb((e ->> 'amount')::numeric + (p_amount - v_sum_ag))) ELSE e END) INTO v_gdone FROM jsonb_array_elements(v_gdone) e;
    END IF;

    -- Verteilung je Gruppe
    FOR g IN SELECT x.gkey, x.name, x.e, x.amount FROM jsonb_to_recordset(v_gdone) AS x(gkey text, name text, e numeric, amount numeric) LOOP
        CONTINUE WHEN COALESCE(g.amount, 0) = 0;
        SELECT COALESCE(jsonb_agg(m), '[]'::jsonb) INTO v_mem FROM jsonb_array_elements(v_t) m WHERE m ->> 'gkey' = g.gkey;
        SELECT count(*) FILTER (WHERE x.np > 0), count(*) INTO v_dev, v_nmem FROM jsonb_to_recordset(v_mem) AS x(np integer);
        v_mode := 'consumption'; v_why := NULL;
        IF v_force IS NOT NULL THEN
            v_mode := 'area'; v_why := v_force;
        ELSIF v_dev = 0 THEN
            v_mode := 'area'; v_why := 'no_device';
        ELSE
            -- verschiedene Erfassungsarten in einer Gruppe lassen sich nicht addieren
            SELECT count(DISTINCT x.uc) INTO v_nuc FROM jsonb_to_recordset(v_mem) AS x(uc text, np integer) WHERE x.np > 0 AND x.uc IS NOT NULL;
            IF v_nuc > 1 THEN
                v_mode := 'area'; v_why := 'mixed_devices';
                PERFORM immo_p1_finding_add(p_sid, 'heating', 'USER-GROUPS-MISSING', 'blocking',
                    v_label || ': Die Einheiten werden mit verschiedenen Erfassungsarten (Wärmezähler, Heizkostenverteiler) erfasst; ohne Nutzergruppen mit Vorerfassung ist keine gemeinsame Verbrauchsverteilung möglich',
                    p_cost_type => p_ct, p_legal_ref => '§ 5 Abs. 7 HeizkostenV', p_consequence => 'Verteilung nach Fläche; Kürzungsrecht des Mieters nach § 12 Abs. 1 HeizkostenV');
            END IF;
        END IF;

        -- Schätzung bei Geräteausfall und Einheiten ohne Gerät (§ 9a): Anteil der betroffenen Fläche
        IF v_mode = 'consumption' THEN
            v_limit := immo_p1_legal_num('heating.estimate_area_limit_pct', s.period_to, s.owner_id);
            SELECT COALESCE(sum(a.area) FILTER (WHERE a.est), 0), COALESCE(sum(a.area), 0) INTO v_est_area, v_all_area
              FROM (SELECT x.unit_id, max(x.area) AS area, bool_or(x.np = 0 OR x.nn > 0) AS est
                      FROM jsonb_to_recordset(v_mem) AS x(unit_id integer, area numeric, np integer, nn integer) GROUP BY x.unit_id) a;
            IF v_all_area > 0 AND v_est_area / v_all_area * 100 > v_limit THEN
                v_mode := 'area'; v_why := 'estimate_limit';
                PERFORM immo_p1_finding_add(p_sid, 'heating', 'ESTIMATE-AREA-OVER-LIMIT', 'warning',
                    v_label || ': Der Verbrauch ist für ' || immo_p1_fmt(v_est_area / v_all_area * 100, 1) || ' Prozent der Fläche nicht erfasst; mehr als ' || immo_p1_fmt(v_limit, 0)
                    || ' Prozent, deshalb Verteilung nach Fläche',
                    p_cost_type => p_ct, p_params => jsonb_build_object('estimated_pct', round(v_est_area / v_all_area * 100, 2), 'limit_pct', v_limit), p_legal_ref => '§ 9a Abs. 2 HeizkostenV',
                    p_consequence => 'Maßstab ist die Fläche; ein Kürzungsrecht besteht nicht, weil die Verordnung diese Verteilung vorsieht');
            END IF;
        END IF;

        -- Verbrauch der Mitglieder (geschätzt, wo er fehlt)
        v_sumc := 0;
        IF v_mode = 'consumption' THEN
            -- mittlere Verbrauchsdichte je Gewichtseinheit der erfassten Einheiten (Vergleichsräume), sonst Vorperiode
            SELECT sum(x.qty) / NULLIF(sum(x.base_w), 0) INTO v_int
              FROM jsonb_to_recordset(v_mem) AS x(np integer, nn integer, qty numeric, base_w numeric) WHERE x.np > 0 AND x.nn = 0 AND x.qty IS NOT NULL;
            v_pmeth := COALESCE(NULLIF(p_cfg.extra ->> 'estimate_method', ''), 'average_units');
            SELECT jsonb_agg(m || jsonb_build_object('cq',
                       CASE WHEN (m ->> 'np')::integer = 0 OR (m ->> 'nn')::integer > 0
                            THEN COALESCE(CASE WHEN v_pmeth = 'prior_year' AND (m ->> 'np')::integer > 0 THEN
                                          (SELECT sum((immo_point_consumption(pp::integer, (s.period_from - interval '1 year')::date, (s.period_to - interval '1 year')::date,
                                                   jsonb_build_object('profile', v_profile)) ->> 'quantity')::numeric) FROM jsonb_array_elements_text(m -> 'pids') pp)
                                          * (m ->> 'tnum')::numeric / NULLIF(v_tden, 0) END,
                                       v_int * (m ->> 'base_w')::numeric, 0)
                            ELSE COALESCE((m ->> 'qty')::numeric, 0) END,
                       'est', (m ->> 'np')::integer = 0 OR (m ->> 'nn')::integer > 0) ORDER BY ord)
              INTO v_mem FROM jsonb_array_elements(v_mem) WITH ORDINALITY AS mm(m, ord);
            SELECT COALESCE(sum(x.cq), 0) INTO v_sumc FROM jsonb_to_recordset(v_mem) AS x(cq numeric);
            -- Befunde zu geschätzten Einheiten und Einheiten ohne Gerät
            FOR k IN SELECT DISTINCT ON (x.unit_id) x.unit_id, x.np, x.nn, x.unit_label, x.cq FROM jsonb_to_recordset(v_mem) AS x(unit_id integer, np integer, nn integer, unit_label text, cq numeric, est boolean) WHERE x.est LOOP
                IF k.np = 0 THEN
                    PERFORM immo_p1_finding_add(p_sid, 'heating', 'HEATING-UNIT-WITHOUT-DEVICE', 'warning',
                        v_label || ': Die Einheit ' || COALESCE(k.unit_label, k.unit_id::text) || ' hat kein Gerät zur Verbrauchserfassung; der Verbrauch wurde nach Vergleichsräumen geschätzt',
                        p_cost_type => p_ct, p_unit => k.unit_id, p_legal_ref => '§ 4 Abs. 2 und § 12 Abs. 1 HeizkostenV',
                        p_consequence => 'Kürzungsrecht des Mieters auf den Kostenanteil (§ 12 Abs. 1 HeizkostenV, Satz aus dem Rechtsparameter heating.cut_not_consumption_based_pct)');
                ELSE
                    PERFORM immo_p1_finding_add(p_sid, 'heating', 'HEATING-ESTIMATED-UNIT', 'warning',
                        v_label || ': Für die Einheit ' || COALESCE(k.unit_label, k.unit_id::text) || ' fehlt der Verbrauch (Geräteausfall); geschätzt nach ' || CASE WHEN v_pmeth = 'prior_year' THEN 'Vergleichszeitraum' ELSE 'Vergleichsräumen' END,
                        p_cost_type => p_ct, p_unit => k.unit_id, p_amount => k.cq, p_params => jsonb_build_object('method', v_pmeth), p_legal_ref => '§ 9a Abs. 1 HeizkostenV',
                        p_consequence => 'Die Schätzung ist im Ausdruck zu kennzeichnen');
                END IF;
                v_est := v_est || jsonb_build_object('unit_id', k.unit_id, 'qty', k.cq);
            END LOOP;
            -- Nutzerwechsel ohne Zwischenablesung (§ 9b)
            FOR k IN SELECT DISTINCT x.unit_id, x.unit_label FROM jsonb_to_recordset(v_mem) AS x(unit_id integer, unit_label text, nuse integer, np integer, exact boolean) WHERE x.nuse > 1 AND x.np > 0 AND NOT COALESCE(x.exact, false) LOOP
                PERFORM immo_p1_finding_add(p_sid, 'heating', 'HEATING-NO-INTERIM-READING', 'warning',
                    v_label || ': Beim Nutzerwechsel der Einheit ' || COALESCE(k.unit_label, k.unit_id::text) || ' fehlt die Zwischenablesung; der Verbrauch wird '
                    || CASE WHEN p_kind = 'heating' THEN 'nach Gradtagszahlen' ELSE 'nach Zeit' END || ' aufgeteilt',
                    p_cost_type => p_ct, p_unit => k.unit_id, p_legal_ref => '§ 9b HeizkostenV', p_consequence => 'Aufteilung nach Gradtagszahlen (Heizung) bzw. Zeit (Warmwasser) statt nach Ablesung');
            END LOOP;
            IF v_sumc = 0 THEN
                PERFORM immo_p1_finding_add(p_sid, 'heating', 'HEATING-NO-CONSUMPTION', 'warning', v_label || ': Im Zeitraum wurde kein Verbrauch erfasst; der Verbrauchsanteil wurde nach Fläche verteilt',
                    p_cost_type => p_ct, p_legal_ref => '§ 7 HeizkostenV');
            END IF;
        END IF;

        v_modes := array_append(v_modes, v_mode || COALESCE(':' || v_why, ''));
        -- Beträge der Teile
        IF v_mode = 'area' THEN v_ba := g.amount; v_ca := 0;
        ELSE
            v_ba := round(g.amount * (1 - v_c), v_scale); v_ca := g.amount - v_ba;
            IF v_sumc = 0 THEN v_ba := g.amount; v_ca := 0; END IF;
        END IF;
        SELECT jsonb_agg(m || jsonb_build_object('cq', COALESCE(m -> 'cq', '0'::jsonb)) ORDER BY ord) INTO v_mem FROM jsonb_array_elements(v_mem) WITH ORDINALITY AS mm(m, ord);

        v_res := immo_p1_heat_emit(p_sid, p_ct, v_mem, v_ba, v_role_b, 'base', v_label || CASE WHEN g.name IS NOT NULL AND v_use_groups THEN ' (Nutzergruppe ' || g.name || ')' ELSE '' END,
                                   v_tden, v_tb, v_scale, v_comp, v_metric_unit, v_metric_name || ' mal Zeit',
                                   CASE WHEN v_mode = 'area' AND v_why IS NOT NULL THEN ' [nach Fläche: ' || CASE v_why WHEN 'no_device' THEN 'keine Erfassungsgeräte' WHEN 'estimate_limit' THEN 'Schätzung über der Grenze'
                                        WHEN 'exemption' THEN 'Ausnahme § 11' WHEN 'replica' THEN 'nachgestellte Praxis' WHEN 'mixed_devices' THEN 'gemischte Erfassungsarten' ELSE v_why END || ']' END);
        v_assigned := v_assigned + (v_res ->> 'assigned')::numeric;
        v_prices := v_prices || jsonb_build_object('gkey', g.gkey, 'part', 'base', 'price', v_res -> 'price', 'key_total', v_res -> 'key_total', 'amount', v_ba, 'unit', v_metric_unit);
        IF v_ca <> 0 THEN
            SELECT min(x.uc) INTO v_cons_unit FROM jsonb_to_recordset(v_mem) AS x(uc text, np integer) WHERE x.np > 0;
            v_res := immo_p1_heat_emit(p_sid, p_ct, v_mem, v_ca, v_role_c, 'cons', v_label || CASE WHEN g.name IS NOT NULL AND v_use_groups THEN ' (Nutzergruppe ' || g.name || ')' ELSE '' END,
                                       v_tden, v_tb, v_scale, v_comp, v_cons_unit, 'Verbrauch');
            v_assigned := v_assigned + (v_res ->> 'assigned')::numeric;
            v_prices := v_prices || jsonb_build_object('gkey', g.gkey, 'part', 'consumption', 'price', v_res -> 'price', 'key_total', v_res -> 'key_total', 'amount', v_ca, 'unit', v_cons_unit);
        END IF;

        -- Kürzungsrecht und Befunde der nicht verbrauchsabhängigen Verteilung
        IF v_mode = 'area' AND v_why IN ('replica', 'no_device', 'share_missing', 'mixed_devices') THEN
            PERFORM immo_p1_finding_add(p_sid, 'heating',
                CASE WHEN v_why = 'no_device' AND v_use_groups THEN 'HEATING-GROUP-NO-DEVICES' ELSE 'HEATING-NOT-CONSUMPTION-BASED' END,
                'warning',
                v_label || ': Die Kosten' || CASE WHEN v_use_groups THEN ' der Nutzergruppe ' || COALESCE(g.name, g.gkey) ELSE '' END || ' werden nach Fläche statt nach erfasstem Verbrauch verteilt ('
                || CASE v_why WHEN 'replica' THEN 'nachgestellte frühere Praxis' WHEN 'no_device' THEN 'keine Erfassungsgeräte' WHEN 'mixed_devices' THEN 'gemischte Erfassungsarten' ELSE 'Verbrauchsanteil fehlt' END || ')',
                p_cost_type => p_ct, p_amount => g.amount, p_params => jsonb_build_object('reason', v_why, 'group', g.gkey, 'profile', v_profile), p_legal_ref => '§§ 7, 8 und 12 HeizkostenV',
                p_consequence => 'Kürzungsrecht des Mieters auf seinen Kostenanteil (§ 12 Abs. 1 HeizkostenV, Satz aus dem Rechtsparameter heating.cut_not_consumption_based_pct)');
            v_cut15 := v_cut15 || (SELECT COALESCE(jsonb_agg(x.tid), '[]'::jsonb) FROM jsonb_to_recordset(v_mem) AS x(tid integer, ll boolean) WHERE NOT x.ll);
        ELSIF v_mode = 'consumption' THEN
            v_cut15 := v_cut15 || (SELECT COALESCE(jsonb_agg(x.tid), '[]'::jsonb) FROM jsonb_to_recordset(v_mem) AS x(tid integer, ll boolean, np integer) WHERE NOT x.ll AND x.np = 0);
        END IF;
    END LOOP;
    RETURN jsonb_build_object('mode', COALESCE((SELECT m FROM unnest(v_modes) m WHERE m NOT LIKE 'consumption%' LIMIT 1), 'consumption'), 'reason', v_why, 'modes', to_jsonb(v_modes), 'share_pct', v_pct, 'assigned', v_assigned, 'groups', v_gdone, 'cut15', v_cut15, 'prices', v_prices,
                              'estimated_units', v_est, 'metric', v_metric, 'forced', v_force);
END
$$;

-- Brennstoffkosten nach Verbrauch bei Lagerbrennstoffen (§ 7 Abs. 2: Anfangsbestand plus Zukäufe minus Endbestand).
-- Die Kosten der Lieferungen aus Schritt 4 werden durch Verbrauch mal mittlerem Preis (Anfangsbestand zum letzten Einkaufspreis vor dem Zeitraum, Zukäufe) ersetzt.
CREATE OR REPLACE FUNCTION immo_p1_heat_stock_adjust(p_sid integer) RETURNS integer LANGUAGE plpgsql AS $$
DECLARE
    s settlements_immo%ROWTYPE; c record; pt record; v_n integer := 0;
    v_qd numeric; v_ad numeric; v_c jsonb; v_qc numeric; v_q0 numeric; v_p0 numeric; v_avg numeric; v_cost numeric; v_ratio numeric; v_delta numeric; v_items jsonb;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_sid;
    FOR c IN SELECT t.* FROM settlement_cost_totals_immo t WHERE t.settlement_id = p_sid AND immo_p1_is_heating_cost_type(t.cost_type_code) AND COALESCE(t.gross_total, 0) <> 0 LOOP
        FOR pt IN SELECT DISTINCT (e ->> 'source_point_id')::integer AS pid
                    FROM jsonb_array_elements(COALESCE(c.source_items, '[]'::jsonb)) e
                   WHERE (e ->> 'source_point_id') IS NOT NULL AND COALESCE(e ->> 'item_type', '') <> 'stock_adjustment'
                     AND EXISTS (SELECT 1 FROM meter_points_immo mp WHERE mp.id = (e ->> 'source_point_id')::integer AND mp.measure_mode_code = 'stock') LOOP
            SELECT sum((e ->> 'quantity')::numeric), sum((e ->> 'amount')::numeric) INTO v_qd, v_ad
              FROM jsonb_array_elements(c.source_items) e WHERE (e ->> 'source_point_id')::integer = pt.pid AND (e ->> 'quantity') IS NOT NULL;
            v_c := immo_point_consumption(pt.pid, s.period_from, s.period_to, jsonb_build_object('profile', COALESCE(s.calc_profile_code, 'legal')));
            v_qc := (v_c ->> 'quantity')::numeric;
            IF v_qc IS NULL OR COALESCE(v_qd, 0) = 0 THEN CONTINUE; END IF;
            SELECT m.value INTO v_q0 FROM meter_readings_immo m WHERE m.meter_point_id = pt.pid AND m.quality_code <> 'rejected' AND m.value IS NOT NULL
               AND m.reading_date <= s.period_from - 1 ORDER BY m.reading_date DESC, m.id DESC LIMIT 1;
            SELECT (CASE WHEN COALESCE(s.costs_gross, true) THEN COALESCE(ci.amount_gross, ci.amount_net) ELSE COALESCE(ci.amount_net, ci.amount_gross) END) / NULLIF(ci.quantity, 0) INTO v_p0
              FROM cost_items_immo ci JOIN cost_item_statuses_immo st ON st.code = ci.status_code AND st.counts_in_settlement
             WHERE ci.source_point_id = pt.pid AND ci.quantity > 0 AND COALESCE(ci.invoice_date, ci.period_to) < s.period_from ORDER BY COALESCE(ci.invoice_date, ci.period_to) DESC, ci.id DESC LIMIT 1;
            v_q0 := COALESCE(v_q0, 0);
            v_p0 := COALESCE(v_p0, v_ad / v_qd);
            v_avg := (v_q0 * v_p0 + v_ad) / (v_q0 + v_qd);
            v_cost := round(v_qc * v_avg, 2);
            v_delta := v_cost - v_ad;
            v_ratio := CASE WHEN COALESCE(c.gross_total, 0) <> 0 THEN COALESCE(c.net_total, c.gross_total) / c.gross_total ELSE 1 END;
            v_items := COALESCE(c.source_items, '[]'::jsonb) || jsonb_build_object('item_type', 'stock_adjustment', 'point_id', pt.pid, 'opening_qty', v_q0, 'opening_price', round(v_p0, 6),
                       'purchases_qty', v_qd, 'purchases_amount', v_ad, 'consumed_qty', v_qc, 'average_price', round(v_avg, 6), 'consumed_cost', v_cost);
            UPDATE settlement_cost_totals_immo SET gross_total = gross_total + v_delta, net_total = COALESCE(net_total, gross_total) + v_delta * v_ratio, allocable_total = allocable_total + v_delta,
                   source_items = v_items WHERE id = c.id;
            c.source_items := v_items;
            PERFORM immo_p1_finding_add(p_sid, 'heating', 'HEATING-FUEL-STOCK-ADJUSTED', 'info',
                'Brennstoffkosten ' || c.cost_type_code || ' nach Verbrauch: ' || immo_p1_fmt(v_qc, 2) || ' Einheiten mal ' || immo_p1_fmt(v_avg, 4) || ' EUR statt Einkäufe von ' || immo_p1_fmt(v_ad, 2) || ' EUR',
                p_cost_type => c.cost_type_code, p_point => pt.pid, p_amount => v_cost, p_params => jsonb_build_object('opening_qty', v_q0, 'purchases_qty', v_qd, 'consumed_qty', v_qc),
                p_legal_ref => '§ 7 Abs. 2 HeizkostenV');
            v_n := v_n + 1;
        END LOOP;
    END LOOP;
    RETURN v_n;
END
$$;

-- Schritt 5: Heiz- und Warmwasserkosten nach HeizkostenV trennen (§ 9) und auf die Mieterzeilen verteilen (§§ 7, 8, 9a, 9b, 11, 12)
CREATE OR REPLACE FUNCTION immo_p1_step_heating(p_settlement_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s         settlements_immo%ROWTYPE;
    cfg       heating_configs_immo%ROWTYPE;
    tr        cost_transfers_immo%ROWTYPE;
    v_profile text; v_applies boolean; v_exempt boolean;
    r         record; t record;
    v_pool_types text[] := '{}'; v_pool numeric := 0; v_heat_direct numeric := 0; v_hw_direct numeric := 0;
    v_src     jsonb := '[]'::jsonb;
    v_split   jsonb := NULL; v_ww_pool numeric := 0;
    v_ct_h    text; v_ct_w text;
    v_h       numeric; v_w numeric;
    res_h     jsonb; res_w jsonb;
    v_hwc     boolean; v_n integer := 0;
    v_cut15   jsonb; v_pct15 numeric; v_pct3 numeric; v_remote boolean := false; v_info boolean := false; v_deadline date;
    v_hw_total numeric; v_b15 numeric; v_amt numeric; v_hp_dl date;
    v_calc    jsonb;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_settlement_id;
    v_profile := COALESCE(s.calc_profile_code, 'legal');
    v_applies := immo_p1_heating_applies(p_settlement_id);
    cfg := immo_p1_heat_cfg(p_settlement_id);
    v_exempt := cfg.id IS NOT NULL AND immo_p1_heat_exempt11(cfg.exemption_code);

    -- Heizkostenarten mit unverteilten Kosten (CO2-Kosten gehören dem Schritt 6)
    IF cfg.id IS NULL THEN
        FOR r IN SELECT c.cost_type_code, c.allocable_total FROM settlement_cost_totals_immo c JOIN cost_types_immo ct ON ct.code = c.cost_type_code
                  WHERE c.settlement_id = p_settlement_id AND immo_p1_is_heating_cost_type(c.cost_type_code) AND COALESCE(c.allocable_total, 0) <> 0 AND c.tenant_total IS NULL
                    AND COALESCE(ct.heating_role_code, '') <> 'co2_levy' AND ct.billing_mode_code <> 'info_only' LOOP
            v_n := v_n + 1;
            PERFORM immo_p1_finding_add(p_settlement_id, 'heating', 'HEATING-NOT-DISTRIBUTED', 'blocking',
                'Heizkosten sind nicht nach HeizkostenV verteilt: Für den Abrechnungskreis gibt es keine Heizungskonfiguration (Kostenart ' || r.cost_type_code || ', ' || r.allocable_total || ' EUR)',
                p_cost_type => r.cost_type_code, p_amount => r.allocable_total, p_legal_ref => '§§ 7 bis 9b HeizkostenV',
                p_consequence => 'Heizungskonfiguration (Anlage, Verbrauchsanteil, Warmwasser) anlegen und neu berechnen');
        END LOOP;
        RETURN jsonb_build_object('step', 'heating', 'implemented', true, 'applies', v_applies, 'config', false, 'cost_types_pending', v_n);
    END IF;
    IF NOT v_applies AND NOT v_exempt THEN
        RETURN jsonb_build_object('step', 'heating', 'implemented', true, 'applies', false, 'config', true, 'skipped', 'HeizkostenV nicht anwendbar');
    END IF;

    PERFORM immo_p1_heat_stock_adjust(p_settlement_id);

    SELECT COALESCE(jsonb_agg(jsonb_build_object('cost_type', c.cost_type_code, 'amount', c.allocable_total,
                'pooled', (ct.pool_cost_type_code IS NOT NULL OR EXISTS (SELECT 1 FROM cost_types_immo k WHERE k.pool_cost_type_code = ct.code)),
                'hot_water_direct', (COALESCE(ct.heating_role_code, '') = 'hot_water_energy')) ORDER BY c.cost_type_code), '[]'::jsonb)
      INTO v_src
      FROM settlement_cost_totals_immo c JOIN cost_types_immo ct ON ct.code = c.cost_type_code
     WHERE c.settlement_id = p_settlement_id AND immo_p1_is_heating_cost_type(c.cost_type_code) AND COALESCE(c.allocable_total, 0) <> 0 AND c.tenant_total IS NULL
       AND COALESCE(ct.heating_role_code, '') <> 'co2_levy' AND ct.billing_mode_code <> 'info_only';
    SELECT COALESCE(array_agg(h.cost_type) FILTER (WHERE h.pooled AND NOT h.hot_water_direct), '{}'),
           COALESCE(sum(h.amount) FILTER (WHERE h.pooled AND NOT h.hot_water_direct), 0),
           COALESCE(sum(h.amount) FILTER (WHERE NOT h.pooled AND NOT h.hot_water_direct), 0),
           COALESCE(sum(h.amount) FILTER (WHERE h.hot_water_direct), 0)
      INTO v_pool_types, v_pool, v_heat_direct, v_hw_direct
      FROM jsonb_to_recordset(v_src) AS h(cost_type text, amount numeric, pooled boolean, hot_water_direct boolean);
    IF v_src = '[]'::jsonb THEN
        RETURN jsonb_build_object('step', 'heating', 'implemented', true, 'applies', v_applies, 'config', true, 'cost_types', 0);
    END IF;

    -- Kostenübertrag (Verfahren der Trennung) des Pools
    SELECT x.* INTO tr FROM cost_transfers_immo x
     WHERE x.valid_from <= s.period_to AND (x.valid_to IS NULL OR x.valid_to >= s.period_from)
       AND (x.billing_group_id = s.billing_group_id OR x.building_id IN (SELECT b.building_id FROM immo_p1_group_buildings(s.billing_group_id, s.period_from, s.period_to) b)
            OR x.plot_id IN (SELECT p.plot_id FROM immo_p1_group_plots(s.billing_group_id, s.period_from, s.period_to) p))
       AND (x.from_cost_type_code = ANY (v_pool_types) OR EXISTS (SELECT 1 FROM cost_types_immo k WHERE k.pool_cost_type_code = x.from_cost_type_code AND k.code = ANY (v_pool_types)))
     ORDER BY x.sort, x.id LIMIT 1;
    v_hwc := COALESCE(cfg.hw_connected, false) OR tr.id IS NOT NULL;
    v_ct_h := COALESCE(tr.remainder_cost_type_code,
                       (SELECT ct.code FROM cost_types_immo ct WHERE ct.parent_code IS NULL AND ct.settlement_kind_code = 'heating' AND ct.betrkv_no = 4 AND ct.heating_role_code IS NULL AND ct.active ORDER BY ct.sort LIMIT 1));
    v_ct_w := COALESCE(tr.to_cost_type_code,
                       (SELECT ct.code FROM cost_types_immo ct WHERE ct.parent_code IS NULL AND ct.settlement_kind_code = 'heating' AND ct.betrkv_no = 5 AND ct.active ORDER BY ct.sort LIMIT 1));
    IF v_ct_h IS NULL OR (v_ct_w IS NULL AND (v_hwc OR v_hw_direct <> 0)) THEN
        PERFORM immo_raise('no_rule', 'Für die Verteilung der Heizkosten fehlt die Kostenart Heizung oder Warmwasser', jsonb_build_object('heating', v_ct_h, 'hot_water', v_ct_w));
    END IF;

    -- Trennung nach § 9 bei verbundener Anlage
    IF v_hwc AND v_pool <> 0 THEN
        v_split := immo_p1_heat_split(p_settlement_id, cfg, v_pool, v_pool_types, tr);
        IF (v_split ->> 'share') IS NOT NULL THEN v_ww_pool := (v_split ->> 'ww_amount')::numeric; END IF;
    END IF;
    v_h := v_pool - v_ww_pool + v_heat_direct;
    v_w := v_ww_pool + v_hw_direct;

    -- Ergebniszeilen der Kostensummen anlegen
    FOR r IN SELECT x.ct FROM (VALUES (v_ct_h), (v_ct_w)) x(ct) WHERE x.ct IS NOT NULL LOOP
        IF NOT EXISTS (SELECT 1 FROM settlement_cost_totals_immo c WHERE c.settlement_id = p_settlement_id AND c.cost_type_code = r.ct) THEN
            INSERT INTO settlement_cost_totals_immo (settlement_id, cost_type_code, gross_total, net_total, non_allocable_total, allocable_total, item_count, sort)
            SELECT p_settlement_id, r.ct, 0, 0, 0, 0, 0, ct.sort FROM cost_types_immo ct WHERE ct.code = r.ct;
        END IF;
    END LOOP;

    IF v_h <> 0 THEN res_h := immo_p1_heat_bucket(p_settlement_id, 'heating', v_ct_h, v_h, cfg); END IF;
    IF v_w <> 0 THEN res_w := immo_p1_heat_bucket(p_settlement_id, 'hot_water', v_ct_w, v_w, cfg); END IF;

    -- Kürzungsrecht nach § 12 Abs. 1: 15 Prozent bei nicht verbrauchsabhängiger Abrechnung, 3 Prozent ohne Fernablesbarkeit oder Verbrauchsinformation
    v_pct15 := immo_p1_legal_num('heating.cut_not_consumption_based_pct', s.period_to, s.owner_id);
    v_pct3 := immo_p1_legal_num('heating.cut_no_remote_reading_pct', s.period_to, s.owner_id);
    IF NOT COALESCE(cfg.remote_readable_complete, true) THEN
        v_deadline := COALESCE(cfg.remote_retrofit_by, immo_legal_date('heating.remote_retrofit_deadline', 'DE', s.period_to, '', s.owner_id));
        v_remote := v_deadline IS NOT NULL AND s.period_to > v_deadline;
        IF v_remote THEN
            PERFORM immo_p1_finding_add(p_settlement_id, 'heating', 'HEATING-REMOTE-READ-MISSING', 'warning',
                'Die Ausstattung zur Verbrauchserfassung ist nicht vollständig fernablesbar; die Frist zur Nachrüstung (' || v_deadline || ') ist abgelaufen',
                p_params => jsonb_build_object('deadline', v_deadline), p_legal_ref => '§ 5 Abs. 2 und § 12 Abs. 1 HeizkostenV',
                p_consequence => 'Kürzungsrecht des Mieters von ' || immo_p1_fmt(v_pct3, 0) || ' Prozent auf den Kostenanteil');
        END IF;
    END IF;
    IF COALESCE(cfg.consumption_info_required, false) AND COALESCE(cfg.extra ->> 'consumption_info_provided', '') = 'false' THEN
        v_info := true;
        PERFORM immo_p1_finding_add(p_settlement_id, 'heating', 'CONSUMPTION-INFO-MISSING', 'warning', 'Die monatliche Verbrauchsinformation wurde nicht oder nicht vollständig mitgeteilt',
            p_legal_ref => '§ 6a und § 12 Abs. 1 HeizkostenV', p_consequence => 'Kürzungsrecht des Mieters von ' || immo_p1_fmt(v_pct3, 0) || ' Prozent auf den Kostenanteil');
    END IF;
    FOR t IN SELECT st.id, st.unit_id, st.contract_id FROM settlement_tenants_immo st JOIN recipient_kinds_immo rk ON rk.code = st.recipient_kind_code
              WHERE st.settlement_id = p_settlement_id AND NOT rk.is_landlord_side ORDER BY st.id LOOP
        SELECT COALESCE(sum(l.amount), 0) INTO v_hw_total FROM settlement_lines_immo l
         WHERE l.settlement_tenant_id = t.id AND l.cost_type_code IN (v_ct_h, COALESCE(v_ct_w, v_ct_h)) AND l.line_kind_code <> 'heating_cut';
        v_b15 := 0;
        IF res_h IS NOT NULL AND (res_h -> 'cut15') @> to_jsonb(t.id) THEN
            v_b15 := v_b15 + COALESCE((SELECT sum(l.amount) FROM settlement_lines_immo l WHERE l.settlement_tenant_id = t.id AND l.cost_type_code = v_ct_h AND l.line_kind_code <> 'heating_cut'), 0);
        END IF;
        IF res_w IS NOT NULL AND (res_w -> 'cut15') @> to_jsonb(t.id) THEN
            v_b15 := v_b15 + COALESCE((SELECT sum(l.amount) FROM settlement_lines_immo l WHERE l.settlement_tenant_id = t.id AND l.cost_type_code = v_ct_w AND l.line_kind_code <> 'heating_cut'), 0);
        END IF;
        v_amt := round(v_b15 * v_pct15 / 100 + CASE WHEN v_remote OR v_info THEN v_hw_total * v_pct3 / 100 ELSE 0 END, 2);
        IF v_amt <> 0 THEN
            UPDATE settlement_tenants_immo SET cut_amount = v_amt, cut_pct = round(v_amt / NULLIF(v_hw_total, 0) * 100, 2) WHERE id = t.id;
            IF COALESCE(cfg.extra ->> 'apply_cut_in_statement', '') = 'true' THEN
                INSERT INTO settlement_lines_immo (settlement_id, settlement_tenant_id, cost_type_code, unit_id, contract_id, recipient_kind_code, line_kind_code, basis_amount, amount, explanation, sort, key_label, cost_type_label)
                SELECT p_settlement_id, st.id, v_ct_h, st.unit_id, st.contract_id, st.recipient_kind_code, 'heating_cut', v_hw_total, -v_amt,
                       'Kürzung nach § 12 HeizkostenV um ' || immo_p1_fmt(v_amt, 2) || ' EUR (' || immo_p1_fmt(v_amt / NULLIF(v_hw_total, 0) * 100, 2) || ' Prozent der Heiz- und Warmwasserkosten)', 900, 'Kürzung',
                       (SELECT ct.name FROM cost_types_immo ct WHERE ct.code = v_ct_h)
                  FROM settlement_tenants_immo st WHERE st.id = t.id;
            END IF;
        END IF;
    END LOOP;

    -- Wärmepumpe ohne Verbrauchserfassung nach Ablauf der Frist
    v_hp_dl := immo_legal_date('heating.heat_pump_measurement_deadline', 'DE', s.period_to, '', s.owner_id);
    IF COALESCE((SELECT ht.is_heat_pump FROM heating_types_immo ht WHERE ht.code = cfg.heating_type_code), false) AND v_hp_dl IS NOT NULL AND s.period_to > v_hp_dl
       AND res_h IS NOT NULL AND jsonb_exists(res_h -> 'modes', 'area:no_device') THEN
        PERFORM immo_p1_finding_add(p_settlement_id, 'heating', 'HEAT-PUMP-NO-MEASUREMENT', 'warning', 'Die Wärmepumpe hat keine Verbrauchserfassung der Nutzer; die Frist (' || v_hp_dl || ') ist abgelaufen',
            p_params => jsonb_build_object('deadline', v_hp_dl), p_legal_ref => '§ 12 Abs. 3 HeizkostenV', p_consequence => 'Kürzungsrecht des Mieters (§ 12 Abs. 1 HeizkostenV, Satz aus dem Rechtsparameter)');
    END IF;
    -- Wohnen und Gewerbe an derselben Heizung ohne Nutzergruppen
    IF NOT COALESCE(cfg.user_groups_separate, false) AND (res_h IS NULL OR jsonb_array_length(COALESCE(res_h -> 'groups', '[]'::jsonb)) <= 1)
       AND EXISTS (SELECT 1 FROM settlement_tenants_immo st WHERE st.settlement_id = p_settlement_id AND immo_p1_usage_class(st.contract_id) IN ('commercial'))
       AND EXISTS (SELECT 1 FROM settlement_tenants_immo st WHERE st.settlement_id = p_settlement_id AND immo_p1_usage_class(st.contract_id) IN ('residential', 'mixed')) THEN
        PERFORM immo_p1_finding_add(p_settlement_id, 'heating', 'USER-GROUPS-MISSING', 'info', 'Wohnen und Gewerbe hängen an derselben Heizung ohne getrennte Vorerfassung (Nutzergruppen)',
            p_legal_ref => '§ 5 Abs. 7 HeizkostenV', p_consequence => 'Prüfen, ob Nutzergruppen mit Gruppenzähler einzurichten sind');
    END IF;

    -- Kostensummen: Quellkostenarten und Ergebniskostenarten
    v_calc := jsonb_build_object('item_type', 'heating_calc', 'pool', v_pool, 'pool_cost_types', to_jsonb(v_pool_types), 'heat_direct', v_heat_direct, 'hot_water_direct', v_hw_direct,
              'split', v_split, 'heating_amount', v_h, 'hot_water_amount', v_w, 'sources', v_src, 'profile', v_profile, 'transfer_id', tr.id);
    UPDATE settlement_cost_totals_immo c SET pre_deduction_total = 0, adjusted_total = c.allocable_total, landlord_total = 0, tenant_total = 0,
           key_text = 'Übertrag in ' || COALESCE(v_ct_h, '') || CASE WHEN v_ct_w IS NOT NULL THEN ' und ' || v_ct_w ELSE '' END
     WHERE c.settlement_id = p_settlement_id AND c.cost_type_code IN (SELECT h.cost_type FROM jsonb_to_recordset(v_src) AS h(cost_type text)) AND c.cost_type_code NOT IN (v_ct_h, COALESCE(v_ct_w, v_ct_h));
    IF v_h <> 0 OR EXISTS (SELECT 1 FROM settlement_cost_totals_immo c WHERE c.settlement_id = p_settlement_id AND c.cost_type_code = v_ct_h AND c.tenant_total IS NULL) THEN
        UPDATE settlement_cost_totals_immo SET allocable_total = v_h,
               source_items = COALESCE(source_items, '[]'::jsonb) || (v_calc || jsonb_build_object('kind', 'heating', 'result', res_h))
         WHERE settlement_id = p_settlement_id AND cost_type_code = v_ct_h;
        PERFORM immo_p1_totals_update(p_settlement_id, v_ct_h);
    END IF;
    IF v_ct_w IS NOT NULL THEN
        UPDATE settlement_cost_totals_immo SET allocable_total = v_w,
               source_items = COALESCE(source_items, '[]'::jsonb) || (v_calc || jsonb_build_object('kind', 'hot_water', 'result', res_w))
         WHERE settlement_id = p_settlement_id AND cost_type_code = v_ct_w;
        PERFORM immo_p1_totals_update(p_settlement_id, v_ct_w);
    END IF;
    RETURN jsonb_build_object('step', 'heating', 'implemented', true, 'applies', v_applies, 'config', true, 'config_id', cfg.id, 'exemption', v_exempt,
        'pool', v_pool, 'hot_water_split', v_split, 'heating_cost_type', v_ct_h, 'hot_water_cost_type', v_ct_w, 'heating_amount', v_h, 'hot_water_amount', v_w,
        'heating', res_h, 'hot_water', res_w);
END
$$;

-- Prüfregeln der Heiz- und Warmwasserkosten: geben die Befunde des Rechenwegs zum Regelcode zurück
CREATE OR REPLACE FUNCTION immo_rule_estimate_area_over_limit(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'ESTIMATE-AREA-OVER-LIMIT'); END
$$;
COMMENT ON FUNCTION immo_rule_estimate_area_over_limit(bigint, jsonb) IS 'Prüfregel ESTIMATE-AREA-OVER-LIMIT: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode';
CREATE OR REPLACE FUNCTION immo_rule_heating_not_consumption_based(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'HEATING-NOT-CONSUMPTION-BASED'); END
$$;
COMMENT ON FUNCTION immo_rule_heating_not_consumption_based(bigint, jsonb) IS 'Prüfregel HEATING-NOT-CONSUMPTION-BASED: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode';
CREATE OR REPLACE FUNCTION immo_rule_heating_share_out_of_range(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'HEATING-SHARE-OUT-OF-RANGE'); END
$$;
COMMENT ON FUNCTION immo_rule_heating_share_out_of_range(bigint, jsonb) IS 'Prüfregel HEATING-SHARE-OUT-OF-RANGE: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode';
CREATE OR REPLACE FUNCTION immo_rule_heating_70pct_required(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'HEATING-70PCT-REQUIRED'); END
$$;
COMMENT ON FUNCTION immo_rule_heating_70pct_required(bigint, jsonb) IS 'Prüfregel HEATING-70PCT-REQUIRED: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode';
CREATE OR REPLACE FUNCTION immo_rule_hotwater_split_missing(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'HOTWATER-SPLIT-MISSING'); END
$$;
COMMENT ON FUNCTION immo_rule_hotwater_split_missing(bigint, jsonb) IS 'Prüfregel HOTWATER-SPLIT-MISSING: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode';
CREATE OR REPLACE FUNCTION immo_rule_heating_no_interim_reading(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'HEATING-NO-INTERIM-READING'); END
$$;
COMMENT ON FUNCTION immo_rule_heating_no_interim_reading(bigint, jsonb) IS 'Prüfregel HEATING-NO-INTERIM-READING: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode';
CREATE OR REPLACE FUNCTION immo_rule_consumption_info_missing(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'CONSUMPTION-INFO-MISSING'); END
$$;
COMMENT ON FUNCTION immo_rule_consumption_info_missing(bigint, jsonb) IS 'Prüfregel CONSUMPTION-INFO-MISSING: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode';
CREATE OR REPLACE FUNCTION immo_rule_heat_pump_no_measurement(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'HEAT-PUMP-NO-MEASUREMENT'); END
$$;
COMMENT ON FUNCTION immo_rule_heat_pump_no_measurement(bigint, jsonb) IS 'Prüfregel HEAT-PUMP-NO-MEASUREMENT: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode';
CREATE OR REPLACE FUNCTION immo_rule_user_groups_missing(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN RETURN immo_p1_rule_findings(p_entity_id, 'USER-GROUPS-MISSING'); END
$$;
COMMENT ON FUNCTION immo_rule_user_groups_missing(bigint, jsonb) IS 'Prüfregel USER-GROUPS-MISSING: liefert die Befunde des Rechenwegs der Abrechnung zu diesem Regelcode';
COMMENT ON FUNCTION immo_p1_heat_cfg(integer) IS 'Heizungskonfiguration der Abrechnung (Anlage des Gebäudes, gültig im Zeitraum)';
COMMENT ON FUNCTION immo_p1_heat_exempt11(text) IS 'Ausnahme nach § 11 HeizkostenV: Prüft, ob der Ausnahmecode die Pflicht zur verbrauchsabhängigen Abrechnung aufhebt';
COMMENT ON FUNCTION immo_p1_degree_weight(date, date, date, integer) IS 'Gradtagsgewicht eines Zeitraums für die Aufteilung ohne Zwischenablesung (§ 9b Abs. 2 HeizkostenV)';
COMMENT ON FUNCTION immo_p1_heat_stock_adjust(integer) IS 'Bestandsausgleich bei Öl und Pellets: Verbrauch = Anfangsbestand + Zukauf - Endbestand, bewertet zum Preis';
COMMENT ON FUNCTION immo_p1_step_heating(integer) IS 'Schritt 5 der Abrechnung: Heiz- und Warmwasserkosten nach HeizkostenV (§§ 7 bis 9b, 12), schreibt Zeilen, Kürzungen, Befunde und Rechenweg';
COMMENT ON FUNCTION immo_p1_heat_point_total(integer, integer) IS 'Hilfsfunktion der Heiz- und Warmwasserabrechnung (Schritt 5), siehe immo_p1_step_heating';
COMMENT ON FUNCTION immo_p1_heat_fuel_energy(integer, heating_configs_immo, text[]) IS 'Hilfsfunktion der Heiz- und Warmwasserabrechnung (Schritt 5), siehe immo_p1_step_heating';
COMMENT ON FUNCTION immo_p1_heat_split(integer, heating_configs_immo, numeric, text[], cost_transfers_immo) IS 'Hilfsfunktion der Heiz- und Warmwasserabrechnung (Schritt 5), siehe immo_p1_step_heating';
COMMENT ON FUNCTION immo_p1_heat_cons(integer, text, text) IS 'Hilfsfunktion der Heiz- und Warmwasserabrechnung (Schritt 5), siehe immo_p1_step_heating';
COMMENT ON FUNCTION immo_p1_heat_emit(integer, text, jsonb, numeric, text, text, text, numeric, text, integer, boolean, text, text, text) IS 'Hilfsfunktion der Heiz- und Warmwasserabrechnung (Schritt 5), siehe immo_p1_step_heating';
COMMENT ON FUNCTION immo_p1_heat_bucket(integer, text, text, numeric, heating_configs_immo) IS 'Hilfsfunktion der Heiz- und Warmwasserabrechnung (Schritt 5), siehe immo_p1_step_heating';
