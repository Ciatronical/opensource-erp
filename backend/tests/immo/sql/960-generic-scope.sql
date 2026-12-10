-- 960-generic-scope.sql: Paket 8, Sichtbereich (Eigentümer A gegen Eigentümer B), Umhängen, Rechte, Maskierung
-- Frei erfundene Daten.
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
-- Fehler mit Feldbezug: liefert Meldung und Parameter des Fehlers (DETAIL) als jsonb
CREATE FUNCTION pg_temp.fail_params(p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE v_d text;
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_d = PG_EXCEPTION_DETAIL;
        RETURN jsonb_build_object('message', SQLERRM, 'detail', CASE WHEN v_d ~ '^\{' THEN v_d::jsonb END);
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
DO $$
DECLARE
    v jsonb; v_a integer; v_b integer; v_ua integer; v_ub integer; v_oa integer; v_ob integer; v_pa integer; v_pb integer; v_ba integer; v_bb integer; v_ca integer; v_cb integer;
    v_f jsonb; v_n integer;
BEGIN
    DELETE FROM user_scopes_immo;
    -- Stammdaten ohne Einschränkung anlegen (Rechte noch offen)
    INSERT INTO parties_immo (party_type_code, tax_id, birth_date) VALUES ('company', 'DE-STEUER-A', '1970-05-05') RETURNING id INTO v_pa;
    INSERT INTO parties_immo (party_type_code, tax_id, birth_date) VALUES ('company', 'DE-STEUER-B', '1971-06-06') RETURNING id INTO v_pb;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_pa, 'P8 Alpha Verwaltung', '2000-01-01'), (v_pb, 'P8 Beta Verwaltung', '2000-01-01');
    INSERT INTO party_bank_accounts_immo (party_id, iban, valid_from) VALUES (v_pa, 'DE00 0000 0000 0000 0000 00', '2000-01-01'), (v_pb, 'DE00 0000 0000 0000 0000 00', '2000-01-01');
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pa, 'P8 Eigentümer A', '2000-01-01') RETURNING id INTO v_oa;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_pb, 'P8 Eigentümer B', '2000-01-01') RETURNING id INTO v_ob;
    INSERT INTO buildings_immo (name, building_type_code, valid_from) VALUES ('P8 Haus A', 'apartment_building', '2000-01-01') RETURNING id INTO v_ba;
    INSERT INTO buildings_immo (name, building_type_code, valid_from) VALUES ('P8 Haus B', 'apartment_building', '2000-01-01') RETURNING id INTO v_bb;
    INSERT INTO ownerships_immo (building_id, holder_owner_id, valid_from) VALUES (v_ba, v_oa, '2000-01-01'), (v_bb, v_ob, '2000-01-01');
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_ba, 'P8 Einheit A', 'apartment', '2000-01-01') RETURNING id INTO v_ua;
    INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_bb, 'P8 Einheit B', 'apartment', '2000-01-01') RETURNING id INTO v_ub;
    INSERT INTO contracts_immo (contract_type_code, owner_id, valid_from) VALUES ('lease_residential', v_oa, '2020-01-01') RETURNING id INTO v_ca;
    INSERT INTO contracts_immo (contract_type_code, owner_id, valid_from) VALUES ('lease_residential', v_ob, '2020-01-01') RETURNING id INTO v_cb;
    -- Mitarbeiter 1119: Sachbearbeiter für A; 1120: nur lesen für B
    INSERT INTO user_scopes_immo (employee_id, role_code, owner_id, valid_from) VALUES (1119, 'clerk', v_oa, '2000-01-01'), (1120, 'readonly', v_ob, '2000-01-01');

    -- Liste, Lesen
    v := immo_api('immo_api_entity_list', '{"entity":"buildings_immo","limit":500}'::jsonb, 1119);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'rows') r WHERE (r ->> 'key')::integer = v_ba) THEN RAISE EXCEPTION 'A sieht Haus A nicht'; END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'rows') r WHERE (r ->> 'key')::integer = v_bb) THEN RAISE EXCEPTION 'A sieht Haus B'; END IF;
    v := immo_api('immo_api_entity_list', '{"entity":"buildings_immo","limit":500}'::jsonb, 1120);
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'rows') r WHERE (r ->> 'key')::integer = v_ba) OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'rows') r WHERE (r ->> 'key')::integer = v_bb) THEN RAISE EXCEPTION 'B sieht falsche Häuser'; END IF;
    v := immo_api('immo_api_entity_list', '{"entity":"units_immo","limit":500}'::jsonb, 1119);
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'rows') r WHERE (r ->> 'key')::integer = v_ub) OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'rows') r WHERE (r ->> 'key')::integer = v_ua) THEN RAISE EXCEPTION 'Einheiten-Sichtbereich'; END IF;
    v := immo_api('immo_api_entity_list', '{"entity":"contracts_immo","limit":500}'::jsonb, 1119);
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'rows') r WHERE (r ->> 'key')::integer = v_cb) OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'rows') r WHERE (r ->> 'key')::integer = v_ca) THEN RAISE EXCEPTION 'Verträge-Sichtbereich'; END IF;
    -- Gesamtzahl stimmt mit dem Sichtbereich überein
    v := immo_api('immo_api_entity_list', '{"entity":"owners_immo"}'::jsonb, 1119);
    IF (v ->> 'total')::integer <> 1 THEN RAISE EXCEPTION 'Eigentümer total für A: %', v ->> 'total'; END IF;
    PERFORM immo_api('immo_api_entity_get', jsonb_build_object('entity', 'buildings_immo', 'id', v_ba), 1119);
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_get', '{"entity":"buildings_immo","id":%s}'::jsonb, 1119)$q$, v_bb));
    IF v_f ->> 'message' NOT IN ('IMMO_NOT_FOUND', 'IMMO_FORBIDDEN') THEN RAISE EXCEPTION 'Get fremdes Haus: %', v_f; END IF;
    -- Nachschlagen und Suche zeigen nichts Fremdes
    v := immo_api('immo_api_entity_lookup', '{"entity":"buildings_immo","search":"P8 Haus"}'::jsonb, 1119);
    IF v::text LIKE '%P8 Haus B%' THEN RAISE EXCEPTION 'Lookup verrät Haus B: %', v; END IF;
    v := immo_api('immo_api_search', '{"text":"P8"}'::jsonb, 1119);
    IF v::text LIKE '%Haus B%' OR v::text LIKE '%Beta Verwaltung%' OR v::text LIKE '%Einheit B%' THEN RAISE EXCEPTION 'Suche verrät B: %', left(v::text, 400); END IF;
    IF v::text NOT LIKE '%Haus A%' THEN RAISE EXCEPTION 'Suche findet A nicht: %', left(v::text, 400); END IF;
    -- Parteien: nur die im eigenen Sichtbereich
    v := immo_api('immo_api_entity_list', '{"entity":"parties_immo","limit":500}'::jsonb, 1119);
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'rows') r WHERE (r ->> 'key')::integer = v_pb) THEN RAISE EXCEPTION 'Partei B sichtbar'; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'rows') r WHERE (r ->> 'key')::integer = v_pa) THEN RAISE EXCEPTION 'Partei A nicht sichtbar'; END IF;

    -- Schreiben im eigenen Bereich
    v := immo_api('immo_api_entity_save', jsonb_build_object('entity', 'units_immo', 'id', v_ua, 'values', jsonb_build_object('name', 'P8 Einheit A neu')), 1119);
    -- Schreiben bei fremdem Datensatz
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"units_immo","id":%s,"values":{"name":"gekapert"}}'::jsonb, 1119)$q$, v_ub));
    IF v_f ->> 'message' NOT IN ('IMMO_NOT_FOUND', 'IMMO_FORBIDDEN') THEN RAISE EXCEPTION 'Save fremde Einheit: %', v_f; END IF;
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_delete', '{"entity":"units_immo","id":%s}'::jsonb, 1119)$q$, v_ub));
    IF v_f ->> 'message' NOT IN ('IMMO_NOT_FOUND', 'IMMO_FORBIDDEN') THEN RAISE EXCEPTION 'Delete fremde Einheit: %', v_f; END IF;
    IF (SELECT name FROM units_immo WHERE id = v_ub) <> 'P8 Einheit B' THEN RAISE EXCEPTION 'Einheit B verändert'; END IF;
    -- Anlegen in fremdem Haus, Umhängen in fremdes Haus (neuer Zustand wird geprüft)
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"units_immo","values":{"building_id":%s,"name":"Fremdeinheit","unit_type_code":"apartment","valid_from":"2020-01-01"}}'::jsonb, 1119)$q$, v_bb));
    IF v_f ->> 'message' NOT IN ('IMMO_FORBIDDEN', 'IMMO_NOT_FOUND', 'IMMO_REFERENCE') THEN RAISE EXCEPTION 'Anlegen im fremden Haus: %', v_f; END IF;
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"units_immo","id":%s,"values":{"building_id":%s}}'::jsonb, 1119)$q$, v_ua, v_bb));
    IF v_f ->> 'message' NOT IN ('IMMO_FORBIDDEN', 'IMMO_NOT_FOUND', 'IMMO_REFERENCE') THEN RAISE EXCEPTION 'Umhängen ins fremde Haus: %', v_f; END IF;
    IF (SELECT building_id FROM units_immo WHERE id = v_ua) <> v_ba THEN RAISE EXCEPTION 'Einheit A wurde umgehängt'; END IF;
    -- Vertrag eines fremden Eigentümers zuordnen
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"contracts_immo","id":%s,"values":{"owner_id":%s}}'::jsonb, 1119)$q$, v_ca, v_ob));
    IF v_f ->> 'message' NOT IN ('IMMO_FORBIDDEN', 'IMMO_NOT_FOUND', 'IMMO_REFERENCE') THEN RAISE EXCEPTION 'Vertrag zu fremdem Eigentümer: %', v_f; END IF;
    IF (SELECT owner_id FROM contracts_immo WHERE id = v_ca) <> v_oa THEN RAISE EXCEPTION 'Vertrag A wurde umgehängt'; END IF;
    -- Eigentümer, Häuser anlegen und Katalog pflegen darf nur der globale Bereich
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_save', '{"entity":"buildings_immo","values":{"name":"Neu","building_type_code":"apartment_building","valid_from":"2020-01-01"}}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_FORBIDDEN' THEN RAISE EXCEPTION 'Haus anlegen im Teilbereich: %', v_f; END IF;
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_save', '{"entity":"unit_types_immo","values":{"code":"p8_x","name":"X"}}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_FORBIDDEN' THEN RAISE EXCEPTION 'Katalog im Teilbereich: %', v_f; END IF;
    -- Nur-Lesen-Rolle darf nicht schreiben
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"units_immo","id":%s,"values":{"name":"x"}}'::jsonb, 1120)$q$, v_ub));
    IF v_f ->> 'message' <> 'IMMO_FORBIDDEN' THEN RAISE EXCEPTION 'Nur-Lesen schreibt: %', v_f; END IF;
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_delete', '{"entity":"units_immo","id":%s}'::jsonb, 1120)$q$, v_ub));
    IF v_f ->> 'message' <> 'IMMO_FORBIDDEN' THEN RAISE EXCEPTION 'Nur-Lesen löscht: %', v_f; END IF;
    -- Mitarbeiter ohne jede Zuordnung sieht nichts und darf nichts
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_list', '{"entity":"buildings_immo"}'::jsonb, 1121)$q$);
    IF v_f ->> 'message' <> 'IMMO_FORBIDDEN' THEN RAISE EXCEPTION 'Mitarbeiter ohne Zuordnung: %', v_f; END IF;

    -- Maskierung: Sachbearbeiter ohne Recht sieht keine IBAN und kein Geburtsdatum, eine zurückgesendete Maske ändert nichts
    v := immo_api('immo_api_entity_list', '{"entity":"party_bank_accounts_immo","limit":500}'::jsonb, 1119);
    IF v::text LIKE '%DE00 0000 0000 0000 0000 00%' THEN RAISE EXCEPTION 'IBAN im Klartext: %', left(v::text, 300); END IF;
    IF v ->> 'total' <> '1' THEN RAISE EXCEPTION 'Bankkonten im Sichtbereich: %', v ->> 'total'; END IF;
    v := immo_api('immo_api_entity_get', jsonb_build_object('entity', 'parties_immo', 'id', v_pa), 1119);
    IF v::text LIKE '%1970-05-05%' OR v::text LIKE '%DE-STEUER-A%' THEN RAISE EXCEPTION 'Sensibles im Klartext: %', left(v::text, 300); END IF;
    v := immo_api('immo_api_entity_save', jsonb_build_object('entity', 'parties_immo', 'id', v_pa, 'values', (v -> 'values') || '{"note":"Notiz P8"}'::jsonb, 'version', v ->> 'version'), 1119);
    IF (SELECT tax_id FROM parties_immo WHERE id = v_pa) <> 'DE-STEUER-A' OR (SELECT birth_date FROM parties_immo WHERE id = v_pa) <> '1970-05-05' THEN RAISE EXCEPTION 'Maske hat Daten überschrieben'; END IF;
    -- Verwalter mit globalem Bereich und Recht: voller Klartext
    INSERT INTO user_scopes_immo (employee_id, role_code, valid_from) VALUES (1121, 'manager', '2000-01-01');
    v := immo_api('immo_api_entity_get', jsonb_build_object('entity', 'parties_immo', 'id', v_pa), 1121);
    IF v #>> '{values,tax_id}' <> 'DE-STEUER-A' THEN RAISE EXCEPTION 'Klartext ohne Einschränkung fehlt: %', left(v::text, 300); END IF;
    RAISE NOTICE 'OK 960-generic-scope';
END $$;
ROLLBACK;
