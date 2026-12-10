-- 93c-bank-eingang-konto.sql: Bankkonto des ERP mit dem Eigentümer verknüpfen, damit seine Umsätze im Bank-Eingang erscheinen (neutrale Fantasiedaten).
--  93c.1 Ohne Verknüpfung: Bank-Eingang des Eigentümers leer; das Konto mit gleicher IBAN wird als Vorschlag gemeldet
--  93c.2 Verknüpfen: rückwirkend ab Beginn der Bankverbindung, Bankverbindung erhält den Verweis, zweiter Aufruf legt nichts doppelt an
--  93c.3 Umsatz erscheint, wird der Miete zugeordnet und gebucht; Zähler der Kontoleiste stimmen
--  93c.4 Lösen: mit gebuchter Zahlung beendet statt entfernt, ohne Zahlung entfernt; Fehlerfälle als Fachfehler
--  93c.5 Umsatz aus einem Monat ohne Soll: Sollstellungen werden nachgeholt, der Vorschlag trifft danach die Miete statt Überzahlung
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.eq(p_name text, p_is anyelement, p_should anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_is IS DISTINCT FROM p_should THEN RAISE EXCEPTION 'FAIL % : ist % soll %', p_name, p_is, p_should; END IF;
END $f$;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN EXECUTE p_sql; EXCEPTION WHEN OTHERS THEN
        IF position(p_fragment IN SQLERRM) = 0 THEN RAISE EXCEPTION 'falsche Meldung: % (erwartet %)', SQLERRM, p_fragment; END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'kein Fehler, erwartet %', p_fragment;
END $f$;
DO $$
DECLARE
    v jsonb; r jsonb; v_owner integer; v_c1 integer; v_ba integer; v_ba2 integer; v_l integer; v_l2 integer; v_bt integer; v_old integer; v_pb integer;
BEGIN
    PERFORM set_config('oserp.employee_id', '1119', true);
    DELETE FROM user_scopes_immo;
    v := immo_setup_building($j${"tag":"T93C","effective_from":"2024-01-01",
 "owner":{"name":"Muster Verwaltung Bank","code":"T93C-OWN"},
 "bank_accounts":[{"purpose_code":"rent_collection","iban":"DE00 0000 0000 0000 0000 00","bank_name":"Musterbank","account_holder":"Muster Verwaltung Bank"}],
 "plot":{"name":"Grundstück Beispielweg 94","street":"Beispielweg 94","city":"Musterstadt","parcels":[{"parcel_no":"94/1","area_m2":400}]},
 "building":{"code":"T93C-H1","name":"Haus Beispielweg 94","building_type_code":"apartment_building","street":"Beispielweg 94","city":"Musterstadt","year_built":1995,
  "units":[
   {"ref":"W1","name":"Wohnung 1","unit_no":"1","unit_type_code":"apartment","living_area":60,"billing_area":60,"persons":2,
    "lease":{"contract_no":"T93C-MV-1","valid_from":"2024-01-01","rent_net":500,"tenants":[{"name":"Mieter Bankeingang"}],"prepayments":[{"settlement_kind":"operating_costs","amount":100}]}}
  ]
 }}$j$::jsonb);
    IF (v ->> 'ok') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Setup: %', v; END IF;
    v_owner := (v -> 'ids' ->> 'owner_id')::integer;
    v_c1 := (v -> 'ids' #>> '{contracts,W1}')::integer;
    SELECT b.id INTO v_pb FROM party_bank_accounts_immo b JOIN owners_immo o ON o.party_id = b.party_id WHERE o.id = v_owner;
    PERFORM pg_temp.eq('93c.0 bankverbindung', v_pb IS NOT NULL, true);

    -- je Sachkonto gibt es höchstens ein Bankkonto: das vorhandene Konto zum Sachkonto 12 bekommt die Test-IBAN, das zweite ein freies Sachkonto
    UPDATE bank_accounts SET name = 'Mietkonto Test', iban = 'DE00 0000 0000 0000 0000 00', bank = 'Musterbank', bank_code = '12030000', reconciliation_starting_balance = NULL, obsolete = false
     WHERE id = (SELECT id FROM bank_accounts WHERE chart_id = 12 ORDER BY id LIMIT 1) RETURNING id INTO v_ba;
    DELETE FROM bank_transactions WHERE local_bank_account_id = v_ba;
    INSERT INTO bank_accounts (name, iban, bic, bank, bank_code, chart_id, sortkey)
    VALUES ('Anderes Konto Test', NULL, NULL, 'Musterbank', '12030000', (SELECT c.id FROM chart c WHERE c.id NOT IN (SELECT chart_id FROM bank_accounts) ORDER BY c.id LIMIT 1), 9302) RETURNING id INTO v_ba2;
    PERFORM immo_charges_generate(DATE '2026-01-01', DATE '2026-01-31', NULL, NULL, v_c1, false, NULL, false, true);
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, remote_account_number, purpose, local_bank_account_id, currency_id)
    VALUES (DATE '2026-01-03', DATE '2026-01-03', 600, 'Mieter Bankeingang', 'DE' || '9' || lpad('', 19, '0'), 'Miete Januar 2026', v_ba, 1) RETURNING id INTO v_bt;

    -- 93c.1 ohne Verknüpfung
    r := immo_api_payment_inbox(jsonb_build_object('owner_id', v_owner));
    PERFORM pg_temp.eq('93c.1 eingang_leer', (r ->> 'count')::integer, 0);
    r := immo_api_bank_accounts_get(jsonb_build_object('owner_id', v_owner));
    PERFORM pg_temp.eq('93c.1 nichts_verknuepft', jsonb_array_length(r -> 'linked'), 0);
    PERFORM pg_temp.eq('93c.1 vorschlag_zuerst', (r -> 'available' -> 0 ->> 'id')::integer, v_ba);
    PERFORM pg_temp.eq('93c.1 vorschlag', (r -> 'available' -> 0 ->> 'suggested')::boolean, true);
    PERFORM pg_temp.eq('93c.1 vorschlag_zweck', r -> 'available' -> 0 ->> 'suggested_purpose_code', 'rent_collection');
    PERFORM pg_temp.eq('93c.1 anderes_ohne_vorschlag', (SELECT (a ->> 'suggested')::boolean FROM jsonb_array_elements(r -> 'available') a WHERE (a ->> 'id')::integer = v_ba2), false);
    PERFORM pg_temp.eq('93c.1 zwecke', jsonb_array_length(r -> 'purposes') > 0, true);

    -- 93c.2 verknüpfen
    r := immo_api_bank_account_link(jsonb_build_object('owner_id', v_owner, 'bank_account_id', v_ba));
    v_l := (r ->> 'ledger_bank_account_id')::integer;
    PERFORM pg_temp.eq('93c.2 zweck', r ->> 'purpose_code', 'rent_collection');
    PERFORM pg_temp.eq('93c.2 rueckwirkend', (r ->> 'valid_from')::date, DATE '2024-01-01');
    PERFORM pg_temp.eq('93c.2 verweis', (SELECT erp_bank_account_id FROM party_bank_accounts_immo WHERE id = v_pb), v_ba);
    PERFORM pg_temp.eq('93c.2 standard', (SELECT is_default FROM ledger_bank_accounts_immo WHERE id = v_l), true);
    r := immo_api_bank_account_link(jsonb_build_object('owner_id', v_owner, 'bank_account_id', v_ba));
    PERFORM pg_temp.eq('93c.2 nicht_doppelt', (r ->> 'ledger_bank_account_id')::integer, v_l);
    PERFORM pg_temp.eq('93c.2 eine_zeile', (SELECT count(*)::integer FROM ledger_bank_accounts_immo WHERE owner_id = v_owner), 1);
    r := immo_api_bank_account_link(jsonb_build_object('owner_id', v_owner, 'bank_account_id', v_ba2, 'purpose_code', 'deposit', 'use_for_matching', false));
    v_l2 := (r ->> 'ledger_bank_account_id')::integer;
    PERFORM pg_temp.eq('93c.2 ohne_bankverbindung_ab_2000', (r ->> 'valid_from')::date, DATE '2000-01-01');

    -- 93c.3 Umsatz erscheint und wird gebucht
    r := immo_api_bank_accounts_get(jsonb_build_object('owner_id', v_owner));
    PERFORM pg_temp.eq('93c.3 zwei_verknuepft', jsonb_array_length(r -> 'linked'), 2);
    PERFORM pg_temp.eq('93c.3 offen', (r -> 'linked' -> 0 ->> 'open_count')::integer, 1);
    PERFORM pg_temp.eq('93c.3 umsaetze', (r -> 'linked' -> 0 ->> 'transaction_count')::integer, 1);
    PERFORM pg_temp.eq('93c.3 stand', (r -> 'linked' -> 0 ->> 'balance')::numeric, 600::numeric);
    PERFORM pg_temp.eq('93c.3 zweckname', r -> 'linked' -> 0 ->> 'purpose_name', (SELECT name FROM bank_account_purposes_immo WHERE code = 'rent_collection'));
    PERFORM pg_temp.eq('93c.3 kein_zugang', r -> 'linked' -> 0 -> 'fints_id', 'null'::jsonb);
    PERFORM pg_temp.eq('93c.3 verknuepftes_nicht_mehr_frei', (SELECT count(*)::integer FROM jsonb_array_elements(r -> 'available') a WHERE (a ->> 'id')::integer IN (v_ba, v_ba2)), 0);
    -- neueste zuerst, Zeitraumfilter, total zählt über limit hinaus
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, purpose, local_bank_account_id, currency_id)
    VALUES (DATE '2025-11-20', DATE '2025-11-20', 12.34, 'Unbekannt Alt', 'ohne Bezug', v_ba, 1) RETURNING id INTO v_old;
    r := immo_api_payment_inbox(jsonb_build_object('owner_id', v_owner, 'refresh', true));
    PERFORM pg_temp.eq('93c.3 zwei_offen', (r ->> 'count')::integer, 2);
    PERFORM pg_temp.eq('93c.3 neueste_zuerst', (r -> 'items' -> 0 ->> 'bank_transaction_id')::integer, v_bt);
    PERFORM pg_temp.eq('93c.3 aelteste_zuletzt', (r -> 'items' -> 1 ->> 'bank_transaction_id')::integer, v_old);
    r := immo_api_payment_inbox(jsonb_build_object('owner_id', v_owner, 'limit', 1));
    PERFORM pg_temp.eq('93c.3 limit_nimmt_neuesten', (r -> 'items' -> 0 ->> 'bank_transaction_id')::integer, v_bt);
    PERFORM pg_temp.eq('93c.3 total_ueber_limit', (r ->> 'total')::integer, 2);
    r := immo_api_payment_inbox(jsonb_build_object('owner_id', v_owner, 'from', '2025-11-01', 'to', '2025-11-30'));
    PERFORM pg_temp.eq('93c.3 zeitraum', (r -> 'items' -> 0 ->> 'bank_transaction_id')::integer, v_old);
    PERFORM pg_temp.eq('93c.3 zeitraum_total', (r ->> 'total')::integer, 1);
    DELETE FROM payment_suggestions_immo WHERE bank_transaction_id = v_old;
    DELETE FROM bank_transactions WHERE id = v_old;
    r := immo_api_payment_inbox(jsonb_build_object('owner_id', v_owner, 'refresh', true));
    PERFORM pg_temp.eq('93c.3 eingang', (r ->> 'count')::integer, 1);
    PERFORM pg_temp.eq('93c.3 vertrag', (r -> 'items' -> 0 -> 'best' ->> 'contract_id')::integer, v_c1);
    r := immo_api_payment_book(jsonb_build_object('suggestion_id', (r -> 'items' -> 0 -> 'best' ->> 'suggestion_id')::bigint));
    PERFORM pg_temp.eq('93c.3 gebucht', (SELECT count(*)::integer FROM payments_immo WHERE bank_transaction_id = v_bt AND status_code <> 'reversed'), 1);
    PERFORM pg_temp.eq('93c.3 soll_ausgeglichen', (SELECT sum(gross_amount - COALESCE(allocated_amount, 0)) FROM charges_immo WHERE contract_id = v_c1 AND period_from = DATE '2026-01-01'), 0::numeric);
    r := immo_api_bank_accounts_get(jsonb_build_object('owner_id', v_owner));
    PERFORM pg_temp.eq('93c.3 offen_danach', (r -> 'linked' -> 0 ->> 'open_count')::integer, 0);

    -- 93c.5 Umsatz aus einem Monat ohne Soll: erst Überzahlung, nach dem Nachholen der Sollstellungen die Miete dieses Monats
    INSERT INTO bank_transactions (transdate, valutadate, amount, remote_name, remote_account_number, purpose, local_bank_account_id, currency_id)
    VALUES (DATE '2025-10-02', DATE '2025-10-02', 600, 'Mieter Bankeingang', 'DE' || '9' || lpad('', 19, '0'), 'Miete', v_ba, 1) RETURNING id INTO v_old;
    r := immo_api_payment_inbox(jsonb_build_object('owner_id', v_owner, 'refresh', true));
    PERFORM pg_temp.eq('93c.5 vorher_ueberzahlung', r -> 'items' -> 0 -> 'best' -> 'flags' ? 'overpaid', true);
    r := immo_api_charges_backfill(jsonb_build_object('owner_id', v_owner));
    PERFORM pg_temp.eq('93c.5 ab_monat_des_umsatzes', (r ->> 'from')::date, DATE '2025-10-01');
    PERFORM pg_temp.eq('93c.5 nachgeholt', (r ->> 'created')::integer > 0, true);
    PERFORM pg_temp.eq('93c.5 keine_fehler', jsonb_array_length(r -> 'errors'), 0);
    PERFORM pg_temp.eq('93c.5 soll_oktober', (SELECT sum(gross_amount) FROM charges_immo WHERE contract_id = v_c1 AND period_from = DATE '2025-10-01'), 600::numeric);
    PERFORM pg_temp.eq('93c.5 januar_nicht_doppelt', (SELECT sum(gross_amount) FROM charges_immo WHERE contract_id = v_c1 AND period_from = DATE '2026-01-01' AND cancelled_at IS NULL), 600::numeric);
    PERFORM pg_temp.eq('93c.5 vorschlag_verworfen', (SELECT count(*)::integer FROM payment_suggestions_immo WHERE bank_transaction_id = v_old AND status_code = 'open'), 0);
    r := immo_api_payment_inbox(jsonb_build_object('owner_id', v_owner));
    PERFORM pg_temp.eq('93c.5 nachher_keine_ueberzahlung', r -> 'items' -> 0 -> 'best' -> 'flags' ? 'overpaid', false);
    PERFORM pg_temp.eq('93c.5 nachher_oktober', (SELECT min(l ->> 'period_from') FROM jsonb_array_elements(r -> 'items' -> 0 -> 'best' -> 'plan' -> 'lines') l WHERE l ->> 'charge_id' IS NOT NULL), '2025-10-01');
    r := immo_api_charges_backfill(jsonb_build_object('owner_id', v_owner));
    PERFORM pg_temp.eq('93c.5 zweiter_lauf_nichts', (r ->> 'created')::integer, 0);
    DELETE FROM payment_suggestions_immo WHERE bank_transaction_id = v_old;
    DELETE FROM bank_transactions WHERE id = v_old;

    -- 93c.4 lösen
    r := immo_api_bank_account_unlink(jsonb_build_object('owner_id', v_owner, 'ledger_bank_account_id', v_l2));
    PERFORM pg_temp.eq('93c.4 entfernt', (r ->> 'removed')::boolean, true);
    PERFORM pg_temp.eq('93c.4 zeile_weg', (SELECT count(*)::integer FROM ledger_bank_accounts_immo WHERE id = v_l2), 0);
    r := immo_api_bank_account_unlink(jsonb_build_object('owner_id', v_owner, 'ledger_bank_account_id', v_l));
    PERFORM pg_temp.eq('93c.4 beendet', (r ->> 'ended')::boolean, true);
    PERFORM pg_temp.eq('93c.4 zeile_bleibt', (SELECT use_for_matching FROM ledger_bank_accounts_immo WHERE id = v_l), false);
    PERFORM pg_temp.eq('93c.4 verweis_geloest', (SELECT erp_bank_account_id FROM party_bank_accounts_immo WHERE id = v_pb), NULL::integer);
    r := immo_api_bank_accounts_get(jsonb_build_object('owner_id', v_owner));
    PERFORM pg_temp.eq('93c.4 nichts_mehr_verknuepft', jsonb_array_length(r -> 'linked'), 0);
    PERFORM pg_temp.expect_fail(format('SELECT immo_api_bank_account_link(%L::jsonb)', jsonb_build_object('owner_id', v_owner)), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail(format('SELECT immo_api_bank_account_link(%L::jsonb)', jsonb_build_object('owner_id', v_owner, 'bank_account_id', -5)), 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail(format('SELECT immo_api_bank_account_link(%L::jsonb)', jsonb_build_object('owner_id', v_owner, 'bank_account_id', v_ba, 'purpose_code', 'gibtsnicht')), 'IMMO_PARAM');
    PERFORM pg_temp.expect_fail(format('SELECT immo_api_bank_account_unlink(%L::jsonb)', jsonb_build_object('owner_id', v_owner, 'ledger_bank_account_id', -5)), 'IMMO_NOT_FOUND');
    PERFORM pg_temp.expect_fail('SELECT immo_api_bank_accounts_get(''{}''::jsonb)', 'IMMO_PARAM');
    RAISE NOTICE 'OK 93c bank-eingang-konto';
END $$;
ROLLBACK;
