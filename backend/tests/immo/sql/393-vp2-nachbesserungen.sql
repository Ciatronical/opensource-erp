-- 393-vp2-nachbesserungen.sql: Gegenprüfung Paket 2, Befunde der Prüfung: Zustimmung nur bis zum verlangten Betrag, Datumsgrenzen (Rechenlast), Pacht-Erinnerung nach § 584 BGB,
-- Sammelauswertung ohne Spätersuche liefert dieselben Höchstbeträge wie die Einzelauswertung.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    EXECUTE p_sql;
    RAISE EXCEPTION 'Fehler erwartet, aber nicht aufgetreten: %', left(p_sql, 120);
EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE 'Fehler erwartet%' THEN RAISE; END IF;
    IF p_fragment IS NOT NULL AND SQLERRM NOT LIKE '%' || p_fragment || '%' THEN
        RAISE EXCEPTION 'falscher Fehler (erwartet %): %', p_fragment, SQLERRM;
    END IF;
END $f$;
DO $$
DECLARE
    v_po integer; v_pt integer; v_o integer; v_b integer; v_u integer; v_c integer; v_cp integer; v_ri integer; v jsonb; o1 jsonb; o2 jsonb;
BEGIN
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_po;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_pt;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_po, 'Eigentümer Nachbesserung', DATE '2000-01-01') RETURNING id INTO v_o;
    INSERT INTO buildings_immo (code, name, building_type_code, valid_from) VALUES ('VP2-N', 'Haus N', 'apartment_building', DATE '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_b, 'N1', 'apartment', DATE '2000-01-01') RETURNING id INTO v_u;
    INSERT INTO unit_metrics_immo (unit_id, metric_type_code, value, valid_from) VALUES (v_u, 'living_area', 50, DATE '2000-01-01');
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from) VALUES ('lease_residential', v_o, 'active', DATE '2020-01-01') RETURNING id INTO v_c;
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (v_c, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c, v_u, 'main', DATE '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_pt, 'tenant', true, DATE '2020-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, position_no, amount, interval_code, change_reason_code, valid_from, counts_as_net_cold_rent)
        VALUES (v_c, 'net_cold_rent', 1, 400, 'monthly', 'contract', DATE '2020-01-01', true);

    -- Zustimmung: höchstens der verlangte Betrag (Kappung darf nicht über die Zustimmung umgangen werden)
    v := immo_rent_increase_create(jsonb_build_object('contract_id', v_c, 'planned_receipt_on', '2026-12-08', 'requested_amount', 440, 'justification_means_code', 'rent_index_simple', 'justification_ref', 'x'));
    v_ri := (v ->> 'rent_increase_id')::integer;
    UPDATE rent_increases_immo SET status_code = 'sent' WHERE id = v_ri;
    PERFORM pg_temp.expect_fail(format('SELECT immo_rent_increase_consent(%s, %s, ''given'', DATE ''2026-12-20'', 900)', v_ri, v_pt), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail(format('SELECT immo_rent_increase_consent(%s, %s, ''given'', DATE ''2026-12-20'', -1)', v_ri, v_pt), 'IMMO_PARAM');
    v := immo_rent_increase_consent(v_ri, v_pt, 'given', DATE '2026-12-20', 430);
    IF (v ->> 'approved_amount')::numeric <> 430 OR v ->> 'status_code' <> 'consented' THEN RAISE EXCEPTION 'Teilzustimmung: %', v; END IF;

    -- Datumsgrenzen
    PERFORM pg_temp.expect_fail(format('SELECT immo_notice_date(%s, ''lessee'', DATE ''9999-12-31'')', v_c), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail(format('SELECT immo_index_rent(0, DATE ''9999-12-31'')'), 'IMMO_');
    PERFORM pg_temp.expect_fail(format('SELECT immo_rent_increase_options(%s, DATE ''9999-12-31'')', v_c), 'IMMO_PARAM');

    -- Sammelauswertung (ohne Spätersuche) und Einzelauswertung liefern denselben Höchstbetrag
    o1 := immo_rent_increase_options(v_c, DATE '2026-12-08');
    o2 := immo_p2_increase_options(v_c, DATE '2026-12-08', NULL, false);
    IF o1 ->> 'max_amount' IS DISTINCT FROM o2 ->> 'max_amount' OR o1 ->> 'earliest_effective_from' IS DISTINCT FROM o2 ->> 'earliest_effective_from' OR o2 ->> 'better_later' IS NOT NULL THEN
        RAISE EXCEPTION 'Sammel- und Einzelauswertung weichen ab: % / %', o1 ->> 'max_amount', o2 ->> 'max_amount';
    END IF;

    -- Pacht auf unbestimmte Zeit ohne vertragliche Frist: Erinnerung zum letzten Kündigungstag nach § 584 BGB (dritter Werktag Juli: 01.07. Mi, 02. Do, 03. Fr)
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from, term_type_code) VALUES ('land_lease_out', v_o, 'active', DATE '2015-01-01', 'open_ended') RETURNING id INTO v_cp;
    INSERT INTO land_leases_immo (contract_id) VALUES (v_cp);
    v := immo_reminders_leases(DATE '2026-06-20', jsonb_build_object('contract_id', v_cp));
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v) x WHERE x ->> 'reminder_type' = 'termination_notice_date' AND (x ->> 'due_on')::date = DATE '2026-07-03') THEN
        RAISE EXCEPTION 'Pacht-Kündigungserinnerung fehlt: %', v;
    END IF;
    v := immo_reminders_leases(DATE '2026-07-04', jsonb_build_object('contract_id', v_cp));
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v) x WHERE x ->> 'reminder_type' = 'termination_notice_date' AND (x ->> 'due_on')::date = DATE '2026-07-03') THEN
        RAISE EXCEPTION 'Erinnerung darf nach dem letzten Kündigungstag nicht mehr für diesen Termin erscheinen';
    END IF;
    RAISE NOTICE 'OK 393-vp2-nachbesserungen';
END $$;
ROLLBACK;
