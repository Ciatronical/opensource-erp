-- 593-vp4-api-fuzz-tief.sql: Gegenprüfung Paket 4, zweiter Fuzz: Grundlage ist eine Nutzlast mit gültigen Ids (Darlehen, Erwerb, Kandidat, Abschreibung ...), darin wird je Feld
-- ein Wert durch einen falschen Typ ersetzt. So erreicht der Aufruf die Fachfunktion statt früh zu scheitern. Erlaubt sind nur IMMO_-Fehler, nie ein PostgreSQL-Rohfehler.
\set VERBOSITY terse
BEGIN;
DO $$
DECLARE
    v_pa integer; v_pb integer; v_oa integer; v_ob integer; v_ba integer; v_bb integer; v_ub integer; v_cb integer; v_acb integer; v_prb integer; v_asb integer; v_basb integer; v_cxb integer;
    r record; v_out text := ''; v_seen text := ''; v_res jsonb; pl jsonb; v_n integer := 0; v_cnt integer := 0; k text; v jsonb; v_msg text;
    v_keys text[] := ARRAY['acquisition','applicant','assessment','asset','base','capex','certificate','channels','claim','costs','coverages','defect','disbursements','encumbrance','energy_sources','entry','features','inputs','items','key','keys','listing','loan','new','objects','obligation','offers','options','params','parcels','periods','permit','premium','prospect','prospect_ids','quote','readings','rent','rows','scenarios','shares','sheet','term','terms','unit_ids','units','valuation','viewing','weights','work_order','amount','year','on'];
    v_vals jsonb[] := ARRAY['"abc"','[1]','99999999999999']::jsonb[];
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_pa;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_pa, 'FREMD-A', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_pa, 'SCA', 'Eigentümer A', 'own', DATE '2020-01-01') RETURNING id INTO v_oa;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_pb;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_pb, 'FREMD-B', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_pb, 'SCB', 'FREMD-B Eigentümer', 'own', DATE '2020-01-01') RETURNING id INTO v_ob;
    PERFORM immo_user_scope_save(1119, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
        INSERT INTO buildings_immo (code, name, building_type_code, year_built, valid_from) VALUES ('SCB1', 'FREMD-B Haus', 'apartment_building', 1990, DATE '2000-01-01') RETURNING id INTO v_bb;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bb, '1', 'FREMD-B Wohnung', 'apartment', '2000-01-01') RETURNING id INTO v_ub;
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from) VALUES ('loan_in', 'FREMD-B Darlehen', v_ob, DATE '2020-01-01') RETURNING id INTO v_cb;
    INSERT INTO loans_immo (contract_id, loan_type_code, nominal_amount, first_instalment_on) VALUES (v_cb, 'annuity_loan', 100000, '2020-02-01');
    INSERT INTO loan_terms_immo (loan_id, rate_nominal, interest_method_code, repayment_type_code, initial_repayment_pct, instalment_interval_code, valid_from) VALUES (v_cb, 3, 'thirty_360', 'annuity', 2, 'monthly', '2020-01-01');
    INSERT INTO loan_disbursements_immo (loan_id, disbursed_on, amount) VALUES (v_cb, '2020-01-02', 100000);
    INSERT INTO acquisitions_immo (acquisition_kind_code, owner_id, deed_date, acquisition_date, purchase_price, price_land, price_building, note) VALUES ('purchase', v_ob, '2015-03-15', '2015-03-15', 400000, 100000, 300000, 'FREMD-B') RETURNING id INTO v_acb;
    INSERT INTO prospects_immo (title, owner_id, status_code, asking_price, rent_net_cold_yearly, living_area_m2) VALUES ('FREMD-B Kandidat', v_ob, 'idea', 500000, 20000, 120) RETURNING id INTO v_prb;
    INSERT INTO depreciation_bases_immo (owner_id, building_id, acquisition_id, label, asset_type_code, method_code, base_amount, rate_pct, completion_year, start_date, valid_from) VALUES (v_ob, v_bb, v_acb, 'FREMD-B AfA', (SELECT asset_type_code FROM depreciation_rates_immo LIMIT 1), 'linear_7_4', 300000, 2, 1990, '2015-03-15', '2015-03-15') RETURNING id INTO v_basb;
    INSERT INTO capital_expenditures_immo (owner_id, building_id, title, class_code, amount_net, paid_on) VALUES (v_ob, v_bb, 'FREMD-B Dach', 'distributed_82b', 10000, '2024-03-01') RETURNING id INTO v_cxb;
    FOR r IN SELECT a.function_name FROM api_functions_immo a WHERE a.sort BETWEEN 5001 AND 6999 AND a.active AND a.function_name <> 'immo_api_immo_applicants_purge' ORDER BY 1 LOOP
        FOREACH k IN ARRAY v_keys LOOP
            FOREACH v IN ARRAY v_vals LOOP
                pl := jsonb_build_object('loan_id', v_cb, 'contract_id', v_cb, 'acquisition_id', v_acb, 'prospect_id', v_prb, 'prospect_ids', jsonb_build_array(v_prb, v_prb), 'base_id', v_basb, 'capex_id', v_cxb, 'expenditure_id', v_cxb,
                    'unit_id', v_ub, 'building_id', v_bb, 'owner_id', v_ob, 'entity_type', 'building', 'entity_id', v_bb, 'id', v_cb, 'year', 2023, 'tax_year', 2023, 'on', '2023-06-01', 'purchase_price', 300000, 'amount', 1000,
                    'event_type_code', 'special_repayment', 'event_date', '2023-06-01', 'rows', '[]'::jsonb) || jsonb_build_object(k, v);
                v_n := v_n + 1;
                BEGIN PERFORM immo_api(r.function_name, pl, 1119);
                EXCEPTION WHEN OTHERS THEN
                    v_msg := SQLERRM;
                    IF v_msg NOT LIKE 'IMMO\_%' AND position(r.function_name || ' [' || SQLSTATE || '] ' || left(regexp_replace(v_msg, '"[a-z_]+"', 'X', 'g'), 60) IN v_seen) = 0 THEN
                        v_seen := v_seen || r.function_name || ' [' || SQLSTATE || '] ' || left(regexp_replace(v_msg, '"[a-z_]+"', 'X', 'g'), 60); v_cnt := v_cnt + 1;
                        v_out := v_out || r.function_name || ' ' || k || '=' || v::text || ' -> [' || SQLSTATE || '] ' || left(v_msg, 140) || E'\n';
                    END IF;
                END;
            END LOOP;
        END LOOP;
    END LOOP;
    IF v_cnt > 0 THEN RAISE EXCEPTION E'Rohfehler (% von % Aufrufen):\n%', v_cnt, v_n, left(v_out, 20000); END IF;
    RAISE NOTICE 'OK 593-vp4-api-fuzz-tief (% Aufrufe)', v_n;
END $$;
ROLLBACK;
