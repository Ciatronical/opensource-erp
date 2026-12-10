-- p9f-bank-accounts.sql: Bankkonten des Eigentümers für den Bank-Eingang. Ein Bankkonto des ERP (bank_accounts) wird mit dem Eigentümer verknüpft
-- (ledger_bank_accounts_immo); erst dann erscheinen seine Umsätze im Bank-Eingang (immo_p3_open_transactions). Den Abruf der Umsätze (FinTS) erledigt
-- das Banking-Modul des ERP; hier steht nur, was die Oberfläche dafür je Konto wissen muss (Zugang eingerichtet, letzter Abruf, offene Umsätze).
-- Wird nach p9e geladen.

-- ---------------------------------------------------------------------------------------------------------------------
-- Angaben des Banking-Moduls je Bankkonto: {<bank_account_id>: {fints_id, last_sync, has_saved_pin}}
-- Die Tabellen bank_account_fints und defaults_oserp gehören zum ERP, nicht zur Hausverwaltung; fehlen sie, bleibt das Ergebnis leer.
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p9f_banking_info() RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_res jsonb := '{}'::jsonb;
    v_pin text := 'false';
BEGIN
    IF to_regclass('bank_account_fints') IS NULL THEN RETURN v_res; END IF;
    IF to_regclass('defaults_oserp') IS NOT NULL THEN
        v_pin := 'EXISTS (SELECT 1 FROM defaults_oserp d WHERE d.key = ''fints_pin_'' || f.bank_account_id)';
    END IF;
    EXECUTE 'SELECT COALESCE(jsonb_object_agg(f.bank_account_id::text, jsonb_build_object(''fints_id'', f.id, ''last_sync'', f.last_sync, ''has_saved_pin'', ' || v_pin || ')), ''{}''::jsonb)
               FROM bank_account_fints f' INTO v_res;
    RETURN v_res;
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Bankkonten eines Eigentümers: verknüpfte Konten (mit Stand des Abrufs und der offenen Umsätze) und Konten des ERP, die sich verknüpfen lassen.
-- Ein Konto des ERP mit der IBAN einer Bankverbindung des Eigentümers wird als Vorschlag gekennzeichnet (suggested, suggested_purpose_code).
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_bank_accounts_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_owner  integer;
    v_party  integer;
    v_info   jsonb;
    v_linked jsonb;
    v_avail  jsonb;
BEGIN
    PERFORM immo_api_check('payment.read', p);
    v_owner := immo_p3_require_owner(p);
    SELECT party_id INTO v_party FROM owners_immo WHERE id = v_owner;
    v_info := immo_p9f_banking_info();

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'ledger_bank_account_id', l.id, 'id', ba.id, 'bank_account_id', ba.id, 'name', ba.name, 'bank', ba.bank, 'iban', ba.iban, 'bic', ba.bic, 'bank_code', ba.bank_code,
               'purpose_code', l.purpose_code, 'purpose_name', pu.name, 'is_default', COALESCE(l.is_default, false), 'use_for_matching', COALESCE(l.use_for_matching, true),
               'valid_from', l.valid_from, 'valid_to', l.valid_to,
               'fints_id', v_info -> ba.id::text -> 'fints_id', 'last_sync', v_info -> ba.id::text -> 'last_sync',
               'has_saved_pin', COALESCE((v_info -> ba.id::text ->> 'has_saved_pin')::boolean, false),
               'transaction_count', (SELECT count(*) FROM bank_transactions bt WHERE bt.local_bank_account_id = ba.id),
               'last_transdate', (SELECT max(bt.transdate) FROM bank_transactions bt WHERE bt.local_bank_account_id = ba.id),
               'open_count', (SELECT count(*) FROM immo_p3_open_transactions(v_owner, ba.id, NULL, NULL, 100000)),
               'balance', COALESCE(ba.reconciliation_starting_balance, 0) + COALESCE((SELECT sum(bt.amount) FROM bank_transactions bt WHERE bt.local_bank_account_id = ba.id), 0)
           ) ORDER BY COALESCE(l.is_default, false) DESC, l.id), '[]'::jsonb)
      INTO v_linked
      FROM ledger_bank_accounts_immo l
      JOIN bank_accounts ba ON ba.id = l.bank_account_id
      LEFT JOIN bank_account_purposes_immo pu ON pu.code = l.purpose_code
     WHERE l.owner_id = v_owner AND (l.valid_to IS NULL OR l.valid_to >= CURRENT_DATE);

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', ba.id, 'bank_account_id', ba.id, 'name', ba.name, 'bank', ba.bank, 'iban', ba.iban, 'bank_code', ba.bank_code,
               'fints_id', v_info -> ba.id::text -> 'fints_id',
               'suggested', pb.id IS NOT NULL, 'suggested_purpose_code', pb.purpose_code, 'party_bank_account_id', pb.id
           ) ORDER BY (pb.id IS NOT NULL) DESC, ba.name, ba.id), '[]'::jsonb)
      INTO v_avail
      FROM bank_accounts ba
      LEFT JOIN LATERAL (SELECT b.id, b.purpose_code FROM party_bank_accounts_immo b
                          WHERE b.party_id = v_party AND immo_p3_norm_iban(b.iban) = immo_p3_norm_iban(ba.iban) AND (b.valid_to IS NULL OR b.valid_to >= CURRENT_DATE)
                          ORDER BY (b.purpose_code = 'rent_collection') DESC, b.id LIMIT 1) pb ON true
     WHERE NOT COALESCE(ba.obsolete, false)
       AND NOT EXISTS (SELECT 1 FROM ledger_bank_accounts_immo l WHERE l.owner_id = v_owner AND l.bank_account_id = ba.id AND (l.valid_to IS NULL OR l.valid_to >= CURRENT_DATE));

    RETURN immo_ok(jsonb_build_object('owner_id', v_owner, 'linked', v_linked, 'available', v_avail,
                                      'purposes', (SELECT COALESCE(jsonb_agg(jsonb_build_object('code', code, 'name', name) ORDER BY code), '[]'::jsonb) FROM bank_account_purposes_immo)));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Bankkonto des ERP mit dem Eigentümer verknüpfen {owner_id, bank_account_id, purpose_code?, use_for_matching?, is_default?, valid_from?}
