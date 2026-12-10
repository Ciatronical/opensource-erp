-- 502-p4-erwerb-steuer.sql: Paket 4: § 489 BGB, Anschaffungskosten, AfA, anschaffungsnahe Herstellungskosten, Spekulationsfrist,
-- verbilligte Vermietung, Kennzahlen, Grundsteuerraten (Abnahmetests 3, 4, 4b, 5, 6, 6b des Fachbereichs-Entwurfs 50). Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF p_fragment IS NOT NULL AND position(p_fragment IN SQLERRM) = 0 THEN
            RAISE EXCEPTION 'Falsche Ablehnung: % (erwartet: %)', SQLERRM, p_fragment;
        END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
CREATE FUNCTION pg_temp.mk_loan(p_amount numeric, p_rate numeric, p_disb date, p_first date, p_variable boolean DEFAULT false) RETURNS integer LANGUAGE plpgsql AS $f$
DECLARE v_id integer;
BEGIN
    INSERT INTO contracts_immo (contract_type_code, title, valid_from) VALUES ('loan_in', 'Testdarlehen', p_disb) RETURNING id INTO v_id;
    INSERT INTO loans_immo (contract_id, loan_type_code, nominal_amount, first_instalment_on) VALUES (v_id, 'annuity_loan', p_amount, p_first);
    INSERT INTO loan_terms_immo (loan_id, rate_nominal, interest_method_code, repayment_type_code, initial_repayment_pct, is_variable_rate, valid_from)
    VALUES (v_id, p_rate, 'thirty_360', 'annuity', 2.0, p_variable, p_disb);
    INSERT INTO loan_disbursements_immo (loan_id, disbursed_on, amount) VALUES (v_id, p_disb, p_amount);
    RETURN v_id;
END
$f$;
DO $$
DECLARE
    L integer; L2 integer; L3 integer; r jsonb; v numeric;
    v_party integer; v_owner integer; v_acq integer; v_acq2 integer; v_bld integer; v_unit integer; v_base integer; v_base2 integer; v_cx integer; v_c integer; v_as integer;
