-- 602-plattform-einstellungen.sql: Paket 5, Einstellungen (Ebenen Haus, Eigentümer, Mandant, Vorgabe), Prüfungen, Zurücksetzen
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
    v_party integer; v_owner integer; v_owner2 integer; v_bld integer; v_plot integer; v_n integer; v_id integer; v_bg integer;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_party;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_party, 'Beispiel Verwaltung', DATE '2020-01-01') RETURNING id INTO v_owner;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_party, 'Beispiel Zweitverwaltung', DATE '2020-01-01') RETURNING id INTO v_owner2;
    INSERT INTO plots_immo (code, name, valid_from) VALUES ('P5-1', 'Testgrundstück', DATE '2020-01-01') RETURNING id INTO v_plot;
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('P5-1-H1', 'Testhaus', 'apartment_building', DATE '2020-01-01') RETURNING id INTO v_bld;
    INSERT INTO plot_buildings_immo (plot_id, building_id, valid_from) VALUES (v_plot, v_bld, DATE '2020-01-01');
    INSERT INTO ownerships_immo (plot_id, holder_owner_id, valid_from) VALUES (v_plot, v_owner, DATE '2020-01-01');

    -- Vorgabe der Definition
    IF immo_setting('settlement_period_start_month') <> '1' THEN RAISE EXCEPTION 'Vorgabe: %', immo_setting('settlement_period_start_month'); END IF;
    IF immo_setting_num('settlement_period_start_month') <> 1 THEN RAISE EXCEPTION 'num'; END IF;
    IF immo_setting_bool('rights_enforced') IS DISTINCT FROM false THEN RAISE EXCEPTION 'bool'; END IF;
    IF immo_setting_source('settlement_period_start_month') ->> 'level' <> 'default' THEN RAISE EXCEPTION 'Ebene default'; END IF;
    -- Vorgabe des ERP (defaults_oserp, nur lesend) vor der Vorgabe der Definition
    INSERT INTO defaults_oserp (key, value) VALUES ('immo_settlement_period_start_month', '4') ON CONFLICT (key) DO UPDATE SET value = '4';
    IF immo_setting('settlement_period_start_month') <> '4' OR immo_setting_source('settlement_period_start_month') ->> 'level' <> 'erp_default' THEN RAISE EXCEPTION 'ERP-Vorgabe'; END IF;

    -- Mandantenebene
    v := immo_setting_set('settlement_period_start_month', '7', NULL, NULL, DATE '2020-01-01', NULL);
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'set: %', v; END IF;
    IF immo_setting('settlement_period_start_month') <> '7' THEN RAISE EXCEPTION 'Mandant'; END IF;
    -- Eigentümer vor Mandant, Haus vor Eigentümer
    PERFORM immo_setting_set('settlement_period_start_month', '10', v_owner, NULL, DATE '2020-01-01', NULL);
    IF immo_setting('settlement_period_start_month', v_owner) <> '10' THEN RAISE EXCEPTION 'Eigentümer'; END IF;
    IF immo_setting('settlement_period_start_month', v_owner2) <> '7' THEN RAISE EXCEPTION 'anderer Eigentümer sieht Mandantenwert'; END IF;
    -- Eigentümer wird aus dem Haus abgeleitet
    IF immo_setting('settlement_period_start_month', NULL, v_bld) <> '10' THEN RAISE EXCEPTION 'Eigentümer aus Haus'; END IF;
    PERFORM immo_setting_set('settlement_period_start_month', '2', NULL, v_bld, DATE '2020-01-01', NULL);
    IF immo_setting('settlement_period_start_month', v_owner, v_bld) <> '2' THEN RAISE EXCEPTION 'Haus'; END IF;
    IF immo_setting_source('settlement_period_start_month', v_owner, v_bld) ->> 'level' <> 'building' THEN RAISE EXCEPTION 'Ebene building'; END IF;

    -- Zeitverlauf: neue Zeile schließt die offene, Stichtag wählt
    PERFORM immo_setting_set('settlement_period_start_month', '5', NULL, NULL, DATE '2026-01-01', NULL);
    IF immo_setting('settlement_period_start_month', NULL, NULL, DATE '2025-12-31') <> '7' THEN RAISE EXCEPTION 'Verlauf alt'; END IF;
    IF immo_setting('settlement_period_start_month', NULL, NULL, DATE '2026-01-01') <> '5' THEN RAISE EXCEPTION 'Verlauf neu'; END IF;
    IF (SELECT valid_to FROM settings_immo WHERE setting_code = 'settlement_period_start_month' AND owner_id IS NULL AND building_id IS NULL AND value_text = '7') <> DATE '2025-12-31' THEN RAISE EXCEPTION 'valid_to der alten Zeile'; END IF;
    -- rückwirkend eingefügte Zeile wird durch die nächste begrenzt
    PERFORM immo_setting_set('settlement_period_start_month', '6', NULL, NULL, DATE '2024-01-01', NULL);
    IF (SELECT valid_to FROM settings_immo WHERE setting_code = 'settlement_period_start_month' AND owner_id IS NULL AND building_id IS NULL AND value_text = '6') <> DATE '2025-12-31' THEN RAISE EXCEPTION 'valid_to der eingeschobenen Zeile'; END IF;
    -- gleicher Stichtag: aktualisiert
    PERFORM immo_setting_set('settlement_period_start_month', '8', NULL, NULL, DATE '2026-01-01', NULL);
    SELECT count(*) INTO v_n FROM settings_immo WHERE setting_code = 'settlement_period_start_month' AND owner_id IS NULL AND building_id IS NULL;
    IF v_n <> 3 THEN RAISE EXCEPTION 'Zeilen: %', v_n; END IF;

    -- Zurücksetzen auf die Vorgabe
    v := immo_setting_set('settlement_period_start_month', NULL, NULL, NULL, DATE '2027-01-01', 'Zurück auf Vorgabe');
    IF NOT (v ->> 'reset')::boolean THEN RAISE EXCEPTION 'reset: %', v; END IF;
    IF immo_setting('settlement_period_start_month', NULL, NULL, DATE '2027-06-01') <> '4' THEN RAISE EXCEPTION 'Vorgabe nach Reset'; END IF;

    -- Typen, erlaubte Werte, Ebenen, Begründung
    PERFORM pg_temp.expect_fail($q$SELECT immo_setting_set('settlement_period_start_month', 'abc', NULL, NULL, CURRENT_DATE, NULL)$q$, 'IMMO_SETTING_VALUE');
    PERFORM pg_temp.expect_fail($q$SELECT immo_setting_set('settlement_period_start_month', '1.5', NULL, NULL, CURRENT_DATE, NULL)$q$, 'IMMO_SETTING_VALUE');
    PERFORM pg_temp.expect_fail($q$SELECT immo_setting_set('rights_enforced', 'vielleicht', NULL, NULL, CURRENT_DATE, NULL)$q$, 'IMMO_SETTING_VALUE');
    PERFORM pg_temp.expect_fail($q$SELECT immo_setting_set('retention_enforce_mode', 'zufall', NULL, NULL, CURRENT_DATE, 'Test mit Begründung')$q$, 'IMMO_SETTING_VALUE');
    PERFORM pg_temp.expect_fail($q$SELECT immo_setting_set('nicht_vorhanden', '1', NULL, NULL, CURRENT_DATE, NULL)$q$, 'IMMO_SETTING_UNKNOWN');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_setting_set('default_country', 'AT', %s, NULL, CURRENT_DATE, NULL)$q$, v_owner), 'IMMO_SETTING_SCOPE');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_setting_set('settlement_period_start_month', '3', %s, %s, CURRENT_DATE, NULL)$q$, v_owner, v_bld), 'IMMO_SETTING_SCOPE');
    PERFORM pg_temp.expect_fail($q$SELECT immo_setting_set('retention_enforce_mode', 'auto_block', NULL, NULL, CURRENT_DATE, NULL)$q$, 'IMMO_REASON_REQUIRED');
    v := immo_setting_set('retention_enforce_mode', 'auto_block', NULL, NULL, CURRENT_DATE, 'Fristablauf soll automatisch sperren');
    IF immo_setting('retention_enforce_mode') <> 'auto_block' THEN RAISE EXCEPTION 'erlaubter Wert'; END IF;
    v := immo_setting_set('rights_enforced', 'ja', NULL, NULL, CURRENT_DATE, NULL);
    IF immo_setting('rights_enforced') <> 'true' THEN RAISE EXCEPTION 'Normalisierung boolean: %', immo_setting('rights_enforced'); END IF;
    IF immo_setting_bool('rights_enforced') IS NOT TRUE THEN RAISE EXCEPTION 'bool true'; END IF;

    -- nie rückwirkend in festgeschriebene Abrechnungen
    INSERT INTO billing_groups_immo (code, name, billing_group_type_code, owner_id, valid_from) VALUES ('P5-BG', 'Testkreis', 'building', v_owner, DATE '2020-01-01') RETURNING id INTO v_bg;
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (v_bg, v_bld, DATE '2020-01-01');
    INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, owner_id, period_from, period_to, status_code, is_locked) VALUES (v_bg, 'operating_costs', v_owner, DATE '2025-01-01', DATE '2025-12-31', 'final', true);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_setting_set('settlement_cost_principle', 'cash', %s, NULL, DATE '2025-06-01', 'Umstellung gewünscht')$q$, v_owner), 'IMMO_SETTING_RETROACTIVE');
    v := immo_setting_set('settlement_cost_principle', 'cash', v_owner, NULL, DATE '2026-01-01', 'Umstellung ab dem Folgejahr');
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'Umstellung ab Folgejahr: %', v; END IF;
    -- anderer Eigentümer ist nicht betroffen
    v := immo_setting_set('settlement_cost_principle', 'cash', v_owner2, NULL, DATE '2025-06-01', 'Anderer Eigentümer ohne Abrechnung');
    IF NOT (v ->> 'ok')::boolean THEN RAISE EXCEPTION 'anderer Eigentümer'; END IF;

    -- Liste mit Ebene und Quelle; Geheimnisse werden maskiert
    v := immo_setting_list(v_owner, v_bld, CURRENT_DATE);
    IF jsonb_array_length(v) < 25 THEN RAISE EXCEPTION 'Liste zu kurz'; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v) e WHERE e ->> 'code' = 'settlement_period_start_month' AND e ->> 'level' = 'building' AND e ->> 'value' = '2') THEN RAISE EXCEPTION 'Liste ohne Hauswert'; END IF;
    INSERT INTO setting_definitions_immo (code, name, data_type_code, is_secret, default_value) VALUES ('testsecret', 'Testgeheimnis', 'text', true, 'x');
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(immo_setting_list()) e WHERE e ->> 'code' = 'testsecret' AND e ->> 'value' = '***') THEN RAISE EXCEPTION 'Geheimnis nicht maskiert'; END IF;

    -- Protokoll der Änderung
    IF NOT EXISTS (SELECT 1 FROM audit_logs_immo WHERE table_name = 'settings_immo' AND action_code = 'insert') THEN RAISE EXCEPTION 'Einstellungen nicht protokolliert'; END IF;

    -- Fassung des Dokuments 99 (Schlüssel, Wert, Eigentümer, Mitarbeiter)
    v := immo_setting_set('settlement_day_basis', 'months', v_owner, NULL::integer);
    IF immo_setting('settlement_day_basis', v_owner) <> 'months' THEN RAISE EXCEPTION 'Fassung 99'; END IF;

    -- Fehlende Pflicht-Einstellungen (keine Vorgabe, keine Zeile)
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(immo_settings_missing()) e WHERE e ->> 'code' = 'default_region_code') THEN RAISE EXCEPTION 'default_region_code fehlt in der Liste'; END IF;
    v := immo_rule_plat_setting_missing(1, '{}'::jsonb);
    IF jsonb_array_length(v) <> 1 THEN RAISE EXCEPTION 'Regel fehlende Einstellungen: %', v; END IF;
    PERFORM immo_setting_set('default_region_code', 'DE-BB', NULL, NULL, CURRENT_DATE, NULL);
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(immo_settings_missing()) e WHERE e ->> 'code' = 'default_region_code') THEN RAISE EXCEPTION 'gesetzt, aber fehlend'; END IF;

    RAISE NOTICE 'OK 602-plattform-einstellungen';
END
$$;
ROLLBACK;
