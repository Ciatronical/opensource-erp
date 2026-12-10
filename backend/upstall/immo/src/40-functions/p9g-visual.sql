-- ============================================================================
-- Paket 9g: Bildansicht der Objekte
-- Häuser als Karten (mit Foto oder Schema), Haus im Schnitt (Etagen, Wohnungen, Gemeinschaftszähler),
-- Wohnung (wer wohnt dort, Zähler), Mieter (Miete, Nebenkosten, Kontostand, letzte Abrechnung),
-- dazu die Prüfliste des Haus-Assistenten. Je Bildschirm eine Abfrage.
-- ============================================================================

-- Etage als Zahl für die Zeichnung: gepflegte Nummer, sonst aus der Bezeichnung gelesen (Keller -1, EG 0, "2. OG" 2, Dachgeschoss 90 = oben)
CREATE OR REPLACE FUNCTION immo_p9g_floor_no(p_label text, p_number integer) RETURNS integer LANGUAGE sql IMMUTABLE AS $$
    SELECT COALESCE(p_number,
        CASE WHEN p_label IS NULL OR btrim(p_label) = '' THEN NULL
             WHEN lower(p_label) ~ '(^|[^a-zäöü])(keller|kg|ug|untergeschoss|souterrain)' THEN -1
             WHEN lower(p_label) ~ '(^|[^a-zäöü0-9])(eg|erdgeschoss|parterre)' THEN 0
             WHEN lower(p_label) ~ '([0-9]+)\s*\.?\s*(og|obergeschoss|stock|etage|geschoss)' THEN (regexp_match(lower(p_label), '([0-9]+)\s*\.?\s*(og|obergeschoss|stock|etage|geschoss)'))[1]::integer
             WHEN lower(p_label) ~ '(^|[^a-zäöü])(dg|dachgeschoss|dach)' THEN 90
             ELSE NULL END)
$$;

-- Lage in der Etage für die Reihenfolge von links nach rechts: gepflegte Lage, sonst aus Name oder Etagenbezeichnung
CREATE OR REPLACE FUNCTION immo_p9g_position_no(p_position text, p_name text, p_floor text) RETURNS integer LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN t ~ 'links|west|nord' THEN 1 WHEN t ~ 'mitte' THEN 2 WHEN t ~ 'rechts|ost|süd|sued' THEN 3 ELSE 2 END
      FROM (SELECT lower(COALESCE(NULLIF(btrim(p_position), ''), '') || ' ' || CASE WHEN COALESCE(btrim(p_position), '') = '' THEN COALESCE(p_name, '') || ' ' || COALESCE(p_floor, '') ELSE '' END) AS t) x
$$;

-- Jüngstes Foto eines Hauses (Dokumentart Foto, Bilddatei, am Haus abgelegt)
CREATE OR REPLACE FUNCTION immo_p9g_photo(p_building_id integer) RETURNS bigint LANGUAGE sql STABLE AS $$
    SELECT d.id FROM documents_immo d
     WHERE d.deleted_at IS NULL AND d.document_type_code = 'photo' AND d.mime_type LIKE 'image/%'
       AND ((d.main_entity_type = 'building' AND d.main_entity_id = p_building_id)
            OR EXISTS (SELECT 1 FROM document_links_immo l WHERE l.document_id = d.id AND l.entity_type = 'building' AND l.entity_id = p_building_id))
     ORDER BY d.created_at DESC, d.id DESC LIMIT 1
$$;

