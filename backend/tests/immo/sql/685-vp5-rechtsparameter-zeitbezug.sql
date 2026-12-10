-- 685-vp5-rechtsparameter-zeitbezug.sql: Gegenprüfung Paket 5, Rechtsparameter mit Stichtag: vor/nach Änderung, Lücke, Überlappung, Mandantenzeile, Eigentümer, Eingabefehler
-- Frei erfundene Gebiete und Werte (Testland DE-VP5).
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
    v jsonb; v_party integer; v_o1 integer; v_o2 integer;
BEGIN
    INSERT INTO regions_immo (code, name, region_type_code, parent_code) VALUES ('DE-VP5', 'Testland VP5', 'state', 'DE'), ('DE-VP5-G', 'Testgemeinde VP5', 'municipality', 'DE-VP5');
    -- Landeswerte mit Zeitbezug: 2024 bis 2025-06-30 = 16, ab 2025-07-01 = 17 (Stichtage an den Rändern), danach Lücke im Gemeindewert
    INSERT INTO legal_params_immo (param_type_code, region_code, value_numeric, valid_from, valid_to, status_code, is_system, verified_on)
        VALUES ('immo.558.cap_pct', 'DE-VP5', 16, DATE '2024-01-01', DATE '2025-06-30', 'verified', true, CURRENT_DATE),
               ('immo.558.cap_pct', 'DE-VP5', 17, DATE '2025-07-01', NULL, 'verified', true, CURRENT_DATE);
    IF (immo_legal_param('immo.558.cap_pct', 'DE-VP5', DATE '2025-06-30') ->> 'value_numeric')::numeric <> 16 THEN RAISE EXCEPTION 'letzter Tag alter Wert'; END IF;
    IF (immo_legal_param('immo.558.cap_pct', 'DE-VP5', DATE '2025-07-01') ->> 'value_numeric')::numeric <> 17 THEN RAISE EXCEPTION 'erster Tag neuer Wert'; END IF;
    IF (immo_legal_param('immo.558.cap_pct', 'DE-VP5', DATE '2024-01-01') ->> 'value_numeric')::numeric <> 16 THEN RAISE EXCEPTION 'erster Tag'; END IF;
    -- vor dem ersten Landeswert gilt der Bundeswert (Vererbung), nicht ein Fehler
    v := immo_legal_param('immo.558.cap_pct', 'DE-VP5', DATE '2023-12-31');
    IF v ->> 'region_code' <> 'DE' OR (v ->> 'value_numeric')::numeric <> 20 THEN RAISE EXCEPTION 'Rückfall auf Bund: %', v; END IF;
    -- Gemeindewert mit Lücke: nur 2025; 2026 fällt auf das Land zurück
    INSERT INTO legal_params_immo (param_type_code, region_code, value_numeric, valid_from, valid_to, status_code, is_system, verified_on)
        VALUES ('immo.558.cap_pct', 'DE-VP5-G', 15, DATE '2025-01-01', DATE '2025-12-31', 'verified', true, CURRENT_DATE);
    IF (immo_legal_param('immo.558.cap_pct', 'DE-VP5-G', DATE '2025-12-31') ->> 'value_numeric')::numeric <> 15 THEN RAISE EXCEPTION 'Gemeinde im Zeitraum'; END IF;
    v := immo_legal_param('immo.558.cap_pct', 'DE-VP5-G', DATE '2026-01-01');
    IF v ->> 'region_code' <> 'DE-VP5' OR (v ->> 'value_numeric')::numeric <> 17 THEN RAISE EXCEPTION 'Lücke: %', v; END IF;
    -- zwei überlappende Zeilen derselben Region (gleicher Beginn verhindert der eindeutige Index): die mit dem jüngeren Beginn gewinnt; immer genau eine Antwort
    INSERT INTO legal_params_immo (param_type_code, region_code, value_numeric, valid_from, valid_to, status_code, is_system, verified_on)
        VALUES ('immo.558.cap_pct', 'DE-VP5', 18, DATE '2025-09-01', NULL, 'verified', true, CURRENT_DATE),
               ('immo.558.cap_pct', 'DE-VP5', 19, DATE '2025-09-15', NULL, 'verified', true, CURRENT_DATE);
    v := immo_legal_param('immo.558.cap_pct', 'DE-VP5', DATE '2025-10-01');
    IF (v ->> 'value_numeric')::numeric <> 19 THEN RAISE EXCEPTION 'Überlappung: %', v; END IF;
    IF (immo_legal_param('immo.558.cap_pct', 'DE-VP5', DATE '2025-09-10') ->> 'value_numeric')::numeric <> 18 THEN RAISE EXCEPTION 'Überlappung: Stichtag zwischen den Beginnen'; END IF;
    -- veralteter Wert gilt nie, auch nicht als Rückfall in der Zeit
    INSERT INTO legal_params_immo (param_type_code, region_code, value_numeric, valid_from, status_code, is_system, verified_on) VALUES ('immo.558.cap_pct', 'DE-VP5', 99, DATE '2030-01-01', 'outdated', true, CURRENT_DATE);
    IF (immo_legal_param('immo.558.cap_pct', 'DE-VP5', DATE '2031-01-01') ->> 'value_numeric')::numeric <> 19 THEN RAISE EXCEPTION 'veralteter Wert verwendet'; END IF;

    -- Mandantenüberschreibung: Eigentümerzeile nur für den Eigentümer, allgemeine Mandantenzeile für alle, Systemzeile bleibt unberührt
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_party;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_party, 'Beispiel Eins', DATE '2020-01-01') RETURNING id INTO v_o1;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_party, 'Beispiel Zwei', DATE '2020-01-01') RETURNING id INTO v_o2;
    PERFORM immo_legal_param_override('immo.558.cap_pct', 'DE-VP5', '12'::jsonb, DATE '2026-01-01', v_o1, 'Vertraglich niedrigere Grenze für Eigentümer Eins');
    IF (immo_legal_param('immo.558.cap_pct', 'DE-VP5', DATE '2026-02-01', '', v_o1) ->> 'value_numeric')::numeric <> 12 THEN RAISE EXCEPTION 'Eigentümerzeile gilt nicht'; END IF;
    IF (immo_legal_param('immo.558.cap_pct', 'DE-VP5', DATE '2026-02-01', '', v_o2) ->> 'value_numeric')::numeric <> 19 THEN RAISE EXCEPTION 'Eigentümerzeile gilt für fremden Eigentümer'; END IF;
    IF (immo_legal_param('immo.558.cap_pct', 'DE-VP5', DATE '2026-02-01') ->> 'value_numeric')::numeric <> 19 THEN RAISE EXCEPTION 'Eigentümerzeile gilt ohne Eigentümer'; END IF;
    IF (immo_legal_param('immo.558.cap_pct', 'DE-VP5', DATE '2025-12-31', '', v_o1) ->> 'value_numeric')::numeric <> 19 THEN RAISE EXCEPTION 'Überschreibung wirkt vor ihrem Beginn'; END IF;
    PERFORM immo_legal_param_override('immo.558.cap_pct', 'DE-VP5', '14'::jsonb, DATE '2026-03-01', NULL, 'Mandantenweite Regel, siehe Gesellschafterbeschluss');
    v := immo_legal_param('immo.558.cap_pct', 'DE-VP5', DATE '2026-03-15');
    IF (v ->> 'value_numeric')::numeric <> 14 OR NOT (v ->> 'is_override')::boolean THEN RAISE EXCEPTION 'Mandantenzeile gewinnt nicht: %', v; END IF;
    IF (SELECT count(*) FROM legal_params_immo WHERE param_type_code = 'immo.558.cap_pct' AND region_code = 'DE-VP5' AND is_system AND value_numeric IN (16, 17, 18, 19)) <> 4 THEN RAISE EXCEPTION 'Systemzeilen verändert'; END IF;
    -- spätere Überschreibung beendet die frühere am Vortag
    PERFORM immo_legal_param_override('immo.558.cap_pct', 'DE-VP5', '13'::jsonb, DATE '2026-06-01', NULL, 'Neue Regel ab Juni, siehe Beschluss');
    IF (immo_legal_param('immo.558.cap_pct', 'DE-VP5', DATE '2026-05-31') ->> 'value_numeric')::numeric <> 14 OR (immo_legal_param('immo.558.cap_pct', 'DE-VP5', DATE '2026-06-01') ->> 'value_numeric')::numeric <> 13 THEN RAISE EXCEPTION 'Überschreibung mit Zeitbezug'; END IF;

    -- Fehlerfälle
    PERFORM pg_temp.expect_fail($q$SELECT immo_legal_param('gibt.es.nicht', 'DE', DATE '2026-01-01')$q$, 'IMMO_LEGAL_PARAM_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_legal_param(NULL, 'DE', DATE '2026-01-01')$q$, 'IMMO_LEGAL_PARAM_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_legal_param('immo.558.cap_pct', 'XX-GIBTS-NICHT', DATE '2026-01-01')$q$, 'IMMO_REGION_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_legal_num('immo.558.cap_pct', 'XX-GIBTS-NICHT')$q$, 'IMMO_REGION_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_legal_param_override('rent.comparative_rent_years', 'DE', '1000'::jsonb, DATE '2026-01-01', NULL, 'Wert weit außerhalb jeder Grenze')$q$, 'IMMO_PARAM_RANGE');
    PERFORM pg_temp.expect_fail($q$SELECT immo_legal_param_override('immo.558.cap_pct', 'DE', 'null'::jsonb, DATE '2026-01-01', NULL, 'Wert fehlt, Begründung ist da')$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_legal_param_override('immo.558.cap_pct', 'DE', NULL, DATE '2026-01-01', NULL, 'Wert fehlt, Begründung ist da')$q$, 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail($q$SELECT immo_legal_param_override('immo.558.cap_pct', 'DE', '15'::jsonb, DATE '2026-01-01', NULL, NULL)$q$, 'IMMO_REASON_REQUIRED');
    PERFORM pg_temp.expect_fail($q$SELECT immo_legal_param_override('immo.558.cap_pct', 'DE', '15'::jsonb, DATE '2026-01-01', 99999999, 'Eigentümer gibt es nicht wirklich')$q$, 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail($q$SELECT immo_legal_param_override('gibt.es.nicht', 'DE', '15'::jsonb, DATE '2026-01-01', NULL, 'Parameter gibt es nicht wirklich')$q$, 'IMMO_LEGAL_PARAM_UNKNOWN');
    -- NULL-Stichtag und NULL-Gebiet gelten als heute und Bund
    IF immo_legal_param('immo.558.cap_pct', NULL::text, NULL::date) IS NULL OR (immo_legal_param('immo.558.cap_pct', NULL::text, NULL::date) ->> 'region_code') <> 'DE' THEN RAISE EXCEPTION 'NULL-Eingaben'; END IF;
    RAISE NOTICE 'OK 685-vp5-rechtsparameter-zeitbezug';
END
$$;
ROLLBACK;
