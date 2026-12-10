-- 952-generic-zeitraum.sql: Paket 8, Fachtabelle mit Zeitraum (Vertragspositionen): Liste, Filter, Suche, Stichtag, "zum Stichtag ändern"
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
CREATE FUNCTION pg_temp.fail_params(p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE v_d text;
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_d = PG_EXCEPTION_DETAIL;
        RETURN jsonb_build_object('message', SQLERRM, 'detail', v_d::jsonb);
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
DO $$
DECLARE
    v jsonb; v_e integer := 1119; v_f jsonb; v_party integer; v_owner integer; v_contract integer; v_i1 integer; v_i2 integer; v_new integer; v_ver text;
BEGIN
    DELETE FROM user_scopes_immo;
    v := immo_api('immo_api_entity_save', '{"entity":"parties_immo","values":{"party_type_code":"company","tax_id":"12/345/67890"}}'::jsonb, v_e);
    v_party := (v ->> 'key')::integer;
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (v_party, 'legal', 'P8 Beispiel GmbH', DATE '2020-01-01');
    v := immo_api('immo_api_entity_save', jsonb_build_object('entity', 'owners_immo', 'values', jsonb_build_object('party_id', v_party, 'short_name', 'P8 Eigentümer', 'valid_from', '2020-01-01')), v_e);
    v_owner := (v ->> 'key')::integer;
    IF v ->> 'label' <> 'P8 Eigentümer' OR v #>> '{labels,party_id}' <> 'P8 Beispiel GmbH' THEN RAISE EXCEPTION 'Eigentümer: %', v; END IF;
    v := immo_api('immo_api_entity_save', jsonb_build_object('entity', 'contracts_immo', 'values', jsonb_build_object('contract_type_code', 'lease_residential', 'owner_id', v_owner, 'status_code', 'draft', 'title', 'P8 Mietvertrag', 'contract_no', 'P8-001', 'valid_from', '2024-01-01')), v_e);
    v_contract := (v ->> 'key')::integer;
    IF v ->> 'label' <> 'P8-001 · P8 Mietvertrag' THEN RAISE EXCEPTION 'Vertragsbezeichnung: %', v ->> 'label'; END IF;
    -- Vorgabe valid_from = heute, wenn nicht angegeben
    v := immo_api('immo_api_entity_save', jsonb_build_object('entity', 'contract_items_immo', 'values', jsonb_build_object('contract_id', v_contract, 'item_type_code', 'net_cold_rent', 'amount', 500, 'valid_from', '2024-01-01', 'valid_to', '2024-12-31')), v_e);
    v_i1 := (v ->> 'key')::integer;
    IF v #>> '{values,amount}' <> '500.00' AND (v #>> '{values,amount}')::numeric <> 500 THEN RAISE EXCEPTION 'Betrag: %', v #>> '{values,amount}'; END IF;
    IF v #>> '{labels,item_type_code}' IS NULL OR v #>> '{labels,contract_id}' IS NULL THEN RAISE EXCEPTION 'Anzeige-Texte: %', v -> 'labels'; END IF;
    v := immo_api('immo_api_entity_save', jsonb_build_object('entity', 'contract_items_immo', 'values', jsonb_build_object('contract_id', v_contract, 'item_type_code', 'prepayment_operating', 'amount', '120.5', 'valid_from', '2024-01-01')), v_e);
    v_i2 := (v ->> 'key')::integer;
    -- Typfehler: Betrag als Text, Datum falsch
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"contract_items_immo","values":{"contract_id":%s,"item_type_code":"net_cold_rent","amount":"viel","valid_from":"2024-01-01"}}'::jsonb, 1119)$q$, v_contract));
    IF v_f ->> 'message' <> 'IMMO_PARAM' OR v_f #>> '{detail,params,field}' <> 'amount' THEN RAISE EXCEPTION 'Betrag Typ: %', v_f; END IF;
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"contract_items_immo","values":{"contract_id":%s,"item_type_code":"net_cold_rent","amount":1,"valid_from":"31.12.2024"}}'::jsonb, 1119)$q$, v_contract));
    IF v_f ->> 'message' <> 'IMMO_PARAM' OR v_f #>> '{detail,params,field}' <> 'valid_from' THEN RAISE EXCEPTION 'Datum Typ: %', v_f; END IF;
    -- Überlappung wird sauber gemeldet
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_save', '{"entity":"contract_items_immo","values":{"contract_id":%s,"item_type_code":"net_cold_rent","position_no":1,"amount":1,"valid_from":"2024-06-01","valid_to":"2024-07-01"}}'::jsonb, 1119)$q$, v_contract));
    IF v_f ->> 'message' <> 'IMMO_OVERLAP' THEN RAISE EXCEPTION 'Überlappung: %', v_f; END IF;

    -- Liste: Filter, Suche, Sortierung, Seiten, Stichtag
    v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'contract_items_immo', 'filter', jsonb_build_array(jsonb_build_object('column', 'contract_id', 'op', 'eq', 'value', v_contract))), v_e);
    IF (v ->> 'total')::integer <> 2 OR jsonb_array_length(v -> 'rows') <> 2 THEN RAISE EXCEPTION 'Liste: %', left(v::text, 300); END IF;
    IF v #>> '{rows,0,labels,item_type_code}' IS NULL THEN RAISE EXCEPTION 'Listen-Anzeigetexte'; END IF;
    v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'contract_items_immo', 'filter', jsonb_build_object('contract_id', v_contract, 'item_type_code', jsonb_build_array('net_cold_rent', 'x'))), v_e);
    IF (v ->> 'total')::integer <> 1 THEN RAISE EXCEPTION 'Filter in/Objektform: %', left(v::text, 300); END IF;
    v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'contract_items_immo', 'filter', jsonb_build_array(jsonb_build_object('column', 'contract_id', 'value', v_contract), jsonb_build_object('column', 'amount', 'op', 'between', 'value', jsonb_build_array(100, 200))), 'sort', '-amount'), v_e);
    IF (v ->> 'total')::integer <> 1 OR (v #>> '{rows,0,key}')::integer <> v_i2 THEN RAISE EXCEPTION 'between: %', left(v::text, 300); END IF;
    v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'contract_items_immo', 'filter', jsonb_build_array(jsonb_build_object('column', 'contract_id', 'value', v_contract)), 'sort', jsonb_build_array(jsonb_build_object('column', 'amount', 'dir', 'desc')), 'limit', 1, 'offset', 1), v_e);
    IF (v ->> 'total')::integer <> 2 OR jsonb_array_length(v -> 'rows') <> 1 OR (v #>> '{rows,0,key}')::integer <> v_i2 THEN RAISE EXCEPTION 'Seiten und Sortierung: %', left(v::text, 300); END IF;
    v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'contract_items_immo', 'filter', jsonb_build_array(jsonb_build_object('column', 'contract_id', 'value', v_contract)), 'on_date', '2025-03-01'), v_e);
    IF (v ->> 'total')::integer <> 1 OR (v #>> '{rows,0,key}')::integer <> v_i2 THEN RAISE EXCEPTION 'Stichtag 2025 (nur die offene Zeile): %', left(v::text, 300); END IF;
    v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'contracts_immo', 'search', 'p8-001 mietvertrag'), v_e);
    IF (v ->> 'total')::integer <> 1 THEN RAISE EXCEPTION 'Suche: %', left(v::text, 300); END IF;
    v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'contracts_immo', 'search', 'gibtesnicht'), v_e);
    IF (v ->> 'total')::integer <> 0 THEN RAISE EXCEPTION 'Suche ohne Treffer'; END IF;
    v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'parties_immo', 'search', 'beispiel gmbh'), v_e);
    IF (v ->> 'total')::integer <> 1 OR v #>> '{rows,0,label}' <> 'P8 Beispiel GmbH' THEN RAISE EXCEPTION 'Personensuche über Namen: %', left(v::text, 300); END IF;
    v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'contract_items_immo', 'limit', 100000), v_e);
    IF (v ->> 'limit')::integer <> 500 THEN RAISE EXCEPTION 'Limit nicht begrenzt: %', v ->> 'limit'; END IF;

    -- Kinder und Anhänge in get
    v := immo_api('immo_api_entity_get', jsonb_build_object('entity', 'contracts_immo', 'id', v_contract), v_e);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'children') c WHERE c ->> 'entity' = 'contract_items_immo' AND (c ->> 'count')::integer = 2) THEN RAISE EXCEPTION 'Kind-Zähler: %', v -> 'children'; END IF;
    IF v #>> '{attachments,entity_type}' <> 'contract' THEN RAISE EXCEPTION 'Anhänge: %', v -> 'attachments'; END IF;
    -- Verweis-Suche
    v := immo_api('immo_api_entity_lookup', '{"entity":"contracts_immo","search":"p8-001"}'::jsonb, v_e);
    IF jsonb_array_length(v -> 'items') <> 1 OR v #>> '{items,0,label}' <> 'P8-001 · P8 Mietvertrag' THEN RAISE EXCEPTION 'lookup: %', v; END IF;
    v := immo_api('immo_api_entity_lookup', jsonb_build_object('entity', 'contracts_immo', 'ids', jsonb_build_array(v_contract)), v_e);
    IF jsonb_array_length(v -> 'items') <> 1 THEN RAISE EXCEPTION 'lookup ids: %', v; END IF;
    v := immo_api('immo_api_entity_lookup', '{"entity":"unit_types_immo","search":"wohn"}'::jsonb, v_e);
    IF jsonb_array_length(v -> 'items') < 1 THEN RAISE EXCEPTION 'lookup Katalog: %', v; END IF;

    -- zum Stichtag ändern: Betrag der ersten Position ab 01.07.2024 auf 550
    v := immo_api('immo_api_entity_get', jsonb_build_object('entity', 'contract_items_immo', 'id', v_i1), v_e);
    v_ver := v ->> 'version';
    v := immo_api('immo_api_entity_change_from', jsonb_build_object('entity', 'contract_items_immo', 'id', v_i1, 'effective_on', '2024-07-01', 'values', jsonb_build_object('amount', 550), 'version', v_ver), v_e);
    v_new := (v ->> 'key')::integer;
    IF v_new = v_i1 OR (v #>> '{values,amount}')::numeric <> 550 OR v #>> '{values,valid_from}' <> '2024-07-01' OR v #>> '{values,valid_to}' <> '2024-12-31' THEN RAISE EXCEPTION 'Stichtagsänderung neu: %', v -> 'values'; END IF;
    IF (SELECT valid_to FROM contract_items_immo WHERE id = v_i1) <> DATE '2024-06-30' THEN RAISE EXCEPTION 'alte Zeile nicht geschlossen'; END IF;
    IF (SELECT amount FROM contract_items_immo WHERE id = v_i1) <> 500 THEN RAISE EXCEPTION 'alte Zeile verändert'; END IF;
    IF (SELECT item_type_code FROM contract_items_immo WHERE id = v_new) <> 'net_cold_rent' OR (SELECT created_by FROM contract_items_immo WHERE id = v_new) IS NULL THEN RAISE EXCEPTION 'neue Zeile unvollständig'; END IF;
    v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'contract_items_immo', 'filter', jsonb_build_array(jsonb_build_object('column', 'item_type_code', 'value', 'net_cold_rent'), jsonb_build_object('column', 'contract_id', 'value', v_contract)), 'on_date', '2024-08-15'), v_e);
    IF (v ->> 'total')::integer <> 1 OR (v #>> '{rows,0,key}')::integer <> v_new THEN RAISE EXCEPTION 'Stichtagssicht Aug: %', left(v::text, 300); END IF;
    v := immo_api('immo_api_entity_list', jsonb_build_object('entity', 'contract_items_immo', 'filter', jsonb_build_array(jsonb_build_object('column', 'item_type_code', 'value', 'net_cold_rent'), jsonb_build_object('column', 'contract_id', 'value', v_contract)), 'on_date', '2024-03-15'), v_e);
    IF (v ->> 'total')::integer <> 1 OR (v #>> '{rows,0,key}')::integer <> v_i1 THEN RAISE EXCEPTION 'Stichtagssicht März: %', left(v::text, 300); END IF;
    -- veraltete Version, Stichtag außerhalb, Zeitraum in values, Tabelle ohne Zeitraum
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api('immo_api_entity_change_from', '{"entity":"contract_items_immo","id":%s,"effective_on":"2024-03-01","values":{"amount":1},"version":"2000-01-01T00:00:00+00:00"}'::jsonb, 1119)$q$, v_i2), 'IMMO_CONFLICT');
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_change_from', '{"entity":"contract_items_immo","id":%s,"effective_on":"2023-01-01","values":{"amount":1}}'::jsonb, 1119)$q$, v_i2));
    IF v_f ->> 'message' <> 'IMMO_PARAM' OR v_f #>> '{detail,params,field}' <> 'effective_on' THEN RAISE EXCEPTION 'Stichtag außerhalb: %', v_f; END IF;
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_change_from', '{"entity":"contract_items_immo","id":%s,"effective_on":"2025-01-01","values":{"valid_to":"2030-01-01"}}'::jsonb, 1119)$q$, v_i2));
    IF v_f ->> 'message' <> 'IMMO_PARAM' OR v_f #>> '{detail,params,field}' <> 'valid_to' THEN RAISE EXCEPTION 'Zeitraum in values: %', v_f; END IF;
    PERFORM pg_temp.expect_fail($q$SELECT immo_api('immo_api_entity_change_from', '{"entity":"unit_types_immo","id":"apartment","effective_on":"2025-01-01","values":{}}'::jsonb, 1119)$q$, 'IMMO_PARAM');
    -- Eltern mit Kindern sind nicht löschbar (Vertrag mit Positionen), die Positionen schon
    v_f := pg_temp.fail_params(format($q$SELECT immo_api('immo_api_entity_delete', '{"entity":"owners_immo","id":%s}'::jsonb, 1119)$q$, v_owner));
    IF v_f ->> 'message' <> 'IMMO_IN_USE' THEN RAISE EXCEPTION 'Eigentümer in Verwendung: %', v_f; END IF;
    v := immo_api('immo_api_entity_delete', jsonb_build_object('entity', 'contract_items_immo', 'id', v_new), v_e);
    IF NOT (v ->> 'deleted')::boolean THEN RAISE EXCEPTION 'Position löschen: %', v; END IF;
    RAISE NOTICE 'OK 952-generic-zeitraum';
END $$;
ROLLBACK;
