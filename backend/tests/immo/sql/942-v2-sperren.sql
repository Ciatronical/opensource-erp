-- 942-v2-sperren.sql: Prüfung v2: eine festgeschriebene Abrechnung ist über jeden Weg unveränderlich: Rohzugriff auf Abrechnung, Zeilen, Ergebnisse, Kosten, Ablesungen, Belege;
-- Fachfunktionen (Berechnen, Kosten pflegen, Vorauszahlungsvorschlag, Strukturänderung mit Stichtag im gesperrten Zeitraum); generische Schicht (immo_api_entity_save/delete);
-- Sitzungsvariable oserp.allow_locked_write bleibt nie hängen; geschlossene Periode wirkt; Löschen eines Belegs, der in der Abrechnung steckt.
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
CREATE TEMP TABLE t_fail (label text, msg text) ON COMMIT DROP;
-- erwartet einen IMMO_-Fehler (Fragment optional) bei Ausführung von SQL; sonst Eintrag in t_fail
CREATE FUNCTION pg_temp.must_fail(p_label text, p_sql text, p_frag text DEFAULT 'IMMO_') RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
        RAISE EXCEPTION 'IMMO_TEST_NOT_FAILED';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM = 'IMMO_TEST_NOT_FAILED' THEN INSERT INTO t_fail VALUES (p_label, 'kein Fehler, Änderung wäre durchgegangen');
        ELSIF position(p_frag IN SQLERRM) = 0 THEN INSERT INTO t_fail VALUES (p_label, 'falscher Fehler: ' || left(SQLERRM, 120) || ' (erwartet ' || p_frag || ')'); END IF;
    END;
