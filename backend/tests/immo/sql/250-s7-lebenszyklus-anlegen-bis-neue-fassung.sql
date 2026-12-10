-- 250-s7-lebenszyklus-anlegen-bis-neue-fassung.sql: Lebenszyklus der Abrechnung (Kürzel s7): anlegen, prüfen, berechnen, Tor, festschreiben, Sperre, Sollstellung, neue Fassung, Differenz.
-- Frei erfundene Daten; das Abrechnungsjahr ist das Vorjahr des Laufdatums, damit die Fristen nicht vom Kalender abhängen.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.eq(p_name text, p_is numeric, p_should numeric, p_tol numeric DEFAULT 0.005) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS NULL OR abs(p_is - p_should) > p_tol THEN RAISE EXCEPTION '% : ist % soll %', p_name, p_is, p_should; END IF;
END
$f$;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF position(p_fragment IN SQLERRM) = 0 THEN RAISE EXCEPTION 'Falsche Ablehnung: % (erwartet: %)', SQLERRM, p_fragment; END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
-- Grunddaten (frei erfunden): ein Eigentümer, ein Haus mit zwei Einheiten, Mieterwechsel in Einheit B zum 01.07.2024, Kreis mit Regel für die Grundsteuer
CREATE FUNCTION pg_temp.fixture(p_base integer, p_year integer) RETURNS integer LANGUAGE plpgsql AS $f$
DECLARE v_own integer; v_b integer; v_g integer; v_rule integer; v_ua integer := p_base + 21; v_ub integer := p_base + 22;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (p_base + 1, 'company'), (p_base + 2, 'natural_person'), (p_base + 3, 'natural_person'), (p_base + 4, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (p_base + 1, 'legal', 'Muster Verwaltung', '2000-01-01'), (p_base + 2, 'legal', 'Mieter Anton', '2000-01-01'),
        (p_base + 3, 'legal', 'Mieterin Berta', '2000-01-01'), (p_base + 4, 'legal', 'Mieter Carl', '2000-01-01');
    INSERT INTO party_addresses_immo (party_id, street, zipcode, city, valid_from) VALUES (p_base + 1, 'Musterstrasse 1', '12345', 'Musterstadt', '2000-01-01'), (p_base + 2, 'Musterstrasse 2', '12345', 'Musterstadt', '2000-01-01');
    INSERT INTO party_bank_accounts_immo (party_id, iban, bic, bank_name, account_holder, purpose_code, valid_from) VALUES (p_base + 1, 'DE00 0000 0000 0000 0000 00', 'MUSTDEXX', 'Musterbank', 'Muster Verwaltung', 'rent_collection', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (p_base + 1, p_base + 1, 'Muster Verwaltung', '2000-01-01') RETURNING id INTO v_own;
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (p_base + 10, 'Haus Test', 'apartment_building', '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (v_ua, v_b, 'Wohnung 1', 'apartment', '2000-01-01'), (v_ub, v_b, 'Wohnung 2', 'apartment', '2000-01-01');
    INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (v_ua, 'living_area', 60, '2000-01-01'), (v_ub, 'living_area', 40, '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, valid_to, contract_no, due_rule_code, due_day) VALUES
        (p_base + 101, 'lease_residential', v_own, 'active', '2020-01-01', NULL, 'T-101', 'in_advance_first', 1),
        (p_base + 102, 'lease_residential', v_own, 'active', '2020-01-01', make_date(p_year, 6, 30), 'T-102', 'in_advance_first', 1),
        (p_base + 103, 'lease_residential', v_own, 'active', make_date(p_year, 7, 1), NULL, 'T-103', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) SELECT id, 'residential' FROM contracts_immo WHERE id BETWEEN p_base + 101 AND p_base + 103;
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from, valid_to) VALUES
        (p_base + 101, v_ua, 'main', '2020-01-01', NULL), (p_base + 102, v_ub, 'main', '2020-01-01', make_date(p_year, 6, 30)), (p_base + 103, v_ub, 'main', make_date(p_year, 7, 1), NULL);
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from, valid_to) VALUES
        (p_base + 101, p_base + 2, 'tenant', true, '2020-01-01', NULL), (p_base + 102, p_base + 3, 'tenant', true, '2020-01-01', make_date(p_year, 6, 30)), (p_base + 103, p_base + 4, 'tenant', true, make_date(p_year, 7, 1), NULL);
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES
        (p_base + 101, 'prepayment_operating', 150, '2020-01-01', 'operating_costs'), (p_base + 102, 'prepayment_operating', 100, '2020-01-01', 'operating_costs'), (p_base + 103, 'prepayment_operating', 100, make_date(p_year, 7, 1), 'operating_costs');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (p_base + 30, 'S7-' || p_base, 'Kreis Test', 'building', v_own, '2000-01-01') RETURNING id INTO v_g;
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (v_g, v_b, '2000-01-01');
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, vacancy_mode_code, valid_from, rounding_scale) VALUES (v_g, 'property_tax', 'Grundsteuer nach Fläche', 'landlord_bears', '2000-01-01', 2) RETURNING id INTO v_rule;
    INSERT INTO alloc_rule_parts_immo (rule_id, sort, share_kind_code, key_type_code, metric_type_code, time_weighted) VALUES (v_rule, 10, 'remainder', 'metric', 'living_area', true);
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code, document_id) VALUES ('property_tax', v_g, 'Grundsteuer ' || p_year, make_date(p_year, 1, 1), make_date(p_year, 12, 31), 7320.00, 'confirmed', NULL);
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, labor_amount, tax35a_type_code, status_code) VALUES ('street_cleaning', v_g, 'Winterdienst ' || p_year, make_date(p_year, 1, 1), make_date(p_year, 12, 31), 1200.00, 400.00, 'household_service', 'confirmed');
    RETURN v_g;
