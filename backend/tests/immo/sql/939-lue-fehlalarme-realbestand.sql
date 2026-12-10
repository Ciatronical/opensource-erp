-- 939-lue-fehlalarme-realbestand.sql: Fehlalarme, die beim Laden eines echten Bestands auffielen (neutrale Fantasiedaten).
--  939.1 Fristenübersicht: Szenarien (Vergleichs- und Probeläufe) zählen nicht als Abrechnung des Jahres; eine importierte Abrechnung zeigt nur Fragen an der Abrechnung selbst
--  939.2 Kennzahl fehlt: eine reine Schuppenpacht (Einheitenart ohne Personen und Abrechnungsfläche) löst keine Warnung aus
--  939.3 CO2-Kürzungsrecht über 0,00 EUR ist kein Befund (Mieter ohne Heizkostenanteil), das Recht der übrigen Mieter bleibt
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.eq(p_name text, p_is anyelement, p_should anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS DISTINCT FROM p_should THEN RAISE EXCEPTION 'FAIL % : ist % soll %', p_name, p_is, p_should; END IF;
END $f$;
DO $$
DECLARE
    v jsonb; v_ids jsonb; v_owner integer; v_grp integer; v_bld integer; v_u1 integer; v_c1 integer; v_s integer; v_sc integer; v_rows jsonb; v_n integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v := immo_setup_building($j${"tag":"T939","effective_from":"2023-01-01",
 "owner":{"name":"Muster Verwaltung Fehlalarm","code":"T939-OWN"},
 "plot":{"name":"Grundstück Beispielweg 9","street":"Beispielweg 9","city":"Musterstadt","parcels":[{"parcel_no":"9/1","area_m2":400}]},
 "building":{"code":"T939-H1","name":"Haus Beispielweg 9","building_type_code":"apartment_building","street":"Beispielweg 9","city":"Musterstadt","year_built":1995,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"billing_area":60,"persons":2,
    "lease":{"contract_no":"T939-MV-1","valid_from":"2023-01-01","rent_net":500,"tenants":[{"name":"Mieter Eins"}],"prepayments":[{"settlement_kind":"operating_costs","amount":100}]}}
  ],
  "cost_types":["property_tax"]
 }}$j$::jsonb);
    IF (v ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Setup: %', v; END IF;
    v_ids := v -> 'ids';
    v_grp := (SELECT (jsonb_each_text(v_ids -> 'billing_groups')).value::integer LIMIT 1);
    v_owner := (v_ids ->> 'owner_id')::integer;
    v_u1 := (v_ids #>> '{units,W1}')::integer; v_c1 := (v_ids #>> '{contracts,W1}')::integer;
    v_bld := (v_ids #>> '{building_ids,0}')::integer;

    -- importierte Abrechnung 2024 ohne Zustelldatum (Klärungspunkt "Wann zugestellt?") und ein Vergleichslauf (Szenario) für denselben Zeitraum, später angelegt
    v := immo_settlement_import_legacy(jsonb_build_object('billing_group_id', v_grp, 'period_from', '2024-01-01', 'period_to', '2024-12-31', 'source', 'Tabelle des Vermieters',
            'tenants', jsonb_build_array(jsonb_build_object('contract_id', v_c1, 'unit_id', v_u1, 'total_costs', 900.00, 'prepay_total', 1200.00))));
    v_s := (v ->> 'settlement_id')::integer;
    IF v_s IS NULL THEN RAISE EXCEPTION 'Import: %', v; END IF;
    INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, owner_id, period_from, period_to, scenario, calc_profile_code)
        VALUES (v_grp, 'operating_costs', v_owner, '2024-01-01', '2024-12-31', 'vergleich', 'legal') RETURNING id INTO v_sc;
    v := immo_settlement_deadline_overview(jsonb_build_object('owner_id', v_owner, 'as_of', '2026-12-09', 'year', 2024, 'building_id', v_bld));
    v_rows := v -> 'rows';
    PERFORM pg_temp.eq('939.1 eine Zeile je Haus und Jahr', jsonb_array_length(v_rows), 1);
    PERFORM pg_temp.eq('939.1 die gültige Abrechnung, nicht das Szenario', (v_rows -> 0 ->> 'settlement_id')::integer, v_s);
    PERFORM pg_temp.eq('939.1 nur die Frage an der Abrechnung (Zustelldatum)', (v_rows -> 0 ->> 'todo_count')::integer, 1);
    PERFORM pg_temp.eq('939.1 nicht überfällig', v_rows -> 0 ->> 'ampel', 'yellow');
    -- ohne Jahresangabe erscheint das erledigte Jahr 2024 nicht als offen
    v := immo_settlement_deadline_overview(jsonb_build_object('owner_id', v_owner, 'as_of', '2026-12-09', 'building_id', v_bld));
    SELECT count(*)::integer INTO v_n FROM jsonb_array_elements(v -> 'rows') r WHERE r ->> 'period_to' = '2024-12-31';
    PERFORM pg_temp.eq('939.1 Vorjahr 2024 nicht in der Standardansicht', v_n, 0);
    RAISE NOTICE 'OK 939.1 Fristenübersicht: Szenario zählt nicht, importierte Abrechnung nur mit eigenen Fragen';
END $$;

DO $$
DECLARE
    v_s integer; v_r jsonb;
BEGIN
    INSERT INTO parties_immo (id, party_type_code) VALUES (9390, 'company'), (9391, 'natural_person'), (9392, 'natural_person'), (9393, 'natural_person');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (9390, 'legal', 'Muster Verwaltung 9390', '2000-01-01'), (9391, 'legal', 'Mieter A', '2000-01-01'), (9392, 'legal', 'Mieter B', '2000-01-01'), (9393, 'legal', 'Pächter C', '2000-01-01');
    INSERT INTO owners_immo (id, party_id, short_name, valid_from) VALUES (9390, 9390, 'Muster 9390', '2000-01-01');
    INSERT INTO buildings_immo (id, name, building_type_code, valid_from) VALUES (93900, 'Haus 9390', 'apartment_building', '2000-01-01');
    INSERT INTO billing_groups_immo (id, code, name, billing_group_type_code, owner_id, valid_from) VALUES (93903, 'T939-9390', 'Kreis 9390', 'building', 9390, '2000-01-01');
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (93903, 93900, '2000-01-01');
    INSERT INTO units_immo (id, building_id, name, unit_type_code, valid_from) VALUES (939001, 93900, 'Wohnung 1', 'apartment', '2000-01-01'), (939002, 93900, 'Wohnung 2', 'apartment', '2000-01-01'),
                                                                                  (939003, 93900, 'Schuppen', 'shed', '2000-01-01');
    INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, valid_from) VALUES ('living_area', 939001, 50, '2000-01-01'), ('living_area', 939002, 70, '2000-01-01'),
                                                                                       ('billing_area', 939001, 50, '2000-01-01'), ('billing_area', 939002, 70, '2000-01-01'),
                                                                                       ('persons', 939001, 1, '2000-01-01'), ('persons', 939002, 2, '2000-01-01');
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no, due_rule_code, due_day) VALUES
        (939031, 'lease_residential', 9390, 'active', '2020-01-01', 'T939-A', 'in_advance_first', 1), (939032, 'lease_residential', 9390, 'active', '2020-01-01', 'T939-B', 'in_advance_first', 1),
        (939033, 'lease_residential', 9390, 'active', '2020-01-01', 'T939-C', 'in_advance_first', 1);
    INSERT INTO leases_immo (contract_id, usage_class_code) VALUES (939031, 'residential'), (939032, 'residential'), (939033, 'residential');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (939031, 939001, 'main', '2020-01-01'), (939032, 939002, 'main', '2020-01-01'), (939033, 939003, 'main', '2020-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (939031, 9391, 'tenant', true, '2020-01-01'), (939032, 9392, 'tenant', true, '2020-01-01'), (939033, 9393, 'tenant', true, '2020-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, position_no, amount, interval_code, valid_from) VALUES (939033, 'shed_rent', 1, 30, 'monthly', '2020-01-01');
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, co2_kg, status_code) VALUES
        ('co2_levy', 93903, 'CO2-Kosten 2024', '2024-01-01', '2024-12-31', 1000.00, 5000, 'confirmed'),
        ('property_tax', 93903, 'Grundsteuer 2024', '2024-01-01', '2024-12-31', 600.00, NULL, 'confirmed'),
        ('waste', 93903, 'Müll 2024', '2024-01-01', '2024-12-31', 300.00, NULL, 'confirmed');
    INSERT INTO settlements_immo (id, billing_group_id, settlement_kind_code, owner_id, period_from, period_to) VALUES (93904, 93903, 'operating_costs', 9390, '2024-01-01', '2024-12-31') RETURNING id INTO v_s;
    -- frühere Praxis ohne CO2-Aufteilung: Kürzungsrecht 3 Prozent; die Schuppenpacht trägt keinen Heizkostenanteil (0,00 EUR)
    UPDATE settlements_immo SET calc_profile_code = 'replica' WHERE id = v_s;
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    IF (v_r ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Berechnung: %', left(v_r::text, 400); END IF;
    PERFORM pg_temp.eq('939.2 keine Kennzahl-Warnung für den Schuppen', (SELECT count(*)::integer FROM settlement_calc_findings_immo f
                          WHERE f.settlement_id = v_s AND f.rule_code = 'metric_missing' AND f.unit_id = 939003), 0);
    PERFORM pg_temp.eq('939.3 Kürzungsrecht der Wohnungen bleibt', (SELECT count(*)::integer FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-CUT-RIGHT' AND amount > 0), 2);
    PERFORM pg_temp.eq('939.3 kein Kürzungsbefund über 0,00 EUR', (SELECT count(*)::integer FROM settlement_calc_findings_immo WHERE settlement_id = v_s AND rule_code = 'CO2-CUT-RIGHT' AND COALESCE(amount, 0) = 0), 0);
    -- fehlt die Kennzahl bei einer Wohnung, bleibt die Warnung (echte Datenlücke)
    DELETE FROM unit_metrics_immo WHERE unit_id = 939002 AND metric_type_code IN ('billing_area', 'living_area');
    v_r := immo_settlement_calculate(v_s, '{"as_of":"2025-03-01"}');
    PERFORM pg_temp.eq('939.2 fehlende Abrechnungsfläche einer Wohnung wird weiter gemeldet', (SELECT count(*)::integer > 0 FROM settlement_calc_findings_immo f
                          WHERE f.settlement_id = v_s AND f.rule_code = 'metric_missing' AND f.unit_id = 939002), true);
    RAISE NOTICE 'OK 939.2/939.3 keine Kennzahl-Warnung für Schuppen, kein Kürzungsbefund über 0,00 EUR';
END $$;
ROLLBACK;
