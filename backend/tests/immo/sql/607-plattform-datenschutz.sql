-- 607-plattform-datenschutz.sql: Paket 5, Datenschutz und Aufbewahrung (Betroffenenanfragen, Anonymisieren statt Löschen, Export, Fristen)
-- Frei erfundene Personen. Zahlen und Belege bleiben nach der Anonymisierung stehen.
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
    v jsonb; v_owner_party integer; v_owner integer; v_bld integer; v_unit integer;
    v_a integer; v_b integer; v_c integer; v_ca integer; v_cb integer; v_cc integer; v_r integer; v_cust integer;
    v_n integer; v_amount numeric; v_appl integer; v_rule integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_owner_party;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_owner_party, 'Beispiel Verwaltung', DATE '2015-01-01') RETURNING id INTO v_owner;
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('P5-D1', 'Datenschutzhaus', 'apartment_building', DATE '2015-01-01') RETURNING id INTO v_bld;
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_bld, 'Wohnung', 'apartment', DATE '2015-01-01') RETURNING id INTO v_unit;
    SELECT id INTO v_cust FROM customer ORDER BY id LIMIT 1;

    -- drei Mieter: A mit laufendem Vertrag, B mit kürzlich beendetem, C mit lange beendetem
    INSERT INTO parties_immo (party_type_code, customer_id, birth_date, tax_id) VALUES ('natural_person', v_cust, DATE '1970-01-01', '99999999999') RETURNING id INTO v_a;
    INSERT INTO parties_immo (party_type_code, birth_date) VALUES ('natural_person', DATE '1971-02-02') RETURNING id INTO v_b;
    INSERT INTO parties_immo (party_type_code, birth_date) VALUES ('natural_person', DATE '1972-03-03') RETURNING id INTO v_c;
    INSERT INTO party_names_immo (party_id, name, last_name, first_name, valid_from) VALUES (v_a, 'Anton Alpha', 'Alpha', 'Anton', DATE '2015-01-01'), (v_b, 'Berta Beta', 'Beta', 'Berta', DATE '2015-01-01'), (v_c, 'Carla Gamma', 'Gamma', 'Carla', DATE '2015-01-01');
    INSERT INTO party_addresses_immo (party_id, street, zipcode, city, valid_from) VALUES (v_a, 'Alphaweg 1', '10000', 'Teststadt', DATE '2015-01-01'), (v_c, 'Gammaweg 3', '30000', 'Teststadt', DATE '2015-01-01');
    INSERT INTO party_contacts_immo (party_id, contact_type_code, value, valid_from) VALUES (v_c, 'email', 'carla@example.invalid', DATE '2015-01-01'), (v_c, 'phone', '0000 000000', DATE '2015-01-01');
    INSERT INTO party_bank_accounts_immo (party_id, iban, valid_from) VALUES (v_c, 'TESTKONTO-3', DATE '2015-01-01');
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from) VALUES ('lease_residential', v_owner, 'active', DATE '2015-01-01') RETURNING id INTO v_ca;
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from, valid_to) VALUES ('lease_residential', v_owner, 'ended', DATE '2015-01-01', CURRENT_DATE - 100) RETURNING id INTO v_cb;
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from, valid_to) VALUES ('lease_residential', v_owner, 'ended', DATE '2015-01-01', DATE '2019-06-30') RETURNING id INTO v_cc;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_ca, v_a, 'tenant', true, DATE '2015-01-01'), (v_cb, v_b, 'tenant', true, DATE '2015-01-01'), (v_cc, v_c, 'tenant', true, DATE '2015-01-01');
    -- Zahlen, die stehen bleiben
    INSERT INTO charges_immo (contract_id, unit_id, party_id, direction_code, charge_kind_code, period_from, period_to, due_date, gross_amount)
        VALUES (v_cc, v_unit, v_c, 'income', 'rent', DATE '2019-05-01', DATE '2019-05-31', DATE '2019-05-03', 612.34);
    INSERT INTO payments_immo (owner_id, contract_id, payer_party_id, direction_code, source_code, transdate, amount) VALUES (v_owner, v_cc, v_c, 'income', 'manual', DATE '2019-05-04', 612.34);

    -- Anfrage anlegen
    v_r := immo_erasure_open(v_c, 'erasure', '{"requester_name": "Carla Gamma", "channel": "mail"}'::jsonb);
    IF (SELECT due_on FROM erasure_requests_immo WHERE id = v_r) <> (CURRENT_DATE + interval '1 month')::date THEN RAISE EXCEPTION 'Frist: %', (SELECT due_on FROM erasure_requests_immo WHERE id = v_r); END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_erasure_open(999999, 'erasure', NULL)$q$, 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_erasure_open(%s, 'gibt_es_nicht', NULL)$q$, v_c), 'IMMO_REQUEST_TYPE_UNKNOWN');

    -- Plan: Personentabellen werden anonymisiert, Verweise bleiben ("keep")
    v := immo_erasure_plan(v_r);
    IF NOT (v ->> 'can_anonymize_now')::boolean OR jsonb_array_length(v -> 'blockers') <> 0 THEN RAISE EXCEPTION 'Plan C: %', v; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'items') i WHERE i ->> 'table_name' = 'party_names_immo' AND i ->> 'action_code' = 'anonymize') THEN RAISE EXCEPTION 'Plan ohne Anonymisieren der Namen: %', v; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'items') i WHERE i ->> 'table_name' = 'payments_immo' AND i ->> 'action_code' = 'keep') THEN RAISE EXCEPTION 'Plan ohne Verweis payments: %', v; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'items') i WHERE i ->> 'table_name' = 'charges_immo') THEN RAISE EXCEPTION 'Plan ohne charges'; END IF;

    -- Auskunft (Export) vor der Löschung
    v := immo_erasure_export(v_r);
    IF v -> 'tables' -> 'party_names_immo.party_id' -> 0 ->> 'name' <> 'Carla Gamma' OR (v -> 'counts' ->> 'party_contacts_immo.party_id')::integer <> 2 THEN RAISE EXCEPTION 'Export: %', left(v::text, 300); END IF;
    IF v -> 'party' ->> 'tax_id' IS NOT NULL AND v -> 'party' ->> 'id' <> v_c::text THEN RAISE EXCEPTION 'Export Person'; END IF;
    IF NOT EXISTS (SELECT 1 FROM audit_logs_immo WHERE action_code = 'export' AND entity_type = 'party' AND record_id = v_c) THEN RAISE EXCEPTION 'Export nicht protokolliert'; END IF;
    IF EXISTS (SELECT 1 FROM audit_logs_immo WHERE action_code = 'export' AND new_data::text LIKE '%Gamma%') THEN RAISE EXCEPTION 'Personendaten im Exportprotokoll'; END IF;

    -- Ausführung verlangt Bestätigung und geprüfte Identität
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_erasure_execute(%s, false)$q$, v_r), 'IMMO_CONFIRM_REQUIRED');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_erasure_execute(%s, true)$q$, v_r), 'IMMO_IDENTITY_NOT_VERIFIED');
    UPDATE erasure_requests_immo SET identity_verified_on = CURRENT_DATE, identity_verified_by = 1119 WHERE id = v_r;
    v := immo_erasure_execute(v_r, true);
    IF v ->> 'status_code' <> 'executed' THEN RAISE EXCEPTION 'Ausführung C: %', v; END IF;
    IF (SELECT name FROM party_names_immo WHERE party_id = v_c) <> 'Gelöscht (Nr. ' || v_c || ')' OR (SELECT last_name FROM party_names_immo WHERE party_id = v_c) IS NOT NULL THEN RAISE EXCEPTION 'Name nicht anonymisiert'; END IF;
    IF (SELECT street FROM party_addresses_immo WHERE party_id = v_c) IS NOT NULL OR (SELECT city FROM party_addresses_immo WHERE party_id = v_c) IS NOT NULL THEN RAISE EXCEPTION 'Anschrift nicht anonymisiert'; END IF;
    IF EXISTS (SELECT 1 FROM party_contacts_immo WHERE party_id = v_c AND value LIKE '%@%') THEN RAISE EXCEPTION 'Kontakt nicht anonymisiert'; END IF;
    IF (SELECT iban FROM party_bank_accounts_immo WHERE party_id = v_c) = 'TESTKONTO-3' THEN RAISE EXCEPTION 'IBAN nicht anonymisiert'; END IF;
    IF (SELECT birth_date FROM parties_immo WHERE id = v_c) IS NOT NULL OR (SELECT anonymized_on FROM parties_immo WHERE id = v_c) IS NULL OR (SELECT NOT active FROM parties_immo WHERE id = v_c) IS NOT TRUE THEN RAISE EXCEPTION 'Person nicht anonymisiert'; END IF;
    -- Zahlen und Belege bleiben stehen
    SELECT gross_amount INTO v_amount FROM charges_immo WHERE party_id = v_c;
    IF v_amount IS DISTINCT FROM 612.34 THEN RAISE EXCEPTION 'Betrag der Sollstellung verändert: %', v_amount; END IF;
    IF (SELECT amount FROM payments_immo WHERE payer_party_id = v_c) <> 612.34 THEN RAISE EXCEPTION 'Zahlung verändert'; END IF;
    IF (SELECT count(*) FROM contract_parties_immo WHERE party_id = v_c) <> 1 THEN RAISE EXCEPTION 'Vertragsverknüpfung verloren'; END IF;
    IF (SELECT status_code FROM erasure_requests_immo WHERE id = v_r) <> 'executed' OR (SELECT executed_on FROM erasure_requests_immo WHERE id = v_r) IS NULL THEN RAISE EXCEPTION 'Anfragestatus'; END IF;
    IF (SELECT count(*) FROM erasure_request_items_immo WHERE request_id = v_r) < 3 THEN RAISE EXCEPTION 'Einzelpositionen fehlen'; END IF;
    IF NOT EXISTS (SELECT 1 FROM audit_logs_immo WHERE action_code = 'erase' AND entity_type = 'party' AND record_id = v_c) THEN RAISE EXCEPTION 'Anonymisierung nicht protokolliert'; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_erasure_execute(%s, true)$q$, v_r), 'IMMO_ALREADY_FINAL');
    -- zweiter Aufruf der Anonymisierung ist harmlos (idempotent)
    v := immo_anonymize_party(v_c, v_r);
    IF NOT (v ->> 'anonymized')::boolean THEN RAISE EXCEPTION 'idempotent: % / %', v, immo_party_retention_horizon(v_c); END IF;

    -- Mieter A: laufender Vertrag: begründet abgelehnt, nichts verändert
    v_r := immo_erasure_open(v_a, 'erasure', '{"identity_verified": true}'::jsonb);
    v := immo_erasure_plan(v_r);
    IF (v ->> 'can_anonymize_now')::boolean OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'blockers') b WHERE b ->> 'kind' = 'active_contract') THEN RAISE EXCEPTION 'Plan A: %', v; END IF;
    v := immo_erasure_execute(v_r, true);
    IF v ->> 'status_code' <> 'rejected' OR (SELECT decision_reason FROM erasure_requests_immo WHERE id = v_r) IS NULL THEN RAISE EXCEPTION 'A nicht abgelehnt: %', v; END IF;
    IF (SELECT name FROM party_names_immo WHERE party_id = v_a) <> 'Anton Alpha' OR (SELECT customer_id FROM parties_immo WHERE id = v_a) IS NULL THEN RAISE EXCEPTION 'A verändert'; END IF;
    v := immo_anonymize_party(v_a, NULL);
    IF (v ->> 'anonymized')::boolean OR NOT (v ->> 'restricted')::boolean THEN RAISE EXCEPTION 'direkte Anonymisierung bei laufendem Vertrag: %', v; END IF;

    -- Mieter B: Vertrag erst vor 100 Tagen beendet: nur gesperrt, Frist im Plan
    v_r := immo_erasure_open(v_b, 'erasure', '{"identity_verified": true}'::jsonb);
    v := immo_erasure_plan(v_r);
    IF (v ->> 'can_anonymize_now')::boolean OR (v ->> 'blocked_until')::date <= CURRENT_DATE THEN RAISE EXCEPTION 'Plan B: %', v; END IF;
    IF (v ->> 'blocked_until')::date <> make_date(extract(year FROM CURRENT_DATE - 100)::integer, 12, 31) + interval '48 months' THEN RAISE EXCEPTION 'Frist falsch: % (erwartet Jahresende + 48 Monate)', v ->> 'blocked_until'; END IF;
    v := immo_erasure_execute(v_r, true);
    IF v ->> 'status_code' <> 'partially_executed' THEN RAISE EXCEPTION 'B: %', v; END IF;
    IF (SELECT name FROM party_names_immo WHERE party_id = v_b) <> 'Berta Beta' THEN RAISE EXCEPTION 'B trotz Aufbewahrung anonymisiert'; END IF;
    IF (SELECT restricted_on FROM parties_immo WHERE id = v_b) IS NULL THEN RAISE EXCEPTION 'B nicht gesperrt'; END IF;
    IF NOT EXISTS (SELECT 1 FROM erasure_request_items_immo WHERE request_id = v_r AND action_code = 'block' AND blocked_until IS NOT NULL) THEN RAISE EXCEPTION 'Sperrposition fehlt'; END IF;

    -- Einschränkung der Verarbeitung, Auskunft, nicht automatisch bearbeitbare Arten
    v_r := immo_erasure_open(v_b, 'restriction', '{"identity_verified": true}'::jsonb);
    v := immo_erasure_execute(v_r, true);
    IF v ->> 'status_code' <> 'executed' THEN RAISE EXCEPTION 'Einschränkung: %', v; END IF;
    v_r := immo_erasure_open(v_b, 'access', NULL);
    v := immo_erasure_execute(v_r, false);
    IF v ->> 'status_code' <> 'executed' OR v -> 'result' -> 'counts' IS NULL THEN RAISE EXCEPTION 'Auskunft: %', v; END IF;
    v_r := immo_erasure_open(v_b, 'objection', NULL);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_erasure_execute(%s, true)$q$, v_r), 'IMMO_NOT_EXECUTABLE');

    -- Antwortfrist: überfällige Anfrage löst die Regel GDPR-ERASURE-DEADLINE aus
    v_r := immo_erasure_open(v_b, 'access', '{"received_on": "2020-01-01"}'::jsonb);
    PERFORM set_config('oserp.employee_id', '', true);   -- Systemregeln schaltet nur die Wartung um
    UPDATE compliance_rules_immo SET active = false WHERE code <> 'GDPR-ERASURE-DEADLINE';
    UPDATE compliance_rules_immo SET active = true WHERE code = 'GDPR-ERASURE-DEADLINE';
    PERFORM set_config('oserp.employee_id', '1119', true);
    v := immo_compliance_run('erasure_request', v_r, 'finalize');
    IF (v -> 'counts' ->> 'warning_open')::integer <> 1 THEN RAISE EXCEPTION 'Fristregel: %', v -> 'counts'; END IF;
    PERFORM immo_erasure_execute(v_r, false);
    v := immo_compliance_run('erasure_request', v_r, 'finalize');
    IF (v -> 'counts' ->> 'warning_open')::integer <> 0 THEN RAISE EXCEPTION 'Fristregel nach Abschluss: %', v -> 'counts'; END IF;

    -- Aufbewahrung: fällige Datensätze, Trockenlauf, Bestätigung bei unumkehrbaren Maßnahmen
    INSERT INTO applicants_immo (unit_id, party_id, contact_name, contact_email, status_code, decision_on) VALUES (v_unit, NULL, 'Dora Delta', 'dora@example.invalid', 'declined_by_landlord', CURRENT_DATE - 400) RETURNING id INTO v_appl;
    INSERT INTO applicants_immo (unit_id, party_id, contact_name, status_code, decision_on) VALUES (v_unit, NULL, 'Emil Epsilon', 'declined_by_landlord', CURRENT_DATE - 30);
    SELECT id INTO v_rule FROM retention_rules_immo WHERE code = 'RET-APPLICANT';
    IF NOT EXISTS (SELECT 1 FROM immo_retention_due(CURRENT_DATE) d WHERE d.entity_type = 'applicant' AND d.record_id = v_appl AND d.rule_id = v_rule AND d.action_code = 'delete') THEN RAISE EXCEPTION 'Fälligkeit fehlt'; END IF;
    IF (SELECT count(*) FROM immo_retention_due(CURRENT_DATE) d WHERE d.entity_type = 'applicant') <> 1 THEN RAISE EXCEPTION 'nur der alte Interessent ist fällig'; END IF;
    IF (SELECT due_on FROM immo_retention_due(CURRENT_DATE) d WHERE d.record_id = v_appl AND d.entity_type = 'applicant') <> (CURRENT_DATE - 400 + interval '6 months')::date THEN RAISE EXCEPTION 'due_on'; END IF;
    IF (SELECT count(*) FROM immo_retention_due(CURRENT_DATE - 380) d WHERE d.entity_type = 'applicant') <> 0 THEN RAISE EXCEPTION 'Stichtag-Parameter'; END IF;
    v := immo_retention_apply(v_rule);
    IF (v ->> 'due_count')::integer <> 1 OR NOT (v ->> 'dry_run')::boolean OR NOT EXISTS (SELECT 1 FROM applicants_immo WHERE id = v_appl) THEN RAISE EXCEPTION 'Trockenlauf: %', v; END IF;
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_retention_apply(%s, false, false)$q$, v_rule), 'IMMO_CONFIRM_REQUIRED');
    v := immo_retention_apply(v_rule, false, true);
    IF (v ->> 'applied_count')::integer <> 1 OR EXISTS (SELECT 1 FROM applicants_immo WHERE id = v_appl) OR (SELECT count(*) FROM applicants_immo WHERE contact_name = 'Emil Epsilon') <> 1 THEN RAISE EXCEPTION 'Löschen: %', v; END IF;
    -- "review" verändert nichts; "block" ohne Sperrvermerk-Spalte wird als nicht unterstützt gemeldet
    PERFORM set_config('oserp.employee_id', '', true);
    UPDATE retention_rules_immo SET retention_months = 0 WHERE code = 'RET-APPLICANT';
    UPDATE retention_rules_immo SET action_code = 'block' WHERE code = 'RET-APPLICANT';
    PERFORM set_config('oserp.employee_id', '1119', true);
    v := immo_retention_apply(v_rule, false, true);
    IF v ->> 'unsupported' IS NULL OR (v ->> 'applied_count')::integer <> 0 THEN RAISE EXCEPTION 'block ohne Spalte: %', v; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_retention_apply(999999)$q$, 'IMMO_NOT_FOUND');

    RAISE NOTICE 'OK 607-plattform-datenschutz';
END
$$;
ROLLBACK;
