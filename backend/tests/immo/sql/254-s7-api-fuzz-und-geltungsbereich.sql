-- 254-s7-api-fuzz-und-geltungsbereich.sql: jede API-Aktion der Abrechnung (Kürzel s7) mit kaputten Nutzlasten (nur IMMO_-Fehler, nie Rohfehler), Lebenslauf über die API,
-- Geltungsbereich (ein Manager nur für Eigentümer A sieht und ändert nichts von Eigentümer B) und Rechte (Sachbearbeiter darf nicht festschreiben, zustellen, neu fassen).
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.eq(p_name text, p_is numeric, p_should numeric, p_tol numeric DEFAULT 0.005) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS NULL OR abs(p_is - p_should) > p_tol THEN RAISE EXCEPTION '% : ist % soll %', p_name, p_is, p_should; END IF;
END
$f$;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF position(p_fragment IN SQLERRM) = 0 THEN RAISE EXCEPTION 'Falsche Ablehnung: % (erwartet: %)', SQLERRM, p_fragment; END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
-- Grunddaten (frei erfunden): ein Eigentümer, ein Haus mit zwei Einheiten, Mieterwechsel in Einheit B zum 01.07.2024, Kreis mit Regel für die Grundsteuer
CREATE FUNCTION pg_temp.fixture(p_base integer, p_year integer) RETURNS integer LANGUAGE plpgsql AS $f$
DECLARE v_own integer; v_b integer; v_g integer; v_rule integer; v_ua integer := p_base + 21; v_ub integer := p_base + 22;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (p_base + 1, 'company'), (p_base + 2, 'natural_person'), (p_base + 3, 'natural_person'), (p_base + 4, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (p_base + 1, 'legal', 'Muster Verwaltung', '2000-01-01'), (p_base + 2, 'legal', 'Mieter Anton', '2000-01-01'),
        (p_base + 3, 'legal', 'Mieterin Berta', '2000-01-01'), (p_base + 4, 'legal', 'Mieter Carl', '2000-01-01');
    INSERT INTO party_addresses_immo (party_id, street, zipcode, city, valid_from) VALUES (p_base + 1, 'Musterstrasse 1', '12345', 'Musterstadt', '2000-01-01'), (p_base + 2, 'Musterstrasse 2', '12345', 'Musterstadt', '2000-01-01');
    INSERT INTO party_bank_accounts_immo (party_id, iban, bic, bank_name, account_holder, purpose_code, valid_from) VALUES (p_base + 1, 'DE00 0000 0000 0000 0000 00', 'MUSTDEXX', 'Musterbank', 'Muster Verwaltung', 'rent_collection', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (p_base + 1, p_base + 1, 'Muster Verwaltung', '2000-01-01') RETURNING id INTO v_own;
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (p_base + 10, 'Haus Test', 'apartment_building', '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (v_ua, v_b, 'Wohnung 1', 'apartment', '2000-01-01'), (v_ub, v_b, 'Wohnung 2', 'apartment', '2000-01-01');
    INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (v_ua, 'living_area', 60, '2000-01-01'), (v_ub, 'living_area', 40, '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES
        (p_base + 101, 'lease_residential', v_own, 'active', '2020-01-01', NULL, 'T-101', 'in_advance_first', 1),
        (p_base + 102, 'lease_residential', v_own, 'active', '2020-01-01', make_date(p_year, 6, 30), 'T-102', 'in_advance_first', 1),
        (p_base + 103, 'lease_residential', v_own, 'active', make_date(p_year, 7, 1), NULL, 'T-103', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) SELECT id, 'residential' FROM contracts_immo WHERE id BETWEEN p_base + 101 AND p_base + 103;
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES
        (p_base + 101, v_ua, 'main', '2020-01-01', NULL), (p_base + 102, v_ub, 'main', '2020-01-01', make_date(p_year, 6, 30)), (p_base + 103, v_ub, 'main', make_date(p_year, 7, 1), NULL);
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES
        (p_base + 101, p_base + 2, 'tenant', true, '2020-01-01', NULL), (p_base + 102, p_base + 3, 'tenant', true, '2020-01-01', make_date(p_year, 6, 30)), (p_base + 103, p_base + 4, 'tenant', true, make_date(p_year, 7, 1), NULL);
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES
        (p_base + 101, 'prepayment_operating', 150, '2020-01-01', 'operating_costs'), (p_base + 102, 'prepayment_operating', 100, '2020-01-01', 'operating_costs'), (p_base + 103, 'prepayment_operating', 100, make_date(p_year, 7, 1), 'operating_costs');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (p_base + 30, 'S7-' || p_base, 'Kreis Test', 'building', v_own, '2000-01-01') RETURNING id INTO v_g;
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (v_g, v_b, '2000-01-01');
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, vacancy_mode_code, valid_from, rounding_scale) VALUES (v_g, 'property_tax', 'Grundsteuer nach Fläche', 'landlord_bears', '2000-01-01', 2) RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'metric', 'living_area', true);
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code, document_id) VALUES ('property_tax', v_g, 'Grundsteuer ' || p_year, make_date(p_year, 1, 1), make_date(p_year, 12, 31), 7320.00, 'confirmed', NULL);
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, labor_amount, tax35a_type_code, status_code) VALUES ('street_cleaning', v_g, 'Winterdienst ' || p_year, make_date(p_year, 1, 1), make_date(p_year, 12, 31), 1200.00, 400.00, 'household_service', 'confirmed');
    RETURN v_g;
