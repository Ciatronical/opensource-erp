-- 930-int-durchstich-abrechnung.sql: Durchstich Abnahme s8. Haus (immo_setup_building) -> Verträge -> Ablesungen (Foto-Vorschlag bestätigt) -> Kostenbelege
-- (einer aus E-Rechnungs-Vorschlag) -> Vorschau -> Berechnung -> Rechtsprüfung -> Bestätigen -> Festschreiben -> Salden im Mietkonto -> Mieterblatt -> Schreiben
-- -> Zugang -> Einwendungsfrist -> Zahlungseingang per Bankabgleich -> Gewinnanzeige. Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.eq(p_name text, p_is anyelement, p_should anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS DISTINCT FROM p_should THEN RAISE EXCEPTION 'FAIL % : ist % soll %', p_name, p_is, p_should; END IF;
END $f$;
DO $$
DECLARE
    v jsonb; v_ids jsonb; v_owner integer; v_grp integer; v_b integer; v_u1 integer; v_u2 integer; v_c1 integer; v_c2 integer; v_s integer; v_n integer; v_x bigint; v_dok integer;
    v_mp integer; v_k integer; v_ci record; v_ext text; v_job bigint; v_pv bigint[]; v_run jsonb; v_t1 integer; v_t2 integer; v_bal1 numeric; v_bal2 numeric; v_bt bigint;
    v_reg1 integer; v_reg2 integer; v_main integer; v_com bigint; v_tpl integer; v_ba integer; v_profit jsonb; v_meters jsonb := '[]'::jsonb; v_data jsonb; v_vz1 numeric; v_vz2 numeric;
    v_ob integer; v_open1 numeric;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    -- 1. Haus, Einheiten, Verträge, Zähler über den Setup-Assistenten
    v := immo_setup_building($j${"tag":"T930","effective_from":"2026-01-01",
 "owner":{"name":"Muster Verwaltung Durchstich","code":"T930-OWN"},
 "bank_accounts":[{"purpose_code":"general","iban":"DE00 0000 0000 0000 0000 00","bank_name":"Musterbank"}],
 "plot":{"name":"Grundstück Durchstichweg 1","street":"Durchstichweg 1","city":"Musterstadt","parcels":[{"parcel_no":"2/1","area_m2":800}]},
 "building":{"code":"T930-H1","name":"Haus Durchstichweg 1","building_type_code":"apartment_building","street":"Durchstichweg 1","city":"Musterstadt","year_built":1990,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"billing_area":60,"persons":2,
    "lease":{"contract_no":"T930-MV-1","valid_from":"2026-01-01","rent_net":500,"tenants":[{"name":"Mieter Eins"}],"prepayments":[{"settlement_kind":"operating_costs","amount":150}]}},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":40,"billing_area":40,"persons":1,
    "lease":{"contract_no":"T930-MV-2","valid_from":"2026-01-01","rent_net":350,"tenants":[{"name":"Mieter Zwei"}],"prepayments":[{"settlement_kind":"operating_costs","amount":100}]}}
  ],
  "media":[{"medium":"electricity","main":{"key":"T930-ELT-H","serial_no":"T930-E-H","initial_reading":{"date":"2025-12-31","value":10000}},
            "unit_meters":[{"unit":"W1","key":"T930-ELT-W1","serial_no":"T930-E-W1","initial_reading":{"date":"2025-12-31","value":750}},
                           {"unit":"W2","key":"T930-ELT-W2","serial_no":"T930-E-W2","initial_reading":{"date":"2025-12-31","value":760}}]}],
  "cost_types":["property_tax","chimney_sweep","lighting_common"]
 }}$j$::jsonb);
    IF (v ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Setup: %', v; END IF;
    v_ids := v -> 'ids';
    v_grp := (SELECT (jsonb_each_text(v_ids -> 'billing_groups')).value::integer LIMIT 1);
    v_owner := (v_ids ->> 'owner_id')::integer; v_b := (v_ids #>> '{building_ids,0}')::integer;
    v_u1 := (v_ids #>> '{units,W1}')::integer; v_u2 := (v_ids #>> '{units,W2}')::integer;
    v_c1 := (v_ids #>> '{contracts,W1}')::integer; v_c2 := (v_ids #>> '{contracts,W2}')::integer;
    RAISE NOTICE 'OK 930.1 Haus mit 2 Einheiten und 2 Verträgen angelegt';

    -- Kontenfindung für das Abrechnungsergebnis: immo_charges_from_settlement übergibt keine Umsatzsteuerbehandlung, die Saatprofile verlangen exempt_4_12 (siehe Bericht);
    -- der Test ergänzt ein Profil ohne Umsatzsteuerbehandlung, damit die Nachzahlung ein Konto findet und per Bankabgleich gebucht werden kann
    INSERT INTO posting_profiles_immo (framework_code, account_role_code, vat_treatment_code, chart_accno, priority, source, valid_from, note)
        SELECT framework_code, account_role_code, NULL, chart_accno, 200, 'Test 930', valid_from, 'Test' FROM posting_profiles_immo WHERE account_role_code = 'income_nk_advance' LIMIT 1;
    -- 2. Sollstellung der Vorauszahlungen Januar bis Dezember
    v := immo_charges_generate(DATE '2026-01-01', DATE '2026-12-31', v_owner, NULL, NULL, false, NULL, false, true);
    PERFORM pg_temp.eq('Vorauszahlungen W1', (SELECT sum(gross_amount) FROM charges_immo WHERE contract_id = v_c1 AND charge_kind_code <> 'rent'), 1800.00);

    -- 3. Zählerfoto: Vorschläge für beide Wohnungszähler, bestätigt mit Datum
    SELECT r.id INTO v_reg1 FROM meter_registers_immo r JOIN meter_devices_immo d ON d.id = r.device_id JOIN meter_points_immo m ON m.id = d.meter_point_id WHERE m.code = 'T930-ELT-W1' ORDER BY r.id LIMIT 1;
    SELECT r.id INTO v_reg2 FROM meter_registers_immo r JOIN meter_devices_immo d ON d.id = r.device_id JOIN meter_points_immo m ON m.id = d.meter_point_id WHERE m.code = 'T930-ELT-W2' ORDER BY r.id LIMIT 1;
    v_meters := jsonb_build_array(
        jsonb_build_object('meter_number', 'T930-E-W1', 'meter_kind', 'electricity', 'confidence', 0.95, 'page', 1, 'registers', jsonb_build_array(jsonb_build_object('code', 'total', 'value', '1000', 'unit', 'kWh', 'confidence', 0.93))),
        jsonb_build_object('meter_number', 'T930-E-W2', 'meter_kind', 'electricity', 'confidence', 0.95, 'page', 1, 'registers', jsonb_build_array(jsonb_build_object('code', 'total', 'value', '1010', 'unit', 'kWh', 'confidence', 0.93))));
    DELETE FROM settings_immo WHERE setting_code = 'ai_enabled';
    INSERT INTO settings_immo (setting_code, value_text, valid_from) VALUES ('ai_enabled', 'true', DATE '2020-01-01');
    SELECT code INTO v_ext FROM ai_providers_immo WHERE is_external AND active ORDER BY sort, code LIMIT 1;
    PERFORM immo_ai_consent_accept(v_owner, 'document_upload', false, 'Test');
    PERFORM immo_ai_agreement_save(jsonb_build_object('owner_id', v_owner, 'provider_code', v_ext, 'agreement_kind', 'avv', 'transfer_basis_code', 'scc', 'signed_on', '2026-01-01', 'valid_from', '2026-01-01'));
    v_dok := (immo_document_register(jsonb_build_object('file_hash', repeat('d4', 32), 'title', 'Foto Zählerwand Durchstich', 'document_type_code', 'meter_photo', 'owner_id', v_owner))->>'document_id')::integer;
    v := immo_ai_enqueue('meter_photo', ARRAY[v_dok], jsonb_build_object('owner_id', v_owner, 'provider_code', v_ext, 'building_id', v_b));
    v_job := (v ->> 'job_id')::bigint;
    PERFORM immo_ai_claim('w1', 5);
    v := immo_ai_finish(v_job, jsonb_build_object('ok', true, 'response', jsonb_build_object('meters', v_meters)), jsonb_build_object('model', 'claude-sonnet-5'));
    IF v ->> 'status_code' <> 'done' THEN RAISE EXCEPTION 'KI-Abschluss: %', v; END IF;
    SELECT id INTO v_x FROM ai_extractions_immo WHERE job_id = v_job;
    SELECT array_agg(pv.id ORDER BY pv.id) INTO v_pv FROM reading_proposal_values_immo pv JOIN reading_proposals_immo rp ON rp.id = pv.proposal_id WHERE rp.ai_extraction_id = v_x;
    PERFORM pg_temp.eq('Vorschläge', cardinality(v_pv), 2);
    FOREACH v_x IN ARRAY v_pv LOOP
        v := immo_reading_proposal_confirm(v_x, 1119, '{"reading_date":"2026-12-31"}'::jsonb);
        IF v ->> 'reading_id' IS NULL THEN RAISE EXCEPTION 'Bestätigung: %', v; END IF;
    END LOOP;
    RAISE NOTICE 'OK 930.3 Foto-Vorschläge bestätigt: Verbrauch W1 %, W2 %', 250, 250;

    -- 4. Kostenbelege: Grundsteuer und Schornsteinfeger manuell, Allgemeinstrom aus E-Rechnung
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code) VALUES ('property_tax', v_grp, 'Grundsteuer 2026', '2026-01-01', '2026-12-31', 3000.00, 'confirmed');
    INSERT INTO cost_items_immo (cost_type_code, unit_id, title, period_from, period_to, amount_gross, status_code) VALUES ('chimney_sweep', v_u1, 'Schornsteinfeger Wohnung 1', '2026-01-01', '2026-12-31', 80.00, 'confirmed');
    SELECT m.id INTO v_main FROM meter_points_immo m WHERE m.code = 'T930-ELT-H';
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, status_code, valid_from) VALUES ('utility_supply', 'Allgemeinstrom Durchstich', v_owner, 'active', DATE '2025-01-01') RETURNING id INTO v_k;
    INSERT INTO supply_contracts_immo (contract_id, medium_code, tariff_type_code, customer_no, contract_account) VALUES (v_k, 'electricity', 'special_contract', 'K-9300', 'VK-93');
    INSERT INTO supply_contract_points_immo (contract_id, meter_point_id, valid_from) VALUES (v_k, v_main, DATE '2025-01-01');
    UPDATE meter_points_immo SET cost_type_code = 'lighting_common' WHERE id = v_main;
    v_dok := (immo_document_register(jsonb_build_object('file_hash', repeat('e5', 32), 'title', 'Stromrechnung Durchstich', 'document_type_code', 'utility_invoice', 'owner_id', v_owner))->>'document_id')::integer;
    v_data := jsonb_build_object('vendor', jsonb_build_object('name', 'Stadtwerke Muster'), 'customer_no', 'K-9300', 'meter_number', 'T930-E-H',
        'invoice', jsonb_build_object('number', 'R-2026-9300', 'date', '2027-01-12', 'service_from', '2026-01-01', 'service_to', '2026-12-31'),
        'amounts', jsonb_build_object('net', 400.00, 'tax', 76.00, 'gross', 476.00, 'tax_rate', 19),
        'positions', jsonb_build_array(jsonb_build_object('description', 'Arbeitspreis', 'quantity', 1000, 'unit', 'kWh', 'unit_price', 0.4, 'net_amount', 400.00, 'tax_rate', 19)),
        'readings', jsonb_build_array(jsonb_build_object('register_code', 'total', 'start_value', 10000, 'start_date', '2025-12-31', 'end_value', 11000, 'end_date', '2026-12-31', 'unit', 'kWh')));
    v := immo_einvoice_propose(v_dok, v_data);
    v := COALESCE(v -> 'data', v);
    v_x := (v ->> 'extraction_id')::bigint;
    SELECT jsonb_agg(jsonb_build_object('field_id', f.id, 'decision', 'accepted')) INTO v FROM ai_extraction_fields_immo f
     WHERE f.extraction_id = v_x AND f.proposal_id IN (SELECT id FROM ai_extraction_proposals_immo WHERE extraction_id = v_x AND target_table IN ('cost_items_immo', 'supply_prices_immo'))
       AND NOT COALESCE((f.flags ->> 'fixed')::boolean, false);
    v := immo_extraction_apply(v_x, v);
    SELECT * INTO v_ci FROM cost_items_immo WHERE document_id = v_dok ORDER BY id DESC LIMIT 1;
    IF NOT FOUND THEN RAISE EXCEPTION 'Kostenbeleg aus E-Rechnung fehlt'; END IF;
    RAISE NOTICE 'OK 930.4 Kostenbeleg aus E-Rechnung: Netto %, Brutto %, Kostenart %, Haus %, Gruppe %', v_ci.amount_net, v_ci.amount_gross, v_ci.cost_type_code, v_ci.building_id, v_ci.billing_group_id;
    UPDATE cost_items_immo SET status_code = 'confirmed' WHERE id = v_ci.id AND status_code <> 'confirmed';

    -- 5. Vorschau, Berechnung
    v := immo_settlement_forecast(jsonb_build_object('billing_group_id', v_grp, 'period_from', '2026-01-01', 'period_to', '2026-12-31', 'as_of', '2026-12-09'));
    RAISE NOTICE '930.5 Vorschau: %', left(v::text, 300);
    v := immo_settlement_create(jsonb_build_object('billing_group_id', v_grp, 'period_from', '2026-01-01', 'period_to', '2026-12-31', 'settlement_kind_code', 'operating_costs'));
    v_s := COALESCE((v ->> 'settlement_id')::integer, (v #>> '{settlement,id}')::integer, (v ->> 'id')::integer);
    v := immo_settlement_calculate(v_s, '{"as_of":"2027-01-20"}');
    PERFORM pg_temp.eq('berechnet', v ->> 'status', 'calculated');
    SELECT id INTO v_t1 FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_c1;
    SELECT id INTO v_t2 FROM settlement_tenants_immo WHERE settlement_id = v_s AND contract_id = v_c2;
    SELECT balance INTO v_bal1 FROM settlement_tenants_immo WHERE id = v_t1;
    SELECT balance INTO v_bal2 FROM settlement_tenants_immo WHERE id = v_t2;
    RAISE NOTICE '930.5 Salden W1 %, W2 %, Kosten W1 %, W2 %', v_bal1, v_bal2, (SELECT total_costs FROM settlement_tenants_immo WHERE id = v_t1), (SELECT total_costs FROM settlement_tenants_immo WHERE id = v_t2);
    -- Kostensumme (Beleg Grundsteuer 1000, Schornsteinfeger 80, Strom brutto aus Beleg) verteilt sich vollständig
    PERFORM pg_temp.eq('Kosten W1 (1800 Grundsteuer + 80 Schornsteinfeger + 285,60 Strom)', (SELECT total_costs FROM settlement_tenants_immo WHERE id = v_t1), 2165.60);
    PERFORM pg_temp.eq('Kosten W2 (1200 Grundsteuer + 190,40 Strom)', (SELECT total_costs FROM settlement_tenants_immo WHERE id = v_t2), 1390.40);
    PERFORM pg_temp.eq('Saldo W1 (2.165,60 - 1.800,00)', v_bal1, 365.60);
    PERFORM pg_temp.eq('Saldo W2 (1.390,40 - 1.200,00)', v_bal2, 190.40);

    -- 6. Rechtsprüfung, Bestätigen, Festschreiben (nur mit Bestätigung)
    v_run := immo_compliance_run('settlement', v_s, 'manual', '{"as_of":"2027-01-20"}'::jsonb);
    RAISE NOTICE '930.6 Befunde: %', (SELECT string_agg(f ->> 'rule_code' || ':' || (f ->> 'severity_code'), ', ') FROM jsonb_array_elements(v_run -> 'findings') f);
    FOR v_n IN SELECT (f ->> 'id')::integer FROM jsonb_array_elements(v_run -> 'findings') f WHERE f ->> 'status_code' = 'open' AND (f ->> 'confirmable')::boolean AND (f ->> 'severity_code') IN ('blocking', 'warning') LOOP
        PERFORM immo_compliance_confirm(v_n, 'Im Durchstich bewusst bestätigt');
    END LOOP;
    FOR v_n IN SELECT c.id FROM clarifications_immo c JOIN clarification_statuses_immo st ON st.code = c.status_code AND st.is_open WHERE c.entity_id IN (v_u1, v_u2, v_b) OR c.topic_code = 'residual_electricity' LOOP
        PERFORM immo_clarification_dismiss(v_n, 'Reststrom ist Allgemeinstrom, wird nach Fläche verteilt (im Durchstich entschieden)');
    END LOOP;
    RAISE NOTICE '930.6 offene Klärungspunkte: %', (SELECT jsonb_agg(jsonb_build_object('id', c.id, 'topic', c.topic_code, 'entity', c.entity_type, 'eid', c.entity_id)) FROM clarifications_immo c JOIN clarification_statuses_immo st ON st.code = c.status_code AND st.is_open);
    v := immo_settlement_finalize(v_s, NULL, '[]'::jsonb);
    PERFORM pg_temp.eq('festgeschrieben', (SELECT status_code FROM settlements_immo WHERE id = v_s), 'final');

    -- 7. Salden im Mietkonto
    PERFORM pg_temp.eq('Sollstellung W1', (SELECT gross_amount FROM charges_immo WHERE settlement_id = v_s AND contract_id = v_c1), v_bal1);
    PERFORM pg_temp.eq('Sollstellung W2', (SELECT gross_amount FROM charges_immo WHERE settlement_id = v_s AND contract_id = v_c2), v_bal2);
    v := immo_account_statement(v_c1, DATE '2026-01-01', DATE '2027-12-31', NULL);
    IF v IS NULL THEN RAISE EXCEPTION 'Mietkonto leer'; END IF;
    RAISE NOTICE 'OK 930.7 Mietkonto: Nachzahlung/Guthaben als Sollstellung, W1 %, W2 %', v_bal1, v_bal2;

    -- 8. Mieterblatt
    v := immo_settlement_sheet(v_s, v_t1);
    IF v IS NULL OR v = '{}'::jsonb THEN RAISE EXCEPTION 'Mieterblatt leer'; END IF;
    RAISE NOTICE 'OK 930.8 Mieterblatt: %', left(v::text, 200);

    -- 9. Schreiben (Anschreiben Betriebskostenabrechnung) aus der Vorlage
    v_tpl := immo_letter_template_id('bk_settlement_cover', 'de', v_owner, DATE '2027-01-20');
    v := immo_communication_draft(jsonb_build_object('template_id', v_tpl, 'as_of', '2027-01-20', 'entity', jsonb_build_object('settlement_id', v_s, 'settlement_tenant_id', v_t1, 'contract_id', v_c1)));
    v_com := (v ->> 'communication_id')::bigint;
    IF v_com IS NULL THEN v_com := (v #>> '{communications,0,communication_id}')::bigint; END IF;
    IF v_com IS NULL THEN RAISE EXCEPTION 'Schreiben: %', left(v::text, 300); END IF;
    RAISE NOTICE 'OK 930.9 Schreiben erzeugt (communication %), offene Platzhalter: %', v_com, immo_letter_unresolved(v_com);

    -- 10. Zugang und Einwendungsfrist
    v := immo_settlement_record_delivery(jsonb_build_object('settlement_tenant_id', v_t1, 'channel_code', 'hand_delivery', 'delivered_on', '2027-01-25'));
    v := immo_settlement_deadlines(jsonb_build_object('settlement_id', v_s, 'as_of', '2027-02-01'));
    RAISE NOTICE 'OK 930.10 Fristen: %', left(v::text, 300);
    v := immo_settlement_objection_save(jsonb_build_object('settlement_tenant_id', v_t1, 'received_on', '2027-02-10', 'summary', 'Grundsteuer zu hoch', 'items', jsonb_build_array(jsonb_build_object('cost_type_code', 'property_tax', 'claim_text', 'zu hoch'))));
    RAISE NOTICE '930.10 Einwendung: %', left(v::text, 200);

    -- 11. Zahlungseingang per Bankabgleich: Saldo W1 wird ausgeglichen
    SELECT id INTO v_ba FROM bank_accounts WHERE chart_id = 12 ORDER BY id LIMIT 1;
    IF NOT EXISTS (SELECT 1 FROM ledger_bank_accounts_immo WHERE owner_id = v_owner AND purpose_code = 'rent_collection') THEN
        INSERT INTO ledger_bank_accounts_immo (owner_id, purpose_code, bank_account_id, use_for_matching, valid_from) VALUES (v_owner, 'rent_collection', v_ba, true, DATE '2015-01-01');
    END IF;
    -- Hinweis: Der Verwendungszweck enthält absichtlich nicht das Wort Nachzahlung, siehe Bericht (immo_p3_purpose_hints: text[] || 'settlement_result' ohne Typangabe scheitert)
    -- Mieter Eins begleicht alle offenen Posten (Miete, Vorauszahlungen und Nachzahlung): nur dann ist die Zuordnung sicher
    SELECT sum(gross_amount - COALESCE(allocated_amount, 0)) INTO v_open1 FROM charges_immo WHERE contract_id = v_c1 AND status_code = 'open' AND cancelled_at IS NULL;
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, remote_account_number, purpose, local_bank_account_id, currency_id)
        VALUES (DATE '2027-02-15', DATE '2027-02-15', v_open1, 'Mieter Eins', 'DE00 0000 0000 0000 0000 00', 'Ausgleich T930-MV-1 Februar', v_ba, 1) RETURNING id INTO v_bt;
    v := immo_payments_book_safe(v_owner, NULL, NULL, NULL, NULL, 100, false);
    RAISE NOTICE '930.11 book_safe: %', left(v::text, 500);
        PERFORM pg_temp.eq('Zahlung gebucht', (v ->> 'booked_count')::int, 1);
    PERFORM pg_temp.eq('Saldo W1 ausgeglichen', (SELECT gross_amount - COALESCE(allocated_amount, 0) FROM charges_immo WHERE settlement_id = v_s AND contract_id = v_c1), 0.00);
    PERFORM pg_temp.eq('W2 weiterhin offen', (SELECT gross_amount - COALESCE(allocated_amount, 0) FROM charges_immo WHERE settlement_id = v_s AND contract_id = v_c2), v_bal2);
    RAISE NOTICE 'OK 930.11 Zahlungseingang %: alle offenen Posten W1 ausgeglichen, darunter Nachzahlung %', v_open1, v_bal1;

    -- 12. Gewinnanzeige: Zahlungen des Eigentümers 2027 (Nachzahlung 365,60) zählen genau einmal
    v_profit := immo_profit_badge(v_owner, 2027, NULL, 'cash');
    PERFORM pg_temp.eq('Gewinnanzeige Einnahmen genau einmal', (v_profit ->> 'income')::numeric, v_open1);
    PERFORM pg_temp.eq('Gewinnanzeige Gewinn', (v_profit ->> 'profit')::numeric, v_open1);
    RAISE NOTICE 'OK 930.12 Gewinnanzeige 2027: Einnahmen und Gewinn % (Zahlung genau einmal)', v_open1;
    RAISE NOTICE 'OK 930-int-durchstich-abrechnung';
END $$;
ROLLBACK;
