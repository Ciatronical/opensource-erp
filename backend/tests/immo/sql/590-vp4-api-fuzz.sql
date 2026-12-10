-- 590-vp4-api-fuzz.sql: Gegenprüfung Paket 4, jede API-Aktion der Bereiche 50 und 60 mit kaputten Eingaben (falsche Typen je Feld, NULL, Fremdnutzlasten):
-- erlaubt sind nur IMMO_-Fehler, nie ein PostgreSQL-Rohfehler.
\set VERBOSITY terse
BEGIN;
DO $$
DECLARE
    r record; k text; pl jsonb; v_msg text; v_n integer := 0; v_bad text := ''; v_cnt integer := 0; v_seen text := '';
    v_keys text[] := ARRAY['acquisition','acquisition_id','add','allowance','allowed','alt_when','amount','anchor_balance','anchor_date','anchor_source','annual_adjusted_kwh','applicable','applicant','area_m2','assessment','asset','asset_id','attendees','balance','balance_after','balance_date','base','base_id','basement_heated','basis','billed_on_hs','blocks_ownership','blocks_payment','broker','building','building_id','by_object','calc_id','capex','cashflow_after_tax','cashflow_before_tax','certificate','certificate_id','certificates','channels','claim','claimed_from_tenant','class','class_code','closing_costs','code','complete','completion_year','condition_code','contract_id','costs','costs_total','count','counted','coverages','days_to_expiry','deductible_interest','deductible_share_pct','deductible_total','deductible_year','defect','defect_category_code','description','disbursements','disposal_costs','dscr','due_on','dwellings','effective_on','element_code','encumbrance','ends_on','energy_source_code','energy_sources','entity_id','entity_type','entry','equity','equity_return_pre_tax_pct','evidence','expired','features','feature_type_code','fee','fees','financing','findings','fixed_rate_until','flags','found','free_from','grest','grest_region_code','gross_yield_pct','group_code','heat_pump','hi_kwh','hot_water_kind_code','id','inputs','installment_due_on','instalment','interest','interest_total','inventory','investment_total','is_actual','is_income','items','key','keys','kf','kind_required','kpis','land','latest_notice_on','legal_ref','line_no','lines','listing','listing_id','loan','loan_amount','loan_id','loans','ltv_pct','ltv_warning','ltv_warn_pct','main_due_on','matched','max_price_for_target','measured_values','measure_unit_code','meter_no','min_dwellings','missing','months','month_start','name','net_yield_pct','new','notary','not_heat_pump','notice_by','notice_days_left','notice_months','objects','obligation','obligation_id','offer_id','offers','op','options','other','other_consideration_included','outdoor','owner_id','own_use_exempt','params','parcels','period_from','periods','period_to','permit','permit_id','permit_item_id','plot_id','policy_contract_id','policy_no','premium','price_building','price_factor','price_inventory','price_land','price_outdoor','price_total','principal','prospect','prospect_id','prospect_ids','purchase_price','purchase_value_total','quantity','quote','rate_pct','ratio_pct','readings','register','remaining','remaining_debt_at_fixed_end','rent','repeat','reported_on','requires_asset_type','residual_end','response_due_on','returned','role_type_code','rows','savings_year_est','scenario_code','scenarios','scope_code','set','shares','sheet','source','special','special_repay','split_method_code','state','status','status_code','suggested_class_code','ten_year_end','term','terms','threshold_amount','total','total_balance','total_cost_over_fixed','total_debt','type_code','unit_id','unit_ids','units','usage_not_notified','used','valid_from','valid_to','valuation','value','value_date','value_numeric','value_text','viewing','warnings','warranty_id','water_based','water_heating_kwh','weights','window_to','within_period','work_order','work_order_id','zip'];
    v_vals jsonb[] := ARRAY['"abc"','[1]','99999999999999']::jsonb[];
    v_whole jsonb[] := ARRAY['{}','null','[]','"x"','5','{"owner_id":"abc"}','{"loan":"x"}','{"loan":5,"contract_id":1}','{"rows":"x"}','{"items":[1,2]}','{"inputs":"x","prospect_id":1}','{"inputs":[1]}','{"scenarios":"x"}','{"scenarios":[1,{"a":1}]}','{"prospect_ids":"x"}','{"prospect_ids":[1,"a"]}','{"ids":"x"}']::jsonb[];
    v jsonb;
BEGIN
    PERFORM immo_user_scope_save(1119, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    FOR r IN SELECT a.function_name FROM api_functions_immo a WHERE a.sort BETWEEN 5001 AND 6999 AND a.active ORDER BY 1 LOOP
        FOREACH pl IN ARRAY v_whole LOOP
            v_n := v_n + 1;
            BEGIN PERFORM immo_api(r.function_name, pl, 1119);
            EXCEPTION WHEN OTHERS THEN
                v_msg := SQLERRM;
                IF v_msg NOT LIKE 'IMMO\_%' AND position(r.function_name || ' [' || SQLSTATE || '] ' || left(regexp_replace(v_msg, '"[a-z_]+"', 'X', 'g'), 60) IN v_seen) = 0 THEN v_seen := v_seen || r.function_name || ' [' || SQLSTATE || '] ' || left(regexp_replace(v_msg, '"[a-z_]+"', 'X', 'g'), 60); v_bad := v_bad || r.function_name || ' ' || pl::text || ' -> [' || SQLSTATE || '] ' || left(v_msg, 140) || E'\n'; v_cnt := v_cnt + 1; END IF;
            END;
        END LOOP;
        FOREACH k IN ARRAY v_keys LOOP
            FOREACH v IN ARRAY v_vals LOOP
                v_n := v_n + 1;
                pl := jsonb_build_object(k, v);
                BEGIN PERFORM immo_api(r.function_name, pl, 1119);
                EXCEPTION WHEN OTHERS THEN
                    v_msg := SQLERRM;
                    IF v_msg NOT LIKE 'IMMO\_%' AND position(r.function_name || ' [' || SQLSTATE || '] ' || left(regexp_replace(v_msg, '"[a-z_]+"', 'X', 'g'), 60) IN v_seen) = 0 THEN v_seen := v_seen || r.function_name || ' [' || SQLSTATE || '] ' || left(regexp_replace(v_msg, '"[a-z_]+"', 'X', 'g'), 60); v_bad := v_bad || r.function_name || ' ' || pl::text || ' -> [' || SQLSTATE || '] ' || left(v_msg, 140) || E'\n'; v_cnt := v_cnt + 1; END IF;
                END;
            END LOOP;
        END LOOP;
    END LOOP;
    IF v_cnt > 0 THEN RAISE EXCEPTION E'Rohfehler (% von % Aufrufen):\n%', v_cnt, v_n, left(v_bad, 20000); END IF;
    RAISE NOTICE 'OK 590-vp4-api-fuzz (% Aufrufe)', v_n;
END $$;
ROLLBACK;
