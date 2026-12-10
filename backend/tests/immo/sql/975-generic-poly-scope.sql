-- 975-generic-poly-scope.sql: Prüfung Paket 8, Geltungsbereich polymorpher Tabellen (Notizen, Fristen, Dokumentverknüpfungen),
-- Kind-Zähler, Anhangszähler, geheime Einstellungen, Maskierung von Steuernummern. Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.fail_msg(p_sql text) RETURNS text LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        RETURN SQLERRM;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
DO $$
DECLARE
    v jsonb; v_pa int; v_pb int; v_ps int; v_oa int; v_ob int; v_ba int; v_bb int; v_ca int; v_cb int; v_na int; v_nb int; v_nc int; v_da int; v_db int; v_m text;
    v_role text;
BEGIN
    DELETE FROM user_scopes_immo;
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_pa;
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_pb;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_ps;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_pa, 'P975 Alpha', '2000-01-01'), (v_pb, 'P975 Beta', '2000-01-01'), (v_ps, 'P975 Gemeinsam', '2000-01-01');
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pa, 'P975 Eigentümer A', '2000-01-01') RETURNING id INTO v_oa;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pb, 'P975 Eigentümer B', '2000-01-01') RETURNING id INTO v_ob;
    INSERT INTO buildings_immo (name, building_type_code, valid_from) VALUES ('P975 Haus A', 'apartment_building', '2000-01-01') RETURNING id INTO v_ba;
    INSERT INTO buildings_immo (name, building_type_code, valid_from) VALUES ('P975 Haus B', 'apartment_building', '2000-01-01') RETURNING id INTO v_bb;
    INSERT INTO ownerships_immo (building_id, holder_owner_id, valid_from) VALUES (v_ba, v_oa, '2000-01-01'), (v_bb, v_ob, '2000-01-01');
    INSERT INTO contracts_immo (contract_type_code, owner_id, valid_from) VALUES ('lease_residential', v_oa, '2020-01-01') RETURNING id INTO v_ca;
    INSERT INTO contracts_immo (contract_type_code, owner_id, valid_from) VALUES ('lease_residential', v_ob, '2020-01-01') RETURNING id INTO v_cb;
    SELECT code INTO v_role FROM role_types_immo ORDER BY code LIMIT 1;
    -- eine Person ist Vertragspartei bei A und bei B (Kind-Zähler darf B nicht verraten)
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, valid_from) VALUES (v_ca, v_ps, v_role, '2020-01-01'), (v_cb, v_ps, v_role, '2020-01-01');
    INSERT INTO notes_immo (entity_type, entity_id, body) VALUES ('building', v_ba, 'P975 GEHEIM-A') RETURNING id INTO v_na;
    INSERT INTO notes_immo (entity_type, entity_id, body) VALUES ('building', v_bb, 'P975 GEHEIM-B-HAUS') RETURNING id INTO v_nb;
    INSERT INTO notes_immo (entity_type, entity_id, body) VALUES ('contract', v_cb, 'P975 GEHEIM-B-VERTRAG') RETURNING id INTO v_nc;
    INSERT INTO user_scopes_immo (employee_id, role_code, owner_id, valid_from) VALUES (1119, 'clerk', v_oa, '2000-01-01');

    -- Notizen: Liste, Einzelabruf, Ändern, Löschen, Anlegen am fremden Haus, Umhängen
    v := immo_api('immo_api_entity_list', '{"entity":"notes_immo","limit":500,"columns":["entity_type","entity_id","body"]}'::jsonb, 1119);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'rows') r WHERE (r ->> 'key')::int = v_na) THEN RAISE EXCEPTION 'A sieht die eigene Notiz nicht'; END IF;
    IF v::text LIKE '%GEHEIM-B%' THEN RAISE EXCEPTION 'Notiz von B in der Liste: %', left(v::text, 300); END IF;
    v := immo_api('immo_api_entity_list', '{"entity":"notes_immo","filter":[{"column":"body","op":"contains","value":"GEHEIM"}],"limit":500}'::jsonb, 1119);
    IF (v ->> 'total')::int <> 1 THEN RAISE EXCEPTION 'Suche in Notizen verrät B: total=%', v ->> 'total'; END IF;
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_entity_get', '{"entity":"notes_immo","id":%s}'::jsonb, 1119)$q$, v_nb));
    IF v_m <> 'IMMO_NOT_FOUND' THEN RAISE EXCEPTION 'Notiz B lesbar: %', v_m; END IF;
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_entity_get', '{"entity":"notes_immo","id":%s}'::jsonb, 1119)$q$, v_nc));
    IF v_m <> 'IMMO_NOT_FOUND' THEN RAISE EXCEPTION 'Notiz am Vertrag B lesbar: %', v_m; END IF;
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"notes_immo","id":%s,"values":{"body":"gehackt"}}'::jsonb, 1119)$q$, v_nb));
    IF v_m <> 'IMMO_NOT_FOUND' THEN RAISE EXCEPTION 'Notiz B änderbar: %', v_m; END IF;
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_entity_delete', '{"entity":"notes_immo","id":%s}'::jsonb, 1119)$q$, v_nb));
    IF v_m <> 'IMMO_NOT_FOUND' THEN RAISE EXCEPTION 'Notiz B löschbar: %', v_m; END IF;
    IF (SELECT body FROM notes_immo WHERE id = v_nb) <> 'P975 GEHEIM-B-HAUS' THEN RAISE EXCEPTION 'Notiz B verändert'; END IF;
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"notes_immo","values":{"entity_type":"building","entity_id":%s,"body":"Einschleusung"}}'::jsonb, 1119)$q$, v_bb));
    IF v_m <> 'IMMO_FORBIDDEN' THEN RAISE EXCEPTION 'Notiz am fremden Haus anlegbar: %', v_m; END IF;
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"notes_immo","id":%s,"values":{"entity_id":%s}}'::jsonb, 1119)$q$, v_na, v_bb));
    IF v_m <> 'IMMO_FORBIDDEN' THEN RAISE EXCEPTION 'Notiz auf fremdes Haus umhängbar: %', v_m; END IF;
    IF (SELECT entity_id FROM notes_immo WHERE id = v_na) <> v_ba THEN RAISE EXCEPTION 'Notiz A wurde umgehängt'; END IF;
    v := immo_api('immo_api_entity_save', format('{"entity":"notes_immo","values":{"entity_type":"building","entity_id":%s,"body":"eigene Notiz"}}', v_ba)::jsonb, 1119);
    v := immo_api('immo_api_entity_delete', format('{"entity":"notes_immo","id":%s}', v_na)::jsonb, 1119);

    -- Kind-Zähler der gemeinsamen Person: nur der Vertrag von A zählt
    v := immo_api('immo_api_entity_get', jsonb_build_object('entity', 'parties_immo', 'id', v_ps), 1119);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'children') c WHERE c ->> 'entity' = 'contract_parties_immo' AND (c ->> 'count')::int = 1) THEN
        RAISE EXCEPTION 'Kind-Zähler verrät fremde Verträge: %', v -> 'children';
    END IF;
    -- Anhangszähler am eigenen Haus zählen nur sichtbare Notizen
    INSERT INTO notes_immo (entity_type, entity_id, body) VALUES ('building', v_ba, 'P975 zweite');
    v := immo_api('immo_api_entity_get', jsonb_build_object('entity', 'buildings_immo', 'id', v_ba), 1119);
    IF (v #>> '{attachments,notes}')::int <> 2 THEN RAISE EXCEPTION 'Anhangszähler Notizen: %', v -> 'attachments'; END IF;

    -- Fristen und Dokumentverknüpfungen: Tabellen mit eigenem Eigentümerbezug
    INSERT INTO deadlines_immo (entity_type, entity_id, owner_id, title, due_on, deadline_type_code, status_code)
        SELECT 'building', v_bb, v_ob, 'P975 Frist B', CURRENT_DATE + 3, t.code, 'open' FROM deadline_types_immo t LIMIT 1;
    v := immo_api('immo_api_entity_list', '{"entity":"deadlines_immo","limit":500}'::jsonb, 1119);
    IF v::text LIKE '%P975 Frist B%' THEN RAISE EXCEPTION 'Frist von B sichtbar'; END IF;
    -- Frist mit eigenem Eigentümer, aber fremdem Haus als Ziel: nicht anlegbar
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"deadlines_immo","values":{"entity_type":"building","entity_id":%s,"owner_id":%s,"title":"Einschleusung","due_on":"2030-01-01","deadline_type_code":"%s","status_code":"open"}}'::jsonb, 1119)$q$,
                              v_bb, v_oa, (SELECT code FROM deadline_types_immo LIMIT 1)));
    IF v_m NOT IN ('IMMO_FORBIDDEN') THEN RAISE EXCEPTION 'Frist am fremden Haus anlegbar: %', v_m; END IF;

    -- geheime Einstellungen sind für niemanden über die generische Schicht lesbar
    INSERT INTO setting_definitions_immo (code, name, data_type_code, is_secret) SELECT 'p975_secret', 'Geheim', code, true FROM param_data_types_immo ORDER BY code LIMIT 1;
    INSERT INTO settings_immo (setting_code, value_text) VALUES ('p975_secret', 'GEHEIMER-WERT');
    INSERT INTO user_scopes_immo (employee_id, role_code, valid_from) VALUES (1121, 'manager', '2000-01-01');
    v := immo_api('immo_api_entity_list', '{"entity":"settings_immo","limit":500}'::jsonb, 1121);
    IF v::text LIKE '%GEHEIMER-WERT%' THEN RAISE EXCEPTION 'Geheime Einstellung in der Liste'; END IF;
    v_m := pg_temp.fail_msg(format($q$SELECT immo_api('immo_api_entity_get', '{"entity":"settings_immo","id":%s}'::jsonb, 1121)$q$, (SELECT id FROM settings_immo WHERE setting_code = 'p975_secret')));
    IF v_m <> 'IMMO_NOT_FOUND' THEN RAISE EXCEPTION 'Geheime Einstellung lesbar: %', v_m; END IF;

    -- Steuernummer des Eigentümers ist ohne Recht maskiert
    INSERT INTO owner_tax_profiles_immo (owner_id, tax_number, valid_from) VALUES (v_oa, '12/345/67890', '2000-01-01');
    v := immo_api('immo_api_entity_list', '{"entity":"owner_tax_profiles_immo","limit":500}'::jsonb, 1119);
    IF v::text LIKE '%12/345/67890%' THEN RAISE EXCEPTION 'Steuernummer im Klartext: %', left(v::text, 300); END IF;
    RAISE NOTICE 'OK 975-generic-poly-scope';
END $$;
ROLLBACK;
