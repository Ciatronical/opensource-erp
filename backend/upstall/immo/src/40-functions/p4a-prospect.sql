-- p4a-prospect.sql: Paket P4, Teil A: Ankauf ("Haus kaufen", A23): Kaufkandidat, Ankaufskalkulation mit Szenarien, Vergleich, Due Diligence,
-- Finanzierungsangebote, Vollzugsprüfung, Umwandlung Kandidat in Bestand, Kaufpreisaufteilung, Eintritt in Mietverhältnisse (§ 566 BGB).
--
-- Grundsätze: Rechenkern (immo_prospect_calc_core) ist eine reine Funktion ohne Datenzugriff; die Hülle immo_prospect_calc liest den
-- Kandidaten, ruft den Kern je Szenario auf und schreibt das Ergebnis nach prospect_calcs_immo. Nebenkostensätze (Notar, Grundbuch, Makler)
-- sind Eingaben; die Grunderwerbsteuer kommt aus dem Rechtsparameter grest.rate_pct je Land. Nichts wird erfunden: fehlt ein Satz, steht er
-- in missing und die Rechnung läuft mit null Euro für diesen Posten.
-- Abweichung vom Entwurf: Die Übergabe an immo_setup_building (Paket 1) ist nicht verdrahtet; die Umwandlung legt Grundstück, Haus, Einheiten,
-- Eigentum und Erwerb direkt an (nur Stammdaten, keine Verträge), damit sie ohne Neueingabe nutzbar ist.

-- A  Ankaufskalkulation ---------------------------------------------------------------------------------------------------

