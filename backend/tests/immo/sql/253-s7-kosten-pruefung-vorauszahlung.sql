-- 253-s7-kosten-pruefung-vorauszahlung.sql: Kostenerfassung (speichern, löschen, aus Eingangsrechnung), Kostenübersicht mit Vorjahr und Ausreißern, fehlende wiederkehrende Kostenarten,
-- Vollständigkeits-Check, Prüfregeln (Kostensprung, Hauswart doppelt, Pauschale mit Abrechnung), Vorauszahlungsvorschlag nach § 560 Abs. 4 BGB, Jahreslauf. Frei erfundene Daten.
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
    v_g integer; v_s integer; v_r jsonb; v_id integer; v_id2 integer; v_ap integer; v_tid integer; v_ann numeric; v_cnt integer;
BEGIN
    v_g := pg_temp.fixture(97500, v_y);
    -- Vorjahr: Grundsteuer deutlich niedriger, Müll nur im Vorjahr
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES
        ('property_tax', v_g, 'Grundsteuer Vorjahr', make_date(v_y - 1, 1, 1), make_date(v_y - 1, 12, 31), 5000, 'confirmed'),
        ('waste', v_g, 'Müll Vorjahr', make_date(v_y - 1, 1, 1), make_date(v_y - 1, 12, 31), 900, 'confirmed');
    v_r := immo_settlement_cost_overview(jsonb_build_object('billing_group_id', v_g, 'period_from', make_date(v_y, 1, 1), 'period_to', make_date(v_y, 12, 31)));
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_r -> 'rows') x WHERE x ->> 'cost_type_code' = 'property_tax' AND (x ->> 'outlier')::boolean AND (x ->> 'change_pct')::numeric = 46.4) THEN
        RAISE EXCEPTION 'Ausreißer Grundsteuer fehlt: %', v_r -> 'rows'; END IF;
    IF NOT jsonb_exists(v_r -> 'missing_cost_types', 'waste') THEN RAISE EXCEPTION 'fehlende Kostenart: %', v_r -> 'missing_cost_types'; END IF;
    IF v_r ->> 'threshold_pct' IS NULL THEN RAISE EXCEPTION 'Schwelle fehlt'; END IF;
    -- die Schwelle kommt aus der Einstellung: wird sie auf 50 Prozent erhöht, ist 46,4 Prozent kein Ausreißer mehr
    INSERT INTO settings_immo (setting_code, value_text, valid_from) VALUES ('warn_cost_jump_pct', '50', '2000-01-01');
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(immo_settlement_cost_overview(jsonb_build_object('billing_group_id', v_g, 'period_from', make_date(v_y, 1, 1), 'period_to', make_date(v_y, 12, 31))) -> 'rows') x
                WHERE x ->> 'cost_type_code' = 'property_tax' AND (x ->> 'outlier')::boolean) THEN RAISE EXCEPTION 'Schwelle aus Einstellung wirkt nicht'; END IF;
    -- Kostenposition speichern, ändern, löschen
    v_r := immo_cost_item_save(jsonb_build_object('cost_type_code', 'waste', 'billing_group_id', v_g, 'title', 'Müllgebühren', 'period_from', make_date(v_y, 1, 1), 'period_to', make_date(v_y, 12, 31), 'amount_gross', 960));
    v_id := (v_r ->> 'cost_item_id')::integer;
    IF v_id IS NULL OR (SELECT amount_gross FROM cost_items_immo WHERE id = v_id) <> 960 THEN RAISE EXCEPTION 'Speichern: %', v_r; END IF;
    PERFORM immo_cost_item_save(jsonb_build_object('id', v_id, 'amount_gross', 975.50));
    PERFORM pg_temp.eq('geändert', (SELECT amount_gross FROM cost_items_immo WHERE id = v_id), 975.50);
    PERFORM pg_temp.expect_fail('SELECT immo_cost_item_save(''{"cost_type_code":"nichts","billing_group_id":' || v_g || ',"period_from":"2025-01-01","period_to":"2025-12-31","amount_gross":1}'')', 'IMMO_');
    PERFORM pg_temp.expect_fail('SELECT immo_cost_item_save(''{"cost_type_code":"waste","period_from":"2025-01-01","period_to":"2025-12-31","amount_gross":1}'')', 'IMMO_');
    PERFORM pg_temp.expect_fail('SELECT immo_cost_item_save(''{"cost_type_code":"waste","billing_group_id":' || v_g || ',"period_from":"2025-12-31","period_to":"2025-01-01","amount_gross":1}'')', 'IMMO_');
    PERFORM immo_cost_item_delete(v_id);
    IF EXISTS (SELECT 1 FROM cost_items_immo WHERE id = v_id AND status_code <> 'void') THEN RAISE EXCEPTION 'nicht gelöscht'; END IF;
    PERFORM pg_temp.expect_fail('SELECT immo_cost_item_delete(999999999)', 'IMMO_NOT_FOUND');
    -- aus Eingangsrechnung des ERP; die Rechnung wird nur einmal zugeordnet
    INSERT INTO vendor (id, name, taxzone_id, currency_id) VALUES (97501, 'Lieferant Muster', (SELECT min(id) FROM tax_zones), (SELECT min(id) FROM currencies));
    INSERT INTO ap (id, invnumber, vendor_id, transdate, amount, netamount, taxzone_id, currency_id) VALUES (97511, 'RE-1', 97501, make_date(v_y, 3, 1), 238, 200, (SELECT min(id) FROM tax_zones), (SELECT min(id) FROM currencies)) RETURNING id INTO v_ap;
    v_r := immo_cost_item_from_ap(jsonb_build_object('ap_id', v_ap, 'cost_type_code', 'caretaker', 'billing_group_id', v_g, 'period_from', make_date(v_y, 1, 1), 'period_to', make_date(v_y, 12, 31)));
    v_id := (v_r ->> 'cost_item_id')::integer;
    PERFORM pg_temp.eq('aus ap', (SELECT amount_gross FROM cost_items_immo WHERE id = v_id), 238);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_cost_item_from_ap('{"ap_id":%s,"cost_type_code":"garden","billing_group_id":%s}')$q$, v_ap, v_g), 'IMMO_DUPLICATE');
    -- Hauswart doppelt: dieselbe Rechnung zusätzlich als Gartenpflege
    v_r := immo_cost_item_from_ap(jsonb_build_object('ap_id', v_ap, 'cost_type_code', 'garden', 'billing_group_id', v_g, 'period_from', make_date(v_y, 1, 1), 'period_to', make_date(v_y, 12, 31), 'allow_duplicate', true));
    v_id2 := (v_r ->> 'cost_item_id')::integer;
    IF jsonb_array_length(immo_rule_hauswart_double_count(v_id, '{}')) <> 1 THEN RAISE EXCEPTION 'Hauswart doppelt: %', immo_rule_hauswart_double_count(v_id, '{}'); END IF;
    IF jsonb_array_length(immo_rule_hauswart_double_count(v_id2, '{}')) <> 0 THEN RAISE EXCEPTION 'Gartenpflege ist kein Hauswartposten'; END IF;
    -- Kostensprung: Grundsteuer +46 Prozent bei Schwelle 20 (Standard)
    DELETE FROM settings_immo WHERE setting_code = 'warn_cost_jump_pct';
    SELECT id INTO v_id FROM cost_items_immo WHERE billing_group_id = v_g AND cost_type_code = 'property_tax' AND title = 'Grundsteuer ' || v_y;
    IF jsonb_array_length(immo_rule_cost_jump_vs_prior_year(v_id, '{}')) <> 1 THEN RAISE EXCEPTION 'Kostensprung fehlt'; END IF;
    IF jsonb_array_length(immo_rule_cost_jump_vs_prior_year(999999999, '{}')) <> 0 THEN RAISE EXCEPTION 'unbekannter Posten'; END IF;
    -- Abrechnung anlegen, Vollständigkeits-Check: Beleg fehlt, Vorjahreskostenart fehlt, Kostensprung
    v_s := (immo_settlement_create(jsonb_build_object('billing_group_id', v_g)) ->> 'settlement_id')::integer;
    v_r := immo_settlement_precheck(v_s);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_r -> 'items') i WHERE i ->> 'code' = 'COST-TYPE-MISSING') OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_r -> 'items') i WHERE i ->> 'code' = 'COST-JUMP') THEN
        RAISE EXCEPTION 'Check: %', (SELECT jsonb_agg(i ->> 'code') FROM jsonb_array_elements(v_r -> 'items') i); END IF;
    -- Pauschale zusammen mit Abrechnung: eine Betriebskostenpauschale im Vertrag neben der Vorauszahlung derselben Abrechnungsart
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from, settlement_kind_code) VALUES (97601, 'flat_rate_operating', 30, '2020-01-01', 'operating_costs');
    PERFORM immo_settlement_calculate(v_s, '{}');
    v_r := immo_rule_flat_rate_with_settlement(v_s, '{}');
    IF jsonb_array_length(v_r) <> 1 OR (v_r -> 0 -> 'details' ->> 'contract_id')::integer <> 97601 THEN RAISE EXCEPTION 'Pauschale mit Abrechnung: %', v_r; END IF;
    -- Vorauszahlungsvorschlag § 560 Abs. 4 BGB: ein Zwölftel der auf das Jahr gerechneten Kosten, aufgerundet; Begründungstext vollständig
    v_r := immo_settlement_prepay_proposal(jsonb_build_object('settlement_id', v_s, 'as_of', make_date(v_y + 1, 3, 10)));
    SELECT t.id INTO v_tid FROM settlement_tenants_immo t WHERE t.settlement_id = v_s AND t.contract_id = 97601;
    SELECT x INTO v_r FROM jsonb_array_elements(v_r -> 'rows') x WHERE (x ->> 'settlement_tenant_id')::integer = v_tid;
    PERFORM pg_temp.eq('Jahreskosten A', (v_r ->> 'annual_costs')::numeric, (SELECT total_costs FROM settlement_tenants_immo WHERE id = v_tid));
    PERFORM pg_temp.eq('neue Vorauszahlung', (v_r ->> 'monthly_new')::numeric, ceil((v_r ->> 'annual_costs')::numeric / 12));
    IF (v_r ->> 'new_from')::date <> (make_date(v_y + 1, 3, 1) + make_interval(months => immo_p1_legal_num('immo.560.effective_month_offset', make_date(v_y, 12, 31), 97501)::integer))::date THEN RAISE EXCEPTION 'Wirksamkeit: %', v_r ->> 'new_from'; END IF;
    IF (v_r ->> 'basis') NOT LIKE '%§ 560 Abs. 4 BGB%' OR (v_r ->> 'basis') NOT LIKE '%aufgerundet%' THEN RAISE EXCEPTION 'Begründung: %', v_r ->> 'basis'; END IF;
    -- Rundung aus Daten: Einstellung "nearest" rundet auf den nächsten Schritt
    INSERT INTO settings_immo (setting_code, value_text, valid_from) VALUES ('prepayment_rounding_mode', 'nearest', '2000-01-01'), ('prepayment_rounding_eur', '10', '2000-01-01');
    v_r := immo_settlement_prepay_proposal(jsonb_build_object('settlement_id', v_s, 'as_of', make_date(v_y + 1, 3, 10)));
    SELECT x INTO v_r FROM jsonb_array_elements(v_r -> 'rows') x WHERE (x ->> 'settlement_tenant_id')::integer = v_tid;
    PERFORM pg_temp.eq('gerundet auf 10', (v_r ->> 'monthly_new')::numeric, round((v_r ->> 'annual_costs')::numeric / 12 / 10) * 10);
    IF (v_r ->> 'basis') NOT LIKE '%gerundet%' THEN RAISE EXCEPTION 'Begründung nearest'; END IF;
    -- anwenden schreibt auf die Mieterzeile
    PERFORM immo_settlement_prepay_proposal(jsonb_build_object('settlement_id', v_s, 'apply', true, 'as_of', make_date(v_y + 1, 3, 10)));
    IF (SELECT new_prepay_amount FROM settlement_tenants_immo WHERE id = v_tid) IS NULL THEN RAISE EXCEPTION 'nicht angewendet'; END IF;
    -- Jahreslauf: ein zweiter Kreis desselben Eigentümers bekommt eine Abrechnung, der erste wird übersprungen
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (97531, 'S7-ZWEI', 'Kreis Zwei', 'building', 97501, '2000-01-01');
    v_r := immo_settlement_create_year(jsonb_build_object('owner_id', 97501, 'year', v_y));
    IF NOT (v_r ->> 'ok')::boolean THEN RAISE EXCEPTION 'Jahreslauf: %', v_r; END IF;
    SELECT count(*) INTO v_cnt FROM settlements_immo WHERE owner_id = 97501 AND period_from = make_date(v_y, 1, 1) AND status_code <> 'cancelled';
    IF v_cnt <> 2 THEN RAISE EXCEPTION 'Jahreslauf: % Abrechnungen statt 2: %', v_cnt, v_r; END IF;
    v_r := immo_settlement_create_year(jsonb_build_object('owner_id', 97501, 'year', v_y));
    IF (SELECT count(*) FROM settlements_immo WHERE owner_id = 97501 AND period_from = make_date(v_y, 1, 1) AND status_code <> 'cancelled') <> 2 THEN RAISE EXCEPTION 'Jahreslauf nicht wiederholbar'; END IF;
    RAISE NOTICE 'OK 253-s7-kosten-pruefung-vorauszahlung';
END
$$;
ROLLBACK;