BEGIN
    -- § 489 BGB (Abnahmetest 3): vollständiger Empfang 15.03.2018, Fall 1 aus 501
    L := pg_temp.mk_loan(300000, 3.6, '2018-03-15', '2018-04-15');
    r := immo_loan_489_date(L, 'early', '2026-01-01');
    IF NOT (r ->> 'applicable')::boolean THEN RAISE EXCEPTION '489 nicht anwendbar: %', r; END IF;
    IF r ->> 'effective_on' <> '2028-03-15' OR r ->> 'latest_notice_on' <> '2027-09-15' OR r ->> 'repay_until' <> '2028-03-29' OR r ->> 'earliest_notice_on' IS NOT NULL THEN RAISE EXCEPTION '489 early: %', r; END IF;
    IF (r ->> 'balance_at_effective')::numeric <> 227907.14 THEN RAISE EXCEPTION '489 Restschuld: %', r; END IF;
    IF r ->> 'savings_year_est' IS NOT NULL OR NOT jsonb_exists(r -> 'missing', 'market_rate') THEN RAISE EXCEPTION '489 ohne Marktzins: %', r; END IF;
    IF NOT (r ->> 'notice_possible_today')::boolean OR (r ->> 'days_until_latest_notice')::integer <> ('2027-09-15'::date - '2026-01-01'::date) THEN RAISE EXCEPTION '489 Frist heute: %', r; END IF;
    IF NOT (r ->> 'vfe_excluded')::boolean THEN RAISE EXCEPTION 'VFE'; END IF;
    r := immo_loan_489_date(L, 'strict', '2026-01-01');
    IF r ->> 'earliest_notice_on' <> '2028-03-15' OR r ->> 'effective_on' <> '2028-09-15' OR r ->> 'latest_notice_on' IS NOT NULL THEN RAISE EXCEPTION '489 strict: %', r; END IF;
    -- Standard aus dem Rechtsparameter (early)
    IF immo_loan_489_date(L, NULL, '2026-01-01') ->> 'mode' <> 'early' THEN RAISE EXCEPTION '489 Standardmodus'; END IF;
    -- Marktzins 2,5 Prozent: Ersparnis 227.907,14 * 1,1 / 100 = 2.506,98
    INSERT INTO market_rates_immo (rate_type_code, rate_date, value) VALUES ('building_loan_10y', '2025-12-01', 2.5);
    r := immo_loan_489_date(L, 'early', '2026-01-01');
    IF (r ->> 'savings_year_est')::numeric <> 2506.98 OR jsonb_array_length(r -> 'missing') <> 0 THEN RAISE EXCEPTION '489 Ersparnis: %', r; END IF;
    -- nach der Frist keine Kündigungsmöglichkeit mehr im Modus early
    r := immo_loan_489_date(L, 'early', '2027-09-16');
    IF (r ->> 'notice_possible_today')::boolean THEN RAISE EXCEPTION '489 nach Frist: %', r; END IF;
    -- Neuvereinbarung am 01.02.2021 (Prolongation)
    UPDATE loan_terms_immo SET valid_to = '2021-01-31' WHERE loan_id = L;
    INSERT INTO loan_terms_immo (loan_id, rate_nominal, repayment_type_code, initial_repayment_pct, is_new_agreement, agreed_on, valid_from) VALUES (L, 2.0, 'annuity', 2.0, true, '2021-02-01', '2021-02-01');
    r := immo_loan_489_date(L, 'early', '2026-01-01');
    IF r ->> 'reference_date' <> '2021-02-01' OR r ->> 'effective_on' <> '2031-02-01' OR r ->> 'reference_source' <> 'new_agreement' THEN RAISE EXCEPTION '489 Neuvereinbarung: %', r; END IF;
    -- Schaltjahr: Bezug 29.02.2020 ergibt 28.02.2030
    L2 := pg_temp.mk_loan(100000, 3.0, '2020-02-29', '2020-03-31');
    r := immo_loan_489_date(L2, 'early', '2026-01-01');
    IF r ->> 'ten_year_end' <> '2030-02-28' THEN RAISE EXCEPTION '489 Schaltjahr: %', r; END IF;
    -- Zinsbindungsende (Nr. 1) und variabler Zins (Abs. 2)
    UPDATE loan_terms_immo SET fixed_rate_until = '2028-02-29' WHERE loan_id = L2;
    r := immo_loan_489_date(L2, 'early', '2026-01-01');
    IF r -> 'fixation_end' ->> 'date' <> '2028-02-29' OR (r -> 'fixation_end' ->> 'notice_months')::integer <> 1 THEN RAISE EXCEPTION '489 Zinsbindungsende: %', r; END IF;
    L3 := pg_temp.mk_loan(100000, 3.0, '2020-02-29', '2020-03-31', true);
    r := immo_loan_489_date(L3, 'early', '2026-01-01');
    IF (r ->> 'applicable')::boolean OR (r -> 'variable_notice' ->> 'months')::integer <> 3 THEN RAISE EXCEPTION '489 variabel: %', r; END IF;
    -- Darlehensgeber hat kein Recht nach § 489
    UPDATE contracts_immo SET contract_type_code = 'loan_out' WHERE id = L2;
    IF (immo_loan_489_date(L2, 'early', '2026-01-01') ->> 'applicable')::boolean THEN RAISE EXCEPTION '489 Darlehensgeber'; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_loan_489_date(-1)$q$, 'IMMO_LOAN_NOT_FOUND');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_loan_489_date(%s, 'quer')$q$, L), 'IMMO_PARAM');
    -- ohne Auszahlung kein Bezugsdatum
    INSERT INTO contracts_immo (contract_type_code, title, valid_from) VALUES ('loan_in', 'leer', '2020-01-01');
    INSERT INTO loans_immo (contract_id, loan_type_code) VALUES (currval('contracts_immo_id_seq')::integer, 'annuity_loan');
    IF (immo_loan_489_date(currval('contracts_immo_id_seq')::integer) ->> 'applicable')::boolean THEN RAISE EXCEPTION '489 ohne Auszahlung'; END IF;

    -- Objektzuordnung der Zinsen
    INSERT INTO parties_immo (id, party_type_code) VALUES (95001, 'natural_person');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (95001, 95001, 'Verwaltung Mustermann', '2000-01-01');
    INSERT INTO buildings_immo (id, code, name, building_type_code, year_built, valid_from) VALUES (95001, 'B95', 'Haus Beispielweg 1', 'apartment_building', 1995, '2000-01-01');
    INSERT INTO units_immo (id, building_id, unit_no, name, unit_type_code, valid_from) VALUES (95011, 95001, '1', 'Wohnung 1', 'apartment', '2000-01-01');
    INSERT INTO loan_object_shares_immo (loan_id, building_id, share_pct, deductible_pct, valid_from) VALUES (L, 95001, 80, 100, '2018-01-01'), (L, 95001, 20, 50, '2018-01-01');
    r := immo_loan_interest_year(L, 2019);
    IF jsonb_array_length(r -> 'by_object') <> 2 THEN RAISE EXCEPTION 'Zinsen je Objekt: %', r; END IF;
    v := (r ->> 'interest_total')::numeric;
    IF abs((r ->> 'deductible_total')::numeric - round(v * 0.8 + v * 0.2 * 0.5, 2)) > 0.02 THEN RAISE EXCEPTION 'abzugsfähig: %', r; END IF;
    IF abs((r ->> 'private_total')::numeric - (v - (r ->> 'deductible_total')::numeric)) > 0.011 THEN RAISE EXCEPTION 'privat: %', r; END IF;
    UPDATE loan_object_shares_immo SET share_pct = 90 WHERE loan_id = L AND share_pct = 80;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(immo_loan_interest_year(L, 2019) -> 'warnings') w WHERE w ->> 'code' = 'LOAN-SHARES-SUM') THEN RAISE EXCEPTION 'LOAN-SHARES-SUM fehlt'; END IF;

    -- Disagio: 2 Prozent bei Zinsbindung von zehn Jahren wird sofort angesetzt, 8 Prozent verteilt
    UPDATE loan_terms_immo SET fixed_rate_until = '2028-03-14' WHERE loan_id = L AND NOT is_new_agreement;
    UPDATE loans_immo SET disbursement_discount_pct = 2 WHERE contract_id = L;
    r := immo_loan_interest_year(L, 2018);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'fees') f WHERE f ->> 'type' = 'disagio' AND f ->> 'mode' = 'immediate' AND (f ->> 'deductible_year')::numeric = 6000) THEN RAISE EXCEPTION 'Disagio sofort: %', r; END IF;
    UPDATE loans_immo SET disbursement_discount_pct = 8 WHERE contract_id = L;
    r := immo_loan_interest_year(L, 2018);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'fees') f WHERE f ->> 'type' = 'disagio' AND f ->> 'mode' = 'distributed' AND (f ->> 'deductible_year')::numeric > 0 AND (f ->> 'deductible_year')::numeric < 24000)
       OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'warnings') w WHERE w ->> 'code' = 'LOAN-DISAGIO-5PCT') THEN RAISE EXCEPTION 'Disagio verteilt: %', r; END IF;

    -- C1 Anschaffungskosten: Kaufpreis 400.000, Gebäude 300.000, GrESt 26.000, Notar und Grundbuch 6.000, Makler 14.280
    INSERT INTO acquisitions_immo (id, acquisition_kind_code, owner_id, deed_date, acquisition_date, transfer_date, purchase_price, price_land, price_building)
    VALUES (95101, 'purchase', 95001, '2016-03-15', '2016-03-15', '2016-05-01', 400000, 100000, 300000);
    INSERT INTO acquisition_objects_immo (acquisition_id, building_id, share_numerator, share_denominator) VALUES (95101, 95001, 1, 1);
    INSERT INTO acquisition_costs_immo (acquisition_id, cost_type_code, amount) VALUES (95101, 'grunderwerbsteuer', 26000), (95101, 'notary', 4000), (95101, 'land_register_fee', 2000), (95101, 'broker', 14280);
    INSERT INTO acquisition_costs_immo (acquisition_id, cost_type_code, amount) VALUES (95101, 'financing_land_charge', 1500);
    r := immo_acquisition_basis(95101);
    IF (r -> 'base' ->> 'building')::numeric <> 334710.00 OR (r -> 'base' ->> 'land')::numeric <> 111570.00 THEN RAISE EXCEPTION 'Anschaffungskosten: %', r -> 'base'; END IF;
    IF (r ->> 'costs_total')::numeric <> 46280 OR (r ->> 'price_total')::numeric <> 400000 THEN RAISE EXCEPTION 'Nebenkosten: %', r; END IF;
    IF jsonb_array_length(r -> 'financing_costs') <> 1 THEN RAISE EXCEPTION 'Finanzierungskosten gehören nicht zu den Anschaffungskosten: %', r; END IF;
    IF jsonb_array_length(r -> 'findings') <> 0 THEN RAISE EXCEPTION 'Befunde: %', r -> 'findings'; END IF;
    -- Teilpreise passen nicht zum Kaufpreis
    UPDATE acquisitions_immo SET price_land = 120000 WHERE id = 95101;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(immo_acquisition_basis(95101) -> 'findings') f WHERE f ->> 'code' = 'ACQ-SPLIT-SUM' AND f ->> 'severity' = 'blocking') THEN RAISE EXCEPTION 'ACQ-SPLIT-SUM fehlt'; END IF;
    UPDATE acquisitions_immo SET price_land = 100000 WHERE id = 95101;
    -- Miteigentum zur Hälfte
    UPDATE acquisitions_immo SET share_numerator = 1, share_denominator = 2 WHERE id = 95101;
    IF (immo_acquisition_basis(95101) -> 'base' ->> 'building')::numeric <> 167355.00 THEN RAISE EXCEPTION 'Miteigentum'; END IF;
    UPDATE acquisitions_immo SET share_denominator = 1 WHERE id = 95101;
    -- fehlende Aufteilung
    INSERT INTO acquisitions_immo (id, acquisition_kind_code, owner_id, acquisition_date, purchase_price) VALUES (95102, 'purchase', 95001, '2024-09-19', 250000);
    r := immo_acquisition_basis(95102);
    IF (r -> 'base' ->> 'building') IS NOT NULL OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'warnings') w WHERE w ->> 'code' = 'ACQ-SPLIT-MISSING') THEN RAISE EXCEPTION 'Aufteilung fehlt: %', r; END IF;
    -- sonstige Gegenleistung (Wohnungsrecht), nicht in den Teilpreisen enthalten: anteilig verteilt
    UPDATE acquisitions_immo SET price_land = 50000, price_building = 200000, other_consideration_value = 50000, extra = '{"other_consideration_included": false}' WHERE id = 95102;
    r := immo_acquisition_basis(95102);
    IF (r -> 'split' ->> 'building')::numeric <> 240000 OR (r -> 'split' ->> 'land')::numeric <> 60000 OR (r ->> 'price_total')::numeric <> 300000 THEN RAISE EXCEPTION 'Gegenleistung: %', r; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_acquisition_basis(-5)$q$, 'IMMO_ACQUISITION_NOT_FOUND');

    -- AfA (Abnahmetest 4): Basis 334.710 (Gebäude), Baujahr 1995 ergibt 2 Prozent (Fertigstellungsjahr, F-34)
    r := immo_depreciation_base_create(jsonb_build_object('acquisition_id', 95101, 'completion_year', 1995));
    IF (r ->> 'count')::integer <> 2 THEN RAISE EXCEPTION 'Basen: %', r; END IF;
    SELECT id INTO v_base FROM depreciation_bases_immo WHERE acquisition_id = 95101 AND asset_type_code = 'building';
    r := immo_depreciation_base_create(jsonb_build_object('acquisition_id', 95101));
    IF NOT (r ->> 'skipped')::boolean THEN RAISE EXCEPTION 'zweiter Aufruf soll nichts anlegen: %', r; END IF;
    r := immo_depreciation_year('acquisition', 95101, 2017);
    -- Anschaffung (Übergang) 01.05.2016: Jahr 2016 hat 8 Monate; volles Jahr 2017
    IF (r ->> 'total')::numeric <> 6694.20 THEN RAISE EXCEPTION 'AfA 2017: %', r; END IF;
    r := immo_depreciation_year('acquisition', 95101, 2016);
    IF (r ->> 'total')::numeric <> round(6694.20 * 8 / 12, 2) THEN RAISE EXCEPTION 'AfA 2016: %', r; END IF;
    -- Grund und Boden wird nicht abgeschrieben (Befund DEPR-BASE-LAND, 0,00)
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'lines') ln WHERE ln ->> 'asset_type_code' = 'land' AND (ln ->> 'amount')::numeric = 0) THEN RAISE EXCEPTION 'Grund und Boden: %', r; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'findings') f WHERE f ->> 'code' = 'DEPR-BASE-LAND') THEN RAISE EXCEPTION 'DEPR-BASE-LAND fehlt'; END IF;
    -- Satz nach Fertigstellungsjahr: 1920 gleich 2,5 Prozent, 1995 gleich 2 Prozent, 2023 gleich 3 Prozent
    UPDATE depreciation_bases_immo SET completion_year = 1920 WHERE id = v_base;
    IF (immo_p4_depr_rate(v_base) ->> 'rate_pct')::numeric <> 2.5 THEN RAISE EXCEPTION 'Satz 1920: %', immo_p4_depr_rate(v_base); END IF;
    UPDATE depreciation_bases_immo SET completion_year = 2023 WHERE id = v_base;
    IF (immo_p4_depr_rate(v_base) ->> 'rate_pct')::numeric <> 3 THEN RAISE EXCEPTION 'Satz 2023: %', immo_p4_depr_rate(v_base); END IF;
    UPDATE depreciation_bases_immo SET completion_year = 1995 WHERE id = v_base;
    -- Anschaffung 15.03.: zehn Monate; 01.07.: sechs Monate
    UPDATE depreciation_bases_immo SET start_date = '2016-03-15' WHERE id = v_base;
    IF (immo_p4_depr_line(v_base, 2016) ->> 'amount')::numeric <> 5578.50 THEN RAISE EXCEPTION 'AfA 15.03.: %', immo_p4_depr_line(v_base, 2016); END IF;
    UPDATE depreciation_bases_immo SET start_date = '2016-07-01' WHERE id = v_base;
    IF (immo_p4_depr_line(v_base, 2016) ->> 'amount')::numeric <> 3347.10 THEN RAISE EXCEPTION 'AfA 01.07.: %', immo_p4_depr_line(v_base, 2016); END IF;
    -- degressiv 5 Prozent: Jahr 1 gleich 16.735,50, Jahr 2 gleich 15.898,73 (5 Prozent von 317.974,50)
    UPDATE depreciation_bases_immo SET start_date = '2024-01-01', method_code = 'degressive_7_5a', rate_pct = NULL WHERE id = v_base;
    IF (immo_p4_depr_line(v_base, 2024) ->> 'amount')::numeric <> 16735.50 THEN RAISE EXCEPTION 'degressiv Jahr 1: %', immo_p4_depr_line(v_base, 2024); END IF;
    r := immo_p4_depr_line(v_base, 2025);
    IF (r ->> 'amount')::numeric <> 15898.73 OR (r ->> 'residual_end')::numeric <> round(334710 - 16735.50 - 15898.725, 2) THEN RAISE EXCEPTION 'degressiv Jahr 2: %', r; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'findings') f WHERE f ->> 'code' = 'DEPR-DEGRESSIVE-CONDITIONS') THEN RAISE EXCEPTION 'DEPR-DEGRESSIVE fehlt'; END IF;
    UPDATE depreciation_bases_immo SET method_code = 'linear_7_4', start_date = '2016-05-01' WHERE id = v_base;
    -- Satz weicht ab: Befund
    UPDATE depreciation_bases_immo SET rate_pct = 4 WHERE id = v_base;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(immo_p4_depr_line(v_base, 2020) -> 'findings') f WHERE f ->> 'code' = 'DEPR-RATE-DEVIATION') THEN RAISE EXCEPTION 'DEPR-RATE-DEVIATION fehlt'; END IF;
    UPDATE depreciation_bases_immo SET rate_pct = NULL WHERE id = v_base;
    -- Jahr festschreiben, danach unveränderlich; Folgejahre rechnen weiter
    r := immo_depreciation_lock_year(v_base, 2020);
    IF (r ->> 'amount')::numeric <> 6694.20 THEN RAISE EXCEPTION 'lock: %', r; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_depreciation_lock_year(%s, 2020)$q$, v_base), 'IMMO_YEAR_LOCKED');
    IF NOT (immo_p4_depr_line(v_base, 2020) ->> 'locked')::boolean THEN RAISE EXCEPTION 'locked'; END IF;
    -- Nutzungsdauer, Sofortabschreibung, Pool, Sonder-AfA
    INSERT INTO depreciation_bases_immo (owner_id, building_id, label, asset_type_code, method_code, base_amount, useful_life_years, start_date, valid_from) VALUES (95001, 95001, 'Einbauküche', 'movable', 'movable_linear', 6000, 10, '2022-07-01', '2022-07-01') RETURNING id INTO v_base2;
    IF (immo_p4_depr_line(v_base2, 2022) ->> 'amount')::numeric <> 300 OR (immo_p4_depr_line(v_base2, 2023) ->> 'amount')::numeric <> 600 THEN RAISE EXCEPTION 'Nutzungsdauer: %', immo_p4_depr_line(v_base2, 2023); END IF;
    IF (immo_p4_depr_line(v_base2, 2032) ->> 'amount')::numeric <> 300 OR (immo_p4_depr_line(v_base2, 2033) ->> 'amount')::numeric <> 0 THEN RAISE EXCEPTION 'Nutzungsdauer Ende: %', immo_p4_depr_line(v_base2, 2032); END IF;
    UPDATE depreciation_bases_immo SET method_code = 'gwg_immediate', asset_type_code = 'low_value_asset' WHERE id = v_base2;
    IF (immo_p4_depr_line(v_base2, 2022) ->> 'amount')::numeric <> 6000 OR (immo_p4_depr_line(v_base2, 2023) ->> 'amount')::numeric <> 0 THEN RAISE EXCEPTION 'GWG'; END IF;
    UPDATE depreciation_bases_immo SET method_code = 'pool_2a', asset_type_code = 'pooled_asset' WHERE id = v_base2;
    IF (immo_p4_depr_line(v_base2, 2024) ->> 'amount')::numeric <> 1200 OR (immo_p4_depr_line(v_base2, 2027) ->> 'amount')::numeric <> 0 THEN RAISE EXCEPTION 'Pool'; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_depreciation_year('xyz', 1, 2020)$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_p4_depr_line(-1, 2020)$q$, 'IMMO_BASE_NOT_FOUND');

    -- C8 anschaffungsnahe Herstellungskosten: Gebäude-AK 334.710, Grenze 50.206,50, Warnschwelle 40.165,20
    r := immo_ank_15pct(95101, '2017-01-01');
    IF (r ->> 'threshold_amount')::numeric <> 50206.50 OR (r ->> 'warn_amount')::numeric <> 40165.20 OR r ->> 'window_from' <> '2016-05-01' OR r ->> 'window_to' <> '2019-05-01' THEN RAISE EXCEPTION 'ANK Grenzen: %', r; END IF;
    IF r ->> 'status' <> 'ok' THEN RAISE EXCEPTION 'ANK leer: %', r; END IF;
    INSERT INTO capital_expenditures_immo (id, acquisition_id, building_id, title, class_code, amount_net, paid_on) VALUES (95201, 95101, 95001, 'Bad und Heizung', 'immediate_deduction', 30000, '2016-09-01');
    IF immo_ank_15pct(95101, '2017-01-01') ->> 'status' <> 'ok' THEN RAISE EXCEPTION 'ANK 30000'; END IF;
    UPDATE capital_expenditures_immo SET amount_net = 40165.20 WHERE id = 95201;
    r := immo_ank_15pct(95101, '2017-01-01');
    IF r ->> 'status' <> 'near' OR (r ->> 'ratio_pct')::numeric <> 12.00 THEN RAISE EXCEPTION 'ANK 12 Prozent: %', r; END IF;
    UPDATE capital_expenditures_immo SET amount_net = 45000 WHERE id = 95201;
    r := immo_ank_15pct(95101, '2017-01-01');
    IF r ->> 'status' <> 'near' OR (r ->> 'ratio_pct')::numeric <> 13.44 THEN RAISE EXCEPTION 'ANK 13,44: %', r; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'findings') f WHERE f ->> 'code' = 'ACQ-ANK-15PCT-NEAR') THEN RAISE EXCEPTION 'NEAR-Befund fehlt'; END IF;
    UPDATE capital_expenditures_immo SET amount_net = 50206.50 WHERE id = 95201;
    IF immo_ank_15pct(95101, '2017-01-01') ->> 'status' <> 'near' THEN RAISE EXCEPTION 'ANK genau an der Grenze ist noch nicht überschritten'; END IF;
    UPDATE capital_expenditures_immo SET amount_net = 55000 WHERE id = 95201;
    r := immo_ank_15pct(95101, '2017-01-01');
    IF r ->> 'status' <> 'exceeded' OR r ->> 'suggested_class_code' <> 'ank_production_cost' OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'findings') f WHERE f ->> 'code' = 'ACQ-ANK-15PCT-EXCEEDED' AND f ->> 'severity' = 'blocking') THEN RAISE EXCEPTION 'ANK exceeded: %', r; END IF;
    -- als anschaffungsnahe Herstellungskosten eingeordnet: kein sperrender Befund mehr
    UPDATE capital_expenditures_immo SET class_code = 'ank_production_cost' WHERE id = 95201;
    r := immo_ank_15pct(95101, '2017-01-01');
    IF r ->> 'status' <> 'exceeded' OR jsonb_array_length(r -> 'findings') <> 0 THEN RAISE EXCEPTION 'ANK eingeordnet: %', r; END IF;
    -- Maßnahme außerhalb der Dreijahresfrist und laufende Instandhaltung zählen nicht
    UPDATE capital_expenditures_immo SET paid_on = '2019-06-01' WHERE id = 95201;
    IF (immo_ank_15pct(95101, '2020-01-01') ->> 'counted')::numeric <> 0 THEN RAISE EXCEPTION 'ANK außerhalb'; END IF;
    UPDATE capital_expenditures_immo SET paid_on = '2016-09-01', is_recurring_maintenance = true WHERE id = 95201;
    IF (immo_ank_15pct(95101, '2017-01-01') ->> 'counted')::numeric <> 0 THEN RAISE EXCEPTION 'ANK Instandhaltung'; END IF;
    -- geplante Maßnahme getrennt
    UPDATE capital_expenditures_immo SET is_recurring_maintenance = false, is_planned = true, paid_on = '2018-01-01', class_code = 'immediate_deduction' WHERE id = 95201;
    r := immo_ank_15pct(95101, '2017-01-01');
    IF (r ->> 'counted')::numeric <> 0 OR (r ->> 'counted_planned')::numeric <> 55000 THEN RAISE EXCEPTION 'ANK geplant: %', r; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_ank_15pct(-3)$q$, 'IMMO_ACQUISITION_NOT_FOUND');

    -- C9 Spekulationsfrist: Beurkundung 15.03.2016 ergibt frei ab 16.03.2026; 19.09.2024 ergibt 20.09.2034; 29.03.2016 ergibt 30.03.2026
    r := immo_speculation_check(95101, '2026-03-15');
    IF r ->> 'free_from' <> '2026-03-16' OR NOT (r ->> 'within_period')::boolean OR (r ->> 'days_remaining')::integer <> 1 OR NOT (r ->> 'taxable')::boolean THEN RAISE EXCEPTION 'Spekulation 2016: %', r; END IF;
    r := immo_speculation_check(95101, '2026-03-16');
    IF (r ->> 'within_period')::boolean THEN RAISE EXCEPTION 'Spekulation frei: %', r; END IF;
    IF immo_speculation_check(95102, '2030-01-01') ->> 'free_from' <> '2034-09-20' THEN RAISE EXCEPTION 'Spekulation 2024'; END IF;
    INSERT INTO acquisitions_immo (id, acquisition_kind_code, owner_id, deed_date, acquisition_date, transfer_date) VALUES (95103, 'purchase', 95001, '2016-03-29', '2016-03-29', '2017-01-01');
    IF immo_speculation_check(95103) ->> 'free_from' <> '2026-03-30' THEN RAISE EXCEPTION 'Spekulation 29.03.'; END IF;
    -- Anker ist der Tag des Kaufvertrags, nicht der Übergang oder die Umschreibung
    UPDATE acquisitions_immo SET ownership_registered_on = '2016-12-01' WHERE id = 95103;
    IF immo_speculation_check(95103) ->> 'free_from' <> '2026-03-30' THEN RAISE EXCEPTION 'Anker Umschreibung'; END IF;
    -- unentgeltlicher Erwerb: Anker des Rechtsvorgängers
    INSERT INTO acquisitions_immo (id, acquisition_kind_code, owner_id, acquisition_date, predecessor_acquisition_id) VALUES (95104, 'gift', 95001, '2022-01-01', 95103);
    r := immo_speculation_check(95104);
    IF r ->> 'free_from' <> '2026-03-30' OR (r ->> 'anchor_acquisition_id')::integer <> 95103 THEN RAISE EXCEPTION 'Rechtsnachfolge: %', r; END IF;
    -- ohne Datum
    INSERT INTO acquisitions_immo (id, acquisition_kind_code, owner_id) VALUES (95105, 'purchase', 95001);
    IF (immo_speculation_check(95105) -> 'warnings' -> 0 ->> 'code') <> 'NO_ANCHOR' THEN RAISE EXCEPTION 'NO_ANCHOR'; END IF;
    -- Gewinn: Verkauf für 500.000, Veräußerungskosten 10.000, AK 400.000 + 46.280, bisher abgesetzte AfA 6.694,20
    INSERT INTO acquisition_costs_immo (acquisition_id, cost_type_code, amount) VALUES (95101, 'disposal_broker', 10000);
    r := immo_speculation_check(95101, '2025-06-01', 500000);
    IF (r ->> 'gain_estimate')::numeric <> round(500000 - 10000 - (400000 + 46280 - (r ->> 'depreciation_deducted')::numeric), 2) THEN RAISE EXCEPTION 'Gewinn: %', r; END IF;
    IF (r ->> 'threshold_eur')::numeric <> 1000 THEN RAISE EXCEPTION 'Freigrenze aus Rechtsparameter: %', r; END IF;
    -- Selbstnutzung der Einheit in Verkaufsjahr und zwei Vorjahren
    INSERT INTO occupancies_immo (unit_id, occupancy_status_code, valid_from) VALUES (95011, 'owner_use', '2020-01-01');
    r := immo_speculation_check(95101, '2025-06-01');
    IF NOT (r ->> 'own_use_exempt')::boolean OR (r ->> 'taxable')::boolean THEN RAISE EXCEPTION 'Selbstnutzung: %', r; END IF;

    -- C10 verbilligte Vermietung: ortsüblich 8,00 je m2 bei 50 m2; Miete 4,00 ergibt 50 Prozent (forecast); 3,90 ergibt 48,75 (split); 5,30 ergibt 66,25 (full); 5,28 ergibt 66,00 (full)
    INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, valid_from) VALUES ('living_area', 95011, 50, '2000-01-01');
    INSERT INTO comparative_rents_immo (region_code, source_kind_code, unit_id, rent_per_m2_mid, valid_from)
    SELECT 'DE', code, 95011, 8.00, '2020-01-01' FROM comparative_rent_sources_immo ORDER BY sort LIMIT 1;
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, valid_from) VALUES (95301, 'lease_residential', 95001, '2021-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (95301, 95011, 'main', '2021-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (95301, 'net_cold_rent', 200, '2021-01-01');   -- 4,00 je m2
    r := immo_own_use_rent_check(95301, '2025-01-01');
    IF (r ->> 'ratio_pct')::numeric <> 50.00 OR r ->> 'class' <> 'forecast' THEN RAISE EXCEPTION 'Miete 4,00: %', r; END IF;
    UPDATE contract_items_immo SET amount = 195 WHERE contract_id = 95301;
    r := immo_own_use_rent_check(95301, '2025-01-01');
    IF (r ->> 'ratio_pct')::numeric <> 48.75 OR r ->> 'class' <> 'split' OR (r ->> 'deductible_share_pct')::numeric <> 48.75 THEN RAISE EXCEPTION 'Miete 3,90: %', r; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'findings') f WHERE f ->> 'code' = 'TAX-RENT-BELOW-50') THEN RAISE EXCEPTION 'TAX-RENT-BELOW-50 fehlt'; END IF;
    UPDATE contract_items_immo SET amount = 265 WHERE contract_id = 95301;
    r := immo_own_use_rent_check(95301, '2025-01-01');
    IF (r ->> 'ratio_pct')::numeric <> 66.25 OR r ->> 'class' <> 'full' OR jsonb_array_length(r -> 'findings') <> 0 THEN RAISE EXCEPTION 'Miete 5,30: %', r; END IF;
    UPDATE contract_items_immo SET amount = 264 WHERE contract_id = 95301;
    IF immo_own_use_rent_check(95301, '2025-01-01') ->> 'class' <> 'full' THEN RAISE EXCEPTION 'Miete 5,28'; END IF;
    UPDATE contract_items_immo SET amount = 263 WHERE contract_id = 95301;
    IF immo_own_use_rent_check(95301, '2025-01-01') ->> 'class' <> 'forecast' THEN RAISE EXCEPTION 'Miete 5,26'; END IF;
    -- Nebenkosten-Vorauszahlung zählt zur Miete
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (95301, 'prepayment_operating', 20, '2021-01-01');
    IF (immo_own_use_rent_check(95301, '2025-01-01') ->> 'rent_total')::numeric <> 283 THEN RAISE EXCEPTION 'Vorauszahlung: %', immo_own_use_rent_check(95301, '2025-01-01'); END IF;
    -- ohne Vergleichsmiete: keine Klasse, missing
    DELETE FROM comparative_rents_immo WHERE unit_id = 95011;
    r := immo_own_use_rent_check(95301, '2025-01-01');
    IF r ->> 'class' IS NOT NULL OR NOT jsonb_exists(r -> 'missing', 'local_comparative_rent') THEN RAISE EXCEPTION 'ohne Vergleichsmiete: %', r; END IF;

    -- C11 Kennzahlen (Abnahmetest 5)
    r := immo_kpis('acquisition', 95101, 2026, jsonb_build_object('rent_net_cold_year', 24000, 'purchase_price', 400000, 'closing_costs', 46280, 'non_allocable_costs', 3600, 'interest_year', 10700,
            'principal_year', 6100, 'loan_balance', 300000, 'market_value', 420000, 'loan_for_purchase', 300000, 'loan_rate_pct', 4.6));
    IF (r -> 'kpis' ->> 'gross_yield_pct')::numeric <> 6.00 OR (r -> 'kpis' ->> 'price_factor')::numeric <> 16.67 OR (r -> 'kpis' ->> 'noi')::numeric <> 20400 THEN RAISE EXCEPTION 'KPI 1: %', r; END IF;
    IF (r -> 'kpis' ->> 'net_yield_pct')::numeric <> 4.57 OR (r -> 'inputs' ->> 'equity')::numeric <> 146280 OR (r -> 'kpis' ->> 'equity_return_pre_tax_pct')::numeric <> 6.63 THEN RAISE EXCEPTION 'KPI 2: %', r; END IF;
    IF (r -> 'kpis' ->> 'ltv_pct')::numeric <> 71.43 OR (r -> 'kpis' ->> 'dscr')::numeric <> 1.21 THEN RAISE EXCEPTION 'KPI 3: %', r; END IF;
    IF NOT (r -> 'flags' ->> 'neg_leverage')::boolean THEN RAISE EXCEPTION 'neg_leverage bei 4,6 Prozent: %', r -> 'flags'; END IF;
    r := immo_kpis('acquisition', 95101, 2026, jsonb_build_object('rent_net_cold_year', 24000, 'purchase_price', 400000, 'closing_costs', 46280, 'non_allocable_costs', 3600, 'interest_year', 10700, 'principal_year', 6100, 'loan_rate_pct', 3.6));
    IF (r -> 'flags' ->> 'neg_leverage')::boolean THEN RAISE EXCEPTION 'neg_leverage bei 3,6 Prozent'; END IF;
    IF (r -> 'flags' ->> 'dscr_low')::boolean THEN RAISE EXCEPTION 'dscr_low'; END IF;
    -- fehlende Eingaben ergeben null und missing, nichts wird erfunden
    r := immo_kpis('building', 95001, 2026, '{}'::jsonb);
    IF r -> 'kpis' ->> 'gross_yield_pct' IS NOT NULL OR NOT jsonb_exists(r -> 'missing', 'rent_net_cold_year') OR NOT jsonb_exists(r -> 'missing', 'purchase_price') THEN RAISE EXCEPTION 'KPI ohne Eingaben: %', r; END IF;
    -- Preis und Nebenkosten aus dem Erwerb
    r := immo_kpis('acquisition', 95101, 2026, jsonb_build_object('rent_net_cold_year', 24000, 'non_allocable_costs', 3600));
    IF (r -> 'inputs' ->> 'purchase_price')::numeric <> 400000 OR (r -> 'inputs' ->> 'closing_costs')::numeric <> 46280 THEN RAISE EXCEPTION 'KPI aus Erwerb: %', r; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_kpis('building', 1, 2026, '{"rent_net_cold_year": "viel"}'::jsonb)$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_kpis('xyz', 1, 2026)$q$, 'IMMO_PARAM');

    -- C12 Grundsteuerraten: 1.898,28 ergibt vier Raten 474,57; 379,20 ergibt 94,80
    INSERT INTO plots_immo (id, code, name, valid_from) VALUES (95501, 'P95', 'Beispielweg 1', '2000-01-01');
    INSERT INTO property_tax_assessments_immo (id, plot_id, annual_amount, valid_from, valid_to) VALUES (95601, 95501, 1898.28, '2025-01-01', '2025-12-31');
    r := immo_property_tax_generate_installments(95601);
    IF (r ->> 'created')::integer <> 4 OR (r -> 'years' -> 0 -> 'installments' -> 0 ->> 'amount')::numeric <> 474.57 OR (r -> 'years' -> 0 -> 'installments' -> 3 ->> 'due_on') <> '2025-11-15' THEN RAISE EXCEPTION 'Grundsteuer: %', r; END IF;
    SELECT SUM(amount) INTO v FROM property_tax_installments_immo WHERE assessment_id = 95601;
    IF v <> 1898.28 THEN RAISE EXCEPTION 'Summe Raten %', v; END IF;
    UPDATE property_tax_installments_immo SET paid_on = '2025-02-14', paid_amount = 474.57 WHERE assessment_id = 95601 AND due_on = '2025-02-15';
    r := immo_property_tax_generate_installments(95601);
    IF (r ->> 'created')::integer <> 0 OR (r ->> 'kept')::integer <> 4 THEN RAISE EXCEPTION 'Grundsteuer idempotent: %', r; END IF;
    INSERT INTO property_tax_assessments_immo (id, plot_id, tax_kind_code, annual_amount, valid_from, valid_to) VALUES (95602, 95501, 'grundsteuer_a', 379.20, '2025-01-01', '2025-12-31');
    r := immo_property_tax_generate_installments(95602);
    IF (r -> 'years' -> 0 -> 'installments' -> 0 ->> 'amount')::numeric <> 94.80 THEN RAISE EXCEPTION 'Grundsteuer 379,20: %', r; END IF;
    -- Rest in der letzten Rate
    INSERT INTO property_tax_assessments_immo (id, plot_id, annual_amount, valid_from, valid_to) VALUES (95603, 95501, 100.01, '2026-01-01', '2026-12-31');
    r := immo_property_tax_generate_installments(95603);
    IF (r -> 'years' -> 0 -> 'installments' -> 3 ->> 'amount')::numeric <> 25.01 THEN RAISE EXCEPTION 'Grundsteuer Rest: %', r; END IF;
    -- berechnet aus Wert, Messzahl, Hebesatz; jährliche Zahlung
    INSERT INTO property_tax_assessments_immo (id, plot_id, tax_value, measure_rate_permille, hebesatz_pct, pays_yearly, valid_from, valid_to) VALUES (95604, 95501, 100000, 0.31, 500, true, '2027-01-01', '2027-12-31');
    r := immo_property_tax_generate_installments(95604);
    IF (r -> 'years' -> 0 ->> 'annual_amount')::numeric <> 155 OR (r -> 'years' -> 0 -> 'installments' -> 0 ->> 'due_on') <> '2027-07-01' THEN RAISE EXCEPTION 'Grundsteuer berechnet: %', r; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_property_tax_generate_installments(-1)$q$, 'IMMO_ASSESSMENT_NOT_FOUND');
    RAISE NOTICE 'OK 502-p4-erwerb-steuer';
END
$$;
ROLLBACK;
