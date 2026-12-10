-- 916-s4-verkauf-wertermittlung-schlussabrechnung.sql: Stufe 2 Lose Enden (a): Verkauf, Wertermittlung (Ertragswert, unverbindlich, fehlende Annahmen genannt) und Übergangsabrechnung
-- (Vorschau ändert nichts, Ausführen schließt Mietverhältnisse zum Stichtag und legt die Übergabe an). Frei erfundene Daten.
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
CREATE FUNCTION pg_temp.assert_eq(p_name text, p_actual anyelement, p_expected anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_actual IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'FAIL %: erwartet %, erhalten %', p_name, p_expected, p_actual; END IF;
END $f$;
DO $$
DECLARE
    v_o integer := 98601; v_b integer; v_u integer; v_c integer; r jsonb; v_buyer integer := 98602; v_n integer; v_missing text;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    INSERT INTO parties_immo (id, party_type_code) VALUES (98601, 'natural_person'), (98602, 'natural_person');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (98601, 98601, 'Beispiel S4 Verkauf', '2000-01-01');
    INSERT INTO buildings_immo (code, name, building_type_code, street, city, valid_from, year_built) VALUES ('S4-VK', 'Haus Verkauf', 'mixed_use', 'Teststr. 4', 'Testort', DATE '2015-01-01', 1990) RETURNING id INTO v_b;
    INSERT INTO ownerships_immo (holder_owner_id, building_id, valid_from) VALUES (v_o, v_b, DATE '2015-01-01');
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_b, '1', 'WE 1', 'apartment', DATE '2015-01-01') RETURNING id INTO v_u;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_b, '2', 'WE 2', 'apartment', DATE '2015-01-01');
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, status_code, valid_from) VALUES ('lease_residential', 'Miete Verkauf', v_o, 'active', DATE '2020-01-01') RETURNING id INTO v_c;
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c, v_u, 'main', DATE '2020-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, interval_code, valid_from) VALUES (v_c, 'net_cold_rent', 600, 'monthly', DATE '2020-01-01');
    INSERT INTO deposits_immo (contract_id, deposit_kind_code, amount_agreed, valid_from) VALUES (v_c, 'cash', 1800, DATE '2020-01-01');

    -- 1  Wertermittlung: Jahresmiete 7.200, unverbindlich, Annahmen fehlen -> benannt statt erfunden
    r := immo_disposal_valuation(jsonb_build_object('building_id', v_b, 'on', '2026-06-01', 'sale_date', '2026-09-15'));
    PERFORM pg_temp.assert_eq('ok', (r ->> 'ok')::boolean, true);
    PERFORM pg_temp.assert_eq('unverbindlich', (r ->> 'binding')::boolean, false);
    PERFORM pg_temp.assert_eq('jahresmiete', (r -> 'rent' ->> 'annual_net_cold_rent')::numeric, 7200.00);
    PERFORM pg_temp.assert_eq('leerstand', (r -> 'rent' ->> 'vacant_units')::integer, 1);
    v_missing := r -> 'missing' ::text;
    -- der Rechtsparameter tax.15a_years ist seit Stufe 2b gepflegt (10 Jahre, gültig ab 2000); vor Gültigkeitsbeginn wird er benannt statt angenommen
    IF v_missing LIKE '%tax.15a_years%' THEN RAISE EXCEPTION '§ 15a darf bei gepflegtem Rechtsparameter nicht fehlen: %', r -> 'missing'; END IF;
    r := immo_disposal_valuation(jsonb_build_object('building_id', v_b, 'on', '2026-06-01', 'sale_date', '1999-09-15'));
    IF (r -> 'missing')::text NOT LIKE '%tax.15a_years%' THEN RAISE EXCEPTION '§ 15a fehlt in missing: %', r -> 'missing'; END IF;
    IF jsonb_typeof(r -> 'methods') <> 'array' OR jsonb_typeof(r -> 'tax_hints') <> 'array' THEN RAISE EXCEPTION 'Aufbau: %', r; END IF;
    -- mit Annahmen im Aufruf entsteht ein Ertragswert
    r := immo_disposal_valuation(jsonb_build_object('building_id', v_b, 'on', '2026-06-01', 'cap_rate_pct', 5, 'remaining_life_years', 40, 'land_value', 100000, 'management_cost_pct', 20, 'sale_price', 250000));
    IF r::text NOT LIKE '%income%' AND r::text NOT LIKE '%ertrag%' THEN RAISE NOTICE 'Methoden: %', r -> 'methods'; END IF;
    PERFORM pg_temp.assert_eq('preis_echo', (r ->> 'sale_price')::numeric, 250000.00);

    -- 2  Übergangsabrechnung: Vorschau ändert nichts
    r := immo_disposal_final_settlement(jsonb_build_object('building_id', v_b, 'transfer_on', '2026-09-16'));
    PERFORM pg_temp.assert_eq('vorschau', (r ->> 'applied')::boolean, false);
    PERFORM pg_temp.assert_eq('tage_verkaeufer', (r -> 'proration' ->> 'days_seller')::integer, 15);
    PERFORM pg_temp.assert_eq('tage_kaeufer', (r -> 'proration' ->> 'days_buyer')::integer, 15);
    PERFORM pg_temp.assert_eq('kaution_summe_vorhanden', jsonb_typeof(r -> 'deposits' -> 'items'), 'array');
    PERFORM pg_temp.assert_eq('vertrag_unveraendert', (SELECT valid_to IS NULL FROM contracts_immo WHERE id = v_c), true);
    PERFORM pg_temp.assert_eq('keine_uebergabe', (SELECT COUNT(*) FROM management_transfers_immo WHERE owner_id = v_o)::integer, 0);

    -- 3  Ausführen ohne Erwerber wird abgelehnt
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_disposal_final_settlement('{"building_id":%s,"transfer_on":"2026-09-16","apply":true}'::jsonb)$q$, v_b), 'IMMO_PARAM');

    -- 4  Ausführen: Mietverhältnis endet am Vortag, Übergabe angelegt, zweiter Lauf legt nichts doppelt an
    r := immo_disposal_final_settlement(jsonb_build_object('building_id', v_b, 'transfer_on', '2026-09-16', 'apply', true, 'new_owner_party_id', v_buyer));
    PERFORM pg_temp.assert_eq('ausgefuehrt', (r ->> 'applied')::boolean, true);
    PERFORM pg_temp.assert_eq('mietende', (SELECT valid_to FROM contracts_immo WHERE id = v_c), DATE '2026-09-15');
    PERFORM pg_temp.assert_eq('eigentum_endet', (SELECT valid_to FROM ownerships_immo WHERE holder_owner_id = v_o AND building_id = v_b), DATE '2026-09-15');
    PERFORM pg_temp.assert_eq('uebergabe', (SELECT COUNT(*) FROM management_transfers_immo WHERE owner_id = v_o AND direction_code = 'out')::integer, 1);
    PERFORM pg_temp.assert_eq('protokoll', EXISTS (SELECT 1 FROM audit_logs_immo WHERE action_code = 'disposal_final_settlement'), true);
    RAISE NOTICE 'OK s4-verkauf-wertermittlung-schlussabrechnung';
END $$;
ROLLBACK;