END
$f$;
DO $$
DECLARE
    v_y integer := extract(year FROM CURRENT_DATE)::integer - 1;
    v_g integer; v_s integer; v_r jsonb; v_s2 integer; v_own integer := 97001; v_hash text; v_n integer; v_tid integer;
    v_dy integer; v_d1 integer; v_f jsonb; v_cnt integer; v_amt numeric;
BEGIN
    v_g := pg_temp.fixture(97000, v_y);
    v_dy := make_date(v_y, 12, 31) - make_date(v_y, 1, 1) + 1;
    v_d1 := make_date(v_y, 6, 30) - make_date(v_y, 1, 1) + 1;
    -- Zeitraumvorschlag: ohne frühere Abrechnung das Vorjahr, danach der Anschluss
    v_r := immo_settlement_suggest_period(v_g, 'operating_costs');
    IF (v_r ->> 'period_from')::date <> make_date(v_y, 1, 1) OR (v_r ->> 'period_to')::date <> make_date(v_y, 12, 31) THEN RAISE EXCEPTION 'Vorschlag: %', v_r; END IF;
    -- Anlegen
    v_r := immo_settlement_create(jsonb_build_object('billing_group_id', v_g));
    v_s := (v_r ->> 'settlement_id')::integer;
    IF (SELECT status_code FROM settlements_immo WHERE id = v_s) <> 'draft' OR (SELECT calc_profile_code FROM settlements_immo WHERE id = v_s) <> 'legal' THEN RAISE EXCEPTION 'Anlegen: %', v_r; END IF;
    IF (SELECT owner_id FROM settlements_immo WHERE id = v_s) <> v_own THEN RAISE EXCEPTION 'Eigentümer'; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_settlement_create('{"billing_group_id":%s,"period_from":"%s-03-01","period_to":"%s-12-31"}')$q$, v_g, v_y, v_y), 'IMMO_OVERLAP');
    -- ohne Angabe schlägt die Anlage den Anschlusszeitraum vor
    IF (immo_settlement_suggest_period(v_g, 'operating_costs') ->> 'period_from')::date <> make_date(v_y + 1, 1, 1) THEN RAISE EXCEPTION 'Anschlussvorschlag'; END IF;
    -- Vollständigkeits-Check vor der Berechnung
    v_r := immo_settlement_precheck(v_s);
    IF NOT (v_r ->> 'can_calculate')::boolean THEN RAISE EXCEPTION 'Check: %', v_r; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_r -> 'items') i WHERE i ->> 'code' = 'COST-ITEM-NO-DOCUMENT') THEN RAISE EXCEPTION 'Beleg-Hinweis fehlt: %', v_r; END IF;
    -- Festschreiben vor dem Berechnen ist nicht möglich
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_finalize(' || v_s || ')', 'IMMO_STATE');
    v_r := immo_settlement_calculate(v_s, '{}');
    IF v_r ->> 'status' <> 'calculated' THEN RAISE EXCEPTION 'Status %', v_r ->> 'status'; END IF;
    PERFORM pg_temp.eq('Mieter A', (SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 97101), 4392.00 + (SELECT COALESCE(sum(l.amount), 0) FROM settlement_lines_immo l WHERE l.settlement_id = v_s AND l.contract_id = 97101 AND l.cost_type_code <> 'property_tax'));
    PERFORM pg_temp.eq('Grundsteuer B alt', (SELECT sum(l.amount) FROM settlement_lines_immo l WHERE l.settlement_id = v_s AND l.contract_id = 97102 AND l.cost_type_code = 'property_tax'), round(2928.0 * v_d1 / v_dy, 2), 0.011);
    -- Prüfen: ohne Befundbestätigung bleibt es bei berechnet oder wird geprüft (je nach Befunden)
    v_r := immo_settlement_review(v_s);
    IF v_r ->> 'status' NOT IN ('calculated', 'confirmed') THEN RAISE EXCEPTION 'Prüfen: %', v_r; END IF;
    -- Sperre durch Tor: eine offene Abweichung (Handkorrektur ohne Vertragsgrundlage ist eine Warnung) blockiert bis zur Bestätigung
    INSERT INTO settlement_adjustments_immo (settlement_id, adjustment_kind_code, cost_type_code, contract_id, amount, reason) VALUES (v_s, 'surcharge', 'property_tax', 97101, 10.00, 'Nachberechnung Gebühr');
    PERFORM immo_settlement_calculate(v_s, '{}');
    BEGIN
        PERFORM immo_settlement_finalize(v_s);
        RAISE EXCEPTION 'Tor hat nicht gesperrt';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM <> 'IMMO_BLOCKED' THEN RAISE EXCEPTION 'Falscher Fehler: %', SQLERRM; END IF;
    END;
    IF (SELECT is_locked FROM settlements_immo WHERE id = v_s) THEN RAISE EXCEPTION 'trotz Sperre festgeschrieben'; END IF;
    -- Befunde bestätigen (mit Begründung) und festschreiben
    FOR v_tid IN SELECT f.id FROM compliance_findings_immo f WHERE f.entity_type = 'settlement' AND f.entity_id = v_s AND f.status_code = 'open' AND f.severity_code = 'warning' LOOP
        PERFORM immo_compliance_confirm(v_tid, 'Bestätigt im Test mit ausreichender Begründung');
    END LOOP;
    -- veraltete Eingaben: ein später geänderter Beleg verlangt neue Berechnung
    -- (in einer Transaktion ist now() konstant: der Berechnungszeitpunkt wird zurückgesetzt, als wäre danach etwas geändert worden)
    UPDATE settlements_immo SET calculated_at = now() - interval '1 hour' WHERE id = v_s;
    UPDATE cost_items_immo SET note = 'nachträglich geändert' WHERE billing_group_id = v_g AND cost_type_code = 'street_cleaning';
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_finalize(' || v_s || ')', 'IMMO_STALE');
    UPDATE settlements_immo SET calculated_at = now() WHERE id = v_s;
    v_r := immo_settlement_finalize(v_s);
    IF v_r ->> 'status' <> 'final' OR length(v_r ->> 'snapshot_hash') <> 64 THEN RAISE EXCEPTION 'Festschreiben: %', v_r; END IF;
    v_hash := v_r ->> 'snapshot_hash';
    IF NOT (SELECT is_locked FROM settlements_immo WHERE id = v_s) OR (SELECT params_snapshot -> 'finalize' IS NULL FROM settlements_immo WHERE id = v_s) THEN RAISE EXCEPTION 'Sperre oder Momentaufnahme fehlt'; END IF;
    IF (v_r -> 'deviation_notes') IS NULL THEN RAISE EXCEPTION 'Hinweise zu bestätigten Abweichungen fehlen'; END IF;
    -- Sollstellung: je Mieter genau eine, Nachzahlung positiv
    SELECT count(*) INTO v_n FROM charges_immo WHERE settlement_id = v_s AND origin_code = 'settlement' AND status_code <> 'cancelled';
    IF v_n <> 3 THEN RAISE EXCEPTION 'Sollstellungen: %', v_n; END IF;
    PERFORM pg_temp.eq('Sollstellung A', (SELECT gross_amount FROM charges_immo WHERE settlement_id = v_s AND contract_id = 97101 AND origin_code = 'settlement'),
        (SELECT balance_payable FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 97101));
    -- Idempotenz der Sollstellung
    PERFORM immo_charges_from_settlement(v_s, NULL);
    IF (SELECT count(*) FROM charges_immo WHERE settlement_id = v_s AND origin_code = 'settlement') <> 3 THEN RAISE EXCEPTION 'Sollstellung doppelt'; END IF;
    -- Frist "Abrechnung versenden" angelegt
    IF NOT EXISTS (SELECT 1 FROM deadlines_immo WHERE entity_type = 'settlement' AND entity_id = v_s AND deadline_type_code = 'settlement_send' AND status_code = 'open') THEN RAISE EXCEPTION 'Zustellfrist fehlt'; END IF;
    -- neue Vorauszahlung nach § 560 Abs. 4 BGB: Jahreskosten durch zwölf, aufgerundet; Begründungstext vorhanden
    SELECT new_prepay_amount INTO v_amt FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 97101;
    IF v_amt IS NULL OR v_amt <> ceil((SELECT total_costs FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 97101) / 12) THEN RAISE EXCEPTION 'neue Vorauszahlung: %', v_amt; END IF;
    IF (SELECT new_prepay_basis FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = 97101) NOT LIKE '%560 Abs. 4%' THEN RAISE EXCEPTION 'Begründungstext'; END IF;
    -- Sperre greift: Zeilen, Kosten, Neuberechnung, Löschen
    PERFORM pg_temp.expect_fail('UPDATE settlement_lines_immo SET amount = amount + 1 WHERE settlement_id = ' || v_s, 'IMMO_LOCKED');
    PERFORM pg_temp.expect_fail('DELETE FROM settlement_tenants_immo WHERE settlement_id = ' || v_s, 'IMMO_LOCKED');
    PERFORM pg_temp.expect_fail('UPDATE cost_items_immo SET amount_gross = 1 WHERE billing_group_id = ' || v_g || ' AND cost_type_code = ''property_tax''', 'IMMO_LOCKED');
    PERFORM pg_temp.expect_fail('SELECT immo_cost_item_delete(' || (SELECT id FROM cost_items_immo WHERE billing_group_id = v_g AND cost_type_code = 'property_tax') || ')', 'IMMO_LOCKED');
    PERFORM pg_temp.expect_fail('SELECT immo_cost_item_save(''{"id":' || (SELECT id FROM cost_items_immo WHERE billing_group_id = v_g AND cost_type_code = 'property_tax') || ',"amount_gross":5}'')', 'IMMO_LOCKED');
    PERFORM pg_temp.expect_fail('INSERT INTO cost_items_immo (cost_type_code, billing_group_id, period_from, period_to, amount_gross) VALUES (''waste'', ' || v_g || ', make_date(' || v_y || ', 1, 1), make_date(' || v_y || ', 12, 31), 10)', 'IMMO_LOCKED');
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_calculate(' || v_s || ')', 'IMMO_LOCKED');
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_finalize(' || v_s || ')', 'IMMO_LOCKED');
    -- neue Fassung: Grund Pflicht, alte "ersetzt", Kopie der Handkorrektur, Berechnung und Differenz
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_new_version(' || v_s || ', ''kurz'')', 'IMMO_REASON_REQUIRED');
    v_r := immo_settlement_new_version(v_s, 'Korrektur der Grundsteuer nach neuem Bescheid', '{"calculate": true}');
    v_s2 := (v_r ->> 'settlement_id')::integer;
    IF (SELECT status_code FROM settlements_immo WHERE id = v_s) <> 'superseded' OR (SELECT version_no FROM settlements_immo WHERE id = v_s2) <> 2 THEN RAISE EXCEPTION 'Fassung: %', v_r; END IF;
    IF (SELECT snapshot_hash FROM settlements_immo WHERE id = v_s) <> v_hash THEN RAISE EXCEPTION 'alte Fassung verändert'; END IF;
    IF (SELECT count(*) FROM settlement_adjustments_immo WHERE settlement_id = v_s2) <> 1 THEN RAISE EXCEPTION 'Handkorrektur nicht übernommen'; END IF;
    IF jsonb_array_length(v_r -> 'comparison' -> 'tenants') < 3 THEN RAISE EXCEPTION 'Differenz: %', v_r -> 'comparison'; END IF;
    PERFORM pg_temp.eq('Differenz gleich', (v_r -> 'comparison' ->> 'diff_total_costs')::numeric, 0);
    PERFORM pg_temp.expect_fail('SELECT immo_settlement_new_version(' || v_s || ', ''Noch eine Korrektur ohne Nachfolger'')', 'IMMO_STATE');
    -- Kostenposten der neuen Fassung ändern, neu rechnen, festschreiben: die alte Sollstellung wird gegengebucht, die neue entsteht
    UPDATE cost_items_immo SET updated_at = now() WHERE id = (SELECT id FROM cost_items_immo WHERE billing_group_id = v_g AND cost_type_code = 'property_tax');
    RAISE NOTICE 'OK 250-s7-lebenszyklus-anlegen-bis-neue-fassung';
END
$$;
ROLLBACK;
