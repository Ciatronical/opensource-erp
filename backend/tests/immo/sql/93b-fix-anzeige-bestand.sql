-- 93b-fix-anzeige-bestand.sql: Nachbesserungen aus der Sichtprüfung der Oberfläche mit einem echten Bestand (neutrale Fantasiedaten).
--  93b.1 Klärungspunkte: Eigentümer über die Sache abgeleitet, Liste und Zähler aus einer Quelle
--  93b.2 Fristen: eine Zählweise (overdue, today, this_week, next_30_days, unknown), Arbeitslisten zählen nicht als Frist
--  93b.3 Daten und Beträge in Texten deutsch (immo_fmt_text, immo_fmt_money)
--  93b.4 Importierte Alt-Abrechnung: Zustelldatum fehlt statt Überfälligkeit, Summen abgeleitet
--  93b.5 Bezeichnung der Abrechnung in Verweisen, Bezeichnungen der generischen Schicht ohne rohe Zeitstempel
--  93b.6 Befundtexte: Beträge deutsch, Sachen mit Bezeichnung (LEASE-OVERLAP, CONTRACT-DEPOSIT-MAX, Abrechnungsregeln)
--  93b.7 Einstellungen: allowed_value_labels und value_label; Rechtsparameter ohne rohe Schlüssel im Namen
--  93b.8 Betreiberpflicht mit unbekanntem Termin: Zustand unknown, nicht überfällig
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.eq(p_name text, p_is anyelement, p_should anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS DISTINCT FROM p_should THEN RAISE EXCEPTION 'FAIL % : ist % soll %', p_name, p_is, p_should; END IF;
END $f$;
DO $$
DECLARE
    v jsonb; v_ids jsonb; v_owner integer; v_owner2 integer; v_grp integer; v_bld integer; v_u1 integer; v_c1 integer; v_c2 integer; v_s integer; v_n integer; v_cid integer; v_o integer; v_txt text;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v := immo_setup_building($j${"tag":"T93B","effective_from":"2023-01-01",
 "owner":{"name":"Muster Verwaltung Anzeige","code":"T93B-OWN"},
 "plot":{"name":"Grundstück Beispielweg 93","street":"Beispielweg 93","city":"Musterstadt","parcels":[{"parcel_no":"93/1","area_m2":400}]},
 "building":{"code":"T93B-H1","name":"Haus Beispielweg 93","building_type_code":"apartment_building","street":"Beispielweg 93","city":"Musterstadt","year_built":1995,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"billing_area":60,"persons":2,
    "lease":{"contract_no":"T93B-MV-1","valid_from":"2023-01-01","rent_net":500,"tenants":[{"name":"Mieter Eins"}],"prepayments":[{"settlement_kind":"operating_costs","amount":100}]}}
  ],
  "cost_types":["property_tax"]
 }}$j$::jsonb);
    IF (v ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Setup: %', v; END IF;
    v_ids := v -> 'ids';
    v_grp := (SELECT (jsonb_each_text(v_ids -> 'billing_groups')).value::integer LIMIT 1);
    v_owner := (v_ids ->> 'owner_id')::integer;
    v_u1 := (v_ids #>> '{units,W1}')::integer; v_c1 := (v_ids #>> '{contracts,W1}')::integer;
    v_bld := (v_ids #>> '{building_ids,0}')::integer;

    -- 93b.1 Klärungspunkte: ein zweiter Eigentümer, Fragen an Haus (ohne owner_id), Einheit, Vertrag
    INSERT INTO parties_immo (id, party_type_code) VALUES (93990, 'company');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (93990, 'legal', 'Muster Zweit 93', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (93990, 93990, 'Zweit 93', '2000-01-01');
    UPDATE clarifications_immo SET status_code = 'dismissed' WHERE status_code IN ('open', 'snoozed');
    INSERT INTO clarifications_immo (entity_type, entity_id, owner_id, question, blocks_finalize) VALUES
        ('building', v_bld, NULL, 'Frage zum Haus', false), ('unit', v_u1, NULL, 'Frage zur Einheit', true), ('contract', v_c1, NULL, 'Frage zum Vertrag', false),
        ('owner', v_owner, NULL, 'Frage zum Eigentümer', false), ('owner', 93990, NULL, 'Frage zum Zweiten', false);
    v := immo_clarifications_list(jsonb_build_object('owner_id', v_owner));
    PERFORM pg_temp.eq('93b.1 Eigentümerfilter findet Haus, Einheit, Vertrag, Eigentümer', jsonb_array_length(v -> 'clarifications'), 4);
    PERFORM pg_temp.eq('93b.1 total = Zähler dieses Eigentümers', (v ->> 'total')::integer, 4);
    PERFORM pg_temp.eq('93b.1 sperrend gezählt', (v ->> 'blocking_total')::integer, 1);
    PERFORM pg_temp.eq('93b.1 Eigentümer der Frage ist abgeleitet', (SELECT (c ->> 'owner_id')::integer FROM jsonb_array_elements(v -> 'clarifications') c WHERE c ->> 'question' = 'Frage zur Einheit'), v_owner);
    PERFORM pg_temp.eq('93b.1 zweiter Eigentümer', (immo_clarifications_list(jsonb_build_object('owner_id', 93990)) ->> 'total')::integer, 1);
    PERFORM pg_temp.eq('93b.1 ohne Filter alle', (immo_clarifications_list('{}') ->> 'total')::integer, 5);
    PERFORM pg_temp.eq('93b.1 Boot-Zähler = Summe der Liste', (immo_gen_counters() ->> 'open_clarifications')::integer, 5);
    PERFORM pg_temp.eq('93b.1 Zähler je Eigentümer', (immo_gen_counters() -> 'open_clarifications_by_owner' ->> v_owner::text)::integer, 4);
    RAISE NOTICE 'OK 93b.1 Klärungspunkte: Eigentümer über die Sache, Liste und Zähler gleich';

    -- 93b.2 Fristen: Pflicht mit unbekanntem Termin, Frist heute, Frist in 20 Tagen, überfällige Frist, offene Frage = Arbeitsliste
    INSERT INTO deadlines_immo (entity_type, entity_id, owner_id, title, due_on, status_code, deadline_type_code) VALUES
        ('building', v_bld, v_owner, 'Frist alt', CURRENT_DATE - 5, 'open', 'follow_up'), ('building', v_bld, v_owner, 'Frist heute', CURRENT_DATE, 'open', 'follow_up'),
        ('building', v_bld, v_owner, 'Frist bald', CURRENT_DATE + 20, 'open', 'follow_up'), ('building', v_bld, v_owner, 'Frist spät', CURRENT_DATE + 200, 'open', 'follow_up');
    v := immo_reminders_all(CURRENT_DATE, jsonb_build_object('types', jsonb_build_array('deadlines_table', 'clarifications_open'), 'horizon_days', 60)) -> 'counts';
    PERFORM pg_temp.eq('93b.2 überfällig', (v ->> 'overdue')::integer, 1);
    PERFORM pg_temp.eq('93b.2 heute', (v ->> 'today')::integer, 1);
    PERFORM pg_temp.eq('93b.2 diese Woche (heute)', (v ->> 'this_week')::integer, 1);
    PERFORM pg_temp.eq('93b.2 nächste 30 Tage', (v ->> 'next_30_days')::integer, 2);
    PERFORM pg_temp.eq('93b.2 Arbeitsliste Klärungspunkte zählt nicht als Frist', (v -> 'work' ->> 'clarifications_open')::integer, 5);
    PERFORM pg_temp.eq('93b.2 alle Erinnerungen', (v ->> 'all')::integer, 8);
    RAISE NOTICE 'OK 93b.2 Fristen: eine Zählweise';

    -- 93b.3 Formatierung
    PERFORM pg_temp.eq('93b.3 Geld', immo_fmt_money(1255.2), '1.255,20 €');
    PERFORM pg_temp.eq('93b.3 Geld negativ', immo_fmt_money(-0.5), '-0,50 €');
    PERFORM pg_temp.eq('93b.3 Text', immo_fmt_text('Kaution 1255.20 EUR seit 2015-01-01, Rest 12,50 EUR, Preis 0,123456 EUR je kWh'), 'Kaution 1.255,20 € seit 01.01.2015, Rest 12,50 €, Preis 0,123456 EUR je kWh');
    PERFORM pg_temp.eq('93b.3 Text schon deutsch', immo_fmt_text('Betrag 1.255,20 € bleibt'), 'Betrag 1.255,20 € bleibt');
    PERFORM pg_temp.eq('93b.3 Datum', immo_fmt_date('2026-12-09'), '09.12.2026');
    RAISE NOTICE 'OK 93b.3 Beträge und Daten deutsch';

    -- 93b.4 importierte Alt-Abrechnung ohne Zustelldatum
    v := immo_settlement_import_legacy(jsonb_build_object('billing_group_id', v_grp, 'period_from', '2024-01-01', 'period_to', '2024-12-31', 'source', 'Tabelle des Vermieters',
            'tenants', jsonb_build_array(jsonb_build_object('contract_id', v_c1, 'unit_id', v_u1, 'total_costs', 900.00, 'prepay_total', 1200.00))));
    v_s := (v ->> 'settlement_id')::integer;
    IF v_s IS NULL THEN RAISE EXCEPTION 'Import: %', v; END IF;
    v := immo_settlement_deadline_overview(jsonb_build_object('owner_id', v_owner, 'as_of', '2026-12-09', 'year', 2024, 'building_id', v_bld)) -> 'rows' -> 0;
    PERFORM pg_temp.eq('93b.4 keine Restzeit ohne Zustelldatum', v -> 'days_left', 'null'::jsonb);
    PERFORM pg_temp.eq('93b.4 Zustand Zustelldatum fehlt', v ->> 'deadline_state', 'delivery_unknown');
    PERFORM pg_temp.eq('93b.4 Text', v ->> 'deadline_state_text', 'Zustelldatum fehlt');
    PERFORM pg_temp.eq('93b.4 Ampel nicht rot', v ->> 'ampel', 'yellow');
    v := immo_settlement_deadlines(jsonb_build_object('settlement_id', v_s, 'as_of', '2026-12-09')) -> 'rows' -> 0;
    PERFORM pg_temp.eq('93b.4 Zeile: days_left null', v -> 'days_left', 'null'::jsonb);
    PERFORM pg_temp.eq('93b.4 Zeile: deadline_state', v ->> 'deadline_state', 'delivery_unknown');
    -- mit Zustelldatum nach Fristablauf: late; vor Ablauf: done
    UPDATE settlement_tenants_immo SET delivered_on = '2026-02-01' WHERE settlement_id = v_s;
    v := immo_settlement_deadlines(jsonb_build_object('settlement_id', v_s, 'as_of', '2026-12-09')) -> 'rows' -> 0;
    PERFORM pg_temp.eq('93b.4 zugestellt nach Frist: late', v ->> 'deadline_state', 'late');
    v := immo_settlement_deadline_overview(jsonb_build_object('owner_id', v_owner, 'as_of', '2026-12-09', 'year', 2024, 'building_id', v_bld)) -> 'rows' -> 0;
    PERFORM pg_temp.eq('93b.4 Übersicht: late', v ->> 'deadline_state', 'late');
    UPDATE settlement_tenants_immo SET delivered_on = '2025-02-01' WHERE settlement_id = v_s;
    v := immo_settlement_deadlines(jsonb_build_object('settlement_id', v_s, 'as_of', '2026-12-09')) -> 'rows' -> 0;
    PERFORM pg_temp.eq('93b.4 rechtzeitig zugestellt: done', v ->> 'deadline_state', 'done');
    UPDATE settlement_tenants_immo SET delivered_on = NULL WHERE settlement_id = v_s;
    -- Summen zur Laufzeit abgeleitet
    v := immo_p1g_head(v_s);
    PERFORM pg_temp.eq('93b.4 Gesamtkosten abgeleitet', (v ->> 'total_costs')::numeric, 900.00);
    PERFORM pg_temp.eq('93b.4 Vermieteranteil abgeleitet', (v ->> 'total_landlord_share')::numeric, 0.00);
    PERFORM pg_temp.eq('93b.4 Kennzeichen abgeleitet', (v ->> 'totals_derived')::boolean, true);
    RAISE NOTICE 'OK 93b.4 importierte Abrechnung: Zustelldatum fehlt, keine Überfälligkeit, Summen abgeleitet';

    -- 93b.5 Bezeichnung der Abrechnung
    v_txt := immo_label_settlement(v_s);
    PERFORM pg_temp.eq('93b.5 Bezeichnung Abrechnung', v_txt, 'Abrechnung ' || (SELECT name FROM billing_groups_immo WHERE id = v_grp) || ' 2024');
    EXECUTE format('SELECT %s FROM settlements_immo t WHERE t.id = %s', immo_gen_label_expr('settlements_immo', 't', 1), v_s) INTO v_txt;
    PERFORM pg_temp.eq('93b.5 generische Bezeichnung', v_txt, immo_label_settlement(v_s));
    PERFORM pg_temp.eq('93b.5 Bezeichnung über Entitätstyp', immo_label_entity('settlement', v_s), immo_label_settlement(v_s));
    -- keine Bezeichnung der generischen Schicht enthält rohe Zeitstempel
    FOR v_n IN SELECT 1 LOOP NULL; END LOOP;
    SELECT string_agg(e.table_name, ',') INTO v_txt FROM entity_types_immo e WHERE to_regclass(e.table_name) IS NOT NULL AND COALESCE(e.pk_column, 'id') = 'id' AND e.table_name LIKE '%\_immo'
       AND immo_gen_label_expr(e.table_name, 't', 1) ~ '::text\)? *(,|\))' AND immo_gen_label_expr(e.table_name, 't', 1) ~ 'created_at::text';
    PERFORM pg_temp.eq('93b.5 keine Bezeichnung mit rohem created_at', v_txt, NULL::text);
    RAISE NOTICE 'OK 93b.5 Bezeichnung der Abrechnung';

    -- 93b.6 Befundtexte: Vertrag mit Nummer und Mieter, Betrag deutsch
    PERFORM pg_temp.eq('93b.6 Vertragsbezeichnung', immo_label_contract(v_c1), 'Vertrag T93B-MV-1 (Mieter Eins)');
    INSERT INTO contracts_immo (contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES ('lease_residential', v_owner, 'active', '2023-06-01', 'T93B-MV-2', 'in_advance_first', 1) RETURNING id INTO v_c2;
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (v_c2, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c2, v_u1, 'main', '2023-06-01');
    v := immo_rule_lease_overlap(v_c2::bigint, '{}');
    PERFORM pg_temp.eq('93b.6 Überschneidung gefunden', jsonb_array_length(v), 1);
    v_txt := v -> 0 ->> 'message';
    IF v_txt LIKE '%Vertrag ' || v_c1 || ' %' OR v_txt NOT LIKE '%Vertrag T93B-MV-1 (Mieter Eins)%' THEN RAISE EXCEPTION 'FAIL 93b.6 Text ohne Vertragsnummer: %', v_txt; END IF;
    INSERT INTO deposits_immo (contract_id, status_code, amount_agreed, legal_max_amount, valid_from) VALUES (v_c1, 'agreed', 1855.2, 1500, '2023-01-01');
    v := immo_rule_contract_deposit_max(v_c1::bigint, '{}');
    v_txt := v -> 0 ->> 'message';
    IF v_txt IS NULL OR v_txt NOT LIKE '%1.855,20 €%' OR v_txt NOT LIKE '%1.500,00 €%' OR v_txt LIKE '% EUR%' THEN RAISE EXCEPTION 'FAIL 93b.6 Betrag nicht deutsch: %', v_txt; END IF;
    -- zentral: Befund der Rechtsprüfung trägt das Auffangnetz (Regel gibt rohen Betrag zurück)
    PERFORM immo_compliance_run('contract', v_c1::bigint, 'manual', NULL);
    SELECT f.message INTO v_txt FROM compliance_findings_immo f WHERE f.entity_type = 'contract' AND f.entity_id = v_c1 AND f.rule_code = 'CONTRACT-DEPOSIT-MAX' LIMIT 1;
    IF v_txt IS NULL OR v_txt LIKE '% EUR%' THEN RAISE EXCEPTION 'FAIL 93b.6 gespeicherter Befund: %', v_txt; END IF;
    RAISE NOTICE 'OK 93b.6 Befundtexte deutsch und mit Bezeichnung';

    -- 93b.7 Einstellungen
    v := immo_setting_list();
    PERFORM pg_temp.eq('93b.7 Bezeichnung eines Auswahlwerts', (SELECT x ->> 'value_label' FROM jsonb_array_elements(v) x WHERE x ->> 'code' = 'vat_on_costs'),
                       (SELECT allowed_value_labels ->> COALESCE((SELECT x ->> 'value' FROM jsonb_array_elements(v) x WHERE x ->> 'code' = 'vat_on_costs'), 'gross') FROM setting_definitions_immo WHERE code = 'vat_on_costs'));
    PERFORM pg_temp.eq('93b.7 allowed_value_labels geliefert', (SELECT (x -> 'allowed_value_labels' ->> 'net') IS NOT NULL FROM jsonb_array_elements(v) x WHERE x ->> 'code' = 'vat_on_costs'), true);
    SELECT string_agg(d.code, ',') INTO v_txt FROM setting_definitions_immo d WHERE d.active AND jsonb_typeof(d.allowed_values) = 'array' AND jsonb_array_length(d.allowed_values) > 0
       AND (d.allowed_value_labels IS NULL OR EXISTS (SELECT 1 FROM jsonb_array_elements_text(d.allowed_values) a WHERE d.allowed_value_labels ->> a IS NULL));
    PERFORM pg_temp.eq('93b.7 jede Auswahl-Einstellung hat Bezeichnungen für alle Werte', v_txt, NULL::text);
    SELECT string_agg(t.code, ',') INTO v_txt FROM legal_param_types_immo t WHERE t.name ~ '[0-9]+[a-z]*\.[a-z_0-9.]+$' OR t.name LIKE ': %';
    PERFORM pg_temp.eq('93b.7 keine Rechtsparameter mit rohem Schlüssel im Namen', v_txt, NULL::text);
    PERFORM pg_temp.eq('93b.7 Name Kaution', (SELECT name FROM legal_param_types_immo WHERE code = 'immo.551.max_months'), 'Höchstbetrag der Kaution in Monatsmieten (§ 551 Abs. 1 BGB)');
    RAISE NOTICE 'OK 93b.7 Einstellungen mit Bezeichnungen';

    -- 93b.8 Pflicht mit unbekanntem Termin
    INSERT INTO assets_immo (asset_type_code, building_id, name, valid_from) VALUES ((SELECT code FROM asset_types_immo ORDER BY sort LIMIT 1), v_bld, 'Anlage 93b', '2015-01-01') RETURNING id INTO v_o;
    INSERT INTO obligations_immo (obligation_type_code, building_id, asset_id, status_code, interval_months, due_basis, valid_from)
        SELECT t.code, v_bld, v_o, 'active', 12, 'unknown', '2015-01-01' FROM obligation_types_immo t WHERE t.schedule_kind_code = 'from_last_done' AND t.valid_to IS NULL AND t.region_code IS NULL ORDER BY t.code LIMIT 1;
    v := immo_obligations_due(CURRENT_DATE, v_bld, 365);
    PERFORM pg_temp.eq('93b.8 Pflicht unbekannt, nicht überfällig', ((v -> 'counts' ->> 'unknown')::integer >= 1 AND (v -> 'counts' ->> 'overdue')::integer = 0), true);
    SELECT x ->> 'state' INTO v_txt FROM jsonb_array_elements(immo_reminders_collect(CURRENT_DATE, '{}') -> 'items') x WHERE x ->> 'source' = 'obligation_due' LIMIT 1;
    PERFORM pg_temp.eq('93b.8 Erinnerung: Zustand unknown', v_txt, 'unknown');
    v := immo_reminders_all() -> 'counts';
    PERFORM pg_temp.eq('93b.8 Zähler: Termin fehlt', (v ->> 'unknown')::integer >= 1, true);
    -- nach Erledigung rechnet die Pflicht normal
    PERFORM immo_obligation_record((SELECT max(id) FROM obligations_immo), CURRENT_DATE - 30, 'passed', '{}');
    v := immo_obligations_due(CURRENT_DATE, v_bld, 365);
    PERFORM pg_temp.eq('93b.8 nach Erledigung nicht mehr unbekannt', (v -> 'counts' ->> 'unknown')::integer, 0);
    RAISE NOTICE 'OK 93b.8 Pflichten mit unbekanntem Termin';
END $$;
ROLLBACK;
