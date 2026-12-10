-- 940-v2-api-fuzz.sql: Prüfung v2: jede neue API-Aktion der Stufen s1 bis s4 und s7 (Abrechnung, Tarif, Struktur, Vorgang, Verkauf) wird über immo_api mit kaputten Nutzlasten
-- aufgerufen (falsche Typen je Feld, riesige Zahlen, negative Kennungen, fehlende Felder, verschachtelter Müll, Steuerzeichen, sehr lange Texte, Nicht-Objekte als Ganzes):
-- erlaubt ist nur Erfolg oder ein IMMO_-Fehler, nie ein PostgreSQL-Rohfehler. Jeder Aufruf läuft in einer Teiltransaktion, die zurückgenommen wird.
-- Frei erfundene Daten ohne echte Namen, Adressen oder Kontonummern.
\set VERBOSITY terse
BEGIN;
-- Hilfsfunktion: eine vollständige Welt je Eigentümer (Haus, 2 Einheiten, 2 Verträge, Kreis, Kosten, Liefervertrag, berechnete Abrechnung)
CREATE FUNCTION pg_temp.mk(p_tag text, p_year integer DEFAULT 2026) RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE
    v jsonb; v_ids jsonb; v_grp integer; v_b integer; v_u1 integer; v_u2 integer; v_c1 integer; v_c2 integer; v_s integer; v_main integer; v_k integer;
    v_ci integer; v_t1 integer; v_owner integer; v_sc integer;
