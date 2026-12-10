-- 508-p4-api.sql: Paket 4: API-Aktionen der Domänen 50 und 60: Freigabeliste, Rechte (Rolle, Geltungsbereich), durchgehende Abläufe über immo_api. Frei erfundene Daten.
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
CREATE FUNCTION pg_temp.api(p_fn text, p_pl jsonb, p_emp integer DEFAULT 1119) RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE v jsonb;
BEGIN
    v := immo_api(p_fn, p_pl, p_emp);
    IF v IS NULL OR NOT COALESCE((v ->> 'ok')::boolean, true) THEN RAISE EXCEPTION '% lieferte: %', p_fn, left(v::text, 300); END IF;
    RETURN v;
END
$f$;
DO $$
DECLARE
    v jsonb; v_n integer; v_p1 integer; v_p2 integer; v_oa integer; v_ob integer; v_ba integer; v_bb integer; v_ca integer; v_cb integer; v_t1 integer; v_cx integer; v_base integer;
    v_as integer; v_as2 jsonb; v_key integer; v_u integer; v_l integer; v_ap integer; v_wo integer; v_q1 integer; v_q2 integer; v_d jsonb;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    -- 1. Freigabeliste
    SELECT count(*) INTO v_n FROM api_functions_immo a WHERE a.sort BETWEEN 5001 AND 6999 AND a.active;
    IF v_n < 90 THEN RAISE EXCEPTION 'Nur % freigegebene Aktionen', v_n; END IF;
    SELECT count(*) INTO v_n FROM api_functions_immo a WHERE a.sort BETWEEN 5001 AND 6999 AND (to_regprocedure(a.function_name || '(jsonb)') IS NULL
        OR COALESCE(obj_description(to_regprocedure(a.function_name || '(jsonb)'), 'pg_proc'), '') NOT LIKE '%@testdata%');
    IF v_n <> 0 THEN RAISE EXCEPTION '% Aktionen ohne Funktion oder ohne @testdata im Kommentar', v_n; END IF;
    SELECT count(*) INTO v_n FROM pg_proc p WHERE p.proname ~ '^immo_api_(get_immo_|save_immo_|immo_(obligation|asset|features|energy|permit|warranty|insurance|claim|work_order|quote|defect|handover|key|listing|applicant|viewing|climate|recommendations60))'
       AND NOT EXISTS (SELECT 1 FROM api_functions_immo a WHERE a.function_name = p.proname);
    IF v_n <> 0 THEN RAISE EXCEPTION '% Wrapper ohne Eintrag in der Freigabeliste', v_n; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_prospect_convert', '{}'::jsonb, 1119)$q$, 'IMMO_FUNCTION_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_p4_save_row', '{}'::jsonb, 1119)$q$, 'IMMO_FUNCTION_UNKNOWN');
    RAISE NOTICE 'OK 508.1 Freigabeliste: jede Aktion mit Funktion und @testdata, Fachfunktionen nicht direkt aufrufbar';

    -- 2. Rechte
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p1;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p1, 'Eigentümer A (Test P4 API)', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p1, 'P4-API-A', 'Eigentümer A', 'own', DATE '2020-01-01') RETURNING id INTO v_oa;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p2;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p2, 'Eigentümer B (Test P4 API)', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p2, 'P4-API-B', 'Eigentümer B', 'own', DATE '2020-01-01') RETURNING id INTO v_ob;
    PERFORM immo_user_scope_save(1119, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    PERFORM immo_user_scope_save(1120, 'manager', v_oa, NULL, NULL, DATE '2020-01-01', NULL);
    PERFORM immo_user_scope_save(1121, 'readonly', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from) VALUES ('loan_in', 'Darlehen A', v_oa, DATE '2020-01-01') RETURNING id INTO v_ca;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from) VALUES ('loan_in', 'Darlehen B', v_ob, DATE '2020-01-01') RETURNING id INTO v_cb;
    v := pg_temp.api('immo_api_save_immo_loan', jsonb_build_object('contract_id', v_ca, 'loan', jsonb_build_object('loan_type_code', 'annuity_loan', 'nominal_amount', 200000, 'first_instalment_on', '2020-02-01'),
        'terms', jsonb_build_array(jsonb_build_object('rate_nominal', 3.0, 'interest_method_code', (SELECT code FROM interest_methods_immo ORDER BY sort LIMIT 1), 'repayment_type_code', (SELECT code FROM repayment_types_immo ORDER BY sort LIMIT 1),
              'initial_repayment_pct', 2, 'is_variable_rate', false, 'fixed_rate_until', '2030-01-01', 'valid_from', '2020-01-01', 'phase_no', 1)),
        'disbursements', jsonb_build_array(jsonb_build_object('disbursed_on', '2020-01-02', 'amount', 200000))));
    PERFORM pg_temp.api('immo_api_save_immo_loan', jsonb_build_object('contract_id', v_cb, 'loan', jsonb_build_object('loan_type_code', 'annuity_loan', 'nominal_amount', 100000)), 1119);
    v := pg_temp.api('immo_api_get_immo_loans', jsonb_build_object('owner_id', v_oa), 1121);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_save_immo_loan', '{"contract_id":%s,"loan":{"nominal_amount":1}}'::jsonb, 1121)$q$, v_ca), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_immo_loan', '{"loan_id":%s}'::jsonb, 1120)$q$, v_cb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.api('immo_api_get_immo_loan', jsonb_build_object('loan_id', v_ca), 1120);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_applicants_purge', '{}'::jsonb, 1120)$q$), 'IMMO_FORBIDDEN');
    RAISE NOTICE 'OK 508.2 Rechte: Rolle und Geltungsbereich (fremdes Darlehen, schreibend als Leser) abgelehnt';

    INSERT INTO buildings_immo (code, name, building_type_code, year_built, valid_from) VALUES ('P4A1', 'Haus API 1', 'apartment_building', 1990, DATE '2000-01-01') RETURNING id INTO v_ba;
    -- 3. Darlehen: Phase, Ereignis, Plan
    v := pg_temp.api('immo_api_save_immo_loan_term', jsonb_build_object('loan_id', v_ca, 'term', jsonb_build_object('valid_from', '2030-01-01', 'rate_nominal', 3.8, 'interest_method_code', (SELECT code FROM interest_methods_immo ORDER BY sort LIMIT 1),
        'repayment_type_code', (SELECT code FROM repayment_types_immo ORDER BY sort LIMIT 1), 'initial_repayment_pct', 2, 'is_variable_rate', false)));
    IF (SELECT valid_to FROM loan_terms_immo WHERE loan_id = v_ca AND phase_no = 1) <> DATE '2029-12-31' THEN RAISE EXCEPTION 'Phase nicht zum Vortag geschlossen'; END IF;
    IF (SELECT phase_no FROM loan_terms_immo WHERE loan_id = v_ca AND valid_from = '2030-01-01') <> 2 THEN RAISE EXCEPTION 'Phasennummer'; END IF;
    v := pg_temp.api('immo_api_get_immo_loan_schedule', jsonb_build_object('loan_id', v_ca, 'until', '2022-12-31'));
    v := pg_temp.api('immo_api_get_immo_loan_balance', jsonb_build_object('loan_id', v_ca, 'on', '2021-01-01'));
    IF (v -> 'balance' ->> 'balance')::numeric >= 200000 THEN RAISE EXCEPTION 'Restschuld nicht getilgt: %', v; END IF;
    v := pg_temp.api('immo_api_add_immo_loan_event', jsonb_build_object('loan_id', v_ca, 'event_type_code', (SELECT code FROM loan_event_types_immo WHERE code ~ 'special' ORDER BY code LIMIT 1), 'event_date', '2021-06-30', 'amount', 5000));
    IF (v -> 'event' ->> 'amount')::numeric <> 5000 THEN RAISE EXCEPTION 'Ereignis: %', v; END IF;
    v := pg_temp.api('immo_api_save_immo_loan_object_shares', jsonb_build_object('loan_id', v_ca, 'shares', jsonb_build_array(jsonb_build_object('building_id', v_ba, 'share_pct', 60, 'valid_from', '2020-01-01'))));
    IF jsonb_array_length(v -> 'warnings') <> 1 THEN RAISE EXCEPTION 'Summenwarnung fehlt: %', v; END IF;
    v := pg_temp.api('immo_api_get_immo_loan489', jsonb_build_object('loan_id', v_ca, 'mode', 'early'));
    v := pg_temp.api('immo_api_get_immo_loan_interest_year', jsonb_build_object('loan_id', v_ca, 'year', 2021));
    v := pg_temp.api('immo_api_get_immo_finance_dashboard', jsonb_build_object('owner_id', v_oa));
    RAISE NOTICE 'OK 508.3 Darlehen: Phase schließt Vorgängerin, Ereignis, Plan, Restschuld, Summenwarnung, § 489, Zinsen, Übersicht';

    -- 4. Investition: Einordnung bestätigen legt Abschreibungsstrang an
    v := pg_temp.api('immo_api_save_immo_capex', jsonb_build_object('capex', jsonb_build_object('owner_id', v_oa, 'building_id', v_ba, 'title', 'Anbau', 'amount_net', 30000, 'paid_on', '2025-05-01', 'performed_to', '2025-05-01', 'is_extension', true)));
    v_cx := (v -> 'capex' ->> 'id')::integer;
    IF v ->> 'suggested_class_code' <> 'production_cost' THEN RAISE EXCEPTION 'Vorschlag: %', v; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_confirm_immo_capex_class', '{"capex_id":%s,"class_code":"production_cost"}'::jsonb, 1121)$q$, v_cx), 'IMMO_FORBIDDEN');
    v := pg_temp.api('immo_api_confirm_immo_capex_class', jsonb_build_object('capex_id', v_cx, 'class_code', 'production_cost'));
    IF (v ->> 'depreciation_base_id') IS NULL THEN RAISE EXCEPTION 'Strang nicht angelegt: %', v; END IF;
    v := pg_temp.api('immo_api_confirm_immo_capex_class', jsonb_build_object('capex_id', v_cx, 'class_code', 'production_cost'));
    IF (SELECT count(*) FROM depreciation_bases_immo WHERE capital_expenditure_id = v_cx) <> 1 THEN RAISE EXCEPTION 'Strang doppelt'; END IF;
    v := pg_temp.api('immo_api_get_immo_capex', jsonb_build_object('building_id', v_ba));
    IF jsonb_array_length(v -> 'capex') <> 1 THEN RAISE EXCEPTION 'Liste Maßnahmen'; END IF;
    RAISE NOTICE 'OK 508.4 Investition: Einordnung nur mit Recht, Strang einmalig angelegt';

    -- 5. Anlage, Änderung zum Stichtag, Merkmale
    v := pg_temp.api('immo_api_immo_asset_save', jsonb_build_object('asset', jsonb_build_object('building_id', v_ba, 'asset_type_code', 'gas_boiler', 'name', 'Kessel 1', 'year_built', 2005, 'valid_from', '2005-01-01'),
        'energy_sources', jsonb_build_array(jsonb_build_object('energy_source_code', (SELECT code FROM energy_sources_immo ORDER BY sort LIMIT 1), 'is_main', true)), 'propose_obligations', true));
    v_as := (v -> 'asset' ->> 'id')::integer;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_ba, '1', 'WE1', 'apartment', '2000-01-01') RETURNING id INTO v_u;
    v := pg_temp.api('immo_api_immo_asset_change', jsonb_build_object('asset_id', v_as, 'change_on', '2027-01-01', 'kind', 'add_supply', 'units', jsonb_build_array(jsonb_build_object('unit_id', v_u, 'share_pct', 100))));
    v := pg_temp.api('immo_api_immo_asset_change', jsonb_build_object('asset_id', v_as, 'change_on', '2028-01-01', 'kind', 'replace', 'new', jsonb_build_object('name', 'Kessel 2', 'year_built', 2028)));
    IF jsonb_array_length(v -> 'asset_ids') <> 2 THEN RAISE EXCEPTION 'Austausch: %', v; END IF;
    IF (SELECT valid_to FROM assets_immo WHERE id = v_as) <> DATE '2027-12-31' THEN RAISE EXCEPTION 'alte Anlage nicht geschlossen'; END IF;
    IF (SELECT count(*) FROM asset_units_immo WHERE asset_id = (v -> 'asset_ids' ->> 1)::integer AND valid_from = '2028-01-01') <> 1 THEN RAISE EXCEPTION 'Versorgung nicht übernommen'; END IF;
    v := pg_temp.api('immo_api_immo_asset_list', jsonb_build_object('building_id', v_ba, 'as_of', '2028-06-01'));
    IF jsonb_array_length(v -> 'assets') <> 1 THEN RAISE EXCEPTION 'Anlagenliste: %', v; END IF;
    v := pg_temp.api('immo_api_immo_features_save', jsonb_build_object('scope', 'building', 'id', v_ba, 'features', jsonb_build_array(jsonb_build_object('feature_type_code', (SELECT code FROM feature_types_immo WHERE allowed_on_building AND value_kind_code = 'number' ORDER BY sort LIMIT 1), 'value', 3, 'valid_from', '2024-01-01'))));
    IF (v ->> 'saved')::int <> 1 THEN RAISE EXCEPTION 'Merkmal: %', v; END IF;
    v := pg_temp.api('immo_api_immo_features_save', jsonb_build_object('scope', 'building', 'id', v_ba, 'features', jsonb_build_array(jsonb_build_object('feature_type_code', (SELECT code FROM feature_types_immo WHERE allowed_on_building AND value_kind_code = 'number' ORDER BY sort LIMIT 1), 'value', 3, 'valid_from', '2025-01-01'))));
    IF (v ->> 'unchanged')::int <> 1 THEN RAISE EXCEPTION 'unverändertes Merkmal doppelt: %', v; END IF;
    v := pg_temp.api('immo_api_immo_features_get', jsonb_build_object('scope', 'building', 'id', v_ba));
    IF jsonb_array_length(v -> 'features') <> 1 THEN RAISE EXCEPTION 'Merkmale lesen: %', v; END IF;
    RAISE NOTICE 'OK 508.5 Anlage: Änderung zum Stichtag schließt und übernimmt Versorgung, Merkmale ohne Doppelung';

    -- 6. Auftrag, Angebote, Mängel, Schlüssel, Bewerber
    v := pg_temp.api('immo_api_immo_work_order_save', jsonb_build_object('work_order', jsonb_build_object('building_id', v_ba, 'title', 'Dachrinne', 'kind_code', (SELECT code FROM work_order_kinds_immo ORDER BY sort LIMIT 1), 'status_code', (SELECT code FROM work_order_statuses_immo ORDER BY sort LIMIT 1), 'budget_amount', 2000)));
    v_wo := (v -> 'work_order' ->> 'id')::integer;
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_p1;
    v := pg_temp.api('immo_api_immo_defect_save', jsonb_build_object('defect', jsonb_build_object('building_id', v_ba, 'unit_id', v_u, 'category_code', (SELECT code FROM defect_categories_immo ORDER BY sort LIMIT 1), 'title', 'Feuchter Fleck', 'description', 'Wand')));
    v := pg_temp.api('immo_api_immo_defect_board', jsonb_build_object('building_id', v_ba));
    IF jsonb_typeof(v -> 'board') <> 'object' THEN RAISE EXCEPTION 'Tafel: %', v; END IF;
    INSERT INTO locking_systems_immo (building_id, name, valid_from) VALUES (v_ba, 'Anlage 1', DATE '2000-01-01') RETURNING id INTO v_l;
    v := pg_temp.api('immo_api_immo_key_save', jsonb_build_object('key', jsonb_build_object('locking_system_id', v_l, 'building_id', v_ba, 'unit_id', v_u, 'key_type_code', (SELECT code FROM key_types_immo ORDER BY sort LIMIT 1), 'key_no', 'S-1', 'status_code', 'in_stock')));
    v_key := (v -> 'key' ->> 'id')::integer;
    v := pg_temp.api('immo_api_immo_key_issue', jsonb_build_object('key_id', v_key, 'party_id', v_p2, 'on', '2026-01-01'));
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_key_issue', '{"key_id":%s}'::jsonb, 1119)$q$, v_key), 'IMMO_KEY_ISSUED');
    v := pg_temp.api('immo_api_immo_key_return', jsonb_build_object('key_id', v_key, 'on', '2026-06-30'));
    IF (SELECT status_code FROM keys_immo WHERE id = v_key) <> 'in_stock' THEN RAISE EXCEPTION 'Schlüssel nicht zurück'; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_immo_key_return', '{"key_id":%s}'::jsonb, 1119)$q$, v_key), 'IMMO_KEY_NOT_ISSUED');
    RAISE NOTICE 'OK 508.6 Auftrag, Mangel, Schlüssel (Ausgabe doppelt und Rückgabe ohne Ausgabe abgelehnt)';

    -- 7. Inserat und Bewerber, Pflichtenkalender, Empfehlungen
    v := pg_temp.api('immo_api_immo_listing_save', jsonb_build_object('listing', jsonb_build_object('unit_id', v_u, 'title', 'WE 1')));
    v := pg_temp.api('immo_api_immo_listing_publish', jsonb_build_object('listing_id', (v -> 'listing' ->> 'id')::integer));
    IF (v ->> 'published')::boolean AND NOT (v -> 'disclosure' ->> 'complete')::boolean THEN RAISE EXCEPTION 'veröffentlicht ohne Energieangaben: %', v; END IF;
    v := pg_temp.api('immo_api_immo_applicant_save', jsonb_build_object('applicant', jsonb_build_object('unit_id', v_u, 'contact_name', 'Beispiel Interessent')));
    v := pg_temp.api('immo_api_immo_applicant_status', jsonb_build_object('applicant_id', (v -> 'applicant' ->> 'id')::integer, 'status_code', 'declined_by_landlord'));
    v := pg_temp.api('immo_api_immo_obligations_due', jsonb_build_object('building_id', v_ba));
    IF jsonb_typeof(v -> 'obligations' -> 'items') <> 'array' AND jsonb_typeof(v -> 'items') <> 'array' THEN RAISE EXCEPTION 'Pflichtenkalender: %', v; END IF;
    v := pg_temp.api('immo_api_immo_recommendations60', jsonb_build_object('building_id', v_ba));
    IF jsonb_typeof(v -> 'recommendations') <> 'array' THEN RAISE EXCEPTION 'Empfehlungen: %', v; END IF;
    RAISE NOTICE 'OK 508.7 Inserat, Bewerber, Pflichtenkalender, Empfehlungen';
END $$;
ROLLBACK;
