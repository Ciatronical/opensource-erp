-- 392-vp2-api-eingabefehler.sql: Gegenprüfung Paket 2, jede API-Aktion der Verträge mit kaputten Nutzlasten und kaputten Einzelfeldern:
-- erlaubt sind nur IMMO_-Fehler, nie ein PostgreSQL-Rohfehler. Die Aufrufe laufen gegen echte Datensätze (Vertrag, Erhöhung, Kündigung, Kaution, Klausel).
\set VERBOSITY terse
BEGIN;
DO $$
DECLARE
    v_po integer; v_o integer; v_b integer; v_u integer; v_c integer; v_ri integer; v_t integer; v_d integer; v_k integer; v_m integer; v_p integer;
    r record; pl jsonb; k text; bad jsonb; v_msg text; v_n integer := 0; v_bad text := ''; v_seen text[] := '{}'; v_emp integer; v_base jsonb;
    v_keys text[] := ARRAY['contract_id','rent_increase_id','deposit_id','termination_id','id','clause_id','modernization_id','unit_id','party_id','as_of','receipt_on','effective_from','requested_end','side_code','termination_kind_code','amount','status_code','items','deposit','contract','comparables','received','limit','increase_kind_code','requested_amount','value','ref_month','save','transaction_kind_code','reverses_id','lease_index_clause_id','modernization_allocation_id','settlement_id','costs','total_cost','options'];
    v_bads jsonb[] := ARRAY['null','"abc"','-5','1.5','99999999999999','true','[1,"a",null]','{"a":1}','"2026-02-30"','""','"9999-12-31"']::jsonb[];
    v_plain jsonb[] := ARRAY['{}','null','[]','"x"','5','true']::jsonb[];
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_po;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_po, 'Eigentümer Fuzz', DATE '2000-01-01') RETURNING id INTO v_o;
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('VP2-F', 'Haus F', 'apartment_building', DATE '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_b, 'F1', 'apartment', DATE '2000-01-01') RETURNING id INTO v_u;
    INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (v_u, 'living_area', 60, DATE '2000-01-01');
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from) VALUES ('lease_residential', v_o, 'active', DATE '2020-01-01') RETURNING id INTO v_c;
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (v_c, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c, v_u, 'main', DATE '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_p, 'tenant', true, DATE '2020-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, position_no, amount, interval_code, change_reason_code, valid_from, counts_as_net_cold_rent)
        VALUES (v_c, 'net_cold_rent', 1, 400, 'monthly', 'contract', DATE '2020-01-01', true);
    INSERT INTO deposits_immo (contract_id, deposit_kind_code, amount_agreed, valid_from) VALUES (v_c, 'cash', 1200, DATE '2020-01-01') RETURNING id INTO v_d;
    INSERT INTO terminations_immo (contract_id, side_code, termination_kind_code) VALUES (v_c, 'lessee', 'ordinary') RETURNING id INTO v_t;
    INSERT INTO lease_index_clauses_immo (contract_id, item_type_code, position_no, series_code, base_month, base_value, valid_from)
        VALUES (v_c, 'net_cold_rent', 1, 'vpi_de_2020', DATE '2020-01-01', 100, DATE '2020-01-01') RETURNING id INTO v_k;
    INSERT INTO modernizations_immo (code, title, building_id, modernization_type_code, procedure_code, allocation_metric_code, total_cost, valid_from)
        VALUES ('VP2-FZ', 'Fuzz', v_b, 'energy_envelope', 'normal', 'living_area', 10000, DATE '2020-01-01') RETURNING id INTO v_m;
    v_ri := (immo_rent_increase_create(jsonb_build_object('contract_id', v_c, 'planned_receipt_on', '2026-12-08', 'requested_amount', 440, 'justification_means_code', 'rent_index_simple', 'justification_ref', 'x')) ->> 'rent_increase_id')::integer;
    v_base := jsonb_build_object('contract_id', v_c, 'rent_increase_id', v_ri, 'deposit_id', v_d, 'termination_id', v_t, 'clause_id', v_k, 'modernization_id', v_m, 'unit_id', v_u,
                                 'party_id', v_p, 'as_of', '2026-12-08', 'receipt_on', '2026-12-08', 'side_code', 'lessor', 'transaction_kind_code', 'payment_in', 'amount', 100);

    FOREACH v_emp IN ARRAY ARRAY[1119, 4242] LOOP
        IF v_emp = 1119 AND NOT EXISTS (SELECT 1 FROM user_scopes_immo) THEN PERFORM immo_user_scope_save(1119, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL); END IF;
        FOR r IN SELECT function_name FROM api_functions_immo WHERE function_name = ANY (ARRAY['immo_api_get_lease','immo_api_save_lease','immo_api_check_contract','immo_api_get_rent_at','immo_api_get_rent_history','immo_api_get_rent_increase_options','immo_api_create_rent_increase','immo_api_check_rent_increase','immo_api_send_rent_increase','immo_api_record_consent','immo_api_apply_rent_increase','immo_api_withdraw_rent_increase','immo_api_get_index_rent','immo_api_save_index_value','immo_api_calc_modernization','immo_api_save_modernization','immo_api_get_comparative_rent','immo_api_suggest_comparables','immo_api_get_notice_date','immo_api_save_termination','immo_api_apply_termination','immo_api_get_deposit_status','immo_api_book_deposit_transaction','immo_api_get_lease_reminders','immo_api_get_rent_potential']) AND active ORDER BY 1 LOOP
            -- ganze Nutzlast kaputt, dann je ein Feld kaputt (ohne Wirkung auf die Daten: jede Probe läuft in einem eigenen Teilvorgang und wird zurückgenommen)
            FOREACH pl IN ARRAY v_plain LOOP
                v_n := v_n + 1;
                BEGIN
                    BEGIN PERFORM immo_api(r.function_name, pl, v_emp); EXCEPTION WHEN OTHERS THEN v_msg := SQLERRM;
                        IF v_msg NOT LIKE 'IMMO\_%' AND NOT (r.function_name || SQLSTATE = ANY (v_seen)) THEN v_seen := v_seen || (r.function_name || SQLSTATE);
                            v_bad := v_bad || format(E'\n%s %s -> [%s] %s', r.function_name, pl, SQLSTATE, left(v_msg, 110)); END IF; END;
                END;
            END LOOP;
            IF v_emp = 1119 THEN
            FOREACH k IN ARRAY v_keys LOOP
                FOREACH bad IN ARRAY v_bads LOOP
                    pl := v_base || jsonb_build_object(k, bad);
                    v_n := v_n + 1;
                    BEGIN
                        BEGIN PERFORM immo_api(r.function_name, pl, v_emp); EXCEPTION WHEN OTHERS THEN v_msg := SQLERRM;
                            IF v_msg NOT LIKE 'IMMO\_%' AND NOT (r.function_name || SQLSTATE = ANY (v_seen)) THEN v_seen := v_seen || (r.function_name || SQLSTATE);
                                v_bad := v_bad || format(E'\n%s {%s: %s} (Mitarbeiter %s) -> [%s] %s', r.function_name, k, bad, v_emp, SQLSTATE, left(v_msg, 110)); END IF; END;
                    END;
                END LOOP;
            END LOOP;
            END IF;
        END LOOP;
    END LOOP;
    IF v_bad <> '' THEN RAISE EXCEPTION 'Rohfehler statt IMMO_-Fehler: %', v_bad; END IF;
    IF v_n < 1500 THEN RAISE EXCEPTION 'Fuzz: nur % Aufrufe', v_n; END IF;
    RAISE NOTICE 'OK 392-vp2-api-eingabefehler (% Aufrufe)', v_n;
END $$;
ROLLBACK;
