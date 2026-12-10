-- 601-plattform-rechtsparameter.sql: Paket 5, Rechtsparameter (immo_legal_param mit Vererbung, Überschreibung, Prüffälligkeit)
-- Erfundene Gebiete (DE-TST-...), keine realen Personen. Läuft in BEGIN ... ROLLBACK.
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
    v jsonb;
    v_owner integer;
    v_party integer;
    v_id integer;
    v_n integer;
BEGIN
    -- Gebietskette Gemeinde -> Kreis -> Land -> Bund
    INSERT INTO regions_immo (code, name, region_type_code, parent_code) VALUES ('DE-TST', 'Testland', 'state', 'DE');
    INSERT INTO regions_immo (code, name, region_type_code, parent_code) VALUES ('DE-TST-K1', 'Testkreis', 'district', 'DE-TST');
    INSERT INTO regions_immo (code, name, region_type_code, parent_code) VALUES ('DE-TST-K1-G1', 'Testgemeinde', 'municipality', 'DE-TST-K1');
    INSERT INTO regions_immo (code, name, region_type_code, parent_code) VALUES ('DE-TST-K1-G2', 'Nachbargemeinde', 'municipality', 'DE-TST-K1');

    -- Normalfall: Bundeswert, Quelle und Status in der Rückgabe
    v := immo_legal_param('immo.558.cap_pct', 'DE', DATE '2026-03-01');
    IF NOT (v ->> 'found')::boolean OR (v ->> 'value_numeric')::numeric <> 20 OR v ->> 'region_code' <> 'DE' OR (v ->> 'is_override')::boolean THEN
        RAISE EXCEPTION 'Bundeswert falsch: %', v;
    END IF;
    IF v ->> 'status_code' IS NULL OR v ->> 'legal_ref' IS NULL OR (v ->> 'param_id') IS NULL OR v -> 'value' <> to_jsonb(20) THEN
        RAISE EXCEPTION 'Rückgabevarianten fehlen: %', v;
    END IF;
    -- Vererbung: Land und Gemeinde sehen den Bundeswert
    v := immo_legal_param('immo.558.cap_pct', 'DE-TST-K1-G1', DATE '2026-03-01');
    IF v ->> 'region_code' <> 'DE' OR (v ->> 'value_numeric')::numeric <> 20 THEN RAISE EXCEPTION 'Vererbung bis Bund falsch: %', v; END IF;

    -- Gemeindetyp: nur mit Gemeindewert; Gemeinde vor Kreis vor Land
    INSERT INTO legal_params_immo (param_type_code, region_code, value_numeric, valid_from, status_code, is_system, legal_ref, verified_on)
        VALUES ('immo.558.cap_pct', 'DE-TST', 18, DATE '2025-01-01', 'verified', true, 'Testverordnung Land', CURRENT_DATE);
    INSERT INTO legal_params_immo (param_type_code, region_code, value_numeric, valid_from, status_code, is_system, verified_on)
        VALUES ('immo.558.cap_pct', 'DE-TST-K1', 17, DATE '2026-01-01', 'verified', true, CURRENT_DATE);
    INSERT INTO legal_params_immo (param_type_code, region_code, value_numeric, valid_from, status_code, is_system, verified_on)
        VALUES ('immo.558.cap_pct', 'DE-TST-K1-G1', 15, DATE '2026-01-01', 'verified', true, CURRENT_DATE);
    v := immo_legal_param('immo.558.cap_pct', 'DE-TST-K1-G1', DATE '2026-03-01');
    IF (v ->> 'value_numeric')::numeric <> 15 OR v ->> 'region_level' <> 'municipality' THEN RAISE EXCEPTION 'Gemeinde gewinnt nicht: %', v; END IF;
    v := immo_legal_param('immo.558.cap_pct', 'DE-TST-K1-G2', DATE '2026-03-01');
    IF (v ->> 'value_numeric')::numeric <> 17 OR v ->> 'region_level' <> 'district' THEN RAISE EXCEPTION 'Kreis gewinnt nicht: %', v; END IF;
    v := immo_legal_param('immo.558.cap_pct', 'DE-TST', DATE '2026-03-01');
    IF (v ->> 'value_numeric')::numeric <> 18 THEN RAISE EXCEPTION 'Land gewinnt nicht: %', v; END IF;
    -- Stichtag vor dem Beginn der Gemeindeverordnung: Kreis (ab 2026) greift ebenfalls nicht, Land ab 2025
    v := immo_legal_param('immo.558.cap_pct', 'DE-TST-K1-G1', DATE '2025-06-30');
    IF (v ->> 'value_numeric')::numeric <> 18 THEN RAISE EXCEPTION 'Stichtag vor Gemeindewert: %', v; END IF;
    v := immo_legal_param('immo.558.cap_pct', 'DE-TST-K1-G1', DATE '2024-06-30');
    IF (v ->> 'value_numeric')::numeric <> 20 THEN RAISE EXCEPTION 'Stichtag vor Landeswert: %', v; END IF;
    -- Fassung des Dokuments 99 (Schlüssel, Stichtag, Gebiet)
    v := immo_legal_param('immo.558.cap_pct', DATE '2026-03-01', 'DE-TST-K1-G1');
    IF (v ->> 'value_numeric')::numeric <> 15 THEN RAISE EXCEPTION 'Fassung 99 falsch: %', v; END IF;
    -- Wrapper
    IF immo_legal_num('immo.558.cap_pct', 'DE-TST-K1-G1', DATE '2026-03-01') <> 15 THEN RAISE EXCEPTION 'immo_legal_num'; END IF;

    -- Gemeindetyp ohne Gemeindewert: found=false, nie raten
    v := immo_legal_param('immo.558.cap_pct.municipality', 'DE-TST-K1-G1', DATE '2026-03-01');
    IF (v ->> 'found')::boolean THEN RAISE EXCEPTION 'Kein Wert erwartet: %', v; END IF;
    INSERT INTO legal_params_immo (param_type_code, region_code, value_numeric, valid_from, status_code, is_system, verified_on, legal_ref, source_name)
        VALUES ('immo.558.cap_pct.municipality', 'DE-TST-K1-G1', 15, DATE '2026-01-01', 'verified', true, CURRENT_DATE, 'Testverordnung', 'Testquelle');
    v := immo_legal_param('immo.558.cap_pct.municipality', 'DE-TST-K1-G1', DATE '2026-03-01');
    IF NOT (v ->> 'found')::boolean OR (v ->> 'value_numeric')::numeric <> 15 OR v ->> 'source_name' <> 'Testquelle' THEN RAISE EXCEPTION 'Gemeindewert: %', v; END IF;
    v := immo_legal_param('immo.558.cap_pct.municipality', 'DE-TST-K1-G1', DATE '2024-03-01');
    IF (v ->> 'found')::boolean THEN RAISE EXCEPTION 'Vor Beginn kein Gemeindewert erwartet'; END IF;
    v := immo_legal_param('immo.558.cap_pct.municipality', 'DE-TST-K1-G2', DATE '2026-03-01');
    IF (v ->> 'found')::boolean THEN RAISE EXCEPTION 'Nachbargemeinde hat keinen Gemeindewert'; END IF;

    -- Fehlerfälle
    PERFORM pg_temp.expect_fail($q$SELECT immo_legal_param('gibt.es.nicht', 'DE', CURRENT_DATE)$q$, 'IMMO_LEGAL_PARAM_UNKNOWN');
    PERFORM pg_temp.expect_fail($q$SELECT immo_legal_param('immo.558.cap_pct', 'XX-GIBT-ES-NICHT', CURRENT_DATE)$q$, 'IMMO_REGION_UNKNOWN');

    -- Status: outdated nie, draft nur mit Einstellung und Aufrufer-Wunsch
    INSERT INTO legal_params_immo (param_type_code, region_code, value_numeric, valid_from, status_code, is_system, verified_on)
        VALUES ('immo.558.cap_pct', 'DE', 11, DATE '2027-01-01', 'draft', true, CURRENT_DATE);
    INSERT INTO legal_params_immo (param_type_code, region_code, value_numeric, valid_from, status_code, is_system, verified_on)
        VALUES ('immo.558.cap_pct', 'DE', 12, DATE '2027-06-01', 'outdated', true, CURRENT_DATE);
    v := immo_legal_param('immo.558.cap_pct', 'DE', DATE '2027-07-01', '', NULL, true);
    IF (v ->> 'value_numeric')::numeric <> 20 THEN RAISE EXCEPTION 'Entwurf ohne Einstellung verwendet: %', v; END IF;
    PERFORM immo_setting_set('legal_params_use_draft', 'true', NULL, NULL, DATE '2026-12-09', 'Vorschau der Reform in der Testumgebung');
    v := immo_legal_param('immo.558.cap_pct', 'DE', DATE '2027-07-01', '', NULL, true);
    IF (v ->> 'value_numeric')::numeric <> 11 OR NOT (v ->> 'is_draft')::boolean THEN RAISE EXCEPTION 'Entwurf in der Vorschau fehlt: %', v; END IF;
    v := immo_legal_param('immo.558.cap_pct', 'DE', DATE '2027-07-01');
    IF (v ->> 'value_numeric')::numeric <> 20 THEN RAISE EXCEPTION 'Entwurf ohne Aufrufer-Wunsch verwendet: %', v; END IF;

    -- needs_review: to_verify und verified_on leer bzw. überfällig
    INSERT INTO legal_params_immo (param_type_code, region_code, param_key, value_numeric, valid_from, status_code, is_system, verified_on)
        VALUES ('immo.558.cap_years', 'DE-TST', '', 3, DATE '2020-01-01', 'verified', true, CURRENT_DATE - 800);
    v := immo_legal_param('immo.558.cap_years', 'DE-TST', DATE '2026-03-01');
    IF NOT (v ->> 'needs_review')::boolean THEN RAISE EXCEPTION 'Überfällige Prüfung nicht erkannt: %', v; END IF;
    v := immo_legal_param('immo.558.cap_pct', 'DE-TST-K1-G1', DATE '2026-03-01');
    IF (v ->> 'needs_review')::boolean THEN RAISE EXCEPTION 'Frisch geprüft, aber needs_review: %', v; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(immo_legal_review_due(CURRENT_DATE)) d WHERE d ->> 'key' = 'immo.558.cap_years' AND d ->> 'region_code' = 'DE-TST' AND d ->> 'reason' = 'overdue') THEN
        RAISE EXCEPTION 'getLegalReviewDue ohne überfälligen Parameter';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(immo_legal_review_due(CURRENT_DATE)) d WHERE d ->> 'key' = 'immo.558.cap_pct' AND d ->> 'region_code' = 'DE-TST-K1-G1') THEN
        RAISE EXCEPTION 'Frisch geprüfter Parameter fälschlich fällig';
    END IF;

    -- Rückfallwert des Typs bei fehlender Zeile
    UPDATE legal_param_types_immo SET default_value = '7' WHERE code = 'immo.558.wait_months';
    DELETE FROM legal_params_immo WHERE param_type_code = 'immo.558.wait_months';
    v := immo_legal_param('immo.558.wait_months', 'DE', DATE '2026-03-01');
    IF (v ->> 'found')::boolean OR NOT (v ->> 'from_default')::boolean OR (v ->> 'value_numeric')::numeric <> 7 THEN RAISE EXCEPTION 'Rückfallwert: %', v; END IF;

    -- Mandanten-Überschreibung mit Begründung
    SELECT id INTO v_party FROM parties_immo LIMIT 1;
    IF v_party IS NULL THEN INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_party; END IF;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_party, 'Testverwaltung', DATE '2020-01-01') RETURNING id INTO v_owner;
    PERFORM pg_temp.expect_fail($q$SELECT immo_legal_param_override('immo.558.cap_pct', 'DE', '16'::jsonb, DATE '2026-01-01', NULL, '')$q$, 'IMMO_REASON_REQUIRED');
    PERFORM pg_temp.expect_fail($q$SELECT immo_legal_param_override('immo.558.cap_pct', 'DE', '"abc"'::jsonb, DATE '2026-01-01', NULL, 'Vertraglich so vereinbart')$q$, 'IMMO_PARAM');
    v := immo_legal_param_override('immo.558.cap_pct', 'DE-TST-K1-G1', '14'::jsonb, DATE '2026-02-01', NULL, 'Vertraglich niedrigere Grenze vereinbart');
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'Überschreibung: %', v; END IF;
    v := immo_legal_param('immo.558.cap_pct', 'DE-TST-K1-G1', DATE '2026-03-01');
    IF (v ->> 'value_numeric')::numeric <> 14 OR NOT (v ->> 'is_override')::boolean OR v ->> 'region_code' <> 'DE-TST-K1-G1' THEN RAISE EXCEPTION 'Mandantenzeile gewinnt nicht: %', v; END IF;
    -- die Systemzeile bleibt unberührt
    IF (SELECT value_numeric FROM legal_params_immo WHERE param_type_code = 'immo.558.cap_pct' AND region_code = 'DE-TST-K1-G1' AND is_system) <> 15 THEN RAISE EXCEPTION 'Systemzeile verändert'; END IF;
    -- vor dem Stichtag der Überschreibung gilt weiter der Systemwert
    v := immo_legal_param('immo.558.cap_pct', 'DE-TST-K1-G1', DATE '2026-01-15');
    IF (v ->> 'value_numeric')::numeric <> 15 THEN RAISE EXCEPTION 'Systemwert vor Überschreibung: %', v; END IF;
    -- Eigentümerzeile vor Mandantenzeile
    PERFORM immo_legal_param_override('immo.558.cap_pct', 'DE-TST-K1-G1', '13'::jsonb, DATE '2026-02-01', v_owner, 'Eigentümer verlangt strengere Grenze');
    v := immo_legal_param('immo.558.cap_pct', 'DE-TST-K1-G1', DATE '2026-03-01', '', v_owner);
    IF (v ->> 'value_numeric')::numeric <> 13 THEN RAISE EXCEPTION 'Eigentümerzeile gewinnt nicht: %', v; END IF;
    v := immo_legal_param('immo.558.cap_pct', 'DE-TST-K1-G1', DATE '2026-03-01');
    IF (v ->> 'value_numeric')::numeric <> 14 THEN RAISE EXCEPTION 'Eigentümerzeile gilt fälschlich ohne Eigentümer: %', v; END IF;
    -- zweite Überschreibung zu späterem Datum beendet die erste
    PERFORM immo_legal_param_override('immo.558.cap_pct', 'DE-TST-K1-G1', '12'::jsonb, DATE '2026-07-01', NULL, 'Neue Vereinbarung ab Juli');
    IF (immo_legal_param('immo.558.cap_pct', 'DE-TST-K1-G1', DATE '2026-06-30') ->> 'value_numeric')::numeric <> 14 THEN RAISE EXCEPTION 'Alte Überschreibung beendet falsch'; END IF;
    IF (immo_legal_param('immo.558.cap_pct', 'DE-TST-K1-G1', DATE '2026-07-01') ->> 'value_numeric')::numeric <> 12 THEN RAISE EXCEPTION 'Neue Überschreibung gilt nicht'; END IF;
    -- gleiche Zeile am selben Stichtag wird aktualisiert (kein Dublettenfehler)
    PERFORM immo_legal_param_override('immo.558.cap_pct', 'DE-TST-K1-G1', '11'::jsonb, DATE '2026-07-01', NULL, 'Korrektur der Vereinbarung');
    SELECT count(*) INTO v_n FROM legal_params_immo WHERE param_type_code = 'immo.558.cap_pct' AND region_code = 'DE-TST-K1-G1' AND NOT is_system AND owner_id IS NULL;
    IF v_n <> 2 THEN RAISE EXCEPTION 'Erwartet 2 Mandantenzeilen, gefunden %', v_n; END IF;
    -- Grenzen des Typs
    UPDATE legal_param_types_immo SET min_value = 0, max_value = 100 WHERE code = 'immo.558.cap_pct';
    PERFORM pg_temp.expect_fail($q$SELECT immo_legal_param_override('immo.558.cap_pct', 'DE', '150'::jsonb, DATE '2026-01-01', NULL, 'Außerhalb der Grenzen')$q$, 'IMMO_PARAM_RANGE');

    -- Mandantenzeile ohne Begründung (von Hand eingefügt) wird nicht verwendet und löst die Regel aus
    INSERT INTO legal_params_immo (param_type_code, region_code, value_numeric, valid_from, status_code, is_system, override_reason)
        VALUES ('immo.558.cap_pct', 'DE-TST-K1-G2', 5, DATE '2026-01-01', 'verified', false, NULL);
    v := immo_legal_param('immo.558.cap_pct', 'DE-TST-K1-G2', DATE '2026-03-01');
    IF (v ->> 'value_numeric')::numeric <> 17 THEN RAISE EXCEPTION 'Zeile ohne Begründung verwendet: %', v; END IF;
    v := immo_rule_plat_override_without_reason(1, '{}'::jsonb);
    IF jsonb_array_length(v) < 1 THEN RAISE EXCEPTION 'Regel PLAT-OVERRIDE-WITHOUT-REASON meldet nichts'; END IF;

    -- Schlüsselwert (param_key): getrennte Reihen
    INSERT INTO legal_params_immo (param_type_code, region_code, param_key, value_numeric, valid_from, status_code, is_system, verified_on)
        VALUES ('immo.558.cap_years', 'DE', 'testschluessel', 9, DATE '2020-01-01', 'verified', true, CURRENT_DATE);
    IF (immo_legal_param('immo.558.cap_years', 'DE', DATE '2026-03-01', 'testschluessel') ->> 'value_numeric')::numeric <> 9 THEN RAISE EXCEPTION 'param_key'; END IF;
    IF (immo_legal_param('immo.558.cap_years', 'DE', DATE '2026-03-01') ->> 'value_numeric')::numeric <> 3 THEN RAISE EXCEPTION 'param_key leer'; END IF;

    -- Liste für den Bildschirm
    v := immo_legal_param_list('DE-TST-K1-G1', DATE '2026-03-01', 'rent');
    IF jsonb_array_length(v) < 5 THEN RAISE EXCEPTION 'Liste zu kurz: %', jsonb_array_length(v); END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v) e WHERE e ->> 'key' = 'immo.558.cap_pct' AND (e ->> 'value_numeric')::numeric = 14) THEN RAISE EXCEPTION 'Liste ohne Mandantenwert'; END IF;

    -- Schutz der Systemzeilen: Benutzer ändern sie nicht, Update (ohne Benutzerkennung) schon
    PERFORM set_config('oserp.employee_id', '1', true);
    PERFORM pg_temp.expect_fail($q$UPDATE legal_params_immo SET value_numeric = 99 WHERE param_type_code = 'immo.558.cap_pct' AND region_code = 'DE' AND is_system AND status_code = 'verified'$q$, 'IMMO_SYSTEM_ROW');
    PERFORM pg_temp.expect_fail($q$DELETE FROM legal_params_immo WHERE param_type_code = 'immo.558.cap_pct' AND region_code = 'DE' AND is_system$q$, 'IMMO_SYSTEM_ROW');
    UPDATE legal_params_immo SET note = 'Mandantennotiz' WHERE param_type_code = 'immo.558.cap_pct' AND region_code = 'DE-TST-K1-G1' AND NOT is_system;
    PERFORM set_config('oserp.employee_id', '', true);
    UPDATE legal_params_immo SET note = 'Wartung' WHERE param_type_code = 'immo.558.cap_pct' AND region_code = 'DE' AND is_system;

    RAISE NOTICE 'OK 601-plattform-rechtsparameter';
END
$$;
ROLLBACK;
