-- 390-vp2-rechnung-unabhaengig.sql: Gegenprüfung Paket 2, Rechenbeispiele unabhängig von Hand gerechnet (Beträge auf den Cent):
-- Indexmiete, Kaution in Raten, Modernisierung mit Kappung (2 und 3 Euro je m²), Kündigungsfristen an den Rändern (Mietdauer 4 Jahre 11 Monate 30 Tage,
-- Pachtjahr mit abweichendem Beginn), Schaltjahr, Mietbeginn zum Monatsende.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.assert_eq(p_name text, p_actual anyelement, p_expected anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_actual IS DISTINCT FROM p_expected THEN RAISE EXCEPTION '% : erwartet %, erhalten %', p_name, p_expected, p_actual; END IF;
END $f$;
DO $$
DECLARE
    v_po integer; v_o integer; v_b integer; v_u1 integer; v_u2 integer; v_u3 integer; v_u4 integer; v_c1 integer; v_c2 integer; v_cp integer; v_ci integer; v_cl integer;
    v_m integer; v jsonb; v_dep integer; v_sum numeric;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_po;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_po, 'Eigentümer Gegenprüfung', DATE '2000-01-01') RETURNING id INTO v_o;
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('VP2-G', 'Haus G', 'apartment_building', DATE '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_b, 'G1', 'apartment', DATE '2000-01-01') RETURNING id INTO v_u1;
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_b, 'G2', 'apartment', DATE '2000-01-01') RETURNING id INTO v_u2;
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_b, 'G3', 'apartment', DATE '2000-01-01') RETURNING id INTO v_u3;
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_b, 'G4', 'apartment', DATE '2000-01-01') RETURNING id INTO v_u4;
    INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) SELECT u, 'living_area', 60, DATE '2000-01-01' FROM unnest(ARRAY[v_u1, v_u2, v_u3, v_u4]) u;

    -- Indexmiete: 800 EUR, Basis 119,8 (Juli 2024), neuer Stand 126,5 (Oktober 2026): 800 * 126,5 / 119,8 = 844,7412 -> 844,74; Zugang 10.12.2026 -> wirksam 01.02.2027
    INSERT INTO index_values_immo (series_code, ref_month, value) VALUES ('vpi_de_2020', DATE '2024-07-01', 119.8), ('vpi_de_2020', DATE '2026-10-01', 126.5)
        ON CONFLICT (series_code, ref_month) DO UPDATE SET value = EXCLUDED.value, published_on = NULL;
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from) VALUES ('lease_residential', v_o, 'active', DATE '2024-09-01') RETURNING id INTO v_ci;
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (v_ci, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_ci, v_u1, 'main', DATE '2024-09-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, position_no, amount, interval_code, change_reason_code, valid_from, counts_as_net_cold_rent)
        VALUES (v_ci, 'net_cold_rent', 1, 800, 'monthly', 'contract', DATE '2024-09-01', true);
    INSERT INTO lease_index_clauses_immo (contract_id, item_type_code, position_no, series_code, base_month, base_value, threshold_kind_code, pass_through_pct, upwards_only, effective_rule_code, lock_months, valid_from)
        VALUES (v_ci, 'net_cold_rent', 1, 'vpi_de_2020', DATE '2024-07-01', 119.8, 'none', 100, true, 'second_month_after_receipt', 12, DATE '2024-09-01') RETURNING id INTO v_cl;
    v := immo_index_rent(v_cl, DATE '2026-12-10');
    PERFORM pg_temp.assert_eq('Indexmiete neu', (v ->> 'new_rent')::numeric, 844.74);
    PERFORM pg_temp.assert_eq('Index wirksam', (v ->> 'effective_from')::date, DATE '2027-02-01');
    PERFORM pg_temp.assert_eq('Index Änderung Prozent', round((v ->> 'change_pct')::numeric, 2), 5.59);
    -- Weitergabe 50 Prozent: 800 * (1 + 0,055927 * 0,5) = 822,3712 -> 822,37
    UPDATE lease_index_clauses_immo SET pass_through_pct = 50 WHERE id = v_cl;
    v := immo_index_rent(v_cl, DATE '2026-12-10');
    PERFORM pg_temp.assert_eq('Indexmiete 50 Prozent', (v ->> 'new_rent')::numeric, 822.37);
    -- fehlender Monat: keine Schätzung
    v := immo_index_rent(v_cl, DATE '2026-12-10', DATE '2030-06-01');
    PERFORM pg_temp.assert_eq('Lücke ergibt NULL', v -> 'new_rent', 'null'::jsonb);
    PERFORM pg_temp.assert_eq('Lücke Befund', v -> 'findings' -> 0 ->> 'code', 'index_gap');

    -- Kaution 1000 in drei Raten: 333,33 + 333,33 + 333,34 = 1000,00
    v_dep := immo_deposit_upsert(v_ci, jsonb_build_object('deposit_kind_code', 'cash', 'amount_agreed', 1000, 'installments_count', 3, 'valid_from', '2024-09-01'));
    SELECT sum(amount) INTO v_sum FROM deposit_installments_immo WHERE deposit_id = v_dep;
    PERFORM pg_temp.assert_eq('Raten Summe', v_sum, 1000.00);
    PERFORM pg_temp.assert_eq('letzte Rate', (SELECT amount FROM deposit_installments_immo WHERE deposit_id = v_dep AND installment_no = 3), 333.34);
    PERFORM pg_temp.assert_eq('Höchstgrenze drei Nettokaltmieten', (SELECT legal_max_amount FROM deposits_immo WHERE id = v_dep), 2400.00);
    -- Aufruf mit Kennung einer fremden Kaution wird abgewiesen
    BEGIN
        PERFORM immo_deposit_upsert(v_ci + 1000000, jsonb_build_object('id', v_dep, 'amount_agreed', 5));
        RAISE EXCEPTION 'fremde Kaution nicht abgewiesen';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE 'IMMO_%' THEN RAISE; END IF;
    END;

    -- Modernisierung: 120.000 EUR, vier gleiche Wohnungen -> 30.000 je Wohnung, 20 Prozent Instandhaltung -> 24.000, 8 Prozent = 1.920 im Jahr = 160 im Monat
    INSERT INTO modernizations_immo (code, title, building_id, modernization_type_code, procedure_code, allocation_metric_code, announced_on, total_cost, maintenance_share_pct, valid_from)
        VALUES ('VP2-M1', 'Gegenprüfung', v_b, 'energy_envelope', 'normal', 'living_area', DATE '2026-06-01', 120000, 20, DATE '2026-06-01') RETURNING id INTO v_m;
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from) VALUES ('lease_residential', v_o, 'active', DATE '2020-01-01') RETURNING id INTO v_c1;
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from) VALUES ('lease_residential', v_o, 'active', DATE '2020-01-01') RETURNING id INTO v_c2;
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c1, v_u2, 'main', DATE '2020-01-01'), (v_c2, v_u3, 'main', DATE '2020-01-01');
    -- 360 EUR = 6,00 je m² (unter 7 EUR: Kappung 2 EUR je m² = 120), 480 EUR = 8,00 je m² (Kappung 3 EUR je m² = 180)
    INSERT INTO contract_items_immo (contract_id, item_type_code, position_no, amount, interval_code, change_reason_code, valid_from, counts_as_net_cold_rent)
        VALUES (v_c1, 'net_cold_rent', 1, 360, 'monthly', 'contract', DATE '2020-01-01', true), (v_c2, 'net_cold_rent', 1, 480, 'monthly', 'contract', DATE '2020-01-01', true);
    v := immo_modernization_calc(v_m, v_u2, DATE '2026-07-01');
    PERFORM pg_temp.assert_eq('Umlage Kosten Wohnung', (v ->> 'allocated_cost')::numeric, 30000.00);
    PERFORM pg_temp.assert_eq('Umlage Abzug', (v ->> 'maintenance_deduction')::numeric, 6000.00);
    PERFORM pg_temp.assert_eq('Umlage monatlich ungekappt', (v ->> 'monthly_increase')::numeric, 160.00);
    PERFORM pg_temp.assert_eq('Kappung 2 Euro', (v ->> 'final_monthly_increase')::numeric, 120.00);
    v := immo_modernization_calc(v_m, v_u3, DATE '2026-07-01');
    PERFORM pg_temp.assert_eq('Kappung 3 Euro greift nicht', (v ->> 'final_monthly_increase')::numeric, 160.00);
    -- 190.000 EUR: 47.500 - 20 Prozent = 38.000 * 8 / 100 / 12 = 253,33 -> Kappung 3 Euro * 60 = 180
    UPDATE modernizations_immo SET total_cost = 190000 WHERE id = v_m;
    v := immo_modernization_calc(v_m, v_u3, DATE '2026-07-01');
    PERFORM pg_temp.assert_eq('Umlage 253,33', (v ->> 'monthly_increase')::numeric, 253.33);
    PERFORM pg_temp.assert_eq('Kappung 180', (v ->> 'final_monthly_increase')::numeric, 180.00);

    -- Kündigung: Mietdauer 4 Jahre 11 Monate 30 Tage zählt noch nicht als fünf Jahre (drei statt sechs Monate)
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from) VALUES ('lease_residential', v_o, 'active', DATE '2021-01-01') RETURNING id INTO v_c1;
    INSERT INTO leases_immo (contract_id, usage_class_code, handed_over_on) VALUES (v_c1, 'residential', DATE '2021-01-01');
    v := immo_notice_date(v_c1, 'lessor', DATE '2025-12-31');
    PERFORM pg_temp.assert_eq('4J11M30T Frist', (v ->> 'notice_months')::integer, 3);
    PERFORM pg_temp.assert_eq('4J11M30T Ende', (v ->> 'earliest_end')::date, DATE '2026-03-31');
    v := immo_notice_date(v_c1, 'lessor', DATE '2026-01-01');
    PERFORM pg_temp.assert_eq('5 Jahre exakt Frist', (v ->> 'notice_months')::integer, 6);

    -- Pacht: Pachtjahr beginnt im April; Zugang bis zum dritten Werktag (Samstag zählt, 03.10. Feiertag) des letzten Halbjahres (ab 01.10.)
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from) VALUES ('land_lease_out', v_o, 'active', DATE '2020-04-01') RETURNING id INTO v_cp;
    INSERT INTO land_leases_immo (contract_id, lease_year_start_month) VALUES (v_cp, 4);
    v := immo_notice_date(v_cp, 'both', DATE '2026-10-05', 'ordinary');
    PERFORM pg_temp.assert_eq('Pachtjahr April rechtzeitig', (v ->> 'earliest_end')::date, DATE '2027-03-31');
    PERFORM pg_temp.assert_eq('Pachtjahr April spätester Zugang', (v ->> 'latest_receipt_for_end')::date, DATE '2026-10-05');
    v := immo_notice_date(v_cp, 'both', DATE '2026-10-06', 'ordinary');
    PERFORM pg_temp.assert_eq('Pachtjahr April verspätet', (v ->> 'earliest_end')::date, DATE '2028-03-31');
    UPDATE land_leases_immo SET lease_year_start_month = NULL WHERE contract_id = v_cp;
    v := immo_notice_date(v_cp, 'both', DATE '2026-07-02', 'ordinary');
    PERFORM pg_temp.assert_eq('Pachtjahr Kalender', (v ->> 'earliest_end')::date, DATE '2026-12-31');
    RAISE NOTICE 'OK 390-vp2-rechnung-unabhaengig';
END $$;
ROLLBACK;
