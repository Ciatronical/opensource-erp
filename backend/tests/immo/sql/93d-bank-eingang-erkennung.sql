-- 93d-bank-eingang-erkennung.sql: Erkennung im Bank-Eingang an den Mustern echter Kontoauszüge (neutrale Fantasiedaten).
--  93d.1 Namensvergleich wortweise: Zahler ist einer von zwei Mietern, Umlaute fehlen im Kontoauszug, "Nachname, Vorname", nur der Vorname reicht nicht
--  93d.2 Ein Zahler mit zwei Verträgen (Wohnung und Schuppen): der Betrag entscheidet, die Schuppenpacht landet nicht als Überzahlung der Wohnung
--  93d.3 Zahlung durch Dritte: der Mietername steht im Verwendungszweck
--  93d.4 Pächter werden wie Mieter erkannt, der Eigentümer selbst nie
--  93d.5 Zweck nennt Strom, der Vertrag hat keine Position dafür: Hinweis "Position fehlt" statt stiller Überzahlung, nie sicher
--  93d.6 Fremder Zahler ohne Bezug: kein Vorschlag
--  93d.7 Verteilung: Der Betrag trifft Kaltmiete + Betriebskosten des laufenden Monats (nicht des ältesten offenen), der Strom kommt getrennt
--        und trifft die Strom-Vorauszahlung; "Kaution" und "Nachzahlung" im Zweck brechen die Verteilung nicht ab
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.eq(p_name text, p_is anyelement, p_should anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS DISTINCT FROM p_should THEN RAISE EXCEPTION 'FAIL % : ist % soll %', p_name, p_is, p_should; END IF;
END $f$;
DO $$
DECLARE
    v jsonb; r jsonb; v_owner integer; v_c1 integer; v_c2 integer; v_c3 integer; v_cs integer; v_ba integer; v_bt integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;

    -- 93d.1 Namensvergleich (reine Funktionen)
    PERFORM pg_temp.eq('93d.1 einer_von_zwei', immo_p3_name_score('Erika Beispiel', 'Erika Beispiel und Max Probe'), 0.95);
    PERFORM pg_temp.eq('93d.1 umlaut_fehlt', immo_p3_name_score('Jorg Muller', 'Jörg Müller / Tina Kühn'), 0.95);
    PERFORM pg_temp.eq('93d.1 umschrieben', immo_p3_name_score('Joerg Mueller', 'Jörg Müller'), 0.95);
    PERFORM pg_temp.eq('93d.1 nachname_komma', immo_p3_name_score('Probe, Max', 'Max Probe'), 0.95);
    PERFORM pg_temp.eq('93d.1 nur_nachname_partei', immo_p3_name_score('Karl Schuppen', 'Schuppen'), 0.85);
    PERFORM pg_temp.eq('93d.1 nachname_trifft', immo_p3_name_score('Paula Beispiel', 'Beispiel/Tester'), 0.80);
    PERFORM pg_temp.eq('93d.1 nur_vorname', immo_p3_name_score('Erika Fremd', 'Erika Beispiel'), 0.35);
    PERFORM pg_temp.eq('93d.1 fremd', immo_p3_name_score('Stadtwerke Musterstadt GmbH', 'Erika Beispiel'), 0::numeric);
    PERFORM pg_temp.eq('93d.1 zweck_zwei_woerter', immo_p3_purpose_name_score('MIETE PROBE, MAX 01/2026', 'Max Probe'), 0.85);
    PERFORM pg_temp.eq('93d.1 zweck_ohne_namen', immo_p3_purpose_name_score('Miete Januar 2026', 'Max Probe'), 0::numeric);

    v := immo_setup_building($j${"tag":"T93D","effective_from":"2024-01-01",
 "owner":{"name":"Muster Verwaltung Erkennung","code":"T93D-OWN"},
 "bank_accounts":[{"purpose_code":"rent_collection","iban":"DE00 0000 0000 0000 0000 00","bank_name":"Musterbank","account_holder":"Muster Verwaltung Erkennung"}],
 "plot":{"name":"Grundstück Beispielweg 95","street":"Beispielweg 95","city":"Musterstadt","parcels":[{"parcel_no":"95/1","area_m2":500}]},
 "building":{"code":"T93D-H1","name":"Haus Beispielweg 95","building_type_code":"apartment_building","street":"Beispielweg 95","city":"Musterstadt","year_built":1995,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"billing_area":60,"persons":2,
    "lease":{"contract_no":"T93D-MV-1","valid_from":"2024-01-01","rent_net":500,"tenants":[{"name":"Erika Beispiel und Max Probe"}],"prepayments":[{"settlement_kind":"operating_costs","amount":100}]}},
   {"ref":"W2","name":"Wohnung 2","unit_no":"2","unit_type_code":"apartment","living_area":50,"billing_area":50,"persons":1,
    "lease":{"contract_no":"T93D-MV-2","valid_from":"2024-01-01","rent_net":430,"tenants":[{"name":"Jörg Müller"}],"prepayments":[{"settlement_kind":"operating_costs","amount":90}]}},
   {"ref":"W3","name":"Wohnung 3","unit_no":"3","unit_type_code":"apartment","living_area":40,"billing_area":40,"persons":1,
    "lease":{"contract_no":"T93D-MV-3","valid_from":"2024-01-01","rent_net":333,"tenants":[{"name":"Paula Tester"}]}},
   {"ref":"S1","name":"Schuppen 1","unit_no":"S1","unit_type_code":"apartment","living_area":10,"billing_area":10,
    "lease":{"contract_no":"T93D-PV-1","valid_from":"2024-01-01","rent_net":70,"tenants":[{"name":"Erika Beispiel und Max Probe"}]}}
  ]
 }}$j$::jsonb);
    IF (v ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Setup: %', v; END IF;
    v_owner := (v -> 'ids' ->> 'owner_id')::integer;
    v_c1 := (v -> 'ids' #>> '{contracts,W1}')::integer;
    v_c2 := (v -> 'ids' #>> '{contracts,W2}')::integer;
    v_c3 := (v -> 'ids' #>> '{contracts,W3}')::integer;
    v_cs := (v -> 'ids' #>> '{contracts,S1}')::integer;
    PERFORM pg_temp.eq('93d.0 vier_vertraege', v_c1 IS NOT NULL AND v_c2 IS NOT NULL AND v_c3 IS NOT NULL AND v_cs IS NOT NULL, true);

    UPDATE bank_accounts SET name = 'Mietkonto Test', iban = 'DE00 0000 0000 0000 0000 00', bank = 'Musterbank', bank_code = '12030000', reconciliation_starting_balance = NULL, obsolete = false
     WHERE id = (SELECT id FROM bank_accounts WHERE chart_id = 12 ORDER BY id LIMIT 1) RETURNING id INTO v_ba;
    DELETE FROM bank_transactions WHERE local_bank_account_id = v_ba;
    PERFORM immo_api_bank_account_link(jsonb_build_object('owner_id', v_owner, 'bank_account_id', v_ba));
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c2, 'prepayment_electricity', 45, DATE '2024-01-01');
    PERFORM immo_charges_generate(DATE '2025-12-01', DATE '2026-01-31', v_owner, NULL, NULL, false, NULL, false, true);

    -- 93d.2 ein Zahler, zwei Verträge: Miete 600 gehört zur Wohnung, 70 zum Schuppen
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, purpose, local_bank_account_id, currency_id)
    VALUES (DATE '2026-01-03', DATE '2026-01-03', 600, 'Erika Beispiel', 'Miete Januar', v_ba, 1) RETURNING id INTO v_bt;
    r := immo_payment_suggest(v_bt);
    PERFORM pg_temp.eq('93d.2 miete_wohnung', (r -> 'best' ->> 'contract_id')::integer, v_c1);
    PERFORM pg_temp.eq('93d.2 miete_nicht_ueberzahlt', (r -> 'best' -> 'flags') ? 'overpaid', false);
    PERFORM pg_temp.eq('93d.2 miete_eindeutig', COALESCE((r -> 'best' ->> 'ambiguous')::boolean, false), false);
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, purpose, local_bank_account_id, currency_id)
    VALUES (DATE '2026-01-03', DATE '2026-01-03', 70, 'Erika Beispiel', 'Stellplatz/Schuppen', v_ba, 1) RETURNING id INTO v_bt;
    r := immo_payment_suggest(v_bt);
    PERFORM pg_temp.eq('93d.2 pacht_schuppen', (r -> 'best' ->> 'contract_id')::integer, v_cs);
    PERFORM pg_temp.eq('93d.2 pacht_nicht_ueberzahlt', (r -> 'best' -> 'flags') ? 'overpaid', false);
    PERFORM pg_temp.eq('93d.2 pacht_nicht_teilzahlung', (r -> 'best' -> 'flags') ? 'partial', false);
    PERFORM pg_temp.eq('93d.2 pacht_eindeutig', COALESCE((r -> 'best' ->> 'ambiguous')::boolean, false), false);
    PERFORM pg_temp.eq('93d.2 pacht_trifft_soll', (SELECT count(*)::integer FROM jsonb_array_elements(r -> 'best' -> 'plan' -> 'lines') l WHERE (l ->> 'charge_id') IS NOT NULL), 1);
    PERFORM pg_temp.eq('93d.2 reihenfolge_nach_vertrauen', (r -> 'suggestions' -> 0 ->> 'confidence')::numeric >= (r -> 'suggestions' -> 1 ->> 'confidence')::numeric, true);

    -- Umlaute fehlen im Kontoauszug
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, purpose, local_bank_account_id, currency_id)
    VALUES (DATE '2026-01-04', DATE '2026-01-04', 520, 'JORG MULLER', 'Miete', v_ba, 1) RETURNING id INTO v_bt;
    r := immo_payment_suggest(v_bt);
    PERFORM pg_temp.eq('93d.2 ohne_umlaute', (r -> 'best' ->> 'contract_id')::integer, v_c2);
    -- 93d.7 Dezember und Januar sind offen: 520 = Kaltmiete 430 + Betriebskosten 90 des laufenden Monats, ohne Hinweis
    PERFORM pg_temp.eq('93d.7 miete_laufender_monat', (SELECT count(*)::integer FROM jsonb_array_elements(r -> 'best' -> 'plan' -> 'lines') l WHERE l ->> 'period_from' = '2026-01-01' AND l ->> 'kind' IN ('rent', 'nk_advance')), 2);
    PERFORM pg_temp.eq('93d.7 miete_nur_zwei_zeilen', jsonb_array_length(r -> 'best' -> 'plan' -> 'lines'), 2);
    PERFORM pg_temp.eq('93d.7 miete_ohne_hinweis', r -> 'best' -> 'flags', '[]'::jsonb);
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, purpose, local_bank_account_id, currency_id)
    VALUES (DATE '2025-12-30', DATE '2025-12-30', 45, 'Jörg Müller', 'Abschlag Strom', v_ba, 1) RETURNING id INTO v_bt;
    r := immo_payment_suggest(v_bt);
    PERFORM pg_temp.eq('93d.7 strom_vertrag', (r -> 'best' ->> 'contract_id')::integer, v_c2);
    PERFORM pg_temp.eq('93d.7 strom_art', r -> 'best' -> 'plan' -> 'lines' -> 0 ->> 'kind', 'utility_advance');
    PERFORM pg_temp.eq('93d.7 strom_monat', r -> 'best' -> 'plan' -> 'lines' -> 0 ->> 'period_from', '2026-01-01');
    PERFORM pg_temp.eq('93d.7 strom_ohne_hinweis', r -> 'best' -> 'flags', '[]'::jsonb);
    -- § 366 Abs. 2 bleibt: 90 ohne Bestimmung gleicht nur zufällig den Betriebskosten und wird nicht auf sie allein gelegt
    r := immo_payment_plan(v_c2, 90, DATE '2026-01-04', 'Zahlung');
    PERFORM pg_temp.eq('93d.7 kein_zufallstreffer', (r ->> 'fit')::boolean, false);
    r := immo_payment_plan(v_c2, 2250, DATE '2026-01-04', 'Kaution Wohnung');
    PERFORM pg_temp.eq('93d.7 kaution_kein_abbruch', r -> 'designation' -> 'kinds', '["deposit"]'::jsonb);
    r := immo_payment_plan(v_c2, 120, DATE '2026-01-04', 'Betriebskosten Nachzahlung 2024');
    PERFORM pg_temp.eq('93d.7 nachzahlung_kein_abbruch', r -> 'designation' -> 'kinds', '["settlement_result"]'::jsonb);

    -- 93d.3 Zahlung durch Dritte, Mietername im Zweck
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, purpose, local_bank_account_id, currency_id)
    VALUES (DATE '2026-01-05', DATE '2026-01-05', 333, 'LANDKREIS MUSTERLAND', 'MIETE TESTER, PAULA 01/2026', v_ba, 1) RETURNING id INTO v_bt;
    r := immo_payment_suggest(v_bt);
    PERFORM pg_temp.eq('93d.3 name_im_zweck', (r -> 'best' ->> 'contract_id')::integer, v_c3);
    PERFORM pg_temp.eq('93d.3 nicht_sicher_ohne_bestaetigung', (r -> 'best' ->> 'safe')::boolean, false);

    -- 93d.4 Pächter wie Mieter, Eigentümer nie
    UPDATE contract_parties_immo SET role_type_code = 'lessee' WHERE contract_id = v_c3 AND role_type_code = 'tenant';
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, purpose, local_bank_account_id, currency_id)
    VALUES (DATE '2026-01-06', DATE '2026-01-06', 333, 'Paula Tester', 'Pacht', v_ba, 1) RETURNING id INTO v_bt;
    r := immo_payment_suggest(v_bt);
    PERFORM pg_temp.eq('93d.4 paechter', (r -> 'best' ->> 'contract_id')::integer, v_c3);
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, purpose, local_bank_account_id, currency_id)
    VALUES (DATE '2026-01-06', DATE '2026-01-06', 1234.56, 'Muster Verwaltung Erkennung', 'Umbuchung', v_ba, 1) RETURNING id INTO v_bt;
    r := immo_payment_suggest(v_bt);
    PERFORM pg_temp.eq('93d.4 eigentuemer_kein_vorschlag', jsonb_array_length(r -> 'suggestions'), 0);

    -- 93d.5 Strom ohne Position
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, purpose, local_bank_account_id, currency_id)
    VALUES (DATE '2026-01-07', DATE '2026-01-07', 45, 'Paula Tester', 'Strom Januar', v_ba, 1) RETURNING id INTO v_bt;
    r := immo_payment_suggest(v_bt);
    PERFORM pg_temp.eq('93d.5 vertrag', (r -> 'best' ->> 'contract_id')::integer, v_c3);
    PERFORM pg_temp.eq('93d.5 position_fehlt', (r -> 'best' -> 'flags') ? 'no_position_electricity', true);
    PERFORM pg_temp.eq('93d.5 nicht_sicher', (r -> 'best' ->> 'safe')::boolean, false);

    -- 93d.6 fremder Zahler
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, purpose, local_bank_account_id, currency_id)
    VALUES (DATE '2026-01-08', DATE '2026-01-08', 87.65, 'Stadtwerke Musterstadt GmbH', 'Erstattung Abschlag', v_ba, 1) RETURNING id INTO v_bt;
    r := immo_payment_suggest(v_bt);
    PERFORM pg_temp.eq('93d.6 kein_vorschlag', jsonb_array_length(r -> 'suggestions'), 0);

    RAISE NOTICE 'OK 93d Bank-Eingang Erkennung';
END $$;
ROLLBACK;
