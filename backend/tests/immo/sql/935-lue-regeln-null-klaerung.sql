-- 935-lue-regeln-null-klaerung.sql: Lücken-Paket. Fehlende Werte sind kein Rechtsverstoß (NULL-Vergleiche in Regeln), Laufzeitart beim Speichern, Geltungsbereich sperrender Klärungspunkte.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.eq(p_name text, p_is anyelement, p_should anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS DISTINCT FROM p_should THEN RAISE EXCEPTION 'FAIL % : ist % soll %', p_name, p_is, p_should; END IF;
END $f$;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_code text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN EXECUTE p_sql; EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%' || p_code || '%' THEN RAISE EXCEPTION 'FAIL erwartet % , bekommen %', p_code, SQLERRM; END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'FAIL erwartet Fehler % , aber kein Fehler', p_code;
END $f$;
DO $$
DECLARE
    v jsonb; v_ids jsonb; v_owner integer; v_grp integer; v_u1 integer; v_u2 integer; v_c1 integer; v_c2 integer; v_s integer; v_t1 integer; v_t2 integer;
    v_f jsonb; v_c3 integer; v_c4 integer; v_cl bigint; v_n integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v := immo_setup_building($j${"tag":"T935","effective_from":"2024-01-01",
 "owner":{"name":"Muster Verwaltung Lücken","code":"T935-OWN"},
 "plot":{"name":"Grundstück Musterstrasse 1","street":"Musterstrasse 1","city":"Musterstadt","parcels":[{"parcel_no":"3/1","area_m2":500}]},
 "building":{"code":"T935-H1","name":"Haus Musterstrasse 1","building_type_code":"apartment_building","street":"Musterstrasse 1","city":"Musterstadt","year_built":1990,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"billing_area":60,"persons":2,
    "lease":{"contract_no":"T935-MV-1","valid_from":"2024-01-01","rent_net":500,"tenants":[{"name":"Mieter A"}],"prepayments":[{"settlement_kind":"operating_costs","amount":100}]}},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":40,"billing_area":40,"persons":1,
    "lease":{"contract_no":"T935-MV-2","valid_from":"2024-01-01","rent_net":350,"tenants":[{"name":"Mieter B"}],"prepayments":[{"settlement_kind":"operating_costs","amount":80}]}}
  ],
  "cost_types":["property_tax","chimney_sweep"]
 }}$j$::jsonb);
    IF (v ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Setup: %', v; END IF;
    v_ids := v -> 'ids';
    v_grp := (SELECT (jsonb_each_text(v_ids -> 'billing_groups')).value::integer LIMIT 1);
    v_owner := (v_ids ->> 'owner_id')::integer;
    v_u1 := (v_ids #>> '{units,W1}')::integer; v_u2 := (v_ids #>> '{units,W2}')::integer;
    v_c1 := (v_ids #>> '{contracts,W1}')::integer; v_c2 := (v_ids #>> '{contracts,W2}')::integer;


    -- 9. Laufzeitart beim Speichern
    v := immo_lease_save(jsonb_build_object('contract', jsonb_build_object('contract_type_code', 'lease_residential', 'owner_id', v_owner, 'valid_from', '2024-02-01')));
    v_c3 := (v ->> 'contract_id')::integer;
    PERFORM pg_temp.eq('ohne Ende: unbefristet', (SELECT term_type_code FROM contracts_immo WHERE id = v_c3), 'open_ended');
    v := immo_lease_save(jsonb_build_object('contract', jsonb_build_object('contract_type_code', 'lease_residential', 'owner_id', v_owner, 'valid_from', '2024-02-01', 'valid_to', '2025-01-31')));
    v_c4 := (v ->> 'contract_id')::integer;
    IF (SELECT term_type_code FROM contracts_immo WHERE id = v_c4) IS NOT NULL THEN RAISE EXCEPTION 'Laufzeitart darf nicht automatisch gesetzt werden'; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'hints') h WHERE h ->> 'code' = 'TERM-TYPE-MISSING' AND h ->> 'severity' = 'info') THEN RAISE EXCEPTION 'Hinweis fehlt: %', v; END IF;
    IF EXISTS (SELECT 1 FROM clarifications_immo WHERE entity_type = 'contract' AND entity_id = v_c4) THEN RAISE EXCEPTION 'kein Klärungspunkt erwartet'; END IF;
    RAISE NOTICE 'OK 935.9 Laufzeitart: unbefristet ohne Ende, nur Hinweis bei Ende ohne Art';

    -- 8. fehlender Wert ist kein Verstoß: Regeln mit leerer Laufzeitart oder leerer Art liefern nichts
    PERFORM pg_temp.eq('550 ohne Laufzeitart', immo_rule_contract_550_form(v_c4::bigint, '{}'::jsonb), '[]'::jsonb);
    RAISE NOTICE 'OK 935.8 NULL-Vergleiche in Regeln';

    -- 10. Geltungsbereich sperrender Klärungspunkte
    v_cl := immo_clarification_create(jsonb_build_object('topic_code', 'other', 'entity_type', 'unit', 'entity_id', v_u1, 'question', 'Welche Fläche gilt für Wohnung 1?', 'blocks_finalize', true));
    PERFORM pg_temp.eq('Vertrag der Einheit nicht gesperrt', jsonb_array_length(immo_clarification_blockers('contract', v_c1)), 0);
    PERFORM pg_temp.eq('Haus nicht gesperrt', jsonb_array_length(immo_clarification_blockers('building', (SELECT building_id FROM units_immo WHERE id = v_u1)::bigint)), 0);
    PERFORM pg_temp.eq('Einheit selbst gesperrt', jsonb_array_length(immo_clarification_blockers('unit', v_u1)), 1);
    v := immo_settlement_create(jsonb_build_object('billing_group_id', v_grp, 'period_from', '2024-01-01', 'period_to', '2024-12-31'));
    v_s := COALESCE((v ->> 'settlement_id')::integer, (v #>> '{settlement,id}')::integer, (v ->> 'id')::integer);
    v := immo_settlement_calculate(v_s, '{"as_of":"2025-01-20"}');
    PERFORM pg_temp.eq('Abrechnung mit dieser Einheit gesperrt', jsonb_array_length(immo_clarification_blockers('settlement', v_s)), 1);
    -- Klärung zur zweiten Einheit sperrt den Vertrag der ersten nicht und erzeugt keinen Befund an ihm
    v_cl := immo_clarification_create(jsonb_build_object('topic_code', 'other', 'entity_type', 'unit', 'entity_id', v_u2, 'question', 'Wohnung 2 offen', 'blocks_finalize', true));
    PERFORM pg_temp.eq('Vertrag 1 nicht durch Wohnung 2 gesperrt', jsonb_array_length(immo_clarification_blockers('contract', v_c1)), 0);
    PERFORM pg_temp.eq('Befund nur an der Einheit', jsonb_array_length(immo_rule_clarification_blocks_entity(v_c1::bigint, '{"entity_type":"contract"}'::jsonb)), 0);
    -- Klärung am Vertrag sperrt Abrechnung mit diesem Vertrag
    v_cl := immo_clarification_create(jsonb_build_object('topic_code', 'other', 'entity_type', 'contract', 'entity_id', v_c2, 'question', 'Vertrag 2 offen', 'blocks_finalize', true));
    PERFORM pg_temp.eq('Abrechnung durch Vertrag gesperrt', jsonb_array_length(immo_clarification_blockers('settlement', v_s)), 3);
    PERFORM pg_temp.eq('Vertrag 1 bleibt frei von Vertrag 2', jsonb_array_length(immo_clarification_blockers('contract', v_c1)), 0);
    RAISE NOTICE 'OK 935.10 Klärungspunkte sperren nur das Eigene und Abhängige';
END $$;
ROLLBACK;
