-- 912-s4-aufbewahrung-gewinnanzeige-mietpotenzial.sql: Stufe 2 Lose Enden (h), (i), (j): Aufbewahrungsfristen der Dokumentarten, Gewinnanzeige getImmoProfitBadge über alle
-- sichtbaren Eigentümer, Mietpotenzial mit sichtbarem Befund statt stillem Überspringen, fehlende Rechtsparameter statt versteckter Rückfallwerte. Frei erfundene Daten.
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
    v_o1 integer := 98701; v_o2 integer := 98702; v_year integer := 2027; r jsonb; v_c integer; v_n integer; rec record; v_cat text;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);

    -- (h) Aufbewahrung: Fristen gesetzt, Status zu prüfen genannt; Mängelfrist ist eine Einstellung ohne Vorgabe
    PERFORM pg_temp.assert_eq('einvoice_jahre', (SELECT retention_years FROM document_types_immo WHERE code = 'einvoice'), 8);
    PERFORM pg_temp.assert_eq('einvoice_anker', (SELECT retention_anchor_code FROM document_types_immo WHERE code = 'einvoice'), 'doc_year_end');
    FOR rec IN SELECT code, retention_years, retention_basis FROM document_types_immo WHERE code IN ('hausgeld_statement', 'authority_notice') LOOP
        IF rec.retention_years IS NULL OR rec.retention_basis NOT LIKE '%to_verify%' THEN RAISE EXCEPTION 'Frist % unvollständig: %', rec.code, rec; END IF;
    END LOOP;
    PERFORM pg_temp.assert_eq('maengelfrist_ohne_vorgabe', (SELECT default_value IS NULL FROM setting_definitions_immo WHERE code = 'defect_response_days'), true);

    -- (i) Gewinnanzeige: Alias vorhanden und über die Erlaubnisliste erreichbar
    PERFORM pg_temp.assert_eq('alias', (SELECT function_name FROM api_functions_immo WHERE name = 'getImmoProfitBadge'), 'immo_api_profit_badge_all');
    INSERT INTO parties_immo (id, party_type_code) VALUES (98701, 'natural_person'), (98702, 'natural_person');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (v_o1, 98701, 'Beispiel S4 Gewinn A', '2000-01-01'), (v_o2, 98702, 'Beispiel S4 Gewinn B', '2000-01-01');
    INSERT INTO pl_entries_immo (owner_id, category_code, label, amount_gross, amount_net, period_from, period_to, cash_date)
    VALUES (v_o1, 'rent_income', 'Miete A', 1000, 1000, make_date(v_year, 1, 1), make_date(v_year, 12, 31), make_date(v_year, 3, 1)),
           (v_o2, 'rent_income', 'Miete B', 400, 400, make_date(v_year, 1, 1), make_date(v_year, 12, 31), make_date(v_year, 3, 1));
    r := immo_api('immo_api_profit_badge_all', jsonb_build_object('year', v_year), 1119);
    PERFORM pg_temp.assert_eq('badge_jahr', (r ->> 'year')::integer, v_year);
    IF (r ->> 'profit')::numeric < 1400 THEN RAISE EXCEPTION 'Summe über alle Eigentümer zu klein: %', r ->> 'profit'; END IF;
    PERFORM pg_temp.assert_eq('badge_a', (SELECT (x ->> 'profit')::numeric FROM jsonb_array_elements(r -> 'by_owner') x WHERE (x ->> 'owner_id')::integer = v_o1), 1000.00);
    PERFORM pg_temp.assert_eq('badge_b', (SELECT (x ->> 'profit')::numeric FROM jsonb_array_elements(r -> 'by_owner') x WHERE (x ->> 'owner_id')::integer = v_o2), 400.00);
    PERFORM pg_temp.assert_eq('badge_summe', (r ->> 'profit')::numeric, (SELECT sum((x ->> 'profit')::numeric) FROM jsonb_array_elements(r -> 'by_owner') x));
    IF NOT (r ? 'traffic_light' AND r ? 'forecast' AND r ? 'prev_year' AND r ? 'month') THEN RAISE EXCEPTION 'Schlüssel fehlen: %', r; END IF;
    -- ein Eigentümer: nur dessen Zahl
    r := immo_api('immo_api_profit_badge_all', jsonb_build_object('year', v_year, 'owner_id', v_o2), 1119);
        PERFORM pg_temp.assert_eq('badge_nur_b', (r ->> 'profit')::numeric, 400.00);
    PERFORM pg_temp.assert_eq('badge_nur_b_liste', jsonb_array_length(r -> 'by_owner'), 1);

    -- (j) Mietpotenzial: Vertrag ohne Miete wird als Befund sichtbar, nicht übersprungen
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, status_code, valid_from) VALUES ('lease_residential', 'Miete ohne Daten S4', v_o1, 'active', DATE '2020-01-01') RETURNING id INTO v_c;
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (v_c, 'residential');
    SELECT * INTO rec FROM immo_rent_potential(DATE '2027-06-01', jsonb_build_object('owner_id', v_o1)) WHERE contract_id = v_c;
    IF NOT FOUND THEN RAISE EXCEPTION 'Vertrag fehlt im Mietpotenzial (still übersprungen)'; END IF;
    PERFORM pg_temp.assert_eq('potenzial_nicht_berechenbar', rec.limit_reason_code, 'not_calculable');
    PERFORM pg_temp.assert_eq('potenzial_sperre', rec.can_request, false);
    IF rec.blocked IS NULL OR rec.blocked::text NOT LIKE '%IMMO_%' THEN RAISE EXCEPTION 'Grund fehlt: %', rec.blocked; END IF;

    -- (j) Rechtsparameter zum Stichtag nicht gültig (vor 2002): kein versteckter Rückfallwert, sondern IMMO_LEGAL_PARAM_MISSING
    PERFORM pg_temp.expect_fail($q$SELECT immo_p2_cap_for(0, DATE '1999-06-01', DATE '1999-01-01', 0, 'DE')$q$, 'IMMO_LEGAL_PARAM_MISSING');
    RAISE NOTICE 'OK s4-aufbewahrung-gewinnanzeige-mietpotenzial';
END $$;
ROLLBACK;
