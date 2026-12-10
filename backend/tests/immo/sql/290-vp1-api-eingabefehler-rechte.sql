-- 290-vp1-api-eingabefehler-rechte.sql: Gegenprüfung Paket 1: jede p1-API-Aktion mit kaputten Nutzlasten (nur IMMO_-Fehler, nie Rohfehler)
-- und Rechtepfad: Mitarbeiter nur für Eigentümer A sieht und ändert nichts von Eigentümer B. Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF p_fragment IS NOT NULL AND position(p_fragment IN SQLERRM) = 0 THEN
            RAISE EXCEPTION 'Falsche Ablehnung: % (erwartet: %)', SQLERRM, p_fragment;
        END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
DO $$
DECLARE
    r record; pl jsonb; v_msg text; v_n int := 0;
    pls jsonb[] := ARRAY['{}','null','[]','"x"','5','{"meter_point_id":"abc"}','{"meter_point_id":1.5}','{"meter_point_id":[1]}','{"register_id":"x"}','{"register_id":{"a":1}}',
      '{"point_id":"x"}','{"date":"kein-datum"}','{"date":5}','{"from":"gestern","to":"morgen","meter_point_id":1}','{"from":"2024-01-01","to":"2023-01-01","meter_point_id":1}',
      '{"reading_date":"2024-13-45","meter_point_id":1,"value":1}','{"reading_date":"2024-01-01","meter_point_id":1,"value":"abc"}','{"reading_date":"2024-01-01","meter_point_id":1,"value":{"a":1}}',
      '{"readings":"x"}','{"readings":5}','{"readings":[1,"a",null,{"meter_point_id":"x"},[]]}','{"readings":[{"register_id":99999999}]}',
      '{"round_id":"x"}','{"round_id":-1}','{"round_id":99999999}','{"building_id":"x","key_date":"2024-01-01"}','{"building_id":1}','{"key_date":"kaputt","building_id":1}',
      '{"proposal_value_id":"x"}','{"proposal_value_id":99999999}','{"proposal_value_id":1,"overrides":"x"}','{"proposal_value_id":1,"overrides":5}','{"proposal_value_id":1,"reason":{"a":1}}',
      '{"scope":"x","id":1}','{"scope":null,"id":"abc"}','{"scope":"meter_point","id":"q"}','{"scope":"reading","id":99999999}','{"opts":"x","meter_point_id":1,"from":"2024-01-01","to":"2024-12-31"}',
      '{"opts":5,"register_id":1,"date":"2024-01-01"}','{"on":"x","meter_point_id":1}','{"building_id":99999999}','{"meter_point_id":99999999,"from":"2024-01-01","to":"2024-12-31"}',
      '{"meter_point_id":2147483648}','{"meter_point_id":-5,"reading_date":"2024-01-01","value":1}','{"value":1e400,"meter_point_id":1,"reading_date":"2024-01-01"}',
      '{"serial_no":5,"image_text":{"a":1}}','{"values":"x"}','{"values":[1,2]}','{"recognized_meter_no":[1],"round_id":1}']::jsonb[];
BEGIN
 FOR r IN SELECT function_name FROM api_functions_immo WHERE function_name LIKE 'immo\_api\_%' AND sort BETWEEN 1001 AND 1011 ORDER BY 1 LOOP
  FOREACH pl IN ARRAY pls LOOP
   v_n := v_n + 1;
   BEGIN
     PERFORM immo_api(r.function_name, pl, 1119);
   EXCEPTION WHEN OTHERS THEN
     v_msg := SQLERRM;
     IF v_msg NOT LIKE 'IMMO\_%' THEN RAISE EXCEPTION 'Rohfehler statt IMMO_-Fehler: % % -> [%] %', r.function_name, pl, SQLSTATE, left(v_msg,120); END IF;
   END;
  END LOOP;
 END LOOP;
 IF v_n < 500 THEN RAISE EXCEPTION 'Fuzz: nur % Aufrufe', v_n; END IF;
END $$;

-- Rechtepfad
DO $$
DECLARE
    v jsonb; v_pa integer; v_pb integer; v_oa integer; v_ob integer; v_ba integer; v_bb integer; v_e1 integer := 1119; v_e2 integer := 1120;
    v_mpa integer; v_mpb integer; v_rb bigint; v_rd integer;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_pa;
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_pb;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pa, 'Eigentümer A', DATE '2020-01-01') RETURNING id INTO v_oa;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pb, 'Eigentümer B', DATE '2020-01-01') RETURNING id INTO v_ob;
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('VP1-A', 'Haus A', 'apartment_building', DATE '2020-01-01') RETURNING id INTO v_ba;
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('VP1-B', 'Haus B', 'apartment_building', DATE '2020-01-01') RETURNING id INTO v_bb;
    -- Eigentümerbezug der Häuser ueber Besitzverhältnis: wie in 683 über immo_entity_scope
    PERFORM immo_user_scope_save(v_e1, 'admin', NULL, NULL, NULL, DATE '2020-01-01', NULL);
    PERFORM set_config('oserp.employee_id', v_e1::text, true);
    PERFORM immo_user_scope_save(v_e2, 'manager', NULL, NULL, v_ba, DATE '2020-01-01', NULL);
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from) VALUES ('Strom A', 'electricity', 'kwh', v_ba, DATE '2020-01-01') RETURNING id INTO v_mpa;
    INSERT INTO meter_points_immo (name, medium_code, unit_code, building_id, valid_from) VALUES ('Strom B', 'electricity', 'kwh', v_bb, DATE '2020-01-01') RETURNING id INTO v_mpb;
    v := immo_api('immo_api_save_reading', jsonb_build_object('meter_point_id', v_mpa, 'reading_date', '2024-01-01', 'value', 10), v_e2);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'eigene Ablesung: %', v; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_save_reading', '{"meter_point_id":%s,"reading_date":"2024-01-01","value":10}'::jsonb, 1120)$q$, v_mpb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_save_readings_batch', '{"readings":[{"meter_point_id":%s,"reading_date":"2024-01-01","value":10}]}'::jsonb, 1120)$q$, v_mpb), 'IMMO_FORBIDDEN');
    INSERT INTO meter_readings_immo (meter_point_id, reading_date, value) VALUES (v_mpb, DATE '2024-01-01', 5), (v_mpb, DATE '2024-12-31', 9);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_point_consumption', '{"meter_point_id":%s,"from":"2024-01-01","to":"2024-12-31"}'::jsonb, 1120)$q$, v_mpb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_meter_tree', '{"meter_point_id":%s}'::jsonb, 1120)$q$, v_mpb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_run_plausibility', '{"scope":"meter_point","id":%s}'::jsonb, 1120)$q$, v_mpb), 'IMMO_FORBIDDEN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_create_reading_round', '{"building_id":%s,"key_date":"2024-12-31"}'::jsonb, 1120)$q$, v_bb), 'IMMO_FORBIDDEN');
    v := immo_api('immo_api_get_point_consumption', jsonb_build_object('meter_point_id', v_mpb, 'from', '2024-01-01', 'to', '2024-12-31'), v_e1);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'Administrator: %', v; END IF;
    -- Messbaum ohne Bezug (nur Haus fremd) ist ebenfalls gesperrt
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_get_meter_tree', '{"building_id":%s}'::jsonb, 1120)$q$, v_bb), 'IMMO_FORBIDDEN');
    RAISE NOTICE 'OK 290-vp1-api-eingabefehler-rechte';
END $$;
ROLLBACK;
