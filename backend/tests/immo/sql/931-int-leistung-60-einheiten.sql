-- 931-int-leistung-60-einheiten.sql: Leistungsmessung der Abrechnung: 60 Einheiten, drei Jahre monatliche Ablesungen (61 Zähler), Abrechnung des dritten Jahres.
-- Grenze hier großzügig (10 Sekunden); die Messwerte stehen in den Meldungen. Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
DO $$
DECLARE
    v jsonb; v_units jsonb; v_um jsonb; v_ids jsonb; v_grp integer; v_s integer; v_t0 timestamptz; v_ms numeric; v_n integer; v_reg integer; v_cnt integer := 0; m record; k integer; v_main integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    SELECT jsonb_agg(jsonb_build_object('ref', 'U' || i, 'name', 'Einheit ' || i, 'unit_no', i::text, 'unit_type_code', 'apartment', 'living_area', 40 + (i % 7) * 5, 'billing_area', 40 + (i % 7) * 5, 'persons', 1 + i % 4,
        'lease', jsonb_build_object('contract_no', 'T931-MV-' || i, 'valid_from', '2024-01-01', 'rent_net', 400 + i, 'tenants', jsonb_build_array(jsonb_build_object('name', 'Mieter ' || i)),
                 'prepayments', jsonb_build_array(jsonb_build_object('settlement_kind', 'operating_costs', 'amount', 120)))) ORDER BY i),
           jsonb_agg(jsonb_build_object('unit', 'U' || i, 'key', 'T931-E-' || i, 'serial_no', 'T931-S-' || i, 'initial_reading', jsonb_build_object('date', '2023-12-31', 'value', 100)) ORDER BY i)
      INTO v_units, v_um FROM generate_series(1, 60) i;
    v := immo_setup_building(jsonb_build_object('tag', 'T931', 'effective_from', '2024-01-01',
        'owner', jsonb_build_object('name', 'Muster Leistung', 'code', 'T931-OWN'),
        'plot', jsonb_build_object('name', 'Grundstück Leistung', 'street', 'Leistungsallee 1', 'city', 'Musterstadt', 'parcels', jsonb_build_array(jsonb_build_object('parcel_no', '3/1', 'area_m2', 5000))),
        'building', jsonb_build_object('code', 'T931-H1', 'name', 'Haus Leistung', 'building_type_code', 'apartment_building', 'street', 'Leistungsallee 1', 'city', 'Musterstadt', 'year_built', 2000,
            'units', v_units,
            'media', jsonb_build_array(jsonb_build_object('medium', 'electricity', 'main', jsonb_build_object('key', 'T931-E-H', 'serial_no', 'T931-S-H', 'initial_reading', jsonb_build_object('date', '2023-12-31', 'value', 0)), 'unit_meters', v_um)),
            'cost_types', jsonb_build_array('property_tax', 'insurance_building', 'waste', 'lighting_common', 'chimney_sweep'))));
    IF (v ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Setup: %', left(v::text, 400); END IF;
    v_ids := v -> 'ids';
    v_grp := (SELECT (jsonb_each_text(v_ids -> 'billing_groups')).value::integer LIMIT 1);
    -- drei Jahre monatliche Ablesungen
    v_t0 := clock_timestamp();
    FOR m IN SELECT mp.code, (SELECT r.id FROM meter_registers_immo r JOIN meter_devices_immo d ON d.id = r.device_id WHERE d.meter_point_id = mp.id ORDER BY r.id LIMIT 1) AS reg
               FROM meter_points_immo mp WHERE mp.code LIKE 'T931-E-%' LOOP
        FOR k IN 1..36 LOOP
            PERFORM immo_save_reading(jsonb_build_object('register_id', m.reg, 'reading_date', (DATE '2023-12-31' + make_interval(months => k) + interval '0 day')::date, 'value', 100 + k * (20 + length(m.code)), 'reading_kind_code', 'read'));
            v_cnt := v_cnt + 1;
        END LOOP;
    END LOOP;
    RAISE NOTICE '931 Ablesungen angelegt: % in % ms', v_cnt, round(extract(milliseconds FROM clock_timestamp() - v_t0));
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code)
        SELECT ct, v_grp, ct || ' 2026', '2026-01-01', '2026-12-31', 5000 + length(ct) * 100, 'confirmed' FROM unnest(ARRAY['property_tax', 'insurance_building', 'waste', 'lighting_common', 'chimney_sweep']) ct;
    v := immo_settlement_create(jsonb_build_object('billing_group_id', v_grp, 'period_from', '2026-01-01', 'period_to', '2026-12-31', 'settlement_kind_code', 'operating_costs'));
    v_s := COALESCE((v ->> 'settlement_id')::integer, (v #>> '{settlement,id}')::integer, (v ->> 'id')::integer);
    v_t0 := clock_timestamp();
    v := immo_settlement_calculate(v_s, '{"as_of":"2027-01-20"}');
    v_ms := extract(milliseconds FROM clock_timestamp() - v_t0);
    SELECT count(*) INTO v_n FROM settlement_tenants_immo WHERE settlement_id = v_s;
    RAISE NOTICE 'OK 931 Berechnung % Mieter: % ms (Status %)', v_n, round(v_ms), v ->> 'status';
    IF v_n < 60 THEN RAISE EXCEPTION 'Mieterzeilen: %', v_n; END IF;
    IF v_ms > 10000 THEN RAISE EXCEPTION 'Berechnung zu langsam: % ms', v_ms; END IF;
    v_t0 := clock_timestamp();
    v := immo_settlement_forecast(jsonb_build_object('billing_group_id', v_grp, 'period_from', '2026-01-01', 'period_to', '2026-12-31', 'as_of', '2026-06-30'));
    RAISE NOTICE 'OK 931 Vorschau: % ms', round(extract(milliseconds FROM clock_timestamp() - v_t0));
END $$;
ROLLBACK;