BEGIN
    v := immo_setup_building(jsonb_build_object('tag', p_tag, 'effective_from', (p_year || '-01-01'),
      'owner', jsonb_build_object('name', 'Muster Verwaltung ' || p_tag, 'code', p_tag || '-OWN'),
      'plot', jsonb_build_object('name', 'Grundstück ' || p_tag, 'street', 'Musterweg 1', 'city', 'Musterstadt', 'parcels', jsonb_build_array(jsonb_build_object('parcel_no', p_tag || '/1', 'area_m2', 800))),
      'building', jsonb_build_object('code', p_tag || '-H1', 'name', 'Haus ' || p_tag, 'building_type_code', 'apartment_building', 'street', 'Musterweg 1', 'city', 'Musterstadt', 'year_built', 1990,
        'units', jsonb_build_array(
          jsonb_build_object('ref', 'W1', 'name', 'Wohnung 1', 'unit_no', '1', 'unit_type_code', 'apartment', 'living_area', 60, 'billing_area', 60, 'persons', 2,
             'lease', jsonb_build_object('contract_no', p_tag || '-MV-1', 'valid_from', (p_year || '-01-01'), 'rent_net', 500, 'tenants', jsonb_build_array(jsonb_build_object('name', 'Mieter A ' || p_tag)),
                'prepayments', jsonb_build_array(jsonb_build_object('settlement_kind', 'operating_costs', 'amount', 150)))),
          jsonb_build_object('ref', 'W2', 'name', 'Wohnung 2', 'unit_no', '2', 'unit_type_code', 'apartment', 'living_area', 40, 'billing_area', 40, 'persons', 1,
             'lease', jsonb_build_object('contract_no', p_tag || '-MV-2', 'valid_from', (p_year || '-01-01'), 'rent_net', 350, 'tenants', jsonb_build_array(jsonb_build_object('name', 'Mieter B ' || p_tag)),
                'prepayments', jsonb_build_array(jsonb_build_object('settlement_kind', 'operating_costs', 'amount', 100))))),
        'media', jsonb_build_array(jsonb_build_object('medium', 'electricity', 'main', jsonb_build_object('key', p_tag || '-ELT-H', 'serial_no', p_tag || '-E-H', 'initial_reading', jsonb_build_object('date', ((p_year - 1) || '-12-31'), 'value', 10000)))),
        'cost_types', jsonb_build_array('property_tax', 'chimney_sweep'))));
    IF (v ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Setup %: %', p_tag, v; END IF;
    v_ids := v -> 'ids';
    v_grp := (SELECT (jsonb_each_text(v_ids -> 'billing_groups')).value::integer LIMIT 1);
    v_owner := (v_ids ->> 'owner_id')::integer; v_b := (v_ids #>> '{building_ids,0}')::integer;
    v_u1 := (v_ids #>> '{units,W1}')::integer; v_u2 := (v_ids #>> '{units,W2}')::integer;
    v_c1 := (v_ids #>> '{contracts,W1}')::integer; v_c2 := (v_ids #>> '{contracts,W2}')::integer;
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code)
        VALUES ('property_tax', v_grp, 'Grundsteuer ' || p_tag, make_date(p_year, 1, 1), make_date(p_year, 12, 31), 3000.00, 'confirmed') RETURNING id INTO v_ci;
    INSERT INTO cost_items_immo (cost_type_code, unit_id, title, period_from, period_to, amount_gross, status_code)
        VALUES ('chimney_sweep', v_u1, 'Schornsteinfeger ' || p_tag, make_date(p_year, 1, 1), make_date(p_year, 12, 31), 80.00, 'confirmed');
    SELECT m.id INTO v_main FROM meter_points_immo m WHERE m.code = p_tag || '-ELT-H';
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, status_code, valid_from) VALUES ('utility_supply', 'Allgemeinstrom ' || p_tag, v_owner, 'active', make_date(p_year - 1, 1, 1)) RETURNING id INTO v_k;
    INSERT INTO supply_contracts_immo (contract_id, medium_code, tariff_type_code, customer_no, contract_account) VALUES (v_k, 'electricity', 'special_contract', 'K-' || p_tag, 'VK-' || p_tag);
    INSERT INTO supply_contract_points_immo (contract_id, meter_point_id, valid_from) VALUES (v_k, v_main, make_date(p_year - 1, 1, 1));
    v := immo_settlement_create(jsonb_build_object('billing_group_id', v_grp, 'period_from', make_date(p_year, 1, 1), 'period_to', make_date(p_year, 12, 31), 'settlement_kind_code', 'operating_costs'));
    v_s := COALESCE((v ->> 'settlement_id')::integer, (v #>> '{settlement,id}')::integer, (v ->> 'id')::integer);
    PERFORM immo_settlement_calculate(v_s, jsonb_build_object('as_of', make_date(p_year + 1, 1, 20)));
    SELECT id INTO v_t1 FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_c1;
    RETURN jsonb_build_object('owner', v_owner, 'building', v_b, 'group', v_grp, 'u1', v_u1, 'u2', v_u2, 'c1', v_c1, 'c2', v_c2, 'settlement', v_s, 't1', v_t1,
        'cost_item', v_ci, 'supply', v_k, 'main_point', v_main, 'year', p_year);
END $f$;
-- Hilfsfunktion: Befunde der Abrechnung bestätigen und Klärungspunkte verwerfen (Tor zum Festschreiben vorbereiten)
CREATE FUNCTION pg_temp.prep(w jsonb) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE v_run jsonb; v_n integer;
BEGIN
    v_run := immo_compliance_run('settlement', (w ->> 'settlement')::integer, 'manual', jsonb_build_object('as_of', make_date((w ->> 'year')::int + 1, 1, 20)));
    FOR v_n IN SELECT (f ->> 'id')::integer FROM jsonb_array_elements(v_run -> 'findings') f WHERE f ->> 'status_code' = 'open' AND (f ->> 'confirmable')::boolean AND (f ->> 'severity_code') IN ('blocking', 'warning') LOOP
        PERFORM immo_compliance_confirm(v_n, 'Im Test bewusst bestätigt');
    END LOOP;
    FOR v_n IN SELECT c.id FROM clarifications_immo c JOIN clarification_statuses_immo st ON st.code = c.status_code AND st.is_open LOOP
        PERFORM immo_clarification_dismiss(v_n, 'Im Test entschieden');
    END LOOP;
END $f$;
-- Hilfsfunktion: Abrechnung der Welt festschreiben (Befunde bestätigen, Klärungspunkte verwerfen), zustellen, Einwendung erfassen
CREATE FUNCTION pg_temp.fin(w jsonb, p_deliver boolean DEFAULT true) RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE
    v_s integer := (w ->> 'settlement')::integer; v_run jsonb; v_n integer; v jsonb; v_obj jsonb;
BEGIN
    PERFORM pg_temp.prep(w);
    v := immo_settlement_finalize(v_s, 1119, '[]'::jsonb);
    IF (SELECT status_code FROM settlements_immo WHERE id = v_s) <> 'final' THEN RAISE EXCEPTION 'nicht festgeschrieben: %', v; END IF;
    IF p_deliver THEN
        v := immo_settlement_record_delivery(jsonb_build_object('settlement_tenant_id', w -> 't1', 'channel_code', 'post_manual', 'sent_on', make_date((w ->> 'year')::int + 1, 1, 25), 'delivered_on', make_date((w ->> 'year')::int + 1, 1, 26)));
        v_obj := immo_settlement_objection_save(jsonb_build_object('settlement_tenant_id', w -> 't1', 'received_on', make_date((w ->> 'year')::int + 1, 2, 1), 'summary', 'Einwendung Probe'));
        RETURN w || jsonb_build_object('objection', v_obj -> 'objection_id');
    END IF;
    RETURN w;
END $f$;
-- Allgemeiner Nutzlast-Baustein einer Welt
CREATE FUNCTION pg_temp.g(w jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $f$
    SELECT jsonb_build_object('owner_id', w -> 'owner', 'building_id', w -> 'building', 'unit_id', w -> 'u1', 'billing_group_id', w -> 'group', 'settlement_id', w -> 'settlement',
        'settlement_tenant_id', w -> 't1', 'contract_id', w -> 'supply', 'meter_point_id', w -> 'main_point', 'id', w -> 'cost_item', 'cost_type_code', 'chimney_sweep',
        'title', 'Probe', 'amount_gross', 10, 'period_from', '2027-01-01', 'period_to', '2027-12-31', 'year', 2027, 'reason', 'Probe wegen Prüfung', 'effective_date', '2027-06-01',
        'as_of', '2027-01-20', 'on', '2027-01-20', 'sent_on', '2027-02-01', 'delivered_on', '2027-02-02', 'summary', 'Einwendung', 'switch_date', '2027-06-01', 'transfer_on', '2027-03-01', 'objection_id', w -> 'objection', 'status_code', 'in_review')
$f$;
-- Fingerabdruck der Daten einer Welt (alles, was die neuen Aktionen ändern könnten)
CREATE FUNCTION pg_temp.fp(w jsonb) RETURNS text LANGUAGE plpgsql AS $f$
DECLARE v text;
BEGIN
    SELECT md5(concat_ws('|',
        (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM settlements_immo t WHERE t.id = (w ->> 'settlement')::int),
        (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM settlement_tenants_immo t WHERE t.settlement_id = (w ->> 'settlement')::int),
        (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM settlement_objections_immo t WHERE t.settlement_tenant_id = (w ->> 't1')::int),
        (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM cost_items_immo t WHERE t.billing_group_id = (w ->> 'group')::int OR t.unit_id IN ((w ->> 'u1')::int, (w ->> 'u2')::int) OR t.building_id = (w ->> 'building')::int),
        (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM units_immo t WHERE t.building_id = (w ->> 'building')::int),
        (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM buildings_immo t WHERE t.id = (w ->> 'building')::int),
        (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t::text) FROM building_owners_immo t WHERE t.building_id = (w ->> 'building')::int),
        (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM billing_group_members_immo t WHERE t.billing_group_id = (w ->> 'group')::int),
        (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM contracts_immo t WHERE t.owner_id = (w ->> 'owner')::int),
        (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM supply_prices_immo t WHERE t.contract_id = (w ->> 'supply')::int),
        (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM meter_devices_immo t WHERE t.meter_point_id IN (SELECT id FROM meter_points_immo WHERE building_id = (w ->> 'building')::int)),
        (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM alloc_rules_immo t WHERE t.billing_group_id = (w ->> 'group')::int),
        (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM charges_immo t WHERE t.contract_id IN ((w ->> 'c1')::int, (w ->> 'c2')::int)),
        (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM structure_changes_immo t WHERE t.building_id = (w ->> 'building')::int)))
      INTO v;
    RETURN v;
END $f$;
-- Aufruf in Teiltransaktion: Ergebnis 'ok' oder Fehlertext; die Wirkung wird immer zurückgenommen
CREATE FUNCTION pg_temp.try(p_emp integer, p_fn text, p_pl jsonb, p_w jsonb) RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE v_res jsonb; v_before text := pg_temp.fp(p_w); v_after text; v_out jsonb;
BEGIN
    BEGIN
        v_res := immo_api(p_fn, p_pl, p_emp);
        v_after := pg_temp.fp(p_w);
        v_out := jsonb_build_object('status', 'ok', 'changed', v_before IS DISTINCT FROM v_after, 'leak', v_res::text LIKE '%VB%');
        RAISE EXCEPTION 'IMMO_TEST_ROLLBACK';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM = 'IMMO_TEST_ROLLBACK' THEN RETURN v_out; END IF;
        RETURN jsonb_build_object('status', left(SQLERRM, 60), 'raw', SQLERRM NOT LIKE 'IMMO\_%');
    END;
END $f$;
CREATE FUNCTION pg_temp.garbage(p_key text) RETURNS SETOF jsonb LANGUAGE sql AS $f$
    SELECT * FROM unnest(ARRAY['null', '"x"', '-1', '99999999999999', '[]', '{}', '1e400', '"2024-02-30"', '[{"a":[1]}]', '"\u0001; DROP TABLE units_immo"']::jsonb[])
    UNION ALL SELECT to_jsonb(repeat('x', 200000)) WHERE p_key IN ('title', 'reason', 'summary', 'note', 'cost_type_code', 'claim_text')
    UNION ALL SELECT to_jsonb(repeat('9', 5000)) WHERE p_key IN ('amount_gross', 'year', 'id', 'unit_id')
$f$;
-- Zusatzfelder der verschachtelten Nutzlasten
CREATE FUNCTION pg_temp.extras() RETURNS jsonb LANGUAGE sql IMMUTABLE AS $f$
    SELECT '{"confirmations":[{"finding_id":1,"reason":"x"}],"items":[{"cost_type_code":"property_tax","claim_text":"y"}],"points":[{"meter_point_id":1,"valid_from":"2027-01-01"}],
             "prices":[{"price_kind_code":"work","valid_from":"2027-01-01","amount":1}],"opts":{"as_of":"2027-01-20"},"readings":[{"meter_point_id":1,"value":1}],
             "old_end_reading":{"value":1},"new_device":{"serial_no":"x","initial_reading":{"value":1}},"initial_reading":{"value":1},"final_reading":{"value":1},
             "unit":{"name":"x","living_area":1},"units":[{"name":"x","living_area":1}],"decisions":{},"dry_run":true,"parts":[{"name":"a","living_area":1}],
             "tariff":{"name":"x"},"contract":{"title":"x"},"scenario":{"price":1}}'::jsonb
$f$;
-- ein Aufruf in Teiltransaktion; liefert den Fehlertext, wenn er kein IMMO_-Fehler ist
CREATE FUNCTION pg_temp.shot(p_fn text, p_pl jsonb, p_emp integer) RETURNS text LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        PERFORM immo_api(p_fn, p_pl, p_emp);
        RAISE EXCEPTION 'IMMO_TEST_ROLLBACK';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE 'IMMO\_%' THEN RETURN '[' || SQLSTATE || '] ' || left(SQLERRM, 150); END IF;
        RETURN NULL;
    END;
END $f$;
CREATE FUNCTION immo_zz_v2_raw(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $f$
BEGIN RAISE EXCEPTION 'absichtlicher Rohfehler' USING ERRCODE = 'XX000'; END $f$;
DO $$
DECLARE
    a jsonb; r record; g jsonb; v_base jsonb; v_mut jsonb; v_n integer := 0; v_bad text := ''; v_seen text := ''; v_res text; v_key text; v_pl jsonb; v_t timestamptz;
    v_names text[] := ARRAY['immo_api_calculate_settlement','immo_api_cancel_settlement','immo_api_change_alloc_key','immo_api_change_group','immo_api_change_heating','immo_api_change_heat_pump','immo_api_change_meter_swap','immo_api_change_occupancy','immo_api_change_owner','immo_api_change_submeter','immo_api_change_tenant_connection','immo_api_change_unit_merge','immo_api_change_unit_split','immo_api_change_unit_use','immo_api_check_tariff','immo_api_close_settlement','immo_api_compare_settlements','immo_api_compare_tariff','immo_api_cost_item_from_ap','immo_api_cost_item_from_proposal','immo_api_create_settlement','immo_api_create_settlement_year','immo_api_delete_cost_item','immo_api_excuse_settlement_deadline','immo_api_finalize_settlement','immo_api_forecast_settlement','immo_api_get_cost_overview','immo_api_get_prepayment_proposal','immo_api_get_settlement','immo_api_get_settlement_cockpit','immo_api_get_settlement_deadlines','immo_api_get_settlement_evidence','immo_api_get_settlement_form_check','immo_api_get_settlement_precheck','immo_api_get_settlement_sheet','immo_api_get_supply_contract','immo_api_get_supply_contracts','immo_api_get_tariff_overview','immo_api_new_settlement_version','immo_api_profit_badge_all','immo_api_record_settlement_delivery','immo_api_review_settlement','immo_api_save_cost_item','immo_api_save_settlement_objection','immo_api_save_supply_contract','immo_api_save_supply_price','immo_api_set_settlement_objection_status','immo_api_setup_building','immo_api_suggest_settlement_period','immo_api_switch_supplier','immo_disposal_final_settlement','immo_disposal_valuation','immo_process_start_sub'];
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    a := pg_temp.fin(pg_temp.mk('FZ'));
    PERFORM immo_user_scope_save(1119, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    -- Selbsttest des Prüfers: ein Rohfehler (nicht IMMO_, nicht Klasse 22/23) muss erkannt werden
    INSERT INTO api_functions_immo (function_name, name, min_role_code, writes, sort, active, is_system) VALUES ('immo_zz_v2_raw', 'zzV2Raw', 'readonly', false, 9999, true, false);
    IF pg_temp.shot('immo_zz_v2_raw', '{}', 1119) IS NULL THEN RAISE EXCEPTION 'Selbsttest: Rohfehler wird nicht erkannt'; END IF;
    FOR r IN SELECT f.function_name AS fn FROM api_functions_immo f WHERE f.function_name = ANY (v_names) AND f.active ORDER BY 1 LOOP
        v_t := clock_timestamp();
        v_base := pg_temp.g(a) || pg_temp.extras();
        -- ganze Nutzlast kaputt
        FOR g IN SELECT * FROM unnest(ARRAY['null','"x"','5','[]','[1]','true','{}','{"a":[1,{"b":null}]}']::jsonb[]) LOOP
            v_n := v_n + 1; v_res := pg_temp.shot(r.fn, g, 1119);
            IF v_res IS NOT NULL AND position(r.fn || v_res IN v_seen) = 0 THEN v_seen := v_seen || r.fn || v_res; v_bad := v_bad || r.fn || ' ' || left(g::text, 40) || ' -> ' || v_res || E'\n'; END IF;
        END LOOP;
        v_n := v_n + 1; v_res := pg_temp.shot(r.fn, NULL, 1119);
        IF v_res IS NOT NULL AND position(r.fn || v_res IN v_seen) = 0 THEN v_seen := v_seen || r.fn || v_res; v_bad := v_bad || r.fn || ' NULL -> ' || v_res || E'\n'; END IF;
        -- jedes Feld (bis Tiefe 2) mit jedem Müllwert und gelöscht; Referenz: gültige Nutzlast
        FOR v_key IN SELECT k FROM jsonb_object_keys(v_base) k LOOP
            FOR g IN SELECT * FROM pg_temp.garbage(v_key) UNION ALL SELECT NULL LOOP
                v_mut := CASE WHEN g IS NULL THEN v_base - v_key ELSE jsonb_set(v_base, ARRAY[v_key], g) END;
                v_n := v_n + 1; v_res := pg_temp.shot(r.fn, v_mut, 1119);
                IF v_res IS NOT NULL AND position(r.fn || v_res IN v_seen) = 0 THEN v_seen := v_seen || r.fn || v_res; v_bad := v_bad || r.fn || ' ' || v_key || '=' || left(COALESCE(g::text, '<fehlt>'), 40) || ' -> ' || v_res || E'\n'; END IF;
            END LOOP;
        END LOOP;
        -- verschachtelte Felder der Zusatzstrukturen
        FOR v_key IN SELECT k FROM jsonb_object_keys(pg_temp.extras()) k WHERE jsonb_typeof(pg_temp.extras() -> k) IN ('object', 'array') LOOP
            FOR g IN SELECT * FROM unnest(ARRAY['null','"x"','[]','{}','[{}]','{"value":"x"}','[{"meter_point_id":"x"}]','[{"value":-1,"valid_from":"x"}]']::jsonb[]) LOOP
                v_mut := jsonb_set(v_base, ARRAY[v_key], g);
                v_n := v_n + 1; v_res := pg_temp.shot(r.fn, v_mut, 1119);
                IF v_res IS NOT NULL AND position(r.fn || v_res IN v_seen) = 0 THEN v_seen := v_seen || r.fn || v_res; v_bad := v_bad || r.fn || ' ' || v_key || '=' || left(g::text, 40) || ' -> ' || v_res || E'\n'; END IF;
            END LOOP;
        END LOOP;
        IF clock_timestamp() - v_t > interval '20 seconds' THEN RAISE NOTICE 'langsam: % %', r.fn, clock_timestamp() - v_t; END IF;
    END LOOP;
    IF COALESCE(current_setting('oserp.allow_locked_write', true), '') = 'on' THEN v_bad := v_bad || 'Sperrvariable oserp.allow_locked_write steht nach dem Fuzz auf on' || E'\n'; END IF;
    IF v_bad <> '' THEN RAISE EXCEPTION E'Rohfehler (% Aufrufe):\n%', v_n, left(v_bad, 12000); END IF;
    RAISE NOTICE 'OK 940.1 Fuzz: % Aufrufe über % Aktionen, nie ein Rohfehler', v_n, cardinality(v_names);
END $$;
ROLLBACK;
