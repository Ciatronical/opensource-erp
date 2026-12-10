-- 505-p4-betrieb.sql: Paket 4, Teil B: Pflichtenkalender aus den Seeds, Erledigung, Energieschätzung (Abnahmebeispiel), Ausweisstatus, Anzeigeangaben, Gewährleistung,
-- Versicherung, Angebote, Übergabeprotokoll, Bewerber mit Löschung. Frei erfundene Daten.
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
    r jsonb; v_b integer := 98001; v_a1 integer; v_a2 integer; v_o1 integer; v_o2 integer; v_o3 integer; v_u integer; i integer; v_item jsonb; v_rec jsonb; v_wo integer; v_q1 integer; v_q2 integer; v_l integer; v_cert integer;
    v_k1 integer; v_ls integer; v_ap integer; v_c integer; v_ap2 integer; v_yr integer := EXTRACT(year FROM CURRENT_DATE)::integer;
BEGIN
    INSERT INTO buildings_immo (id, code, name, building_type_code, year_built, zipcode, valid_from) VALUES (v_b, 'B98', 'Haus Pflichtweg 3', 'apartment_building', 1975, '15345', '2000-01-01');
    FOR i IN 1 .. 7 LOOP INSERT INTO units_immo (id, building_id, unit_no, name, unit_type_code, valid_from) VALUES (98010 + i, v_b, i::text, 'WE ' || i, 'apartment', '2000-01-01'); END LOOP;
    -- Heizung (Einbau 2012) und Heizung (Einbau 2005) mit Pflicht nach § 60b
    INSERT INTO assets_immo (building_id, asset_type_code, name, installed_on, specs, valid_from) VALUES (v_b, 'gas_boiler', 'Kessel neu', '2012-03-01', '{"water_based": true, "heat_pump": false}', '2012-03-01') RETURNING id INTO v_a1;
    INSERT INTO assets_immo (building_id, asset_type_code, name, installed_on, specs, valid_from) VALUES (v_b, 'gas_boiler', 'Kessel alt', '2005-06-01', '{"water_based": true, "heat_pump": false}', '2005-06-01') RETURNING id INTO v_a2;
    INSERT INTO obligations_immo (obligation_type_code, building_id, asset_id, status_code, valid_from) VALUES ('heating_check_60b', v_b, v_a1, 'active', '2012-03-01') RETURNING id INTO v_o1;
    INSERT INTO obligations_immo (obligation_type_code, building_id, asset_id, status_code, valid_from) VALUES ('heating_check_60b', v_b, v_a2, 'active', '2005-06-01') RETURNING id INTO v_o2;
    INSERT INTO obligations_immo (obligation_type_code, building_id, asset_id, status_code, valid_from, last_done_on) VALUES ('heating_service', v_b, v_a1, 'active', '2012-03-01', CURRENT_DATE - 400) RETURNING id INTO v_o3;

    r := immo_obligations_due('2026-12-09', v_b, 3000);
    SELECT x INTO v_item FROM jsonb_array_elements(r -> 'items') x WHERE (x ->> 'obligation_id')::integer = v_o1;
    IF v_item ->> 'due_on' <> '2028-03-01' THEN RAISE EXCEPTION '60b Einbau 2012: %', v_item; END IF;
    SELECT x INTO v_item FROM jsonb_array_elements(r -> 'items') x WHERE (x ->> 'obligation_id')::integer = v_o2;
    IF v_item ->> 'due_on' <> '2027-09-30' THEN RAISE EXCEPTION '60b Einbau 2005: %', v_item; END IF;
    SELECT x INTO v_item FROM jsonb_array_elements(r -> 'items') x WHERE (x ->> 'obligation_id')::integer = v_o3;
    IF v_item ->> 'state' <> 'overdue' OR (v_item ->> 'due_on')::date <> (CURRENT_DATE - 400 + interval '12 months')::date THEN RAISE EXCEPTION 'Wartung überfällig: %', v_item; END IF;
    IF (r -> 'counts' ->> 'overdue')::integer < 1 THEN RAISE EXCEPTION 'counts: %', r -> 'counts'; END IF;
    -- weniger als 6 Einheiten: die Pflicht entfällt
    DELETE FROM units_immo WHERE building_id = v_b AND unit_no IN ('6', '7');
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(immo_obligations_due('2026-12-09', v_b, 3000) -> 'items') x WHERE x ->> 'type_code' = 'heating_check_60b') THEN RAISE EXCEPTION '60b bei 5 Einheiten'; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_obligations_due(CURRENT_DATE, -5)$q$, 'IMMO_BUILDING_NOT_FOUND');
    RAISE NOTICE 'OK pflichtenkalender';

    -- Erledigung
    v_rec := immo_obligation_record(v_o3, CURRENT_DATE - 1, 'passed_with_findings', jsonb_build_object('create_work_order', true));
    IF (v_rec ->> 'next_due_on')::date <> (CURRENT_DATE - 1 + interval '12 months')::date OR (v_rec ->> 'work_order_id') IS NULL THEN RAISE EXCEPTION 'record: %', v_rec; END IF;
    IF NOT (SELECT last_done_on = CURRENT_DATE - 1 FROM obligations_immo WHERE id = v_o3) THEN RAISE EXCEPTION 'last_done_on'; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_obligation_record(%s, CURRENT_DATE + 30, 'passed')$q$, v_o3), 'IMMO_FUTURE_DATE');
    PERFORM pg_temp.expect_fail($q$SELECT immo_obligation_record(-1, CURRENT_DATE, 'passed')$q$, 'IMMO_OBLIGATION_NOT_FOUND');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_obligation_record(%s, CURRENT_DATE, 'quatsch')$q$, v_o3), 'IMMO_PARAM');
    r := immo_asset_obligations_propose(v_a1);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'proposals') x WHERE x ->> 'type_code' = 'heating_service' AND (x ->> 'already_exists')::boolean) THEN RAISE EXCEPTION 'Vorschläge: %', r; END IF;
    RAISE NOTICE 'OK erledigung';

    -- Energieschätzung, Abnahmebeispiel: 420 m² Wohnfläche, Erdgas (Brennwert) 58.000 / 54.000 / 56.000 kWh, KF 1,05 / 1,02 / 1,08
    INSERT INTO climate_factors_immo (zip, month_start, kf, period_months) SELECT '15345', m::date, CASE EXTRACT(year FROM m) WHEN 2021 THEN 1.05 WHEN 2022 THEN 1.02 ELSE 1.08 END, 1 FROM generate_series('2021-01-01'::date, '2023-12-01', interval '1 month') m;
    r := immo_energy_estimate(v_b, 3, jsonb_build_object('living_area_m2', 420, 'hot_water_kind_code', 'central_with_heating', 'periods', jsonb_build_array(
        jsonb_build_object('energy_source_code', 'natural_gas', 'period_from', '2021-01-01', 'period_to', '2021-12-31', 'quantity', 58000, 'measure_unit_code', 'kwh', 'billed_on_hs', true),
        jsonb_build_object('energy_source_code', 'natural_gas', 'period_from', '2022-01-01', 'period_to', '2022-12-31', 'quantity', 54000, 'measure_unit_code', 'kwh', 'billed_on_hs', true),
        jsonb_build_object('energy_source_code', 'natural_gas', 'period_from', '2023-01-01', 'period_to', '2023-12-31', 'quantity', 56000, 'measure_unit_code', 'kwh', 'billed_on_hs', true))), '2024-06-01');
    IF NOT (r ->> 'ok')::boolean THEN RAISE EXCEPTION 'Schätzung: %', r; END IF;
    IF (r ->> 'an_m2')::numeric <> 504.00 OR (r ->> 'final_kwh_m2')::numeric <> 105.04 OR (r ->> 'pe_kwh_m2')::numeric <> 115.54 OR (r ->> 'co2_kg_m2')::numeric <> 25.21 OR r ->> 'efficiency_class_code' <> 'D' THEN RAISE EXCEPTION 'Kennwerte: %', r; END IF;
    IF (r -> 'per_source' -> 0 ->> 'annual_kwh')::numeric <> 52938.00 OR (r ->> 'co2_costaufg_hint_kg_per_m2_living')::numeric <> 26.9 THEN RAISE EXCEPTION 'Mittel/Hinweis: %', r; END IF;
    IF NOT (r ->> 'is_unofficial')::boolean OR (r ->> 'notice_text') IS NULL OR NOT (r ->> 'reliable')::boolean THEN RAISE EXCEPTION 'inoffiziell: %', r; END IF;
    IF (SELECT COUNT(*) FROM energy_estimate_inputs_immo WHERE estimate_id = (r ->> 'estimate_id')::integer) <> 3 OR NOT (SELECT is_unofficial FROM energy_estimates_immo WHERE id = (r ->> 'estimate_id')::integer) THEN RAISE EXCEPTION 'gespeichert'; END IF;
    IF (SELECT hi_kwh FROM energy_estimate_inputs_immo WHERE estimate_id = (r ->> 'estimate_id')::integer AND period_from = '2021-01-01') <> 52200 THEN RAISE EXCEPTION 'Heizwert'; END IF;
    -- fehlende Klimafaktoren, fehlende Wohnfläche
    r := immo_energy_estimate(v_b, 3, jsonb_build_array(jsonb_build_object('energy_source_code', 'natural_gas', 'period_from', '2019-01-01', 'period_to', '2019-12-31', 'quantity', 1000, 'measure_unit_code', 'kwh', 'billed_on_hs', true)), '2024-06-01', false);
    IF (r ->> 'ok')::boolean OR r -> 'error' ->> 'code' <> 'MISSING_CLIMATE_FACTOR' THEN RAISE EXCEPTION 'ohne Klimafaktor: %', r; END IF;
    IF (immo_energy_estimate(v_b, 3, NULL) -> 'error' ->> 'code') <> 'NO_CONSUMPTION_SOURCE' THEN RAISE EXCEPTION 'ohne Quelle'; END IF;
    -- kurze Periode: unzuverlässig
    r := immo_energy_estimate(v_b, 1, jsonb_build_object('living_area_m2', 420, 'periods', jsonb_build_array(jsonb_build_object('energy_source_code', 'natural_gas', 'period_from', '2023-01-01', 'period_to', '2023-12-31', 'quantity', 56000, 'billed_on_hs', true))), '2024-06-01', false);
    IF (r ->> 'reliable')::boolean OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'warnings') w WHERE w ->> 'code' = 'PERIOD_TOO_SHORT') THEN RAISE EXCEPTION 'PERIOD_TOO_SHORT: %', r; END IF;
    BEGIN UPDATE energy_estimates_immo SET is_unofficial = false; RAISE EXCEPTION 'is_unofficial änderbar'; EXCEPTION WHEN OTHERS THEN IF SQLERRM = 'is_unofficial änderbar' THEN RAISE; END IF; END;
    RAISE NOTICE 'OK energieschaetzung';

    -- Ausweisstatus und Anzeigeangaben
    INSERT INTO energy_certificates_immo (building_id, scope_code, kind_code, registry_no, building_year, final_energy_kwh_m2, efficiency_class_code, valid_from, valid_to)
    VALUES (v_b, 'whole_building', 'consumption', NULL, 1975, 105.0, 'D', '2016-01-01', CURRENT_DATE - 10) RETURNING id INTO v_cert;
    DELETE FROM units_immo WHERE building_id = v_b AND unit_no = '5';
    r := immo_energy_certificate_status(v_b, CURRENT_DATE);
    IF NOT (r -> 'certificates' -> 0 ->> 'expired')::boolean OR NOT (r -> 'certificates' -> 0 ->> 'registry_no_missing')::boolean OR r ->> 'kind_required' <> 'demand' OR (r -> 'certificates' -> 0 ->> 'kind_ok')::boolean THEN RAISE EXCEPTION 'Ausweisstatus: %', r; END IF;
    INSERT INTO energy_certificate_carriers_immo (energy_certificate_id, energy_source_code, is_main) VALUES (v_cert, 'natural_gas', true);
    INSERT INTO listings_immo (unit_id, energy_certificate_id, status_code, title, valid_from) VALUES (98011, v_cert, 'draft', 'Wohnung', CURRENT_DATE) RETURNING id INTO v_l;
    r := immo_listing_energy_disclosure(v_l);
    IF NOT (r ->> 'complete')::boolean OR (r -> 'fields' ->> 'efficiency_class_code') <> 'D' OR (r ->> 'text') IS NULL THEN RAISE EXCEPTION 'Anzeigeangaben: %', r; END IF;
    UPDATE energy_certificates_immo SET efficiency_class_code = NULL WHERE id = v_cert;
    r := immo_listing_energy_disclosure(v_l);
    IF (r ->> 'complete')::boolean OR NOT (r -> 'missing') ? 'efficiency_class_code' OR (SELECT energy_disclosure_complete FROM listings_immo WHERE id = v_l) THEN RAISE EXCEPTION 'Anzeigeangaben fehlen: %', r; END IF;
    RAISE NOTICE 'OK energieausweis';

    -- Gewährleistung und Versicherung
    INSERT INTO warranties_immo (building_id, trade_code, description, basis_code, months, status_code, valid_from, valid_to) VALUES (v_b, NULL, 'Dach', (SELECT code FROM warranty_bases_immo ORDER BY sort LIMIT 1), 60, 'running', CURRENT_DATE - 1700, CURRENT_DATE + 60);
    r := immo_warranty_deadlines(CURRENT_DATE, 365);
    IF jsonb_array_length(r -> 'items') <> 1 OR r -> 'items' -> 0 ->> 'state' <> 'due' OR NOT (r -> 'items' -> 0 ->> 'reminder_due')::boolean THEN RAISE EXCEPTION 'Gewährleistung: %', r; END IF;
    INSERT INTO contracts_immo (contract_type_code, title, notice_months, valid_from) VALUES ('insurance', 'Gebäudeversicherung', 3, '2020-01-01') RETURNING id INTO v_c;
    INSERT INTO insurance_policies_immo (contract_id, branch_code, policy_no, main_due_month, main_due_day, usage_declared) VALUES (v_c, (SELECT code FROM insurance_branches_immo ORDER BY sort LIMIT 1), 'P1', EXTRACT(month FROM CURRENT_DATE + 100)::integer, 1, 'Wohnen');
    INSERT INTO contract_objects_immo (contract_id, building_id, valid_from) VALUES (v_c, v_b, '2020-01-01');
    r := immo_insurance_deadlines(CURRENT_DATE, 400);
    IF jsonb_array_length(r -> 'items') <> 1 OR (r -> 'items' -> 0 ->> 'notice_by')::date >= (r -> 'items' -> 0 ->> 'main_due_on')::date THEN RAISE EXCEPTION 'Versicherung: %', r; END IF;
    RAISE NOTICE 'OK gewaehrleistung-versicherung';

    -- Auftrag und Angebote
    INSERT INTO work_orders_immo (title, kind_code, status_code, building_id, budget_amount, valid_from) VALUES ('Dach reparieren', 'repair', 'quote_requested', v_b, 5000, CURRENT_DATE) RETURNING id INTO v_wo;
    INSERT INTO vendor (name, taxzone_id, currency_id) VALUES ('V1', (SELECT min(id) FROM tax_zones), (SELECT min(id) FROM currencies)) RETURNING id INTO v_ap;
    INSERT INTO vendor (name, taxzone_id, currency_id) VALUES ('V2', (SELECT min(id) FROM tax_zones), (SELECT min(id) FROM currencies)) RETURNING id INTO v_ap2;
    INSERT INTO quotes_immo (work_order_id, vendor_id, net_amount) VALUES (v_wo, v_ap, 6000) RETURNING id INTO v_q1;
    INSERT INTO quotes_immo (work_order_id, vendor_id, net_amount) VALUES (v_wo, v_ap2, 4500) RETURNING id INTO v_q2;
    r := immo_quote_accept(v_q1);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'warnings') w WHERE w ->> 'code' = 'OVER_BUDGET') THEN RAISE EXCEPTION 'OVER_BUDGET: %', r; END IF;
    r := immo_quote_accept(v_q2);
    IF (SELECT COUNT(*) FROM quotes_immo WHERE work_order_id = v_wo AND is_accepted) <> 1 OR (SELECT vendor_id FROM work_orders_immo WHERE id = v_wo) <> v_ap2 OR (SELECT status_code FROM work_orders_immo WHERE id = v_wo) <> 'approved' THEN RAISE EXCEPTION 'Angebot annehmen'; END IF;
    RAISE NOTICE 'OK angebote';

    -- Übergabeprotokoll Einzug mit Schlüssel, Zähler, Mangel
    INSERT INTO parties_immo (id, party_type_code) VALUES (98201, 'natural_person');
    INSERT INTO locking_systems_immo (building_id, name, valid_from) VALUES (v_b, 'Schließanlage', '2020-01-01') RETURNING id INTO v_ls;
    INSERT INTO keys_immo (locking_system_id, key_type_code, key_no, unit_id, status_code, valid_from) VALUES (v_ls, 'unit_door', 'S1', 98011, 'in_stock', '2020-01-01') RETURNING id INTO v_k1;
    r := immo_handover_create(98011, 'move_in', '2026-12-01', NULL, 98201, jsonb_build_array(jsonb_build_object('party_id', 98201, 'role_type_code', 'tenant')),
        jsonb_build_array(jsonb_build_object('element_code', 'walls', 'condition_code', 'damaged', 'description', 'Riss im Putz', 'estimated_cost', 200), jsonb_build_object('element_code', 'floor', 'condition_code', 'good')),
        jsonb_build_array(jsonb_build_object('meter_no', 'Z-1', 'reading_value', 1234.5, 'measure_unit_code', 'kwh')), jsonb_build_array(jsonb_build_object('key_id', v_k1)), jsonb_build_object('create_defects', true, 'complete', true));
    IF NOT (r ->> 'ok')::boolean OR jsonb_array_length(r -> 'defects_created') <> 1 OR (r -> 'keys' ->> 'issued')::integer <> 1 OR r ->> 'registration_due_on' <> '2026-12-15' THEN RAISE EXCEPTION 'Einzug: %', r; END IF;
    IF (SELECT status_code FROM keys_immo WHERE id = v_k1) <> 'issued' OR (SELECT COUNT(*) FROM handover_items_immo WHERE handover_id = (r ->> 'handover_id')::integer) <> 2 OR (SELECT COUNT(*) FROM handover_readings_immo WHERE handover_id = (r ->> 'handover_id')::integer) <> 1 THEN RAISE EXCEPTION 'Einzug Daten'; END IF;
    IF NOT EXISTS (SELECT 1 FROM obligations_immo WHERE unit_id = 98011 AND obligation_type_code = 'registration_notice' AND next_due_on = '2026-12-15') THEN RAISE EXCEPTION 'Meldepflicht'; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_handover_create(98011, 'move_in', '2026-12-01')$q$, 'IMMO_DUPLICATE_HANDOVER');
    PERFORM pg_temp.expect_fail($q$SELECT immo_handover_create(-1, 'move_in', '2026-12-01')$q$, 'IMMO_UNIT_NOT_FOUND');
    PERFORM pg_temp.expect_fail($q$SELECT immo_handover_create(98011, 'quatsch', '2026-12-01')$q$, 'IMMO_KIND_NOT_FOUND');
    PERFORM pg_temp.expect_fail($q$SELECT immo_handover_create(98012, 'move_in', '2026-12-02', 999999)$q$, 'IMMO_CONTRACT_UNIT_MISMATCH');
    -- Auszug: Schlüssel nicht zurückgegeben
    r := immo_handover_create(98011, 'move_out', '2027-06-30', NULL, 98201, '[]', '[]', '[]', '[]');
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'warnings') w WHERE w ->> 'code' = 'KEY_NOT_RETURNED') THEN RAISE EXCEPTION 'KEY_NOT_RETURNED: %', r; END IF;
    r := immo_handover_create(98011, 'key_only', '2027-07-01', NULL, 98201, '[]', '[]', '[]', jsonb_build_array(jsonb_build_object('key_id', v_k1, 'returned', true)));
    RAISE NOTICE 'OK uebergabe';

    -- Bewerber und Löschung
    INSERT INTO applicants_immo (listing_id, unit_id, contact_name, contact_email, status_code) VALUES (v_l, 98011, 'Erika Beispiel', 'e@example.invalid', 'inquiry') RETURNING id INTO i;
    r := immo_applicant_set_status(i, 'declined_by_landlord', 'zu hohe Anforderungen');
    IF (r ->> 'delete_after')::date <> (CURRENT_DATE + interval '6 months')::date THEN RAISE EXCEPTION 'Löschfrist: %', r; END IF;
    IF (immo_applicants_purge(CURRENT_DATE) ->> 'purged')::integer <> 0 THEN RAISE EXCEPTION 'zu früh gelöscht'; END IF;
    UPDATE applicants_immo SET delete_after = CURRENT_DATE - 1 WHERE id = i;
    r := immo_applicants_purge(CURRENT_DATE);
    IF (r ->> 'purged')::integer <> 1 OR (SELECT contact_name || coalesce(contact_email,'') FROM applicants_immo WHERE id = i) IS NOT NULL OR (SELECT anonymized_on FROM applicants_immo WHERE id = i) IS NULL THEN RAISE EXCEPTION 'Löschung: %', r; END IF;
    IF (immo_applicants_purge(CURRENT_DATE) ->> 'purged')::integer <> 0 THEN RAISE EXCEPTION 'Löschung nicht idempotent'; END IF;
    RAISE NOTICE 'OK bewerber';
END
$$;
ROLLBACK;
