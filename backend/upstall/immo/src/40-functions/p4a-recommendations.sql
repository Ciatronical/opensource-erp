-- p4a-recommendations.sql: Paket P4: Auslöser der Empfehlungen (Darlehen, Steuer, Energie, Betrieb). Signatur wie von immo_recommendations_refresh erwartet:
-- immo_rule_<code>(p_owner_id integer, p_scope jsonb) RETURNS jsonb, Liste von {entity_type, entity_id, amount, saving_per_year, due_on, earliest_on, bucket, text_params, evidence}.
-- Jede Empfehlung trägt in evidence die Quelle (source) und die berechneten Fakten; die Funktionen lesen nur. Nicht umgesetzt in diesem Paket: dscr_low, negative_leverage,
-- loan_variable_review, own_use_low_rent, reserve_low, hydraulic_balance, heater_age, roof_inspection_storm, use_change_checklist, vacancy_no_listing, insurance_sum_vs_area.

-- Gebäude eines Eigentümers (Eigentum oder Erwerb); ohne Eigentümer alle
CREATE OR REPLACE FUNCTION immo_p4_owner_buildings(p_owner_id integer) RETURNS SETOF integer LANGUAGE sql STABLE AS $$
    SELECT b.id FROM buildings_immo b WHERE p_owner_id IS NULL
    UNION SELECT o.building_id FROM ownerships_immo o WHERE o.holder_owner_id = p_owner_id AND o.building_id IS NOT NULL AND (o.valid_to IS NULL OR o.valid_to >= CURRENT_DATE)
    UNION SELECT ao.building_id FROM acquisition_objects_immo ao JOIN acquisitions_immo a ON a.id = ao.acquisition_id WHERE a.owner_id = p_owner_id AND ao.building_id IS NOT NULL
$$;

-- Stufe des Vorlaufs: kleinste Stufe aus lead_schedule_days (Tage), die die verbleibenden Tage erreicht oder unterschreitet; NULL, wenn noch keine erreicht ist
CREATE OR REPLACE FUNCTION immo_p4_bucket(p_rule text, p_days integer) RETURNS text LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT COALESCE((SELECT MIN(x::integer)::text FROM jsonb_array_elements_text((SELECT lead_schedule_days FROM recommendation_rules_immo WHERE code = p_rule)) x WHERE x::integer >= p_days),
                    (SELECT 'lead' FROM recommendation_rules_immo WHERE code = p_rule AND lead_schedule_days IS NULL AND p_days <= COALESCE(default_lead_days, 3650))));
END
$$;