-- Reiner Rechenkern. Eingabe (alle Zahlen optional außer purchase_price): purchase_price, grest_rate_pct, notary_pct, register_pct, broker_pct,
-- other_closing_costs, renovation_budget, rent_actual_year (Ist), rent_potential_year (zusätzliches Potenzial), use_potential, vacancy_pct,
-- management_cost_pct, maintenance_per_m2, area_m2, non_allocable_costs, equity, loan_amount, interest_pct, repayment_pct, fixed_years,
-- marginal_tax_pct, depreciation_rate_pct, price_land_share_pct, target_net_yield_pct
CREATE OR REPLACE FUNCTION immo_prospect_calc_core(p_in jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_price numeric := immo_p4_num(p_in, 'purchase_price');
    v_grest numeric := immo_p4_num(p_in, 'grest_rate_pct');
    v_not   numeric := immo_p4_num(p_in, 'notary_pct');
    v_reg   numeric := immo_p4_num(p_in, 'register_pct');
    v_brk   numeric := immo_p4_num(p_in, 'broker_pct');
    v_oth   numeric := COALESCE(immo_p4_num(p_in, 'other_closing_costs'), 0);
    v_ren   numeric := COALESCE(immo_p4_num(p_in, 'renovation_budget'), 0);
    v_rent  numeric := immo_p4_num(p_in, 'rent_actual_year');
    v_pot   numeric := COALESCE(immo_p4_num(p_in, 'rent_potential_year'), 0);
    v_usep  boolean := immo_pj_bool(p_in, 'use_potential', false);
    v_vac   numeric := immo_p4_num(p_in, 'vacancy_pct');
    v_mgmt  numeric := immo_p4_num(p_in, 'management_cost_pct');
    v_mpm2  numeric := immo_p4_num(p_in, 'maintenance_per_m2');
    v_area  numeric := immo_p4_num(p_in, 'area_m2');
    v_nonal numeric := immo_p4_num(p_in, 'non_allocable_costs');
    v_eq    numeric := immo_p4_num(p_in, 'equity');
    v_loan  numeric := immo_p4_num(p_in, 'loan_amount');
    v_int   numeric := immo_p4_num(p_in, 'interest_pct');
    v_rep   numeric := immo_p4_num(p_in, 'repayment_pct');
    v_fix   integer := COALESCE(immo_p4_num(p_in, 'fixed_years'), 10)::integer;
    v_tax   numeric := immo_p4_num(p_in, 'marginal_tax_pct');
    v_dep   numeric := immo_p4_num(p_in, 'depreciation_rate_pct');
    v_land  numeric := immo_p4_num(p_in, 'price_land_share_pct');
    v_tgt   numeric := immo_p4_num(p_in, 'target_net_yield_pct');
    v_miss  jsonb := '[]'::jsonb;
    v_warn  jsonb := '[]'::jsonb;
    v_closing numeric;
    v_cpct  numeric;
    v_invest numeric;
    v_rent_eff numeric;
    v_rent_base numeric;
    v_vacl  numeric;
    v_mgmtc numeric;
    v_maint numeric;
    v_noi   numeric;
    v_gross numeric; v_gross_pot numeric; v_net numeric; v_factor numeric;
    v_bal   numeric; v_m integer; v_r numeric; v_i1 numeric := 0; v_p1 numeric := 0; v_inter numeric; v_tot_int numeric := 0; v_bal_fix numeric;
    v_afa   numeric; v_taxable numeric; v_taxamt numeric; v_cf numeric; v_cfat numeric; v_eqr numeric; v_eqrat numeric; v_dscr numeric; v_ltv numeric; v_maxp numeric;
    v_neg   boolean;
BEGIN
    IF v_price IS NULL OR v_price <= 0 THEN PERFORM immo_raise('param', 'Der Kaufpreis ist erforderlich und muss größer null sein', jsonb_build_object('field', 'purchase_price')); END IF;
    IF v_grest IS NULL THEN v_miss := v_miss || to_jsonb('grest_rate_pct'::text); END IF;
    IF v_not IS NULL THEN v_miss := v_miss || to_jsonb('notary_pct'::text); END IF;
    IF v_reg IS NULL THEN v_miss := v_miss || to_jsonb('register_pct'::text); END IF;
    IF v_brk IS NULL THEN v_miss := v_miss || to_jsonb('broker_pct'::text); END IF;
    IF v_rent IS NULL THEN v_miss := v_miss || to_jsonb('rent_actual_year'::text); END IF;
    IF v_vac IS NULL THEN v_miss := v_miss || to_jsonb('vacancy_pct'::text); END IF;
    IF v_mgmt IS NULL THEN v_miss := v_miss || to_jsonb('management_cost_pct'::text); END IF;
    IF v_mpm2 IS NULL THEN v_miss := v_miss || to_jsonb('maintenance_per_m2'::text); END IF;

    v_cpct := COALESCE(v_grest, 0) + COALESCE(v_not, 0) + COALESCE(v_reg, 0) + COALESCE(v_brk, 0);
    v_closing := round(v_price * v_cpct / 100 + v_oth, 2);
    v_invest := v_price + v_closing + v_ren;

    v_rent_base := COALESCE(v_rent, 0) + CASE WHEN v_usep THEN v_pot ELSE 0 END;
    v_vacl := v_rent_base * COALESCE(v_vac, 0) / 100;
    v_rent_eff := v_rent_base - v_vacl;
    v_mgmtc := v_rent_eff * COALESCE(v_mgmt, 0) / 100;
    v_maint := COALESCE(v_mpm2, 0) * COALESCE(v_area, 0);
    IF v_area IS NULL AND v_mpm2 IS NOT NULL THEN v_miss := v_miss || to_jsonb('area_m2'::text); END IF;
    v_noi := v_rent_eff - v_mgmtc - v_maint - COALESCE(v_nonal, 0);
    IF v_nonal IS NULL THEN v_miss := v_miss || to_jsonb('non_allocable_costs'::text); END IF;

    IF v_rent IS NOT NULL THEN v_gross := round(v_rent / v_price * 100, 2); END IF;
    IF v_rent IS NOT NULL AND v_pot > 0 THEN v_gross_pot := round((v_rent + v_pot) / v_price * 100, 2); END IF;
    v_net := round(v_noi / (v_price + v_closing) * 100, 2);
    v_factor := CASE WHEN COALESCE(v_rent, 0) > 0 THEN round(v_price / v_rent, 2) END;

    -- Finanzierung: Darlehen oder Eigenkapital genügt, das andere ergibt sich aus der Gesamtinvestition
    IF v_loan IS NULL AND v_eq IS NOT NULL THEN v_loan := GREATEST(v_invest - v_eq, 0); END IF;
    IF v_eq IS NULL AND v_loan IS NOT NULL THEN v_eq := GREATEST(v_invest - v_loan, 0); END IF;
    IF v_loan IS NULL THEN v_loan := 0; v_eq := v_invest; v_warn := v_warn || jsonb_build_object('code', 'ALL_EQUITY', 'text', 'Weder Darlehen noch Eigenkapital angegeben, Rechnung ohne Finanzierung'); END IF;
    IF v_loan > 0 THEN
        IF v_int IS NULL THEN v_miss := v_miss || to_jsonb('interest_pct'::text); END IF;
        IF v_rep IS NULL THEN v_miss := v_miss || to_jsonb('repayment_pct'::text); END IF;
        v_r := v_loan * (COALESCE(v_int, 0) + COALESCE(v_rep, 0)) / 100 / 12;
        v_bal := v_loan;
        FOR v_m IN 1 .. 12 * v_fix LOOP
            EXIT WHEN v_bal <= 0.005;
            v_inter := v_bal * COALESCE(v_int, 0) / 100 / 12;
            IF v_m <= 12 THEN v_i1 := v_i1 + v_inter; v_p1 := v_p1 + LEAST(GREATEST(v_r - v_inter, 0), v_bal); END IF;
            v_tot_int := v_tot_int + v_inter;
            v_bal := v_bal - LEAST(GREATEST(v_r - v_inter, 0), v_bal);
        END LOOP;
        v_bal_fix := GREATEST(v_bal, 0);
    END IF;

    -- Steuer: AfA auf den Gebäudeanteil (Kaufpreis und Nebenkosten), Modernisierung gilt hier als Erhaltungsaufwand (nicht abgebildet)
    IF v_dep IS NOT NULL AND v_land IS NOT NULL THEN
        v_afa := (v_price + v_closing) * (1 - v_land / 100) * v_dep / 100;
    ELSE
        IF v_dep IS NULL THEN v_miss := v_miss || to_jsonb('depreciation_rate_pct'::text); END IF;
        IF v_land IS NULL THEN v_miss := v_miss || to_jsonb('price_land_share_pct'::text); END IF;
    END IF;
    v_cf := v_noi - v_i1 - v_p1;
    IF v_tax IS NOT NULL AND v_afa IS NOT NULL THEN
        v_taxable := v_noi - v_i1 - v_afa;
        v_taxamt := v_taxable * v_tax / 100;
        v_cfat := v_cf - v_taxamt;
        IF v_taxable < 0 THEN v_warn := v_warn || jsonb_build_object('code', 'TAX_LOSS', 'text', 'Steuerlicher Verlust: die Steuerersparnis setzt Verrechnung mit anderen Einkünften voraus'); END IF;
    ELSE
        IF v_tax IS NULL THEN v_miss := v_miss || to_jsonb('marginal_tax_pct'::text); END IF;
    END IF;
    IF v_eq > 0 THEN
        v_eqr := round((v_noi - v_i1) / v_eq * 100, 2);
        IF v_taxamt IS NOT NULL THEN v_eqrat := round((v_noi - v_i1 - v_taxamt) / v_eq * 100, 2); END IF;
    END IF;
    IF (v_i1 + v_p1) > 0 THEN v_dscr := round(v_noi / (v_i1 + v_p1), 2); END IF;
    v_ltv := round(v_loan / v_price * 100, 2);
    v_neg := CASE WHEN v_loan > 0 AND v_int IS NOT NULL THEN v_int > v_net ELSE NULL END;
    IF v_tgt IS NOT NULL AND v_tgt > 0 THEN v_maxp := round(((v_noi / (v_tgt / 100)) - v_oth) / (1 + (v_cpct / 100)), 2); END IF;

    RETURN jsonb_build_object('purchase_price', v_price,
        'closing_costs', jsonb_build_object('total', v_closing, 'grest', round(v_price * COALESCE(v_grest, 0) / 100, 2), 'notary', round(v_price * COALESCE(v_not, 0) / 100, 2),
            'register', round(v_price * COALESCE(v_reg, 0) / 100, 2), 'broker', round(v_price * COALESCE(v_brk, 0) / 100, 2), 'other', v_oth, 'pct_total', v_cpct),
        'investment_total', round(v_invest, 2), 'renovation', v_ren,
        'income', jsonb_build_object('rent_actual', v_rent, 'rent_potential', v_pot, 'rent_base', round(v_rent_base, 2), 'vacancy_loss', round(v_vacl, 2), 'rent_effective', round(v_rent_eff, 2),
            'management_cost', round(v_mgmtc, 2), 'maintenance', round(v_maint, 2), 'non_allocable_costs', COALESCE(v_nonal, 0), 'noi', round(v_noi, 2)),
        'financing', jsonb_build_object('loan_amount', round(v_loan, 2), 'equity', round(v_eq, 2), 'interest_pct', v_int, 'repayment_pct', v_rep, 'rate_monthly', round(COALESCE(v_r, 0), 2),
            'interest_year1', round(v_i1, 2), 'principal_year1', round(v_p1, 2), 'fixed_years', v_fix, 'interest_over_fixation', round(v_tot_int, 2), 'balance_after_fixation', round(COALESCE(v_bal_fix, 0), 2)),
        'tax', jsonb_build_object('depreciation_year1', round(v_afa, 2), 'taxable_result', round(v_taxable, 2), 'tax_amount', round(v_taxamt, 2), 'marginal_tax_pct', v_tax),
        'kpis', jsonb_build_object('gross_yield_pct', v_gross, 'gross_yield_potential_pct', v_gross_pot, 'net_yield_pct', v_net, 'price_factor', v_factor,
            'cashflow_before_tax', round(v_cf, 2), 'cashflow_after_tax', round(v_cfat, 2), 'equity_return_pre_tax_pct', v_eqr, 'equity_return_after_tax_pct', v_eqrat,
            'dscr', v_dscr, 'ltv_pct', v_ltv, 'neg_leverage', v_neg, 'max_price_for_target', v_maxp),
        'missing', v_miss, 'warnings', v_warn);
END
$$;

-- Eingaben eines Szenarios: Basiswerte aus dem Kandidaten und der Nutzlast; Szenario-Änderungen als absolute Werte (set) oder Zuschläge (add)
CREATE OR REPLACE FUNCTION immo_prospect_calc_inputs(p_prospect_id integer, p_inputs jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    pr   prospects_immo%ROWTYPE;
    v_in jsonb := '{}'::jsonb;
    v_rent numeric;
    v_region text;
    v_gr jsonb;
BEGIN
    SELECT * INTO pr FROM prospects_immo WHERE id = p_prospect_id;
    IF NOT FOUND THEN PERFORM immo_raise('prospect_not_found', 'Kaufkandidat nicht gefunden', jsonb_build_object('prospect_id', p_prospect_id)); END IF;
    SELECT COALESCE(SUM(u.rent_net_cold), 0) * 12 INTO v_rent FROM prospect_units_immo u WHERE u.prospect_id = p_prospect_id AND u.rent_net_cold IS NOT NULL;
    v_in := jsonb_strip_nulls(jsonb_build_object(
        'purchase_price', pr.asking_price,
        'rent_actual_year', COALESCE(NULLIF(pr.rent_net_cold_yearly, 0), NULLIF(v_rent, 0)),
        'area_m2', COALESCE(pr.living_area_m2, 0) + COALESCE(pr.commercial_area_m2, 0),
        'broker_pct', pr.commission_pct));
    IF (v_in ->> 'area_m2')::numeric = 0 THEN v_in := v_in - 'area_m2'; END IF;
    v_in := v_in || COALESCE(p_inputs, '{}'::jsonb);
    -- Grunderwerbsteuer aus dem Rechtsparameter des Landes, wenn nichts vorgegeben ist
    IF NOT jsonb_exists(v_in, 'grest_rate_pct') AND NULLIF(v_in ->> 'grest_region_code', '') IS NOT NULL THEN
        v_region := v_in ->> 'grest_region_code';
        v_gr := immo_legal_param('grest.rate_pct', v_region, CURRENT_DATE, '', pr.owner_id, false);
        IF (v_gr ->> 'found')::boolean THEN v_in := v_in || jsonb_build_object('grest_rate_pct', v_gr -> 'value_numeric'); END IF;
    END IF;
    RETURN v_in;
END
$$;

-- Ankaufskalkulation mit Szenarien; schreibt je Szenario eine Zeile prospect_calcs_immo (idempotent je Kandidat, Szenario und Name).
-- Nutzlast: {prospect_id, name?, inputs{}, scenarios:[{scenario_code, name?, set{}, add{}}]}; das Basisszenario ist immer dabei
CREATE OR REPLACE FUNCTION immo_prospect_calc(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_pid   integer := immo_pj_int(p, 'prospect_id');
    v_base  jsonb;
    v_sc    jsonb;
    v_all   jsonb := '[]'::jsonb;
    v_sci   jsonb;
    v_in    jsonb;
    v_res   jsonb;
    v_code  text;
    v_name  text;
    v_key   text;
    v_val   text;
    v_id    integer;
    v_params jsonb;
    v_region text;
BEGIN
    IF v_pid IS NULL THEN PERFORM immo_raise('param', 'Der Kaufkandidat fehlt', jsonb_build_object('field', 'prospect_id')); END IF;
    IF p -> 'scenarios' IS NOT NULL AND jsonb_typeof(p -> 'scenarios') <> 'array' THEN PERFORM immo_raise('param', 'scenarios muss eine Liste sein', jsonb_build_object('field', 'scenarios')); END IF;
    IF p -> 'inputs' IS NOT NULL AND jsonb_typeof(p -> 'inputs') <> 'object' THEN PERFORM immo_raise('param', 'inputs muss ein Objekt sein', jsonb_build_object('field', 'inputs')); END IF;
    v_base := immo_prospect_calc_inputs(v_pid, p -> 'inputs');
    v_region := v_base ->> 'grest_region_code';
    FOR v_sci IN SELECT x FROM (SELECT jsonb_build_object('scenario_code', 'base', 'name', COALESCE(immo_pj_text(p, 'name'), 'Basisfall'), 'is_baseline', true) AS x
                                 UNION ALL SELECT s FROM jsonb_array_elements(COALESCE(p -> 'scenarios', '[]'::jsonb)) s) q
    LOOP
        v_code := COALESCE(NULLIF(v_sci ->> 'scenario_code', ''), 'custom');
        IF NOT EXISTS (SELECT 1 FROM calc_scenarios_immo c WHERE c.code = v_code) THEN PERFORM immo_raise('param', 'Unbekanntes Szenario', jsonb_build_object('scenario_code', v_code)); END IF;
        v_name := COALESCE(NULLIF(v_sci ->> 'name', ''), v_code);
        v_in := v_base;
        IF v_sci -> 'set' IS NOT NULL THEN v_in := v_in || (v_sci -> 'set'); END IF;
        IF v_sci -> 'add' IS NOT NULL THEN
            FOR v_key, v_val IN SELECT k, v FROM jsonb_each_text(v_sci -> 'add') AS t(k, v) LOOP
                v_in := v_in || jsonb_build_object(v_key, COALESCE(immo_p4_num(v_in, v_key), 0) + immo_p4_num(jsonb_build_object('x', v_val), 'x'));
            END LOOP;
        END IF;
        v_res := immo_prospect_calc_core(v_in);
        SELECT c.id INTO v_id FROM prospect_calcs_immo c WHERE c.prospect_id = v_pid AND c.scenario_code = v_code AND c.name = v_name;
        v_params := jsonb_build_object('grest', CASE WHEN v_region IS NOT NULL THEN immo_legal_param('grest.rate_pct', v_region, CURRENT_DATE, '', NULL, false) - 'value' END);
        IF v_id IS NULL THEN
            INSERT INTO prospect_calcs_immo (prospect_id, scenario_code, name, is_baseline, calc_date, purchase_price) VALUES (v_pid, v_code, v_name, v_code = 'base', CURRENT_DATE, (v_in ->> 'purchase_price')::numeric) RETURNING id INTO v_id;
        END IF;
        UPDATE prospect_calcs_immo SET calc_date = CURRENT_DATE, purchase_price = (v_in ->> 'purchase_price')::numeric, grest_region_code = v_region, grest_rate_pct = immo_p4_num(v_in, 'grest_rate_pct'),
            notary_pct = immo_p4_num(v_in, 'notary_pct'), register_pct = immo_p4_num(v_in, 'register_pct'), broker_pct = immo_p4_num(v_in, 'broker_pct'), other_closing_costs = immo_p4_num(v_in, 'other_closing_costs'),
            price_land_share_pct = immo_p4_num(v_in, 'price_land_share_pct'), renovation_budget = immo_p4_num(v_in, 'renovation_budget'), vacancy_pct = immo_p4_num(v_in, 'vacancy_pct'),
            management_cost_pct = immo_p4_num(v_in, 'management_cost_pct'), maintenance_per_m2 = immo_p4_num(v_in, 'maintenance_per_m2'), non_allocable_costs = immo_p4_num(v_in, 'non_allocable_costs'),
            rent_increase_potential_yearly = immo_p4_num(v_in, 'rent_potential_year'), equity = (v_res -> 'financing' ->> 'equity')::numeric, loan_amount = (v_res -> 'financing' ->> 'loan_amount')::numeric,
            interest_pct = immo_p4_num(v_in, 'interest_pct'), repayment_pct = immo_p4_num(v_in, 'repayment_pct'), fixed_years = immo_p4_num(v_in, 'fixed_years')::integer,
            marginal_tax_pct = immo_p4_num(v_in, 'marginal_tax_pct'), depreciation_rate_pct = immo_p4_num(v_in, 'depreciation_rate_pct'),
            inputs = v_in, result = v_res, result_gross_yield_pct = (v_res -> 'kpis' ->> 'gross_yield_pct')::numeric, result_net_yield_pct = (v_res -> 'kpis' ->> 'net_yield_pct')::numeric,
            result_factor = (v_res -> 'kpis' ->> 'price_factor')::numeric, result_cashflow_before_tax = (v_res -> 'kpis' ->> 'cashflow_before_tax')::numeric,
            result_cashflow_after_tax = (v_res -> 'kpis' ->> 'cashflow_after_tax')::numeric, result_dscr = (v_res -> 'kpis' ->> 'dscr')::numeric, result_ltv_pct = (v_res -> 'kpis' ->> 'ltv_pct')::numeric,
            max_price_for_target = (v_res -> 'kpis' ->> 'max_price_for_target')::numeric, legal_param_snapshot = v_params, source_code = 'calculation'
         WHERE id = v_id;
        v_all := v_all || jsonb_build_object('calc_id', v_id, 'scenario_code', v_code, 'name', v_name, 'result', v_res);
    END LOOP;
    UPDATE prospects_immo SET status_code = 'calculating' WHERE id = v_pid AND status_code IN ('idea', 'watching', 'to_view', 'viewed');
    RETURN immo_ok(jsonb_build_object('prospect_id', v_pid, 'calcs', v_all));
END
$$;

-- Nebenkosten eines Kaufs vorab: Grunderwerbsteuer nach Land aus den Rechtsparametern, Notar, Grundbuch, Makler als Eingabe
CREATE OR REPLACE FUNCTION immo_prospect_costs(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_pid   integer := immo_pj_int(p, 'prospect_id');
    v_price numeric := immo_p4_num(p, 'purchase_price');
    v_reg   text := immo_pj_text(p, 'grest_region_code');
    v_in    jsonb;
    v_core  jsonb;
BEGIN
    IF v_pid IS NOT NULL THEN
        v_in := immo_prospect_calc_inputs(v_pid, p - 'prospect_id');
    ELSE
        IF v_price IS NULL THEN PERFORM immo_raise('param', 'Kaufpreis oder Kaufkandidat erforderlich'); END IF;
        v_in := p;
        IF NOT jsonb_exists(v_in, 'grest_rate_pct') AND v_reg IS NOT NULL THEN
            v_in := v_in || jsonb_build_object('grest_rate_pct', immo_legal_param('grest.rate_pct', v_reg, CURRENT_DATE, '', NULL, false) -> 'value_numeric');
        END IF;
    END IF;
    v_core := immo_prospect_calc_core(v_in);
    RETURN immo_ok(jsonb_build_object('closing_costs', v_core -> 'closing_costs', 'investment_total', v_core -> 'investment_total', 'missing', v_core -> 'missing'));
END
$$;

-- B  Vergleich mehrerer Kandidaten ----------------------------------------------------------------------------------------

-- Vergleich auf Grundlage des jeweils jüngsten Basisfalls. metric: net_yield, gross_yield, price_factor (kleiner ist besser), cashflow_after_tax,
-- cashflow_before_tax, dscr, equity_return. weights {metric: Gewicht} ergibt eine Gesamtwertung nach Rängen; name legt den Vergleich an.
CREATE OR REPLACE FUNCTION immo_prospect_compare(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_ids   integer[];
    v_metric text := COALESCE(immo_pj_text(p, 'metric'), 'net_yield');
    v_w     jsonb := COALESCE(p -> 'weights', '{}'::jsonb);
    v_rows  jsonb;
    v_cid   integer;
    v_keys  text[] := ARRAY['net_yield', 'gross_yield', 'price_factor', 'cashflow_after_tax', 'cashflow_before_tax', 'dscr', 'equity_return'];
    v_k     text;
    v_miss  jsonb := '[]'::jsonb;
    v_best  integer;
BEGIN
    IF jsonb_typeof(COALESCE(p -> 'weights', '{}'::jsonb)) <> 'object' THEN PERFORM immo_raise('param', 'weights muss ein Objekt sein', jsonb_build_object('field', 'weights')); END IF;
    IF jsonb_typeof(p -> 'prospect_ids') IS DISTINCT FROM 'array' THEN PERFORM immo_raise('param', 'prospect_ids muss eine Liste sein', jsonb_build_object('field', 'prospect_ids')); END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements_text(p -> 'prospect_ids') x WHERE x !~ '^[0-9]{1,9}$') THEN PERFORM immo_raise('param', 'prospect_ids darf nur ganze Zahlen enthalten', jsonb_build_object('field', 'prospect_ids')); END IF;
    SELECT array_agg(x::integer) INTO v_ids FROM jsonb_array_elements_text(p -> 'prospect_ids') x;
    IF COALESCE(cardinality(v_ids), 0) < 2 THEN PERFORM immo_raise('param', 'Mindestens zwei Kandidaten für einen Vergleich', jsonb_build_object('field', 'prospect_ids')); END IF;
    IF NOT (v_metric = ANY (v_keys)) THEN PERFORM immo_raise('param', 'Unbekannte Kennzahl', jsonb_build_object('metric', v_metric)); END IF;
    FOR v_k IN SELECT jsonb_object_keys(v_w) LOOP
        IF NOT (v_k = ANY (v_keys)) THEN PERFORM immo_raise('param', 'Unbekannte Kennzahl in den Gewichten', jsonb_build_object('metric', v_k)); END IF;
    END LOOP;
    WITH base AS (
        SELECT DISTINCT ON (c.prospect_id) c.prospect_id, c.id AS calc_id, c.result_net_yield_pct AS net_yield, c.result_gross_yield_pct AS gross_yield, c.result_factor AS price_factor,
               c.result_cashflow_after_tax AS cashflow_after_tax, c.result_cashflow_before_tax AS cashflow_before_tax, c.result_dscr AS dscr,
               (c.result -> 'kpis' ->> 'equity_return_pre_tax_pct')::numeric AS equity_return, c.purchase_price
          FROM prospect_calcs_immo c WHERE c.prospect_id = ANY (v_ids) AND c.scenario_code = 'base' ORDER BY c.prospect_id, c.calc_date DESC, c.id DESC),
    ranked AS (
        SELECT b.*, pr.title,
               rank() OVER (ORDER BY b.net_yield DESC NULLS LAST) AS r_net_yield, rank() OVER (ORDER BY b.gross_yield DESC NULLS LAST) AS r_gross_yield,
               rank() OVER (ORDER BY b.price_factor ASC NULLS LAST) AS r_price_factor, rank() OVER (ORDER BY b.cashflow_after_tax DESC NULLS LAST) AS r_cashflow_after_tax,
               rank() OVER (ORDER BY b.cashflow_before_tax DESC NULLS LAST) AS r_cashflow_before_tax, rank() OVER (ORDER BY b.dscr DESC NULLS LAST) AS r_dscr,
               rank() OVER (ORDER BY b.equity_return DESC NULLS LAST) AS r_equity_return
          FROM base b JOIN prospects_immo pr ON pr.id = b.prospect_id),
    scored AS (
        SELECT r.*, (SELECT COALESCE(SUM(((r.r_net_yield * (w.key = 'net_yield')::int) + (r.r_gross_yield * (w.key = 'gross_yield')::int) + (r.r_price_factor * (w.key = 'price_factor')::int)
                       + (r.r_cashflow_after_tax * (w.key = 'cashflow_after_tax')::int) + (r.r_cashflow_before_tax * (w.key = 'cashflow_before_tax')::int) + (r.r_dscr * (w.key = 'dscr')::int)
                       + (r.r_equity_return * (w.key = 'equity_return')::int)) * w.value::numeric), 0) FROM jsonb_each_text(v_w) w) AS weighted_rank_sum
          FROM ranked r)
    SELECT COALESCE(jsonb_agg(jsonb_build_object('prospect_id', s.prospect_id, 'title', s.title, 'calc_id', s.calc_id, 'purchase_price', s.purchase_price,
              'net_yield_pct', s.net_yield, 'gross_yield_pct', s.gross_yield, 'price_factor', s.price_factor, 'cashflow_after_tax', s.cashflow_after_tax, 'cashflow_before_tax', s.cashflow_before_tax,
              'dscr', s.dscr, 'equity_return_pct', s.equity_return,
              'rank', CASE v_metric WHEN 'net_yield' THEN s.r_net_yield WHEN 'gross_yield' THEN s.r_gross_yield WHEN 'price_factor' THEN s.r_price_factor WHEN 'cashflow_after_tax' THEN s.r_cashflow_after_tax
                                    WHEN 'cashflow_before_tax' THEN s.r_cashflow_before_tax WHEN 'dscr' THEN s.r_dscr ELSE s.r_equity_return END,
              'weighted_rank_sum', s.weighted_rank_sum) ORDER BY CASE WHEN v_w = '{}'::jsonb THEN (CASE v_metric WHEN 'net_yield' THEN s.r_net_yield WHEN 'gross_yield' THEN s.r_gross_yield WHEN 'price_factor' THEN s.r_price_factor
                       WHEN 'cashflow_after_tax' THEN s.r_cashflow_after_tax WHEN 'cashflow_before_tax' THEN s.r_cashflow_before_tax WHEN 'dscr' THEN s.r_dscr ELSE s.r_equity_return END) ELSE s.weighted_rank_sum END, s.prospect_id), '[]'::jsonb)
      INTO v_rows FROM scored s;
    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_miss FROM (SELECT to_jsonb(i) AS x FROM unnest(v_ids) i WHERE NOT EXISTS (SELECT 1 FROM prospect_calcs_immo c WHERE c.prospect_id = i AND c.scenario_code = 'base')) q;
    v_best := (v_rows -> 0 ->> 'prospect_id')::integer;
    IF immo_pj_text(p, 'name') IS NOT NULL THEN
        INSERT INTO prospect_comparisons_immo (name, owner_id, equity_available) VALUES (immo_pj_text(p, 'name'), immo_pj_int(p, 'owner_id'), immo_p4_num(p, 'equity_available')) RETURNING id INTO v_cid;
        INSERT INTO prospect_comparison_members_immo (comparison_id, prospect_id, calc_id, rank_no)
        SELECT v_cid, (x ->> 'prospect_id')::integer, (x ->> 'calc_id')::integer, ord::integer FROM jsonb_array_elements(v_rows) WITH ORDINALITY t(x, ord);
    END IF;
    RETURN immo_ok(jsonb_build_object('metric', v_metric, 'weights', v_w, 'rows', v_rows, 'best_prospect_id', v_best, 'without_calc', v_miss, 'comparison_id', v_cid));
END
$$;

-- C  Due Diligence und Risikobericht --------------------------------------------------------------------------------------

-- Legt die Prüfpunkte aus dem Katalog an (Kernpunkte, passend zu Gebäudeart und Erwerbsart); wiederholbar ohne Dubletten
CREATE OR REPLACE FUNCTION immo_prospect_dd_init(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_pid integer := immo_pj_int(p, 'prospect_id');
    pr    prospects_immo%ROWTYPE;
    v_n   integer;
    v_all boolean := immo_pj_bool(p, 'include_non_core', false);
BEGIN
    SELECT * INTO pr FROM prospects_immo WHERE id = v_pid;
    IF NOT FOUND THEN PERFORM immo_raise('prospect_not_found', 'Kaufkandidat nicht gefunden', jsonb_build_object('prospect_id', v_pid)); END IF;
    INSERT INTO prospect_dd_items_immo (prospect_id, item_type_code, status_code)
    SELECT v_pid, t.code, (SELECT code FROM dd_item_statuses_immo ORDER BY sort LIMIT 1)
      FROM dd_item_types_immo t
     WHERE t.active AND (t.is_core OR v_all OR t.is_core IS NULL)
       AND (t.applies_to_building_types IS NULL OR pr.building_type_code IS NULL OR pr.building_type_code = ANY (t.applies_to_building_types))
       AND (t.applies_to_acquisition_kinds IS NULL OR pr.acquisition_kind_code IS NULL OR pr.acquisition_kind_code = ANY (t.applies_to_acquisition_kinds))
       AND NOT EXISTS (SELECT 1 FROM prospect_dd_items_immo d WHERE d.prospect_id = v_pid AND d.item_type_code = t.code);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    UPDATE prospects_immo SET status_code = 'due_diligence' WHERE id = v_pid AND status_code IN ('idea', 'watching', 'to_view', 'viewed', 'calculating');
    RETURN immo_ok(jsonb_build_object('prospect_id', v_pid, 'created', v_n,
        'items', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', d.id, 'item_type_code', d.item_type_code, 'status_code', d.status_code) ORDER BY d.id), '[]'::jsonb) FROM prospect_dd_items_immo d WHERE d.prospect_id = v_pid)));
END
$$;

-- Setzt Stand und Befund eines Prüfpunkts; bei Befund mit Schwere wird (einmalig) ein Risiko angelegt
-- Nutzlast: {dd_item_id, status_code?, received_on?, document_id?, finding_severity_code?, finding_text?, estimated_cost?, price_effect?, risk_category_code?}
CREATE OR REPLACE FUNCTION immo_prospect_dd_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id  integer := immo_pj_int(p, 'dd_item_id');
    d     prospect_dd_items_immo%ROWTYPE;
    v_st  text := immo_pj_text(p, 'status_code');
    v_sev text := immo_pj_text(p, 'finding_severity_code');
    v_cat text;
    v_rid integer;
BEGIN
    SELECT * INTO d FROM prospect_dd_items_immo WHERE id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('dd_item_not_found', 'Prüfpunkt nicht gefunden', jsonb_build_object('dd_item_id', v_id)); END IF;
    IF v_st IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dd_item_statuses_immo WHERE code = v_st) THEN PERFORM immo_raise('param', 'Unbekannter Status', jsonb_build_object('status_code', v_st)); END IF;
    UPDATE prospect_dd_items_immo SET status_code = COALESCE(v_st, status_code), received_on = COALESCE(immo_pj_date(p, 'received_on'), CASE WHEN v_st IN ('received', 'checked', 'risk') AND received_on IS NULL THEN CURRENT_DATE END, received_on),
        requested_on = COALESCE(immo_pj_date(p, 'requested_on'), CASE WHEN v_st = 'requested' AND requested_on IS NULL THEN CURRENT_DATE END, requested_on),
        document_id = COALESCE(immo_pj_int(p, 'document_id'), document_id), finding_severity_code = COALESCE(v_sev, finding_severity_code), finding_text = COALESCE(immo_pj_text(p, 'finding_text'), finding_text),
        estimated_cost = COALESCE(immo_p4_num(p, 'estimated_cost'), estimated_cost), price_effect = COALESCE(immo_p4_num(p, 'price_effect'), price_effect),
        reviewed_on = CASE WHEN v_st IN ('checked', 'risk') THEN CURRENT_DATE ELSE reviewed_on END
     WHERE id = v_id RETURNING * INTO d;
    IF d.finding_severity_code IS NOT NULL AND d.finding_text IS NOT NULL AND NOT EXISTS (SELECT 1 FROM prospect_risks_immo r WHERE r.dd_item_id = v_id) THEN
        v_cat := COALESCE(immo_pj_text(p, 'risk_category_code'), (SELECT CASE g.code WHEN 'legal' THEN 'legal' WHEN 'technical' THEN 'technical' WHEN 'environment' THEN 'environmental' WHEN 'rental' THEN 'tenant' WHEN 'tax' THEN 'tax' WHEN 'financial' THEN 'financial' ELSE NULL END
                                                                      FROM dd_item_types_immo t JOIN dd_groups_immo g ON g.code = t.group_code WHERE t.code = d.item_type_code),
                     (SELECT code FROM risk_categories_immo ORDER BY sort LIMIT 1));
        INSERT INTO prospect_risks_immo (prospect_id, dd_item_id, risk_category_code, severity_code, title, description, status_code, cost_estimate, source_code)
        VALUES (d.prospect_id, v_id, v_cat, d.finding_severity_code, (SELECT name FROM dd_item_types_immo WHERE code = d.item_type_code), d.finding_text,
                (SELECT code FROM risk_statuses_immo ORDER BY sort LIMIT 1), d.estimated_cost, 'manual') RETURNING id INTO v_rid;
    END IF;
    RETURN immo_ok(jsonb_build_object('dd_item_id', v_id, 'status_code', d.status_code, 'risk_id', v_rid));
END
$$;

-- Risikobericht: Ampel, offene Risiken nach Kategorie, Kosten und Preiswirkung, fehlende Kernunterlagen. Legt eine Berichtszeile mit Momentaufnahme an.
-- Ampel: rot bei offener Schwere "blocking" oder Ausschlusskriterium, gelb bei offenen Warnungen oder fehlenden Kernunterlagen, sonst grün.
CREATE OR REPLACE FUNCTION immo_prospect_risk_report(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_pid  integer := immo_pj_int(p, 'prospect_id');
    v_save boolean := immo_pj_bool(p, 'save', true);
    v_risks jsonb; v_miss jsonb; v_cost numeric; v_price numeric; v_light text; v_snap jsonb; v_rid integer;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM prospects_immo WHERE id = v_pid) THEN PERFORM immo_raise('prospect_not_found', 'Kaufkandidat nicht gefunden', jsonb_build_object('prospect_id', v_pid)); END IF;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', r.id, 'category', r.risk_category_code, 'severity', r.severity_code, 'status', r.status_code, 'title', r.title, 'description', r.description,
              'cost_estimate', r.cost_estimate, 'negotiation_ask', r.negotiation_ask, 'dd_item_id', r.dd_item_id) ORDER BY r.risk_category_code, r.id), '[]'::jsonb),
           COALESCE(SUM(r.cost_estimate) FILTER (WHERE r.status_code NOT IN ('mitigated')), 0)
      INTO v_risks, v_cost FROM prospect_risks_immo r WHERE r.prospect_id = v_pid;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('dd_item_id', d.id, 'item_type_code', d.item_type_code, 'name', t.name, 'status_code', d.status_code, 'risk_if_missing', t.risk_if_missing) ORDER BY t.sort), '[]'::jsonb)
      INTO v_miss FROM prospect_dd_items_immo d JOIN dd_item_types_immo t ON t.code = d.item_type_code
     WHERE d.prospect_id = v_pid AND t.is_core IS NOT FALSE AND d.status_code IN ('open', 'requested');
    SELECT COALESCE(SUM(d.price_effect), 0) INTO v_price FROM prospect_dd_items_immo d WHERE d.prospect_id = v_pid;
    v_light := CASE
        WHEN EXISTS (SELECT 1 FROM prospect_risks_immo r WHERE r.prospect_id = v_pid AND (r.status_code = 'deal_breaker' OR (r.severity_code = 'blocking' AND r.status_code IN ('open')))) THEN 'red'
        WHEN EXISTS (SELECT 1 FROM prospect_risks_immo r WHERE r.prospect_id = v_pid AND r.severity_code = 'warning' AND r.status_code = 'open') OR jsonb_array_length(v_miss) > 0 THEN 'yellow'
        ELSE 'green' END;
    v_snap := jsonb_build_object('traffic_light', v_light, 'risks', v_risks, 'missing_core_documents', v_miss, 'open_risk_cost', v_cost, 'price_effect_total', v_price, 'report_date', CURRENT_DATE);
    IF v_save THEN
        INSERT INTO prospect_risk_reports_immo (prospect_id, report_date, snapshot, traffic_light_code) VALUES (v_pid, CURRENT_DATE, v_snap, v_light) RETURNING id INTO v_rid;
    END IF;
    RETURN immo_ok(v_snap || jsonb_build_object('prospect_id', v_pid, 'report_id', v_rid));
END
$$;

-- D  Finanzierungsangebote vergleichen ---------------------------------------------------------------------------------

-- Vergleich der Angebote einer Anfrage (inquiry_id) oder eines Kandidaten (prospect_id): Gesamtkosten in der Zinsbindung (Zinsen + Gebühr + Disagio),
-- Restschuld am Ende der Bindung, Rang nach Gesamtkosten. Fehlt die Rate, wird sie aus Nominalzins und Tilgung gerechnet.
CREATE OR REPLACE FUNCTION immo_financing_compare(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_inq integer := immo_pj_int(p, 'inquiry_id');
    v_pid integer := immo_pj_int(p, 'prospect_id');
    o     financing_offers_immo%ROWTYPE;
    v_rows jsonb := '[]'::jsonb;
    v_bal numeric; v_rate numeric; v_m integer; v_i numeric; v_tot numeric; v_n integer; v_ins numeric;
BEGIN
    IF v_inq IS NULL AND v_pid IS NULL THEN PERFORM immo_raise('param', 'Anfrage oder Kaufkandidat erforderlich', jsonb_build_object('field', 'inquiry_id')); END IF;
    FOR o IN SELECT fo.* FROM financing_offers_immo fo JOIN financing_inquiries_immo fi ON fi.id = fo.inquiry_id
              WHERE (v_inq IS NOT NULL AND fo.inquiry_id = v_inq) OR (v_inq IS NULL AND fi.prospect_id = v_pid) ORDER BY fo.id
    LOOP
        v_n := COALESCE(o.fixed_years, 10) * 12;
        v_rate := COALESCE(o.instalment_amount, o.loan_amount * (COALESCE(o.nominal_rate_pct, 0) + COALESCE(o.repayment_pct, 0)) / 100 / 12);
        v_bal := o.loan_amount; v_tot := 0;
        FOR v_m IN 1 .. v_n LOOP
            EXIT WHEN v_bal <= 0.005;
            v_i := v_bal * COALESCE(o.nominal_rate_pct, 0) / 100 / 12;
            v_tot := v_tot + v_i;
            v_bal := v_bal - LEAST(GREATEST(v_rate - v_i, 0), v_bal);
        END LOOP;
        v_ins := round(v_tot + COALESCE(o.fee_amount, 0) + COALESCE(o.loan_amount * o.disagio_pct / 100, 0), 2);
        v_rows := v_rows || jsonb_build_object('offer_id', o.id, 'lender_party_id', o.lender_party_id, 'status_code', o.status_code, 'loan_amount', o.loan_amount, 'nominal_rate_pct', o.nominal_rate_pct,
            'effective_rate_pct', o.effective_rate_pct, 'fixed_years', o.fixed_years, 'repayment_pct', o.repayment_pct, 'instalment_monthly', round(v_rate, 2), 'special_repayment_pct', o.special_repayment_pct,
            'interest_over_fixation', round(v_tot, 2), 'total_cost_over_fixed', v_ins, 'remaining_debt_at_fixed_end', round(GREATEST(v_bal, 0), 2), 'valid_until', o.valid_until,
            'expired', COALESCE(o.valid_until < CURRENT_DATE, false), 'conditions', o.conditions);
        UPDATE financing_offers_immo SET total_cost_over_fixed = v_ins, remaining_debt_at_fixed_end = round(GREATEST(v_bal, 0), 2), instalment_amount = COALESCE(instalment_amount, round(v_rate, 2)) WHERE id = o.id;
    END LOOP;
    SELECT COALESCE(jsonb_agg(x || jsonb_build_object('rank', rk) ORDER BY rk), '[]'::jsonb) INTO v_rows
      FROM (SELECT x, rank() OVER (ORDER BY (x ->> 'total_cost_over_fixed')::numeric / NULLIF((x ->> 'loan_amount')::numeric, 0), (x ->> 'remaining_debt_at_fixed_end')::numeric) AS rk
              FROM jsonb_array_elements(v_rows) x) q;
    RETURN immo_ok(jsonb_build_object('inquiry_id', v_inq, 'prospect_id', v_pid, 'offers', v_rows, 'best_offer_id', (v_rows -> 0 ->> 'offer_id')::integer));
END
$$;

-- E  Kandidat verwerfen -----------------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_prospect_reject(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_pid integer := immo_pj_int(p, 'prospect_id');
    v_rs  text := immo_pj_text(p, 'reason');
BEGIN
    v_rs := COALESCE(v_rs, immo_pj_text(p, 'rejection_reason_code'));
    IF NOT EXISTS (SELECT 1 FROM prospects_immo WHERE id = v_pid) THEN PERFORM immo_raise('prospect_not_found', 'Kaufkandidat nicht gefunden', jsonb_build_object('prospect_id', v_pid)); END IF;
    IF v_rs IS NULL OR NOT EXISTS (SELECT 1 FROM prospect_rejection_reasons_immo WHERE code = v_rs) THEN PERFORM immo_raise('param', 'Ablehnungsgrund fehlt oder unbekannt', jsonb_build_object('reason', v_rs)); END IF;
    IF EXISTS (SELECT 1 FROM prospects_immo WHERE id = v_pid AND acquisition_id IS NOT NULL) THEN PERFORM immo_raise('prospect_converted', 'Der Kandidat ist bereits in den Bestand überführt', jsonb_build_object('prospect_id', v_pid)); END IF;
    UPDATE prospects_immo SET status_code = 'rejected', rejection_reason_code = v_rs, rejection_text = immo_pj_text(p, 'text'), decision_on = CURRENT_DATE,
        reconsider_on = immo_pj_date(p, 'reconsider_on'), reconsider_if_price_below = immo_p4_num(p, 'reconsider_if_price_below') WHERE id = v_pid;
    RETURN immo_ok(jsonb_build_object('prospect_id', v_pid, 'status_code', 'rejected', 'reason', v_rs));
END
$$;

-- F  Vollzugsprüfung ---------------------------------------------------------------------------------------------------

-- Prüft die Vollzugsbedingungen eines Erwerbs: Fälligkeit des Kaufpreises erst, wenn alle zahlungsblockierenden Bedingungen erfüllt/verzichtet/nicht anwendbar sind;
-- Eigentumsumschreibung entsprechend für eigentumsblockierende. Aktualisiert acquisition_payments.blocked_by_condition (true, solange eine zahlungsblockierende Bedingung offen ist).
CREATE OR REPLACE FUNCTION immo_acquisition_closing_check(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_aid integer := immo_pj_int(p, 'acquisition_id');
    v_open jsonb; v_pay boolean; v_own boolean; v_all jsonb; v_first text;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM acquisitions_immo WHERE id = v_aid) THEN PERFORM immo_raise('acquisition_not_found', 'Erwerb nicht gefunden', jsonb_build_object('acquisition_id', v_aid)); END IF;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('condition_id', c.id, 'condition_type_code', c.condition_type_code, 'name', t.name, 'status_code', c.status_code, 'due_on', c.due_on,
              'blocks_payment', COALESCE(t.blocks_payment, false), 'blocks_ownership', COALESCE(t.blocks_ownership, false), 'overdue', COALESCE(c.due_on < CURRENT_DATE, false)) ORDER BY t.sort), '[]'::jsonb)
      INTO v_all FROM transaction_conditions_immo c JOIN transaction_condition_types_immo t ON t.code = c.condition_type_code WHERE c.acquisition_id = v_aid;
    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_open FROM jsonb_array_elements(v_all) x
     WHERE x ->> 'status_code' NOT IN ('fulfilled', 'waived', 'not_applicable');
    v_pay := NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_open) x WHERE (x ->> 'blocks_payment')::boolean);
    v_own := NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_open) x WHERE (x ->> 'blocks_ownership')::boolean);
    SELECT x ->> 'name' INTO v_first FROM jsonb_array_elements(v_open) x WHERE (x ->> 'blocks_payment')::boolean LIMIT 1;
    IF immo_pj_bool(p, 'update_payments', true) THEN
        UPDATE acquisition_payments_immo SET blocked_by_condition = NOT v_pay
         WHERE acquisition_id = v_aid AND paid_on IS NULL AND payment_kind_code IN ('purchase_price', 'seller_account', 'notary_escrow', 'lien_payoff');
    END IF;
    RETURN immo_ok(jsonb_build_object('acquisition_id', v_aid, 'payment_due_allowed', v_pay, 'ownership_transfer_allowed', v_own, 'open_conditions', v_open, 'conditions', v_all));