END $f$;
CREATE FUNCTION pg_temp.api_fail(p_label text, p_fn text, p_pl jsonb, p_frag text DEFAULT 'IMMO_') RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    PERFORM pg_temp.must_fail(p_label, format('SELECT immo_api(%L, %L::jsonb, 1119)', p_fn, p_pl::text), p_frag);
END $f$;
DO $$
DECLARE
    w jsonb; v_s integer; v_doc integer; v_reg integer; v_rd bigint; r record; v_pl jsonb; k text; v_t text; v jsonb; v_cnt integer; v_col text; v_sid integer; v_w text; v_fp text;
    v_tabs text[] := ARRAY['settlement_lines_immo', 'settlement_segments_immo', 'settlement_cost_totals_immo', 'settlement_meter_values_immo', 'settlement_adjustments_immo',
                           'settlement_prepayments_immo', 'settlement_calc_findings_immo', 'settlement_co2_immo'];
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    w := pg_temp.mk('LK');
    v_s := (w ->> 'settlement')::integer;
    -- Belegbasis vor dem Festschreiben: Ablesung am Jahresende, Dokument am Kostenbeleg
    SELECT r2.id INTO v_reg FROM meter_registers_immo r2 JOIN meter_devices_immo d ON d.id = r2.device_id WHERE d.meter_point_id = (w ->> 'main_point')::int ORDER BY r2.id LIMIT 1;
    v := immo_save_reading(jsonb_build_object('register_id', v_reg, 'reading_date', '2026-12-31', 'value', 11000, 'reading_kind_code', 'read'));
    SELECT id INTO v_rd FROM meter_readings_immo WHERE meter_point_id = (w ->> 'main_point')::int AND reading_date = DATE '2026-12-31';
    v_doc := (immo_document_register(jsonb_build_object('file_hash', repeat('a7', 32), 'title', 'Beleg Grundsteuer LK', 'document_type_code', 'utility_invoice', 'owner_id', w -> 'owner')) ->> 'document_id')::integer;
    UPDATE cost_items_immo SET document_id = v_doc WHERE id = (w ->> 'cost_item')::integer;
    PERFORM immo_charges_generate(DATE '2026-01-01', DATE '2026-12-31', (w ->> 'owner')::integer, NULL, NULL, false, NULL, false, true);
    PERFORM immo_settlement_calculate(v_s, '{"as_of":"2027-01-20"}');
    w := pg_temp.fin(w);
    PERFORM immo_user_scope_save(1119, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    IF COALESCE(current_setting('oserp.allow_locked_write', true), '') = 'on' THEN INSERT INTO t_fail VALUES ('Sitzungsvariable', 'nach Festschreiben/Zustellen/Einwendung noch on'); END IF;

    -- 1. Rohzugriff auf Kopf und Mieterzeilen
    PERFORM pg_temp.must_fail('settlements UPDATE Zeitraum', format('UPDATE settlements_immo SET period_to = period_to + 1 WHERE id = %s', v_s), 'IMMO_LOCKED');
    PERFORM pg_temp.must_fail('settlements UPDATE Sperrkennzeichen', format('UPDATE settlements_immo SET is_locked = false WHERE id = %s', v_s), 'IMMO_LOCKED');
    PERFORM pg_temp.must_fail('settlements DELETE', format('DELETE FROM settlements_immo WHERE id = %s', v_s));
    PERFORM pg_temp.must_fail('tenants UPDATE Saldo', format('UPDATE settlement_tenants_immo SET balance = balance + 1 WHERE settlement_id = %s', v_s), 'IMMO_LOCKED');
    PERFORM pg_temp.must_fail('tenants UPDATE Kosten', format('UPDATE settlement_tenants_immo SET total_costs = total_costs + 1 WHERE settlement_id = %s', v_s), 'IMMO_LOCKED');
    PERFORM pg_temp.must_fail('tenants DELETE', format('DELETE FROM settlement_tenants_immo WHERE settlement_id = %s', v_s));
    PERFORM pg_temp.must_fail('tenants INSERT', format('INSERT INTO settlement_tenants_immo (settlement_id, contract_id) SELECT settlement_id, %s FROM settlement_tenants_immo WHERE settlement_id = %s LIMIT 1', (w ->> 'c2'), v_s));
    FOREACH v_t IN ARRAY v_tabs LOOP
        IF to_regclass(v_t) IS NULL THEN INSERT INTO t_fail VALUES (v_t, 'Tabelle fehlt'); CONTINUE; END IF;
        v_w := CASE WHEN v_t = 'settlement_prepayments_immo' THEN format('settlement_tenant_id IN (SELECT id FROM settlement_tenants_immo WHERE settlement_id = %s)', v_s) ELSE format('settlement_id = %s', v_s) END;
        EXECUTE format('SELECT count(*) FROM %I WHERE %s', v_t, v_w) INTO v_cnt;
        IF v_cnt > 0 THEN
            PERFORM pg_temp.must_fail(v_t || ' DELETE', format('DELETE FROM %I WHERE %s', v_t, v_w), 'IMMO_LOCKED');
            SELECT c.column_name INTO v_col FROM information_schema.columns c WHERE c.table_name = v_t AND c.data_type = 'numeric' ORDER BY c.ordinal_position LIMIT 1;
            IF v_col IS NOT NULL THEN PERFORM pg_temp.must_fail(v_t || ' UPDATE', format('UPDATE %I SET %I = COALESCE(%I, 0) + 1 WHERE %s', v_t, v_col, v_col, v_w), 'IMMO_LOCKED'); END IF;
        ELSE
            RAISE NOTICE 'hinweis: % ohne Zeilen in der Testwelt', v_t;
        END IF;
    END LOOP;

    -- 2. Kosten und Belege
    PERFORM pg_temp.must_fail('cost_items UPDATE Betrag', format('UPDATE cost_items_immo SET amount_gross = amount_gross + 1 WHERE id = %s', w ->> 'cost_item'), 'IMMO_LOCKED');
    PERFORM pg_temp.must_fail('cost_items UPDATE Zeitraum hinaus', format('UPDATE cost_items_immo SET period_from = DATE ''2025-06-01'', period_to = DATE ''2025-07-01'' WHERE id = %s', w ->> 'cost_item'), 'IMMO_LOCKED');
    PERFORM pg_temp.must_fail('cost_items DELETE', format('DELETE FROM cost_items_immo WHERE id = %s', w ->> 'cost_item'), 'IMMO_LOCKED');
    PERFORM pg_temp.must_fail('cost_items INSERT', format($q$INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('property_tax', %s, 'Nachtrag', '2026-03-01', '2026-03-31', 5, 'confirmed')$q$, w ->> 'group'), 'IMMO_LOCKED');
    PERFORM pg_temp.api_fail('Kosten speichern (Fachfunktion, ändern)', 'immo_api_save_cost_item', jsonb_build_object('id', w -> 'cost_item', 'cost_type_code', 'property_tax', 'amount_gross', 1), 'IMMO_LOCKED');
    PERFORM pg_temp.api_fail('Kosten speichern (Fachfunktion, neu im Zeitraum)', 'immo_api_save_cost_item', jsonb_build_object('billing_group_id', w -> 'group', 'cost_type_code', 'property_tax', 'title', 'N', 'amount_gross', 1,
                                                                                                              'period_from', '2026-02-01', 'period_to', '2026-02-28'), 'IMMO_LOCKED');
    PERFORM pg_temp.api_fail('Kosten löschen (Fachfunktion)', 'immo_api_delete_cost_item', jsonb_build_object('id', w -> 'cost_item'), 'IMMO_LOCKED');
    PERFORM pg_temp.must_fail('Beleg-Dokument DELETE', format('DELETE FROM documents_immo WHERE id = %s', v_doc));
    PERFORM pg_temp.api_fail('Beleg-Dokument über generische Schicht löschen', 'immo_api_entity_delete', jsonb_build_object('entity', 'documents_immo', 'id', v_doc));
    PERFORM pg_temp.must_fail('Kostenbeleg-Dokument entkoppeln', format('UPDATE cost_items_immo SET document_id = NULL WHERE id = %s', w ->> 'cost_item'), 'IMMO_LOCKED');

    -- 3. Ablesungen der gesperrten Zeit
    PERFORM pg_temp.must_fail('Ablesung UPDATE Wert', format('UPDATE meter_readings_immo SET value = value + 5 WHERE id = %s', v_rd), 'IMMO_LOCKED');
    PERFORM pg_temp.must_fail('Ablesung UPDATE Datum', format('UPDATE meter_readings_immo SET reading_date = DATE ''2026-12-30'' WHERE id = %s', v_rd), 'IMMO_LOCKED');
    PERFORM pg_temp.must_fail('Ablesung DELETE', format('DELETE FROM meter_readings_immo WHERE id = %s', v_rd));
    PERFORM pg_temp.must_fail('Ablesung INSERT im Zeitraum', format('INSERT INTO meter_readings_immo (meter_point_id, register_id, reading_date, value) VALUES (%s, %s, DATE ''2026-06-30'', 10500)', w ->> 'main_point', v_reg), 'IMMO_LOCKED');
    PERFORM pg_temp.must_fail('Ablesung über Fachfunktion', format($q$SELECT immo_save_reading(%L::jsonb)$q$, jsonb_build_object('register_id', v_reg, 'reading_date', '2026-06-30', 'value', 10500, 'reading_kind_code', 'read')::text), 'IMMO_LOCKED');
    PERFORM pg_temp.api_fail('Ablesung über generische Schicht ändern', 'immo_api_entity_save', jsonb_build_object('entity', 'meter_readings_immo', 'id', v_rd, 'values', jsonb_build_object('value', 5)), 'IMMO_LOCKED');
    PERFORM pg_temp.api_fail('Ablesung über generische Schicht löschen', 'immo_api_entity_delete', jsonb_build_object('entity', 'meter_readings_immo', 'id', v_rd));
    -- nach dem Zeitraum bleibt Erfassen möglich
    PERFORM immo_save_reading(jsonb_build_object('register_id', v_reg, 'reading_date', '2027-03-31', 'value', 11500, 'reading_kind_code', 'read'));

    -- 4. Fachfunktionen auf die gesperrte Abrechnung
    PERFORM pg_temp.must_fail('berechnen', format('SELECT immo_settlement_calculate(%s, ''{}'')', v_s));
    PERFORM pg_temp.api_fail('berechnen über API', 'immo_api_calculate_settlement', jsonb_build_object('settlement_id', v_s));
    PERFORM pg_temp.api_fail('prüfen (Review)', 'immo_api_review_settlement', jsonb_build_object('settlement_id', v_s));
    PERFORM pg_temp.api_fail('Vorauszahlungsvorschlag anwenden', 'immo_api_get_prepayment_proposal', jsonb_build_object('settlement_id', v_s, 'apply', true));
    PERFORM pg_temp.api_fail('erneut festschreiben', 'immo_api_finalize_settlement', jsonb_build_object('settlement_id', v_s));
    PERFORM pg_temp.api_fail('neue Fassung ohne Begründung', 'immo_api_new_settlement_version', jsonb_build_object('settlement_id', v_s));
    PERFORM pg_temp.api_fail('stornieren ohne Begründung', 'immo_api_cancel_settlement', jsonb_build_object('settlement_id', v_s));
    PERFORM pg_temp.api_fail('Verspätung ohne Begründung entschuldigen', 'immo_api_excuse_settlement_deadline', jsonb_build_object('settlement_tenant_id', w -> 't1'));
    IF COALESCE(current_setting('oserp.allow_locked_write', true), '') = 'on' THEN INSERT INTO t_fail VALUES ('Sitzungsvariable', 'nach fehlgeschlagenen Fachaufrufen noch on'); END IF;

    -- 5. generische Schicht auf Kopf, Zeilen, Ergebnisse
    PERFORM pg_temp.api_fail('generisch: settlements ändern', 'immo_api_entity_save', jsonb_build_object('entity', 'settlements_immo', 'id', v_s, 'values', jsonb_build_object('note', 'x', 'status_code', 'draft')));
    PERFORM pg_temp.api_fail('generisch: settlements löschen', 'immo_api_entity_delete', jsonb_build_object('entity', 'settlements_immo', 'id', v_s));
    PERFORM pg_temp.api_fail('generisch: Mieterzeile ändern', 'immo_api_entity_save', jsonb_build_object('entity', 'settlement_tenants_immo', 'id', w -> 't1', 'values', jsonb_build_object('balance', 0, 'objection_until', '2030-01-01')));
    PERFORM pg_temp.api_fail('generisch: Kostenbeleg ändern', 'immo_api_entity_save', jsonb_build_object('entity', 'cost_items_immo', 'id', w -> 'cost_item', 'values', jsonb_build_object('amount_gross', 1)), 'IMMO_LOCKED');
    PERFORM pg_temp.api_fail('generisch: Kostenbeleg löschen', 'immo_api_entity_delete', jsonb_build_object('entity', 'cost_items_immo', 'id', w -> 'cost_item'), 'IMMO_LOCKED');
    PERFORM pg_temp.api_fail('generisch: Kostenbeleg neu im Zeitraum', 'immo_api_entity_save', jsonb_build_object('entity', 'cost_items_immo', 'values', jsonb_build_object('cost_type_code', 'property_tax',
          'billing_group_id', w -> 'group', 'title', 'N', 'period_from', '2026-02-01', 'period_to', '2026-02-28', 'amount_gross', 1, 'status_code', 'confirmed')), 'IMMO_LOCKED');
    FOR r IN SELECT x.t, x.pk FROM (VALUES ('settlement_lines_immo', 'id'), ('settlement_cost_totals_immo', 'id'), ('settlement_adjustments_immo', 'id'), ('settlement_calc_findings_immo', 'id'), ('settlement_prepayments_immo', 'id')) x(t, pk) LOOP
        EXECUTE format('SELECT id FROM %I WHERE %s LIMIT 1', r.t, CASE WHEN r.t IN ('settlement_prepayments_immo') THEN format('settlement_tenant_id = %s', w ->> 't1') ELSE format('settlement_id = %s', v_s) END) INTO v_sid;
        IF v_sid IS NOT NULL THEN
            PERFORM pg_temp.api_fail('generisch: ' || r.t || ' löschen', 'immo_api_entity_delete', jsonb_build_object('entity', r.t, 'id', v_sid));
        END IF;
        v_sid := NULL;
    END LOOP;
    -- Strukturänderung mit Stichtag im gesperrten Zeitraum: ohne ausdrückliche Bestätigung IMMO_LOCKED; die Vorschau warnt nur und schreibt nichts;
    -- mit Bestätigung (acknowledge_locked) ändert sich die Struktur, die festgeschriebene Abrechnung bleibt Zeile für Zeile gleich
    FOR r IN SELECT f.function_name AS fn FROM api_functions_immo f WHERE f.function_name LIKE 'immo\_api\_change\_%' AND f.active ORDER BY 1 LOOP
        IF r.fn = 'immo_api_change_owner' THEN CONTINUE; END IF;
        v_pl := pg_temp.g(w) || jsonb_build_object('effective_date', '2026-07-01');
        PERFORM pg_temp.api_fail('Strukturänderung ' || r.fn, r.fn, v_pl, 'IMMO_LOCKED');
        v := pg_temp.try(1119, r.fn, v_pl || '{"dry_run":true}', w);
        IF (v ->> 'status') = 'ok' AND (v ->> 'changed') = 'true' THEN INSERT INTO t_fail VALUES ('Strukturänderung (Vorschau) ' || r.fn, 'Vorschau ändert Daten'); END IF;
        IF (v ->> 'raw') = 'true' THEN INSERT INTO t_fail VALUES ('Strukturänderung (Vorschau) ' || r.fn, 'Rohfehler ' || (v ->> 'status')); END IF;
    END LOOP;
    PERFORM pg_temp.api_fail('Eigentümerwechsel im gesperrten Zeitraum', 'immo_api_change_owner', jsonb_build_object('building_id', w -> 'building', 'new_owner_id', w -> 'owner', 'effective_date', '2026-07-01'), 'IMMO_LOCKED');
    -- bestätigte Änderung im gesperrten Zeitraum: die Abrechnung selbst bleibt unverändert
    v_fp := md5((SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM settlements_immo t WHERE t.id = v_s)
             || (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM settlement_tenants_immo t WHERE t.settlement_id = v_s)
             || (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM settlement_lines_immo t WHERE t.settlement_id = v_s));
    BEGIN
        PERFORM immo_api('immo_api_change_unit_use', pg_temp.g(w) || jsonb_build_object('effective_date', '2026-07-01', 'acknowledge_locked', true, 'unit_type_code', 'apartment'), 1119);
        IF v_fp IS DISTINCT FROM md5((SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM settlements_immo t WHERE t.id = v_s)
             || (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM settlement_tenants_immo t WHERE t.settlement_id = v_s)
             || (SELECT string_agg(to_jsonb(t)::text, ',' ORDER BY t.id) FROM settlement_lines_immo t WHERE t.settlement_id = v_s)) THEN
            INSERT INTO t_fail VALUES ('bestätigte Strukturänderung', 'die festgeschriebene Abrechnung hat sich verändert');
        END IF;
        RAISE EXCEPTION 'IMMO_TEST_ROLLBACK';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM <> 'IMMO_TEST_ROLLBACK' THEN INSERT INTO t_fail VALUES ('bestätigte Strukturänderung', left(SQLERRM, 150)); END IF;
    END;
    -- nach dem Zeitraum erlaubt (Gegenprobe: die Sperre ist keine Totalsperre)
    v := immo_api('immo_api_change_unit_use', pg_temp.g(w) || jsonb_build_object('effective_date', '2027-06-01', 'dry_run', true, 'unit_type_code', 'apartment'), 1119);
    IF v ->> 'ok' IS DISTINCT FROM 'true' THEN INSERT INTO t_fail VALUES ('Gegenprobe', 'Strukturänderung nach dem gesperrten Zeitraum scheitert: ' || left(v::text, 150)); END IF;

    -- 6. geschlossene Periode
    v := immo_period_close((w ->> 'owner')::integer, DATE '2026-01-01', DATE '2026-12-31', 'year', false);
    IF v ->> 'ok' IS DISTINCT FROM 'true' THEN INSERT INTO t_fail VALUES ('Periode schließen', left(v::text, 200)); END IF;
    PERFORM pg_temp.must_fail('Sollstellung in geschlossener Periode', format($q$INSERT INTO charges_immo (contract_id, owner_id, building_id, charge_kind_code, period_from, period_to, due_date, gross_amount, status_code)
        SELECT c.contract_id, c.owner_id, c.building_id, c.charge_kind_code, DATE '2026-05-01', DATE '2026-05-31', DATE '2026-05-03', 1, c.status_code FROM charges_immo c WHERE c.contract_id = %s LIMIT 1$q$, w ->> 'c1'));
    PERFORM pg_temp.must_fail('Sollstellung ändern in geschlossener Periode', format('UPDATE charges_immo SET gross_amount = gross_amount + 1 WHERE contract_id = %s AND period_from = DATE ''2026-02-01''', w ->> 'c1'));
    PERFORM pg_temp.api_fail('Sollstellungen erzeugen in geschlossener Periode', 'immo_api_generate_charges', jsonb_build_object('owner_id', w -> 'owner', 'period_from', '2026-02-01', 'period_to', '2026-02-28'));
    PERFORM pg_temp.api_fail('Periode erneut schließen', 'immo_api_close_period', jsonb_build_object('owner_id', w -> 'owner', 'period_from', '2026-03-01', 'period_to', '2026-03-31', 'dry_run', false));

    -- 7. Sitzungsvariable nach allen erlaubten Schreibwegen
    v := immo_api('immo_api_new_settlement_version', jsonb_build_object('settlement_id', v_s, 'reason', 'Korrektur wegen Prüfung der Sperrvariable'), 1119);
    IF v ->> 'ok' IS DISTINCT FROM 'true' THEN INSERT INTO t_fail VALUES ('neue Fassung', left(v::text, 200)); END IF;
    IF COALESCE(current_setting('oserp.allow_locked_write', true), '') = 'on' THEN INSERT INTO t_fail VALUES ('Sitzungsvariable', 'nach neuer Fassung noch on'); END IF;
    PERFORM pg_temp.must_fail('alte Fassung nach Ersatz weiter gesperrt', format('UPDATE settlement_tenants_immo SET balance = balance + 1 WHERE settlement_id = %s', v_s), 'IMMO_LOCKED');
    -- Quelltext: jede Funktion, die die Sperrvariable einschaltet, schaltet sie auch wieder zurück (mindestens so oft)
    FOR r IN SELECT p.proname, (length(p.prosrc) - length(replace(p.prosrc, 'allow_locked_write'', ''on''', ''))) / length('allow_locked_write'', ''on''') AS n_on,
                    (length(p.prosrc) - length(replace(p.prosrc, 'allow_locked_write'', v_prev', ''))) / length('allow_locked_write'', v_prev')
                  + (length(p.prosrc) - length(replace(p.prosrc, 'allow_locked_write'', ''off''', ''))) / length('allow_locked_write'', ''off''') AS n_off
               FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.prosrc LIKE '%allow\_locked\_write'', ''on''%' LOOP
        IF r.n_off < r.n_on THEN INSERT INTO t_fail VALUES ('Sperrvariable ' || r.proname, format('%s mal eingeschaltet, nur %s mal zurückgesetzt', r.n_on, r.n_off)); END IF;
    END LOOP;

    -- Sperr-Trigger an allen Ergebnis-, Kosten- und Ablesetabellen vorhanden (auch dort, wo die Testwelt keine Zeilen hat)
    FOREACH v_t IN ARRAY v_tabs || ARRAY['settlements_immo', 'settlement_tenants_immo', 'cost_items_immo', 'meter_readings_immo'] LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_trigger tg WHERE tg.tgrelid = to_regclass(v_t) AND tg.tgname = 'trg_' || v_t || '_lock' AND NOT tg.tgisinternal) THEN
            INSERT INTO t_fail VALUES ('Trigger ' || v_t, 'Sperr-Trigger fehlt');
        END IF;
    END LOOP;
    SELECT count(*) INTO v_cnt FROM t_fail;
    IF v_cnt > 0 THEN RAISE EXCEPTION E'Sperren lückenhaft (% Befunde):\n%', v_cnt, (SELECT string_agg(label || ': ' || msg, E'\n') FROM t_fail); END IF;
    RAISE NOTICE 'OK 942.1 Sperren: Rohzugriff, Fachfunktionen, generische Schicht, Ablesungen, Belege, Strukturänderung, geschlossene Periode und Sperrvariable geprüft';
END $$;
ROLLBACK;