-- Zähler eines Hauses (ohne Einheit = Gemeinschaftszähler) oder einer Einheit mit Gerätenummer und letztem Stand
CREATE OR REPLACE FUNCTION immo_p9g_meters(p_building_id integer, p_unit_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', mp.id, 'name', mp.name, 'medium_code', mp.medium_code, 'medium_name', md.name, 'point_kind_code', mp.point_kind_code, 'location', mp.location_text,
               'serial_no', dv.serial_no, 'calibration_valid_until', dv.calibration_valid_until,
               'last_value', lr.value, 'last_date', lr.reading_date, 'unit_code', COALESCE(lr.unit_code, mp.unit_code), 'is_estimated', lr.is_estimated
           ) ORDER BY md.sort NULLS LAST, mp.sort NULLS LAST, mp.id), '[]'::jsonb)
      FROM meter_points_immo mp
      LEFT JOIN media_immo md ON md.code = mp.medium_code
      LEFT JOIN LATERAL (SELECT d.serial_no, d.calibration_valid_until FROM meter_devices_immo d WHERE d.meter_point_id = mp.id AND (d.valid_to IS NULL OR d.valid_to >= p_on) ORDER BY d.valid_from DESC LIMIT 1) dv ON true
      LEFT JOIN LATERAL (SELECT r.value, r.reading_date, r.unit_code, r.is_estimated FROM meter_readings_immo r WHERE r.meter_point_id = mp.id ORDER BY r.reading_date DESC, r.id DESC LIMIT 1) lr ON true
     WHERE (mp.valid_to IS NULL OR mp.valid_to >= p_on)
       AND ((p_unit_id IS NOT NULL AND mp.unit_id = p_unit_id) OR (p_unit_id IS NULL AND mp.building_id = p_building_id AND mp.unit_id IS NULL))
$$;

-- Einheiten eines Hauses mit Belegung am Stichtag, Mietern, Fläche, laufender Miete und Zählern (als JSON-Liste)
CREATE OR REPLACE FUNCTION immo_p9g_units(p_building_id integer, p_on date DEFAULT CURRENT_DATE, p_with_meters boolean DEFAULT true) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', u.id, 'unit_no', u.unit_no, 'name', u.name, 'unit_type_code', u.unit_type_code, 'unit_type_name', ut.name,
               'is_ancillary', COALESCE(ut.is_ancillary, false), 'is_rentable', COALESCE(ut.is_rentable, true),
               'floor', immo_p9g_floor_no(u.floor_label, u.floor_number), 'floor_label', u.floor_label, 'floor_number', u.floor_number,
               'position_label', u.position_label, 'position', immo_p9g_position_no(u.position_label, u.name, u.floor_label),
               'area', (SELECT m.value FROM unit_metrics_current_immo m WHERE m.unit_id = u.id AND m.metric_type_code = 'living_area' ORDER BY m.valid_from DESC LIMIT 1),
               'persons', (SELECT m.value FROM unit_metrics_current_immo m WHERE m.unit_id = u.id AND m.metric_type_code = 'persons' ORDER BY m.valid_from DESC LIMIT 1),
               'status', COALESCE(oc.occupancy_status_code, 'vacant'), 'vacant_since', CASE WHEN oc.id IS NULL THEN lo.valid_to + 1 END,
               'contract_id', oc.contract_id, 'contract_no', c.contract_no, 'since', COALESCE(c.valid_from, oc.valid_from), 'until', COALESCE(c.valid_to, oc.valid_to),
               'tenants', COALESCE((SELECT jsonb_agg(jsonb_build_object('party_id', cp.party_id, 'name', immo_party_name(cp.party_id, p_on)) ORDER BY COALESCE(cp.is_primary, false) DESC, cp.id)
                                      FROM contract_parties_immo cp LEFT JOIN owners_immo ow ON ow.id = c.owner_id
                                     WHERE cp.contract_id = oc.contract_id AND cp.role_type_code <> 'landlord' AND cp.party_id IS DISTINCT FROM ow.party_id
                                       AND cp.valid_from <= p_on AND (cp.valid_to IS NULL OR cp.valid_to >= p_on)), '[]'::jsonb),
               'rent_total', (SELECT sum(round(it.amount * (1 + COALESCE(it.tax_rate, 0) / 100), 2)) FROM contract_items_immo it
                               WHERE it.contract_id = oc.contract_id AND it.valid_from <= p_on AND (it.valid_to IS NULL OR it.valid_to >= p_on) AND COALESCE(it.interval_code, 'monthly') = 'monthly'),
               'meter_count', (SELECT count(*) FROM meter_points_immo mp WHERE mp.unit_id = u.id AND (mp.valid_to IS NULL OR mp.valid_to >= p_on)),
               'meters', CASE WHEN p_with_meters THEN immo_p9g_meters(NULL, u.id, p_on) END
           ) ORDER BY immo_p9g_floor_no(u.floor_label, u.floor_number) NULLS LAST, immo_p9g_position_no(u.position_label, u.name, u.floor_label), u.sort NULLS LAST, u.id), '[]'::jsonb)
      FROM units_immo u
      LEFT JOIN unit_types_immo ut ON ut.code = u.unit_type_code
      LEFT JOIN LATERAL (SELECT o.* FROM occupancies_immo o WHERE o.unit_id = u.id AND o.valid_from <= p_on AND (o.valid_to IS NULL OR o.valid_to >= p_on)
                          ORDER BY (o.occupancy_status_code = 'let') DESC, o.valid_from DESC LIMIT 1) oc ON true
      LEFT JOIN LATERAL (SELECT o.valid_to FROM occupancies_immo o WHERE o.unit_id = u.id AND o.valid_to < p_on ORDER BY o.valid_to DESC LIMIT 1) lo ON true
      LEFT JOIN contracts_immo c ON c.id = oc.contract_id
     WHERE u.building_id = p_building_id AND u.valid_from <= p_on AND (u.valid_to IS NULL OR u.valid_to >= p_on)
