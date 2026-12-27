-- P2c: Modernisierung (§§ 559 bis 559e BGB) und Anpassung der Vorauszahlung (§ 560 BGB)
--
-- * Der Umlagesatz (Parameter immo.559.rate_pct) gilt nach dem Tag der Ankündigung (Altfälle vor 2019: 11 Prozent), ebenso die Kappung
--   (3 beziehungsweise 2 Euro je m² in sechs Jahren, erst seit 2019). Fehlt für den Tag ein Parameter, gilt keine Kappung beziehungsweise
--   wird der Satz als fehlend gemeldet (Befund), nie ein Wert im Code ergänzt.
-- * § 559e (Heizungsersatz) liefert nur einen Vorschlag mit requires_legal_review (Entwurf 10, Formel nicht abschließend bestätigt).
-- * Der Härteeinwand (§ 559 Abs. 4 BGB) bleibt "nicht geprüft", bis der Mieter widerspricht; ein Einwand blockiert die Übernahme.

CREATE OR REPLACE FUNCTION immo_modernization_calc(p_modernization integer, p_unit integer, p_as_of date DEFAULT CURRENT_DATE, p_save boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_m       modernizations_immo%ROWTYPE;
    v_u       units_immo%ROWTYPE;
    v_b       buildings_immo%ROWTYPE;
    v_as_of   date := immo_p2_chk_date(COALESCE(p_as_of, CURRENT_DATE), 'as_of');
    v_region  text;
    v_law_on  date;
    v_contract integer;
    v_area    numeric;
    v_metric  numeric;
    v_total   numeric;
    v_costs   numeric;
    v_maint   numeric := 0;
    v_subsidy numeric;
    v_alloc   numeric;
    v_maint_u numeric;
    v_sub_u   numeric;
    v_elig    numeric;
    v_rate    numeric;
    v_rate_p  jsonb;
    v_annual  numeric;
    v_month   numeric;
    v_base    numeric;
    v_base_m2 numeric;
    v_cap_m2  numeric;
    v_cap_p   jsonb;
    v_low_th  numeric;
    v_prior   numeric := 0;
    v_cap_years numeric;
    v_cap_m   numeric;
    v_final   numeric;
    v_delay   integer := 0;
    v_ann     numeric;
    v_over    numeric;
    v_findings jsonb := '[]'::jsonb;
    v_review  boolean := false;
    v_proc    text;
    v_maxcost numeric;
    v_flat    numeric;
    v_block_y numeric;
    v_hardship text;
    v_res     jsonb;
    v_prev    modernization_allocations_immo%ROWTYPE;
    v_delay_m integer;
    v_over_th numeric;
BEGIN
    SELECT * INTO v_m FROM modernizations_immo WHERE id = p_modernization;
    IF NOT FOUND THEN PERFORM immo_raise('modernization_not_found', 'Modernisierung nicht gefunden', jsonb_build_object('modernization_id', p_modernization)); END IF;
    SELECT * INTO v_u FROM units_immo WHERE id = p_unit;
    IF NOT FOUND THEN PERFORM immo_raise('unit_not_found', 'Wohnung nicht gefunden', jsonb_build_object('unit_id', p_unit)); END IF;
    IF v_u.building_id IS DISTINCT FROM v_m.building_id THEN
        PERFORM immo_raise('param', 'Die Einheit gehört nicht zum Haus der Modernisierung', jsonb_build_object('unit_id', p_unit, 'building_id', v_m.building_id));
    END IF;
    SELECT * INTO v_b FROM buildings_immo WHERE id = v_m.building_id;
    v_region := COALESCE(v_b.municipality_code, 'DE');
    v_proc := v_m.procedure_code;
    -- Rechtsstand zum Ankündigungsdatum (Altfälle behalten ihren Satz), ohne Ankündigung zum Stichtag
    v_law_on := COALESCE(v_m.announced_on, v_as_of);

    SELECT o.contract_id INTO v_contract FROM contract_objects_immo o JOIN contracts_immo c ON c.id = o.contract_id AND c.status_code IN ('active', 'terminated')
     WHERE o.unit_id = p_unit AND o.object_role_code = 'main' AND o.valid_from <= v_as_of AND (o.valid_to IS NULL OR o.valid_to >= v_as_of)
     ORDER BY o.valid_from DESC LIMIT 1;
    v_area := COALESCE(immo_metric_value('living_area', v_as_of, p_unit), immo_metric_value('living_area_contract', v_as_of, p_unit));
    IF v_area IS NULL OR v_area <= 0 THEN
        PERFORM immo_raise('no_area', 'Für die Wohnung ist keine Wohnfläche erfasst', jsonb_build_object('unit_id', p_unit));
    END IF;

    -- Verteilungsmaßstab: Wert der Einheit durch Summe aller Einheiten des Hauses mit diesem Maßstab
    v_metric := immo_metric_value(COALESCE(v_m.allocation_metric_code, 'living_area'), v_as_of, p_unit);
    SELECT SUM(mt.value) INTO v_total FROM units_immo u2
      JOIN LATERAL (SELECT immo_metric_value(COALESCE(v_m.allocation_metric_code, 'living_area'), v_as_of, u2.id) AS value) mt ON true
     WHERE u2.building_id = v_m.building_id AND mt.value IS NOT NULL AND (u2.valid_to IS NULL OR u2.valid_to >= v_as_of);
    IF v_metric IS NULL OR v_total IS NULL OR v_total <= 0 THEN
        PERFORM immo_raise('no_metric', 'Für die Verteilung der Modernisierungskosten fehlt die Fläche der Wohnung oder des Hauses', jsonb_build_object('unit_id', p_unit, 'metric', v_m.allocation_metric_code));
    END IF;

    -- Kosten: Einzelbelege mit eigenem Instandhaltungsanteil, sonst die Gesamtangaben der Maßnahme
    SELECT SUM(mc.amount), SUM(mc.amount * COALESCE(mc.maintenance_share_pct, v_m.maintenance_share_pct, 0) / 100) INTO v_costs, v_maint FROM modernization_costs_immo mc WHERE mc.modernization_id = p_modernization;
    IF v_costs IS NULL THEN
        v_costs := v_m.total_cost;
        v_maint := COALESCE(v_m.maintenance_share_amount, COALESCE(v_costs, 0) * COALESCE(v_m.maintenance_share_pct, 0) / 100);
    END IF;
    IF v_costs IS NULL OR v_costs <= 0 THEN PERFORM immo_raise('no_costs', 'Für die Modernisierung sind keine Kosten erfasst', jsonb_build_object('modernization_id', p_modernization)); END IF;
    v_subsidy := COALESCE(v_m.subsidy_amount, 0) + COALESCE(v_m.third_party_amount, 0);
    v_alloc := v_costs * v_metric / v_total;
    v_sub_u := v_subsidy * v_metric / v_total;

    v_delay_m := immo_p4_preq('immo.559b.delay_months', v_law_on, NULL, v_region)::integer;
    v_over_th := immo_p4_preq('immo.559b.overrun_pct', v_law_on, NULL, v_region);

    IF v_proc = 'simplified' THEN
        -- § 559c: Kosten der Wohnung bis zur Obergrenze, Instandhaltung pauschal
        v_maxcost := immo_legal_num('immo.559c.max_cost', v_region, v_law_on);
        v_flat := COALESCE(immo_legal_num('immo.559c.flat_deduction_pct', v_region, v_law_on), 0);
        IF v_maxcost IS NOT NULL AND v_alloc > v_maxcost THEN
            v_findings := v_findings || jsonb_build_array(jsonb_build_object('code', 'simplified_cost_limit', 'severity', 'block',
                           'message', 'Die Kosten der Wohnung übersteigen die Obergrenze des vereinfachten Verfahrens (§ 559c BGB)'));
        END IF;
        v_block_y := COALESCE(immo_legal_num('immo.559c.block_years', v_region, v_law_on), 5);
        IF EXISTS (SELECT 1 FROM modernization_cap_entries_immo e WHERE e.contract_id = v_contract
                    AND e.valid_from > immo_p2_add_months(v_as_of, -(v_block_y * 12)::integer) AND e.valid_from <= v_as_of) THEN
            v_findings := v_findings || jsonb_build_array(jsonb_build_object('code', 'simplified_block_years', 'severity', 'warn',
                           'message', 'In den letzten ' || v_block_y || ' Jahren wurde bereits eine Modernisierung umgelegt (Sperre § 559c Abs. 4 BGB prüfen)'));
        END IF;
        v_maint_u := v_alloc * v_flat / 100;
    ELSIF v_proc = 'heating_559e' THEN
        v_flat := COALESCE(immo_legal_num('immo.559e.maintenance_deduction_pct', v_region, v_law_on), 0);
        v_maint_u := v_alloc * v_flat / 100;
        v_review := true;
        v_findings := v_findings || jsonb_build_array(jsonb_build_object('code', 'sec_559e_review', 'severity', 'warn',
                       'message', 'Heizungsersatz nach § 559e BGB: nur ein Vorschlag, rechtliche Prüfung erforderlich'));
    ELSE
        v_maint_u := COALESCE(v_maint, 0) * v_metric / v_total;
    END IF;
    v_elig := GREATEST(v_alloc - v_maint_u - v_sub_u, 0);

    IF v_proc = 'heating_559e' THEN
        v_rate := immo_legal_num('immo.559e.rate_pct', v_region, v_law_on);
    ELSE
        v_rate_p := immo_legal_param('immo.559.rate_pct', v_region, v_law_on, '', NULL, false);
        v_rate := immo_p2_pj_num(v_rate_p, 'value_numeric');
        IF NOT COALESCE((v_rate_p ->> 'found')::boolean, false) THEN
            v_findings := v_findings || jsonb_build_array(jsonb_build_object('code', 'rate_missing', 'severity', 'block',
                           'message', 'Für das Ankündigungsdatum ist kein Umlagesatz hinterlegt'));
        END IF;
    END IF;
    v_annual := v_elig * COALESCE(v_rate, 0) / 100;
    v_month := v_annual / 12;

    -- Kappung (§ 559 Abs. 3a BGB, § 559e Abs. 3): Ausgangsmiete je m² bestimmt den Satz; frühere Umlagen im Sechsjahreszeitraum werden angerechnet
    v_base := immo_p2_net_rent_on(v_contract, v_as_of);
    v_base_m2 := CASE WHEN v_base IS NOT NULL THEN v_base / v_area END;
    IF v_proc = 'heating_559e' THEN
        v_cap_p := immo_legal_param('immo.559e.cap_eur_m2', v_region, v_law_on, '', NULL, false);
        v_cap_m2 := CASE WHEN COALESCE((v_cap_p ->> 'found')::boolean, false) THEN immo_p2_pj_num(v_cap_p, 'value_numeric') END;
        v_cap_years := immo_legal_num('immo.559e.cap_years', v_region, v_law_on);
    ELSE
        v_low_th := immo_legal_num('immo.559.low_rent_threshold', v_region, v_law_on);
        v_cap_p := immo_legal_param(CASE WHEN v_base_m2 IS NOT NULL AND v_low_th IS NOT NULL AND v_base_m2 < v_low_th THEN 'immo.559.cap_eur_m2_low' ELSE 'immo.559.cap_eur_m2' END,
                                    v_region, v_law_on, '', NULL, false);
        v_cap_m2 := CASE WHEN COALESCE((v_cap_p ->> 'found')::boolean, false) THEN immo_p2_pj_num(v_cap_p, 'value_numeric') END;
        v_cap_years := immo_legal_num('immo.559.cap_years', v_region, v_law_on);
    END IF;
    -- Kappungsfrist nur nötig, wenn für den Rechtsstand eine Kappungsgrenze gilt; dann ohne versteckten Rückfallwert (fehlt der Parameter: IMMO_LEGAL_PARAM_MISSING)
    IF v_cap_m2 IS NOT NULL THEN v_cap_years := COALESCE(v_cap_years, immo_p4_preq('immo.559.cap_years', v_law_on, NULL, v_region)); END IF;
    v_prior := 0;
    IF v_contract IS NOT NULL AND v_cap_years IS NOT NULL THEN
        SELECT COALESCE(SUM(e.monthly_amount), 0) INTO v_prior FROM modernization_cap_entries_immo e
         WHERE e.contract_id = v_contract AND e.cap_kind_code = CASE WHEN v_proc = 'heating_559e' THEN 'sec_559e' ELSE 'sec_559_3a' END
           AND e.valid_from > immo_p2_add_months(v_as_of, -(v_cap_years * 12)::integer) AND e.valid_from <= v_as_of;
    END IF;
    IF v_cap_m2 IS NULL THEN
        v_cap_m := NULL; v_final := v_month;
        v_findings := v_findings || jsonb_build_array(jsonb_build_object('code', 'cap_not_applicable', 'severity', 'info', 'message', 'Für diesen Rechtsstand gilt keine Kappungsgrenze'));
    ELSE
        v_cap_m := GREATEST(v_cap_m2 * v_area - v_prior, 0);
        v_final := LEAST(v_month, v_cap_m);
    END IF;
    v_final := floor(v_final * 100) / 100;           -- nie über die Grenze hinaus

    -- Verzögerung des Wirksamwerdens (§ 559b Abs. 2 BGB): keine Ankündigung oder Überschreitung der angekündigten Miete um mehr als zehn Prozent
    SELECT * INTO v_prev FROM modernization_allocations_immo WHERE modernization_id = p_modernization AND unit_id = p_unit;
    v_ann := v_prev.announced_monthly_increase;
    IF v_m.announced_on IS NULL THEN
        v_delay := v_delay_m;
        v_findings := v_findings || jsonb_build_array(jsonb_build_object('code', 'announcement_missing', 'severity', 'warn',
                       'message', 'Keine Ankündigung erfasst: das Wirksamwerden verschiebt sich um ' || v_delay_m || ' Monate (§ 559b Abs. 2 BGB)'));
    ELSIF v_ann IS NOT NULL AND v_ann > 0 THEN
        v_over := (v_final / v_ann - 1) * 100;
        IF v_over > v_over_th THEN
            v_delay := v_delay_m;
            v_findings := v_findings || jsonb_build_array(jsonb_build_object('code', 'overrun', 'severity', 'warn',
                           'message', 'Die tatsächliche Erhöhung überschreitet die angekündigte um mehr als ' || v_over_th || ' Prozent: Verzögerung um ' || v_delay_m || ' Monate'));
        END IF;
    END IF;
    v_hardship := COALESCE(v_prev.hardship_status_code, 'not_checked');
    IF v_hardship IN ('raised_in_time', 'raised_late') THEN
        v_findings := v_findings || jsonb_build_array(jsonb_build_object('code', 'hardship_raised', 'severity', 'block',
                       'message', 'Der Mieter hat Härtegründe geltend gemacht (§ 559 Abs. 4 BGB): die Umlage darf erst nach Klärung übernommen werden'));
    END IF;

    v_res := jsonb_build_object(
        'ok', true, 'modernization_id', p_modernization, 'unit_id', p_unit, 'contract_id', v_contract, 'as_of', v_as_of, 'procedure_code', v_proc,
        'living_area_m2', v_area, 'metric_value', v_metric, 'metric_total', v_total, 'share_pct', round(v_metric / v_total * 100, 6),
        'allocated_cost', round(v_alloc, 2), 'maintenance_deduction', round(v_maint_u, 2), 'subsidy_deduction', round(v_sub_u, 2), 'eligible_cost', round(v_elig, 2),
        'rate_pct', v_rate, 'annual_increase', round(v_annual, 2), 'monthly_increase', round(v_month, 2), 'increase_per_m2', round(v_month / v_area, 6),
        'base_rent', round(v_base, 2), 'base_rent_per_m2', round(v_base_m2, 6), 'cap_per_m2', v_cap_m2, 'cap_years', v_cap_years, 'cap_used_monthly', round(v_prior, 2),
        'cap_monthly', round(v_cap_m, 2), 'capped_monthly_increase', round(LEAST(v_month, COALESCE(v_cap_m, v_month)), 2), 'final_monthly_increase', v_final,
        'announced_monthly_increase', v_ann, 'overrun_pct', round(v_over, 4), 'delayed_months', v_delay, 'hardship_status_code', v_hardship,
        'findings', v_findings, 'requires_legal_review', v_review,
        'law_date', v_law_on);
    IF p_save THEN
        INSERT INTO modernization_allocations_immo (modernization_id, unit_id, contract_id, calculated_on, metric_value, metric_total, share_pct, allocated_cost,
                maintenance_deduction, subsidy_deduction, eligible_cost, rate_pct, annual_increase, monthly_increase, living_area_m2, increase_per_m2, base_rent_per_m2,
                cap_per_m2, cap_used_per_m2, capped_monthly_increase, overrun_pct, delayed_months, calculation)
        VALUES (p_modernization, p_unit, v_contract, v_as_of, v_metric, v_total, round(v_metric / v_total * 100, 6), round(v_alloc, 2), round(v_maint_u, 2), round(v_sub_u, 2),
                round(v_elig, 2), v_rate, round(v_annual, 2), v_final, v_area, round(v_month / v_area, 6), round(v_base_m2, 6), v_cap_m2,
                CASE WHEN v_cap_m2 IS NOT NULL THEN round(v_prior / v_area, 6) END, v_final, round(v_over, 4), v_delay, v_res)
        ON CONFLICT (modernization_id, unit_id) DO UPDATE SET contract_id = EXCLUDED.contract_id, calculated_on = EXCLUDED.calculated_on, metric_value = EXCLUDED.metric_value,
            metric_total = EXCLUDED.metric_total, share_pct = EXCLUDED.share_pct, allocated_cost = EXCLUDED.allocated_cost, maintenance_deduction = EXCLUDED.maintenance_deduction,
            subsidy_deduction = EXCLUDED.subsidy_deduction, eligible_cost = EXCLUDED.eligible_cost, rate_pct = EXCLUDED.rate_pct, annual_increase = EXCLUDED.annual_increase,
            monthly_increase = EXCLUDED.monthly_increase, living_area_m2 = EXCLUDED.living_area_m2, increase_per_m2 = EXCLUDED.increase_per_m2, base_rent_per_m2 = EXCLUDED.base_rent_per_m2,
            cap_per_m2 = EXCLUDED.cap_per_m2, cap_used_per_m2 = EXCLUDED.cap_used_per_m2, capped_monthly_increase = EXCLUDED.capped_monthly_increase,
            overrun_pct = EXCLUDED.overrun_pct, delayed_months = EXCLUDED.delayed_months, calculation = EXCLUDED.calculation;
        v_res := v_res || jsonb_build_object('allocation_id', (SELECT id FROM modernization_allocations_immo WHERE modernization_id = p_modernization AND unit_id = p_unit));
    END IF;
    RETURN v_res;
END
$$;

-- Modernisierung samt Kostenbelegen speichern (eine Transaktion); optional die Umlage aller Einheiten des Hauses berechnen
CREATE OR REPLACE FUNCTION immo_modernization_save(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id    integer := immo_pj_int(p_payload, 'modernization_id');
    v_bid   integer := immo_pj_int(p_payload, 'building_id');
    v_alloc jsonb := '[]'::jsonb;
    r       record;
BEGIN
    IF v_id IS NULL THEN
        IF v_bid IS NULL OR immo_pj_text(p_payload, 'title') IS NULL OR immo_pj_text(p_payload, 'modernization_type_code') IS NULL THEN
            PERFORM immo_raise('param', 'Haus, Titel und Art der Modernisierung sind Pflicht', jsonb_build_object('fields', jsonb_build_array('building_id', 'title', 'modernization_type_code')));
        END IF;
        INSERT INTO modernizations_immo (code, title, building_id, modernization_type_code, procedure_code, description, allocation_metric_code, announced_on, announced_start,
                announced_duration_months, planned_start, planned_end, costs_are_net, total_cost, maintenance_share_pct, maintenance_share_amount, maintenance_basis_text,
                subsidy_amount, third_party_amount, is_statutory_duty, valid_from)
        VALUES (immo_pj_text(p_payload, 'code'), immo_pj_text(p_payload, 'title'), v_bid, immo_pj_text(p_payload, 'modernization_type_code'),
                COALESCE(immo_pj_text(p_payload, 'procedure_code'), 'normal'), immo_pj_text(p_payload, 'description'), COALESCE(immo_pj_text(p_payload, 'allocation_metric_code'), 'living_area'),
                immo_pj_date(p_payload, 'announced_on'), immo_pj_date(p_payload, 'announced_start'), immo_pj_int(p_payload, 'announced_duration_months'),
                immo_pj_date(p_payload, 'planned_start'), immo_pj_date(p_payload, 'planned_end'), COALESCE((p_payload ->> 'costs_are_net')::boolean, true),
                immo_p2_pj_num(p_payload, 'total_cost'), immo_p2_pj_num(p_payload, 'maintenance_share_pct'), immo_p2_pj_num(p_payload, 'maintenance_share_amount'),
                immo_pj_text(p_payload, 'maintenance_basis_text'), immo_p2_pj_num(p_payload, 'subsidy_amount'), immo_p2_pj_num(p_payload, 'third_party_amount'),
                COALESCE((p_payload ->> 'is_statutory_duty')::boolean, false), COALESCE(immo_pj_date(p_payload, 'valid_from'), CURRENT_DATE))
        RETURNING id INTO v_id;
    ELSE
        IF NOT EXISTS (SELECT 1 FROM modernizations_immo WHERE id = v_id) THEN PERFORM immo_raise('modernization_not_found', 'Modernisierung nicht gefunden', jsonb_build_object('modernization_id', v_id)); END IF;
        UPDATE modernizations_immo SET
            title = COALESCE(immo_pj_text(p_payload, 'title'), title),
            procedure_code = COALESCE(immo_pj_text(p_payload, 'procedure_code'), procedure_code),
            description = COALESCE(immo_pj_text(p_payload, 'description'), description),
            allocation_metric_code = COALESCE(immo_pj_text(p_payload, 'allocation_metric_code'), allocation_metric_code),
            announced_on = CASE WHEN jsonb_exists(p_payload, 'announced_on') THEN immo_pj_date(p_payload, 'announced_on') ELSE announced_on END,
            announced_start = CASE WHEN jsonb_exists(p_payload, 'announced_start') THEN immo_pj_date(p_payload, 'announced_start') ELSE announced_start END,
            announced_duration_months = COALESCE(immo_pj_int(p_payload, 'announced_duration_months'), announced_duration_months),
            planned_start = COALESCE(immo_pj_date(p_payload, 'planned_start'), planned_start), planned_end = COALESCE(immo_pj_date(p_payload, 'planned_end'), planned_end),
            total_cost = COALESCE(immo_p2_pj_num(p_payload, 'total_cost'), total_cost),
            maintenance_share_pct = COALESCE(immo_p2_pj_num(p_payload, 'maintenance_share_pct'), maintenance_share_pct),
            maintenance_share_amount = COALESCE(immo_p2_pj_num(p_payload, 'maintenance_share_amount'), maintenance_share_amount),
            subsidy_amount = COALESCE(immo_p2_pj_num(p_payload, 'subsidy_amount'), subsidy_amount),
            third_party_amount = COALESCE(immo_p2_pj_num(p_payload, 'third_party_amount'), third_party_amount)
         WHERE id = v_id;
    END IF;
    -- Abschluss der Bauarbeiten: Datum in extra festhalten und wartende Vorgänge (modernization.completed) wecken
    IF immo_pj_date(p_payload, 'completed_on') IS NOT NULL THEN
        UPDATE modernizations_immo SET extra = COALESCE(extra, '{}'::jsonb) || jsonb_build_object('completed_on', immo_pj_date(p_payload, 'completed_on')) WHERE id = v_id;
        PERFORM immo_process_signal('modernization.completed', 'modernization', v_id::bigint, jsonb_build_object('building_id', (SELECT building_id FROM modernizations_immo WHERE id = v_id), 'completed_on', immo_pj_date(p_payload, 'completed_on')));
    END IF;
    IF jsonb_typeof(p_payload -> 'costs') = 'array' THEN
        DELETE FROM modernization_costs_immo WHERE modernization_id = v_id;
        INSERT INTO modernization_costs_immo (modernization_id, description, invoice_date, amount, maintenance_share_pct, ap_id)
        SELECT v_id, COALESCE(c ->> 'description', 'Kosten'), NULLIF(c ->> 'invoice_date', '')::date, immo_p2_pj_num(c, 'amount'), NULLIF(c ->> 'maintenance_share_pct', '')::numeric, NULLIF(c ->> 'ap_id', '')::integer
          FROM jsonb_array_elements(p_payload -> 'costs') c;
    END IF;
    IF immo_pj_bool(p_payload, 'calculate', false) THEN
        FOR r IN SELECT u.id FROM units_immo u JOIN modernizations_immo m ON m.building_id = u.building_id WHERE m.id = v_id
                  AND EXISTS (SELECT 1 FROM contract_objects_immo o WHERE o.unit_id = u.id AND o.object_role_code = 'main'
                               AND o.valid_from <= COALESCE(immo_pj_date(p_payload, 'as_of'), CURRENT_DATE) AND (o.valid_to IS NULL OR o.valid_to >= COALESCE(immo_pj_date(p_payload, 'as_of'), CURRENT_DATE)))
                  ORDER BY u.id LOOP
            v_alloc := v_alloc || jsonb_build_array(immo_modernization_calc(v_id, r.id, COALESCE(immo_pj_date(p_payload, 'as_of'), CURRENT_DATE), true));
        END LOOP;
    END IF;
    RETURN immo_ok(jsonb_build_object('modernization_id', v_id, 'allocations', v_alloc));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- § 560 Abs. 4 BGB: Anpassung der Betriebskostenvorauszahlung nach einer Abrechnung
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_prepayment_adjustment_options(p_contract integer, p_settlement integer, p_as_of date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_c      contracts_immo%ROWTYPE;
    v_st     settlement_tenants_immo%ROWTYPE;
    v_as_of  date := COALESCE(p_as_of, CURRENT_DATE);
    v_region text;
    v_months numeric;
    v_monthly numeric;
    v_round  numeric := COALESCE((SELECT immo_setting('prepayment_rounding_eur')::numeric), 1);
    v_prop   numeric;
    v_cur    numeric;
    v_off    integer;
    v_items  jsonb;
    v_basis  text;
BEGIN
    v_c := immo_p2_contract(p_contract);
    v_region := immo_p2_region_of_contract(p_contract, v_as_of);
    SELECT * INTO v_st FROM settlement_tenants_immo WHERE settlement_id = p_settlement AND contract_id = p_contract ORDER BY id DESC LIMIT 1;
    IF NOT FOUND OR v_st.total_costs IS NULL THEN
        RETURN immo_ok(jsonb_build_object('contract_id', p_contract, 'settlement_id', p_settlement, 'blocked', 'no_settlement_result', 'items', '[]'::jsonb));
    END IF;
    -- Monate der Nutzung im Abrechnungszeitraum (Tage durch Zeitraumtage mal zwölf; sonst volle Monate zwischen den Daten)
    v_months := CASE WHEN COALESCE(v_st.use_days, 0) > 0 AND COALESCE(v_st.period_days, 0) > 0 THEN v_st.use_days::numeric * 12 / v_st.period_days
                     ELSE GREATEST((EXTRACT(year FROM age(v_st.use_to + 1, v_st.use_from)) * 12 + EXTRACT(month FROM age(v_st.use_to + 1, v_st.use_from))), 1) END;
    v_monthly := v_st.total_costs / v_months;
    v_basis := COALESCE(immo_legal_text('immo.560.prepayment_adjust_basis', v_region, v_as_of), 'after_settlement');
    v_off := COALESCE(immo_legal_num('immo.560.effective_month_offset', v_region, v_as_of)::integer, 2);
    -- Der Vorschlag (auf die Rundungsstufe gerundet) wird auf die laufenden Vorauszahlungspositionen im Verhältnis ihrer Höhe verteilt
    SELECT SUM(i.amount) INTO v_cur FROM contract_items_immo i JOIN contract_item_types_immo t ON t.code = i.item_type_code
     WHERE i.contract_id = p_contract AND t.is_prepayment AND NOT i.is_planned AND i.valid_from <= v_as_of AND (i.valid_to IS NULL OR i.valid_to >= v_as_of);
    v_prop := CASE WHEN v_round > 0 THEN round(v_monthly / v_round) * v_round ELSE round(v_monthly, 2) END;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('item_id', i.id, 'item_type_code', i.item_type_code, 'position_no', i.position_no, 'current', i.amount,
               'proposal', CASE WHEN COALESCE(v_cur, 0) > 0 THEN round(v_prop * i.amount / v_cur, 2) ELSE v_prop END) ORDER BY i.item_type_code, i.position_no), '[]'::jsonb)
      INTO v_items
      FROM contract_items_immo i JOIN contract_item_types_immo t ON t.code = i.item_type_code
     WHERE i.contract_id = p_contract AND t.is_prepayment AND NOT i.is_planned AND i.valid_from <= v_as_of AND (i.valid_to IS NULL OR i.valid_to >= v_as_of);
    RETURN immo_ok(jsonb_build_object('contract_id', p_contract, 'settlement_id', p_settlement, 'costs_total', v_st.total_costs, 'months', round(v_months, 4),
        'monthly_costs', round(v_monthly, 2), 'current', v_cur, 'proposal', v_prop, 'items', v_items, 'basis', v_basis,
        'effective_from', immo_p2_add_months(immo_p2_first_of(v_as_of), v_off), 'rounding_eur', v_round, 'legal_basis', '§ 560 Abs. 4 BGB',
        'hints', jsonb_build_array('text_form_declaration', 'reasonable_amount_only')));
END
$$;

COMMENT ON FUNCTION immo_modernization_calc(integer, integer, date, boolean) IS 'Immo: Modernisierungsumlage einer Wohnung (§ 559 ff. BGB): Anteil, Instandhaltungsabzug, Förderabzug, Satz zum Ankündigungsdatum, Kappung mit Sechsjahresanrechnung, Verzögerung, vereinfachtes Verfahren § 559c und Heizungsersatz § 559e als Vorschlag; auf Wunsch gespeichert';
COMMENT ON FUNCTION immo_modernization_save(jsonb) IS 'Immo: speichert eine Modernisierung mit Kostenbelegen und berechnet auf Wunsch die Umlage aller Wohnungen des Hauses';
COMMENT ON FUNCTION immo_prepayment_adjustment_options(integer, integer, date) IS 'Immo: Vorschlag zur Anpassung der Vorauszahlung nach der Abrechnung (§ 560 Abs. 4 BGB) mit Wirksamkeit zum übernächsten Monat';
