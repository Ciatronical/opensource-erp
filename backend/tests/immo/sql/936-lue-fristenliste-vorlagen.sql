-- 936-lue-fristenliste-vorlagen.sql: Lücken-Paket. Eigentümerweite Fristenliste (auch Haus ohne Abrechnung) und Zählerklassen der Setup-Vorlagen.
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
    v_f jsonb; v_row jsonb; v_b integer; v_def jsonb; v_tpl record; v_n integer; v_dry jsonb;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v := immo_setup_building($j${"tag":"T936","effective_from":"2024-01-01",
 "owner":{"name":"Muster Verwaltung Lücken","code":"T936-OWN"},
 "plot":{"name":"Grundstück Musterstrasse 1","street":"Musterstrasse 1","city":"Musterstadt","parcels":[{"parcel_no":"3/1","area_m2":500}]},
 "building":{"code":"T936-H1","name":"Haus Musterstrasse 1","building_type_code":"apartment_building","street":"Musterstrasse 1","city":"Musterstadt","year_built":1990,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"billing_area":60,"persons":2,
    "lease":{"contract_no":"T936-MV-1","valid_from":"2024-01-01","rent_net":500,"tenants":[{"name":"Mieter A"}],"prepayments":[{"settlement_kind":"operating_costs","amount":100}]}},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":40,"billing_area":40,"persons":1,
    "lease":{"contract_no":"T936-MV-2","valid_from":"2024-01-01","rent_net":350,"tenants":[{"name":"Mieter B"}],"prepayments":[{"settlement_kind":"operating_costs","amount":80}]}}
  ],
  "cost_types":["property_tax","chimney_sweep"]
 }}$j$::jsonb);
    IF (v ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Setup: %', v; END IF;
    v_ids := v -> 'ids';
    v_grp := (SELECT (jsonb_each_text(v_ids -> 'billing_groups')).value::integer LIMIT 1);
    v_owner := (v_ids ->> 'owner_id')::integer;
    v_u1 := (v_ids #>> '{units,W1}')::integer; v_u2 := (v_ids #>> '{units,W2}')::integer;
    v_c1 := (v_ids #>> '{contracts,W1}')::integer; v_c2 := (v_ids #>> '{contracts,W2}')::integer;


    v_b := (v_ids #>> '{building_ids,0}')::integer;
    -- Haus ohne Abrechnung erscheint mit settlement_id null; Frist 12 Monate nach Jahresende
    v := immo_settlement_deadline_overview(jsonb_build_object('owner_id', v_owner, 'as_of', '2025-03-01', 'year', 2024));
    SELECT r INTO v_row FROM jsonb_array_elements(v -> 'rows') r WHERE (r ->> 'building_id')::integer = v_b;
    IF v_row IS NULL THEN RAISE EXCEPTION 'Haus ohne Abrechnung fehlt: %', left(v::text, 400); END IF;
    IF v_row -> 'settlement_id' <> 'null'::jsonb THEN RAISE EXCEPTION 'settlement_id soll null sein: %', v_row; END IF;
    PERFORM pg_temp.eq('Frist', v_row ->> 'deadline_on', '2025-12-31');
    PERFORM pg_temp.eq('Ampel grün', v_row ->> 'ampel', 'green');
    PERFORM pg_temp.eq('Zähler grün', (v -> 'counts' ->> 'green')::integer, 1);
    v := immo_settlement_deadline_overview(jsonb_build_object('owner_id', v_owner, 'as_of', '2025-12-15', 'year', 2024));
    PERFORM pg_temp.eq('Ampel rot kurz vor Frist', (SELECT r ->> 'ampel' FROM jsonb_array_elements(v -> 'rows') r WHERE (r ->> 'building_id')::integer = v_b), 'red');
    PERFORM pg_temp.eq('Tage', (SELECT (r ->> 'days_left')::integer FROM jsonb_array_elements(v -> 'rows') r WHERE (r ->> 'building_id')::integer = v_b), 16);
    -- mit importierter, zugestellter Abrechnung: erledigt
    v := immo_settlement_import_legacy(jsonb_build_object('billing_group_id', v_grp, 'period_from', '2024-01-01', 'period_to', '2024-12-31', 'source', 'Altsystem', 'delivered_on', '2025-05-02',
            'tenants', jsonb_build_array(jsonb_build_object('contract_id', v_c1, 'unit_id', v_u1, 'total_costs', 500.00, 'prepay_total', 600.00),
                                         jsonb_build_object('contract_id', v_c2, 'unit_id', v_u2, 'total_costs', 300.00, 'prepay_total', 400.00))));
    v := immo_settlement_deadline_overview(jsonb_build_object('owner_id', v_owner, 'as_of', '2025-12-15', 'year', 2024));
    SELECT r INTO v_row FROM jsonb_array_elements(v -> 'rows') r WHERE (r ->> 'building_id')::integer = v_b;
    PERFORM pg_temp.eq('Ampel erledigt', v_row ->> 'ampel', 'done');
    PERFORM pg_temp.eq('Mieter', (v_row ->> 'tenant_count')::integer, 2);
    PERFORM pg_temp.eq('zugestellt', (v_row ->> 'delivered_count')::integer, 2);
    IF v_row -> 'settlement_id' = 'null'::jsonb THEN RAISE EXCEPTION 'settlement_id fehlt'; END IF;
    RAISE NOTICE 'OK 936.1 Fristenliste mit und ohne Abrechnung';

    -- Vorlagen: kind ist eine gültige Verbrauchsklasse, Haus anlegen nimmt die Vorlage unverändert an
    FOR v_tpl IN SELECT t.code, x.definition FROM setup_templates_immo t, LATERAL (SELECT t.definition AS definition) x WHERE t.active AND t.mode_code = 'create_building' LOOP
        SELECT count(*) INTO v_n FROM jsonb_array_elements(COALESCE(v_tpl.definition -> 'more_meters', '[]'::jsonb)) m
         WHERE NOT EXISTS (SELECT 1 FROM meter_classes_immo c WHERE c.code = m ->> 'kind');
        IF v_n > 0 THEN RAISE EXCEPTION 'Vorlage %: kind ist keine Verbrauchsklasse', v_tpl.code; END IF;
    END LOOP;
    SELECT definition INTO v_def FROM setup_templates_immo WHERE code = 'mfh_gas';
    v_dry := immo_setup_building(jsonb_build_object('dry_run', true, 'tag', 'T936', 'effective_from', '2024-01-01',
        'owner', jsonb_build_object('name', 'Muster Verwaltung Vorlage', 'code', 'T936-OWN'),
        'building', jsonb_build_object('code', 'T936-H1', 'name', 'Haus Musterstrasse 2', 'building_type_code', 'apartment_building', 'street', 'Musterstrasse 2', 'city', 'Musterstadt',
                                       'units', jsonb_build_array(jsonb_build_object('ref', 'W1', 'name', 'Wohnung 1', 'unit_no', '1', 'unit_type_code', 'apartment', 'living_area', 50, 'billing_area', 50)),
                                       'more_meters', v_def -> 'more_meters')));
    IF (v_dry ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Vorlage wurde verworfen: %', left(v_dry::text, 500); END IF;
    RAISE NOTICE 'OK 936.2 Vorlage mit Zählerklasse wird angenommen';
END $$;
ROLLBACK;
