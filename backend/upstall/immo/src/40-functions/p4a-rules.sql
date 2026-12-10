-- p4a-rules.sql: Paket P4: Prüfregeln der Bereiche Darlehen, Erwerb, Steuer, Abschreibung, Energieausweis, Betreiberpflichten, Versicherung, Gewährleistung, Bewerber.
-- Signatur jeder Regelfunktion: immo_rule_<code>(p_entity_id bigint, p_context jsonb) RETURNS jsonb, Liste von Befunden {message, details, fingerprint_parts}.
-- Die Regeln lesen nur; alle Rechenwerte kommen aus den Fachfunktionen (immo_ank_15pct, immo_loan_*, immo_energy_*) und den Rechtsparametern.

CREATE OR REPLACE FUNCTION immo_p4_fi(p_message text, p_details jsonb DEFAULT NULL, p_fingerprint text DEFAULT NULL) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
    SELECT jsonb_strip_nulls(jsonb_build_object('message', p_message, 'details', p_details, 'fingerprint_parts', p_fingerprint))
$$;

-- Befund eines Rechenergebnisses nach Code herausziehen (leere Liste, wenn der Code nicht vorkommt)
CREATE OR REPLACE FUNCTION immo_p4_finding_of(p_result jsonb, p_code text, p_message text, p_fp text DEFAULT NULL) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
    SELECT COALESCE((SELECT jsonb_build_array(immo_p4_fi(p_message, f, COALESCE(p_fp, p_code))) FROM jsonb_array_elements(COALESCE(p_result -> 'findings', '[]'::jsonb) || COALESCE(p_result -> 'warnings', '[]'::jsonb)) f WHERE f ->> 'code' = p_code LIMIT 1), '[]'::jsonb)
$$;

-- A  Erwerb ----------------------------------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_rule_acq_ank_15pct_exceeded(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM acquisitions_immo WHERE id = p_entity_id) THEN RETURN '[]'::jsonb; END IF;
    RETURN immo_p4_finding_of(immo_ank_15pct(p_entity_id::integer), 'ACQ-ANK-15PCT-EXCEEDED', 'Die Aufwendungen der ersten drei Jahre überschreiten 15 Prozent der Gebäudeanschaffungskosten, sind aber noch als sofort abziehbar eingeordnet');
END $$;
CREATE OR REPLACE FUNCTION immo_rule_acq_ank_15pct_near(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM acquisitions_immo WHERE id = p_entity_id) THEN RETURN '[]'::jsonb; END IF;
    RETURN immo_p4_finding_of(immo_ank_15pct(p_entity_id::integer), 'ACQ-ANK-15PCT-NEAR', 'Die Aufwendungen der ersten drei Jahre erreichen die Warnschwelle der 15-Prozent-Grenze');
END $$;
CREATE OR REPLACE FUNCTION immo_rule_acq_spec_own_use(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM acquisitions_immo WHERE id = p_entity_id) THEN RETURN '[]'::jsonb; END IF;
    RETURN immo_p4_finding_of(immo_speculation_check(p_entity_id::integer), 'ACQ-SPEC-OWN-USE', 'Selbstnutzung: voraussichtlich keine Steuerpflicht eines Veräußerungsgewinns, Nachweis über die Belegung führen');
END $$;
CREATE OR REPLACE FUNCTION immo_rule_acq_spec_period(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM acquisitions_immo WHERE id = p_entity_id) THEN RETURN '[]'::jsonb; END IF;
    RETURN immo_p4_finding_of(immo_speculation_check(p_entity_id::integer), 'ACQ-SPEC-PERIOD', 'Veräußerung innerhalb der Spekulationsfrist: ein Gewinn ist steuerpflichtig');
END $$;