-- A  Darlehen ----------------------------------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_rule_loan_fixed_rate_ending(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE l record; v_days integer; v_b text; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR l IN SELECT c.id, c.title, t.fixed_rate_until, t.rate_nominal FROM loans_immo ln JOIN contracts_immo c ON c.id = ln.contract_id JOIN LATERAL immo_p4_loan_term(c.id, CURRENT_DATE) t ON t.id IS NOT NULL
              WHERE c.contract_type_code = 'loan_in' AND (p_owner_id IS NULL OR c.owner_id = p_owner_id) AND t.fixed_rate_until > CURRENT_DATE AND NOT COALESCE(t.is_variable_rate, false) LOOP
        v_days := l.fixed_rate_until - CURRENT_DATE; v_b := immo_p4_bucket('loan_fixed_rate_ending', v_days);
        IF v_b IS NULL THEN CONTINUE; END IF;
        v_out := v_out || jsonb_build_object('entity_type', 'contract', 'entity_id', l.id, 'due_on', l.fixed_rate_until, 'bucket', v_b, 'title', 'Zinsbindung endet: ' || COALESCE(l.title, 'Darlehen'),
            'amount', (immo_loan_balance(l.id, l.fixed_rate_until) ->> 'balance')::numeric,
            'text_params', jsonb_build_object('fixed_rate_until', l.fixed_rate_until, 'days', v_days),
            'evidence', jsonb_build_object('source', 'loan_terms_immo.fixed_rate_until', 'fixed_rate_until', l.fixed_rate_until, 'rate_nominal', l.rate_nominal, 'balance_at_end', immo_loan_balance(l.id, l.fixed_rate_until) -> 'balance'));
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_loan_balance_at_fix(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE l record; v_days integer; v_b text; v_out jsonb := '[]'::jsonb; v_bal numeric;
BEGIN
    FOR l IN SELECT c.id, c.title, t.fixed_rate_until FROM loans_immo ln JOIN contracts_immo c ON c.id = ln.contract_id JOIN LATERAL immo_p4_loan_term(c.id, CURRENT_DATE) t ON t.id IS NOT NULL
              WHERE c.contract_type_code = 'loan_in' AND (p_owner_id IS NULL OR c.owner_id = p_owner_id) AND t.fixed_rate_until > CURRENT_DATE LOOP
        v_days := l.fixed_rate_until - CURRENT_DATE; v_b := immo_p4_bucket('loan_balance_at_fix', v_days);
        IF v_b IS NULL THEN CONTINUE; END IF;
        v_bal := (immo_loan_balance(l.id, l.fixed_rate_until) ->> 'balance')::numeric;
        v_out := v_out || jsonb_build_object('entity_type', 'contract', 'entity_id', l.id, 'due_on', l.fixed_rate_until, 'bucket', v_b, 'amount', v_bal, 'title', 'Restschuld bei Zinsbindungsende: ' || COALESCE(l.title, 'Darlehen'),
            'text_params', jsonb_build_object('balance', v_bal), 'evidence', jsonb_build_object('source', 'immo_loan_balance', 'balance_at_end', v_bal, 'fixed_rate_until', l.fixed_rate_until));
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_loan_forward_option(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE l record; v_lead numeric := immo_p4_preq('loan.forward_lead_months'); v_out jsonb := '[]'::jsonb; v_mr numeric; v_b text; v_days integer;
BEGIN
    SELECT value INTO v_mr FROM market_rates_immo ORDER BY rate_date DESC LIMIT 1;
    FOR l IN SELECT c.id, c.title, t.fixed_rate_until FROM loans_immo ln JOIN contracts_immo c ON c.id = ln.contract_id JOIN LATERAL immo_p4_loan_term(c.id, CURRENT_DATE) t ON t.id IS NOT NULL
              WHERE c.contract_type_code = 'loan_in' AND (p_owner_id IS NULL OR c.owner_id = p_owner_id) AND t.fixed_rate_until > CURRENT_DATE AND t.fixed_rate_until <= immo_add_months(CURRENT_DATE, v_lead::integer) LOOP
        v_days := l.fixed_rate_until - CURRENT_DATE; v_b := COALESCE(immo_p4_bucket('loan_forward_option', v_days), 'open');
        v_out := v_out || jsonb_build_object('entity_type', 'contract', 'entity_id', l.id, 'due_on', l.fixed_rate_until, 'bucket', v_b, 'title', 'Forward-Darlehen möglich: ' || COALESCE(l.title, 'Darlehen'),
            'text_params', jsonb_build_object('fixed_rate_until', l.fixed_rate_until), 'evidence', jsonb_build_object('source', 'loan.forward_lead_months', 'forward_lead_months', v_lead, 'market_value', v_mr));
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_loan_special_termination_10y(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE l record; r jsonb; v_days integer; v_b text; v_out jsonb := '[]'::jsonb; v_mr numeric;
BEGIN
    SELECT value INTO v_mr FROM market_rates_immo ORDER BY rate_date DESC LIMIT 1;
    FOR l IN SELECT c.id, c.title FROM loans_immo ln JOIN contracts_immo c ON c.id = ln.contract_id WHERE c.contract_type_code = 'loan_in' AND (p_owner_id IS NULL OR c.owner_id = p_owner_id) LOOP
        r := immo_loan_489_date(l.id, 'early');
        IF NOT COALESCE((r ->> 'applicable')::boolean, false) OR r ->> 'latest_notice_on' IS NULL THEN CONTINUE; END IF;
        v_days := (r ->> 'latest_notice_on')::date - CURRENT_DATE;
        IF v_days < 0 THEN CONTINUE; END IF;
        v_b := immo_p4_bucket('loan_special_termination_10y', v_days);
        IF v_b IS NULL THEN CONTINUE; END IF;
        v_out := v_out || jsonb_build_object('entity_type', 'contract', 'entity_id', l.id, 'due_on', (r ->> 'latest_notice_on')::date, 'bucket', v_b, 'title', 'Sonderkündigungsrecht nach § 489 BGB: ' || COALESCE(l.title, 'Darlehen'),
            'text_params', jsonb_build_object('effective_on', r -> 'effective_on'), 'needs_professional_advice', true,
            'evidence', jsonb_build_object('source', 'immo_loan_489_date', 'effective_on', r -> 'effective_on', 'latest_notice_on', r -> 'latest_notice_on', 'market_value', v_mr, 'savings_year_est', r -> 'savings_year_est'));
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_loan_rate_vs_market(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE l record; v_mr numeric; v_out jsonb := '[]'::jsonb; v_bal numeric;
BEGIN
    -- gleiche Zinsart wie bei § 489: Bauzins 10 Jahre, sonst effektiver Wohnungsbaukreditzins (nie eine beliebige Reihe)
    SELECT m.value INTO v_mr FROM market_rates_immo m WHERE m.rate_type_code IN ('building_loan_10y', 'housing_loan_effective') ORDER BY (m.rate_type_code = 'building_loan_10y') DESC, m.rate_date DESC LIMIT 1;
    FOR l IN SELECT c.id, c.title, t.rate_nominal FROM loans_immo ln JOIN contracts_immo c ON c.id = ln.contract_id JOIN LATERAL immo_p4_loan_term(c.id, CURRENT_DATE) t ON t.id IS NOT NULL
              WHERE c.contract_type_code = 'loan_in' AND (p_owner_id IS NULL OR c.owner_id = p_owner_id) AND t.rate_nominal IS NOT NULL LOOP
        IF v_mr IS NOT NULL AND l.rate_nominal <= v_mr + 0.5 THEN CONTINUE; END IF;
        v_bal := COALESCE((immo_loan_balance(l.id, CURRENT_DATE) ->> 'balance')::numeric, 0);
        IF v_bal <= 0.005 THEN CONTINUE; END IF;
        v_out := v_out || jsonb_build_object('entity_type', 'contract', 'entity_id', l.id, 'bucket', 'y' || EXTRACT(year FROM CURRENT_DATE)::integer, 'title', 'Darlehenszins über dem Marktzins: ' || COALESCE(l.title, 'Darlehen'),
            'amount', v_bal, 'saving_per_year', CASE WHEN v_mr IS NOT NULL THEN round(v_bal * (l.rate_nominal - v_mr) / 100, 2) END, 'text_params', jsonb_build_object('rate', l.rate_nominal, 'market', v_mr),
            'evidence', jsonb_build_object('source', 'market_rates_immo', 'rate_nominal', l.rate_nominal, 'market_value', v_mr, 'balance', v_bal));
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_loan_special_repay_unused(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE l record; w jsonb; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR l IN SELECT c.id, c.title FROM loans_immo ln JOIN contracts_immo c ON c.id = ln.contract_id WHERE c.contract_type_code = 'loan_in' AND (p_owner_id IS NULL OR c.owner_id = p_owner_id) LOOP
        w := immo_loan_special_window(jsonb_build_object('loan_id', l.id));
        IF NOT COALESCE((w ->> 'allowed')::boolean, false) OR (w ->> 'remaining')::numeric <= 0 OR (w ->> 'window_to')::date - CURRENT_DATE > 90 THEN CONTINUE; END IF;
        v_out := v_out || jsonb_build_object('entity_type', 'contract', 'entity_id', l.id, 'due_on', (w ->> 'window_to')::date, 'bucket', 'w' || (w ->> 'window_to'), 'amount', (w ->> 'remaining')::numeric,
            'title', 'Sondertilgungsrecht nicht ausgeschöpft: ' || COALESCE(l.title, 'Darlehen'), 'text_params', jsonb_build_object('remaining', w -> 'remaining'),
            'evidence', jsonb_build_object('source', 'immo_loan_special_window', 'allowance', w -> 'allowance', 'used', w -> 'used', 'remaining', w -> 'remaining', 'window_to', w -> 'window_to'));
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_ltv_high(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE o record; d jsonb; v_warn numeric; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR o IN SELECT id FROM owners_immo WHERE p_owner_id IS NULL OR id = p_owner_id LOOP
        d := immo_finance_dashboard(jsonb_build_object('owner_id', o.id));
        IF COALESCE((d ->> 'ltv_warning')::boolean, false) THEN
            v_out := v_out || jsonb_build_object('entity_type', 'owner', 'entity_id', o.id, 'bucket', 'y' || EXTRACT(year FROM CURRENT_DATE)::integer, 'title', 'Beleihungsauslauf über der Warnschwelle', 'amount', (d ->> 'total_debt')::numeric,
                'text_params', jsonb_build_object('ltv_pct', d -> 'ltv_pct', 'warn_pct', d -> 'ltv_warn_pct'),
                'evidence', jsonb_build_object('source', 'kpi.ltv_warn_pct', 'ltv_pct', d -> 'ltv_pct', 'warn_pct', d -> 'ltv_warn_pct', 'total_debt', d -> 'total_debt', 'purchase_value_total', d -> 'purchase_value_total'));
        END IF;
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_land_charge_without_loan(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE e record; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR e IN SELECT en.id, en.amount, c.loan_id, ev.plot_id FROM land_register_entries_immo en JOIN loan_collaterals_immo c ON c.land_register_entry_id = en.id
              LEFT JOIN LATERAL (SELECT x.plot_id FROM encumbrances_immo x WHERE x.land_register_entry_id = en.id AND x.plot_id IS NOT NULL LIMIT 1) ev ON true
              WHERE en.status_code = 'active' AND ev.plot_id IS NOT NULL AND COALESCE((immo_loan_balance(c.loan_id, CURRENT_DATE) ->> 'balance')::numeric, 0) <= 0.005 LOOP
        v_out := v_out || jsonb_build_object('entity_type', 'plot', 'entity_id', e.plot_id, 'bucket', 'e' || e.id, 'title', 'Grundschuld ohne Darlehen: Rückgewähranspruch klären', 'amount', e.amount,
            'text_params', jsonb_build_object('entry_id', e.id), 'evidence', jsonb_build_object('source', 'land_register_entries_immo', 'entry_id', e.id, 'loan_id', e.loan_id, 'amount', e.amount));
    END LOOP;
    RETURN v_out;
END $$;

-- B  Steuer --------------------------------------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_rule_speculation_period_end(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE a record; r jsonb; v_days integer; v_b text; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR a IN SELECT id, title FROM acquisitions_immo WHERE (p_owner_id IS NULL OR owner_id = p_owner_id) AND COALESCE(status_code, '') <> 'cancelled' AND disposed_acquisition_id IS NULL LOOP
        BEGIN r := immo_speculation_check(a.id); EXCEPTION WHEN OTHERS THEN CONTINUE; END;
        IF NOT COALESCE((r ->> 'within_period')::boolean, false) OR COALESCE((r ->> 'own_use_exempt')::boolean, false) THEN CONTINUE; END IF;
        v_days := (r ->> 'free_from')::date - CURRENT_DATE; v_b := immo_p4_bucket('speculation_period_end', v_days);
        IF v_b IS NULL THEN CONTINUE; END IF;
        v_out := v_out || jsonb_build_object('entity_type', 'acquisition', 'entity_id', a.id, 'due_on', (r ->> 'free_from')::date, 'bucket', v_b, 'title', 'Spekulationsfrist endet: ' || COALESCE(a.title, 'Erwerb'),
            'text_params', jsonb_build_object('free_from', r -> 'free_from'), 'needs_professional_advice', true,
            'evidence', jsonb_build_object('source', 'tax.speculation_years', 'free_from', r -> 'free_from', 'anchor_date', r -> 'anchor_date', 'legal_ref', r -> 'legal_ref'));
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_ank_15pct_watch(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE w record; r jsonb; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR w IN SELECT k.acquisition_id, k.building_id FROM ank_watches_immo k JOIN acquisitions_immo a ON a.id = k.acquisition_id WHERE (p_owner_id IS NULL OR a.owner_id = p_owner_id) AND k.window_end >= CURRENT_DATE LOOP
        r := immo_ank_15pct(w.acquisition_id);
        IF r ->> 'status' NOT IN ('near', 'exceeded') THEN CONTINUE; END IF;
        v_out := v_out || jsonb_build_object('entity_type', 'building', 'entity_id', w.building_id, 'due_on', (r ->> 'window_to')::date, 'bucket', r ->> 'status' || ':' || w.acquisition_id, 'title', 'Anschaffungsnahe Herstellungskosten: 15-Prozent-Grenze',
            'amount', (r ->> 'counted')::numeric, 'text_params', jsonb_build_object('ratio_pct', r -> 'ratio_pct', 'status', r -> 'status'), 'needs_professional_advice', true,
            'evidence', jsonb_build_object('source', 'immo_ank_15pct', 'status', r -> 'status', 'counted', r -> 'counted', 'threshold_amount', r -> 'threshold_amount', 'window_to', r -> 'window_to'));
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_property_tax_due(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE t record; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR t IN SELECT i.id, i.due_on, i.amount, a.plot_id FROM property_tax_installments_immo i JOIN property_tax_assessments_immo a ON a.id = i.assessment_id
              WHERE i.paid_on IS NULL AND i.due_on BETWEEN CURRENT_DATE AND CURRENT_DATE + 14 AND (p_owner_id IS NULL OR a.owner_id = p_owner_id) LOOP
        v_out := v_out || jsonb_build_object('entity_type', 'plot', 'entity_id', t.plot_id, 'due_on', t.due_on, 'bucket', 'i' || t.id, 'amount', t.amount, 'title', 'Grundsteuer fällig',
            'text_params', jsonb_build_object('due_on', t.due_on), 'evidence', jsonb_build_object('source', 'property_tax_installments_immo', 'installment_id', t.id, 'amount', t.amount));
    END LOOP;
    RETURN v_out;
END $$;

-- Kennzahlen je Haus (immo_kpis): Schuldendienstdeckung zu niedrig, negativer Hebel. Nur Häuser mit Darlehensbezug liefern Werte, sonst kein Treffer.
CREATE OR REPLACE FUNCTION immo_p4_kpi_flag(p_owner_id integer, p_flag text, p_rule text, p_title text) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE b integer; k jsonb; v_out jsonb := '[]'::jsonb; v_year integer := EXTRACT(year FROM CURRENT_DATE)::integer - 1;
BEGIN
    FOR b IN SELECT * FROM immo_p4_owner_buildings(p_owner_id) LOOP
        BEGIN
            k := immo_kpis('building', b, v_year);
        EXCEPTION WHEN OTHERS THEN CONTINUE;
        END;
        IF COALESCE((k -> 'flags' ->> p_flag)::boolean, false) THEN
            v_out := v_out || jsonb_build_object('entity_type', 'building', 'entity_id', b, 'bucket', 'y' || v_year, 'title', p_title,
                'text_params', jsonb_build_object('year', v_year, 'dscr', k -> 'kpis' -> 'dscr', 'net_yield_pct', k -> 'kpis' -> 'net_yield_pct'),
                'evidence', jsonb_build_object('source', 'immo_kpis', 'rule', p_rule, 'year', v_year, 'kpis', k -> 'kpis', 'inputs', k -> 'inputs'));
        END IF;
    END LOOP;
    RETURN v_out;
END $$;
CREATE OR REPLACE FUNCTION immo_rule_dscr_low(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT immo_p4_kpi_flag(p_owner_id, 'dscr_low', 'dscr_low', 'Schuldendienstdeckung unter der Schwelle'));
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_negative_leverage(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT immo_p4_kpi_flag(p_owner_id, 'neg_leverage', 'negative_leverage', 'Darlehenszins über der Nettorendite (negativer Hebel)'));
END
$$;
COMMENT ON FUNCTION immo_p4_kpi_flag(integer, text, text, text) IS 'Empfehlungs-Hilfe: Häuser eines Eigentümers, deren Kennzahlenmarke (immo_kpis.flags) gesetzt ist';
COMMENT ON FUNCTION immo_rule_dscr_low(integer, jsonb) IS 'Empfehlung: Schuldendienstdeckung unter der Schwelle (Rechtsparameter kpi.dscr_min)';
COMMENT ON FUNCTION immo_rule_negative_leverage(integer, jsonb) IS 'Empfehlung: Darlehenszins über der Nettorendite';

-- C  Energie und Betrieb --------------------------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_rule_energy_cert_expiring(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE b integer; r jsonb; c jsonb; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR b IN SELECT * FROM immo_p4_owner_buildings(p_owner_id) LOOP
        r := immo_energy_certificate_status(b);
        FOR c IN SELECT x FROM jsonb_array_elements(r -> 'certificates') x LOOP
            IF c ->> 'days_to_expiry' IS NULL OR (c ->> 'days_to_expiry')::integer > COALESCE((SELECT default_lead_days FROM recommendation_rules_immo WHERE code = 'energy_cert_expiring'), 180) THEN CONTINUE; END IF;
            v_out := v_out || jsonb_build_object('entity_type', 'building', 'entity_id', b, 'due_on', (c ->> 'valid_to')::date, 'bucket', 'c' || (c ->> 'certificate_id'), 'title', 'Energieausweis läuft ab oder ist abgelaufen',
                'text_params', jsonb_build_object('valid_to', c -> 'valid_to'), 'evidence', jsonb_build_object('source', 'energy_certificates_immo', 'certificate_id', c -> 'certificate_id', 'valid_to', c -> 'valid_to', 'expired', c -> 'expired'));
        END LOOP;
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_energy_cert_missing(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE b integer; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR b IN SELECT * FROM immo_p4_owner_buildings(p_owner_id) LOOP
        IF EXISTS (SELECT 1 FROM units_immo u JOIN unit_types_immo t ON t.code = u.unit_type_code WHERE u.building_id = b AND COALESCE(t.counts_as_dwelling, false) AND u.valid_from <= CURRENT_DATE AND (u.valid_to IS NULL OR u.valid_to >= CURRENT_DATE))
           AND NOT EXISTS (SELECT 1 FROM energy_certificates_immo c WHERE c.building_id = b AND c.valid_from <= CURRENT_DATE AND (c.valid_to IS NULL OR c.valid_to >= CURRENT_DATE)) THEN
            v_out := v_out || jsonb_build_object('entity_type', 'building', 'entity_id', b, 'bucket', 'missing', 'title', 'Kein gültiger Energieausweis', 'text_params', '{}'::jsonb, 'evidence', jsonb_build_object('source', 'energy_certificates_immo', 'building_id', b));
        END IF;
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_estimate_stale(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE b integer; v_max integer := COALESCE(immo_p4_pnum('energy.estimate_max_age_months')::integer, 12); v_last date; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR b IN SELECT * FROM immo_p4_owner_buildings(p_owner_id) LOOP
        SELECT MAX(basis_to) INTO v_last FROM energy_estimates_immo WHERE building_id = b;
        IF v_last IS NOT NULL AND v_last < immo_add_months(CURRENT_DATE, -v_max) THEN
            v_out := v_out || jsonb_build_object('entity_type', 'building', 'entity_id', b, 'bucket', 'e' || to_char(v_last, 'YYYYMM'), 'title', 'Verbrauchsschätzung veraltet', 'text_params', jsonb_build_object('last', v_last),
                'evidence', jsonb_build_object('source', 'energy_estimates_immo', 'basis_to', v_last, 'max_age_months', v_max));
        END IF;
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_epc_missing_vacant(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE u record; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR u IN SELECT un.id, un.building_id FROM units_immo un JOIN unit_types_immo t ON t.code = un.unit_type_code WHERE COALESCE(t.counts_as_dwelling, false) AND un.building_id IN (SELECT * FROM immo_p4_owner_buildings(p_owner_id))
               AND un.valid_from <= CURRENT_DATE AND (un.valid_to IS NULL OR un.valid_to >= CURRENT_DATE) AND immo_unit_status(un.id, CURRENT_DATE) = 'vacant'
               AND NOT EXISTS (SELECT 1 FROM energy_certificates_immo c WHERE c.building_id = un.building_id AND (c.valid_to IS NULL OR c.valid_to >= CURRENT_DATE)) LOOP
        v_out := v_out || jsonb_build_object('entity_type', 'unit', 'entity_id', u.id, 'bucket', 'v', 'title', 'Leerstehende Einheit ohne gültigen Energieausweis', 'text_params', '{}'::jsonb,
            'evidence', jsonb_build_object('source', 'immo_unit_status', 'unit_id', u.id, 'building_id', u.building_id));
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_p4_obl_rec(p_owner_id integer, p_states text[], p_title text, p_rule text) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE x jsonb; v_out jsonb := '[]'::jsonb; b integer;
BEGIN
    FOR b IN SELECT * FROM immo_p4_owner_buildings(p_owner_id) LOOP
        FOR x IN SELECT i FROM jsonb_array_elements(immo_obligations_due(CURRENT_DATE, b, 90) -> 'items') i WHERE i ->> 'state' = ANY (p_states) LOOP
            v_out := v_out || jsonb_build_object('entity_type', 'building', 'entity_id', b, 'due_on', (x ->> 'due_on')::date, 'bucket', 'o' || (x ->> 'obligation_id') || ':' || COALESCE(x ->> 'due_on', 'n'), 'title', p_title || ': ' || (x ->> 'name'),
                'text_params', jsonb_build_object('type_code', x -> 'type_code', 'due_on', x -> 'due_on'), 'evidence', jsonb_build_object('source', 'immo_obligations_due', 'rule', p_rule, 'obligation_id', x -> 'obligation_id', 'type_code', x -> 'type_code', 'due_on', x -> 'due_on', 'legal_ref', x -> 'legal_ref'));
        END LOOP;
    END LOOP;
    RETURN v_out;
END $$;
CREATE OR REPLACE FUNCTION immo_rule_obligation_overdue(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT immo_p4_obl_rec(p_owner_id, ARRAY['overdue'], 'Betreiberpflicht überfällig', 'obligation_overdue'));
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_obligation_due_soon(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT immo_p4_obl_rec(p_owner_id, ARRAY['due'], 'Betreiberpflicht fällig', 'obligation_due_soon'));
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_obligation_unknown_due(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT immo_p4_obl_rec(p_owner_id, ARRAY['unknown'], 'Fälligkeit nicht ermittelbar', 'obligation_unknown_due'));
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_heating_inspection_60b(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) FROM jsonb_array_elements(immo_p4_obl_rec(p_owner_id, ARRAY['overdue', 'due', 'upcoming'], 'Heizungsprüfung nach § 60b GEG', 'heating_inspection_60b')) x WHERE x -> 'evidence' ->> 'type_code' = 'heating_check_60b');
END
$$;
CREATE OR REPLACE FUNCTION immo_rule_legionella_cycle(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) FROM jsonb_array_elements(immo_p4_obl_rec(p_owner_id, ARRAY['overdue', 'due', 'upcoming'], 'Legionellenuntersuchung', 'legionella_cycle')) x WHERE x -> 'evidence' ->> 'type_code' = 'legionella_test');
END
$$;

CREATE OR REPLACE FUNCTION immo_rule_warranty_ending(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE x jsonb; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR x IN SELECT i FROM jsonb_array_elements(immo_warranty_deadlines(CURRENT_DATE, 90) -> 'items') i WHERE i ->> 'state' IN ('due', 'expired') AND (i ->> 'building_id') IS NOT NULL
               AND (i ->> 'building_id')::integer IN (SELECT * FROM immo_p4_owner_buildings(p_owner_id)) LOOP
        v_out := v_out || jsonb_build_object('entity_type', 'building', 'entity_id', (x ->> 'building_id')::integer, 'due_on', (x ->> 'ends_on')::date, 'bucket', 'w' || (x ->> 'warranty_id'), 'title', 'Gewährleistung endet: ' || COALESCE(x ->> 'description', ''),
            'text_params', jsonb_build_object('ends_on', x -> 'ends_on'), 'evidence', jsonb_build_object('source', 'warranties_immo', 'warranty_id', x -> 'warranty_id', 'ends_on', x -> 'ends_on'));
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_insurance_notice_window(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE x jsonb; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR x IN SELECT i FROM jsonb_array_elements(immo_insurance_deadlines(CURRENT_DATE, 120) -> 'items') i WHERE (i ->> 'notice_days_left')::integer BETWEEN 0 AND 120 LOOP
        v_out := v_out || jsonb_build_object('entity_type', 'contract', 'entity_id', (x ->> 'contract_id')::bigint, 'due_on', (x ->> 'notice_by')::date, 'bucket', 'i' || (x ->> 'main_due_on'), 'title', 'Versicherung: Kündigungsfenster',
            'text_params', jsonb_build_object('notice_by', x -> 'notice_by'), 'evidence', jsonb_build_object('source', 'immo_insurance_deadlines', 'main_due_on', x -> 'main_due_on', 'notice_by', x -> 'notice_by', 'policy_no', x -> 'policy_no'));
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_defect_overdue(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE d record; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR d IN SELECT id, building_id, title, response_due_on, remedy_due_on FROM defects_immo WHERE building_id IN (SELECT * FROM immo_p4_owner_buildings(p_owner_id)) AND status_code NOT IN ('remedied', 'rejected', 'closed')
               AND LEAST(COALESCE(response_due_on, remedy_due_on), COALESCE(remedy_due_on, response_due_on)) < CURRENT_DATE LOOP
        v_out := v_out || jsonb_build_object('entity_type', 'building', 'entity_id', d.building_id, 'due_on', LEAST(COALESCE(d.response_due_on, d.remedy_due_on), COALESCE(d.remedy_due_on, d.response_due_on)), 'bucket', 'd' || d.id, 'title', 'Mangel überfällig: ' || d.title,
            'text_params', jsonb_build_object('defect_id', d.id), 'evidence', jsonb_build_object('source', 'defects_immo', 'defect_id', d.id, 'response_due_on', d.response_due_on, 'remedy_due_on', d.remedy_due_on));
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_work_order_over_budget(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE w record; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR w IN SELECT id, title, building_id, budget_amount, final_amount FROM work_orders_immo WHERE building_id IN (SELECT * FROM immo_p4_owner_buildings(p_owner_id)) AND budget_amount IS NOT NULL AND final_amount IS NOT NULL AND final_amount > budget_amount LOOP
        v_out := v_out || jsonb_build_object('entity_type', 'building', 'entity_id', w.building_id, 'bucket', 'w' || w.id, 'amount', w.final_amount - w.budget_amount, 'title', 'Auftrag über dem Budget: ' || w.title,
            'text_params', jsonb_build_object('work_order_id', w.id), 'evidence', jsonb_build_object('source', 'work_orders_immo', 'work_order_id', w.id, 'budget', w.budget_amount, 'final', w.final_amount));
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_key_not_returned(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE k record; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR k IN SELECT ky.id, ky.unit_id, ky.key_no FROM keys_immo ky JOIN key_handouts_immo h ON h.key_id = ky.id AND h.valid_to IS NULL
              WHERE ky.status_code = 'issued' AND ky.unit_id IS NOT NULL AND immo_unit_status(ky.unit_id, CURRENT_DATE) = 'vacant' AND (SELECT building_id FROM units_immo WHERE id = ky.unit_id) IN (SELECT * FROM immo_p4_owner_buildings(p_owner_id)) LOOP
        v_out := v_out || jsonb_build_object('entity_type', 'unit', 'entity_id', k.unit_id, 'bucket', 'k' || k.id, 'title', 'Schlüssel nicht zurückgegeben: ' || COALESCE(k.key_no, ''), 'text_params', jsonb_build_object('key_id', k.id),
            'evidence', jsonb_build_object('source', 'keys_immo', 'key_id', k.id));
    END LOOP;
    RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION immo_rule_permit_conditions_open(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE p record; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR p IN SELECT bp.id, bp.building_id, bp.file_no FROM building_permits_immo bp WHERE bp.building_id IN (SELECT * FROM immo_p4_owner_buildings(p_owner_id)) AND bp.conditions IS NOT NULL AND bp.conditions_fulfilled_on IS NULL LOOP
        v_out := v_out || jsonb_build_object('entity_type', 'building', 'entity_id', p.building_id, 'bucket', 'p' || p.id, 'title', 'Auflagen der Genehmigung offen: ' || COALESCE(p.file_no, ''), 'text_params', jsonb_build_object('permit_id', p.id),
            'evidence', jsonb_build_object('source', 'building_permits_immo', 'permit_id', p.id));
    END LOOP;
    RETURN v_out;
END $$;

-- Namensgleich mit der Prüfregel APPLICANT-RETENTION (bigint); diese Überladung gehört zur Empfehlung
CREATE OR REPLACE FUNCTION immo_rule_applicant_retention(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_n integer; v_out jsonb := '[]'::jsonb;
BEGIN
    SELECT COUNT(*) INTO v_n FROM applicants_immo WHERE anonymized_on IS NULL AND delete_after IS NOT NULL AND delete_after < CURRENT_DATE;
    IF v_n > 0 THEN
        v_out := jsonb_build_array(jsonb_build_object('entity_type', 'owner', 'entity_id', COALESCE(p_owner_id, (SELECT MIN(id) FROM owners_immo)), 'bucket', 'a' || to_char(CURRENT_DATE, 'YYYYMM'), 'title', 'Bewerberdaten sind zu löschen',
            'text_params', jsonb_build_object('count', v_n), 'evidence', jsonb_build_object('source', 'applicants_immo.delete_after', 'count', v_n)));
    END IF;
    RETURN v_out;
END $$;

COMMENT ON FUNCTION immo_p4_owner_buildings(integer) IS 'Gebäude eines Eigentümers aus Eigentum und Erwerb, ohne Eigentümer alle';
COMMENT ON FUNCTION immo_p4_bucket(text, integer) IS 'Stufe des Vorlaufs einer Empfehlungsregel (kleinste erreichte Stufe aus lead_schedule_days)';
COMMENT ON FUNCTION immo_rule_loan_fixed_rate_ending(integer, jsonb) IS 'Empfehlung: Zinsbindung endet (Vorlaufstufen aus der Regel)';
COMMENT ON FUNCTION immo_rule_loan_special_termination_10y(integer, jsonb) IS 'Empfehlung: Sonderkündigungsrecht § 489 BGB, Frist zur Erklärung läuft';