END
$f$;
DO $$
DECLARE
    v_y integer := extract(year FROM CURRENT_DATE)::integer - 1;
    ga integer; gb integer; sa integer; sb integer; ta integer; tb integer; v jsonb; r record; pl jsonb; pls jsonb[]; v_n integer := 0; v_msg text; v_ca integer; v_cb integer; v_id integer; v_cnt_b integer;
    v_fn text[];
BEGIN
    ga := pg_temp.fixture(97700, v_y);
    gb := pg_temp.fixture(97800, v_y);
    PERFORM immo_user_scope_save(1122, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    sa := (immo_settlement_create(jsonb_build_object('billing_group_id', ga)) ->> 'settlement_id')::integer;
    sb := (immo_settlement_create(jsonb_build_object('billing_group_id', gb)) ->> 'settlement_id')::integer;
    PERFORM immo_settlement_calculate(sa, '{}'); PERFORM immo_settlement_calculate(sb, '{}');
    SELECT id INTO ta FROM settlement_tenants_immo WHERE settlement_id = sa ORDER BY id LIMIT 1;
    SELECT id INTO tb FROM settlement_tenants_immo WHERE settlement_id = sb ORDER BY id LIMIT 1;
    SELECT id INTO v_ca FROM cost_items_immo WHERE billing_group_id = ga ORDER BY id LIMIT 1;
    SELECT id INTO v_cb FROM cost_items_immo WHERE billing_group_id = gb ORDER BY id LIMIT 1;

    -- 1. alle 27 Aktionen sind eingetragen und haben Funktion und Kommentar
    SELECT array_agg(function_name ORDER BY function_name) INTO v_fn FROM api_functions_immo WHERE sort BETWEEN 7500 AND 7526 AND function_name LIKE 'immo\_api\_%' AND is_system AND active
        AND function_name IN (SELECT proname FROM pg_proc WHERE proname = function_name AND obj_description(oid) IS NOT NULL);
    IF array_length(v_fn, 1) <> 27 THEN RAISE EXCEPTION 'Aktionen: % statt 27', array_length(v_fn, 1); END IF;

    -- 2. Fuzz als Administrator
    pls := ARRAY['{}','null','[]','"x"','5','true','{"settlement_id":"abc"}','{"settlement_id":1.5}','{"settlement_id":[1]}','{"settlement_id":-1}','{"settlement_id":99999999}','{"settlement_id":2147483648}',
      '{"settlement_tenant_id":"x"}','{"settlement_tenant_id":99999999}','{"billing_group_id":"x"}','{"billing_group_id":99999999}','{"billing_group_id":{"a":1}}','{"owner_id":"x"}','{"owner_id":99999999}',
      '{"id":"x"}','{"id":99999999}','{"objection_id":"x"}','{"objection_id":99999999}','{"ap_id":"x"}','{"ap_id":99999999}','{"extraction_id":"x"}','{"year":"x"}','{"year":99999}','{"year":-5,"owner_id":1}',
      '{"period_from":"kein-datum","billing_group_id":1}','{"period_from":"2025-02-30","period_to":"2025-12-31","billing_group_id":1}','{"period_from":"2025-12-31","period_to":"2025-01-01","billing_group_id":1}',
      '{"as_of":"gestern","settlement_id":1}','{"reason":5,"settlement_id":1}','{"reason":"kurz","settlement_id":1}','{"confirmations":"x","settlement_id":1}','{"confirmations":[1,"a",null,[]],"settlement_id":1}',
      '{"confirmations":[{"finding_id":"x","reason":"y"}],"settlement_id":1}','{"opts":"x","settlement_id":1,"reason":"Eine ausreichend lange Begründung"}','{"channel_code":5,"settlement_tenant_id":1}',
      '{"channel_code":"nichts","settlement_tenant_id":1,"sent_on":"2025-01-01"}','{"delivered_on":"morgen","settlement_tenant_id":1}','{"sent_on":"2025-01-01","delivered_on":"2024-01-01","settlement_tenant_id":1}',
      '{"status_code":{"a":1},"objection_id":1}','{"items":"x","settlement_tenant_id":1,"received_on":"2025-01-01","summary":"s"}','{"items":[1,null],"settlement_tenant_id":1,"received_on":"2025-01-01"}',
      '{"cost_type_code":5,"billing_group_id":1}','{"cost_type_code":"nichts","billing_group_id":1,"period_from":"2025-01-01","period_to":"2025-12-31","amount_gross":1}',
      '{"amount_gross":"x","cost_type_code":"waste","billing_group_id":1}','{"amount_gross":1e400,"cost_type_code":"waste","billing_group_id":1}','{"amount_gross":1e300,"cost_type_code":"waste","billing_group_id":1,"period_from":"2025-01-01","period_to":"2025-12-31"}',
      '{"apply":"vielleicht","settlement_id":1}','{"save":[1],"billing_group_id":1}','{"include_lines":"x","settlement_id":1}','{"other_settlement_id":"x","settlement_id":1}','{"other_settlement_id":99999999,"settlement_id":1}',
      '{"settlement_kind_code":5,"billing_group_id":1}','{"settlement_kind_code":"nichts","billing_group_id":1}']::jsonb[];
    pls := pls || ARRAY[jsonb_build_object('settlement_id', sa), jsonb_build_object('settlement_id', sa, 'settlement_tenant_id', ta), jsonb_build_object('settlement_tenant_id', ta), jsonb_build_object('billing_group_id', ga),
        jsonb_build_object('billing_group_id', ga, 'period_from', make_date(v_y, 1, 1), 'period_to', make_date(v_y, 12, 31)), jsonb_build_object('owner_id', 97701, 'year', v_y), jsonb_build_object('id', v_ca),
        jsonb_build_object('settlement_id', sa, 'other_settlement_id', sb), jsonb_build_object('settlement_tenant_id', ta, 'sent_on', make_date(v_y + 1, 2, 1), 'channel_code', 'hand_delivery'),
        jsonb_build_object('settlement_id', sa, 'reason', 'Eine ausreichend lange Begründung für den Test')]::jsonb[];
    FOR r IN SELECT function_name FROM api_functions_immo WHERE function_name = ANY (v_fn) AND function_name NOT IN ('immo_api_finalize_settlement', 'immo_api_cancel_settlement', 'immo_api_new_settlement_version', 'immo_api_close_settlement') LOOP
        FOREACH pl IN ARRAY pls LOOP
            v_n := v_n + 1;
            BEGIN
                PERFORM immo_api(r.function_name, pl, 1122);
            EXCEPTION WHEN OTHERS THEN
                v_msg := SQLERRM;
                IF v_msg NOT LIKE 'IMMO\_%' THEN RAISE EXCEPTION 'Rohfehler statt IMMO_-Fehler: % % -> [%] %', r.function_name, pl, SQLSTATE, left(v_msg, 140); END IF;
            END;
        END LOOP;
    END LOOP;
    -- die vier Aktionen, die den Zustand verändern, mit denselben kaputten Nutzlasten, aber nur gegen nicht vorhandene oder falsch geformte Verweise
    FOR r IN SELECT function_name FROM api_functions_immo WHERE function_name IN ('immo_api_finalize_settlement', 'immo_api_cancel_settlement', 'immo_api_new_settlement_version', 'immo_api_close_settlement') LOOP
        FOREACH pl IN ARRAY pls[1:array_length(pls, 1) - 10] LOOP
            CONTINUE WHEN pl::text ~ '":1[,}]' OR pl::text ~ '\[1[,\]]';
            v_n := v_n + 1;
            BEGIN
                PERFORM immo_api(r.function_name, pl, 1122);
            EXCEPTION WHEN OTHERS THEN
                v_msg := SQLERRM;
                IF v_msg NOT LIKE 'IMMO\_%' THEN RAISE EXCEPTION 'Rohfehler statt IMMO_-Fehler: % % -> [%] %', r.function_name, pl, SQLSTATE, left(v_msg, 140); END IF;
            END;
        END LOOP;
    END LOOP;
    IF v_n < 1000 THEN RAISE EXCEPTION 'Fuzz: nur % Aufrufe', v_n; END IF;
    RAISE NOTICE 'OK 254.2 API-Fuzz: % Aufrufe, nur IMMO_-Fehler', v_n;

    -- 3. Lebenslauf über die API als Manager für Eigentümer A
    PERFORM immo_user_scope_save(1123, 'manager', 97701, NULL, NULL, DATE '2020-01-01', NULL);
    PERFORM immo_user_scope_save(1124, 'clerk', 97701, NULL, NULL, DATE '2020-01-01', NULL);
    PERFORM immo_user_scope_save(1125, 'readonly', 97701, NULL, NULL, DATE '2020-01-01', NULL);
    v := immo_api('immo_api_get_settlement', jsonb_build_object('settlement_id', sa), 1123);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION '3 eigene Abrechnung: %', v; END IF;
    v := immo_api('immo_api_get_cost_overview', jsonb_build_object('billing_group_id', ga, 'period_from', make_date(v_y, 1, 1), 'period_to', make_date(v_y, 12, 31)), 1123);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION '3 Übersicht: %', v; END IF;
    v := immo_api('immo_api_save_cost_item', jsonb_build_object('cost_type_code', 'waste', 'billing_group_id', ga, 'title', 'Müll', 'period_from', make_date(v_y, 1, 1), 'period_to', make_date(v_y, 12, 31), 'amount_gross', 500), 1123);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION '3 Kostenposition: %', v; END IF;
    v_id := (v -> 'cost_item' ->> 'cost_item_id')::integer;
    IF v_id IS NULL THEN v_id := (v ->> 'cost_item_id')::integer; END IF;
    v := immo_api('immo_api_delete_cost_item', jsonb_build_object('id', v_id), 1123);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION '3 Löschen: %', v; END IF;
    PERFORM immo_settlement_calculate(sa, '{}');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_finalize_settlement', '{"settlement_id":%s,"confirmations":"x"}'::jsonb, 1123)$q$, sa), 'IMMO_PARAM');
    PERFORM set_config('oserp.employee_id', '1122', true);
    FOR v_id IN SELECT f.id FROM compliance_findings_immo f WHERE f.entity_type = 'settlement' AND f.entity_id = sa AND f.status_code = 'open' AND f.severity_code <> 'info' LOOP
        PERFORM immo_compliance_confirm(v_id, 'Bestätigt im Test mit ausreichender Begründung');
    END LOOP;
    v := immo_api('immo_api_finalize_settlement', jsonb_build_object('settlement_id', sa), 1123);
    IF NOT (v ->> 'ok')::boolean OR (SELECT status_code FROM settlements_immo WHERE id = sa) <> 'final' THEN RAISE EXCEPTION '3 Festschreiben: %', v; END IF;
    v := immo_api('immo_api_get_settlement_sheet', jsonb_build_object('settlement_id', sa, 'settlement_tenant_id', ta), 1123);
    IF NOT (v ->> 'ok')::boolean OR v ->> 'sheet' IS NULL THEN RAISE EXCEPTION '3 Mieterblatt: %', left(v::text, 300); END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_settlement_sheet', '{"settlement_id":%s,"settlement_tenant_id":%s}'::jsonb, 1123)$q$, sa, tb), 'IMMO_NOT_FOUND');
    FOR r IN SELECT x FROM unnest(ARRAY['immo_api_get_settlement_form_check', 'immo_api_get_settlement_evidence']) x LOOP
        v := immo_api(r.x, jsonb_build_object('settlement_id', sa, 'settlement_tenant_id', ta), 1123);
        IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION '3 %: %', r.x, v; END IF;
    END LOOP;
    v := immo_api('immo_api_get_settlement_deadlines', jsonb_build_object('settlement_id', sa), 1123);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION '3 Fristen: %', v; END IF;
    v := immo_api('immo_api_get_settlement_cockpit', jsonb_build_object('owner_id', 97701, 'year', v_y), 1123);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION '3 Cockpit: %', v; END IF;
    v := immo_api('immo_api_record_settlement_delivery', jsonb_build_object('settlement_tenant_id', ta, 'channel_code', 'hand_delivery', 'delivered_on', make_date(v_y + 1, 2, 1)), 1123);
    IF NOT (v ->> 'ok')::boolean OR (SELECT delivered_on FROM settlement_tenants_immo WHERE id = ta) <> make_date(v_y + 1, 2, 1) THEN RAISE EXCEPTION '3 Zustellung: %', v; END IF;
    v := immo_api('immo_api_new_settlement_version', jsonb_build_object('settlement_id', sa, 'reason', 'Korrektur nach neuem Bescheid des Versorgers'), 1123);
    IF NOT (v ->> 'ok')::boolean OR (SELECT status_code FROM settlements_immo WHERE id = sa) <> 'superseded' THEN RAISE EXCEPTION '3 neue Fassung: %', v; END IF;
    RAISE NOTICE 'OK 254.3 Lebenslauf über die API';

    -- 4. Geltungsbereich: Manager 1123 nur für Eigentümer A; Eigentümer B bleibt unberührt
    SELECT count(*) INTO v_cnt_b FROM cost_items_immo WHERE billing_group_id = gb;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_settlement', '{"settlement_id":%s}'::jsonb, 1123)$q$, sb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_settlement_sheet', '{"settlement_id":%s}'::jsonb, 1123)$q$, sb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_settlement_form_check', '{"settlement_tenant_id":%s}'::jsonb, 1123)$q$, tb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_settlement_evidence', '{"settlement_id":%s}'::jsonb, 1123)$q$, sb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_settlement_deadlines', '{"settlement_id":%s}'::jsonb, 1123)$q$, sb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_settlement_precheck', '{"settlement_id":%s}'::jsonb, 1123)$q$, sb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_settlement_cockpit', '{"owner_id":97801}'::jsonb, 1123)$q$, NULL), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_cost_overview', '{"billing_group_id":%s,"period_from":"%s-01-01","period_to":"%s-12-31"}'::jsonb, 1123)$q$, gb, v_y, v_y), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_suggest_settlement_period', '{"billing_group_id":%s}'::jsonb, 1123)$q$, gb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_forecast_settlement', '{"billing_group_id":%s}'::jsonb, 1123)$q$, gb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_compare_settlements', '{"settlement_id":%s,"other_settlement_id":%s}'::jsonb, 1123)$q$, sa, sb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_create_settlement', '{"billing_group_id":%s,"period_from":"%s-01-01","period_to":"%s-12-31"}'::jsonb, 1123)$q$, gb, v_y - 1, v_y - 1), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_create_settlement_year', '{"owner_id":97801,"year":%s}'::jsonb, 1123)$q$, v_y - 1), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_save_cost_item', '{"cost_type_code":"waste","billing_group_id":%s,"period_from":"%s-01-01","period_to":"%s-12-31","amount_gross":1}'::jsonb, 1123)$q$, gb, v_y, v_y), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_save_cost_item', '{"id":%s,"amount_gross":1}'::jsonb, 1123)$q$, v_cb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_delete_cost_item', '{"id":%s}'::jsonb, 1123)$q$, v_cb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_review_settlement', '{"settlement_id":%s}'::jsonb, 1123)$q$, sb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_prepayment_proposal', '{"settlement_id":%s,"apply":true}'::jsonb, 1123)$q$, sb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_finalize_settlement', '{"settlement_id":%s}'::jsonb, 1123)$q$, sb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_cancel_settlement', '{"settlement_id":%s,"reason":"Eine ausreichend lange Begründung"}'::jsonb, 1123)$q$, sb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_new_settlement_version', '{"settlement_id":%s,"reason":"Eine ausreichend lange Begründung"}'::jsonb, 1123)$q$, sb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_record_settlement_delivery', '{"settlement_tenant_id":%s,"delivered_on":"2030-01-01"}'::jsonb, 1123)$q$, tb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_excuse_settlement_deadline', '{"settlement_tenant_id":%s,"reason":"Eine ausreichend lange Begründung"}'::jsonb, 1123)$q$, tb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_save_settlement_objection', '{"settlement_tenant_id":%s,"received_on":"2030-01-01","summary":"x"}'::jsonb, 1123)$q$, tb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_close_settlement', '{"settlement_id":%s}'::jsonb, 1123)$q$, sb), 'IMMO_FORBIDDEN');
    IF (SELECT count(*) FROM cost_items_immo WHERE billing_group_id = gb) <> v_cnt_b OR (SELECT status_code FROM settlements_immo WHERE id = sb) <> 'calculated'
       OR (SELECT is_locked FROM settlements_immo WHERE id = sb) OR EXISTS (SELECT 1 FROM settlements_immo WHERE owner_id = 97801 AND id <> sb) THEN RAISE EXCEPTION '4 Eigentümer B verändert'; END IF;
    RAISE NOTICE 'OK 254.4 Geltungsbereich: Manager für A sieht und ändert nichts von B';

    -- 5. Rechte: der Sachbearbeiter darf berechnen und Kosten erfassen, aber weder festschreiben noch zustellen, neu fassen, stornieren, abschließen; Lesender darf nur lesen
    SELECT id INTO sb FROM settlements_immo WHERE billing_group_id = ga AND period_from = make_date(v_y + 1, 1, 1) AND status_code NOT IN ('cancelled', 'superseded') ORDER BY id LIMIT 1;
    IF sb IS NULL THEN sb := (immo_settlement_create(jsonb_build_object('billing_group_id', ga, 'period_from', make_date(v_y + 1, 1, 1), 'period_to', make_date(v_y + 1, 12, 31))) ->> 'settlement_id')::integer; END IF;
    v := immo_api('immo_api_save_cost_item', jsonb_build_object('cost_type_code', 'waste', 'billing_group_id', ga, 'title', 'Müll', 'period_from', make_date(v_y + 1, 1, 1), 'period_to', make_date(v_y + 1, 12, 31), 'amount_gross', 100), 1124);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION '5 Sachbearbeiter erfasst: %', v; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_review_settlement', '{"settlement_id":%s}'::jsonb, 1124)$q$, sb), 'IMMO_STATE');
    v := immo_api('immo_api_calculate_settlement', jsonb_build_object('settlement_id', sb), 1124);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION '5 Sachbearbeiter berechnet: %', v; END IF;
    v := immo_api('immo_api_review_settlement', jsonb_build_object('settlement_id', sb), 1124);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION '5 Sachbearbeiter prüft: %', v; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_finalize_settlement', '{"settlement_id":%s}'::jsonb, 1124)$q$, sb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_cancel_settlement', '{"settlement_id":%s,"reason":"Eine ausreichend lange Begründung"}'::jsonb, 1124)$q$, sb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_new_settlement_version', '{"settlement_id":%s,"reason":"Eine ausreichend lange Begründung"}'::jsonb, 1124)$q$, sb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_close_settlement', '{"settlement_id":%s}'::jsonb, 1124)$q$, sb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_record_settlement_delivery', '{"settlement_tenant_id":%s,"delivered_on":"2030-01-01"}'::jsonb, 1124)$q$, ta), 'IMMO_FORBIDDEN');
    v := immo_api('immo_api_get_settlement', jsonb_build_object('settlement_id', sb), 1125);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION '5 Lesender liest: %', v; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_save_cost_item', '{"cost_type_code":"waste","billing_group_id":%s,"period_from":"%s-01-01","period_to":"%s-12-31","amount_gross":1}'::jsonb, 1125)$q$, ga, v_y + 1, v_y + 1), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_create_settlement', '{"billing_group_id":%s}'::jsonb, 1125)$q$, ga), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_settlement', '{"settlement_id":%s}'::jsonb, 1124)$q$, 999999999), 'IMMO_');
    IF (SELECT status_code FROM settlements_immo WHERE id = sb) IN ('final', 'cancelled', 'superseded') THEN RAISE EXCEPTION '5 Zustand verändert'; END IF;
    -- unbekannte Funktion und nicht freigegebene Funktion laufen nicht
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_p1g_settlement', '{"id":1}'::jsonb, 1123)$q$, 'IMMO_FUNCTION_UNKNOWN');
    RAISE NOTICE 'OK 254.5 Rechte: Sachbearbeiter und Lesender sind begrenzt';
    RAISE NOTICE 'OK 254-s7-api-fuzz-und-geltungsbereich';
END $$;
ROLLBACK;
