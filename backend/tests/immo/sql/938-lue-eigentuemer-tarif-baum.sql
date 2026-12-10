-- 938-lue-eigentuemer-tarif-baum.sql: Lücken-Paket. saveOwner atomar, Tarifübersicht mit Preisen und Filtern, Fristenliste je Haus, Zählerbaum je Einheit und Grundstück.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.eq(p_name text, p_is anyelement, p_should anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS DISTINCT FROM p_should THEN RAISE EXCEPTION 'FAIL % : ist % soll %', p_name, p_is, p_should; END IF;
END $f$;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_code text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN EXECUTE p_sql; EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%' || p_code || '%' THEN RAISE EXCEPTION 'FAIL erwartet % , bekommen %', p_code, SQLERRM; END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'FAIL erwartet Fehler % , aber kein Fehler', p_code;
END $f$;
DO $$
DECLARE
    v jsonb; v_ids jsonb; v_owner integer; v_grp integer; v_u1 integer; v_u2 integer; v_c1 integer; v_c2 integer; v_s integer; v_t1 integer; v_t2 integer;
    v_f jsonb; v_o integer; v_p integer; v_n integer; v_cnt_p integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v := immo_setup_building($j${"tag":"T938","effective_from":"2024-01-01",
 "owner":{"name":"Muster Verwaltung Lücken","code":"T938-OWN"},
 "plot":{"name":"Grundstück Musterstrasse 1","street":"Musterstrasse 1","city":"Musterstadt","parcels":[{"parcel_no":"3/1","area_m2":500}]},
 "building":{"code":"T938-H1","name":"Haus Musterstrasse 1","building_type_code":"apartment_building","street":"Musterstrasse 1","city":"Musterstadt","year_built":1990,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"billing_area":60,"persons":2,
    "lease":{"contract_no":"T938-MV-1","valid_from":"2024-01-01","rent_net":500,"tenants":[{"name":"Mieter A"}],"prepayments":[{"settlement_kind":"operating_costs","amount":100}]}},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":40,"billing_area":40,"persons":1,
    "lease":{"contract_no":"T938-MV-2","valid_from":"2024-01-01","rent_net":350,"tenants":[{"name":"Mieter B"}],"prepayments":[{"settlement_kind":"operating_costs","amount":80}]}}
  ],
  "cost_types":["property_tax","chimney_sweep"]
 }}$j$::jsonb);
    IF (v ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Setup: %', v; END IF;
    v_ids := v -> 'ids';
    v_grp := (SELECT (jsonb_each_text(v_ids -> 'billing_groups')).value::integer LIMIT 1);
    v_owner := (v_ids ->> 'owner_id')::integer;
    v_u1 := (v_ids #>> '{units,W1}')::integer; v_u2 := (v_ids #>> '{units,W2}')::integer;
    v_c1 := (v_ids #>> '{contracts,W1}')::integer; v_c2 := (v_ids #>> '{contracts,W2}')::integer;


    -- A. Eigentümer in einem Aufruf
    SELECT count(*) INTO v_cnt_p FROM parties_immo;
    v := immo_owner_save(jsonb_build_object('name', 'Muster Beteiligung GmbH', 'party_kind', 'company', 'short_name', 'Muster Bet.', 'management_kind', 'own',
            'address', jsonb_build_object('street', 'Musterstrasse 3', 'zipcode', '12345', 'city', 'Musterstadt')));
    v_o := (v ->> 'owner_id')::integer; v_p := (v ->> 'party_id')::integer;
    IF v_o IS NULL OR v_p IS NULL THEN RAISE EXCEPTION 'owner_id oder party_id fehlt: %', v; END IF;
    PERFORM pg_temp.eq('Kurzname', (SELECT short_name FROM owners_immo WHERE id = v_o), 'Muster Bet.');
    PERFORM pg_temp.eq('Name angelegt', (SELECT count(*)::integer FROM party_names_immo WHERE party_id = v_p AND name = 'Muster Beteiligung GmbH'), 1);
    PERFORM pg_temp.eq('Anschrift angelegt', (SELECT count(*)::integer FROM party_addresses_immo WHERE party_id = v_p AND city = 'Musterstadt'), 1);
    -- vorhandene Person verwenden, aber nur einmal Eigentümer
    PERFORM pg_temp.expect_fail('SELECT immo_owner_save(jsonb_build_object(''party_id'', ' || v_p || '))', 'IMMO_');
    -- Fehler rollt alles zurück: unbekannte Personenart legt nichts an
    SELECT count(*) INTO v_n FROM parties_immo;
    PERFORM pg_temp.expect_fail('SELECT immo_owner_save(jsonb_build_object(''name'', ''X Test'', ''party_kind'', ''gibtsnicht''))', 'IMMO_PARAM');
    PERFORM pg_temp.eq('nichts zurückgeblieben', (SELECT count(*)::integer FROM parties_immo), v_n);
    RAISE NOTICE 'OK 938.A Eigentümer atomar';

    -- C. Tarifübersicht mit Filtern (ohne Lieferverträge leer, aber gültig)
    v := immo_tariff_overview(jsonb_build_object('unit_id', v_u1, 'plot_id', 0));
    IF NOT jsonb_exists(v, 'contracts') THEN RAISE EXCEPTION 'Tarifübersicht: %', v; END IF;
    PERFORM pg_temp.eq('Filter Einheit ohne Verträge', jsonb_array_length(v -> 'contracts'), 0);

    -- D. Fristenliste je Haus
    v := immo_settlement_deadline_overview(jsonb_build_object('owner_id', v_owner, 'building_id', 0, 'as_of', '2025-03-01', 'year', 2024));
    PERFORM pg_temp.eq('anderes Haus: leer', jsonb_array_length(v -> 'rows'), 0);
    v := immo_settlement_deadline_overview(jsonb_build_object('owner_id', v_owner, 'building_id', (v_ids #>> '{building_ids,0}')::integer, 'as_of', '2025-03-01', 'year', 2024));
    PERFORM pg_temp.eq('Haus: eine Zeile', jsonb_array_length(v -> 'rows'), 1);

    -- E. Zählerbaum je Einheit und Grundstück
    INSERT INTO meter_points_immo (code, name, medium_code, meter_class_code, point_kind_code, measure_mode_code, unit_code, unit_id, valid_from)
        VALUES ('T938-EL-W1', 'Strom Wohnung 1', 'electricity', 'electricity_unit', 'physical', 'cumulative', 'kwh', v_u1, '2024-01-01');
    v := immo_meter_tree_scope(v_u1, NULL, DATE '2024-06-01', NULL);
    PERFORM pg_temp.eq('Baum je Einheit', jsonb_array_length(v -> 'tree'), 1);
    v := immo_meter_tree_scope(NULL, 0, DATE '2024-06-01', NULL);
    PERFORM pg_temp.eq('Baum je Grundstück leer', jsonb_array_length(v -> 'tree'), 0);
    RAISE NOTICE 'OK 938.C-E Tarifübersicht, Fristenliste je Haus, Zählerbaum';
END $$;
ROLLBACK;
