-- 680-vp5-nummernkreis-grenzen.sql: Gegenprüfung Paket 5, Nummernkreis über die Stellenzahl hinaus und Eingabefehler
-- Fund: lpad kürzte Laufnummern rechts ab (12345 wurde bei {N4} zu 1234) und vergab damit Nummern doppelt. Frei erfundene Daten.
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
    v_a text; v_b text; v_c text; v_d text;
BEGIN
    PERFORM immo_number_range_save('vp5_lauf', 'L{YYYY}-{N2}', 'yearly', NULL, 98, DATE '2026-01-01', 'Prüfkreis', NULL, 1);
    v_a := immo_next_number('vp5_lauf', NULL, NULL, NULL, NULL, DATE '2026-03-01');
    v_b := immo_next_number('vp5_lauf', NULL, NULL, NULL, NULL, DATE '2026-03-01');
    v_c := immo_next_number('vp5_lauf', NULL, NULL, NULL, NULL, DATE '2026-03-01');
    v_d := immo_next_number('vp5_lauf', NULL, NULL, NULL, NULL, DATE '2026-03-01');
    IF (v_a, v_b, v_c, v_d) IS DISTINCT FROM ('L2026-98', 'L2026-99', 'L2026-100', 'L2026-101') THEN
        RAISE EXCEPTION 'Nummern über die Stellenzahl hinaus: % % % %', v_a, v_b, v_c, v_d;
    END IF;
    -- keine Dublette in der Liste der vergebenen Nummern
    IF (SELECT count(*) - count(DISTINCT formatted) FROM issued_numbers_immo WHERE range_code = 'vp5_lauf') <> 0 THEN RAISE EXCEPTION 'Dublette in issued_numbers'; END IF;
    IF immo_number_preview('vp5_lauf', NULL, NULL, DATE '2026-03-01') <> 'L2026-102' THEN RAISE EXCEPTION 'Vorschau über die Stellenzahl'; END IF;

    -- Fehlerfälle ohne Rohfehler
    PERFORM pg_temp.expect_fail($q$SELECT immo_next_number('gibt_es_nicht', NULL, NULL, NULL, NULL, DATE '2026-03-01')$q$, 'IMMO_NUMBER_RANGE_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_next_number(NULL, NULL, NULL, NULL, NULL, DATE '2026-03-01')$q$, 'IMMO_NUMBER_RANGE_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_number_range_save('abc', NULL, 'yearly', NULL, 1, NULL)$q$, 'IMMO_PATTERN_INVALID');
    PERFORM pg_temp.expect_fail($q$SELECT immo_number_range_save('abc', 'X-{N4}', 'unbekannt', NULL, 1, NULL)$q$, 'IMMO_RESET_MODE_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_number_range_save('abc', 'X-{N4}', 'yearly', NULL, 1, NULL)$q$, 'IMMO_PATTERN_INVALID');   -- Jahr fehlt im Muster
    PERFORM pg_temp.expect_fail($q$SELECT immo_number_range_save('Gross Schrift', 'X-{N4}', 'never', NULL, 1, NULL)$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_void_number('vp5_lauf', 'L2026-98', '')$q$, 'IMMO_REASON_REQUIRED');
    PERFORM pg_temp.expect_fail($q$SELECT immo_void_number('vp5_lauf', 'L9999-1', 'Test')$q$, 'IMMO_NOT_FOUND');
    -- API-Eingabefehler: falsche Typen ergeben IMMO_PARAM statt eines PostgreSQL-Rohfehlers
    PERFORM pg_temp.expect_fail($q$SELECT immo_pj_int('{"a":"x"}'::jsonb, 'a')$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_pj_int('{"a":99999999999}'::jsonb, 'a')$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_pj_date('{"a":"2026-13-45"}'::jsonb, 'a')$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_pj_ts('{"a":"gestern"}'::jsonb, 'a')$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_pj_texts('{"a":"x"}'::jsonb, 'a')$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_pj_texts('{"a":[[1]]}'::jsonb, 'a')$q$, 'IMMO_PARAM');
    IF immo_pj_int('{"a":"7"}'::jsonb, 'a') <> 7 OR immo_pj_int('{"a":7.0}'::jsonb, 'a') <> 7 OR immo_pj_int('{}'::jsonb, 'a') IS NOT NULL
       OR immo_pj_int('{"a":""}'::jsonb, 'a') IS NOT NULL OR immo_pj_int('[]'::jsonb, 'a') IS NOT NULL THEN RAISE EXCEPTION 'pj_int Normalfall'; END IF;
    IF immo_pj_texts('{"a":["x",2,true]}'::jsonb, 'a') <> ARRAY['x', '2', 'true'] OR immo_pj_texts('{}'::jsonb, 'a') <> ARRAY[]::text[] THEN RAISE EXCEPTION 'pj_texts Normalfall'; END IF;
    RAISE NOTICE 'OK 680-vp5-nummernkreis-grenzen';
END
$$;
ROLLBACK;
