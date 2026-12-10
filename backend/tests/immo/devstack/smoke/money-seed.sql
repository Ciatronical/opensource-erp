-- Testdaten für die Geld-Oberfläche (Kürzel u2): Eigentümer "U2 Eigentümer", ein Haus, drei Verträge, Sollstellungen Januar bis Dezember 2026,
-- gebuchte Mietzahlungen und offene Bankumsätze (sicher, Teilzahlung, Überzahlung, Amt, unbekannt). Wiederholbar: ohne Wirkung, wenn schon vorhanden.
-- Aufruf: psql <db> -f money-seed.sql   (nur Wegwerf-Datenbank oserp_immo_dev)
DO $$
DECLARE
    v_p integer; v_owner integer; v_t1 integer; v_t2 integer; v_t3 integer; v_plot integer; v_bld integer; v_we1 integer; v_we2 integer; v_we3 integer;
    v_c1 integer; v_c2 integer; v_c3 integer; v_ba integer; m integer; v_d date;
BEGIN
    IF EXISTS (SELECT 1 FROM owners_immo WHERE code = 'U2OWN') THEN RAISE NOTICE 'u2-Testdaten schon vorhanden'; RETURN; END IF;
    SELECT id INTO v_ba FROM bank_accounts WHERE chart_id = 12 ORDER BY id LIMIT 1;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'U2 Vermieter Beispiel', DATE '2015-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'U2OWN', 'U2 Eigentümer', 'own', DATE '2015-01-01') RETURNING id INTO v_owner;
    INSERT INTO ledger_bank_accounts_immo (owner_id, purpose_code, bank_account_id, use_for_matching, valid_from) VALUES (v_owner, 'rent_collection', v_ba, true, DATE '2015-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t1;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t1, 'U2 Mieter A', DATE '2020-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t2;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t2, 'U2 Mieter B', DATE '2020-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t3;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t3, 'U2 Mieter C', DATE '2020-01-01');
    INSERT INTO plots_immo (code, name, street, city, valid_from) VALUES ('U2-P', 'U2 Grundstück', 'Musterstrasse 1', 'Musterstadt', DATE '2015-01-01') RETURNING id INTO v_plot;
    INSERT INTO buildings_immo (code, name, building_type_code, street, city, valid_from) VALUES ('U2-H', 'U2 Haus Musterstrasse 1', 'mixed_use', 'Musterstrasse 1', 'Musterstadt', DATE '2015-01-01') RETURNING id INTO v_bld;
    INSERT INTO plot_buildings_immo (plot_id, building_id, valid_from) VALUES (v_plot, v_bld, DATE '2015-01-01');
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'WE1', 'U2 Wohnung 1', 'apartment', DATE '2015-01-01') RETURNING id INTO v_we1;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'WE2', 'U2 Wohnung 2', 'apartment', DATE '2015-01-01') RETURNING id INTO v_we2;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'WE3', 'U2 Wohnung 3', 'apartment', DATE '2015-01-01') RETURNING id INTO v_we3;
    INSERT INTO contracts_immo (contract_type_code, title, contract_no, payment_reference, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'U2 Mietvertrag A', 'U2-1001', 'U2MIETE1', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_c1;
    INSERT INTO contracts_immo (contract_type_code, title, contract_no, payment_reference, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'U2 Mietvertrag B', 'U2-1002', 'U2MIETE2', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_c2;
    INSERT INTO contracts_immo (contract_type_code, title, contract_no, payment_reference, owner_id, valid_from, due_rule_code, due_day) VALUES ('lease_residential', 'U2 Mietvertrag C', 'U2-1003', 'U2MIETE3', v_owner, DATE '2026-01-01', 'in_advance_first', 1) RETURNING id INTO v_c3;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES
        (v_c1, v_p, 'landlord', false, DATE '2026-01-01'), (v_c1, v_t1, 'tenant', true, DATE '2026-01-01'),
        (v_c2, v_p, 'landlord', false, DATE '2026-01-01'), (v_c2, v_t2, 'tenant', true, DATE '2026-01-01'),
        (v_c3, v_p, 'landlord', false, DATE '2026-01-01'), (v_c3, v_t3, 'tenant', true, DATE '2026-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES
        (v_c1, v_we1, 'main', DATE '2026-01-01'), (v_c2, v_we2, 'main', DATE '2026-01-01'), (v_c3, v_we3, 'main', DATE '2026-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES
        (v_c1, 'net_cold_rent', 400, DATE '2026-01-01'), (v_c1, 'prepayment_operating', 100, DATE '2026-01-01'),
        (v_c2, 'net_cold_rent', 300, DATE '2026-01-01'), (v_c2, 'prepayment_operating', 50, DATE '2026-01-01'),
        (v_c3, 'net_cold_rent', 450, DATE '2026-01-01'), (v_c3, 'prepayment_operating', 90, DATE '2026-01-01');
    PERFORM immo_charges_generate(DATE '2026-01-01', DATE '2026-12-31', v_owner, NULL, NULL, false, NULL, false, true);
    -- gebuchte Mietzahlungen: Vertrag A Januar bis November, Vertrag B Januar bis August, Vertrag C Januar bis November
    FOR m IN 1..11 LOOP
        v_d := make_date(2026, m, 3);
        INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, remote_account_number, purpose, local_bank_account_id, currency_id)
        VALUES (v_d, v_d, 500, 'U2 Mieter A', 'DE00000000000000000001', 'Miete U2MIETE1 ' || to_char(v_d, 'MM/YYYY'), v_ba, 1);
        IF m <= 8 THEN INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, remote_account_number, purpose, local_bank_account_id, currency_id)
            VALUES (v_d, v_d, 350, 'U2 Mieter B', 'DE00000000000000000002', 'Miete U2MIETE2 ' || to_char(v_d, 'MM/YYYY'), v_ba, 1); END IF;
        INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, remote_account_number, purpose, local_bank_account_id, currency_id)
        VALUES (v_d, v_d, 540, 'U2 Mieter C', 'DE00000000000000000003', 'Miete U2MIETE3 ' || to_char(v_d, 'MM/YYYY'), v_ba, 1);
    END LOOP;
    PERFORM immo_payments_book_safe(v_owner, NULL, NULL, NULL, NULL, 500, false);
    -- offene Umsätze für die Oberfläche
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, remote_account_number, purpose, local_bank_account_id, currency_id) VALUES
        (DATE '2026-12-03', DATE '2026-12-03', 500, 'U2 Mieter A', 'DE00000000000000000001', 'Miete U2MIETE1 12/2026', v_ba, 1),
        (DATE '2026-12-03', DATE '2026-12-03', 540, 'U2 Mieter C', 'DE00000000000000000003', 'Miete U2MIETE3 12/2026', v_ba, 1),
        (DATE '2026-12-04', DATE '2026-12-04', 200, 'U2 Mieter B', 'DE00000000000000000002', 'Miete U2MIETE2 Teilbetrag', v_ba, 1),
        (DATE '2026-12-05', DATE '2026-12-05', 1200, 'U2 Mieter C', 'DE00000000000000000003', 'Miete U2MIETE3 Jahresrest', v_ba, 1),
        (DATE '2026-12-06', DATE '2026-12-06', 150, 'Jobcenter Musterstadt', 'DE00000000000000000009', 'BG-Nr 123456 Mieter B U2MIETE2 Dezember', v_ba, 1),
        (DATE '2026-12-07', DATE '2026-12-07', 77.77, 'Unbekannt Handel GmbH', 'DE00000000000000000008', 'Rechnung 4711 Büromaterial', v_ba, 1);