$$;

-- Prüfliste des Haus-Assistenten: was ist erfasst, was fehlt (jede Zeile mit Schritt, Zustand und Zählern)
CREATE OR REPLACE FUNCTION immo_p9g_checks(p_building_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    b buildings_immo%ROWTYPE;
    v_units jsonb := immo_p9g_units(p_building_id, p_on, false);
    v_main integer; v_n integer;
    v jsonb := '[]'::jsonb;
BEGIN
    SELECT * INTO b FROM buildings_immo WHERE id = p_building_id;
    SELECT count(*) INTO v_main FROM jsonb_array_elements(v_units) u WHERE NOT (u ->> 'is_ancillary')::boolean;
    v := v || jsonb_build_object('step', 'house', 'code', 'address', 'ok', b.street IS NOT NULL AND b.city IS NOT NULL);
    v := v || jsonb_build_object('step', 'house', 'code', 'year_built', 'ok', b.year_built IS NOT NULL);
    v := v || jsonb_build_object('step', 'house', 'code', 'storeys', 'ok', b.storeys IS NOT NULL);
    v := v || jsonb_build_object('step', 'house', 'code', 'photo', 'ok', immo_p9g_photo(p_building_id) IS NOT NULL, 'optional', true);
    v := v || jsonb_build_object('step', 'units', 'code', 'units_exist', 'ok', v_main > 0, 'total', v_main);
    SELECT count(*) INTO v_n FROM jsonb_array_elements(v_units) u WHERE NOT (u ->> 'is_ancillary')::boolean AND u ->> 'floor_number' IS NULL;
    v := v || jsonb_build_object('step', 'units', 'code', 'floors', 'ok', v_n = 0, 'missing', v_n, 'total', v_main);
    SELECT count(*) INTO v_n FROM jsonb_array_elements(v_units) u WHERE NOT (u ->> 'is_ancillary')::boolean AND u ->> 'area' IS NULL;
    v := v || jsonb_build_object('step', 'units', 'code', 'areas', 'ok', v_n = 0, 'missing', v_n, 'total', v_main);
    SELECT count(*) INTO v_n FROM jsonb_array_elements(v_units) u WHERE (u ->> 'unit_type_code') = 'apartment' AND u ->> 'persons' IS NULL;
    v := v || jsonb_build_object('step', 'units', 'code', 'persons', 'ok', v_n = 0, 'missing', v_n);
    SELECT count(*) INTO v_n FROM jsonb_array_elements(v_units) u WHERE NOT (u ->> 'is_ancillary')::boolean AND (u ->> 'status') = 'let' AND u ->> 'rent_total' IS NULL;
    v := v || jsonb_build_object('step', 'tenants', 'code', 'rent', 'ok', v_n = 0, 'missing', v_n);
    SELECT count(*) INTO v_n FROM jsonb_array_elements(v_units) u WHERE NOT (u ->> 'is_ancillary')::boolean AND (u ->> 'status') = 'vacant';
    v := v || jsonb_build_object('step', 'tenants', 'code', 'vacant', 'ok', v_n = 0, 'missing', v_n, 'optional', true);
    SELECT count(*) INTO v_n FROM meter_points_immo mp WHERE mp.building_id = p_building_id AND mp.unit_id IS NULL AND (mp.valid_to IS NULL OR mp.valid_to >= p_on);
    v := v || jsonb_build_object('step', 'meters', 'code', 'common_meters', 'ok', v_n > 0, 'total', v_n);
    SELECT count(*) INTO v_n FROM jsonb_array_elements(v_units) u WHERE NOT (u ->> 'is_ancillary')::boolean AND (u ->> 'meter_count')::integer = 0;
    v := v || jsonb_build_object('step', 'meters', 'code', 'unit_meters', 'ok', v_n = 0, 'missing', v_n, 'total', v_main);
    SELECT count(*) INTO v_n FROM meter_points_immo mp WHERE (mp.building_id = p_building_id OR mp.unit_id IN (SELECT id FROM units_immo WHERE building_id = p_building_id))
       AND mp.point_kind_code = 'physical' AND (mp.valid_to IS NULL OR mp.valid_to >= p_on)
       AND NOT EXISTS (SELECT 1 FROM meter_readings_immo r WHERE r.meter_point_id = mp.id AND r.reading_date >= p_on - 400);
    v := v || jsonb_build_object('step', 'meters', 'code', 'readings', 'ok', v_n = 0, 'missing', v_n);
    SELECT count(*) INTO v_n FROM cost_items_immo ci WHERE ci.building_id = p_building_id;
    v := v || jsonb_build_object('step', 'costs', 'code', 'costs', 'ok', v_n > 0, 'total', v_n);
    RETURN v;
END
$$;

-- Übersicht: alle Häuser (eines Eigentümers) als Karten mit Belegung in Etagen für die Schemazeichnung
CREATE OR REPLACE FUNCTION immo_api_visual_portfolio(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_owner integer := immo_pj_int(p, 'owner_id');
    v_on date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE);
    v_items jsonb;
BEGIN
    PERFORM immo_api_check('masterdata.read', p);
    SELECT COALESCE(jsonb_agg(x.j ORDER BY x.name), '[]'::jsonb) INTO v_items FROM (
        SELECT b.name, jsonb_build_object(
                   'id', b.id, 'code', b.code, 'name', b.name, 'street', b.street, 'zipcode', b.zipcode, 'city', b.city, 'year_built', b.year_built, 'storeys', b.storeys,
                   'photo_document_id', immo_p9g_photo(b.id),
                   'plot_id', (SELECT pb.plot_id FROM plot_buildings_immo pb WHERE pb.building_id = b.id ORDER BY pb.id LIMIT 1),
                   'units', u.units,
                   'unit_count', (SELECT count(*) FROM jsonb_array_elements(u.units) e WHERE NOT (e ->> 'is_ancillary')::boolean),
                   'let_count', (SELECT count(*) FROM jsonb_array_elements(u.units) e WHERE NOT (e ->> 'is_ancillary')::boolean AND e ->> 'status' = 'let'),
                   'vacant_count', (SELECT count(*) FROM jsonb_array_elements(u.units) e WHERE NOT (e ->> 'is_ancillary')::boolean AND e ->> 'status' = 'vacant'),
                   'rent_total', (SELECT sum((e ->> 'rent_total')::numeric) FROM jsonb_array_elements(u.units) e),
                   'meter_count', (SELECT count(*) FROM meter_points_immo mp WHERE (mp.building_id = b.id OR mp.unit_id IN (SELECT id FROM units_immo WHERE building_id = b.id)) AND (mp.valid_to IS NULL OR mp.valid_to >= v_on)),
                   'open_checks', (SELECT count(*) FROM jsonb_array_elements(immo_p9g_checks(b.id, v_on)) c WHERE NOT (c ->> 'ok')::boolean AND NOT COALESCE((c ->> 'optional')::boolean, false))
               ) AS j
          FROM buildings_immo b, LATERAL (SELECT immo_p9g_units(b.id, v_on, false) AS units) u
         WHERE b.valid_from <= v_on AND (b.valid_to IS NULL OR b.valid_to >= v_on)
           AND (v_owner IS NULL
                OR EXISTS (SELECT 1 FROM ownerships_immo o WHERE o.holder_owner_id = v_owner AND (o.building_id = b.id OR o.plot_id IN (SELECT pb.plot_id FROM plot_buildings_immo pb WHERE pb.building_id = b.id)))
                OR EXISTS (SELECT 1 FROM contracts_immo c JOIN contract_objects_immo co ON co.contract_id = c.id LEFT JOIN units_immo cu ON cu.id = co.unit_id
                            WHERE c.owner_id = v_owner AND (co.building_id = b.id OR cu.building_id = b.id)))
    ) x;
    RETURN immo_ok(jsonb_build_object('on', v_on, 'buildings', v_items));
END
$$;

-- Ein Haus im Schnitt: Stammdaten, Foto, Einheiten mit Mietern und Zählern, Gemeinschaftszähler, Prüfliste des Assistenten
CREATE OR REPLACE FUNCTION immo_api_visual_building(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'building_id');
    v_on date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE);
    b buildings_immo%ROWTYPE;
