-- 287-setup-klaerungspunkte.sql: fehlende Angaben werden Klärungspunkte statt Annahmen; ausdrückliche Annahmen werden als Punkt mit Annahme geführt; Wiederholung doppelt nichts
-- Frei erfundene Daten ohne echte Namen, Adressen oder Kontonummern.
-- Frei erfundene Daten ohne echte Namen, Adressen oder Kontonummern.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.assert_eq(p_name text, p_actual anyelement, p_expected anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_actual IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'FAIL %: erwartet %, erhalten %', p_name, p_expected, p_actual; END IF;
END $f$;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN EXECUTE p_sql; EXCEPTION WHEN OTHERS THEN
        IF position(p_fragment IN SQLERRM) = 0 THEN RAISE EXCEPTION 'falsche Meldung: % (erwartet %)', SQLERRM, p_fragment; END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'kein Fehler, erwartet %', p_fragment;
END $f$;
-- Ablesung über den Messstellencode im Haus
CREATE FUNCTION pg_temp.rd(p_code text, p_date date, p_val numeric, p_kind text DEFAULT 'read') RETURNS void LANGUAGE plpgsql AS $f$
DECLARE v_reg integer;
BEGIN
    SELECT r.id INTO v_reg FROM meter_registers_immo r JOIN meter_devices_immo d ON d.id = r.device_id JOIN meter_points_immo m ON m.id = d.meter_point_id
     WHERE m.code = p_code AND d.valid_from <= p_date AND (d.valid_to IS NULL OR d.valid_to >= p_date) ORDER BY d.valid_from DESC, r.is_primary DESC, r.id LIMIT 1;
    IF v_reg IS NULL THEN RAISE EXCEPTION 'kein Register für %', p_code; END IF;
    PERFORM immo_save_reading(jsonb_build_object('register_id', v_reg, 'reading_date', p_date, 'value', p_val, 'reading_kind_code', p_kind));
END $f$;
CREATE FUNCTION pg_temp.pid(p_code text) RETURNS integer LANGUAGE sql AS $f$ SELECT id FROM meter_points_immo WHERE code = p_code ORDER BY id DESC LIMIT 1 $f$;
CREATE FUNCTION pg_temp.qty(p_code text, p_from date, p_to date) RETURNS numeric LANGUAGE sql AS $f$ SELECT (immo_point_consumption(pg_temp.pid(p_code), p_from, p_to) ->> 'quantity')::numeric $f$;

DO $$
DECLARE v jsonb; v_p jsonb; v_n integer; v_n2 integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v_p := $j$
{"tag":"T287","effective_from":"2024-01-01","owner":{"name":"Beispiel T287 GmbH","code":"T287-OWN"},
 "assumptions":[{"topic_code":"tenancy_status","text":"Wohnung gilt als vermietet","value":"let"}],
 "building":{"code":"T287-H1","name":"Haus T287","building_type_code":"apartment_building",
  "heating":{"heating_type_code":"gas_boiler"},
  "units":[{"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment"},
           {"ref":"G","name":"Laden","unit_no":"2","unit_type_code":"shop","usable_area":80}],
  "media":[{"medium":"electricity","main":{"key":"ELT-HAUPT","serial_no":"T287-E-H","initial_reading":{"date":"2023-12-31","value":10}},
            "unit_meters":[{"unit":"W1","key":"ELT-W1","serial_no":"T287-E-W1","initial_reading":{"date":"2023-12-31","value":5}}]}],
  "cost_types":["property_tax"]}}
$j$::jsonb;
    v := immo_setup_building(v_p);
    PERFORM pg_temp.assert_eq('ok', v ->> 'ok', 'true');
    -- Fläche fehlt: Klärungspunkt, der die Festschreibung sperrt
    PERFORM pg_temp.assert_eq('fläche fehlt', (SELECT blocks_finalize FROM clarifications_immo WHERE topic_code = 'area_basis' AND question LIKE '%Wohnung1 fehlt die Fläche%'), true);
    -- Umsatzsteuer-Option der Gewerbeeinheit offen
    PERFORM pg_temp.assert_eq('ust option', (SELECT count(*) FROM clarifications_immo WHERE topic_code = 'vat_option')::integer, 1);
    -- Verbrauchsanteil der Heizung nicht erfunden
    PERFORM pg_temp.assert_eq('heizanteil', (SELECT count(*) FROM clarifications_immo WHERE topic_code = 'heating_key' AND question LIKE '%Verbrauchsanteil%')::integer, 1);
    PERFORM pg_temp.assert_eq('keine heizkonfiguration mit erfundenem anteil', (SELECT count(*) FROM heating_configs_immo WHERE consumption_share_pct IS NOT NULL)::integer, 0);
    -- Rest ohne Träger: Klärungspunkt statt stiller Zuordnung
    PERFORM pg_temp.assert_eq('rest ungeklärt', (SELECT count(*) FROM clarifications_immo WHERE question ILIKE '%Rest%')::integer >= 1, true);
    -- ausdrücklich übergebene Annahme: Punkt mit Annahme
    PERFORM pg_temp.assert_eq('annahme text', (SELECT count(*) FROM clarifications_immo WHERE topic_code = 'tenancy_status' AND assumption_text IS NOT NULL)::integer >= 1, true);
    PERFORM pg_temp.assert_eq('annahme sperrt nicht', (SELECT bool_or(blocks_finalize) FROM clarifications_immo WHERE topic_code = 'tenancy_status' AND assumption_text IS NOT NULL), false);
    PERFORM pg_temp.assert_eq('ohne annahme offen', (SELECT count(*) FROM clarifications_immo WHERE topic_code = 'area_basis' AND assumption_text IS NOT NULL)::integer, 0);
    PERFORM pg_temp.assert_eq('ergebnis führt punkte', jsonb_array_length(v #> '{open_points,clarifications}') >= 4, true);
    PERFORM pg_temp.assert_eq('weiter bei klärung', v ->> 'next_step', 'clarifications');
    -- Wiederholung: keine doppelten Fragen
    v_n := (SELECT count(*) FROM clarifications_immo);
    PERFORM immo_setup_building(v_p);
    v_n2 := (SELECT count(*) FROM clarifications_immo);
    PERFORM pg_temp.assert_eq('keine doppelten fragen', v_n2, v_n);
    -- Ausdrückliche Angabe beseitigt die Frage nicht rückwirkend, legt aber keine neue an: Fläche nachgereicht
    v := immo_setup_building(jsonb_set(v_p, '{building,units,0,living_area}', '55'::jsonb));
    PERFORM pg_temp.assert_eq('fläche nachgereicht', (SELECT count(*) FROM unit_metrics_immo WHERE metric_type_code = 'living_area' AND value = 55)::integer, 1);
    RAISE NOTICE 'OK 287-setup-klaerungspunkte';
END $$;
ROLLBACK;
