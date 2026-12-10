-- 793-vp6-zugang-feiertage.sql: Gegenprüfung Paket 6, Zugang einer E-Mail (nächster Werktag) über Weihnachten und Neujahr, Fristvergleich
\set VERBOSITY terse
BEGIN;
DO $$
DECLARE
    v_p integer; v_o integer; v_b integer; v_u integer; v_t integer; v_c integer; v_com bigint; v_did bigint; v jsonb; r record;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM settings_immo WHERE setting_code = 'default_region_code';
    INSERT INTO settings_immo (setting_code, value_text, valid_from) VALUES ('default_region_code', 'DE-BB', DATE '2020-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_p, 'Eigentümer Zugang (Test vp6)', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from) VALUES (v_p, 'VP6-Z', 'Z', 'own', DATE '2020-01-01') RETURNING id INTO v_o;
    INSERT INTO buildings_immo (name, building_type_code, street, zipcode, city, valid_from) VALUES ('Haus Z', 'apartment_building', 'Lindenweg 5', '15344', 'Strausberg', DATE '2000-01-01') RETURNING id INTO v_b;
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_b, 'WE 1', 'apartment', DATE '2000-01-01') RETURNING id INTO v_u;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_t;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_t, 'Erika Mustermann', DATE '2020-01-01');
    INSERT INTO party_contacts_immo (party_id, contact_type_code, value, valid_from) VALUES (v_t, 'email', 'erika.mustermann@example.org', DATE '2020-01-01');
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, status_code, valid_from, term_type_code) VALUES ('lease_residential', 'Vertrag Z', v_o, 'active', DATE '2025-01-01', 'open_ended') RETURNING id INTO v_c;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_t, 'tenant', true, DATE '2025-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c, v_u, 'main', DATE '2025-01-01');
    PERFORM immo_party_channel_save(jsonb_build_object('party_id', v_t, 'channel_code', 'email', 'consent_status_code', 'given', 'consent_source', 'Mietvertrag'));
    -- (gesendet am, erwarteter Zugang) nach BGB-Werktagen in Brandenburg: Weihnachten, Neujahr, Wochenende
    FOR r IN SELECT * FROM (VALUES ('2026-12-24T10:00:00+01', DATE '2026-12-28'), ('2026-12-31T10:00:00+01', DATE '2027-01-04'), ('2026-12-23T10:00:00+01', DATE '2026-12-24'),
                                   ('2027-03-26T10:00:00+01', DATE '2027-03-30'), ('2027-05-06T10:00:00+02', DATE '2027-05-07')) t(sent, expect) LOOP
        v_com := (immo_communication_draft(jsonb_build_object('body', '<p>Mitteilung ' || r.sent || '</p>', 'subject', 'Mitteilung ' || r.sent, 'letter_type_code', 'circular', 'entity', jsonb_build_object('contract_id', v_c)))->>'communication_id')::bigint;
        v := immo_communication_send(jsonb_build_object('communication_id', v_com, 'channel_code', 'email', 'mark_sent', true, 'sent_at', r.sent));
        v_did := (v ->> 'dispatch_id')::bigint;
        v := immo_legal_receipt(v_did);
        IF (v ->> 'legal_receipt_at')::timestamptz::date <> r.expect THEN RAISE EXCEPTION 'Zugang bei Absendung %: erwartet %, geliefert %', r.sent, r.expect, v ->> 'legal_receipt_at'; END IF;
    END LOOP;
    RAISE NOTICE 'OK 793 Zugang über Weihnachten, Neujahr, Karfreitag/Ostern 2027 und Himmelfahrt (nächster Werktag)';
END
$$;
ROLLBACK;
