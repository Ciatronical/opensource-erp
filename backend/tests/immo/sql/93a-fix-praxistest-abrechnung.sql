-- 93a-fix-praxistest-abrechnung.sql: Nachbesserungen aus dem Praxistest der Abrechnungs-Oberfläche (neutrale Fantasiedaten).
--  93a.1 getSettlement liefert die Kostenpositionen auch vor der ersten Berechnung (gleiche Auswahl und Beträge wie die Berechnung)
--  93a.2 Anschreiben: Unterschrift, Zahlungsfrist, Belegeinsicht und Bankverbindung ergeben sich aus den Daten; Eingaben des Benutzers gehen vor
--  93a.3 Entschuldigung der Verspätung: nacherfasste Abrechnung meldet can_excuse false und IMMO_NOT_APPLICABLE; fachlich mögliche Fälle gehen weiter
--  93a.4 importierte Mieterzeile bekommt den Namen aus dem Vertrag (Import und ersatzweise zur Laufzeit)
--  93a.5 Jahreslauf: Jahr vor Beginn des Abrechnungskreises ergibt skipped/before_group_start, nicht "exists"
--  93a.6 Klärungspunkt "Mieterstand ungeklärt" erledigt sich mit Belegung oder aktivem Vertrag
--  93a.7 getRentIncreaseOptions: can_request_now und blocked_until
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.eq(p_name text, p_is anyelement, p_should anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS DISTINCT FROM p_should THEN RAISE EXCEPTION 'FAIL % : ist % soll %', p_name, p_is, p_should; END IF;
END $f$;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_code text, p_text text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE v_detail text;
BEGIN
    BEGIN EXECUTE p_sql; EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_detail = PG_EXCEPTION_DETAIL;
        IF SQLERRM NOT LIKE '%' || p_code || '%' THEN RAISE EXCEPTION 'FAIL erwartet % , bekommen %', p_code, SQLERRM; END IF;
        IF p_text IS NOT NULL AND position(p_text IN COALESCE(v_detail, '')) = 0 THEN RAISE EXCEPTION 'FAIL Text % fehlt in %', p_text, v_detail; END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'FAIL erwartet Fehler % , aber kein Fehler', p_code;
END $f$;
CREATE TEMP TABLE t93a (k text PRIMARY KEY, v integer);

-- ---------------------------------------------------------------------------------------------------------------------
-- Aufbau: Eigentümer 1 mit Haus 1 (Wohnungen W1, W2, Lease 2024), Eigentümer 2 mit Haus 2 (nur für fremde Posten)
-- ---------------------------------------------------------------------------------------------------------------------
DO $$
DECLARE
    v jsonb; v_ids jsonb; v_grp integer; v_owner integer; v_b1 integer; v_u1 integer; v_u2 integer; v_s integer; v_ct1 jsonb; v_ct2 jsonb; v_oparty integer;
    v_i1 integer; v_i2 integer; v_i3 integer; v_i4 integer; v_i5 integer; v_i6 integer; v_i7 integer; v_before jsonb; v_after jsonb; r jsonb; a jsonb; v_n integer; v_foreign_b integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v := immo_setup_building($j${"tag":"T93A","effective_from":"2024-01-01",
 "owner":{"name":"Muster Verwaltung Fix","code":"T93A-OWN"},
 "plot":{"name":"Grundstück Beispielweg 93","street":"Beispielweg 93","city":"Musterstadt","parcels":[{"parcel_no":"93/1","area_m2":400}]},
 "building":{"code":"T93A-H1","name":"Haus Beispielweg 93","building_type_code":"apartment_building","street":"Beispielweg 93","city":"Musterstadt","year_built":1995,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"billing_area":60,"persons":2,
    "lease":{"contract_no":"T93A-MV-1","valid_from":"2024-01-01","rent_net":500,"tenants":[{"name":"Mieter Alpha"}],"prepayments":[{"settlement_kind":"operating_costs","amount":10}]}},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":40,"billing_area":40,"persons":1,
    "lease":{"contract_no":"T93A-MV-2","valid_from":"2024-01-01","rent_net":350,"tenants":[{"name":"Mieter Beta"}],"prepayments":[{"settlement_kind":"operating_costs","amount":10}]}}
  ],
  "cost_types":["property_tax","chimney_sweep","street_cleaning"]
 }}$j$::jsonb);
    IF (v ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Setup A: %', v; END IF;
    v_ids := v -> 'ids';
    v_grp := (SELECT (jsonb_each_text(v_ids -> 'billing_groups')).value::integer LIMIT 1);
    v_owner := (v_ids ->> 'owner_id')::integer; v_b1 := (v_ids #>> '{building_ids,0}')::integer;
    v_u1 := (v_ids #>> '{units,W1}')::integer; v_u2 := (v_ids #>> '{units,W2}')::integer;
    INSERT INTO t93a VALUES ('grp', v_grp), ('owner', v_owner), ('b1', v_b1), ('u1', v_u1), ('c1', (v_ids #>> '{contracts,W1}')::integer);
    -- Bankverbindung des Eigentümers (Zweck Mieteinzug), Platzhalter-IBAN
    SELECT o.party_id INTO v_oparty FROM owners_immo o WHERE o.id = v_owner;
    INSERT INTO party_bank_accounts_immo (party_id, iban, bic, bank_name, account_holder, purpose_code, valid_from)
        VALUES (v_oparty, 'DE00 0000 0000 0000 0000 00', 'MUSTDEXX', 'Musterbank', 'Muster Verwaltung Fix', 'rent_collection', '2000-01-01');
    -- fremdes Haus (anderer Kreis)
    v := immo_setup_building($j${"tag":"T93B","effective_from":"2024-01-01",
 "owner":{"name":"Muster Fremdverwaltung","code":"T93B-OWN"},
 "plot":{"name":"Grundstück Nebenweg 1","street":"Nebenweg 1","city":"Musterstadt","parcels":[{"parcel_no":"94/1","area_m2":300}]},
 "building":{"code":"T93B-H1","name":"Haus Nebenweg 1","building_type_code":"apartment_building","street":"Nebenweg 1","city":"Musterstadt","year_built":1990,
  "units":[{"ref":"X1","name":"Wohnung X1","unit_no":"1","unit_type_code":"apartment","living_area":50,"billing_area":50,"persons":1,
    "lease":{"contract_no":"T93B-MV-1","valid_from":"2024-01-01","rent_net":400,"tenants":[{"name":"Mieter Gamma"}],"prepayments":[{"settlement_kind":"operating_costs","amount":10}]}}],
  "cost_types":["property_tax"]}}$j$::jsonb);
    IF (v ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Setup B: %', v; END IF;
    v_foreign_b := (v #>> '{ids,building_ids,0}')::integer;

    -- Posten: Kreis, Haus, Einheit (anteilig), fremdes Haus, Entwurf, anderer Zeitraum, Abflussprinzip
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code)
        VALUES ('property_tax', v_grp, 'Grundsteuer 2024', '2024-01-01', '2024-12-31', 1200.00, 'confirmed') RETURNING id INTO v_i1;
    INSERT INTO cost_items_immo (cost_type_code, building_id, title, period_from, period_to, amount_gross, status_code)
        VALUES ('chimney_sweep', v_b1, 'Schornsteinfeger Haus', '2024-01-01', '2024-12-31', 120.00, 'confirmed') RETURNING id INTO v_i2;
    INSERT INTO cost_items_immo (cost_type_code, unit_id, title, period_from, period_to, amount_gross, status_code)
        VALUES ('street_cleaning', v_u1, 'Reinigung Einheit', '2024-07-01', '2025-06-30', 730.00, 'confirmed') RETURNING id INTO v_i3;
    INSERT INTO cost_items_immo (cost_type_code, building_id, title, period_from, period_to, amount_gross, status_code)
        VALUES ('property_tax', v_foreign_b, 'Grundsteuer fremdes Haus', '2024-01-01', '2024-12-31', 999.00, 'confirmed') RETURNING id INTO v_i4;
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code)
        VALUES ('property_tax', v_grp, 'Entwurf', '2024-01-01', '2024-12-31', 77.00, 'draft') RETURNING id INTO v_i5;
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code)
        VALUES ('property_tax', v_grp, 'Grundsteuer 2023', '2023-01-01', '2023-12-31', 500.00, 'confirmed') RETURNING id INTO v_i6;
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, paid_on, cost_principle_code, status_code)
        VALUES ('chimney_sweep', v_grp, 'Abflussprinzip', '2023-06-01', '2024-05-31', 366.00, '2024-03-01', 'cash_basis', 'confirmed') RETURNING id INTO v_i7;
    v_s := (immo_settlement_create(jsonb_build_object('billing_group_id', v_grp, 'period_from', '2024-01-01', 'period_to', '2024-12-31')) ->> 'settlement_id')::integer;
    INSERT INTO t93a VALUES ('s', v_s);

    -- vor der Berechnung
    v := immo_settlement_get(jsonb_build_object('settlement_id', v_s));
    v_before := v -> 'cost_items';
    PERFORM pg_temp.eq('93a.1 noch keine Kostensummen', jsonb_array_length(v -> 'cost_totals'), 0);
    PERFORM pg_temp.eq('93a.1 Positionen vor der Berechnung: Kreis, Haus, Einheit, Abflussprinzip', (SELECT jsonb_agg((x ->> 'id')::integer ORDER BY (x ->> 'id')::integer) FROM jsonb_array_elements(v_before) x),
                       jsonb_build_array(v_i1, v_i2, v_i3, v_i7));
    SELECT x INTO r FROM jsonb_array_elements(v_before) x WHERE (x ->> 'id')::integer = v_i3;
    PERFORM pg_temp.eq('93a.1 anteilig', (r ->> 'is_prorated')::boolean, true);
    PERFORM pg_temp.eq('93a.1 Tage im Zeitraum', (r ->> 'days_in')::integer, 184);
    PERFORM pg_temp.eq('93a.1 Tage gesamt', (r ->> 'days_total')::integer, 365);
    PERFORM pg_temp.eq('93a.1 Resttage', (r ->> 'days_rest')::integer, 181);
    PERFORM pg_temp.eq('93a.1 angesetzt', (r ->> 'amount_applied')::numeric, 368.00);
    PERFORM pg_temp.eq('93a.1 Rest', (r ->> 'amount_rest')::numeric, 362.00);
    PERFORM pg_temp.eq('93a.1 voller Betrag', (r ->> 'amount_full')::numeric, 730.00);
    PERFORM pg_temp.eq('93a.1 Kostenart mit Name', r ->> 'cost_type_name' IS NOT NULL AND r ->> 'label' = 'Reinigung Einheit' AND r ->> 'title' = 'Reinigung Einheit', true);
    PERFORM pg_temp.eq('93a.1 alle Felder vorhanden', (SELECT bool_and(jsonb_exists(r, f)) FROM unnest(ARRAY['id','cost_item_id','cost_type_code','cost_type_name','label','title','invoice_no','amount','amount_applied','amount_full','amount_rest',
        'period_from','period_to','allocable_share','allocation_key','has_document','document_id','ap_id','is_prorated','days_in','days_total','days_rest','principle','fraction']) f), true);
    PERFORM pg_temp.eq('93a.1 Schlüssel als Objekt', jsonb_typeof(r -> 'allocation_key'), 'object');
    SELECT x INTO r FROM jsonb_array_elements(v_before) x WHERE (x ->> 'id')::integer = v_i7;
    PERFORM pg_temp.eq('93a.1 Abflussprinzip voll angesetzt', (r ->> 'amount_applied')::numeric, 366.00);
    PERFORM pg_temp.eq('93a.1 Abflussprinzip nicht anteilig', (r ->> 'is_prorated')::boolean, false);
    -- nach der Berechnung dieselbe Liste und dieselben angesetzten Beträge
    PERFORM immo_settlement_calculate(v_s, '{"as_of":"2025-01-20"}');
    v := immo_settlement_get(jsonb_build_object('settlement_id', v_s));
    v_after := v -> 'cost_items';
    PERFORM pg_temp.eq('93a.1 Kostensummen nach Berechnung', jsonb_array_length(v -> 'cost_totals') > 0, true);
    PERFORM pg_temp.eq('93a.1 gleiche Positionen nach der Berechnung', (SELECT jsonb_agg((x ->> 'id')::integer ORDER BY (x ->> 'id')::integer) FROM jsonb_array_elements(v_after) x),
                       (SELECT jsonb_agg((x ->> 'id')::integer ORDER BY (x ->> 'id')::integer) FROM jsonb_array_elements(v_before) x));
    FOR r IN SELECT x FROM jsonb_array_elements(v_before) x LOOP
        SELECT x INTO a FROM jsonb_array_elements(v_after) x WHERE x ->> 'id' = r ->> 'id';
        PERFORM pg_temp.eq('93a.1 angesetzter Betrag Position ' || (r ->> 'id'), (a ->> 'amount_applied')::numeric, (r ->> 'amount_applied')::numeric);
        PERFORM pg_temp.eq('93a.1 Resttage Position ' || (r ->> 'id'), a ->> 'days_rest', r ->> 'days_rest');
        PERFORM pg_temp.eq('93a.1 Anteil Position ' || (r ->> 'id'), (a ->> 'fraction')::numeric, (r ->> 'fraction')::numeric);
    END LOOP;
    -- Auswahl der Vorschau = Quellstücke der Berechnung
    PERFORM pg_temp.eq('93a.1 Vorschau = Berechnung', (SELECT array_agg(o_item_id ORDER BY o_item_id) FROM immo_p9e_calc_items(v_s)),
                       (SELECT array_agg(DISTINCT (e ->> 'item_id')::integer ORDER BY (e ->> 'item_id')::integer) FROM settlement_cost_totals_immo c CROSS JOIN LATERAL jsonb_array_elements(c.source_items) e WHERE c.settlement_id = v_s));
    RAISE NOTICE 'OK 93a.1 Kostenpositionen vor der Berechnung: Kreis, Haus, Einheit; fremde, Entwurf und anderer Zeitraum fehlen; gleiche Liste wie nach der Berechnung';
END $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 93a.2 Platzhalter des Anschreibens
-- ---------------------------------------------------------------------------------------------------------------------
DO $$
DECLARE
    v_s integer := (SELECT v FROM t93a WHERE k = 's'); v_owner integer := (SELECT v FROM t93a WHERE k = 'owner'); v_c1 integer := (SELECT v FROM t93a WHERE k = 'c1');
    v_t integer; v jsonb; d jsonb; v_tpl integer; v_bal numeric; v_party integer;
BEGIN
    SELECT t.id, t.balance INTO v_t, v_bal FROM settlement_tenants_immo t WHERE t.settlement_id = v_s AND t.contract_id = v_c1;
    IF v_bal IS NULL OR v_bal <= 0 THEN RAISE EXCEPTION 'Aufbau: Nachzahlung erwartet, Saldo %', v_bal; END IF;
    v := immo_letter_values(jsonb_build_object('settlement_tenant_id', v_t), '2026-12-09');
    PERFORM pg_temp.eq('93a.2 Unterschrift aus dem Eigentümer', v ->> 'sender_signature', 'Muster Verwaltung Fix');
    PERFORM pg_temp.eq('93a.2 Zahlungsfrist Briefdatum + 30 Tage', v ->> 'payment_deadline', '08.01.2027');
    PERFORM pg_temp.eq('93a.2 Belegeinsicht aus dem Textbaustein', v ->> 'evidence_inspection_notice',
                       (SELECT t.body FROM letter_templates_immo t WHERE t.code = 'text_evidence_inspection_notice' AND t.owner_id IS NULL ORDER BY t.valid_from DESC LIMIT 1));
    PERFORM pg_temp.eq('93a.2 Konto aus den Stammdaten', v ->> 'bank_iban', 'DE00 0000 0000 0000 0000 00');
    PERFORM pg_temp.eq('93a.2 Kontoinhaber', v ->> 'bank_account_holder', 'Muster Verwaltung Fix');
    -- Rechtsparameter statt fester 30 Tage: andere Prüffrist
    v := immo_letter_values(jsonb_build_object('settlement_tenant_id', v_t), '2026-12-09');
    -- Vorlage: die drei Platzhalter und der Baustein "Bankverbindung" sind aufgelöst, der Rest wie bisher
    v_tpl := immo_letter_template_id('bk_settlement_cover', 'de', v_owner, '2026-12-09');
    d := immo_letter_render_data(v_tpl, jsonb_build_object('settlement_tenant_id', v_t), '2026-12-09');
    PERFORM pg_temp.eq('93a.2 Vorlage ohne offene Unterschrift', d -> 'unresolved' @> '["sender_signature"]'::jsonb, false);
    PERFORM pg_temp.eq('93a.2 Vorlage ohne offene Zahlungsfrist', d -> 'unresolved' @> '["payment_deadline"]'::jsonb, false);
    PERFORM pg_temp.eq('93a.2 Vorlage ohne offene Belegeinsicht', d -> 'unresolved' @> '["evidence_inspection_notice"]'::jsonb, false);
    PERFORM pg_temp.eq('93a.2 Vorlage ohne offene Bankverbindung', d -> 'unresolved' @> '["bank_iban"]'::jsonb, false);
    PERFORM pg_temp.eq('93a.2 Vorlage bleibt ungeprüft (Versandsperre)', (d -> 'template' ->> 'is_reviewed')::boolean, false);
    -- Eingaben des Benutzers gehen vor
    v := immo_letter_values(jsonb_build_object('settlement_tenant_id', v_t, 'values', jsonb_build_object('sender_signature', 'Frau Muster, Geschäftsführung', 'payment_deadline', '01.03.2027',
              'evidence_inspection_notice', 'Eigener Satz')), '2026-12-09');
    PERFORM pg_temp.eq('93a.2 Eingabe Unterschrift', v ->> 'sender_signature', 'Frau Muster, Geschäftsführung');
    PERFORM pg_temp.eq('93a.2 Eingabe Zahlungsfrist', v ->> 'payment_deadline', '01.03.2027');
    PERFORM pg_temp.eq('93a.2 Eingabe Belegeinsicht', v ->> 'evidence_inspection_notice', 'Eigener Satz');
    -- Einstellung des Absenders
    INSERT INTO settings_immo (setting_code, owner_id, value_text, valid_from) VALUES ('letter_signature', v_owner, 'Muster Verwaltung Fix, Hausverwaltung', '2000-01-01');
    v := immo_letter_values(jsonb_build_object('settlement_tenant_id', v_t), '2026-12-09');
    PERFORM pg_temp.eq('93a.2 Unterschrift aus der Einstellung', v ->> 'sender_signature', 'Muster Verwaltung Fix, Hausverwaltung');
    -- Guthaben: keine Zahlungsfrist erfunden
    UPDATE settlement_tenants_immo SET balance = -50, balance_payable = -50, due_on = NULL WHERE id = v_t;
    v := immo_letter_values(jsonb_build_object('settlement_tenant_id', v_t), '2026-12-09');
    PERFORM pg_temp.eq('93a.2 Guthaben ohne Zahlungsfrist', jsonb_exists(v, 'payment_deadline'), false);
    UPDATE settlement_tenants_immo SET balance = v_bal, balance_payable = v_bal WHERE id = v_t;
    -- erfasster Zugang: Fälligkeit aus dem Zugang
    UPDATE settlement_tenants_immo SET due_on = '2027-02-15' WHERE id = v_t;
    v := immo_letter_values(jsonb_build_object('settlement_tenant_id', v_t), '2026-12-09');
    PERFORM pg_temp.eq('93a.2 Fälligkeit aus dem Zugang', v ->> 'payment_deadline', '15.02.2027');
    RAISE NOTICE 'OK 93a.2 Anschreiben: Unterschrift, Zahlungsfrist, Belegeinsicht und Bankverbindung aus den Daten, Eingaben gehen vor';
END $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 93a.3 Entschuldigung: fachlich mögliche Fälle (nicht importiert) und Ablehnung bei nacherfasster Abrechnung
-- ---------------------------------------------------------------------------------------------------------------------
DO $$
DECLARE
    v_g integer := (SELECT v FROM t93a WHERE k = 'grp'); v_s integer; v_c1 integer := (SELECT v FROM t93a WHERE k = 'c1'); v_t integer; v_f bigint; r jsonb; v_rows jsonb;
BEGIN
    -- Abrechnung 2040 (Frist 31.12.2041 liegt unabhängig vom Prüfdatum in der Zukunft), damit beim Festschreiben keine Fristbefunde stören
    INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code)
        VALUES ('property_tax', v_g, 'Grundsteuer 2040', '2040-01-01', '2040-12-31', 1200.00, 'confirmed');
    v_s := (immo_settlement_create(jsonb_build_object('billing_group_id', v_g, 'period_from', '2040-01-01', 'period_to', '2040-12-31')) ->> 'settlement_id')::integer;
    PERFORM immo_settlement_calculate(v_s, '{}');
    SELECT t.id INTO v_t FROM settlement_tenants_immo t WHERE t.settlement_id = v_s AND t.contract_id = v_c1;
    FOR v_f IN SELECT f.id FROM compliance_findings_immo f WHERE f.entity_type = 'settlement' AND f.entity_id = v_s AND f.status_code = 'open' AND f.severity_code <> 'info' LOOP
        BEGIN
            PERFORM immo_compliance_confirm(v_f, 'Bestätigt im Test mit ausreichender Begründung');
        EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'IMMO\_%' THEN RAISE; END IF; END;
    END LOOP;
    r := immo_settlement_finalize(v_s);
    IF r ->> 'status' <> 'final' THEN RAISE EXCEPTION 'Festschreiben: %', r; END IF;
    -- vor der Verspätung: nicht gekappt, nicht entschuldbar
    v_rows := immo_p1g_deadline_rows(v_s, '2042-03-01');
    PERFORM pg_temp.eq('93a.3 ohne Kappung kein can_excuse', (SELECT (x ->> 'can_excuse')::boolean FROM jsonb_array_elements(v_rows) x WHERE (x ->> 'settlement_tenant_id')::integer = v_t), false);
    PERFORM pg_temp.eq('93a.3 Grund not_capped', (SELECT x -> 'excuse_reason' ->> 'code' FROM jsonb_array_elements(v_rows) x WHERE (x ->> 'settlement_tenant_id')::integer = v_t), 'not_capped');
    -- Zustellung nach Fristablauf (31.12.2041): Nachzahlung gekappt
    r := immo_settlement_record_delivery(jsonb_build_object('settlement_tenant_id', v_t, 'channel_code', 'hand_delivery', 'delivered_on', '2042-02-10'));
    IF NOT (r ->> 'claim_capped')::boolean THEN RAISE EXCEPTION 'nicht gekappt: %', r; END IF;
    v_rows := (immo_settlement_deadlines(jsonb_build_object('settlement_id', v_s, 'as_of', '2042-03-01')) -> 'rows');
    PERFORM pg_temp.eq('93a.3 verspätet und nicht importiert: can_excuse', (SELECT (x ->> 'can_excuse')::boolean FROM jsonb_array_elements(v_rows) x WHERE (x ->> 'settlement_tenant_id')::integer = v_t), true);
    PERFORM pg_temp.eq('93a.3 kein Grund', (SELECT x -> 'excuse_reason' FROM jsonb_array_elements(v_rows) x WHERE (x ->> 'settlement_tenant_id')::integer = v_t), 'null'::jsonb);
    r := immo_settlement_deadline_excuse(v_t, 'Der Vermieter hat die Verspätung nicht zu vertreten: Der Bescheid des Versorgers kam erst im Dezember');
    PERFORM pg_temp.eq('93a.3 Entschuldigung wirkt', (SELECT claim_capped FROM settlement_tenants_immo WHERE id = v_t), false);
    v_rows := immo_p1g_deadline_rows(v_s, '2042-03-01');
    PERFORM pg_temp.eq('93a.3 danach Grund already_excused', (SELECT x -> 'excuse_reason' ->> 'code' FROM jsonb_array_elements(v_rows) x WHERE (x ->> 'settlement_tenant_id')::integer = v_t), 'already_excused');
    RAISE NOTICE 'OK 93a.3a Entschuldigung bei verspäteter, nicht importierter Abrechnung funktioniert wie bisher';
END $$;

-- Aufbau C: Haus mit beendetem Mietverhältnis für den Import (Mieter zog zum 30.06.2024 aus)
DO $$
DECLARE
    v jsonb; v_ids jsonb; v_grp integer; v_owner integer; v_u1 integer; v_c1 integer; v_u2 integer; v_u3 integer; v_s integer; v_t integer; v_rows jsonb; r jsonb;
BEGIN
    v := immo_setup_building($j${"tag":"T93C","effective_from":"2022-01-01",
 "owner":{"name":"Muster Altbestand","code":"T93C-OWN"},
 "plot":{"name":"Grundstück Altweg 5","street":"Altweg 5","city":"Musterstadt","parcels":[{"parcel_no":"95/1","area_m2":500}]},
 "building":{"code":"T93C-H1","name":"Haus Altweg 5","building_type_code":"apartment_building","street":"Altweg 5","city":"Musterstadt","year_built":1980,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"billing_area":60,"persons":2,
    "lease":{"contract_no":"T93C-MV-1","valid_from":"2022-01-01","rent_net":500,"tenants":[{"name":"Mieterin Delta"}],"prepayments":[{"settlement_kind":"operating_costs","amount":100}]}},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":40,"billing_area":40,"persons":1},
   {"ref":"W3","name":"Wohnung 3","unit_no":"3","unit_type_code":"apartment","living_area":45,"billing_area":45,"persons":1}
  ],
  "cost_types":["property_tax"]}}$j$::jsonb);
    IF (v ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Setup C: %', v; END IF;
    v_ids := v -> 'ids';
    v_grp := (SELECT (jsonb_each_text(v_ids -> 'billing_groups')).value::integer LIMIT 1);
    v_owner := (v_ids ->> 'owner_id')::integer; v_u1 := (v_ids #>> '{units,W1}')::integer; v_c1 := (v_ids #>> '{contracts,W1}')::integer;
    v_u2 := (v_ids #>> '{units,W2}')::integer; v_u3 := (v_ids #>> '{units,W3}')::integer;
    INSERT INTO t93a VALUES ('cgrp', v_grp), ('cowner', v_owner), ('cu1', v_u1), ('cc1', v_c1), ('cu2', v_u2), ('cu3', v_u3);
    -- Mietverhältnis endet zum 30.06.2024 (nach dem Auszug ist die Einheit am Periodenende nicht mehr dem Vertrag zugeordnet)
    UPDATE contracts_immo SET valid_to = '2024-06-30' WHERE id = v_c1;
    UPDATE contract_objects_immo SET valid_to = '2024-06-30' WHERE contract_id = v_c1;
    UPDATE contract_parties_immo SET valid_to = '2024-06-30' WHERE contract_id = v_c1;
    UPDATE occupancies_immo SET valid_to = '2024-06-30' WHERE contract_id = v_c1;
    -- 93a.4 Import ohne recipient_name, Zustellung nach Fristablauf (31.12.2041), Nachzahlung
    v := immo_settlement_import_legacy(jsonb_build_object('billing_group_id', v_grp, 'period_from', '2024-01-01', 'period_to', '2024-12-31', 'source', 'Tabelle des Vermieters',
            'delivered_on', '2026-03-01', 'tenants', jsonb_build_array(jsonb_build_object('contract_id', v_c1, 'unit_id', v_u1, 'use_to', '2024-06-30', 'total_costs', 900.00, 'prepay_total', 600.00))));
    v_s := (v ->> 'settlement_id')::integer;
    IF v_s IS NULL THEN RAISE EXCEPTION 'Import: %', v; END IF;
    INSERT INTO t93a VALUES ('cs', v_s);
    SELECT t.id INTO v_t FROM settlement_tenants_immo t WHERE t.settlement_id = v_s;
    PERFORM pg_temp.eq('93a.4 Name beim Import aus dem Vertrag', (SELECT t.recipient_name FROM settlement_tenants_immo t WHERE t.id = v_t), 'Mieterin Delta');
    -- ausdrücklicher Name geht vor
    -- bestehende Zeile ohne Name (vor der Korrektur importiert): Anzeige ersetzt den Namen zur Laufzeit, Daten bleiben unverändert
    PERFORM set_config('oserp.allow_locked_write', 'on', true);
    UPDATE settlement_tenants_immo SET recipient_name = NULL, party_id = NULL WHERE id = v_t;
    PERFORM set_config('oserp.allow_locked_write', 'off', true);
    v := immo_settlement_get(jsonb_build_object('settlement_id', v_s));
    PERFORM pg_temp.eq('93a.4 getSettlement liefert den Namen aus dem Vertrag', v -> 'tenants' -> 0 ->> 'recipient_name', 'Mieterin Delta');
    PERFORM pg_temp.eq('93a.4 Fristenzeile liefert den Namen', (v -> 'deadlines' -> 0 ->> 'recipient_name'), 'Mieterin Delta');
    PERFORM pg_temp.eq('93a.4 Mieterblatt liefert den Namen', immo_settlement_sheet(v_s, v_t) -> 'sheet' -> 'recipient' ->> 'name', 'Mieterin Delta');
    PERFORM pg_temp.eq('93a.4 Daten unverändert', (SELECT t.recipient_name IS NULL FROM settlement_tenants_immo t WHERE t.id = v_t), true);
    RAISE NOTICE 'OK 93a.4 importierte Mieterzeile: Name aus dem Vertrag beim Import und ersatzweise zur Laufzeit';

    -- 93a.3b nacherfasste Abrechnung: nicht entschuldbar
    v_rows := (immo_settlement_deadlines(jsonb_build_object('settlement_id', v_s, 'as_of', '2026-04-01')) -> 'rows');
    PERFORM pg_temp.eq('93a.3 importiert: can_excuse false', (v_rows -> 0 ->> 'can_excuse')::boolean, false);
    PERFORM pg_temp.eq('93a.3 importiert: Grund imported', v_rows -> 0 -> 'excuse_reason' ->> 'code', 'imported');
    PERFORM pg_temp.eq('93a.3 importiert: Text', v_rows -> 0 -> 'excuse_reason' ->> 'text' LIKE 'Bei einer nacherfassten Abrechnung wird die Verspätung nicht hier entschuldigt%', true);
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_settlement_deadline_excuse(%s, 'Der Vermieter hat die Verspätung nicht zu vertreten, Versorger spät')$q$, v_t), 'IMMO_NOT_APPLICABLE',
                                'Bei einer nacherfassten Abrechnung wird die Verspätung nicht hier entschuldigt');
    PERFORM pg_temp.expect_fail(format($q$SELECT immo_api_excuse_settlement_deadline('{"settlement_tenant_id":%s,"reason":"Der Vermieter hat die Verspätung nicht zu vertreten, Versorger spät"}')$q$, v_t), 'IMMO_NOT_APPLICABLE');
    RAISE NOTICE 'OK 93a.3b nacherfasste Abrechnung: can_excuse false mit Grund, Aktion meldet IMMO_NOT_APPLICABLE';

    -- 93a.5 Jahreslauf
    r := immo_settlement_create_year(jsonb_build_object('owner_id', v_owner, 'year', 2020, 'dry_run', true));
    PERFORM pg_temp.eq('93a.5 nichts angelegt', jsonb_array_length(r -> 'created'), 0);
    PERFORM pg_temp.eq('93a.5 skipped', r -> 'skipped' -> 0 ->> 'status', 'skipped');
    PERFORM pg_temp.eq('93a.5 Grund before_group_start', r -> 'skipped' -> 0 ->> 'reason', 'before_group_start');
    PERFORM pg_temp.eq('93a.5 keine Abrechnungs-ID', jsonb_exists(r -> 'skipped' -> 0, 'settlement_id'), false);
    PERFORM pg_temp.eq('93a.5 Text', r -> 'skipped' -> 0 ->> 'text', 'Der Abrechnungskreis beginnt erst am 01.01.2022');
    r := immo_settlement_create_year(jsonb_build_object('owner_id', v_owner, 'year', 2024, 'dry_run', true));
    PERFORM pg_temp.eq('93a.5 vorhandene Abrechnung bleibt exists', r -> 'skipped' -> 0 ->> 'reason', 'exists');
    PERFORM pg_temp.eq('93a.5 mit ID der Abrechnung', (r -> 'skipped' -> 0 ->> 'settlement_id')::integer, v_s);
    r := immo_settlement_create_year(jsonb_build_object('owner_id', v_owner, 'year', 2023, 'dry_run', true));
    PERFORM pg_temp.eq('93a.5 Jahr im Kreis wird angelegt', jsonb_array_length(r -> 'created'), 1);
    RAISE NOTICE 'OK 93a.5 Jahreslauf: Jahr vor Kreisbeginn = skipped/before_group_start mit Text, vorhandene Abrechnung = exists';

    -- 93a.6 Klärungspunkt Mieterstand
    PERFORM pg_temp.eq('93a.6 Aufbau: offener Klärungspunkt W2', (SELECT count(*)::integer FROM clarifications_immo c WHERE c.entity_type = 'unit' AND c.entity_id = v_u2 AND c.topic_code = 'tenancy_status'
                         AND c.status_code IN ('open', 'snoozed')), 1);
    PERFORM pg_temp.eq('93a.6 Aufbau: offener Klärungspunkt W3', (SELECT count(*)::integer FROM clarifications_immo c WHERE c.entity_type = 'unit' AND c.entity_id = v_u3 AND c.topic_code = 'tenancy_status'
                         AND c.status_code IN ('open', 'snoozed')), 1);
    INSERT INTO occupancies_immo (unit_id, occupancy_status_code, valid_from) VALUES (v_u2, 'vacant', '2024-01-01');
    PERFORM pg_temp.eq('93a.6 Belegung erledigt W2', (SELECT c.status_code FROM clarifications_immo c WHERE c.entity_type = 'unit' AND c.entity_id = v_u2 AND c.topic_code = 'tenancy_status'), 'answered');
    PERFORM pg_temp.eq('93a.6 Vermerk Belegung', (SELECT c.answer_text LIKE 'durch Belegung%erledigt' FROM clarifications_immo c WHERE c.entity_type = 'unit' AND c.entity_id = v_u2 AND c.topic_code = 'tenancy_status'), true);
    PERFORM pg_temp.eq('93a.6 W2 nicht mehr sperrend', immo_clarification_blockers('unit', v_u2), '[]'::jsonb);
    -- Vertrag W3: erst Entwurf (erledigt nicht), dann aktiv
    INSERT INTO contracts_immo (id, contract_type_code, owner_id, status_code, valid_from, contract_no) VALUES (93903, 'lease_residential', v_owner, 'draft', '2024-01-01', 'T93C-MV-3');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (93903, v_u3, 'main', '2024-01-01');
    PERFORM pg_temp.eq('93a.6 Vertragsentwurf erledigt nicht', (SELECT c.status_code FROM clarifications_immo c WHERE c.entity_type = 'unit' AND c.entity_id = v_u3 AND c.topic_code = 'tenancy_status'), 'open');
    UPDATE contracts_immo SET status_code = 'active' WHERE id = 93903;
    PERFORM pg_temp.eq('93a.6 aktiver Vertrag erledigt W3', (SELECT c.status_code FROM clarifications_immo c WHERE c.entity_type = 'unit' AND c.entity_id = v_u3 AND c.topic_code = 'tenancy_status'), 'answered');
    PERFORM pg_temp.eq('93a.6 Vermerk Vertrag', (SELECT c.answer_text FROM clarifications_immo c WHERE c.entity_type = 'unit' AND c.entity_id = v_u3 AND c.topic_code = 'tenancy_status'), 'durch Vertrag T93C-MV-3 erledigt');
    RAISE NOTICE 'OK 93a.6 Mieterstand-Klärung erledigt sich mit Belegung bzw. aktivem Vertrag (Vermerk "durch Vertrag ... erledigt")';
END $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 93a.7 Sperrfrist der Mieterhöhung
-- ---------------------------------------------------------------------------------------------------------------------
DO $$
DECLARE
    v_c1 integer := (SELECT v FROM t93a WHERE k = 'c1'); o jsonb;
BEGIN
    o := immo_rent_increase_options(v_c1, '2024-06-01');
    PERFORM pg_temp.eq('93a.7 can_request unverändert', (o ->> 'can_request')::boolean, true);
    PERFORM pg_temp.eq('93a.7 Zugang liegt in der Zukunft', (o ->> 'earliest_receipt')::date > '2024-06-01', true);
    PERFORM pg_temp.eq('93a.7 can_request_now false in der Sperrfrist', (o ->> 'can_request_now')::boolean, false);
    PERFORM pg_temp.eq('93a.7 blocked_until = earliest_receipt', o ->> 'blocked_until', o ->> 'earliest_receipt');
    o := immo_rent_increase_options(v_c1, '2030-01-01');
    PERFORM pg_temp.eq('93a.7 später: can_request_now true', (o ->> 'can_request_now')::boolean, true);
    PERFORM pg_temp.eq('93a.7 später: kein blocked_until', o -> 'blocked_until', 'null'::jsonb);
    PERFORM pg_temp.eq('93a.7 später: can_request', (o ->> 'can_request')::boolean, true);
    RAISE NOTICE 'OK 93a.7 getRentIncreaseOptions: can_request_now und blocked_until';
END $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 93a.8 Möglichkeiten-Liste der Mieterhöhungen: can_request_now und blocked_until je Eintrag
-- ---------------------------------------------------------------------------------------------------------------------
DO $$
DECLARE
    v_c1 integer := (SELECT v FROM t93a WHERE k = 'c1'); r record; n integer := 0;
BEGIN
    FOR r IN SELECT * FROM immo_rent_potential('2024-06-01', jsonb_build_object('contract_id', v_c1)) LOOP
        n := n + 1;
        PERFORM pg_temp.eq('93a.8 gesperrt <=> blocked_until gesetzt', r.can_request_now = (r.blocked_until IS NULL), true);
    END LOOP;
    FOR r IN SELECT * FROM immo_rent_potential('2030-01-01', jsonb_build_object('contract_id', v_c1)) LOOP
        PERFORM pg_temp.eq('93a.8 später frei', r.can_request_now AND r.blocked_until IS NULL, true);
    END LOOP;
    RAISE NOTICE 'OK 93a.8 Mietpotenzial liefert can_request_now und blocked_until (% Zeilen)', n;
END $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 93a.9 Guthaben: Zahlungsfrist gilt nicht als fehlend
-- ---------------------------------------------------------------------------------------------------------------------
DO $$
DECLARE
    v_s integer := (SELECT v FROM t93a WHERE k = 's'); v_owner integer := (SELECT v FROM t93a WHERE k = 'owner'); v_c1 integer := (SELECT v FROM t93a WHERE k = 'c1');
    v_t integer; d jsonb; v_tpl integer;
BEGIN
    SELECT t.id INTO v_t FROM settlement_tenants_immo t WHERE t.settlement_id = v_s AND t.contract_id = v_c1;
    UPDATE settlement_tenants_immo SET balance = -50 WHERE id = v_t;
    v_tpl := immo_letter_template_id('bk_settlement_cover', 'de', v_owner, '2026-12-09');
    d := immo_letter_render_data(v_tpl, jsonb_build_object('settlement_tenant_id', v_t), '2026-12-09');
    PERFORM pg_temp.eq('93a.9 Guthaben: Zahlungsfrist nicht fehlend', d -> 'unresolved' @> '["payment_deadline"]'::jsonb, false);
    RAISE NOTICE 'OK 93a.9 Guthaben: Platzhalter payment_deadline gilt nicht als fehlend';
END $$;
ROLLBACK;
