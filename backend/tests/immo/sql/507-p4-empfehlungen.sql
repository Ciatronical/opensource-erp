-- 507-p4-empfehlungen.sql: Paket 4: Empfehlungen aus Finanzierung und Betrieb, mit Beleg und ohne Dubletten. Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
DO $$
DECLARE
    v_o integer := 99101; v_b integer := 99101; v_loan integer; v_r jsonb; v_c1 integer; v_c2 integer; v_ob integer; v_rec record; v_loan2 integer;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (99101, 'natural_person');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (99101, 99101, 'Test Empfehlung', '2000-01-01');
    INSERT INTO buildings_immo (id, code, name, building_type_code, year_built, valid_from) VALUES (99101, 'B101', 'Haus Empfehlungsweg 1', 'apartment_building', 1960, '2000-01-01');
    INSERT INTO ownerships_immo (holder_owner_id, building_id, valid_from) VALUES (v_o, v_b, '2000-01-01');
    -- Darlehen mit Zinsbindungsende in rund 150 Tagen
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from) VALUES ('loan_in', 'Empfehlungsdarlehen', v_o, CURRENT_DATE - 1500) RETURNING id INTO v_loan;
    INSERT INTO loans_immo (contract_id, loan_type_code, nominal_amount, first_instalment_on) VALUES (v_loan, 'annuity_loan', 200000, CURRENT_DATE - 1470);
    INSERT INTO loan_terms_immo (loan_id, rate_nominal, interest_method_code, repayment_type_code, initial_repayment_pct, is_variable_rate, fixed_rate_until, valid_from)
        VALUES (v_loan, 3.2, (SELECT code FROM interest_methods_immo ORDER BY sort LIMIT 1), (SELECT code FROM repayment_types_immo ORDER BY sort LIMIT 1), 2, false, CURRENT_DATE + 150, CURRENT_DATE - 1500);
    INSERT INTO loan_disbursements_immo (loan_id, disbursed_on, amount) VALUES (v_loan, CURRENT_DATE - 1500, 200000);
    -- überfällige Pflicht
    INSERT INTO obligations_immo (obligation_type_code, building_id, status_code, valid_from, next_due_on, interval_months)
        VALUES ((SELECT code FROM obligation_types_immo ORDER BY code LIMIT 1), v_b, 'active', '2020-01-01', CURRENT_DATE - 40, 12) RETURNING id INTO v_ob;

    v_r := immo_recommendations_refresh(v_o, '{}'::jsonb);
    IF NOT (v_r ->> 'ok')::boolean THEN RAISE EXCEPTION 'refresh: %', v_r; END IF;
    IF jsonb_array_length(v_r -> 'errors') <> 0 THEN RAISE EXCEPTION 'Regelfehler: %', v_r -> 'errors'; END IF;
    IF NOT EXISTS (SELECT 1 FROM recommendations_immo r JOIN recommendation_rules_immo rr ON rr.id = r.rule_id WHERE rr.code = 'loan_fixed_rate_ending' AND r.entity_id = v_loan) THEN RAISE EXCEPTION 'Zinsbindung: %', v_r; END IF;
    IF NOT EXISTS (SELECT 1 FROM recommendations_immo r JOIN recommendation_rules_immo rr ON rr.id = r.rule_id WHERE rr.code = 'obligation_overdue' AND (r.evidence ->> 'obligation_id')::int = v_ob) THEN RAISE EXCEPTION 'Pflicht: %', v_r; END IF;
    -- jede Empfehlung nennt ihre Quelle im Beleg
    FOR v_rec IN SELECT r.id, rr.code, r.evidence FROM recommendations_immo r JOIN recommendation_rules_immo rr ON rr.id = r.rule_id WHERE r.owner_id = v_o LOOP
        IF v_rec.evidence IS NULL OR v_rec.evidence ->> 'source' IS NULL THEN RAISE EXCEPTION 'Empfehlung % ohne Quelle: %', v_rec.code, v_rec.evidence; END IF;
    END LOOP;
    RAISE NOTICE 'OK 507.1 Empfehlungen angelegt (%), alle mit Quelle', v_r ->> 'created';

    -- zweiter Lauf: nichts doppelt
    SELECT count(*) INTO v_c1 FROM recommendations_immo WHERE owner_id = v_o;
    v_r := immo_recommendations_refresh(v_o, '{}'::jsonb);
    SELECT count(*) INTO v_c2 FROM recommendations_immo WHERE owner_id = v_o;
    IF (v_r ->> 'created')::int <> 0 OR v_c1 <> v_c2 THEN RAISE EXCEPTION 'Dubletten: % vs %, %', v_c1, v_c2, v_r; END IF;
    RAISE NOTICE 'OK 507.2 zweiter Lauf legt nichts neu an (% Empfehlungen)', v_c2;

    -- verworfene Empfehlung kommt bei gleichem Beleg nicht wieder
    SELECT r.id INTO v_c1 FROM recommendations_immo r JOIN recommendation_rules_immo rr ON rr.id = r.rule_id WHERE rr.code = 'obligation_overdue' AND (r.evidence ->> 'obligation_id')::int = v_ob;
    PERFORM immo_recommendation_decide(v_c1, 'dismissed', 'bewusst');
    v_r := immo_recommendations_refresh(v_o, '{}'::jsonb);
    IF (v_r ->> 'created')::int <> 0 THEN RAISE EXCEPTION 'verworfene kehrt wieder: %', v_r; END IF;
    RAISE NOTICE 'OK 507.3 verworfene Empfehlung bleibt verworfen';

    -- Erledigung der Pflicht: Empfehlung verschwindet nicht still, aber Regel liefert nichts mehr
    UPDATE obligations_immo SET status_code = 'ended' WHERE id = v_ob;
    IF jsonb_array_length(immo_rule_obligation_overdue(v_o, '{}')) <> 0 THEN RAISE EXCEPTION 'Regel nach Erledigung'; END IF;
    RAISE NOTICE 'OK 507.4 Regel folgt dem Stand der Pflicht';
END $$;
ROLLBACK;