END $$;

-- Rücklage und Kaution zu den Testdaten (getrennt, damit ältere Teststände nachgerüstet werden können)
DO $$
DECLARE v_owner integer; v_c integer; v_r integer; v_dk text; v_b integer;
BEGIN
    SELECT id INTO v_owner FROM owners_immo WHERE code = 'U2OWN';
    IF v_owner IS NULL OR EXISTS (SELECT 1 FROM reserve_accounts_immo WHERE owner_id = v_owner) THEN RETURN; END IF;
    SELECT id INTO v_b FROM buildings_immo WHERE code = 'U2-H';
    INSERT INTO reserve_accounts_immo (owner_id, building_id, name, purpose, opening_balance, target_amount, valid_from)
    VALUES (v_owner, v_b, 'U2 Instandhaltungsrücklage', 'Dach und Heizung', 2000, 10000, DATE '2026-01-01') RETURNING id INTO v_r;
    INSERT INTO reserve_movements_immo (reserve_account_id, movement_date, amount, kind_code, note) VALUES (v_r, DATE '2026-06-30', 500, 'transfer_in', 'Zuführung Halbjahr');
    SELECT id INTO v_c FROM contracts_immo WHERE contract_no = 'U2-1001';
    SELECT code INTO v_dk FROM deposit_kinds_immo ORDER BY sort LIMIT 1;
    INSERT INTO deposits_immo (contract_id, deposit_kind_code, status_code, amount_agreed, basis_months, basis_rent_amount, legal_max_amount, installments_count, agreed_on, valid_from)
    VALUES (v_c, v_dk, 'agreed', 1200, 3, 400, 1200, 3, DATE '2026-01-01', DATE '2026-01-01');
END $$;