-- Die Verknüpfung gilt rückwirkend, damit auch ältere Umsätze dem Eigentümer zugeordnet werden können: ab dem Beginn der passenden Bankverbindung
-- des Eigentümers (gleiche IBAN), sonst ab dem 01.01.2000. Die Bankverbindung des Eigentümers erhält den Verweis auf das Konto des ERP.
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_bank_account_link(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_owner integer;
    v_party integer;
    v_ba    integer := immo_pj_int(p, 'bank_account_id');
    v_pur   text := COALESCE(immo_pj_text(p, 'purpose_code'), 'rent_collection');
    v_iban  text;
    v_pb    party_bank_accounts_immo%ROWTYPE;
    v_from  date;
    v_id    integer;
BEGIN
    PERFORM immo_api_check('payment.book', p);
    v_owner := immo_p3_require_owner(p);
    IF v_ba IS NULL THEN PERFORM immo_raise('param', 'Das Bankkonto (bank_account_id) ist Pflicht', jsonb_build_object('field', 'bank_account_id')); END IF;
    SELECT ba.iban INTO v_iban FROM bank_accounts ba WHERE ba.id = v_ba AND NOT COALESCE(ba.obsolete, false);
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Bankkonto nicht gefunden', jsonb_build_object('bank_account_id', v_ba)); END IF;
    IF NOT EXISTS (SELECT 1 FROM bank_account_purposes_immo WHERE code = v_pur) THEN
        PERFORM immo_raise('param', 'Unbekannter Zweck der Bankverbindung', jsonb_build_object('purpose_code', v_pur));
    END IF;
    SELECT party_id INTO v_party FROM owners_immo WHERE id = v_owner;
    SELECT b.* INTO v_pb FROM party_bank_accounts_immo b
     WHERE b.party_id = v_party AND immo_p3_norm_iban(b.iban) = immo_p3_norm_iban(v_iban) AND (b.valid_to IS NULL OR b.valid_to >= CURRENT_DATE)
     ORDER BY (b.purpose_code = v_pur) DESC, b.id LIMIT 1;
    v_from := COALESCE(immo_pj_date(p, 'valid_from'), v_pb.valid_from, DATE '2000-01-01');

    SELECT l.id INTO v_id FROM ledger_bank_accounts_immo l
     WHERE l.owner_id = v_owner AND l.bank_account_id = v_ba AND l.purpose_code = v_pur AND (l.valid_to IS NULL OR l.valid_to >= CURRENT_DATE)
     ORDER BY l.id LIMIT 1;
    IF v_id IS NULL THEN
        INSERT INTO ledger_bank_accounts_immo (owner_id, purpose_code, bank_account_id, party_bank_account_id, is_default, use_for_matching, valid_from, created_by)
        VALUES (v_owner, v_pur, v_ba, v_pb.id,
                COALESCE(immo_pj_bool(p, 'is_default', NULL), NOT EXISTS (SELECT 1 FROM ledger_bank_accounts_immo x WHERE x.owner_id = v_owner AND x.purpose_code = v_pur AND x.valid_to IS NULL)),
                immo_pj_bool(p, 'use_for_matching', true), v_from, immo_current_employee())
        RETURNING id INTO v_id;
    ELSE
        UPDATE ledger_bank_accounts_immo
           SET use_for_matching = COALESCE(immo_pj_bool(p, 'use_for_matching', NULL), use_for_matching), is_default = COALESCE(immo_pj_bool(p, 'is_default', NULL), is_default),
               valid_from = LEAST(valid_from, v_from), valid_to = NULL, party_bank_account_id = COALESCE(party_bank_account_id, v_pb.id),
               updated_at = now(), updated_by = immo_current_employee()
         WHERE id = v_id;
    END IF;
    IF v_pb.id IS NOT NULL AND v_pb.erp_bank_account_id IS NULL THEN
        UPDATE party_bank_accounts_immo SET erp_bank_account_id = v_ba, updated_at = now(), updated_by = immo_current_employee() WHERE id = v_pb.id;
    END IF;
    RETURN immo_ok(jsonb_build_object('ledger_bank_account_id', v_id, 'bank_account_id', v_ba, 'purpose_code', v_pur, 'valid_from', v_from, 'party_bank_account_id', v_pb.id));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Verknüpfung lösen {owner_id, ledger_bank_account_id}: ohne gebuchte Zahlungen über dieses Konto wird die Zeile entfernt, sonst beendet
-- (gebuchte Zahlungen behalten ihren Nachweis; neue Umsätze des Kontos erscheinen nicht mehr im Bank-Eingang).
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_api_bank_account_unlink(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_owner integer;
    l       ledger_bank_accounts_immo%ROWTYPE;
    v_used  boolean;
BEGIN
    PERFORM immo_api_check('payment.book', p);
    v_owner := immo_p3_require_owner(p);
    SELECT * INTO l FROM ledger_bank_accounts_immo WHERE id = immo_pj_int(p, 'ledger_bank_account_id') AND owner_id = v_owner;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Verknüpfung nicht gefunden', jsonb_build_object('ledger_bank_account_id', immo_pj_int(p, 'ledger_bank_account_id'))); END IF;
    v_used := EXISTS (SELECT 1 FROM payments_immo pay JOIN bank_transactions bt ON bt.id = pay.bank_transaction_id JOIN contracts_immo c ON c.id = pay.contract_id
                       WHERE bt.local_bank_account_id = l.bank_account_id AND c.owner_id = v_owner);
    IF v_used THEN
        UPDATE ledger_bank_accounts_immo SET valid_to = GREATEST(valid_from, CURRENT_DATE - 1), use_for_matching = false, updated_at = now(), updated_by = immo_current_employee() WHERE id = l.id;
    ELSE
        DELETE FROM ledger_bank_accounts_immo WHERE id = l.id;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM ledger_bank_accounts_immo x WHERE x.bank_account_id = l.bank_account_id AND x.party_bank_account_id = l.party_bank_account_id AND x.valid_to IS NULL) THEN
        UPDATE party_bank_accounts_immo SET erp_bank_account_id = NULL, updated_at = now(), updated_by = immo_current_employee()
         WHERE id = l.party_bank_account_id AND erp_bank_account_id = l.bank_account_id;
    END IF;
    RETURN immo_ok(jsonb_build_object('ledger_bank_account_id', l.id, 'removed', NOT v_used, 'ended', v_used));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Sollstellungen rückwirkend bis zum ältesten offenen Bankumsatz
-- Der Tagesabgleich stellt nur den laufenden Monat ins Soll. Reichen die abgerufenen Umsätze weiter zurück, träfe eine Miete aus einem
-- früheren Monat auf kein Soll und würde als Überzahlung (Guthaben) vorgeschlagen. Deshalb: je Vertrag des Eigentümers, der im Zeitraum
-- vom Monat des ältesten offenen Umsatzes bis zum laufenden Monat gilt und für seinen ersten Monat darin noch keine Sollstellung hat,
-- die Sollstellungen nachholen (immo_charges_generate ist wiederholbar und legt nichts doppelt an). Offene Vorschläge der betroffenen
-- Umsätze werden verworfen, damit der Bank-Eingang sie mit dem neuen Soll neu berechnet (abgelehnte bleiben, sie tragen das Gelernte).
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_charges_backfill_for_bank(p_owner_id integer, p_employee_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_first     date;
    v_last      date := (date_trunc('month', CURRENT_DATE) + interval '1 month - 1 day')::date;
    c           record;
    v_from      date;
    v_res       jsonb;
    v_created   integer := 0;
    v_contracts integer := 0;
    v_errors    jsonb := '[]'::jsonb;
    v_dropped   integer := 0;
BEGIN
    IF p_owner_id IS NULL THEN PERFORM immo_raise('param', 'Der Eigentümer (owner_id) ist Pflicht'); END IF;
    SELECT date_trunc('month', min(bt.transdate))::date INTO v_first
      FROM immo_p3_open_transactions(p_owner_id, NULL, NULL, NULL, 1000000) o JOIN bank_transactions bt ON bt.id = o.id;
    IF v_first IS NULL THEN RETURN jsonb_build_object('from', NULL, 'to', v_last, 'contracts', 0, 'created', 0, 'suggestions_dropped', 0, 'errors', v_errors); END IF;
    FOR c IN
        SELECT ct.id, ct.valid_from FROM contracts_immo ct
         WHERE ct.owner_id = p_owner_id AND ct.status_code NOT IN ('draft', 'offered', 'cancelled')
           AND ct.valid_from <= v_last AND (ct.valid_to IS NULL OR ct.valid_to >= v_first)
         ORDER BY ct.id
    LOOP
        v_from := GREATEST(v_first, date_trunc('month', c.valid_from)::date);
        CONTINUE WHEN EXISTS (SELECT 1 FROM charges_immo ch WHERE ch.contract_id = c.id AND ch.period_from < (v_from + interval '1 month')::date AND ch.period_to >= v_from);
        BEGIN
            v_res := immo_charges_generate(v_from, v_last, NULL, NULL, c.id, false, p_employee_id, false, true);
            IF COALESCE((v_res ->> 'created')::integer, 0) > 0 THEN
                v_created := v_created + (v_res ->> 'created')::integer;
                v_contracts := v_contracts + 1;
            END IF;
        EXCEPTION WHEN OTHERS THEN
            v_errors := v_errors || jsonb_build_object('contract_id', c.id, 'message', SQLERRM);
        END;
    END LOOP;
    IF v_created > 0 THEN
        DELETE FROM payment_suggestions_immo s
         WHERE s.status_code = 'open' AND s.payment_id IS NULL
           AND s.bank_transaction_id IN (SELECT o.id FROM immo_p3_open_transactions(p_owner_id, NULL, NULL, NULL, 1000000) o);
        GET DIAGNOSTICS v_dropped = ROW_COUNT;
    END IF;
    RETURN jsonb_build_object('from', v_first, 'to', v_last, 'contracts', v_contracts, 'created', v_created, 'suggestions_dropped', v_dropped, 'errors', v_errors);
END
$$;

CREATE OR REPLACE FUNCTION immo_api_charges_backfill(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_owner integer;
BEGIN
    PERFORM immo_api_check('payment.book', p);
    v_owner := immo_p3_require_owner(p);
    RETURN immo_ok(immo_charges_backfill_for_bank(v_owner, immo_current_employee()));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

COMMENT ON FUNCTION immo_charges_backfill_for_bank(integer, integer) IS 'Immo Zahlungen: holt Sollstellungen rückwirkend bis zum Monat des ältesten offenen Bankumsatzes nach (je Vertrag, wiederholbar) und verwirft offene Vorschläge, damit sie neu berechnet werden';
COMMENT ON FUNCTION immo_api_charges_backfill(jsonb) IS 'Immo-API (backfillImmoCharges): Sollstellungen rückwirkend bis zum ältesten offenen Bankumsatz nachholen {owner_id}';
COMMENT ON FUNCTION immo_p9f_banking_info() IS 'Immo Zahlungen: Angaben des Banking-Moduls je Bankkonto (FinTS-Zugang, letzter Abruf, gemerkte PIN); leer, wenn das Banking-Modul fehlt';
COMMENT ON FUNCTION immo_api_bank_accounts_get(jsonb) IS 'Immo-API (getImmoBankAccounts): Bankkonten des Eigentümers {owner_id}: verknüpfte Konten mit Abrufstand und offenen Umsätzen, verknüpfbare Konten des ERP mit Vorschlag nach IBAN';
COMMENT ON FUNCTION immo_api_bank_account_link(jsonb) IS 'Immo-API (linkImmoBankAccount): verknüpft ein Bankkonto des ERP mit dem Eigentümer {owner_id, bank_account_id, purpose_code?, use_for_matching?, is_default?, valid_from?}';
COMMENT ON FUNCTION immo_api_bank_account_unlink(jsonb) IS 'Immo-API (unlinkImmoBankAccount): löst die Verknüpfung {owner_id, ledger_bank_account_id}; mit gebuchten Zahlungen wird sie beendet statt entfernt';
