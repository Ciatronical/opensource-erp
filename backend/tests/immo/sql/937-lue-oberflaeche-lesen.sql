-- 937-lue-oberflaeche-lesen.sql: Lücken-Paket. Eingangsrechnungen zur Auswahl, Gruppen-ID in der Fristenliste, Vergleich gesetzlich gegen Praxis ohne bleibende Szenarien,
-- Kostenpositionen in getSettlement, Lückentexte der Formprüfung, Schlüsselname und Einheit je Kostenart.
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
    v_f jsonb; v_vendor integer; v_ap integer; v_ap2 integer; v_n integer; v_row jsonb; v_cnt_before integer; v_ci integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v := immo_setup_building($j${"tag":"T937","effective_from":"2024-01-01",
 "owner":{"name":"Muster Verwaltung Lücken","code":"T937-OWN"},
 "plot":{"name":"Grundstück Musterstrasse 1","street":"Musterstrasse 1","city":"Musterstadt","parcels":[{"parcel_no":"3/1","area_m2":500}]},
 "building":{"code":"T937-H1","name":"Haus Musterstrasse 1","building_type_code":"apartment_building","street":"Musterstrasse 1","city":"Musterstadt","year_built":1990,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"billing_area":60,"persons":2,
    "lease":{"contract_no":"T937-MV-1","valid_from":"2024-01-01","rent_net":500,"tenants":[{"name":"Mieter A"}],"prepayments":[{"settlement_kind":"operating_costs","amount":100}]}},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":40,"billing_area":40,"persons":1,
    "lease":{"contract_no":"T937-MV-2","valid_from":"2024-01-01","rent_net":350,"tenants":[{"name":"Mieter B"}],"prepayments":[{"settlement_kind":"operating_costs","amount":80}]}}
  ],
  "cost_types":["property_tax","chimney_sweep"]
 }}$j$::jsonb);
    IF (v ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Setup: %', v; END IF;
    v_ids := v -> 'ids';
    v_grp := (SELECT (jsonb_each_text(v_ids -> 'billing_groups')).value::integer LIMIT 1);
    v_owner := (v_ids ->> 'owner_id')::integer;
    v_u1 := (v_ids #>> '{units,W1}')::integer; v_u2 := (v_ids #>> '{units,W2}')::integer;
    v_c1 := (v_ids #>> '{contracts,W1}')::integer; v_c2 := (v_ids #>> '{contracts,W2}')::integer;


    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code)
        VALUES ('property_tax', v_grp, 'Grundsteuer 2024', '2024-01-01', '2024-12-31', 1000.00, 'confirmed');

    -- 1. Eingangsrechnungen
    SELECT id INTO v_vendor FROM vendor WHERE name = 'T937 Lieferant Muster';
    IF v_vendor IS NULL THEN
        INSERT INTO vendor (name, taxzone_id, currency_id) VALUES ('T937 Lieferant Muster', (SELECT id FROM tax_zones ORDER BY id LIMIT 1), (SELECT id FROM currencies ORDER BY id LIMIT 1)) RETURNING id INTO v_vendor;
    END IF;
    INSERT INTO ap (invnumber, vendor_id, transdate, amount, netamount, taxzone_id, currency_id)
        VALUES ('T937-RE-1', v_vendor, '2024-05-01', 119.00, 100.00, (SELECT id FROM tax_zones ORDER BY id LIMIT 1), (SELECT id FROM currencies ORDER BY id LIMIT 1)) RETURNING id INTO v_ap;
    INSERT INTO ap (invnumber, vendor_id, transdate, amount, netamount, taxzone_id, currency_id)
        VALUES ('T937-RE-2', v_vendor, '2024-06-01', 59.50, 50.00, (SELECT id FROM tax_zones ORDER BY id LIMIT 1), (SELECT id FROM currencies ORDER BY id LIMIT 1)) RETURNING id INTO v_ap2;
    v := immo_incoming_invoices_list(jsonb_build_object('search', 'Lieferant Muster'));
    PERFORM pg_temp.eq('zwei Rechnungen', jsonb_array_length(v -> 'rows'), 2);
    v := immo_cost_item_from_ap(jsonb_build_object('ap_id', v_ap, 'cost_type_code', 'chimney_sweep', 'billing_group_id', v_grp, 'period_from', '2024-01-01', 'period_to', '2024-12-31'));
    v := immo_incoming_invoices_list(jsonb_build_object('search', 'T937-RE'));
    PERFORM pg_temp.eq('nur nicht zugeordnete', jsonb_array_length(v -> 'rows'), 1);
    PERFORM pg_temp.eq('Rechnung 2 offen', (v #>> '{rows,0,ap_id}')::integer, v_ap2);
    v := immo_incoming_invoices_list(jsonb_build_object('search', 'T937-RE', 'only_unassigned', false, 'limit', 1));
    PERFORM pg_temp.eq('Limit', jsonb_array_length(v -> 'rows'), 1);
    v := immo_incoming_invoices_list(jsonb_build_object('vendor_id', v_vendor, 'only_unassigned', false, 'date_from', '2024-05-15'));
    PERFORM pg_temp.eq('Datum und Zuordnungskennzeichen', (v #>> '{rows,0,already_assigned}'), 'false');
    v := immo_incoming_invoices_list(jsonb_build_object('search', 'T937-RE-1', 'only_unassigned', false));
    PERFORM pg_temp.eq('zugeordnet gekennzeichnet', (v #>> '{rows,0,already_assigned}'), 'true');
    RAISE NOTICE 'OK 937.1 Eingangsrechnungen zur Auswahl';

    -- 2. Gruppen-ID in der Fristenliste (auch ohne Abrechnung)
    v := immo_settlement_deadline_overview(jsonb_build_object('owner_id', v_owner, 'as_of', '2025-03-01', 'year', 2024));
    SELECT r INTO v_row FROM jsonb_array_elements(v -> 'rows') r LIMIT 1;
    PERFORM pg_temp.eq('Gruppe in Zeile ohne Abrechnung', (v_row ->> 'billing_group_id')::integer, v_grp);

    -- 3. Vergleich ohne bleibende Szenarien
    v := immo_settlement_create(jsonb_build_object('billing_group_id', v_grp, 'period_from', '2024-01-01', 'period_to', '2024-12-31'));
    v_s := COALESCE((v ->> 'settlement_id')::integer, (v #>> '{settlement,id}')::integer, (v ->> 'id')::integer);
    v := immo_settlement_calculate(v_s, '{"as_of":"2025-01-20"}');
    SELECT count(*) INTO v_cnt_before FROM settlements_immo;
    v := immo_settlement_compare_practice(jsonb_build_object('settlement_id', v_s));
    IF jsonb_array_length(v -> 'tenants') <> 2 THEN RAISE EXCEPTION 'Vergleich: %', left(v::text, 400); END IF;
    PERFORM pg_temp.eq('keine Szenarien zurückgeblieben', (SELECT count(*)::integer FROM settlements_immo), v_cnt_before);
    PERFORM pg_temp.eq('keine Szenario-Kennung', (SELECT count(*)::integer FROM settlements_immo WHERE scenario LIKE 'vergleich-%'), 0);
    IF jsonb_array_length(v #> '{tenants,0,lines}') = 0 THEN RAISE EXCEPTION 'Zeilen fehlen: %', left(v::text, 400); END IF;
    IF (v #>> '{totals,diff}') IS NULL THEN RAISE EXCEPTION 'Summen fehlen'; END IF;
    RAISE NOTICE 'OK 937.3 Vergleich gesetzlich gegen Praxis ohne bleibendes Szenario';

    -- 4. Kostenpositionen in getSettlement
    v := immo_settlement_get(jsonb_build_object('settlement_id', v_s));
    v_row := (v #> '{cost_items}') -> 0;
    IF v_row IS NULL THEN RAISE EXCEPTION 'cost_items fehlt: %', left(v::text, 300); END IF;
    PERFORM pg_temp.eq('Felder cost_items', (SELECT bool_and(jsonb_exists(v_row, k)) FROM unnest(ARRAY['id','cost_type_code','cost_type_name','label','amount','period_from','period_to','allocable_share','allocation_key','has_document','document_id','ap_id','is_prorated','days_in','days_total','amount_rest']) k), true);
    PERFORM pg_temp.eq('Kostenart benannt', v_row ->> 'cost_type_name' IS NOT NULL, true);

    -- 5. Lückentexte der Formprüfung
    SELECT id INTO v_t1 FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_c1;
    UPDATE settlement_tenants_immo SET recipient_name = NULL WHERE id = v_t1;
    v := immo_settlement_form_check(v_t1);
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'missing') m WHERE m ->> 'code' = 'FORM-RECIPIENT' AND m ->> 'missing_text' = 'Der Empfänger der Abrechnung ist nicht benannt') THEN
        RAISE EXCEPTION 'missing_text fehlt: %', left((v -> 'missing')::text, 400); END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'missing') m WHERE m ->> 'missing_text' IS NULL) THEN RAISE EXCEPTION 'Lücke ohne missing_text'; END IF;

    -- 6. Schlüssel mit Name und Einheit
    v := immo_settlement_get(jsonb_build_object('settlement_id', v_s));
    v_row := (SELECT c FROM jsonb_array_elements(v -> 'cost_totals') c WHERE c ->> 'cost_type_code' = 'property_tax');
    IF v_row ->> 'key_label' IS NULL THEN RAISE EXCEPTION 'key_label fehlt: %', v_row; END IF;
    IF NOT jsonb_exists(v_row, 'key_unit') THEN RAISE EXCEPTION 'key_unit fehlt'; END IF;
    v := immo_settlement_sheet(v_s, v_t1);
    IF v::text NOT LIKE '%key_label_full%' THEN RAISE EXCEPTION 'Mieterblatt ohne key_label_full'; END IF;
    RAISE NOTICE 'OK 937.4-6 Kostenpositionen, Lückentexte, Schlüssel mit Einheit (Schlüssel %)', v_row ->> 'key_label_full';
END $$;
ROLLBACK;