BEGIN
    IF v_id IS NULL AND immo_pj_int(p, 'unit_id') IS NOT NULL THEN SELECT building_id INTO v_id FROM units_immo WHERE id = immo_pj_int(p, 'unit_id'); END IF;
    IF v_id IS NULL AND immo_pj_int(p, 'plot_id') IS NOT NULL THEN SELECT building_id INTO v_id FROM plot_buildings_immo WHERE plot_id = immo_pj_int(p, 'plot_id') ORDER BY id LIMIT 1; END IF;
    IF v_id IS NULL THEN PERFORM immo_raise('param', 'Haus fehlt'); END IF;
    PERFORM immo_api_check('masterdata.read', immo_entity_scope('building', v_id::bigint));
    SELECT * INTO b FROM buildings_immo WHERE id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Haus nicht gefunden', jsonb_build_object('building_id', v_id)); END IF;
    RETURN immo_ok(jsonb_build_object(
        'on', v_on,
        'building', jsonb_build_object('id', b.id, 'code', b.code, 'name', b.name, 'building_type_code', b.building_type_code, 'street', b.street, 'zipcode', b.zipcode, 'city', b.city,
                                       'year_built', b.year_built, 'storeys', b.storeys, 'has_basement', b.has_basement, 'photo_document_id', immo_p9g_photo(b.id),
                                       'plot_id', (SELECT pb.plot_id FROM plot_buildings_immo pb WHERE pb.building_id = b.id ORDER BY pb.id LIMIT 1),
                                       'plot_building_count', (SELECT count(*) FROM plot_buildings_immo pb WHERE pb.plot_id IN (SELECT plot_id FROM plot_buildings_immo WHERE building_id = b.id))),
        'units', immo_p9g_units(b.id, v_on, true),
        'common_meters', immo_p9g_meters(b.id, NULL, v_on),
        'checks', immo_p9g_checks(b.id, v_on)));
