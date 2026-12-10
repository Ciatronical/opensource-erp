-- 946-v2-protokoll.sql: Prüfung v2: Festschreiben, Bestätigung einer Abweichung, neue Fassung, Stornieren, Strukturänderung und Hausanlage stehen mit dem handelnden Benutzer
-- im Änderungsprotokoll (audit_logs_immo); das Protokoll selbst ist nicht änderbar und nicht löschbar.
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
DO $$
DECLARE
    w jsonb; v_s integer; v jsonb; v_a0 bigint; v_miss text := ''; v_new integer; v_run jsonb; v_n integer; r record; v_id bigint;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    w := pg_temp.mk('PR');
    v_s := (w ->> 'settlement')::integer;
    PERFORM immo_user_scope_save(1119, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    PERFORM immo_user_scope_save(1120, 'manager', (SELECT owner_id FROM settlements_immo WHERE id = v_s), NULL, NULL, DATE '2020-01-01', NULL);
    v_a0 := (SELECT COALESCE(max(id), 0) FROM audit_logs_immo);

    -- Bestätigung einer Abweichung über die API durch Benutzer 1120
    v_run := immo_api('immo_api_run_compliance', jsonb_build_object('entity_type', 'settlement', 'entity_id', v_s), 1120);
    v_n := 0;
    FOR r IN SELECT (f ->> 'id')::bigint AS id FROM jsonb_array_elements(COALESCE(v_run -> 'run' -> 'findings', v_run -> 'findings')) f WHERE f ->> 'status_code' = 'open' AND (f ->> 'confirmable')::boolean AND f ->> 'severity_code' IN ('blocking', 'warning') LOOP
        v := immo_api('immo_api_confirm_compliance_finding', jsonb_build_object('finding_id', r.id, 'reason', 'Abweichung bewusst bestätigt, Begründung im Test'), 1120);
        v_n := v_n + 1;
    END LOOP;
    IF v_n = 0 THEN RAISE NOTICE 'hinweis: keine bestätigbaren Befunde in der Testwelt'; END IF;
    IF v_n > 0 AND NOT EXISTS (SELECT 1 FROM audit_logs_immo WHERE id > v_a0 AND action_code = 'confirm_deviation' AND employee_id = 1120 AND reason LIKE 'Abweichung bewusst%' AND entity_type = 'settlement' AND record_id = v_s) THEN
        v_miss := v_miss || 'Bestätigung einer Abweichung fehlt im Protokoll' || E'\n';
    END IF;
    FOR r IN SELECT c.id FROM clarifications_immo c JOIN clarification_statuses_immo st ON st.code = c.status_code AND st.is_open LOOP
        PERFORM immo_clarification_dismiss(r.id, 'Im Test entschieden');
    END LOOP;

    -- Festschreiben
    v_a0 := (SELECT COALESCE(max(id), 0) FROM audit_logs_immo);
    v := immo_api('immo_api_finalize_settlement', jsonb_build_object('settlement_id', v_s), 1120);
    IF NOT EXISTS (SELECT 1 FROM audit_logs_immo WHERE id > v_a0 AND action_code = 'finalize' AND employee_id = 1120 AND entity_type = 'settlement' AND record_id = v_s AND new_data ->> 'snapshot_hash' IS NOT NULL) THEN
        v_miss := v_miss || 'Festschreiben fehlt im Protokoll (Benutzer 1120, Hash)' || E'\n';
    END IF;

    -- Strukturänderung zum Stichtag nach dem gesperrten Zeitraum
    v_a0 := (SELECT COALESCE(max(id), 0) FROM audit_logs_immo);
    v := immo_api('immo_api_change_unit_use', pg_temp.g(w) || jsonb_build_object('effective_date', '2027-06-01', 'unit_type_code', 'apartment', 'reason', 'Nutzung geändert (Test)'), 1120);
    IF NOT EXISTS (SELECT 1 FROM audit_logs_immo WHERE id > v_a0 AND action_code = 'structure_change' AND employee_id = 1120 AND entity_type = 'building' AND record_id = (w ->> 'building')::bigint
                      AND new_data ->> 'change_type_code' = 'unit_use_changed' AND new_data ->> 'effective_date' = '2027-06-01') THEN
        v_miss := v_miss || 'Strukturänderung fehlt im Protokoll' || E'\n';
    END IF;
    -- die Vorschau ist kein Vorgang und wird nicht protokolliert
    v_a0 := (SELECT COALESCE(max(id), 0) FROM audit_logs_immo);
    v := immo_api('immo_api_change_unit_use', pg_temp.g(w) || jsonb_build_object('effective_date', '2027-07-01', 'unit_type_code', 'apartment', 'dry_run', true), 1120);
    IF EXISTS (SELECT 1 FROM audit_logs_immo WHERE id > v_a0 AND action_code = 'structure_change') THEN v_miss := v_miss || 'Vorschau wird als Strukturänderung protokolliert' || E'\n'; END IF;

    -- neue Fassung
    v_a0 := (SELECT COALESCE(max(id), 0) FROM audit_logs_immo);
    v := immo_api('immo_api_new_settlement_version', jsonb_build_object('settlement_id', v_s, 'reason', 'Korrektur nach Prüfung (Test)'), 1120);
    v_new := COALESCE((v #>> '{version,settlement_id}')::integer, (v #>> '{version,new_settlement_id}')::integer, (v #>> '{version,id}')::integer);
    IF NOT EXISTS (SELECT 1 FROM audit_logs_immo WHERE id > v_a0 AND action_code = 'new_version' AND employee_id = 1120 AND reason = 'Korrektur nach Prüfung (Test)') THEN
        v_miss := v_miss || 'neue Fassung fehlt im Protokoll' || E'\n';
    END IF;

    -- Stornieren der neuen Fassung
    v_a0 := (SELECT COALESCE(max(id), 0) FROM audit_logs_immo);
    SELECT id INTO v_id FROM settlements_immo WHERE supersedes_id = v_s ORDER BY id DESC LIMIT 1;
    IF v_id IS NULL THEN v_miss := v_miss || 'neue Fassung nicht gefunden' || E'\n';
    ELSE
        v := immo_api('immo_api_cancel_settlement', jsonb_build_object('settlement_id', v_id, 'reason', 'Storno wegen Test'), 1120);
        IF NOT EXISTS (SELECT 1 FROM audit_logs_immo WHERE id > v_a0 AND employee_id = 1120 AND entity_type = 'settlement' AND record_id = v_id AND reason = 'Storno wegen Test') THEN
            v_miss := v_miss || 'Stornieren fehlt im Protokoll' || E'\n';
        END IF;
    END IF;

    -- Hausanlage
    v_a0 := (SELECT COALESCE(max(id), 0) FROM audit_logs_immo);
    PERFORM set_config('oserp.employee_id', '1119', true);
    v := immo_api('immo_api_setup_building', jsonb_build_object('tag', 'PR2', 'effective_from', '2026-01-01', 'owner', jsonb_build_object('name', 'Muster Verwaltung PR2', 'code', 'PR2-OWN'),
            'building', jsonb_build_object('code', 'PR2-H1', 'name', 'Haus PR2', 'building_type_code', 'apartment_building', 'units', jsonb_build_array(jsonb_build_object('ref', 'W1', 'name', 'Wohnung 1', 'unit_no', '1', 'unit_type_code', 'apartment', 'living_area', 50)))), 1119);
    IF NOT EXISTS (SELECT 1 FROM audit_logs_immo WHERE id > v_a0 AND action_code = 'setup_building' AND employee_id = 1119) THEN v_miss := v_miss || 'Hausanlage fehlt im Protokoll' || E'\n'; END IF;

    -- das Protokoll ist unveränderlich
    BEGIN UPDATE audit_logs_immo SET reason = 'manipuliert' WHERE id > v_a0; v_miss := v_miss || 'Protokoll ist änderbar' || E'\n';
    EXCEPTION WHEN OTHERS THEN NULL; END;
    BEGIN DELETE FROM audit_logs_immo WHERE id > v_a0; v_miss := v_miss || 'Protokoll ist löschbar' || E'\n';
    EXCEPTION WHEN OTHERS THEN NULL; END;

    IF v_miss <> '' THEN RAISE EXCEPTION E'Änderungsprotokoll lückenhaft:\n%', v_miss; END IF;
    RAISE NOTICE 'OK 946.1 Protokoll: Bestätigung (%), Festschreiben, Strukturänderung, neue Fassung, Stornieren und Hausanlage stehen mit Benutzer im Änderungsprotokoll', v_n;
END $$;
ROLLBACK;