END
$$;

-- G  Umwandlung Kandidat in Bestand --------------------------------------------------------------------------------------

-- Legt aus dem Kandidaten Grundstück, Haus, Einheiten, Eigentum und Erwerb mit Objekten und Nebenkosten an, ohne Neueingabe. Idempotent: ein zweiter Aufruf
-- liefert den bestehenden Erwerb. Nutzlast: {prospect_id, deed_date?, transfer_date?, purchase_price?, building_type_code?, valid_from?}
CREATE OR REPLACE FUNCTION immo_prospect_convert(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_pid integer := immo_pj_int(p, 'prospect_id');
    pr    prospects_immo%ROWTYPE;
    v_plot integer; v_bld integer; v_aid integer; v_u integer;
    v_deed date; v_from date; v_price numeric; v_btype text; v_dtype text; v_calc record; v_units jsonb := '[]'::jsonb; pu record; v_cost record;
BEGIN
    SELECT * INTO pr FROM prospects_immo WHERE id = v_pid FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('prospect_not_found', 'Kaufkandidat nicht gefunden', jsonb_build_object('prospect_id', v_pid)); END IF;
    IF pr.acquisition_id IS NOT NULL THEN
        RETURN immo_ok(jsonb_build_object('prospect_id', v_pid, 'acquisition_id', pr.acquisition_id, 'already_converted', true));
    END IF;
    IF pr.owner_id IS NULL THEN PERFORM immo_raise('param', 'Der Kandidat hat keinen Eigentümer', jsonb_build_object('field', 'owner_id')); END IF;
    v_deed := COALESCE(immo_pj_date(p, 'deed_date'), CURRENT_DATE);
    v_from := COALESCE(immo_pj_date(p, 'valid_from'), v_deed);
    SELECT * INTO v_calc FROM prospect_calcs_immo c WHERE c.prospect_id = v_pid AND c.scenario_code = 'base' ORDER BY c.calc_date DESC, c.id DESC LIMIT 1;
    v_price := COALESCE(immo_p4_num(p, 'purchase_price'), pr.asking_price, v_calc.purchase_price);
    IF v_price IS NULL THEN PERFORM immo_raise('param', 'Der Kaufpreis fehlt', jsonb_build_object('field', 'purchase_price')); END IF;
    v_btype := COALESCE(immo_pj_text(p, 'building_type_code'), pr.building_type_code, (SELECT code FROM building_types_immo WHERE active ORDER BY sort LIMIT 1));
    v_dtype := COALESCE(immo_pj_text(p, 'default_unit_type_code'), (SELECT code FROM unit_types_immo WHERE active ORDER BY sort LIMIT 1));

    INSERT INTO plots_immo (name, street, zipcode, city, locality, municipality_code, latitude, longitude, valid_from)
    VALUES (COALESCE(pr.title, pr.street, 'Grundstück'), pr.street, pr.zipcode, pr.city, pr.locality, pr.municipality_code, pr.latitude, pr.longitude, v_from) RETURNING id INTO v_plot;
    INSERT INTO buildings_immo (name, building_type_code, street, zipcode, city, locality, municipality_code, latitude, longitude, year_built, valid_from)
    VALUES (COALESCE(pr.title, pr.street, 'Gebäude'), v_btype, pr.street, pr.zipcode, pr.city, pr.locality, pr.municipality_code, pr.latitude, pr.longitude, pr.year_built, v_from) RETURNING id INTO v_bld;
    INSERT INTO ownerships_immo (plot_id, holder_owner_id, ownership_form_code, share_numerator, share_denominator, acquired_by, valid_from)
    VALUES (v_plot, pr.owner_id, (SELECT code FROM ownership_forms_immo ORDER BY sort LIMIT 1), 1, 1, pr.acquisition_kind_code, v_from);
    INSERT INTO ownerships_immo (building_id, holder_owner_id, ownership_form_code, share_numerator, share_denominator, acquired_by, valid_from)
    VALUES (v_bld, pr.owner_id, (SELECT code FROM ownership_forms_immo ORDER BY sort LIMIT 1), 1, 1, pr.acquisition_kind_code, v_from);

    INSERT INTO acquisitions_immo (acquisition_kind_code, status_code, owner_id, title, counterparty_party_id, deed_date, acquisition_date, transfer_date, purchase_price, split_method_code,
                                   takes_over_leases, grest_region_code, source_code, share_numerator, share_denominator)
    VALUES (COALESCE(pr.acquisition_kind_code, (SELECT code FROM acquisition_kinds_immo ORDER BY sort LIMIT 1)), (SELECT code FROM acquisition_statuses_immo ORDER BY sort LIMIT 1), pr.owner_id,
            COALESCE(pr.title, pr.street), pr.seller_party_id, v_deed, v_deed, immo_pj_date(p, 'transfer_date'), v_price, NULL,
            EXISTS (SELECT 1 FROM prospect_units_immo u WHERE u.prospect_id = v_pid AND NOT COALESCE(u.is_vacant, false)), v_calc.grest_region_code, 'manual', 1, 1) RETURNING id INTO v_aid;
    INSERT INTO acquisition_objects_immo (acquisition_id, plot_id, area_m2, share_numerator, share_denominator, price_share) VALUES (v_aid, v_plot, pr.plot_area_m2, 1, 1, v_price);
    INSERT INTO acquisition_objects_immo (acquisition_id, building_id, share_numerator, share_denominator) VALUES (v_aid, v_bld, 1, 1);
    INSERT INTO prospect_conversion_map_immo (prospect_id, acquisition_id, source_table, source_id, target_table, target_id) VALUES
        (v_pid, v_aid, 'prospects_immo', v_pid, 'plots_immo', v_plot), (v_pid, v_aid, 'prospects_immo', v_pid, 'buildings_immo', v_bld), (v_pid, v_aid, 'prospects_immo', v_pid, 'acquisitions_immo', v_aid);

    FOR pu IN SELECT * FROM prospect_units_immo WHERE prospect_id = v_pid ORDER BY id LOOP
        INSERT INTO units_immo (building_id, name, unit_type_code, floor_label, valid_from) VALUES (v_bld, pu.label, COALESCE(pu.unit_type_code, v_dtype), pu.floor_label, v_from) RETURNING id INTO v_u;
        INSERT INTO acquisition_objects_immo (acquisition_id, unit_id, area_m2) VALUES (v_aid, v_u, pu.area_m2);
        INSERT INTO prospect_conversion_map_immo (prospect_id, acquisition_id, source_table, source_id, target_table, target_id) VALUES (v_pid, v_aid, 'prospect_units_immo', pu.id, 'units_immo', v_u);
        v_units := v_units || jsonb_build_object('prospect_unit_id', pu.id, 'unit_id', v_u);
    END LOOP;

    -- Erwerbsnebenkosten aus der Basiskalkulation als geschätzte Posten
    IF v_calc.id IS NOT NULL THEN
        FOR v_cost IN SELECT * FROM (VALUES ('grunderwerbsteuer', v_calc.result -> 'closing_costs' ->> 'grest'), ('notary', v_calc.result -> 'closing_costs' ->> 'notary'),
                                            ('land_register_fee', v_calc.result -> 'closing_costs' ->> 'register'), ('broker', v_calc.result -> 'closing_costs' ->> 'broker'),
                                            ('other_acquisition', v_calc.result -> 'closing_costs' ->> 'other')) t(code, amt) WHERE t.amt::numeric > 0
        LOOP
            INSERT INTO acquisition_costs_immo (acquisition_id, cost_type_code, amount, is_estimated, source_code) VALUES (v_aid, v_cost.code, v_cost.amt::numeric, true, 'calculation');
        END LOOP;
    END IF;
    UPDATE prospects_immo SET acquisition_id = v_aid, status_code = 'converted', decision_on = CURRENT_DATE WHERE id = v_pid;
    PERFORM immo_process_signal('acquisition.converted', 'acquisition', v_aid::bigint, jsonb_build_object('prospect_id', v_pid, 'plot_id', v_plot, 'building_id', v_bld));
    RETURN immo_ok(jsonb_build_object('prospect_id', v_pid, 'acquisition_id', v_aid, 'plot_id', v_plot, 'building_id', v_bld, 'units', v_units, 'already_converted', false));
END
$$;

-- H  Kaufpreisaufteilung ----------------------------------------------------------------------------------------------

-- Vorschlag je Methode (contract_stated, bmf_tool, sachwert_ratio, appraisal, manual); schreibt nichts.
-- Eingaben: land_value / building_value (Gutachten, Vertrag), land_share_pct (Verhältnis), land_value_per_m2 (Bodenrichtwert mit Grundstücksfläche area_m2), outdoor, inventory
CREATE OR REPLACE FUNCTION immo_price_split_suggest(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_aid integer := immo_pj_int(p, 'acquisition_id');
    a     acquisitions_immo%ROWTYPE;
    v_m   text := COALESCE(immo_pj_text(p, 'split_method_code'), 'contract_stated');
    v_pr  numeric; v_out numeric := COALESCE(immo_p4_num(p, 'outdoor'), 0); v_inv numeric := COALESCE(immo_p4_num(p, 'inventory'), 0);
    v_land numeric; v_bld numeric; v_area numeric; v_warn jsonb := '[]'::jsonb; v_share numeric; v_net numeric;
BEGIN
    SELECT * INTO a FROM acquisitions_immo WHERE id = v_aid;
    IF NOT FOUND THEN PERFORM immo_raise('acquisition_not_found', 'Erwerb nicht gefunden', jsonb_build_object('acquisition_id', v_aid)); END IF;
    IF NOT EXISTS (SELECT 1 FROM acquisition_split_methods_immo WHERE code = v_m) THEN PERFORM immo_raise('param', 'Unbekannte Aufteilungsmethode', jsonb_build_object('split_method_code', v_m)); END IF;
    v_pr := COALESCE(immo_p4_num(p, 'purchase_price'), a.purchase_price);
    IF v_pr IS NULL THEN PERFORM immo_raise('param', 'Kaufpreis fehlt', jsonb_build_object('field', 'purchase_price')); END IF;
    v_net := v_pr - v_out - v_inv;
    IF v_m = 'contract_stated' THEN
        v_land := COALESCE(immo_p4_num(p, 'land_value'), a.price_land); v_bld := COALESCE(immo_p4_num(p, 'building_value'), a.price_building);
        v_out := COALESCE(NULLIF(v_out, 0), a.price_outdoor, 0); v_inv := COALESCE(NULLIF(v_inv, 0), a.price_inventory, 0);
        IF v_land IS NULL AND v_bld IS NOT NULL THEN v_land := v_pr - v_bld - v_out - v_inv; END IF;
        IF v_bld IS NULL AND v_land IS NOT NULL THEN v_bld := v_pr - v_land - v_out - v_inv; END IF;
    ELSIF v_m = 'bmf_tool' THEN
        v_area := COALESCE(immo_p4_num(p, 'area_m2'), (SELECT SUM(ao.area_m2) FROM acquisition_objects_immo ao WHERE ao.acquisition_id = v_aid AND ao.plot_id IS NOT NULL));
        IF immo_p4_num(p, 'land_value_per_m2') IS NULL OR v_area IS NULL THEN PERFORM immo_raise('param', 'Bodenrichtwert und Grundstücksfläche erforderlich', jsonb_build_object('field', 'land_value_per_m2')); END IF;
        -- Anteil des Bodenwerts am Gesamtwert (Bodenwert + Gebäudesachwert), dieser auf den Kaufpreis übertragen
        IF immo_p4_num(p, 'building_value') IS NULL THEN PERFORM immo_raise('param', 'Gebäudewert (Sachwert) erforderlich', jsonb_build_object('field', 'building_value')); END IF;
        v_share := immo_p4_num(p, 'land_value_per_m2') * v_area / (immo_p4_num(p, 'land_value_per_m2') * v_area + immo_p4_num(p, 'building_value'));
        v_land := round(v_net * v_share, 2); v_bld := v_net - v_land;
    ELSIF v_m = 'sachwert_ratio' THEN
        v_share := immo_p4_num(p, 'land_share_pct');
        IF v_share IS NULL THEN PERFORM immo_raise('param', 'Bodenanteil in Prozent erforderlich', jsonb_build_object('field', 'land_share_pct')); END IF;
        v_land := round(v_net * v_share / 100, 2); v_bld := v_net - v_land;
    ELSE
        v_land := immo_p4_num(p, 'land_value'); v_bld := immo_p4_num(p, 'building_value');
        IF v_land IS NULL AND v_bld IS NOT NULL THEN v_land := v_net - v_bld; END IF;
        IF v_bld IS NULL AND v_land IS NOT NULL THEN v_bld := v_net - v_land; END IF;
    END IF;
    IF v_land IS NULL OR v_bld IS NULL THEN PERFORM immo_raise('param', 'Für diese Methode fehlen Werte', jsonb_build_object('split_method_code', v_m)); END IF;
    IF abs(v_land + v_bld + v_out + v_inv - v_pr) > 0.01 THEN
        v_warn := v_warn || jsonb_build_object('code', 'SPLIT_SUM', 'text', 'Die Teile ergeben nicht den Kaufpreis', 'difference', round(v_pr - v_land - v_bld - v_out - v_inv, 2));
    END IF;
    IF v_land < 0 OR v_bld < 0 THEN v_warn := v_warn || jsonb_build_object('code', 'SPLIT_NEGATIVE', 'text', 'Ein Anteil ist negativ'); END IF;
    IF v_pr > 0 AND v_land / v_pr < 0.05 THEN v_warn := v_warn || jsonb_build_object('code', 'SPLIT_LAND_LOW', 'text', 'Bodenanteil unter 5 Prozent, Finanzamt kann abweichen'); END IF;
    RETURN immo_ok(jsonb_build_object('acquisition_id', v_aid, 'split_method_code', v_m, 'purchase_price', v_pr, 'price_land', round(v_land, 2), 'price_building', round(v_bld, 2),
        'price_outdoor', v_out, 'price_inventory', v_inv, 'land_share_pct', round(v_land / v_pr * 100, 2), 'building_share_pct', round(v_bld / v_pr * 100, 2), 'warnings', v_warn));
END
$$;

-- Übernimmt den Vorschlag in den Erwerb (nur bei stimmiger Summe) und verteilt ihn auf Grundstück und Gebäude, wenn je genau ein Objekt vorhanden ist
CREATE OR REPLACE FUNCTION immo_price_split_apply(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_s jsonb := immo_price_split_suggest(p);
    v_aid integer := immo_pj_int(p, 'acquisition_id');
BEGIN
    IF jsonb_array_length(v_s -> 'warnings') > 0 AND EXISTS (SELECT 1 FROM jsonb_array_elements(v_s -> 'warnings') w WHERE w ->> 'code' IN ('SPLIT_SUM', 'SPLIT_NEGATIVE')) THEN
        PERFORM immo_raise('split_invalid', 'Die Aufteilung ist nicht stimmig', jsonb_build_object('warnings', v_s -> 'warnings'));
    END IF;
    UPDATE acquisitions_immo SET price_land = (v_s ->> 'price_land')::numeric, price_building = (v_s ->> 'price_building')::numeric, price_outdoor = (v_s ->> 'price_outdoor')::numeric,
        price_inventory = (v_s ->> 'price_inventory')::numeric, split_method_code = v_s ->> 'split_method_code', split_source_code = COALESCE(immo_pj_text(p, 'split_source_code'), 'calculation'),
        split_note = COALESCE(immo_pj_text(p, 'note'), split_note), purchase_price = COALESCE(purchase_price, (v_s ->> 'purchase_price')::numeric) WHERE id = v_aid;
    IF (SELECT COUNT(*) FROM acquisition_objects_immo WHERE acquisition_id = v_aid AND plot_id IS NOT NULL) = 1 THEN
        UPDATE acquisition_objects_immo SET price_land = (v_s ->> 'price_land')::numeric WHERE acquisition_id = v_aid AND plot_id IS NOT NULL;
    END IF;
    IF (SELECT COUNT(*) FROM acquisition_objects_immo WHERE acquisition_id = v_aid AND building_id IS NOT NULL) = 1 THEN
        UPDATE acquisition_objects_immo SET price_building = (v_s ->> 'price_building')::numeric WHERE acquisition_id = v_aid AND building_id IS NOT NULL;
    END IF;
    RETURN immo_ok(v_s || jsonb_build_object('applied', true));
END
$$;

-- I  Eintritt in Mietverhältnisse (§ 566 BGB) und Abgrenzung ------------------------------------------------------------

-- Übernahmeliste: je Mietverhältnis der erworbenen Einheiten (und je vermietete Kandidateneinheit) eine Zeile; wiederholbar ohne Dubletten
CREATE OR REPLACE FUNCTION immo_acquisition_takeover_prepare(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_aid integer := immo_pj_int(p, 'acquisition_id');
    a     acquisitions_immo%ROWTYPE;
    v_n1  integer; v_n2 integer; v_eff date;
BEGIN
    SELECT * INTO a FROM acquisitions_immo WHERE id = v_aid;
    IF NOT FOUND THEN PERFORM immo_raise('acquisition_not_found', 'Erwerb nicht gefunden', jsonb_build_object('acquisition_id', v_aid)); END IF;
    v_eff := COALESCE(immo_pj_date(p, 'effective_date'), a.transfer_date);
    INSERT INTO acquisition_lease_takeovers_immo (acquisition_id, contract_id, takeover_status_code, effective_date)
    SELECT DISTINCT v_aid, co.contract_id, 'to_review', v_eff
      FROM acquisition_objects_immo ao
      JOIN contract_objects_immo co ON (co.unit_id = ao.unit_id OR co.building_id = ao.building_id OR co.plot_id = ao.plot_id)
      JOIN contracts_immo c ON c.id = co.contract_id
     WHERE ao.acquisition_id = v_aid AND c.contract_type_code NOT IN ('loan_in', 'loan_out') AND COALESCE(c.status_code, '') <> 'ended'
       AND NOT EXISTS (SELECT 1 FROM acquisition_lease_takeovers_immo t WHERE t.acquisition_id = v_aid AND t.contract_id = co.contract_id);
    GET DIAGNOSTICS v_n1 = ROW_COUNT;
    INSERT INTO acquisition_lease_takeovers_immo (acquisition_id, prospect_unit_id, takeover_status_code, effective_date, deposit_expected, prepayment_state_text)
    SELECT v_aid, u.id, 'to_review', v_eff, u.deposit_amount, NULL
      FROM prospects_immo pr JOIN prospect_units_immo u ON u.prospect_id = pr.id
     WHERE pr.acquisition_id = v_aid AND NOT COALESCE(u.is_vacant, false)
       AND NOT EXISTS (SELECT 1 FROM acquisition_lease_takeovers_immo t WHERE t.acquisition_id = v_aid AND t.prospect_unit_id = u.id);
    GET DIAGNOSTICS v_n2 = ROW_COUNT;
    RETURN immo_ok(jsonb_build_object('acquisition_id', v_aid, 'created_contracts', v_n1, 'created_prospect_units', v_n2, 'effective_date', v_eff,
        'legal_note', '§ 566 BGB: Der Erwerber tritt mit Eigentumsumschreibung in die Rechte und Pflichten ein; Kaution nach § 566a BGB',
        'takeovers', (SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY t.id), '[]'::jsonb) FROM acquisition_lease_takeovers_immo t WHERE t.acquisition_id = v_aid)));
END
$$;

-- Abgrenzung zum Stichtag (Übergang): Verkäufer- und Käuferanteil einer Zahlung über einen Zeitraum, taggenau (day_exact) oder nach 30/360 (thirty_360).
-- Nutzlast: {acquisition_id, proration_kind_code, period_from, period_to, total_amount, cutoff_date?, method_code?}
CREATE OR REPLACE FUNCTION immo_acquisition_proration(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_aid integer := immo_pj_int(p, 'acquisition_id');
    a     acquisitions_immo%ROWTYPE;
    v_k   text := immo_pj_text(p, 'proration_kind_code');
    v_m   text := COALESCE(immo_pj_text(p, 'method_code'), 'day_exact');
    v_cut date; v_f date := immo_pj_date(p, 'period_from'); v_t date := immo_pj_date(p, 'period_to');
    v_tot numeric := immo_p4_num(p, 'total_amount'); v_days numeric; v_sd numeric; v_seller numeric; v_id bigint;
BEGIN
    SELECT * INTO a FROM acquisitions_immo WHERE id = v_aid;
    IF NOT FOUND THEN PERFORM immo_raise('acquisition_not_found', 'Erwerb nicht gefunden', jsonb_build_object('acquisition_id', v_aid)); END IF;
    IF v_k IS NULL OR NOT EXISTS (SELECT 1 FROM proration_kinds_immo WHERE code = v_k) THEN PERFORM immo_raise('param', 'Art der Abgrenzung fehlt oder unbekannt', jsonb_build_object('proration_kind_code', v_k)); END IF;
    IF NOT EXISTS (SELECT 1 FROM proration_methods_immo WHERE code = v_m) OR v_m NOT IN ('day_exact', 'thirty_360') THEN PERFORM immo_raise('param', 'Methode wird nicht unterstützt', jsonb_build_object('method_code', v_m)); END IF;
    IF v_f IS NULL OR v_t IS NULL OR v_t < v_f OR v_tot IS NULL THEN PERFORM immo_raise('param', 'Zeitraum und Betrag erforderlich', jsonb_build_object('field', 'period_from')); END IF;
    v_cut := COALESCE(immo_pj_date(p, 'cutoff_date'), a.transfer_date);
    IF v_cut IS NULL THEN PERFORM immo_raise('param', 'Stichtag fehlt (Übergangstag)', jsonb_build_object('field', 'cutoff_date')); END IF;
    -- Verkäufer trägt die Tage vor dem Stichtag, der Käufer ab dem Stichtag
    IF v_m = 'day_exact' THEN
        v_days := (v_t - v_f) + 1; v_sd := GREATEST(0, LEAST(v_cut - v_f, v_days));
    ELSE
        v_days := immo_p4_days360(v_f, v_t + 1); v_sd := GREATEST(0, LEAST(immo_p4_days360(v_f, v_cut), v_days));
    END IF;
    v_seller := round(v_tot * v_sd / NULLIF(v_days, 0), 2);
    INSERT INTO acquisition_prorations_immo (acquisition_id, proration_kind_code, period_from, period_to, cutoff_date, total_amount, seller_share, buyer_share, method_code, contract_id, note)
    VALUES (v_aid, v_k, v_f, v_t, v_cut, v_tot, v_seller, v_tot - v_seller, v_m, immo_pj_int(p, 'contract_id'), immo_pj_text(p, 'note')) RETURNING id INTO v_id;
    RETURN immo_ok(jsonb_build_object('proration_id', v_id, 'acquisition_id', v_aid, 'cutoff_date', v_cut, 'days_total', v_days, 'days_seller', v_sd, 'seller_share', v_seller, 'buyer_share', v_tot - v_seller));
END
$$;

-- Startet die Überwachung der anschaffungsnahen Herstellungskosten (Frist und Grenze aus den Rechtsparametern); idempotent je Erwerb und Gebäude
CREATE OR REPLACE FUNCTION immo_ank_watch_start(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_aid integer := immo_pj_int(p, 'acquisition_id');
    a     acquisitions_immo%ROWTYPE;
    v_b   jsonb; v_ak numeric; v_from date; v_n integer := 0; v_bid integer; v_thr numeric; v_warn numeric; v_yrs integer;
BEGIN
    SELECT * INTO a FROM acquisitions_immo WHERE id = v_aid;
    IF NOT FOUND THEN PERFORM immo_raise('acquisition_not_found', 'Erwerb nicht gefunden', jsonb_build_object('acquisition_id', v_aid)); END IF;
    v_from := COALESCE(a.transfer_date, a.acquisition_date);
    IF v_from IS NULL THEN PERFORM immo_raise('param', 'Übergangstag fehlt', jsonb_build_object('field', 'transfer_date')); END IF;
    v_b := immo_acquisition_basis(v_aid);
    v_ak := (v_b -> 'base' ->> 'building')::numeric;
    IF v_ak IS NULL OR v_ak <= 0 THEN PERFORM immo_raise('split_missing', 'Ohne Kaufpreisaufteilung kein Gebäudeanteil für die 15-Prozent-Grenze', jsonb_build_object('acquisition_id', v_aid)); END IF;
    v_thr := immo_p4_preq('tax.ank_threshold_pct', v_from, a.owner_id);
    v_warn := immo_p4_preq('tax.ank_warn_pct', v_from, a.owner_id);
    v_yrs := immo_p4_preq('tax.ank_window_years', v_from, a.owner_id)::integer;
    FOR v_bid IN SELECT DISTINCT building_id FROM acquisition_objects_immo WHERE acquisition_id = v_aid AND building_id IS NOT NULL LOOP
        INSERT INTO ank_watches_immo (acquisition_id, building_id, window_start, window_end, base_building_cost, threshold_pct, warn_at_pct, status_code)
        SELECT v_aid, v_bid, v_from, immo_add_months(v_from, v_yrs * 12), v_ak, v_thr, v_warn, (SELECT code FROM ank_statuses_immo ORDER BY sort LIMIT 1)
         WHERE NOT EXISTS (SELECT 1 FROM ank_watches_immo w WHERE w.acquisition_id = v_aid AND w.building_id = v_bid);
        v_n := v_n + 1;
    END LOOP;
    RETURN immo_ok(jsonb_build_object('acquisition_id', v_aid, 'watches', v_n, 'window_start', v_from, 'window_end', immo_add_months(v_from, v_yrs * 12), 'base_building_cost', v_ak,
        'threshold_amount', round(v_ak * v_thr / 100, 2)));
END
$$;

COMMENT ON FUNCTION immo_prospect_calc_core(jsonb) IS 'Immo: reiner Rechenkern der Ankaufskalkulation (Nebenkosten, Renditen, Cashflow, Steuer, Schuldendienstdeckung); fehlende Sätze stehen in missing';
COMMENT ON FUNCTION immo_prospect_calc(jsonb) IS 'Immo: Ankaufskalkulation eines Kandidaten mit Basisfall und Szenarien (set/add); schreibt prospect_calcs_immo idempotent';
COMMENT ON FUNCTION immo_prospect_costs(jsonb) IS 'Immo: Erwerbsnebenkosten vorab (Grunderwerbsteuer nach Land aus den Rechtsparametern)';
COMMENT ON FUNCTION immo_prospect_compare(jsonb) IS 'Immo: Vergleich mehrerer Kandidaten nach Kennzahl oder gewichteter Rangsumme';
COMMENT ON FUNCTION immo_prospect_dd_init(jsonb) IS 'Immo: legt die Due-Diligence-Prüfpunkte eines Kandidaten aus dem Katalog an';
COMMENT ON FUNCTION immo_prospect_dd_set(jsonb) IS 'Immo: setzt Stand und Befund eines Prüfpunkts, legt bei Befund ein Risiko an';
COMMENT ON FUNCTION immo_prospect_risk_report(jsonb) IS 'Immo: Risikobericht mit Ampel, offenen Risiken und fehlenden Kernunterlagen';
COMMENT ON FUNCTION immo_financing_compare(jsonb) IS 'Immo: Vergleich der Finanzierungsangebote nach Gesamtkosten in der Zinsbindung';
COMMENT ON FUNCTION immo_prospect_reject(jsonb) IS 'Immo: Kandidat verwerfen mit Grund und optionaler Wiedervorlage';
COMMENT ON FUNCTION immo_acquisition_closing_check(jsonb) IS 'Immo: Vollzugsprüfung, Kaufpreisfälligkeit erst bei erfüllten Bedingungen';
COMMENT ON FUNCTION immo_prospect_convert(jsonb) IS 'Immo: Kandidat in Bestand umwandeln (Grundstück, Haus, Einheiten, Eigentum, Erwerb), idempotent';
COMMENT ON FUNCTION immo_price_split_suggest(jsonb) IS 'Immo: Vorschlag zur Kaufpreisaufteilung je Methode';
COMMENT ON FUNCTION immo_price_split_apply(jsonb) IS 'Immo: übernimmt die Kaufpreisaufteilung in den Erwerb';
COMMENT ON FUNCTION immo_acquisition_takeover_prepare(jsonb) IS 'Immo: Übernahmeliste der Mietverhältnisse (§ 566 BGB)';
COMMENT ON FUNCTION immo_acquisition_proration(jsonb) IS 'Immo: Abgrenzung zum Übergangstag, taggenau oder 30/360';
COMMENT ON FUNCTION immo_ank_watch_start(jsonb) IS 'Immo: startet die Überwachung der 15-Prozent-Grenze für anschaffungsnahe Herstellungskosten';