END
$$;

-- Ein Mietverhältnis auf einen Blick: wer, seit wann, was wird monatlich gezahlt, Kontostand, letzte Zahlungen, letzte Abrechnung
CREATE OR REPLACE FUNCTION immo_api_visual_tenant(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'contract_id');
    v_on date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE);
    c contracts_immo%ROWTYPE;
BEGIN
    IF v_id IS NULL THEN PERFORM immo_raise('param', 'Vertrag fehlt'); END IF;
    PERFORM immo_api_check('contract.read', immo_entity_scope('contract', v_id::bigint));
    SELECT * INTO c FROM contracts_immo WHERE id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vertrag nicht gefunden', jsonb_build_object('contract_id', v_id)); END IF;
    RETURN immo_ok(jsonb_build_object(
        'contract', jsonb_build_object('id', c.id, 'contract_no', c.contract_no, 'contract_type_code', c.contract_type_code,
                                       'contract_type_name', (SELECT name FROM contract_types_immo WHERE code = c.contract_type_code),
                                       'status_code', c.status_code, 'valid_from', c.valid_from, 'valid_to', c.valid_to, 'vat_option', COALESCE(c.vat_option, false)),
        'parties', COALESCE((SELECT jsonb_agg(jsonb_build_object('party_id', cp.party_id, 'name', immo_party_name(cp.party_id, v_on), 'role_type_code', cp.role_type_code) ORDER BY COALESCE(cp.is_primary, false) DESC, cp.id)
                               FROM contract_parties_immo cp LEFT JOIN owners_immo ow ON ow.id = c.owner_id
                              WHERE cp.contract_id = c.id AND cp.role_type_code <> 'landlord' AND cp.party_id IS DISTINCT FROM ow.party_id
                                AND cp.valid_from <= v_on AND (cp.valid_to IS NULL OR cp.valid_to >= v_on)), '[]'::jsonb),
        'units', COALESCE((SELECT jsonb_agg(jsonb_build_object('unit_id', u.id, 'name', u.name, 'building_id', u.building_id) ORDER BY co.id)
                             FROM contract_objects_immo co JOIN units_immo u ON u.id = co.unit_id WHERE co.contract_id = c.id), '[]'::jsonb),
        'items', COALESCE((SELECT jsonb_agg(jsonb_build_object('item_type_code', it.item_type_code, 'name', COALESCE(it.label, t.name), 'net', it.amount, 'tax_rate', COALESCE(it.tax_rate, 0),
                                                                'gross', round(it.amount * (1 + COALESCE(it.tax_rate, 0) / 100), 2), 'is_prepayment', COALESCE(t.is_prepayment, false),
                                                                'valid_from', it.valid_from, 'source_code', it.source_code, 'note', it.note) ORDER BY it.position_no, it.id)
                             FROM contract_items_immo it JOIN contract_item_types_immo t ON t.code = it.item_type_code
                            WHERE it.contract_id = c.id AND it.valid_from <= v_on AND (it.valid_to IS NULL OR it.valid_to >= v_on)), '[]'::jsonb),
        'monthly_total', (SELECT sum(round(it.amount * (1 + COALESCE(it.tax_rate, 0) / 100), 2)) FROM contract_items_immo it
                           WHERE it.contract_id = c.id AND it.valid_from <= v_on AND (it.valid_to IS NULL OR it.valid_to >= v_on) AND COALESCE(it.interval_code, 'monthly') = 'monthly'),
        'prepayment_total', (SELECT sum(round(it.amount * (1 + COALESCE(it.tax_rate, 0) / 100), 2)) FROM contract_items_immo it JOIN contract_item_types_immo t ON t.code = it.item_type_code
                              WHERE it.contract_id = c.id AND t.is_prepayment AND it.valid_from <= v_on AND (it.valid_to IS NULL OR it.valid_to >= v_on)),
        'open_due', (SELECT COALESCE(sum(ch.gross_amount - COALESCE(ch.allocated_amount, 0)), 0) FROM charges_immo ch
                      WHERE ch.contract_id = c.id AND ch.direction_code = 'income' AND ch.cancelled_at IS NULL AND ch.status_code = 'open' AND ch.due_date <= v_on),
        'open_months', (SELECT count(DISTINCT ch.period_from) FROM charges_immo ch
                         WHERE ch.contract_id = c.id AND ch.direction_code = 'income' AND ch.cancelled_at IS NULL AND ch.status_code = 'open' AND ch.due_date <= v_on
                           AND ch.gross_amount - COALESCE(ch.allocated_amount, 0) > 0.004),
        'booked_payments', (SELECT count(*) FROM payments_immo pm WHERE pm.contract_id = c.id AND pm.status_code <> 'reversed'),
        'payments', COALESCE((SELECT jsonb_agg(q.j) FROM (SELECT jsonb_build_object('payment_id', pm.id, 'transdate', pm.transdate, 'amount', pm.amount) AS j
                                                           FROM payments_immo pm WHERE pm.contract_id = c.id AND pm.status_code <> 'reversed' ORDER BY pm.transdate DESC, pm.id DESC LIMIT 6) q), '[]'::jsonb),
        'settlements', COALESCE((SELECT jsonb_agg(q.j) FROM (SELECT jsonb_build_object('settlement_id', s.id, 'kind_code', s.settlement_kind_code, 'period_from', s.period_from, 'period_to', s.period_to,
                                                                    'status_code', s.status_code, 'status_name', (SELECT name FROM settlement_statuses_immo WHERE code = s.status_code),
                                                                    'total_costs', st.total_costs, 'prepay_used', st.prepay_used, 'balance', st.balance, 'new_prepay_amount', st.new_prepay_amount) AS j
                                                               FROM settlement_tenants_immo st JOIN settlements_immo s ON s.id = st.settlement_id
                                                              WHERE st.contract_id = c.id AND s.status_code NOT IN ('superseded', 'cancelled') ORDER BY s.period_to DESC, s.id DESC LIMIT 3) q), '[]'::jsonb)));
