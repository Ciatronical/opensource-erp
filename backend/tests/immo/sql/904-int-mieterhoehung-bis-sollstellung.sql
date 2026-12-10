-- 904-int-mieterhoehung-bis-sollstellung.sql: Integration (d) Mieterhöhung nach § 558 BGB über Paketgrenzen: Erinnerung (P2 über Sammelstelle P6) -> anlegen -> prüfen
-- -> Schreiben (P6) -> Zugang nach Regel (P6) -> Versand mit Zugangsdatum (P2) -> Zustimmung -> Anwenden -> neue Miete in der nächsten Sollstellung (P3).
-- Frei erfundene Daten (Vergleichsmiete und Kappung wie in Test 302).
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.assert_eq(p_name text, p_actual anyelement, p_expected anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_actual IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'FAIL %: erwartet %, erhalten %', p_name, p_expected, p_actual; END IF;
END $f$;
DO $$
DECLARE
    v_po integer; v_o integer; v_pt integer; v_b integer; v_u integer; v_c integer; v_ri integer; v jsonb; v_com bigint; v_did bigint; v_tpl integer; v_recv date; r record; v_open integer; v_n integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    DELETE FROM settings_immo WHERE setting_code = 'default_region_code';
    INSERT INTO settings_immo (setting_code, value_text, valid_from) VALUES ('default_region_code', 'DE-BB', DATE '2020-01-01');
    INSERT INTO regions_immo (code, name, region_type_code, parent_code, country, valid_from) VALUES ('DE-INT-STADT', 'Teststadt INT', 'municipality', 'DE-BB', 'DE', DATE '2000-01-01');
    INSERT INTO legal_params_immo (param_type_code, region_code, param_key, value_numeric, valid_from, status_code, verified_on, source_name, is_system)
        VALUES ('immo.558.cap_pct.municipality', 'DE-INT-STADT', '', 15, DATE '2000-01-01', 'verified', DATE '2026-01-01', 'Testdaten', true);
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_po;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_po, 'Beispiel Verwaltung INT-D', DATE '2000-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, valid_from) VALUES (v_po, 'INT-D', 'Beispiel INT-D', DATE '2000-01-01') RETURNING id INTO v_o;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_pt;
    INSERT INTO party_names_immo (party_id, name, last_name, first_name, valid_from) VALUES (v_pt, 'Max Mustermann', 'Mustermann', 'Max', DATE '2000-01-01');
    INSERT INTO party_addresses_immo (party_id, address_type_code, street, zipcode, city, valid_from) VALUES (v_pt, 'main', 'Beispielweg 3', '00000', 'Beispielstadt', DATE '2000-01-01');
    INSERT INTO party_addresses_immo (party_id, address_type_code, street, zipcode, city, valid_from) VALUES (v_po, 'main', 'Verwalterstraße 1', '00000', 'Beispielstadt', DATE '2000-01-01');
    INSERT INTO buildings_immo (name, building_type_code, street, zipcode, city, municipality_code, year_built, valid_from) VALUES ('Haus INT-D', 'apartment_building', 'Beispielweg 3', '00000', 'Beispielstadt', 'DE-INT-STADT', 1990, DATE '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_b, 'W1', 'apartment', DATE '2000-01-01') RETURNING id INTO v_u;
    INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (v_u, 'living_area', 60, DATE '2000-01-01');
    INSERT INTO comparative_rents_immo (region_code, source_kind_code, usage_class_code, building_id, rent_per_m2_mid, valid_from, source_name)
        VALUES ('DE-INT-STADT', 'rent_index_simple', 'residential', v_b, 11.00, DATE '2020-01-01', 'Testmietspiegel');
    v := immo_lease_save(jsonb_build_object(
        'contract', jsonb_build_object('contract_type_code', 'lease_residential', 'owner_id', v_o, 'valid_from', '2023-03-01', 'status_code', 'active', 'contract_no', 'INT-D1', 'due_rule_code', 'in_advance_first', 'due_day', 1),
        'lease', jsonb_build_object('usage_class_code', 'residential'), 'terms', jsonb_build_object('rent_model_code', 'free'),
        'parties', jsonb_build_array(jsonb_build_object('party_id', v_pt, 'role_type_code', 'tenant', 'is_primary', true, 'valid_from', '2023-03-01')),
        'objects', jsonb_build_array(jsonb_build_object('unit_id', v_u, 'object_role_code', 'main', 'valid_from', '2023-03-01')),
        'items', jsonb_build_array(jsonb_build_object('item_type_code', 'net_cold_rent', 'position_no', 1, 'amount', 600, 'interval_code', 'monthly', 'valid_from', '2023-03-01', 'counts_as_net_cold_rent', true))));
    v_c := (v ->> 'contract_id')::int;

    -- 1. Erinnerung "Mieterhöhung möglich" erscheint in der Sammelstelle
    v := immo_reminders_collect(DATE '2026-12-08', jsonb_build_object('owner_id', v_o));
    SELECT count(*) INTO v_n FROM jsonb_array_elements(v -> 'items') e WHERE e ->> 'reminder_type' = 'rent_increase_possible' AND (e ->> 'entity_id')::int = v_c;
    PERFORM pg_temp.assert_eq('Erinnerung in der Sammelstelle', v_n, 1);

    -- 2. anlegen und prüfen (Kappung 15 Prozent: 690, Vergleichsmiete 11 EUR je m2: 660)
    v := immo_rent_increase_create(jsonb_build_object('contract_id', v_c, 'increase_kind_code', 'sec_558', 'planned_receipt_on', '2026-12-08', 'effective_from', '2027-03-01',
            'requested_amount', 660, 'justification_means_code', 'rent_index_simple', 'justification_ref', 'Testmietspiegel Feld B2'));
    v_ri := (SELECT id FROM rent_increases_immo WHERE contract_id = v_c);
    PERFORM pg_temp.assert_eq('Entwurf', (SELECT status_code FROM rent_increases_immo WHERE id = v_ri), 'draft');
    v := immo_rent_increase_check(v_ri);
    PERFORM pg_temp.assert_eq('keine sperrenden Befunde', (v -> 'counts' ->> 'blocking')::int, 0);
    FOR r IN SELECT f.id FROM compliance_findings_immo f JOIN compliance_severities_immo s ON s.code = f.severity_code
              WHERE f.entity_type = 'rent_increase' AND f.entity_id = v_ri AND f.status_code = 'open' AND s.requires_confirmation AND NOT f.blocks_finalize LOOP
        PERFORM immo_compliance_confirm(r.id, 1119, 'Praxisabweichung im Test bestätigt');
    END LOOP;
    v := immo_rent_increase_check(v_ri);
    PERFORM pg_temp.assert_eq('versandfähig', (v ->> 'can_send')::boolean, true);

    -- 3. Schreiben (Paket 6): Vorlage der Mieterhöhung, Versand per E-Brief, Zugang nach Regel aus Daten
    SELECT id INTO v_tpl FROM letter_templates_immo WHERE code = 'rent_increase_558' AND active ORDER BY id DESC LIMIT 1;
    IF v_tpl IS NULL THEN RAISE EXCEPTION 'Vorlage rent_increase_558 fehlt'; END IF;
    v := immo_communication_draft(jsonb_build_object('template_id', v_tpl, 'entity', jsonb_build_object('contract_id', v_c, 'rent_increase_id', v_ri)));
    PERFORM pg_temp.assert_eq('Entwurf des Schreibens', (v ->> 'ok')::boolean, true);
    v_com := (v ->> 'communication_id')::bigint;
    -- aus den Daten aufgelöst (Pakete 2 und 6): Kaltmiete, neue Gesamtmiete, Wohnfläche, Objektanschrift, Begründung
    SELECT body_html INTO r FROM communications_immo WHERE id = v_com;
    IF r.body_html NOT LIKE '%600%' OR r.body_html NOT LIKE '%660%' OR r.body_html NOT LIKE '%Beispielweg 3%' THEN RAISE EXCEPTION 'Platzhalter der Mieterhöhung nicht aufgelöst: %', left(r.body_html, 800); END IF;
    v := immo_letter_unresolved(v_com);
    RAISE NOTICE 'offene Platzhalter: %', v;
    PERFORM pg_temp.assert_eq('Schreiben gehört zum Vertrag', (SELECT count(*) FROM communication_links_immo WHERE communication_id = v_com AND entity_type = 'contract' AND entity_id = v_c)::int, 1);
    -- die Vorlage ist rechtlich relevant: Prüfvermerk des Sachbearbeiters (Tor LETTER-TEMPLATE-NOT-REVIEWED)
    PERFORM immo_template_review(v_tpl, 'Test');
    -- offene Platzhalter nachtragen (Daten, die nur der Sachbearbeiter kennt), dann versenden
    SELECT COALESCE(jsonb_object_agg(k, 'Testwert'), '{}'::jsonb) INTO v FROM jsonb_array_elements_text(COALESCE(NULLIF(immo_letter_unresolved(v_com) -> 'unresolved', 'null'::jsonb), immo_letter_unresolved(v_com))) k;
    v := immo_communication_update(jsonb_build_object('communication_id', v_com, 'values', v));
    v := immo_communication_send(jsonb_build_object('communication_id', v_com, 'channel_code', 'eletter'));
    IF NOT COALESCE((v ->> 'ok')::boolean, false) OR COALESCE((v ->> 'blocked')::boolean, false) THEN RAISE EXCEPTION 'Versand des Schreibens: %', left(v::text, 600); END IF;
    v_did := (v ->> 'dispatch_id')::bigint;
    PERFORM immo_dispatch_status(v_did, jsonb_build_object('event_code', 'sent', 'event_at', '2026-12-08T09:00:00+01'));
    v := immo_dispatch_status(v_did, jsonb_build_object('event_code', 'delivered', 'event_at', '2026-12-08T09:30:00+01'));
    v_recv := (v -> 'legal_receipt' ->> 'legal_receipt_at')::timestamptz::date;
    PERFORM pg_temp.assert_eq('Zugang laut Regel', v_recv, DATE '2026-12-08');

    -- 4. Versand der Erhöhung mit dem Zugangsdatum aus Paket 6; Fristen nach § 558b BGB
    v := immo_rent_increase_send(v_ri, v_recv, jsonb_build_array(jsonb_build_object('party_id', v_pt, 'received_on', v_recv, 'delivery_note', 'E-Brief, Zustellung laut Anbieter')));
    PERFORM pg_temp.assert_eq('zugestellt', (SELECT status_code FROM rent_increases_immo WHERE id = v_ri), 'delivered');
    PERFORM pg_temp.assert_eq('Zustimmungsfrist', (SELECT consent_deadline FROM rent_increases_immo WHERE id = v_ri), DATE '2027-02-28');
    PERFORM pg_temp.assert_eq('Fristen angelegt', (SELECT count(*) FROM deadlines_immo WHERE entity_type = 'rent_increase' AND entity_id = v_ri AND status_code = 'open')::int, 2);
    -- vor der Zustimmung bleibt die Sollstellung bei 600
    PERFORM immo_charges_generate(DATE '2027-03-01', DATE '2027-03-31', v_o, NULL, v_c, false, NULL, false, true);
    PERFORM pg_temp.assert_eq('Miete März vor Zustimmung', (SELECT gross_amount FROM charges_immo WHERE contract_id = v_c AND period_from = DATE '2027-03-01' AND charge_kind_code = 'rent'), 600.00);
    DELETE FROM charges_immo WHERE contract_id = v_c AND period_from = DATE '2027-03-01';

    -- 5. Zustimmung, Anwenden, neue Miete in der nächsten Sollstellung
    PERFORM immo_rent_increase_consent(v_ri, v_pt, 'given', DATE '2027-01-10');
    PERFORM immo_rent_increase_apply(v_ri);
    PERFORM pg_temp.assert_eq('wirksam', (SELECT status_code FROM rent_increases_immo WHERE id = v_ri), 'effective');
    v := immo_charges_generate(DATE '2027-02-01', DATE '2027-04-30', v_o, NULL, v_c, false, NULL, false, true);
    PERFORM pg_temp.assert_eq('Februar alte Miete', (SELECT gross_amount FROM charges_immo WHERE contract_id = v_c AND period_from = DATE '2027-02-01' AND charge_kind_code = 'rent'), 600.00);
    PERFORM pg_temp.assert_eq('März neue Miete', (SELECT gross_amount FROM charges_immo WHERE contract_id = v_c AND period_from = DATE '2027-03-01' AND charge_kind_code = 'rent'), 660.00);
    PERFORM pg_temp.assert_eq('April neue Miete', (SELECT gross_amount FROM charges_immo WHERE contract_id = v_c AND period_from = DATE '2027-04-01' AND charge_kind_code = 'rent'), 660.00);
    -- 6. Die Erinnerung ist erledigt, die Sperrfrist (§ 558 Abs. 1 BGB: 15 Monate) verhindert die nächste Erinnerung
    v := immo_reminders_collect(DATE '2027-04-01', jsonb_build_object('owner_id', v_o));
    SELECT count(*) INTO v_n FROM jsonb_array_elements(v -> 'items') e WHERE e ->> 'reminder_type' = 'rent_increase_possible' AND (e ->> 'entity_id')::int = v_c;
    PERFORM pg_temp.assert_eq('keine neue Erinnerung nach Erhöhung', v_n, 0);
    RAISE NOTICE 'OK 904 Mieterhöhung bis zur Sollstellung';
END $$;
ROLLBACK;