CREATE OR REPLACE FUNCTION immo_rule_acq_cost_financing_ak(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_fin numeric; v_bld numeric; v_base numeric;
BEGIN
    SELECT COALESCE(SUM(amount), 0) INTO v_fin FROM acquisition_costs_immo WHERE acquisition_id = p_entity_id AND cost_type_code IN ('financing_land_charge', 'financing_other');
    IF v_fin <= 0 THEN RETURN '[]'::jsonb; END IF;
    v_bld := COALESCE((immo_acquisition_basis(p_entity_id::integer) -> 'base' ->> 'building')::numeric, 0);
    SELECT COALESCE(SUM(base_amount), 0) INTO v_base FROM depreciation_bases_immo WHERE acquisition_id = p_entity_id AND asset_type_code = (SELECT asset_type_code FROM depreciation_bases_immo WHERE acquisition_id = p_entity_id ORDER BY id LIMIT 1);
    IF v_base > v_bld + 0.01 AND v_base - v_bld <= v_fin + 0.01 THEN
        RETURN jsonb_build_array(immo_p4_fi('Die Abschreibungsgrundlage enthält Finanzierungskosten, die keine Anschaffungskosten sind', jsonb_build_object('base_amount', v_base, 'building_ak', v_bld, 'financing_costs', v_fin), 'fin:' || v_base));
    END IF;
    RETURN '[]'::jsonb;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_acq_grest_rate(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE a acquisitions_immo%ROWTYPE; v_exp numeric; c record;
BEGIN
    SELECT * INTO a FROM acquisitions_immo WHERE id = p_entity_id;
    IF NOT FOUND OR a.grest_region_code IS NULL THEN RETURN '[]'::jsonb; END IF;
    v_exp := immo_p4_pnum('grest.rate_pct', COALESCE(a.deed_date, a.acquisition_date, CURRENT_DATE), a.owner_id, a.grest_region_code);
    IF v_exp IS NULL THEN RETURN '[]'::jsonb; END IF;
    FOR c IN SELECT id, rate_pct FROM acquisition_costs_immo WHERE acquisition_id = p_entity_id AND cost_type_code = 'grunderwerbsteuer' AND rate_pct IS NOT NULL AND abs(rate_pct - v_exp) > 0.005 LOOP
        RETURN jsonb_build_array(immo_p4_fi('Der angesetzte Grunderwerbsteuersatz weicht vom Satz des Landes am Erwerbstag ab', jsonb_build_object('cost_id', c.id, 'rate_pct', c.rate_pct, 'expected_pct', v_exp, 'region', a.grest_region_code), 'grest:' || c.rate_pct));
    END LOOP;
    RETURN '[]'::jsonb;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_acq_inventory_in_building(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN COALESCE(a.price_inventory, 0) > 0 AND NOT EXISTS (SELECT 1 FROM depreciation_bases_immo d WHERE d.acquisition_id = a.id AND d.method_code IN (SELECT code FROM depreciation_methods_immo WHERE code ~ 'movable|pool|low_value|gwg'))
                THEN jsonb_build_array(immo_p4_fi('Mitverkauftes Inventar ist nicht als eigenes bewegliches Wirtschaftsgut erfasst', jsonb_build_object('price_inventory', a.price_inventory), 'inv:' || a.price_inventory)) ELSE '[]'::jsonb END
      FROM acquisitions_immo a WHERE a.id = p_entity_id);
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_acq_split_missing(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN a.purchase_price IS NOT NULL AND a.purchase_price > 0 AND a.price_land IS NULL AND a.price_building IS NULL
                THEN jsonb_build_array(immo_p4_fi('Die Kaufpreisaufteilung auf Grund und Boden und Gebäude fehlt', jsonb_build_object('purchase_price', a.purchase_price), 'split-missing')) ELSE '[]'::jsonb END
      FROM acquisitions_immo a WHERE a.id = p_entity_id);
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_acq_split_sum(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN (a.price_land IS NOT NULL OR a.price_building IS NOT NULL)
                 AND abs(COALESCE(a.price_land, 0) + COALESCE(a.price_building, 0) + COALESCE(a.price_outdoor, 0) + COALESCE(a.price_inventory, 0) - (COALESCE(a.purchase_price, 0) + COALESCE(a.other_consideration_value, 0))) > 0.01
                THEN jsonb_build_array(immo_p4_fi('Die Teile der Kaufpreisaufteilung ergeben nicht den Kaufpreis', jsonb_build_object('sum_parts', COALESCE(a.price_land, 0) + COALESCE(a.price_building, 0) + COALESCE(a.price_outdoor, 0) + COALESCE(a.price_inventory, 0),
                      'purchase_price', a.purchase_price, 'other_consideration', a.other_consideration_value), 'split-sum:' || COALESCE(a.price_land, 0) || ':' || COALESCE(a.price_building, 0))) ELSE '[]'::jsonb END
      FROM acquisitions_immo a WHERE a.id = p_entity_id);
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_acq_split_implausible(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN a.purchase_price > 0 AND a.price_building IS NOT NULL AND (a.price_building / a.purchase_price < 0.2 OR a.price_building / a.purchase_price > 0.95)
                THEN jsonb_build_array(immo_p4_fi('Der Gebäudeanteil im Vertrag liegt außerhalb des üblichen Rahmens und kann vom Finanzamt ersetzt werden', jsonb_build_object('building_share_pct', round(a.price_building / a.purchase_price * 100, 2)), 'split-impl:' || round(a.price_building / a.purchase_price * 100)))
                ELSE '[]'::jsonb END
      FROM acquisitions_immo a WHERE a.id = p_entity_id);
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_capex_82b_range(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN c.class_code = 'distributed_82b' AND (c.distribution_years IS NULL OR c.distribution_years NOT BETWEEN 2 AND 5)
                THEN jsonb_build_array(immo_p4_fi('Die Verteilung von Erhaltungsaufwand ist nur auf 2 bis 5 Jahre zulässig', jsonb_build_object('distribution_years', c.distribution_years), 'x82b:' || COALESCE(c.distribution_years, 0))) ELSE '[]'::jsonb END
      FROM capital_expenditures_immo c WHERE c.id = p_entity_id);
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_capex_559_subsidy(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN COALESCE(c.is_modernization_559, false) AND COALESCE(c.subsidy_amount, 0) > 0 AND c.rent_increase_id IS NOT NULL
                  AND NOT EXISTS (SELECT 1 FROM rent_increases_immo r WHERE r.id = c.rent_increase_id AND r.note ~* 'f(ö|oe)rder|zuschuss|subvention')
                THEN jsonb_build_array(immo_p4_fi('Fördermittel sind bei der Mieterhöhung nach § 559 BGB von den Kosten abzuziehen', jsonb_build_object('subsidy_amount', c.subsidy_amount), 'subsidy:' || c.subsidy_amount)) ELSE '[]'::jsonb END
      FROM capital_expenditures_immo c WHERE c.id = p_entity_id);
END
$$;

-- B  Abschreibung ------------------------------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_rule_depr_base_land(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN COALESCE(d.base_amount, 0) <> 0 AND (d.asset_type_code IN (SELECT code FROM depreciation_asset_types_immo WHERE code ~ 'land|plot|grund') OR (d.plot_id IS NOT NULL AND d.building_id IS NULL AND d.unit_id IS NULL AND d.asset_id IS NULL))
                THEN jsonb_build_array(immo_p4_fi('Grund und Boden wird nicht abgeschrieben', jsonb_build_object('base_id', d.id, 'asset_type_code', d.asset_type_code), 'land:' || d.id)) ELSE '[]'::jsonb END
      FROM depreciation_bases_immo d WHERE d.id = p_entity_id);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_depr_degressive_conditions(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN d.method_code ~ 'degress' THEN jsonb_build_array(immo_p4_fi('Degressive Abschreibung: Zeitraum, Bezugsereignis und Wohngebäude in der EU prüfen', jsonb_build_object('base_id', d.id, 'method_code', d.method_code, 'start_date', d.start_date), 'degr:' || d.id)) ELSE '[]'::jsonb END
      FROM depreciation_bases_immo d WHERE d.id = p_entity_id);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_depr_rate_deviation(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r jsonb; d depreciation_bases_immo%ROWTYPE; v_rule numeric;
BEGIN
    SELECT * INTO d FROM depreciation_bases_immo WHERE id = p_entity_id;
    IF NOT FOUND OR d.rate_pct IS NULL THEN RETURN '[]'::jsonb; END IF;
    r := immo_p4_depr_rate(p_entity_id::integer);
    v_rule := NULLIF(r ->> 'rate_pct', '')::numeric;
    IF v_rule IS NOT NULL AND abs(v_rule - d.rate_pct) > 0.005 AND COALESCE(d.useful_life_years, 0) = 0 THEN
        RETURN jsonb_build_array(immo_p4_fi('Der Satz weicht von der Regel für das Fertigstellungsjahr ab; eine kürzere Nutzungsdauer erfordert einen Nachweis', jsonb_build_object('base_id', d.id, 'rate_pct', d.rate_pct, 'rule_rate_pct', v_rule), 'rate:' || d.rate_pct));
    END IF;
    RETURN '[]'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION immo_rule_depr_special_7b(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN d.special_rate_pct IS NOT NULL AND d.special_rate_pct > 0 THEN jsonb_build_array(immo_p4_fi('Sonderabschreibung: Baukostenobergrenze, Förderhöchstgrenze, Mietbindung und Beihilferecht beachten', jsonb_build_object('base_id', d.id, 'special_rate_pct', d.special_rate_pct, 'special_years', d.special_years), 'sp:' || d.id)) ELSE '[]'::jsonb END
      FROM depreciation_bases_immo d WHERE d.id = p_entity_id);
END
$$;
-- Festgeschriebene Jahre: ein Eintrag mit is_final darf nicht vom berechneten Betrag abweichen
CREATE OR REPLACE FUNCTION immo_rule_depr_year_locked(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE e record; v_calc numeric; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR e IN SELECT * FROM depreciation_entries_immo WHERE base_id = p_entity_id AND is_final AND NOT COALESCE(is_override, false) LOOP
        v_calc := (immo_p4_depr_line(p_entity_id::integer, e.tax_year) ->> 'amount')::numeric;
        IF v_calc IS NOT NULL AND abs(v_calc - e.amount) > 0.01 THEN
            v_out := v_out || immo_p4_fi('Ein festgeschriebenes Jahr weicht vom berechneten Betrag ab, Korrektur nur im Folgejahr oder durch dokumentierte Berichtigung', jsonb_build_object('tax_year', e.tax_year, 'locked_amount', e.amount, 'calculated', v_calc), 'lock:' || e.tax_year);
        END IF;
    END LOOP;
    RETURN v_out;
END $$;

-- C  Darlehen -------------------------------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_rule_loan_489_notice(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE e record; r jsonb; v_out jsonb := '[]'::jsonb;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM loans_immo WHERE contract_id = p_entity_id) THEN RETURN '[]'::jsonb; END IF;
    r := immo_loan_489_date(p_entity_id::integer, 'strict');
    FOR e IN SELECT * FROM loan_events_immo WHERE loan_id = p_entity_id AND event_type_code = 'termination_by_borrower' AND notice_given_on IS NOT NULL LOOP
        IF r ->> 'ten_year_end' IS NOT NULL AND e.notice_given_on < immo_add_months((r ->> 'ten_year_end')::date, -COALESCE(NULLIF(r ->> 'notice_months', '')::integer, 6)) THEN
            v_out := v_out || immo_p4_fi('Die Kündigungserklärung liegt vor dem frühesten zulässigen Zeitpunkt (die Auslegung ist strittig)', jsonb_build_object('notice_given_on', e.notice_given_on, 'ten_year_end', r -> 'ten_year_end'), 'n489:' || e.notice_given_on);
        END IF;
    END LOOP;
    RETURN v_out;
END $$;
CREATE OR REPLACE FUNCTION immo_rule_loan_489_repay(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE e record; v_out jsonb := '[]'::jsonb; v_days integer := COALESCE(immo_p4_pnum('loan.489_repay_days')::integer, 14); v_bal numeric;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM loans_immo WHERE contract_id = p_entity_id) THEN RETURN '[]'::jsonb; END IF;
    FOR e IN SELECT * FROM loan_events_immo WHERE loan_id = p_entity_id AND event_type_code = 'termination_by_borrower' AND effective_date IS NOT NULL AND effective_date + v_days < CURRENT_DATE LOOP
        v_bal := COALESCE((immo_loan_balance(p_entity_id::integer, e.effective_date + v_days) ->> 'balance')::numeric, 0);
        IF v_bal > immo_p4_preq('loan.balance_tolerance_eur') AND NOT EXISTS (SELECT 1 FROM loan_events_immo f WHERE f.loan_id = p_entity_id AND f.event_type_code = 'full_repayment') THEN
            v_out := v_out || immo_p4_fi('Das Darlehen wurde nicht binnen zwei Wochen nach Wirksamwerden der Kündigung zurückgezahlt, die Kündigung gilt dann als nicht erfolgt', jsonb_build_object('effective_date', e.effective_date, 'balance', v_bal), 'r489:' || e.effective_date);
        END IF;
    END LOOP;
    RETURN v_out;
END $$;
CREATE OR REPLACE FUNCTION immo_rule_loan_balance_deviation(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE b2 loan_balances_immo%ROWTYPE; b1 loan_balances_immo%ROWTYPE; v_plan numeric; v_tol numeric := immo_p4_preq('loan.balance_tolerance_eur');
BEGIN
    IF NOT EXISTS (SELECT 1 FROM loans_immo WHERE contract_id = p_entity_id) THEN RETURN '[]'::jsonb; END IF;
    SELECT * INTO b2 FROM loan_balances_immo WHERE loan_id = p_entity_id ORDER BY balance_date DESC LIMIT 1;
    SELECT * INTO b1 FROM loan_balances_immo WHERE loan_id = p_entity_id AND balance_date < b2.balance_date ORDER BY balance_date DESC LIMIT 1;
    IF b1.id IS NULL OR b2.id IS NULL THEN RETURN '[]'::jsonb; END IF;
    -- Plan ab dem früheren Bankstand bis zum Tag vor dem späteren: letzte Zeile bis zum späteren Stand
    SELECT (x ->> 'balance')::numeric INTO v_plan FROM jsonb_array_elements(immo_loan_schedule(p_entity_id::integer, b2.balance_date - 1, true) -> 'rows') x WHERE (x ->> 'due_on')::date <= b2.balance_date ORDER BY (x ->> 'due_on')::date DESC LIMIT 1;
    IF v_plan IS NOT NULL AND abs(v_plan - b2.balance) > v_tol THEN
        RETURN jsonb_build_array(immo_p4_fi('Berechnete Restschuld und Saldo laut Bank weichen um mehr als die Toleranz ab', jsonb_build_object('balance_date', b2.balance_date, 'bank', b2.balance, 'plan', v_plan, 'tolerance', v_tol), 'dev:' || b2.balance_date));
    END IF;
    RETURN '[]'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION immo_rule_loan_disagio_5pct(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_y integer; r jsonb;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM loans_immo WHERE contract_id = p_entity_id) THEN RETURN '[]'::jsonb; END IF;
    SELECT EXTRACT(year FROM MIN(disbursed_on))::integer INTO v_y FROM loan_disbursements_immo WHERE loan_id = p_entity_id;
    IF v_y IS NULL THEN RETURN '[]'::jsonb; END IF;
    r := immo_loan_interest_year(p_entity_id::integer, v_y);
    RETURN immo_p4_finding_of(r, 'LOAN-DISAGIO-5PCT', 'Das Disagio übersteigt die Sofortabzugsgrenze oder die Zinsbindung ist zu kurz, es ist auf die Zinsbindung zu verteilen');
END $$;
CREATE OR REPLACE FUNCTION immo_rule_loan_disburse_exceeds(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN l.nominal_amount IS NOT NULL AND (SELECT COALESCE(SUM(amount), 0) FROM loan_disbursements_immo d WHERE d.loan_id = l.contract_id) > l.nominal_amount + 0.01
                THEN jsonb_build_array(immo_p4_fi('Die Summe der Auszahlungen ist größer als der Nominalbetrag', jsonb_build_object('nominal_amount', l.nominal_amount, 'disbursed', (SELECT SUM(amount) FROM loan_disbursements_immo d WHERE d.loan_id = l.contract_id)), 'disb')) ELSE '[]'::jsonb END
      FROM loans_immo l WHERE l.contract_id = p_entity_id);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_loan_fee_consumer(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN COALESCE(l.is_consumer_loan, false) AND EXISTS (SELECT 1 FROM loan_events_immo e WHERE e.loan_id = l.contract_id AND e.fee_type_code = 'processing_fee' AND COALESCE(e.amount, 0) > 0)
                THEN jsonb_build_array(immo_p4_fi('Eine vorformulierte Bearbeitungsgebühr im Verbraucherdarlehen ist nach der Rechtsprechung unwirksam, Rückforderung prüfen', jsonb_build_object('amount', (SELECT SUM(amount) FROM loan_events_immo e WHERE e.loan_id = l.contract_id AND e.fee_type_code = 'processing_fee')), 'fee')) ELSE '[]'::jsonb END
      FROM loans_immo l WHERE l.contract_id = p_entity_id);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_loan_interest_source(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM loans_immo WHERE contract_id = p_entity_id) THEN RETURN '[]'::jsonb; END IF;
    RETURN immo_p4_finding_of(immo_loan_interest_year(p_entity_id::integer, COALESCE(immo_pj_int(p_context, 'year'), EXTRACT(year FROM CURRENT_DATE)::integer - 1)), 'LOAN-INTEREST-SOURCE', 'Die Zinsen stammen aus dem Plan, nicht aus Bankbescheinigung oder Zahlungen');
END $$;
CREATE OR REPLACE FUNCTION immo_rule_loan_shares_sum(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM loans_immo WHERE contract_id = p_entity_id) THEN RETURN '[]'::jsonb; END IF;
    RETURN immo_p4_finding_of(immo_loan_interest_year(p_entity_id::integer, COALESCE(immo_pj_int(p_context, 'year'), EXTRACT(year FROM CURRENT_DATE)::integer - 1)), 'LOAN-SHARES-SUM', 'Die Anteile der Objektzuordnung ergeben nicht 100 Prozent');
END $$;
CREATE OR REPLACE FUNCTION immo_rule_loan_vfe_excluded(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN EXISTS (SELECT 1 FROM loan_prepayment_estimates_immo e WHERE e.loan_id = p_entity_id AND COALESCE(e.amount, 0) > 0)
                  AND NOT EXISTS (SELECT 1 FROM loan_terms_immo t WHERE t.loan_id = p_entity_id AND t.document_id IS NOT NULL)
                THEN jsonb_build_array(immo_p4_fi('Eine Vorfälligkeitsentschädigung ist nur geschuldet, wenn der Vertrag Laufzeit, Kündigungsrecht und Berechnung nennt; Vertragsdokument fehlt', NULL, 'vfe-x')) ELSE '[]'::jsonb END);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_loan_vfe_none(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN EXISTS (SELECT 1 FROM loan_prepayment_estimates_immo e JOIN loan_terms_immo t ON t.loan_id = e.loan_id AND t.valid_from <= e.repay_on AND (t.valid_to IS NULL OR t.valid_to >= e.repay_on)
                              WHERE e.loan_id = p_entity_id AND COALESCE(e.amount, 0) > 0 AND (COALESCE(t.is_variable_rate, false) OR (t.fixed_rate_until IS NOT NULL AND e.repay_on >= t.fixed_rate_until)))
                THEN jsonb_build_array(immo_p4_fi('Bei variablem Zins oder nach Ende der Zinsbindung fällt keine Vorfälligkeitsentschädigung an', NULL, 'vfe-n')) ELSE '[]'::jsonb END);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_lreg_lien_dormant(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN EXISTS (SELECT 1 FROM land_register_entries_immo en JOIN loan_collaterals_immo c ON c.land_register_entry_id = en.id
                              WHERE en.id = p_entity_id AND en.status_code = 'active' AND COALESCE((immo_loan_balance(c.loan_id, CURRENT_DATE) ->> 'balance')::numeric, 0) <= 0.005 AND NOT EXISTS (SELECT 1 FROM loan_collaterals_immo c2 JOIN loan_balances_immo b ON b.loan_id = c2.loan_id WHERE false))
                THEN jsonb_build_array(immo_p4_fi('Das gesicherte Darlehen ist getilgt, die Grundschuld steht noch im Grundbuch: Rückgewähranspruch klären', NULL, 'lien:' || p_entity_id)) ELSE '[]'::jsonb END);
END
$$;

-- D  Steuer ----------------------------------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_rule_tax_rent_below_66(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r jsonb;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM contracts_immo WHERE id = p_entity_id) THEN RETURN '[]'::jsonb; END IF;
    r := immo_own_use_rent_check(p_entity_id::integer);
    IF r ->> 'class' = 'forecast' THEN RETURN jsonb_build_array(immo_p4_fi('Das Entgelt liegt zwischen 50 und 66 Prozent der ortsüblichen Miete: Totalüberschussprognose nötig', jsonb_build_object('ratio_pct', r -> 'ratio_pct', 'deductible_share_pct', r -> 'deductible_share_pct'), 'r66:' || (r ->> 'ratio_pct'))); END IF;
    RETURN '[]'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION immo_rule_tax_rent_below_50(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE r jsonb;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM contracts_immo WHERE id = p_entity_id) THEN RETURN '[]'::jsonb; END IF;
    r := immo_own_use_rent_check(p_entity_id::integer);
    IF r ->> 'class' = 'split' THEN RETURN jsonb_build_array(immo_p4_fi('Das Entgelt liegt unter 50 Prozent der ortsüblichen Miete: Aufteilung in entgeltliche und unentgeltliche Überlassung', jsonb_build_object('ratio_pct', r -> 'ratio_pct', 'deductible_share_pct', r -> 'deductible_share_pct'), 'r50:' || (r ->> 'ratio_pct'))); END IF;
    RETURN '[]'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION immo_rule_tax35a_labor_missing(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN c.tax35a_type_code IS NOT NULL AND COALESCE(c.labor_amount, 0) = 0 THEN jsonb_build_array(immo_p4_fi('Die Kostenart ist nach § 35a EStG begünstigt, der Lohnanteil fehlt', jsonb_build_object('tax35a_type_code', c.tax35a_type_code), 'l35a:' || c.id)) ELSE '[]'::jsonb END
      FROM cost_items_immo c WHERE c.id = p_entity_id);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_tax_invoice_einvoice(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN COALESCE(immo_pj_bool(p_context, 'vat_option', false), false) AND NOT COALESCE(immo_pj_bool(p_context, 'einvoice', false), false)
                THEN jsonb_build_array(immo_p4_fi('Bei Gewerbemietern mit Umsatzsteuer-Option kann eine strukturierte E-Rechnung verlangt sein, Stand prüfen', NULL, 'einv')) ELSE '[]'::jsonb END);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_ptax_objection(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN a.objection_deadline IS NOT NULL AND a.objection_filed_on IS NULL AND a.objection_deadline >= CURRENT_DATE AND a.objection_deadline <= CURRENT_DATE + 14
                THEN jsonb_build_array(immo_p4_fi('Der Einspruch gegen den Grundsteuerbescheid ist nur bis zum Fristende möglich', jsonb_build_object('objection_deadline', a.objection_deadline), 'obj:' || a.objection_deadline)) ELSE '[]'::jsonb END
      FROM property_tax_assessments_immo a WHERE a.id = p_entity_id);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_ptax_sum(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN a.annual_amount IS NOT NULL AND EXISTS (SELECT 1 FROM property_tax_installments_immo i WHERE i.assessment_id = a.id)
                  AND abs((SELECT SUM(i.amount) FROM property_tax_installments_immo i WHERE i.assessment_id = a.id) - a.annual_amount) > 0.01
                THEN jsonb_build_array(immo_p4_fi('Die Summe der Fälligkeiten weicht vom Jahresbetrag laut Bescheid ab', jsonb_build_object('annual_amount', a.annual_amount, 'sum', (SELECT SUM(i.amount) FROM property_tax_installments_immo i WHERE i.assessment_id = a.id)), 'psum:' || a.id)) ELSE '[]'::jsonb END
      FROM property_tax_assessments_immo a WHERE a.id = p_entity_id);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_use_change_vat_option(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN p.to_usage_class_code = 'commercial' AND p.from_usage_class_code IS DISTINCT FROM 'commercial'
                THEN jsonb_build_array(immo_p4_fi('Bei Wechsel von Wohnen zu Gewerbe kommt die Option zur Steuerpflicht in Frage: Auswirkungen auf Vorsteuer prüfen', NULL, 'vat:' || p.id)) ELSE '[]'::jsonb END
      FROM building_permits_immo p WHERE p.id = p_entity_id);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_use_change_no_permit(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN EXISTS (SELECT 1 FROM permit_types_immo t WHERE t.code = p.permit_type_code AND t.changes_usage) AND EXISTS (SELECT 1 FROM building_permit_checks_immo c WHERE c.permit_id = p.id AND c.status_code IN ('open', 'requested'))
                THEN jsonb_build_array(immo_p4_fi('Die Folgen-Checkliste der Nutzungsänderung ist nicht vollständig bearbeitet', jsonb_build_object('open_items', (SELECT COUNT(*) FROM building_permit_checks_immo c WHERE c.permit_id = p.id AND c.status_code IN ('open', 'requested'))), 'uc:' || p.id)) ELSE '[]'::jsonb END
      FROM building_permits_immo p WHERE p.id = p_entity_id);
END
$$;

-- E  Energieausweis ------------------------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_rule_epc_expired(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN c.valid_to IS NOT NULL AND c.valid_to < COALESCE(immo_pj_date(p_context, 'on'), CURRENT_DATE) THEN jsonb_build_array(immo_p4_fi('Der Energieausweis ist abgelaufen', jsonb_build_object('valid_to', c.valid_to), 'exp:' || c.valid_to)) ELSE '[]'::jsonb END
      FROM energy_certificates_immo c WHERE c.id = p_entity_id);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_epc_kind_demand_required(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE c energy_certificates_immo%ROWTYPE; r jsonb;
BEGIN
    SELECT * INTO c FROM energy_certificates_immo WHERE id = p_entity_id;
    IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
    r := immo_energy_certificate_status(c.building_id, CURRENT_DATE);
    IF r ->> 'kind_required' = 'demand' AND c.kind_code IS DISTINCT FROM 'demand' THEN
        RETURN jsonb_build_array(immo_p4_fi('Für dieses Wohngebäude ist nur der Bedarfsausweis zulässig', jsonb_build_object('kind_code', c.kind_code, 'dwellings', r -> 'dwellings'), 'kind:' || c.id));
    END IF;
    RETURN '[]'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION immo_rule_epc_missing_rental(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_b integer := COALESCE(immo_pj_int(p_context, 'building_id'), (SELECT building_id FROM energy_certificates_immo WHERE id = p_entity_id)); v_on date := COALESCE(immo_pj_date(p_context, 'on'), CURRENT_DATE);
BEGIN
    IF v_b IS NULL THEN RETURN '[]'::jsonb; END IF;
    IF NOT EXISTS (SELECT 1 FROM energy_certificates_immo c WHERE c.building_id = v_b AND c.valid_from <= v_on AND (c.valid_to IS NULL OR c.valid_to >= v_on)) THEN
        RETURN jsonb_build_array(immo_p4_fi('Es liegt kein gültiger Energieausweis vor, bei Inserat, Vertragsabschluss und Neuvermietung ist er Pflicht', jsonb_build_object('building_id', v_b), 'miss:' || v_b));
    END IF;
    RETURN '[]'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION immo_rule_epc_not_official(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN COALESCE(e.is_unofficial, true) AND COALESCE(e.notice_text, '') !~* 'inoffiziell' THEN jsonb_build_array(immo_p4_fi('Die Verbrauchsschätzung trägt nicht den Hinweis inoffiziell, kein Energieausweis', NULL, 'unoff:' || e.id)) ELSE '[]'::jsonb END
      FROM energy_estimates_immo e WHERE e.id = p_entity_id);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_epc_registry_no_missing(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN c.registry_no IS NULL AND c.document_id IS NOT NULL THEN jsonb_build_array(immo_p4_fi('Ein hinterlegter Energieausweis hat keine Registriernummer', NULL, 'reg:' || c.id)) ELSE '[]'::jsonb END
      FROM energy_certificates_immo c WHERE c.id = p_entity_id);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_listing_epc_disclosure(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r jsonb;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM listings_immo WHERE id = p_entity_id) THEN RETURN '[]'::jsonb; END IF;
    r := immo_listing_energy_disclosure(p_entity_id::integer);
    IF jsonb_array_length(COALESCE(r -> 'missing', '[]'::jsonb)) > 0 THEN RETURN jsonb_build_array(immo_p4_fi('Die Pflichtangaben zum Energieausweis in der Anzeige sind unvollständig', jsonb_build_object('missing', r -> 'missing'), 'lst:' || (r -> 'missing')::text)); END IF;
    RETURN '[]'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION immo_rule_viewing_epc_presented(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN v.status_code = 'held' AND NOT COALESCE(v.energy_certificate_presented, false) THEN jsonb_build_array(immo_p4_fi('Der Energieausweis wurde bei der Besichtigung nicht vorgelegt', NULL, 'view:' || v.id)) ELSE '[]'::jsonb END
      FROM viewings_immo v WHERE v.id = p_entity_id);
END
$$;

-- F  Betreiberpflichten, Versicherung, Gewährleistung, Bewerber ----------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_p4_obl_item(p_obligation_id bigint) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT x FROM jsonb_array_elements(immo_obligations_due(CURRENT_DATE, NULL, 3650) -> 'items') x WHERE (x ->> 'obligation_id')::bigint = p_obligation_id LIMIT 1);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_heating_check_60b_due(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE x jsonb := immo_p4_obl_item(p_entity_id);
BEGIN
    IF x IS NOT NULL AND x ->> 'type_code' = 'heating_check_60b' AND x ->> 'state' IN ('overdue', 'due') THEN RETURN jsonb_build_array(immo_p4_fi('Die Heizungsprüfung nach § 60b GEG ist fällig', x, 'h60b:' || (x ->> 'due_on'))); END IF;
    RETURN '[]'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION immo_rule_hkv_remote_readable(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN o.obligation_type_code = 'hkv_remote_readable' AND NOT EXISTS (SELECT 1 FROM obligation_records_immo r WHERE r.obligation_id = o.id AND r.result_code IN ('passed', 'passed_with_findings'))
                  AND CURRENT_DATE >= make_date(2026, 1, 1) - 365
                THEN jsonb_build_array(immo_p4_fi('Die Nachrüstung der fernablesbaren Heizkostenverteiler ist bis 31.12.2026 vorgeschrieben, danach droht das Kürzungsrecht', NULL, 'hkv:' || o.id)) ELSE '[]'::jsonb END
      FROM obligations_immo o WHERE o.id = p_entity_id);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_hydraulic_balance_60c(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN o.obligation_type_code = 'hydraulic_balance_60c' AND NOT EXISTS (SELECT 1 FROM obligation_records_immo r WHERE r.obligation_id = o.id AND r.result_code IN ('passed', 'passed_with_findings'))
                THEN jsonb_build_array(immo_p4_fi('Die schriftliche Bestätigung des hydraulischen Abgleichs liegt nicht vor, Frist prüfen', NULL, 'hyd:' || o.id)) ELSE '[]'::jsonb END
      FROM obligations_immo o WHERE o.id = p_entity_id);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_legionella_overdue(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE x jsonb := immo_p4_obl_item(p_entity_id);
BEGIN
    IF x IS NOT NULL AND x ->> 'type_code' = 'legionella_test' AND x ->> 'state' = 'overdue' THEN RETURN jsonb_build_array(immo_p4_fi('Die Legionellenuntersuchung ist überfällig', x, 'leg:' || (x ->> 'due_on'))); END IF;
    RETURN '[]'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION immo_rule_smoke_detector_responsible(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN o.obligation_type_code IN ('smoke_detector_service') AND o.responsible_party_id IS NULL THEN jsonb_build_array(immo_p4_fi('Die Zuständigkeit für die Rauchwarnmelder ist nicht festgehalten, je nach Land trägt sie Eigentümer oder Besitzer', NULL, 'smk:' || o.id)) ELSE '[]'::jsonb END
      FROM obligations_immo o WHERE o.id = p_entity_id);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_insurance_notice_deadline(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE x jsonb;
BEGIN
    SELECT i INTO x FROM jsonb_array_elements(immo_insurance_deadlines(CURRENT_DATE, 120) -> 'items') i WHERE (i ->> 'contract_id')::bigint = p_entity_id LIMIT 1;
    IF x IS NOT NULL AND (x ->> 'notice_days_left')::integer BETWEEN 0 AND 120 THEN RETURN jsonb_build_array(immo_p4_fi('Die Kündigungsfrist der Versicherung läuft bald ab', x, 'ins:' || (x ->> 'notice_by'))); END IF;
    RETURN '[]'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION immo_rule_insurance_usage_not_notified(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE x jsonb;
BEGIN
    SELECT i INTO x FROM jsonb_array_elements(immo_insurance_deadlines(CURRENT_DATE, 3650) -> 'items') i WHERE (i ->> 'contract_id')::bigint = p_entity_id AND (i ->> 'usage_not_notified')::boolean LIMIT 1;
    IF x IS NOT NULL THEN RETURN jsonb_build_array(immo_p4_fi('Die gewerbliche Nutzung ist der Gebäudeversicherung nicht angezeigt', x, 'use:' || p_entity_id)); END IF;
    RETURN '[]'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION immo_rule_warranty_claim_deadline(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN w.status_code IN ('running', 'defect_notified', 'extended') AND COALESCE(w.extended_to, w.valid_to) BETWEEN CURRENT_DATE AND CURRENT_DATE + 90 THEN
                jsonb_build_array(immo_p4_fi('Die Gewährleistungsfrist läuft in weniger als 90 Tagen ab, Mängel vorher schriftlich rügen', jsonb_build_object('ends_on', COALESCE(w.extended_to, w.valid_to)), 'war:' || COALESCE(w.extended_to, w.valid_to))) ELSE '[]'::jsonb END
      FROM warranties_immo w WHERE w.id = p_entity_id);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_applicant_no_consent(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN a.anonymized_on IS NULL AND a.self_disclosure_document_id IS NOT NULL AND a.consent_given_on IS NULL AND a.consent_ref IS NULL
                THEN jsonb_build_array(immo_p4_fi('Für die gespeicherte Selbstauskunft ist keine Rechtsgrundlage dokumentiert', NULL, 'cons:' || a.id)) ELSE '[]'::jsonb END
      FROM applicants_immo a WHERE a.id = p_entity_id);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_applicant_retention(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN a.anonymized_on IS NULL AND ((a.delete_after IS NOT NULL AND a.delete_after < CURRENT_DATE) OR (a.delete_after IS NULL AND EXISTS (SELECT 1 FROM applicant_statuses_immo s WHERE s.code = a.status_code AND s.starts_retention)))
                THEN jsonb_build_array(immo_p4_fi('Die Daten des Bewerbers sind nach Ende des Verfahrens zu löschen', jsonb_build_object('delete_after', a.delete_after), 'ret:' || a.id)) ELSE '[]'::jsonb END
      FROM applicants_immo a WHERE a.id = p_entity_id);
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_applicant_selection_agg(p_entity_id bigint, p_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT CASE WHEN a.decision_note ~* '(herkunft|religion|alter|geschlecht|behinderung|nationalit|hautfarbe|schwanger)'
                THEN jsonb_build_array(immo_p4_fi('Die Begründung nennt ein Merkmal im Sinne des Gleichbehandlungsgesetzes, Begründungen bleiben sachlich', NULL, 'agg:' || a.id)) ELSE '[]'::jsonb END
      FROM applicants_immo a WHERE a.id = p_entity_id);
END
$$;

-- Kommentare der Regel- und Hilfsfunktionen
COMMENT ON FUNCTION immo_rule_obligation_overdue(integer,jsonb) IS 'Empfehlungsregel obligation_overdue: Betreiberpflicht überfällig';
COMMENT ON FUNCTION immo_rule_obligation_unknown_due(integer,jsonb) IS 'Empfehlungsregel obligation_unknown_due: Fälligkeit nicht ermittelbar';
COMMENT ON FUNCTION immo_rule_depr_base_land(bigint,jsonb) IS 'Prüfregel DEPR-BASE-LAND: Abschreibung auf Grund und Boden';
COMMENT ON FUNCTION immo_p4_obl_item(bigint) IS 'Hilfe der Prüfregeln: Pflicht mit Fälligkeit aus dem Pflichtenkalender';
COMMENT ON FUNCTION immo_rule_legionella_overdue(bigint,jsonb) IS 'Prüfregel LEGIONELLA-OVERDUE: Legionellenprüfung überfällig';
COMMENT ON FUNCTION immo_prospect_calc_inputs(integer,jsonb) IS 'Eingaben der Ankaufsrechnung aus Kandidat und Nutzlast';
COMMENT ON FUNCTION immo_rule_loan_balance_at_fix(integer,jsonb) IS 'Empfehlungsregel loan_balance_at_fix: Restschuld bei Zinsbindungsende';
COMMENT ON FUNCTION immo_rule_loan_forward_option(integer,jsonb) IS 'Empfehlungsregel loan_forward_option: Forward-Darlehen möglich';
COMMENT ON FUNCTION immo_rule_loan_rate_vs_market(integer,jsonb) IS 'Empfehlungsregel loan_rate_vs_market: Darlehenszins liegt über dem Marktzins';
COMMENT ON FUNCTION immo_rule_loan_special_repay_unused(integer,jsonb) IS 'Empfehlungsregel loan_special_repay_unused: Sondertilgungsrecht dieses Jahr noch nicht genutzt';
COMMENT ON FUNCTION immo_rule_ltv_high(integer,jsonb) IS 'Empfehlungsregel ltv_high: Beleihungsauslauf über Schwelle';
COMMENT ON FUNCTION immo_rule_land_charge_without_loan(integer,jsonb) IS 'Empfehlungsregel land_charge_without_loan: Grundschuld ohne Darlehen, Löschung prüfen';
COMMENT ON FUNCTION immo_rule_speculation_period_end(integer,jsonb) IS 'Empfehlungsregel speculation_period_end: Spekulationsfrist endet';
COMMENT ON FUNCTION immo_rule_ank_15pct_watch(integer,jsonb) IS 'Empfehlungsregel ank_15pct_watch: Anschaffungsnahe Herstellungskosten nähern sich 15 Prozent';
COMMENT ON FUNCTION immo_rule_property_tax_due(integer,jsonb) IS 'Empfehlungsregel property_tax_due: Grundsteuer fällig';
COMMENT ON FUNCTION immo_rule_energy_cert_expiring(integer,jsonb) IS 'Empfehlungsregel energy_cert_expiring: Energieausweis läuft ab';
COMMENT ON FUNCTION immo_rule_energy_cert_missing(integer,jsonb) IS 'Empfehlungsregel energy_cert_missing: Energieausweis fehlt';
COMMENT ON FUNCTION immo_rule_estimate_stale(integer,jsonb) IS 'Empfehlungsregel estimate_stale: Verbrauchsschätzung veraltet';
COMMENT ON FUNCTION immo_rule_epc_missing_vacant(integer,jsonb) IS 'Empfehlungsregel epc_missing_vacant: Kein Energieausweis bei freier Einheit';
COMMENT ON FUNCTION immo_p4_obl_rec(integer,text[],text,text) IS 'Hilfe der Empfehlungen: Pflichten eines Eigentümers in den gewünschten Zuständen';
COMMENT ON FUNCTION immo_rule_obligation_due_soon(integer,jsonb) IS 'Empfehlungsregel obligation_due_soon: Betreiberpflicht bald fällig';
COMMENT ON FUNCTION immo_rule_heating_inspection_60b(integer,jsonb) IS 'Empfehlungsregel heating_inspection_60b: Heizungsprüfung fällig';
COMMENT ON FUNCTION immo_rule_legionella_cycle(integer,jsonb) IS 'Empfehlungsregel legionella_cycle: Legionellenprüfung fällig';
COMMENT ON FUNCTION immo_rule_warranty_ending(integer,jsonb) IS 'Empfehlungsregel warranty_ending: Gewährleistung endet bald';
COMMENT ON FUNCTION immo_rule_insurance_notice_window(integer,jsonb) IS 'Empfehlungsregel insurance_notice_window: Kündigungsfenster der Versicherung';
COMMENT ON FUNCTION immo_rule_defect_overdue(integer,jsonb) IS 'Empfehlungsregel defect_overdue: Mangel nicht fristgerecht beseitigt';
COMMENT ON FUNCTION immo_rule_work_order_over_budget(integer,jsonb) IS 'Empfehlungsregel work_order_over_budget: Auftrag über Budget';
COMMENT ON FUNCTION immo_rule_key_not_returned(integer,jsonb) IS 'Empfehlungsregel key_not_returned: Schlüssel nicht zurückgegeben';
COMMENT ON FUNCTION immo_rule_permit_conditions_open(integer,jsonb) IS 'Empfehlungsregel permit_conditions_open: Auflagen der Baugenehmigung offen';
COMMENT ON FUNCTION immo_rule_applicant_retention(integer,jsonb) IS 'Empfehlungsregel applicant_retention: Interessentendaten löschen';
COMMENT ON FUNCTION immo_p4_fi(text,jsonb,text) IS 'Hilfe der Prüfregeln: Befund-Eintrag mit Meldung, Einzelheiten und Fingerabdruck';
COMMENT ON FUNCTION immo_p4_finding_of(jsonb,text,text,text) IS 'Hilfe der Prüfregeln: einzelner Befund als jsonb';
COMMENT ON FUNCTION immo_rule_acq_ank_15pct_exceeded(bigint,jsonb) IS 'Prüfregel ACQ-ANK-15PCT-EXCEEDED: Grenze von 15 Prozent überschritten, Einordnung unbestätigt';
COMMENT ON FUNCTION immo_rule_acq_ank_15pct_near(bigint,jsonb) IS 'Prüfregel ACQ-ANK-15PCT-NEAR: Aufwand nähert sich der 15-Prozent-Grenze (anschaffungsnahe Herstellungskosten)';
COMMENT ON FUNCTION immo_rule_acq_spec_own_use(bigint,jsonb) IS 'Prüfregel ACQ-SPEC-OWN-USE: Ausnahme der Selbstnutzung prüfen';
COMMENT ON FUNCTION immo_rule_acq_spec_period(bigint,jsonb) IS 'Prüfregel ACQ-SPEC-PERIOD: Verkauf innerhalb der Spekulationsfrist';
COMMENT ON FUNCTION immo_rule_acq_cost_financing_ak(bigint,jsonb) IS 'Prüfregel ACQ-COST-FINANCING-AK: Finanzierungskosten als Anschaffungskosten erfasst';
COMMENT ON FUNCTION immo_rule_acq_grest_rate(bigint,jsonb) IS 'Prüfregel ACQ-GREST-RATE: Grunderwerbsteuersatz weicht vom Satz des Landes ab';
COMMENT ON FUNCTION immo_rule_acq_inventory_in_building(bigint,jsonb) IS 'Prüfregel ACQ-INVENTORY-IN-BUILDING: Inventar im Gebäudeanteil enthalten';
COMMENT ON FUNCTION immo_rule_acq_split_missing(bigint,jsonb) IS 'Prüfregel ACQ-SPLIT-MISSING: Kaufpreisaufteilung fehlt';
COMMENT ON FUNCTION immo_rule_acq_split_sum(bigint,jsonb) IS 'Prüfregel ACQ-SPLIT-SUM: Summe der Kaufpreisanteile weicht vom Kaufpreis ab';
COMMENT ON FUNCTION immo_rule_acq_split_implausible(bigint,jsonb) IS 'Prüfregel ACQ-SPLIT-IMPLAUSIBLE: Vertragliche Aufteilung wirtschaftlich nicht nachvollziehbar';
COMMENT ON FUNCTION immo_rule_capex_82b_range(bigint,jsonb) IS 'Prüfregel CAPEX-82B-RANGE: Verteilungszeitraum nach § 82b EStDV unzulässig';
COMMENT ON FUNCTION immo_rule_capex_559_subsidy(bigint,jsonb) IS 'Prüfregel CAPEX-559-SUBSIDY: Zuschuss bei Modernisierungsumlage nicht abgezogen';
COMMENT ON FUNCTION immo_rule_depr_degressive_conditions(bigint,jsonb) IS 'Prüfregel DEPR-DEGRESSIVE-CONDITIONS: Voraussetzungen der degressiven Abschreibung prüfen';
COMMENT ON FUNCTION immo_rule_depr_rate_deviation(bigint,jsonb) IS 'Prüfregel DEPR-RATE-DEVIATION: Abschreibungssatz weicht vom gesetzlichen Satz ab';
COMMENT ON FUNCTION immo_rule_depr_special_7b(bigint,jsonb) IS 'Prüfregel DEPR-SPECIAL-7B: Voraussetzungen der Sonderabschreibung Mietwohnungsneubau prüfen';
COMMENT ON FUNCTION immo_rule_depr_year_locked(bigint,jsonb) IS 'Prüfregel DEPR-YEAR-LOCKED: Änderung an festgeschriebenem Abschreibungsjahr';
COMMENT ON FUNCTION immo_rule_loan_489_notice(bigint,jsonb) IS 'Prüfregel LOAN-489-NOTICE: Kündigung nach § 489 Abs. 1 Nr. 2 BGB zu früh erklärt';
COMMENT ON FUNCTION immo_rule_loan_489_repay(bigint,jsonb) IS 'Prüfregel LOAN-489-REPAY: Rückzahlung nach Kündigung nicht innerhalb von zwei Wochen';
COMMENT ON FUNCTION immo_rule_loan_balance_deviation(bigint,jsonb) IS 'Prüfregel LOAN-BALANCE-DEVIATION: Restschuld weicht vom Bankwert ab';
COMMENT ON FUNCTION immo_rule_loan_disagio_5pct(bigint,jsonb) IS 'Prüfregel LOAN-DISAGIO-5PCT: Disagio über der marktüblichen Grenze';
COMMENT ON FUNCTION immo_rule_loan_disburse_exceeds(bigint,jsonb) IS 'Prüfregel LOAN-DISBURSE-EXCEEDS: Auszahlungen übersteigen den Darlehensbetrag';
COMMENT ON FUNCTION immo_rule_loan_fee_consumer(bigint,jsonb) IS 'Prüfregel LOAN-FEE-CONSUMER: Bearbeitungsgebühr bei Verbraucherdarlehen prüfen';
COMMENT ON FUNCTION immo_rule_loan_interest_source(bigint,jsonb) IS 'Prüfregel LOAN-INTEREST-SOURCE: Zinsen für Anlage V nur nach Plan';
COMMENT ON FUNCTION immo_rule_loan_shares_sum(bigint,jsonb) IS 'Prüfregel LOAN-SHARES-SUM: Objektzuordnung des Darlehens ergibt nicht 100 Prozent';
COMMENT ON FUNCTION immo_rule_loan_vfe_excluded(bigint,jsonb) IS 'Prüfregel LOAN-VFE-EXCLUDED: Vorfälligkeitsentschädigung ausgeschlossen';
COMMENT ON FUNCTION immo_rule_loan_vfe_none(bigint,jsonb) IS 'Prüfregel LOAN-VFE-NONE: Keine Vorfälligkeitsentschädigung bei Kündigung nach zehn Jahren';
COMMENT ON FUNCTION immo_rule_lreg_lien_dormant(bigint,jsonb) IS 'Prüfregel LREG-LIEN-DORMANT: Grundschuld nach Tilgung nicht gelöscht';
COMMENT ON FUNCTION immo_rule_tax_rent_below_66(bigint,jsonb) IS 'Prüfregel TAX-RENT-BELOW-66: Miete unter 66 Prozent der ortsüblichen Miete';
COMMENT ON FUNCTION immo_rule_tax_rent_below_50(bigint,jsonb) IS 'Prüfregel TAX-RENT-BELOW-50: Miete unter 50 Prozent der ortsüblichen Miete';
COMMENT ON FUNCTION immo_rule_tax35a_labor_missing(bigint,jsonb) IS 'Prüfregel TAX35A-LABOR-MISSING: Lohnanteil für § 35a nicht erfasst';
COMMENT ON FUNCTION immo_rule_tax_invoice_einvoice(bigint,jsonb) IS 'Prüfregel TAX-INVOICE-EINVOICE: E-Rechnung im B2B-Verkehr';
COMMENT ON FUNCTION immo_rule_ptax_objection(bigint,jsonb) IS 'Prüfregel PTAX-OBJECTION: Einspruchsfrist gegen Grundsteuerbescheid läuft';
COMMENT ON FUNCTION immo_rule_ptax_sum(bigint,jsonb) IS 'Prüfregel PTAX-SUM: Raten ergeben nicht den Jahresbetrag der Grundsteuer';
COMMENT ON FUNCTION immo_rule_use_change_vat_option(bigint,jsonb) IS 'Prüfregel USE-CHANGE-VAT-OPTION: Umsatzsteuer nach Nutzungsänderung nicht geprüft';
COMMENT ON FUNCTION immo_rule_use_change_no_permit(bigint,jsonb) IS 'Prüfregel USE-CHANGE-NO-PERMIT: Nutzungsänderung ohne Genehmigung oder Anzeige erfasst';
COMMENT ON FUNCTION immo_rule_epc_expired(bigint,jsonb) IS 'Prüfregel EPC-EXPIRED: Energieausweis abgelaufen';
COMMENT ON FUNCTION immo_rule_epc_kind_demand_required(bigint,jsonb) IS 'Prüfregel EPC-KIND-DEMAND-REQUIRED: Bedarfsausweis ist vorgeschrieben, hinterlegt ist ein Verbrauchsausweis';
COMMENT ON FUNCTION immo_rule_epc_missing_rental(bigint,jsonb) IS 'Prüfregel EPC-MISSING-RENTAL: Kein gültiger Energieausweis bei Vermietung oder Verkauf';
COMMENT ON FUNCTION immo_rule_epc_not_official(bigint,jsonb) IS 'Prüfregel EPC-NOT-OFFICIAL: Verbrauchsschätzung darf nicht als Energieausweis erscheinen';
COMMENT ON FUNCTION immo_rule_epc_registry_no_missing(bigint,jsonb) IS 'Prüfregel EPC-REGISTRY-NO-MISSING: Registriernummer des Energieausweises fehlt';
COMMENT ON FUNCTION immo_rule_listing_epc_disclosure(bigint,jsonb) IS 'Prüfregel LISTING-EPC-DISCLOSURE: Pflichtangaben zum Energieausweis in der Immobilienanzeige fehlen';
COMMENT ON FUNCTION immo_rule_viewing_epc_presented(bigint,jsonb) IS 'Prüfregel VIEWING-EPC-PRESENTED: Energieausweis bei der Besichtigung nicht vorgelegt';
COMMENT ON FUNCTION immo_rule_heating_check_60b_due(bigint,jsonb) IS 'Prüfregel HEATING-CHECK-60B-DUE: Heizungsprüfung nach § 60b GEG fällig oder überfällig';
COMMENT ON FUNCTION immo_rule_hkv_remote_readable(bigint,jsonb) IS 'Prüfregel HKV-REMOTE-READABLE: Heizkostenverteiler und Zähler nicht fernablesbar';
COMMENT ON FUNCTION immo_rule_hydraulic_balance_60c(bigint,jsonb) IS 'Prüfregel HYDRAULIC-BALANCE-60C: Hydraulischer Abgleich nach Einbau eines Wärmeerzeugers nicht bestätigt';
COMMENT ON FUNCTION immo_rule_smoke_detector_responsible(bigint,jsonb) IS 'Prüfregel SMOKE-DETECTOR-RESPONSIBLE: Zuständigkeit für Rauchwarnmelder nicht geklärt';
COMMENT ON FUNCTION immo_rule_insurance_notice_deadline(bigint,jsonb) IS 'Prüfregel INSURANCE-NOTICE-DEADLINE: Kündigungsfrist der Versicherung läuft bald ab';
COMMENT ON FUNCTION immo_rule_insurance_usage_not_notified(bigint,jsonb) IS 'Prüfregel INSURANCE-USAGE-NOT-NOTIFIED: Nutzungsänderung der Versicherung nicht angezeigt';
COMMENT ON FUNCTION immo_rule_warranty_claim_deadline(bigint,jsonb) IS 'Prüfregel WARRANTY-CLAIM-DEADLINE: Gewährleistungsfrist endet bald, Mängelrüge prüfen';
COMMENT ON FUNCTION immo_rule_applicant_no_consent(bigint,jsonb) IS 'Prüfregel APPLICANT-NO-CONSENT: Einwilligung oder Rechtsgrundlage für Interessentendaten fehlt';
COMMENT ON FUNCTION immo_rule_applicant_retention(bigint,jsonb) IS 'Prüfregel APPLICANT-RETENTION: Löschfrist der Interessentendaten abgelaufen';
COMMENT ON FUNCTION immo_rule_applicant_selection_agg(bigint,jsonb) IS 'Prüfregel APPLICANT-SELECTION-AGG: Auswahl von Interessenten nur nach sachlichen Kriterien';