END
$$;

-- Haus-Assistent: Etage und Lage mehrerer Einheiten in einem Schritt speichern {building_id, units:[{id, floor_number, position_label}]}
CREATE OR REPLACE FUNCTION immo_api_visual_units_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'building_id');
    e jsonb; v_n integer := 0;
BEGIN
    IF v_id IS NULL THEN PERFORM immo_raise('param', 'Haus fehlt'); END IF;
    PERFORM immo_api_check('masterdata.write', immo_entity_scope('building', v_id::bigint));
    IF jsonb_typeof(p -> 'units') IS DISTINCT FROM 'array' THEN PERFORM immo_raise('param', 'Einheiten fehlen'); END IF;
    FOR e IN SELECT value FROM jsonb_array_elements(p -> 'units') LOOP
        UPDATE units_immo SET floor_number = immo_pj_int(e, 'floor_number'), position_label = NULLIF(btrim(COALESCE(e ->> 'position_label', '')), '')
         WHERE id = immo_pj_int(e, 'id') AND building_id = v_id
           AND (floor_number IS DISTINCT FROM immo_pj_int(e, 'floor_number') OR position_label IS DISTINCT FROM NULLIF(btrim(COALESCE(e ->> 'position_label', '')), ''));
        IF FOUND THEN v_n := v_n + 1; END IF;
    END LOOP;
    RETURN immo_ok(jsonb_build_object('updated', v_n));
