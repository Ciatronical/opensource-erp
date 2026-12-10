-- 391-vp2-rechte-fremde-zeilen.sql: Gegenprüfung Paket 2, Rechtepfad: Ein Mitarbeiter mit Geltungsbereich nur auf Eigentümer A darf über Nutzlast-Kennungen
-- (Positionen, Kaution, Kündigung, Indexklausel, Umlage) keine Zeilen von Eigentümer B lesen oder ändern; Erinnerungen und Mietpotenzial zeigen nur den eigenen Bereich.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    EXECUTE p_sql;
    RAISE EXCEPTION 'Fehler erwartet, aber nicht aufgetreten: %', left(p_sql, 120);
EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE 'Fehler erwartet%' THEN RAISE; END IF;
    IF p_fragment IS NOT NULL AND SQLERRM NOT LIKE '%' || p_fragment || '%' THEN
        RAISE EXCEPTION 'falscher Fehler (erwartet %): %', p_fragment, SQLERRM;
    END IF;
END $f$;
DO $$
DECLARE
    v_pa integer; v_pb integer; v_oa integer; v_ob integer; v_ba integer; v_bb integer; v_ua integer; v_ub integer; v_ca integer; v_cb integer;
    v_ib integer; v_db integer; v_tb integer; v_kb integer; v_amt numeric; v_n integer; v jsonb;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_pa;
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_pb;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pa, 'Eigentümer A', DATE '2000-01-01') RETURNING id INTO v_oa;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pb, 'Eigentümer B', DATE '2000-01-01') RETURNING id INTO v_ob;
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('VP2-A', 'Haus A', 'apartment_building', DATE '2000-01-01') RETURNING id INTO v_ba;
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('VP2-B', 'Haus B', 'apartment_building', DATE '2000-01-01') RETURNING id INTO v_bb;
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_ba, 'A1', 'apartment', DATE '2000-01-01') RETURNING id INTO v_ua;
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_bb, 'B1', 'apartment', DATE '2000-01-01') RETURNING id INTO v_ub;
    INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (v_ua, 'living_area', 50, DATE '2000-01-01'), (v_ub, 'living_area', 50, DATE '2000-01-01');
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from) VALUES ('lease_residential', v_oa, 'active', DATE '2020-01-01') RETURNING id INTO v_ca;
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from) VALUES ('lease_residential', v_ob, 'active', DATE '2020-01-01') RETURNING id INTO v_cb;
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (v_ca, 'residential'), (v_cb, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_ca, v_ua, 'main', DATE '2020-01-01'), (v_cb, v_ub, 'main', DATE '2020-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, position_no, amount, interval_code, change_reason_code, valid_from, counts_as_net_cold_rent)
        VALUES (v_ca, 'net_cold_rent', 1, 400, 'monthly', 'contract', DATE '2020-01-01', true), (v_cb, 'net_cold_rent', 1, 500, 'monthly', 'contract', DATE '2020-01-01', true);
    SELECT id INTO v_ib FROM contract_items_immo WHERE contract_id = v_cb;
    INSERT INTO deposits_immo (contract_id, deposit_kind_code, amount_agreed, valid_from) VALUES (v_cb, 'cash', 1500, DATE '2020-01-01') RETURNING id INTO v_db;
    INSERT INTO terminations_immo (contract_id, side_code, termination_kind_code) VALUES (v_cb, 'lessee', 'ordinary') RETURNING id INTO v_tb;
    INSERT INTO lease_index_clauses_immo (contract_id, item_type_code, position_no, series_code, base_month, base_value, valid_from)
        VALUES (v_cb, 'net_cold_rent', 1, 'vpi_de_2020', DATE '2020-01-01', 100, DATE '2020-01-01') RETURNING id INTO v_kb;

    IF NOT EXISTS (SELECT 1 FROM user_scopes_immo) THEN PERFORM immo_user_scope_save(1119, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL); END IF;
    PERFORM immo_user_scope_save(1120, 'clerk', v_oa, NULL, NULL, DATE '2020-01-01', NULL);
    PERFORM set_config('oserp.employee_id', '1120', true);

    -- 1. fremde Position über die Kennung in der Nutzlast des eigenen Vertrags
    BEGIN
        PERFORM immo_api('immo_api_save_lease', jsonb_build_object('contract_id', v_ca, 'items', jsonb_build_array(jsonb_build_object('id', v_ib, 'item_type_code', 'net_cold_rent', 'position_no', 1, 'amount', 1, 'valid_from', '2020-01-01'))), 1120);
    EXCEPTION WHEN OTHERS THEN NULL; END;
    SELECT amount, contract_id INTO v_amt, v_n FROM contract_items_immo WHERE id = v_ib;
    IF v_amt <> 500 OR v_n <> v_cb THEN RAISE EXCEPTION 'fremde Position verändert: Betrag %, Vertrag % (erwartet 500, %)', v_amt, v_n, v_cb; END IF;
    -- 2. fremde Kaution über deposit.id
    BEGIN
        PERFORM immo_api('immo_api_save_lease', jsonb_build_object('contract_id', v_ca, 'deposit', jsonb_build_object('id', v_db, 'amount_agreed', 1)), 1120);
    EXCEPTION WHEN OTHERS THEN NULL; END;
    IF (SELECT amount_agreed FROM deposits_immo WHERE id = v_db) <> 1500 THEN RAISE EXCEPTION 'fremde Kaution verändert'; END IF;
    -- 3. fremde Kündigung: Vertrag der eigenen Seite, id der fremden
    BEGIN
        PERFORM immo_api('immo_api_save_termination', jsonb_build_object('contract_id', v_ca, 'id', v_tb, 'note', 'fremd'), 1120);
    EXCEPTION WHEN OTHERS THEN NULL; END;
    IF (SELECT note FROM terminations_immo WHERE id = v_tb) IS NOT NULL THEN RAISE EXCEPTION 'fremde Kündigung verändert'; END IF;
    -- 4. fremde Indexklausel beim Anlegen einer Erhöhung
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_create_rent_increase', '{"contract_id": %s, "increase_kind_code": "index", "lease_index_clause_id": %s}'::jsonb, 1120)$q$, v_ca, v_kb), 'IMMO_');
    -- 5. Erinnerungen und Potenzial: nur der eigene Bereich
    v := immo_api('immo_api_get_lease_reminders', '{}'::jsonb, 1120);
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'reminders') x WHERE (x ->> 'owner_id')::integer = v_ob) THEN RAISE EXCEPTION 'Erinnerungen zeigen fremden Eigentümer'; END IF;
    v := immo_api('immo_api_get_rent_potential', '{}'::jsonb, 1120);
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'items') x WHERE (x ->> 'owner_id')::integer = v_ob) THEN RAISE EXCEPTION 'Potenzial zeigt fremden Eigentümer'; END IF;
    -- 6. direkter Zugriff auf fremde Vorgänge
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_index_rent', '{"clause_id": %s}'::jsonb, 1120)$q$, v_kb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_deposit_status', '{"deposit_id": %s}'::jsonb, 1120)$q$, v_db), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_lease', '{"contract_id": %s}'::jsonb, 1120)$q$, v_cb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_rent_increase_options', '{"contract_id": %s}'::jsonb, 1120)$q$, v_cb), 'IMMO_FORBIDDEN');
    RAISE NOTICE 'OK 391-vp2-rechte-fremde-zeilen';
END $$;
ROLLBACK;
