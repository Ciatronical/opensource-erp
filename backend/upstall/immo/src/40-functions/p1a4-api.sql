-- Paket 1 (Zähler und Abrechnung), Schritt A: API-Hüllen für Ablesung, Verbrauch, Messstellenbaum und Plausibilität.
-- Jede Hülle prüft Recht und Geltungsbereich und ruft genau eine Fachfunktion; die Freigabe steht in 50-seed/api_functions_immo.p1.csv.

-- Messstelle eines Aufrufs bestimmen (Messstelle direkt oder über das Register)
CREATE OR REPLACE FUNCTION immo_p1_point_of(p jsonb) RETURNS integer LANGUAGE plpgsql STABLE AS $$
BEGIN
    -- plpgsql statt sql: bindet immo_pj_int erst zur Laufzeit (die Datei steht im Bau vor der Plattform)
    RETURN COALESCE(immo_pj_int(p, 'meter_point_id'),
                    (SELECT d.meter_point_id FROM meter_registers_immo r JOIN meter_devices_immo d ON d.id = r.device_id WHERE r.id = immo_pj_int(p, 'register_id')),
                    immo_pj_int(p, 'point_id'));
END $$;

CREATE OR REPLACE FUNCTION immo_api_save_reading(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('reading.write', immo_p1_scope('meter_point', immo_p1_point_of(p)));
    RETURN immo_api_wrap(immo_save_reading(p), 'reading');
END $$;

CREATE OR REPLACE FUNCTION immo_api_save_readings_batch(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r jsonb;
BEGIN
    IF jsonb_typeof(p -> 'readings') = 'array' THEN
        FOR r IN SELECT x FROM jsonb_array_elements(p -> 'readings') x LOOP
            PERFORM immo_api_check('reading.write', immo_p1_scope('meter_point', immo_p1_point_of(r)));
        END LOOP;
    END IF;
    RETURN immo_api_wrap(immo_save_readings_batch(p), 'batch');
END $$;

CREATE OR REPLACE FUNCTION immo_api_create_reading_round(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('reading.write', p);
    RETURN immo_api_wrap(immo_create_reading_round(p), 'round');
END $$;

CREATE OR REPLACE FUNCTION immo_api_get_reading_round(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    PERFORM immo_api_check('meter.read', immo_p1_scope('reading_round', immo_pj_bigint(p, 'round_id')));
    RETURN immo_api_wrap(immo_get_reading_round(p), 'round');
END $$;

CREATE OR REPLACE FUNCTION immo_api_create_reading_proposal(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('reading.write', p);
    RETURN immo_api_wrap(immo_create_reading_proposal(p), 'proposal');
END $$;

CREATE OR REPLACE FUNCTION immo_api_confirm_reading_proposal(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('reading.confirm', immo_p1_scope('reading_proposal_value', immo_pj_bigint(p, 'proposal_value_id')));
    RETURN immo_api_wrap(immo_reading_proposal_confirm(immo_pj_bigint(p, 'proposal_value_id'), immo_current_employee(), COALESCE(p -> 'overrides', '{}'::jsonb)), 'confirmed');
END $$;

CREATE OR REPLACE FUNCTION immo_api_reject_reading_proposal(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('reading.confirm', immo_p1_scope('reading_proposal_value', immo_pj_bigint(p, 'proposal_value_id')));
    RETURN immo_api_wrap(immo_reading_proposal_reject(immo_pj_bigint(p, 'proposal_value_id'), immo_current_employee(), immo_pj_text(p, 'reason')), 'rejected');
END $$;

CREATE OR REPLACE FUNCTION immo_api_get_point_consumption(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    PERFORM immo_api_check('meter.read', immo_p1_scope('meter_point', immo_pj_bigint(p, 'meter_point_id')));
    RETURN immo_api_wrap(immo_point_consumption(immo_pj_int(p, 'meter_point_id'), immo_pj_date(p, 'from'), immo_pj_date(p, 'to'), COALESCE(p -> 'opts', '{}'::jsonb)), 'consumption');
END $$;

CREATE OR REPLACE FUNCTION immo_api_get_reading_cumulative(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    PERFORM immo_api_check('meter.read', immo_p1_scope('meter_point', immo_p1_point_of(p)));
    RETURN immo_api_wrap(immo_reading_cumulative(immo_pj_int(p, 'register_id'), immo_pj_date(p, 'date'), COALESCE(p -> 'opts', '{}'::jsonb)), 'cumulative');
END $$;

CREATE OR REPLACE FUNCTION immo_api_get_meter_tree(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    PERFORM immo_api_check('meter.read', CASE WHEN immo_pj_int(p, 'meter_point_id') IS NOT NULL THEN immo_p1_scope('meter_point', immo_pj_bigint(p, 'meter_point_id'))
                                              WHEN immo_pj_int(p, 'unit_id') IS NOT NULL THEN immo_entity_scope('unit', immo_pj_bigint(p, 'unit_id'))
                                              WHEN immo_pj_int(p, 'building_id') IS NULL AND immo_pj_int(p, 'plot_id') IS NOT NULL THEN immo_entity_scope('plot', immo_pj_bigint(p, 'plot_id'))
                                              ELSE p END);
    IF immo_pj_int(p, 'meter_point_id') IS NULL AND immo_pj_int(p, 'building_id') IS NULL AND (immo_pj_int(p, 'unit_id') IS NOT NULL OR immo_pj_int(p, 'plot_id') IS NOT NULL) THEN
        RETURN immo_api_wrap(immo_meter_tree_scope(immo_pj_int(p, 'unit_id'), immo_pj_int(p, 'plot_id'), immo_pj_date(p, 'on'), immo_pj_date(p, 'to')), 'tree');
    END IF;
    RETURN immo_api_wrap(immo_meter_tree(immo_pj_int(p, 'meter_point_id'), immo_pj_date(p, 'on'), immo_pj_date(p, 'to'), immo_pj_int(p, 'building_id')), 'tree');
END $$;

CREATE OR REPLACE FUNCTION immo_api_run_plausibility(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('meter.read', immo_p1_scope(COALESCE(immo_pj_text(p, 'scope'), 'meter_point'), immo_pj_bigint(p, 'id')));
    RETURN immo_api_wrap(immo_plausibility(COALESCE(immo_pj_text(p, 'scope'), 'meter_point'), immo_pj_bigint(p, 'id'), COALESCE(p -> 'opts', '{}'::jsonb)), 'plausibility');
END $$;

COMMENT ON FUNCTION immo_p1_point_of(jsonb) IS 'Bestimmt die Messstelle eines Aufrufs aus meter_point_id, register_id oder point_id (für die Rechteprüfung)';
COMMENT ON FUNCTION immo_api_save_reading(jsonb) IS 'API: speichert eine Ablesung (Recht reading.write im Geltungsbereich der Messstelle); liefert Befunde der sofortigen Plausibilität';
COMMENT ON FUNCTION immo_api_save_readings_batch(jsonb) IS 'API: speichert mehrere Ablesungen in einem Aufruf; Recht wird je Messstelle geprüft';
COMMENT ON FUNCTION immo_api_create_reading_round(jsonb) IS 'API: legt einen Ablese-Rundgang für Haus oder Abrechnungskreis zu einem Stichtag an';
COMMENT ON FUNCTION immo_api_get_reading_round(jsonb) IS 'API: liest einen Ablese-Rundgang mit Fortschritt und offenen Messstellen';
COMMENT ON FUNCTION immo_api_create_reading_proposal(jsonb) IS 'API: legt einen Fotovorschlag mit erkannten Werten an (noch keine Ablesung)';
COMMENT ON FUNCTION immo_api_confirm_reading_proposal(jsonb) IS 'API: bestätigt einen Vorschlagswert und erzeugt die Ablesung (Recht reading.confirm)';
COMMENT ON FUNCTION immo_api_reject_reading_proposal(jsonb) IS 'API: lehnt einen Vorschlagswert ab (Recht reading.confirm)';
COMMENT ON FUNCTION immo_api_get_point_consumption(jsonb) IS 'API: Verbrauch einer Messstelle im Zeitraum (inklusive virtueller Messstellen)';
COMMENT ON FUNCTION immo_api_get_reading_cumulative(jsonb) IS 'API: fortlaufender Zählerstand eines Registers zu einem Datum (Wechsel, Überlauf, Einheit, Schätzung)';
COMMENT ON FUNCTION immo_api_get_meter_tree(jsonb) IS 'API: Messstellenbaum mit Verbrauch und Rest je Knoten';
COMMENT ON FUNCTION immo_api_run_plausibility(jsonb) IS 'API: führt die Plausibilitätsregeln für Ablesung, Gerät, Messstelle, Liefervertrag oder Haus aus';