END
$$;

COMMENT ON FUNCTION immo_p9g_floor_no(text, integer) IS 'Immo Bildansicht: Etage als Zahl (gepflegte Nummer, sonst aus der Bezeichnung gelesen)';
COMMENT ON FUNCTION immo_p9g_position_no(text, text, text) IS 'Immo Bildansicht: Lage in der Etage als Reihenfolge von links nach rechts';
COMMENT ON FUNCTION immo_p9g_photo(integer) IS 'Immo Bildansicht: jüngstes Foto eines Hauses (Dokument)';
COMMENT ON FUNCTION immo_p9g_units(integer, date, boolean) IS 'Immo Bildansicht: Einheiten eines Hauses mit Belegung, Mietern, Fläche, Miete und Zählern';
COMMENT ON FUNCTION immo_p9g_meters(integer, integer, date) IS 'Immo Bildansicht: Zähler eines Hauses (Gemeinschaft) oder einer Einheit mit letztem Stand';
COMMENT ON FUNCTION immo_p9g_checks(integer, date) IS 'Immo Bildansicht: Prüfliste des Haus-Assistenten (erfasst oder fehlt)';
COMMENT ON FUNCTION immo_api_visual_portfolio(jsonb) IS 'Immo-API (getImmoVisualPortfolio): Häuser als Karten mit Belegung {owner_id?, on?}';
COMMENT ON FUNCTION immo_api_visual_building(jsonb) IS 'Immo-API (getImmoVisualBuilding): Haus im Schnitt mit Einheiten, Mietern, Zählern, Prüfliste {building_id | unit_id | plot_id, on?}';
COMMENT ON FUNCTION immo_api_visual_tenant(jsonb) IS 'Immo-API (getImmoVisualTenant): Mietverhältnis auf einen Blick {contract_id, on?}';
COMMENT ON FUNCTION immo_api_visual_units_save(jsonb) IS 'Immo-API (saveImmoVisualUnits): Etage und Lage der Einheiten eines Hauses speichern {building_id, units:[{id, floor_number, position_label}]}';
