-- 901-int-haus-bis-mietkonto.sql: Integration (a) Haus über den Assistenten anlegen -> Mietverträge (P2) -> Sollstellung (P3) -> Bankumsatz buchen (P3)
-- -> Rechtsprüfung der Abrechnung -> Nachzahlung als Sollstellung -> Mietkonto stimmt -> Periodenabschluss sperrt -> Taktgeber idempotent.
-- Die Abrechnung 2026 läuft über die echte Berechnung (immo_settlement_calculate) und das echte Festschreiben (Tor, Bestätigung, Sollstellung);
-- nur die alte, nicht zugestellte Abrechnung 2024 (Fristbefund) ist als Testzeile gesetzt, weil der Vertrag erst 2026 beginnt. Frei erfundene Daten.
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
DO $$
DECLARE
    v_p integer; v_owner integer; v_ta integer; v_tb integer; v_draft integer; v jsonb; v_bld integer; v_u1 integer; v_u2 integer; v_ca integer; v_cb integer;
    v_bt integer; v_n integer; v_sum numeric; v_bg integer; v_s integer; v_s_old integer; v_chg jsonb; v_acct jsonb; v_pay numeric; v_run jsonb; v_find integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Beispiel Hausverwaltung GmbH', DATE '2015-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'INT-A', 'Beispiel GmbH', 'own', DATE '2015-01-01') RETURNING id INTO v_owner;
    INSERT INTO ledger_bank_accounts_immo (owner_id, purpose_code, bank_account_id, use_for_matching, valid_from)
        VALUES (v_owner, 'rent_collection', (SELECT id FROM bank_accounts WHERE chart_id = 12 ORDER BY id LIMIT 1), true, DATE '2015-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_ta;
    INSERT INTO party_names_immo (party_id, name, last_name, first_name, valid_from) VALUES (v_ta, 'Max Mustermann', 'Mustermann', 'Max', DATE '2020-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_tb;
    INSERT INTO party_names_immo (party_id, name, last_name, first_name, valid_from) VALUES (v_tb, 'Erika Mustermann', 'Mustermann', 'Erika', DATE '2020-01-01');

    -- 1. Assistent: Entwurf -> Schritte -> Prüfung -> Übernahme
    v := immo_wizard_start('create_building', NULL, v_owner, NULL, 'Haus Integrationstest', DATE '2015-01-01');
    v_draft := (v ->> 'draft_id')::integer;
    PERFORM immo_wizard_save(v_draft, 'plot', '{"name":"Flurstück Integrationstest"}'::jsonb);
    PERFORM immo_wizard_save(v_draft, 'master', '{"name":"Haus Integrationstest","building_type_code":"apartment_building","street":"Beispielstraße 1","zipcode":"00000","city":"Beispielstadt","year_built":1995}'::jsonb);
    PERFORM immo_wizard_save(v_draft, 'units', '[{"name":"Wohnung 1","unit_type_code":"apartment","living_area":60,"persons":2},{"name":"Wohnung 2","unit_type_code":"apartment","living_area":50}]'::jsonb);
    PERFORM immo_wizard_save(v_draft, 'media', '{"electricity":{"supplier":"Beispiel Energie"}}'::jsonb);
    v := immo_wizard_apply(v_draft, true);
    PERFORM pg_temp.assert_eq('Vorschau', (v ->> 'dry_run')::boolean, true);
    PERFORM pg_temp.assert_eq('Vorschau schreibt nichts', (SELECT count(*) FROM buildings_immo WHERE name = 'Haus Integrationstest')::int, 0);
    v := immo_wizard_apply(v_draft, false);
    v := v -> 'result';
    v_bld := (v ->> 'building_id')::integer;
    PERFORM pg_temp.assert_eq('Haus', (SELECT name FROM buildings_immo WHERE id = v_bld), 'Haus Integrationstest');
    PERFORM pg_temp.assert_eq('Einheiten', jsonb_array_length(v -> 'unit_ids'), 2);
    PERFORM pg_temp.assert_eq('Kennzahlen', (v ->> 'metrics_created')::int, 3);
    PERFORM pg_temp.assert_eq('nicht übernommene Schritte genannt', v -> 'steps_not_applied', '["media"]'::jsonb);
    PERFORM pg_temp.assert_eq('Eigentum', (SELECT holder_owner_id FROM ownerships_immo WHERE building_id = v_bld), v_owner);
    PERFORM pg_temp.assert_eq('Entwurf übernommen', (SELECT is_completed FROM setup_drafts_immo WHERE id = v_draft), true);
    PERFORM pg_temp.assert_eq('Fläche', (SELECT value FROM unit_metrics_immo WHERE unit_id = (v -> 'unit_ids' ->> 0)::int AND metric_type_code = 'living_area'), 60.00);
    PERFORM pg_temp.expect_fail(format('SELECT immo_wizard_apply(%s, false)', v_draft), 'IMMO_WIZARD_COMPLETED');
    v_u1 := (v -> 'unit_ids' ->> 0)::int; v_u2 := (v -> 'unit_ids' ->> 1)::int;

    -- 2. Mietverträge über die Vertragsfunktion des Pakets 2
    v := immo_lease_save(jsonb_build_object(
        'contract', jsonb_build_object('contract_type_code', 'lease_residential', 'owner_id', v_owner, 'valid_from', '2026-01-01', 'status_code', 'active', 'contract_no', 'INT-1', 'payment_reference', 'MIETEINT1', 'due_rule_code', 'in_advance_first', 'due_day', 1),
        'lease', jsonb_build_object('usage_class_code', 'residential'),
        'terms', jsonb_build_object('rent_model_code', 'free'),
        'parties', jsonb_build_array(jsonb_build_object('party_id', v_ta, 'role_type_code', 'tenant', 'is_primary', true, 'valid_from', '2026-01-01'), jsonb_build_object('party_id', v_p, 'role_type_code', 'landlord', 'valid_from', '2026-01-01')),
        'objects', jsonb_build_array(jsonb_build_object('unit_id', v_u1, 'object_role_code', 'main', 'valid_from', '2026-01-01')),
        'items', jsonb_build_array(
            jsonb_build_object('item_type_code', 'net_cold_rent', 'position_no', 1, 'amount', 500, 'interval_code', 'monthly', 'valid_from', '2026-01-01', 'counts_as_net_cold_rent', true),
            jsonb_build_object('item_type_code', 'prepayment_operating', 'position_no', 2, 'amount', 150, 'interval_code', 'monthly', 'valid_from', '2026-01-01'))));
    v_ca := (v ->> 'contract_id')::int;
    v := immo_lease_save(jsonb_build_object(
        'contract', jsonb_build_object('contract_type_code', 'lease_residential', 'owner_id', v_owner, 'valid_from', '2026-01-01', 'status_code', 'active', 'contract_no', 'INT-2', 'due_rule_code', 'in_advance_first', 'due_day', 1),
        'lease', jsonb_build_object('usage_class_code', 'residential'),
        'terms', jsonb_build_object('rent_model_code', 'free'),
        'parties', jsonb_build_array(jsonb_build_object('party_id', v_tb, 'role_type_code', 'tenant', 'is_primary', true, 'valid_from', '2026-01-01'), jsonb_build_object('party_id', v_p, 'role_type_code', 'landlord', 'valid_from', '2026-01-01')),
        'objects', jsonb_build_array(jsonb_build_object('unit_id', v_u2, 'object_role_code', 'main', 'valid_from', '2026-01-01')),
        'items', jsonb_build_array(
            jsonb_build_object('item_type_code', 'net_cold_rent', 'position_no', 1, 'amount', 400, 'interval_code', 'monthly', 'valid_from', '2026-01-01', 'counts_as_net_cold_rent', true),
            jsonb_build_object('item_type_code', 'prepayment_operating', 'position_no', 2, 'amount', 120, 'interval_code', 'monthly', 'valid_from', '2026-01-01'))));
    v_cb := (v ->> 'contract_id')::int;

    -- 3. Sollstellung Januar bis November (11 Monate je Vertrag und Position)
    v := immo_charges_generate(DATE '2026-01-01', DATE '2026-11-30', v_owner, NULL, NULL, false, NULL, false, true);
    PERFORM pg_temp.assert_eq('Sollstellungen', (v ->> 'created')::int, 44);
    PERFORM pg_temp.assert_eq('Summe A', (SELECT sum(gross_amount) FROM charges_immo WHERE contract_id = v_ca), 7150.00);
    PERFORM pg_temp.assert_eq('Summe B', (SELECT sum(gross_amount) FROM charges_immo WHERE contract_id = v_cb), 5720.00);
    v := immo_charges_generate(DATE '2026-01-01', DATE '2026-11-30', v_owner, NULL, NULL, false, NULL, false, true);
    PERFORM pg_temp.assert_eq('idempotent', (v ->> 'created')::int, 0);

    -- 4. Bankumsatz: Januarmiete mit Referenz, sichere Zuordnung wird gebucht
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, remote_account_number, purpose, local_bank_account_id, currency_id)
        VALUES (DATE '2026-01-03', DATE '2026-01-03', 650, 'Max Mustermann', 'DE00 0000 0000 0000 0000 00', 'Miete MIETEINT1 Januar', (SELECT id FROM bank_accounts WHERE chart_id = 12 ORDER BY id LIMIT 1), 1) RETURNING id INTO v_bt;
    v := immo_payments_book_safe(v_owner, NULL, NULL, NULL, NULL, 100, false);
    PERFORM pg_temp.assert_eq('gebucht', (v ->> 'booked_count')::int, 1);
    PERFORM pg_temp.assert_eq('Zahlung', (SELECT sum(amount) FROM payments_immo WHERE bank_transaction_id = v_bt), 650.00);
    PERFORM pg_temp.assert_eq('Januar beglichen', (SELECT sum(allocated_amount) FROM charges_immo WHERE contract_id = v_ca AND period_from = DATE '2026-01-01'), 650.00);

    -- 5. Mietkonto: Soll 7150, Haben 650, Rest 6500
    v_acct := immo_account_statement(v_ca, DATE '2026-01-01', DATE '2026-12-31', NULL);
    RAISE NOTICE 'Mietkonto: %', left(v_acct::text, 400);
    PERFORM pg_temp.assert_eq('Mietkonto offen', (SELECT COALESCE(sum(gross_amount - COALESCE(allocated_amount, 0)), 0) FROM charges_immo WHERE contract_id = v_ca), 6500.00);

    -- 6. Abrechnung 2026 über die echte Berechnung: Grundsteuer 2.400 nach Fläche (60 zu 50), Schornsteinfeger 600 direkt an Wohnung 1
    INSERT INTO billing_groups_immo (code, name, valid_from, owner_id, billing_group_type_code) VALUES ('INT-BG', 'Abrechnungskreis Integrationstest', DATE '2015-01-01', v_owner, 'building') RETURNING id INTO v_bg;
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (v_bg, v_bld, DATE '2015-01-01');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('property_tax', v_bg, 'Grundsteuer 2026', DATE '2026-01-01', DATE '2026-12-31', 2400.00, 'confirmed');
    INSERT INTO cost_items_immo (cost_type_code, unit_id, title, period_from, period_to, amount_gross, status_code) VALUES ('chimney_sweep', v_u1, 'Schornsteinfeger Wohnung 1', DATE '2026-01-01', DATE '2026-12-31', 600.00, 'confirmed');
    v := immo_settlement_create(jsonb_build_object('billing_group_id', v_bg, 'period_from', '2026-01-01', 'period_to', '2026-12-31', 'settlement_kind_code', 'operating_costs'));
    v_s := COALESCE((v ->> 'settlement_id')::integer, (v #>> '{settlement,id}')::integer, (v ->> 'id')::integer);
    PERFORM pg_temp.assert_eq('Abrechnung angelegt', v_s IS NOT NULL, true);
    v := immo_settlement_calculate(v_s, '{"as_of":"2026-12-09"}');
    PERFORM pg_temp.assert_eq('berechnet', v ->> 'status', 'calculated');
    PERFORM pg_temp.assert_eq('Anteil A', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_ca), 1909.09);
    PERFORM pg_temp.assert_eq('Anteil B', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_cb), 1090.91);
    PERFORM pg_temp.assert_eq('Nachzahlung A (Vorauszahlung = Sollstellungen Januar bis November: 1.650,00)', (SELECT balance FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_ca), 259.09);
    PERFORM pg_temp.assert_eq('Guthaben B (Vorauszahlung 1.320,00)', (SELECT balance FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_cb), -229.09);
    -- ein alter Zeitraum, dessen Frist (zwölf Monate nach Periodenende) verstrichen ist und der nicht zugestellt wurde (Testzeile)
    INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, owner_id, period_from, period_to, status_code, is_locked, version_no)
        VALUES (v_bg, 'operating_costs', v_owner, DATE '2024-01-01', DATE '2024-12-31', 'final', false, 1) RETURNING id INTO v_s_old;
    INSERT INTO settlement_tenants_immo (settlement_id, unit_id, contract_id, party_id, use_from, use_to, total_costs, prepay_used, balance)
        VALUES (v_s_old, v_u1, v_ca, v_ta, DATE '2024-01-01', DATE '2024-12-31', 1000, 900, 100);
    UPDATE settlements_immo SET is_locked = true WHERE id = v_s_old;
    v_run := immo_compliance_run('settlement', v_s_old, 'manual', '{}'::jsonb);
    SELECT count(*) INTO v_find FROM compliance_findings_immo f WHERE f.entity_type = 'settlement' AND f.entity_id = v_s_old AND f.status_code = 'open' AND f.rule_code = 'SETTLEMENT-DEADLINE-EXCEEDED';
    PERFORM pg_temp.assert_eq('Fristüberschreitung erkannt', v_find, 1);
    v_run := immo_compliance_run('settlement', v_s, 'manual', '{"as_of":"2026-12-09"}'::jsonb);
    PERFORM pg_temp.assert_eq('laufende Abrechnung ohne Fristbefund', (SELECT count(*) FROM compliance_findings_immo f WHERE f.entity_type = 'settlement' AND f.entity_id = v_s AND f.rule_code = 'SETTLEMENT-DEADLINE-EXCEEDED')::int, 0);
    -- Warnungen bestätigen, dann festschreiben (Tor); die Sollstellung des Saldos entsteht dabei genau einmal
    FOR v_n IN SELECT (f ->> 'id')::integer FROM jsonb_array_elements(v_run -> 'findings') f WHERE f ->> 'status_code' = 'open' AND (f ->> 'confirmable')::boolean AND (f ->> 'severity_code') IN ('blocking', 'warning') LOOP
        PERFORM immo_compliance_confirm(v_n, 'Im Integrationstest bewusst bestätigt');
    END LOOP;
    -- Klärungspunkte des Assistenten (Mieterstand), durch die Mietverträge inzwischen erledigt
    FOR v_n IN SELECT c.id FROM clarifications_immo c JOIN clarification_statuses_immo st ON st.code = c.status_code AND st.is_open WHERE c.topic_code = 'tenancy_status' AND c.entity_id IN (v_u1, v_u2) LOOP
        PERFORM immo_clarification_dismiss(v_n, 'Mietverträge sind inzwischen angelegt');
    END LOOP;
    v := immo_settlement_finalize(v_s, NULL, '[]'::jsonb);
    PERFORM pg_temp.assert_eq('festgeschrieben', (SELECT status_code FROM settlements_immo WHERE id = v_s), 'final');

    -- 7. Nachzahlung und Guthaben als Sollstellung (Paket 3 liest das Ergebnis des Pakets 1)
    PERFORM pg_temp.assert_eq('Abrechnungs-Sollstellungen', (SELECT count(*) FROM charges_immo WHERE settlement_id = v_s)::int, 2);
    PERFORM pg_temp.assert_eq('Nachzahlung A', (SELECT gross_amount FROM charges_immo WHERE settlement_id = v_s AND contract_id = v_ca), 259.09);
    PERFORM pg_temp.assert_eq('Guthaben B', (SELECT gross_amount FROM charges_immo WHERE settlement_id = v_s AND contract_id = v_cb), -229.09);
    v_chg := immo_charges_from_settlement(v_s, NULL);
    PERFORM pg_temp.assert_eq('idempotent', (v_chg ->> 'created')::int, 0);
    PERFORM pg_temp.assert_eq('Mietkonto A mit Nachzahlung', (SELECT sum(gross_amount - COALESCE(allocated_amount, 0)) FROM charges_immo WHERE contract_id = v_ca AND status_code <> 'cancelled'), 6759.09);

    -- 8. Periodenabschluss Januar: Vorschau schreibt nichts, Festschreiben sperrt Änderungen im Zeitraum
    v := immo_period_close(v_owner, DATE '2026-01-01', DATE '2026-01-31', 'month', true);
    PERFORM pg_temp.assert_eq('Vorschau Abschluss', (v ->> 'dry_run')::boolean, true);
    PERFORM pg_temp.assert_eq('Vorschau schreibt nicht', (SELECT count(*) FROM period_closings_immo WHERE owner_id = v_owner)::int, 0);
    v := immo_period_close(v_owner, DATE '2026-01-01', DATE '2026-01-31', 'month', false);
    PERFORM pg_temp.assert_eq('Abschluss', (SELECT status_code FROM period_closings_immo WHERE owner_id = v_owner), 'closed');
    PERFORM pg_temp.expect_fail(format('SELECT immo_charge_cancel(%s, ''Test der Sperre'')', (SELECT id FROM charges_immo WHERE contract_id = v_cb AND period_from = DATE '2026-01-01' AND charge_kind_code = 'rent')), 'IMMO_PERIOD_CLOSED');

    -- 9. Taktgeber: erzeugt die Dezember-Sollstellung (4), ein zweiter Lauf nichts mehr
    v := immo_tick('{"today":"2026-12-09","recommendations":false}'::jsonb);
    PERFORM pg_temp.assert_eq('Tick ok', (v ->> 'ok')::boolean, true);
    PERFORM pg_temp.assert_eq('Tick Fehler', jsonb_array_length(v -> 'errors'), 0);
    PERFORM pg_temp.assert_eq('Tick Sollstellung Dezember', (SELECT count(*) FROM charges_immo WHERE owner_id = v_owner AND period_from = DATE '2026-12-01')::int, 4);
    v := immo_tick('{"today":"2026-12-09","recommendations":false}'::jsonb);
    PERFORM pg_temp.assert_eq('Tick zweiter Lauf', (v -> 'steps' ->> 'charges_created')::int, 0);
    RAISE NOTICE 'OK 901-int-haus-bis-mietkonto';
END $$;
ROLLBACK;
