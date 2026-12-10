-- 592-vp4-nachrechnung.sql: Gegenprüfung Paket 4: unabhängig nachgerechnete Werte (Python-Rechnung, nicht aus den Tests des Umsetzers) und Grenzfälle.
-- Ankaufsrechnung, Tilgungsplan act/360 und act/act, Abschreibung unterjährig, Spekulationsfrist (Grenztag, Selbstnutzung ab Besitzübergang).
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.mk_loan(p_amount numeric, p_rate numeric, p_init_pct numeric, p_method text, p_disb date, p_first date, p_interval text DEFAULT 'monthly') RETURNS integer LANGUAGE plpgsql AS $f$
DECLARE v_id integer;
BEGIN
    INSERT INTO contracts_immo (contract_type_code, title, valid_from) VALUES ('loan_in', 'Testdarlehen', p_disb) RETURNING id INTO v_id;
    INSERT INTO loans_immo (contract_id, loan_type_code, nominal_amount, first_instalment_on) VALUES (v_id, 'annuity_loan', p_amount, p_first);
    INSERT INTO loan_terms_immo (loan_id, rate_nominal, interest_method_code, repayment_type_code, initial_repayment_pct, instalment_interval_code, valid_from)
    VALUES (v_id, p_rate, p_method, 'annuity', p_init_pct, p_interval, p_disb);
    INSERT INTO loan_disbursements_immo (loan_id, disbursed_on, amount) VALUES (v_id, p_disb, p_amount);
    RETURN v_id;
END
$f$;
DO $$
DECLARE
    r jsonb; s jsonb; L1 integer; L2 integer; L3 integer; v_o integer; v_p integer; v_b integer; v_bd integer; v_u integer; v_acq integer;
