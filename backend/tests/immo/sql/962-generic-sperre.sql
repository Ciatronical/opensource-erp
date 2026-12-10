-- 962-generic-sperre.sql: Paket 8, gesperrte Datensätze, Systemzeilen, schreibgeschützte Tabellen, Löschschutz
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
    v jsonb; v_f jsonb; v_e integer := 1119; v_p integer; v_o integer; v_bg integer; v_s integer; v_adj integer; v_c integer; v_t text; v_cnt integer;
BEGIN
    DELETE FROM user_scopes_immo;
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_p;
    INSERT INTO owners_immo (party_id, short_name, valid_from) VALUES (v_p, 'P8 Sperre Eigentümer', '2000-01-01') RETURNING id INTO v_o;
    INSERT INTO billing_groups_immo (code, name, billing_group_type_code, owner_id, valid_from) VALUES ('P8-BG', 'P8 Abrechnungskreis', 'building', v_o, '2000-01-01') RETURNING id INTO v_bg;
    INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, owner_id, period_from, period_to, version_no, status_code, scenario) VALUES (v_bg, 'operating_costs', v_o, '2024-01-01', '2024-12-31', 1, 'draft', 'P8') RETURNING id INTO v_s;

    -- Abrechnungen selbst sind in der generischen Schicht schreibgeschützt
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"settlements_immo","id":%s,"values":{"scenario":"x"}}'::jsonb, 1119)$q$, v_s));
    IF v_f ->> 'message' <> 'IMMO_READONLY' THEN RAISE EXCEPTION 'Abrechnung schreibbar: %', v_f; END IF;
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_delete', '{"entity":"settlements_immo","id":%s}'::jsonb, 1119)$q$, v_s));
    IF v_f ->> 'message' <> 'IMMO_READONLY' THEN RAISE EXCEPTION 'Abrechnung löschbar: %', v_f; END IF;
    -- Lesen bleibt möglich
    v := immo_api('immo_api_entity_get', jsonb_build_object('entity', 'settlements_immo', 'id', v_s), v_e);
    IF (immo_api('immo_api_meta_entity', '{"entity":"settlements_immo"}'::jsonb, v_e)) #>> '{meta,readonly}' <> 'true' THEN RAISE EXCEPTION 'Meta kennzeichnet schreibgeschützte Tabelle nicht'; END IF;
    IF (immo_api('immo_api_meta_entity', '{"entity":"settlement_adjustments_immo"}'::jsonb, v_e)) #>> '{meta,readonly}' <> 'false' THEN RAISE EXCEPTION 'Meta: Handkorrekturen sind schreibbar'; END IF;

    -- Handkorrektur vor der Sperre anlegen und ändern
    v := immo_api('immo_api_entity_save', jsonb_build_object('entity', 'settlement_adjustments_immo', 'values', jsonb_build_object('settlement_id', v_s, 'adjustment_kind_code', 'surcharge', 'amount', 12.5, 'reason', 'P8 Aufschlag')), v_e);
    v_adj := (v ->> 'key')::integer;
    v := immo_api('immo_api_entity_save', jsonb_build_object('entity', 'settlement_adjustments_immo', 'id', v_adj, 'values', jsonb_build_object('amount', 13)), v_e);
    -- festgeschrieben: Ändern, Löschen und Anlegen werden mit IMMO_LOCKED abgelehnt
    UPDATE settlements_immo SET is_locked = true WHERE id = v_s;
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"settlement_adjustments_immo","id":%s,"values":{"amount":99}}'::jsonb, 1119)$q$, v_adj));
    IF v_f ->> 'message' <> 'IMMO_LOCKED' THEN RAISE EXCEPTION 'Ändern trotz Sperre: %', v_f; END IF;
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_delete', '{"entity":"settlement_adjustments_immo","id":%s}'::jsonb, 1119)$q$, v_adj));
    IF v_f ->> 'message' <> 'IMMO_LOCKED' THEN RAISE EXCEPTION 'Löschen trotz Sperre: %', v_f; END IF;
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"settlement_adjustments_immo","values":{"settlement_id":%s,"adjustment_kind_code":"surcharge","amount":1,"reason":"neu"}}'::jsonb, 1119)$q$, v_s));
    IF v_f ->> 'message' <> 'IMMO_LOCKED' THEN RAISE EXCEPTION 'Anlegen trotz Sperre: %', v_f; END IF;
    IF (SELECT amount FROM settlement_adjustments_immo WHERE id = v_adj) <> 13 THEN RAISE EXCEPTION 'Betrag trotz Sperre verändert'; END IF;
    -- Der Sperr-Fehler trägt die Abrechnung als Parameter
    IF (v_f #>> '{detail,settlement_id}')::integer <> v_s THEN RAISE EXCEPTION 'IMMO_LOCKED ohne Abrechnung: %', v_f; END IF;

    -- Systemzeilen: Katalogzeile mit is_system lässt sich weder löschen noch umbenennen, nur sortieren und deaktivieren
    SELECT code INTO v_t FROM unit_types_immo WHERE is_system LIMIT 1;
    IF v_t IS NULL THEN RAISE EXCEPTION 'Keine Systemzeile im Katalog vorhanden'; END IF;
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_delete', '{"entity":"unit_types_immo","id":"%s"}'::jsonb, 1119)$q$, v_t));
    IF v_f ->> 'message' <> 'IMMO_SYSTEM_ROW' THEN RAISE EXCEPTION 'Systemzeile löschbar: %', v_f; END IF;
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"unit_types_immo","id":"%s","values":{"name":"Umbenannt"}}'::jsonb, 1119)$q$, v_t));
    IF v_f ->> 'message' <> 'IMMO_SYSTEM_ROW' OR v_f #>> '{detail,params,field}' <> 'name' THEN RAISE EXCEPTION 'Systemzeile umbenennbar: %', v_f; END IF;
    PERFORM immo_api('immo_api_entity_save', jsonb_build_object('entity', 'unit_types_immo', 'id', v_t, 'values', jsonb_build_object('sort', 77)), v_e);
    IF (SELECT sort FROM unit_types_immo WHERE code = v_t) <> 77 THEN RAISE EXCEPTION 'Sortierung der Systemzeile nicht änderbar'; END IF;

    -- Schutzspalten lassen sich nie über die Nutzlast setzen
    v_f := pg_temp.fail_params($q$SELECT immo_api('immo_api_entity_save', '{"entity":"buildings_immo","values":{"name":"P8 Schutz","building_type_code":"apartment_building","valid_from":"2020-01-01","is_demo":true,"created_by":7,"updated_at":"2001-01-01"}}'::jsonb, 1119)$q$);
    IF v_f ->> 'message' <> 'IMMO_READONLY' OR v_f #>> '{detail,params,fields,is_demo}' <> 'IMMO_READONLY' OR v_f #>> '{detail,params,fields,created_by}' <> 'IMMO_READONLY' OR v_f #>> '{detail,params,fields,updated_at}' <> 'IMMO_READONLY' THEN RAISE EXCEPTION 'Schutzspalten: %', v_f; END IF;
    IF EXISTS (SELECT 1 FROM buildings_immo WHERE name = 'P8 Schutz') THEN RAISE EXCEPTION 'Haus trotz Ablehnung angelegt'; END IF;

    -- Löschschutz bei Verträgen: nur Entwürfe löschbar
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from) VALUES ('lease_residential', v_o, 'active', '2020-01-01') RETURNING id INTO v_c;
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_delete', '{"entity":"contracts_immo","id":%s}'::jsonb, 1119)$q$, v_c));
    IF v_f ->> 'message' <> 'IMMO_CONTRACT_NOT_DELETABLE' THEN RAISE EXCEPTION 'Laufender Vertrag löschbar: %', v_f; END IF;
    UPDATE contracts_immo SET status_code = 'draft' WHERE id = v_c;
    PERFORM immo_api('immo_api_entity_delete', jsonb_build_object('entity', 'contracts_immo', 'id', v_c), v_e);
    IF EXISTS (SELECT 1 FROM contracts_immo WHERE id = v_c) THEN RAISE EXCEPTION 'Entwurf nicht gelöscht'; END IF;

    -- Veralteter Stand: Version stimmt nicht mehr
    PERFORM immo_api('immo_api_entity_save', jsonb_build_object('entity', 'owners_immo', 'id', v_o, 'values', jsonb_build_object('note', 'erste Änderung')), v_e);
    v := immo_api('immo_api_entity_get', jsonb_build_object('entity', 'owners_immo', 'id', v_o), v_e);
    IF v ->> 'version' IS NULL THEN RAISE EXCEPTION 'Version fehlt nach Änderung'; END IF;
    PERFORM immo_api('immo_api_entity_save', jsonb_build_object('entity', 'owners_immo', 'id', v_o, 'values', jsonb_build_object('note', 'mit aktuellem Stand'), 'version', v ->> 'version'), v_e);
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"owners_immo","id":%s,"values":{"note":"zweite"},"version":"2001-01-01 00:00:00+00"}'::jsonb, 1119)$q$, v_o));
    IF v_f ->> 'message' <> 'IMMO_CONFLICT' THEN RAISE EXCEPTION 'Veralteter Stand: %', v_f; END IF;
    -- Rechte-, Protokoll- und Motor-Tabellen sind schreibgeschützt
    FOREACH v_t IN ARRAY ARRAY['audit_logs_immo','user_scopes_immo','role_permissions_immo','period_closings_immo','settlement_lines_immo'] LOOP
        v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"%s","values":{"note":"x"}}'::jsonb, 1119)$q$, v_t));
        IF v_f ->> 'message' NOT IN ('IMMO_READONLY', 'IMMO_ENTITY_UNKNOWN') THEN RAISE EXCEPTION 'Tabelle % schreibbar: %', v_t, v_f; END IF;
    END LOOP;
    RAISE NOTICE 'OK 962-generic-sperre';
END $$;
ROLLBACK;
