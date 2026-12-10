-- 684-vp5-anonymisierung-verweise.sql: Gegenprüfung Paket 5, Anonymisieren erfasst auch Notizen, Mandate, Zahlungspartner und Zahlungsgegenseiten;
-- Zahlen und Belegbezüge bleiben, gesperrte Fristen werden nicht angetastet, das Protokoll enthält keine Klartextnamen. Frei erfundene Personen.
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
    v jsonb; v_owner_party integer; v_owner integer; v_old integer; v_new integer; v_co integer; v_cn integer; v_r integer; v_pay integer; v_n integer; v_acc integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_owner_party;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_owner_party, 'Beispiel Verwaltung', DATE '2015-01-01') RETURNING id INTO v_owner;
    -- alter Mieter (Vertrag lange beendet) und neuer Mieter (kürzlich beendet)
    INSERT INTO parties_immo (party_type_code, birth_date, note) VALUES ('natural_person', DATE '1970-01-01', 'Spitzname Zeta') RETURNING id INTO v_old;
    INSERT INTO parties_immo (party_type_code, birth_date) VALUES ('natural_person', DATE '1971-01-01') RETURNING id INTO v_new;
    INSERT INTO party_names_immo (party_id, name, last_name, first_name, valid_from, valid_to) VALUES (v_old, 'Zeta Frühname', 'Frühname', 'Zeta', DATE '2010-01-01', DATE '2014-12-31'), (v_old, 'Zeta Mustermann', 'Mustermann', 'Zeta', DATE '2015-01-01', NULL);
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_new, 'Theo Beispiel', DATE '2015-01-01');
    INSERT INTO party_addresses_immo (party_id, street, zipcode, city, valid_from) VALUES (v_old, 'Zetaweg 1', '10000', 'Teststadt', DATE '2015-01-01');
    INSERT INTO party_contacts_immo (party_id, contact_type_code, value, valid_from) VALUES (v_old, 'email', 'zeta@example.invalid', DATE '2015-01-01');
    INSERT INTO party_bank_accounts_immo (party_id, iban, account_holder, valid_from) VALUES (v_old, 'TESTKONTO-1', 'Zeta Mustermann', DATE '2015-01-01');
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from, valid_to) VALUES ('lease_residential', v_owner, 'ended', DATE '2015-01-01', DATE '2018-06-30') RETURNING id INTO v_co;
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from, valid_to) VALUES ('lease_residential', v_owner, 'ended', DATE '2015-01-01', CURRENT_DATE - 30) RETURNING id INTO v_cn;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_co, v_old, 'tenant', true, DATE '2015-01-01'), (v_cn, v_new, 'tenant', true, DATE '2015-01-01');
    INSERT INTO payments_immo (owner_id, contract_id, payer_party_id, direction_code, source_code, transdate, amount, counterparty_name, counterparty_iban)
        VALUES (v_owner, v_co, v_old, 'income', 'manual', DATE '2018-05-04', 612.34, 'Zeta Mustermann', 'TESTKONTO-1') RETURNING id INTO v_pay;
    INSERT INTO sepa_mandates_immo (owner_id, contract_id, party_id, mandate_ref, iban, account_holder, valid_from) VALUES (v_owner, v_co, v_old, 'VP5-M1', 'TESTKONTO-1', 'Zeta Mustermann', DATE '2015-01-01');
    INSERT INTO payer_accounts_immo (contract_id, party_id, payer_role_code, iban, holder_name, name_pattern, valid_from) VALUES (v_co, v_old, 'tenant', 'TESTKONTO-1', 'Zeta Mustermann', 'MUSTERMANN', DATE '2015-01-01');
    INSERT INTO notes_immo (entity_type, entity_id, kind_code, title, body, visibility_code) VALUES ('party', v_old, 'info', 'Zeta Telefonat', 'Frau Mustermann ruft oft an', 'internal');
    INSERT INTO notes_immo (entity_type, entity_id, kind_code, title, body, visibility_code) VALUES ('party', v_new, 'info', 'Theo', 'Herr Beispiel', 'internal');
    -- Änderung eines Namens erzeugt einen Protokolleintrag: dort darf kein Klartext stehen
    UPDATE party_names_immo SET name = 'Zeta Mustermann-Neu' WHERE party_id = v_old AND valid_to IS NULL;
    IF EXISTS (SELECT 1 FROM audit_logs_immo WHERE table_name = 'party_names_immo' AND (new_data::text LIKE '%Mustermann%' OR old_data::text LIKE '%Mustermann%')) THEN RAISE EXCEPTION 'Klartextname im Protokoll'; END IF;

    -- Zahlungspartner mit Kontodaten: auch hier steht im Protokoll kein Klartext
    UPDATE payer_accounts_immo SET holder_name = 'Zeta Mustermann-Neu', iban = 'TESTKONTO-77' WHERE party_id = v_old;
    IF EXISTS (SELECT 1 FROM audit_logs_immo WHERE table_name = 'payer_accounts_immo' AND (new_data::text LIKE '%Mustermann%' OR new_data::text LIKE '%TESTKONTO%' OR old_data::text LIKE '%Mustermann%' OR old_data::text LIKE '%TESTKONTO%')) THEN RAISE EXCEPTION 'Klartext (Zahlungspartner) im Protokoll'; END IF;
    -- alter Mieter: vollständig anonymisieren
    v_r := immo_erasure_open(v_old, 'erasure', '{"identity_verified": "true"}'::jsonb);
    v := immo_erasure_execute(v_r, true);
    IF v ->> 'status_code' <> 'executed' THEN RAISE EXCEPTION 'nicht ausgeführt: %', v; END IF;
    IF EXISTS (SELECT 1 FROM party_names_immo WHERE party_id = v_old AND (name !~ '^Gelöscht' OR last_name IS NOT NULL OR first_name IS NOT NULL)) THEN RAISE EXCEPTION 'Namenshistorie nicht anonymisiert'; END IF;
    IF (SELECT count(*) FROM party_names_immo WHERE party_id = v_old) <> 2 THEN RAISE EXCEPTION 'Namenszeilen gingen verloren'; END IF;
    IF EXISTS (SELECT 1 FROM party_addresses_immo WHERE party_id = v_old AND (street IS NOT NULL OR city IS NOT NULL OR zipcode IS NOT NULL)) THEN RAISE EXCEPTION 'Anschrift'; END IF;
    IF EXISTS (SELECT 1 FROM party_contacts_immo WHERE party_id = v_old AND value LIKE '%zeta%') THEN RAISE EXCEPTION 'Kontakt'; END IF;
    IF EXISTS (SELECT 1 FROM party_bank_accounts_immo WHERE party_id = v_old AND (iban LIKE 'TESTKONTO%' OR account_holder IS NOT NULL)) THEN RAISE EXCEPTION 'Bankverbindung'; END IF;
    IF (SELECT note FROM parties_immo WHERE id = v_old) IS NOT NULL OR (SELECT birth_date FROM parties_immo WHERE id = v_old) IS NOT NULL THEN RAISE EXCEPTION 'Stammdaten'; END IF;
    IF EXISTS (SELECT 1 FROM notes_immo WHERE entity_type = 'party' AND entity_id = v_old AND (body LIKE '%Mustermann%' OR title IS NOT NULL)) THEN RAISE EXCEPTION 'Notiz der Person'; END IF;
    IF EXISTS (SELECT 1 FROM sepa_mandates_immo WHERE party_id = v_old AND (iban LIKE 'TESTKONTO%' OR account_holder IS NOT NULL)) THEN RAISE EXCEPTION 'Mandat'; END IF;
    IF EXISTS (SELECT 1 FROM payer_accounts_immo WHERE party_id = v_old AND (iban IS NOT NULL OR holder_name IS NOT NULL OR name_pattern IS NOT NULL)) THEN RAISE EXCEPTION 'Zahlungspartner'; END IF;
    IF EXISTS (SELECT 1 FROM payments_immo WHERE id = v_pay AND (counterparty_name IS NOT NULL OR counterparty_iban IS NOT NULL)) THEN RAISE EXCEPTION 'Zahlungsgegenseite'; END IF;
    -- Zahlen und Belegbezüge bleiben
    SELECT amount INTO v_n FROM payments_immo WHERE id = v_pay;
    IF (SELECT amount FROM payments_immo WHERE id = v_pay) <> 612.34 OR (SELECT payer_party_id FROM payments_immo WHERE id = v_pay) <> v_old OR (SELECT mandate_ref FROM sepa_mandates_immo WHERE party_id = v_old) <> 'VP5-M1' THEN RAISE EXCEPTION 'Zahlen oder Belegbezug verändert'; END IF;
    IF NOT EXISTS (SELECT 1 FROM contract_parties_immo WHERE contract_id = v_co AND party_id = v_old) THEN RAISE EXCEPTION 'Vertragsbezug verloren'; END IF;
    -- wiederholbar, ohne Fehler
    v := immo_anonymize_party(v_old, NULL);
    IF NOT (v ->> 'already')::boolean THEN RAISE EXCEPTION 'zweiter Aufruf: %', v; END IF;

    -- neuer Mieter: Frist läuft noch, nichts wird angetastet, nur gesperrt
    v := immo_anonymize_party(v_new, NULL);
    IF (v ->> 'anonymized')::boolean OR NOT (v ->> 'restricted')::boolean OR v ->> 'blocked_until' IS NULL THEN RAISE EXCEPTION 'Frist nicht beachtet: %', v; END IF;
    IF (SELECT name FROM party_names_immo WHERE party_id = v_new) <> 'Theo Beispiel' OR NOT EXISTS (SELECT 1 FROM notes_immo WHERE entity_type = 'party' AND entity_id = v_new AND body = 'Herr Beispiel') THEN RAISE EXCEPTION 'gesperrte Person wurde verändert'; END IF;
    -- Fehlerfälle
    PERFORM pg_temp.expect_fail($q$SELECT immo_anonymize_party(NULL, NULL)$q$, 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail($q$SELECT immo_anonymize_party(99999999, NULL)$q$, 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail($q$SELECT immo_erasure_execute(NULL, true)$q$, 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail($q$SELECT immo_erasure_plan(99999999)$q$, 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail($q$SELECT immo_erasure_export(99999999)$q$, 'IMMO_NOT_FOUND');
    RAISE NOTICE 'OK 684-vp5-anonymisierung-verweise';
END
$$;
ROLLBACK;