BEGIN
    -- Ankaufsrechnung: Kaufpreis 300.000, Nebenkosten 6,5 + 1,5 + 0,5 + 3,57 Prozent + 500; Miete 18.000, Leerstand 3, Verwaltung 5, Instandhaltung 12 je m2 bei 120 m2, nicht umlagefähig 600;
    -- Darlehen 240.000 zu 3,8 plus 2 Tilgung (10 Jahre fest), Grenzsteuersatz 42, AfA 2 Prozent, Grundanteil 20 Prozent (von Hand mit Python gerechnet)
    r := immo_prospect_calc_core('{"purchase_price":300000,"grest_rate_pct":6.5,"notary_pct":1.5,"register_pct":0.5,"broker_pct":3.57,"other_closing_costs":500,"rent_actual_year":18000,"vacancy_pct":3,"management_cost_pct":5,"maintenance_per_m2":12,"area_m2":120,"non_allocable_costs":600,"loan_amount":240000,"interest_pct":3.8,"repayment_pct":2,"fixed_years":10,"marginal_tax_pct":42,"depreciation_rate_pct":2,"price_land_share_pct":20,"target_net_yield_pct":4}'::jsonb);
    IF (r -> 'closing_costs' ->> 'total')::numeric <> 36710.00 OR (r ->> 'investment_total')::numeric <> 336710.00 THEN RAISE EXCEPTION 'Nebenkosten: %', r; END IF;
    IF (r -> 'income' ->> 'noi')::numeric <> 14547.00 OR (r -> 'kpis' ->> 'net_yield_pct')::numeric <> 4.32 OR (r -> 'kpis' ->> 'price_factor')::numeric <> 16.67 OR (r -> 'kpis' ->> 'gross_yield_pct')::numeric <> 6.00 THEN RAISE EXCEPTION 'Renditen: %', r -> 'kpis'; END IF;
    IF (r -> 'financing' ->> 'interest_year1')::numeric <> 9035.51 OR (r -> 'financing' ->> 'principal_year1')::numeric <> 4884.49 OR (r -> 'financing' ->> 'balance_after_fixation')::numeric <> 181717.02 THEN RAISE EXCEPTION 'Finanzierung: %', r -> 'financing'; END IF;
    IF (r -> 'kpis' ->> 'cashflow_before_tax')::numeric <> 627.00 OR (r -> 'kpis' ->> 'cashflow_after_tax')::numeric <> 574.87 OR (r -> 'kpis' ->> 'equity_return_pre_tax_pct')::numeric <> 5.70
       OR (r -> 'kpis' ->> 'dscr')::numeric <> 1.05 OR (r -> 'kpis' ->> 'max_price_for_target')::numeric <> 324060.85 THEN RAISE EXCEPTION 'Kennzahlen: %', r -> 'kpis'; END IF;
    -- Division durch null: Kaufpreis 0 und fehlende Fläche ergeben Eingabefehler bzw. Hinweis, nie Rohfehler
    BEGIN PERFORM immo_prospect_calc_core('{"purchase_price":0}'::jsonb); RAISE EXCEPTION 'Kaufpreis 0 nicht abgelehnt'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'IMMO\_%' THEN RAISE; END IF; END;
    r := immo_prospect_calc_core('{"purchase_price":100000,"rent_actual_year":0}'::jsonb);
    IF r -> 'kpis' -> 'price_factor' <> 'null'::jsonb THEN RAISE EXCEPTION 'Faktor ohne Miete: %', r -> 'kpis'; END IF;

    -- Tilgungsplan act/360: erste Periode 10.01. bis 29.02.2020 = 50 Tage; Rate (433,33) deckt die Zinsen (583,33) nicht: Tilgung 0 und Warnung
    L1 := pg_temp.mk_loan(100000, 4.2, 1.0, 'act_360', '2020-01-10', '2020-02-29');
    s := immo_loan_schedule(L1, '2020-04-30');
    IF (s -> 'rows' -> 0 ->> 'interest')::numeric <> 583.33 OR (s -> 'rows' -> 0 ->> 'principal')::numeric <> 0 THEN RAISE EXCEPTION 'act/360 Monat 1: %', s -> 'rows' -> 0; END IF;
    IF (s -> 'rows' -> 1 ->> 'interest')::numeric <> 338.33 OR (s -> 'rows' -> 1 ->> 'due_on') <> '2020-03-29' THEN RAISE EXCEPTION 'act/360 Monat 2 (29 Tage): %', s -> 'rows' -> 1; END IF;
    IF jsonb_array_length(s -> 'warnings') = 0 THEN RAISE EXCEPTION 'Warnung Rate unter Zinsen fehlt'; END IF;
    -- act/act vierteljährlich über das Schaltjahr 2020 (366 Tage): 100.000 * 4,2 % * 81 / 366 = 929,51
    L2 := pg_temp.mk_loan(100000, 4.2, 1.0, 'act_act', '2020-01-10', '2020-03-31', 'quarterly');
    s := immo_loan_schedule(L2, '2020-06-30');
    IF (s -> 'rows' -> 0 ->> 'interest')::numeric <> 929.51 OR (s -> 'rows' -> 0 ->> 'principal')::numeric <> 370.49 THEN RAISE EXCEPTION 'act/act Quartal 1: %', s -> 'rows' -> 0; END IF;
    IF (s -> 'rows' -> 1 ->> 'interest')::numeric <> 1040.39 THEN RAISE EXCEPTION 'act/act Quartal 2: %', s -> 'rows' -> 1; END IF;
    -- Summe der Tilgung bis zur Volltilgung = Darlehen (Rundung nachvollziehbar)
    L3 := pg_temp.mk_loan(100000, 4.2, 3.0, 'thirty_360', '2020-01-31', '2020-02-29');
    s := immo_loan_schedule(L3);
    IF abs((s -> 'totals' ->> 'principal')::numeric - 100000) > 0.005 OR NOT (s ->> 'fully_repaid')::boolean THEN RAISE EXCEPTION 'Volltilgung: %', s -> 'totals'; END IF;

    -- Abschreibung: Kauf 19.09.2024, Gebäude Baujahr 1990 zu 2 Prozent: September bis Dezember = 4 Monate = 2.000,00; danach 6.000,00; Fertigstellung 2023 zu 3 Prozent = 9.000,00; vor 1925 zu 2,5 Prozent, 31.12. = ein Monat 625,00
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'N592', 'N592', 'own', '2020-01-01') RETURNING id INTO v_o;
    INSERT INTO buildings_immo (code, name, building_type_code, year_built, valid_from) VALUES ('N592', 'Haus N592', 'apartment_building', 1990, '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO depreciation_bases_immo (owner_id, building_id, label, asset_type_code, method_code, base_amount, completion_year, start_date, valid_from) VALUES (v_o, v_b, 'a', 'building', 'linear_7_4', 300000, 1990, '2024-09-19', '2024-09-19') RETURNING id INTO v_bd;
    IF (immo_depreciation_year('depreciation_base', v_bd, 2024) ->> 'total')::numeric <> 2000.00 OR (immo_depreciation_year('depreciation_base', v_bd, 2025) ->> 'total')::numeric <> 6000.00 THEN RAISE EXCEPTION 'AfA 2 Prozent'; END IF;
    INSERT INTO depreciation_bases_immo (owner_id, building_id, label, asset_type_code, method_code, base_amount, completion_year, start_date, valid_from) VALUES (v_o, v_b, 'b', 'building', 'linear_7_4', 300000, 2023, '2024-01-01', '2024-01-01') RETURNING id INTO v_bd;
    IF (immo_depreciation_year('depreciation_base', v_bd, 2024) ->> 'total')::numeric <> 9000.00 THEN RAISE EXCEPTION 'AfA 3 Prozent'; END IF;
    INSERT INTO depreciation_bases_immo (owner_id, building_id, label, asset_type_code, method_code, base_amount, completion_year, start_date, valid_from) VALUES (v_o, v_b, 'c', 'building', 'linear_7_4', 300000, 1920, '2024-12-31', '2024-12-31') RETURNING id INTO v_bd;
    IF (immo_depreciation_year('depreciation_base', v_bd, 2024) ->> 'total')::numeric <> 625.00 THEN RAISE EXCEPTION 'AfA 2,5 Prozent, ein Monat: %', immo_depreciation_year('depreciation_base', v_bd, 2024); END IF;

    -- Spekulationsfrist: Vertrag 15.03.2015: am 15.03.2025 noch innerhalb (Frist endet mit Ablauf dieses Tages), frei ab 16.03.2025; 29.02.2016 plus zehn Jahre: 28.02.2026 laut § 188 Abs. 3 BGB
    INSERT INTO acquisitions_immo (acquisition_kind_code, owner_id, deed_date, acquisition_date, transfer_date) VALUES ('purchase', v_o, '2015-03-15', '2015-03-15', '2015-05-01') RETURNING id INTO v_acq;
    r := immo_speculation_check(v_acq, '2025-03-15');
    IF NOT (r ->> 'within_period')::boolean OR r ->> 'free_from' <> '2025-03-16' THEN RAISE EXCEPTION 'Frist am Grenztag: %', r; END IF;
    IF (immo_speculation_check(v_acq, '2025-03-16') ->> 'within_period')::boolean THEN RAISE EXCEPTION 'Frist am Folgetag'; END IF;
    INSERT INTO acquisitions_immo (acquisition_kind_code, owner_id, deed_date, acquisition_date) VALUES ('purchase', v_o, '2016-02-29', '2016-02-29') RETURNING id INTO v_acq;
    IF immo_speculation_check(v_acq, '2026-02-28') ->> 'free_from' <> '2026-03-01' THEN RAISE EXCEPTION 'Schaltjahr: %', immo_speculation_check(v_acq, '2026-02-28'); END IF;
    -- Selbstnutzung ab Besitzübergang: Kauf 01.06.2022, Einzug 01.08.2022, Verkauf 10.03.2024 (nach zwei Jahren): ausschließlich eigene Wohnzwecke zwischen Anschaffung und Verkauf, steuerfrei
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_b, '1', 'Wohnung 1', 'apartment', '2000-01-01') RETURNING id INTO v_u;
    INSERT INTO acquisitions_immo (acquisition_kind_code, owner_id, deed_date, acquisition_date, transfer_date) VALUES ('purchase', v_o, '2022-06-01', '2022-06-01', '2022-08-01') RETURNING id INTO v_acq;
    INSERT INTO acquisition_objects_immo (acquisition_id, unit_id, share_numerator, share_denominator) VALUES (v_acq, v_u, 1, 1);
    INSERT INTO occupancies_immo (unit_id, occupancy_status_code, valid_from) VALUES (v_u, 'owner_use', '2022-08-01');
    r := immo_speculation_check(v_acq, '2024-03-10');
    IF NOT (r ->> 'own_use_exempt')::boolean OR (r ->> 'taxable')::boolean THEN RAISE EXCEPTION 'Selbstnutzung seit Besitzübergang: %', r; END IF;
    -- Auszug im Vorjahr: nicht mehr befreit
    UPDATE occupancies_immo SET valid_to = '2023-06-30' WHERE unit_id = v_u AND occupancy_status_code = 'owner_use';
    r := immo_speculation_check(v_acq, '2024-03-10');
    IF (r ->> 'own_use_exempt')::boolean OR NOT (r ->> 'taxable')::boolean THEN RAISE EXCEPTION 'Auszug 2023: %', r; END IF;
    RAISE NOTICE 'OK 592-vp4-nachrechnung';
END $$;
ROLLBACK;
