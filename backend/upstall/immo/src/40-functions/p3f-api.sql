-- ============================================================================
-- Paket 3 (Teil f): API-Aktionen des Bereichs 30 (jsonb nach jsonb, Aufruf über immo_api; Erlaubnisliste api_functions_immo.p3.csv)
-- Jede Aktion prüft zuerst Recht und Geltungsbereich. Die Zuordnung zu den camelCase-Namen der PHP-Weiche steht in der Kommentarzeile.
-- ============================================================================

-- Sichere Leser für die Nutzlast: falscher Typ ergibt IMMO_PARAM, nie einen PostgreSQL-Rohfehler
CREATE OR REPLACE FUNCTION immo_p3_num(p jsonb, k text) RETURNS numeric LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v jsonb;
BEGIN
    IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN RETURN NULL; END IF;
    v := p -> k;
    IF v IS NULL OR jsonb_typeof(v) = 'null' THEN RETURN NULL; END IF;
    IF jsonb_typeof(v) = 'string' AND btrim(v #>> '{}') = '' THEN RETURN NULL; END IF;
    IF jsonb_typeof(v) NOT IN ('number', 'string') THEN PERFORM immo_raise('param', 'Der Wert muss eine Zahl sein', jsonb_build_object('field', k)); END IF;
    BEGIN
        RETURN (v #>> '{}')::numeric;
    EXCEPTION WHEN OTHERS THEN
        PERFORM immo_raise('param', 'Der Wert muss eine Zahl sein', jsonb_build_object('field', k));
    END;
    RETURN NULL;
END
$$;

-- Liste ganzer Zahlen (bigint) aus einem JSON-Array der Nutzlast; kein Array oder falsche Elemente ergeben IMMO_PARAM, fehlt der Schlüssel: NULL
CREATE OR REPLACE FUNCTION immo_p3_bigints(p jsonb, k text) RETURNS bigint[] LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v jsonb; e jsonb; v_out bigint[] := ARRAY[]::bigint[];
BEGIN
    IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN RETURN NULL; END IF;
    v := p -> k;
    IF v IS NULL OR jsonb_typeof(v) = 'null' THEN RETURN NULL; END IF;
    IF jsonb_typeof(v) <> 'array' THEN PERFORM immo_raise('param', 'Der Wert muss eine Liste sein', jsonb_build_object('field', k)); END IF;
    FOR e IN SELECT * FROM jsonb_array_elements(v) LOOP
        IF jsonb_typeof(e) <> 'number' OR (e #>> '{}') !~ '^-?[0-9]{1,18}$' THEN PERFORM immo_raise('param', 'Die Liste darf nur ganze Zahlen enthalten', jsonb_build_object('field', k)); END IF;
        v_out := v_out || (e #>> '{}')::bigint;
    END LOOP;
    RETURN v_out;
END
$$;

-- Verweis auf Eigentümer, Haus oder Vertrag prüfen: NULL ist erlaubt (kein Filter), eine unbekannte Nummer ergibt IMMO_NOT_FOUND statt eines Fremdschlüsselfehlers
CREATE OR REPLACE FUNCTION immo_p3_assert_ref(p_kind text, p_id integer) RETURNS void LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF p_id IS NULL THEN RETURN; END IF;
    IF (p_kind = 'owner' AND NOT EXISTS (SELECT 1 FROM owners_immo WHERE id = p_id))
       OR (p_kind = 'building' AND NOT EXISTS (SELECT 1 FROM buildings_immo WHERE id = p_id))
       OR (p_kind = 'contract' AND NOT EXISTS (SELECT 1 FROM contracts_immo WHERE id = p_id)) THEN
        PERFORM immo_raise('not_found', 'Der Bezug wurde nicht gefunden', jsonb_build_object('kind', p_kind, 'id', p_id));
    END IF;
END
$$;

-- Eigentümer ist Pflicht
CREATE OR REPLACE FUNCTION immo_p3_require_owner(p jsonb) RETURNS integer LANGUAGE plpgsql STABLE AS $$
DECLARE v integer := immo_pj_int(p, 'owner_id');
BEGIN
    IF v IS NULL THEN PERFORM immo_raise('param', 'Der Eigentümer (owner_id) ist Pflicht'); END IF;
    PERFORM immo_p3_assert_ref('owner', v);
    RETURN v;
END
$$;

-- Recht und Geltungsbereich aus der Nutzlast: Vertrag, Zahlung, Sollstellung, Mahnung oder Eigentümer; ohne Bezug gilt das globale Recht
CREATE OR REPLACE FUNCTION immo_p3_check(p_action text, p jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_scope jsonb;
BEGIN
    IF immo_pj_int(p, 'contract_id') IS NOT NULL THEN PERFORM immo_api_check_entity(p_action, 'contract', immo_pj_int(p, 'contract_id')); RETURN; END IF;
    IF immo_pj_bigint(p, 'payment_id') IS NOT NULL THEN PERFORM immo_api_check_entity(p_action, 'payment', immo_pj_bigint(p, 'payment_id')); RETURN; END IF;
    IF immo_pj_bigint(p, 'charge_id') IS NOT NULL THEN PERFORM immo_api_check_entity(p_action, 'charge', immo_pj_bigint(p, 'charge_id')); RETURN; END IF;
    IF immo_pj_int(p, 'dunning_id') IS NOT NULL THEN PERFORM immo_api_check_entity(p_action, 'dunning', immo_pj_int(p, 'dunning_id')); RETURN; END IF;
    IF immo_pj_int(p, 'owner_id') IS NOT NULL OR immo_pj_int(p, 'building_id') IS NOT NULL OR immo_pj_int(p, 'plot_id') IS NOT NULL THEN PERFORM immo_api_check(p_action, p); RETURN; END IF;
    PERFORM immo_api_check(p_action, p, true);
END
$$;

-- Postfach Bank: offene Umsätze mit gespeicherten oder frisch berechneten Vorschlägen, die neuesten zuerst (wie die Umsatzliste des Bankings);
-- total zählt alle offenen Umsätze des Filters, auch die über limit hinaus
CREATE OR REPLACE FUNCTION immo_api_payment_inbox(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE t record; v_items jsonb := '[]'::jsonb; v_res jsonb; v_refresh boolean := immo_pj_bool(p, 'refresh', false); v_n integer := 0; v_safe integer := 0; v_total integer;
    v_dir text := immo_pj_text(p, 'direction'); v_in integer; v_out integer;
BEGIN
    PERFORM immo_p3_check('payment.read', p);
    -- direction: in = nur Eingänge, out = nur Ausgänge, sonst alle; total zählt die gewählte Richtung, total_in und total_out beide
    SELECT count(*) FILTER (WHERE b.amount > 0), count(*) FILTER (WHERE b.amount <= 0) INTO v_in, v_out
      FROM immo_p3_open_transactions(immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'bank_account_id'), immo_pj_date(p, 'from'), immo_pj_date(p, 'to'), 1000000) o JOIN bank_transactions b ON b.id = o.id;
    v_total := CASE v_dir WHEN 'in' THEN v_in WHEN 'out' THEN v_out ELSE v_in + v_out END;
    FOR t IN SELECT o.id FROM immo_p3_open_transactions(immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'bank_account_id'), immo_pj_date(p, 'from'), immo_pj_date(p, 'to'), 1000000) o
               JOIN bank_transactions b ON b.id = o.id
              WHERE v_dir IS NULL OR v_dir NOT IN ('in', 'out') OR (v_dir = 'in' AND b.amount > 0) OR (v_dir = 'out' AND b.amount <= 0)
              ORDER BY b.transdate DESC, b.id DESC LIMIT GREATEST(COALESCE(immo_pj_int(p, 'limit'), 100), 1) LOOP
        IF v_refresh OR NOT EXISTS (SELECT 1 FROM payment_suggestions_immo s WHERE s.bank_transaction_id = t.id AND s.status_code IN ('open', 'rejected')) THEN
            v_res := immo_payment_suggest(t.id);
        ELSE
            SELECT jsonb_build_object('bank_transaction_id', bt.id, 'amount', bt.amount, 'transdate', bt.transdate, 'remote_name', bt.remote_name, 'purpose', bt.purpose,
                    'suggestions', COALESCE(jsonb_agg(jsonb_build_object('suggestion_id', s.id, 'contract_id', s.contract_id, 'method', s.match_method_code, 'confidence', s.confidence, 'flags', to_jsonb(s.flags),
                       'safe', COALESCE((s.score_details ->> 'safe')::boolean, false), 'party', immo_p3_contract_label(s.contract_id, bt.transdate), 'place', immo_short_contract(s.contract_id), 'plan', s.plan) ORDER BY s.confidence DESC) FILTER (WHERE s.id IS NOT NULL AND s.status_code = 'open'), '[]'::jsonb))
              INTO v_res FROM bank_transactions bt LEFT JOIN payment_suggestions_immo s ON s.bank_transaction_id = bt.id WHERE bt.id = t.id GROUP BY bt.id;
            v_res := v_res || jsonb_build_object('best', CASE WHEN jsonb_array_length(v_res -> 'suggestions') > 0 THEN v_res -> 'suggestions' -> 0 END);
        END IF;
        v_n := v_n + 1;
        IF COALESCE((v_res -> 'best' ->> 'safe')::boolean, false) THEN v_safe := v_safe + 1; END IF;
        v_items := v_items || v_res;
    END LOOP;
    RETURN immo_ok(jsonb_build_object('count', v_n, 'total', v_total, 'total_in', v_in, 'total_out', v_out, 'safe', v_safe, 'items', v_items));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_payment_refresh(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('payment.read', p);
    IF immo_pj_int(p, 'bank_transaction_id') IS NOT NULL THEN RETURN immo_ok(immo_payment_suggest(immo_pj_int(p, 'bank_transaction_id'), immo_pj_int(p, 'contract_id'))); END IF;
    RETURN immo_payment_match(p);
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_payment_preview(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE bt bank_transactions%ROWTYPE; v_plan jsonb;
BEGIN
    PERFORM immo_p3_check('payment.read', p);
    SELECT * INTO bt FROM bank_transactions WHERE id = immo_pj_int(p, 'bank_transaction_id');
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Bankumsatz nicht gefunden', jsonb_build_object('bank_transaction_id', immo_pj_int(p, 'bank_transaction_id'))); END IF;
    IF jsonb_typeof(p -> 'lines') = 'array' AND jsonb_array_length(p -> 'lines') > 0 THEN
        v_plan := immo_p3_plan_from_lines(immo_pj_int(p, 'contract_id'), abs(bt.amount), p -> 'lines', bt.transdate, COALESCE(immo_pj_text(p, 'remainder'), 'credit'));
    END IF;
    RETURN immo_ok(immo_payment_preview(bt.id, immo_pj_int(p, 'contract_id'), v_plan, COALESCE(immo_pj_text(p, 'payer_role'), 'tenant')));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

-- Buchen: Vorschlag, Sammelzahlung (parts) oder manuelle Zuordnung (lines) eines Umsatzes
CREATE OR REPLACE FUNCTION immo_api_payment_book(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_emp integer := immo_current_employee();
BEGIN
    IF jsonb_typeof(p -> 'parts') = 'array' THEN
        PERFORM immo_api_check('payment.book', p, true);
        RETURN immo_ok(immo_payment_book_multi(immo_pj_int(p, 'bank_transaction_id'), p -> 'parts', v_emp, COALESCE(immo_pj_text(p, 'payer_role'), 'tenant')));
    END IF;
    IF immo_pj_bigint(p, 'suggestion_id') IS NOT NULL AND immo_pj_int(p, 'contract_id') IS NULL THEN
        PERFORM immo_p3_check('payment.book', jsonb_build_object('contract_id', (SELECT contract_id FROM payment_suggestions_immo WHERE id = immo_pj_bigint(p, 'suggestion_id'))));
        RETURN immo_ok(immo_payment_book_suggestion(immo_pj_bigint(p, 'suggestion_id'), v_emp));
    END IF;
    PERFORM immo_p3_check('payment.book', p);
    RETURN immo_ok(immo_payment_assign(immo_pj_int(p, 'bank_transaction_id'), immo_pj_int(p, 'contract_id'), p -> 'lines', v_emp, COALESCE(immo_pj_text(p, 'payer_role'), 'tenant'), COALESCE(immo_pj_text(p, 'remainder'), 'credit')));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_payment_assign(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('payment.book', p);
    RETURN immo_ok(immo_payment_assign(immo_pj_int(p, 'bank_transaction_id'), immo_pj_int(p, 'contract_id'), p -> 'lines', immo_current_employee(), COALESCE(immo_pj_text(p, 'payer_role'), 'tenant'), COALESCE(immo_pj_text(p, 'remainder'), 'credit')));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_payment_book_batch(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('payment.book', p);
    RETURN immo_ok(immo_payments_book_safe(immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'bank_account_id'), immo_pj_date(p, 'from'), immo_pj_date(p, 'to'), immo_current_employee(),
                                           COALESCE(immo_pj_int(p, 'limit'), 500), immo_pj_bool(p, 'dry_run', false)));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_payment_unbook(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('payment.book', p);
    RETURN immo_ok(immo_payment_reverse(immo_pj_bigint(p, 'payment_id'), immo_pj_text(p, 'reason'), immo_current_employee()));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_payment_chargeback(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('payment.book', p);
    RETURN immo_ok(immo_payment_chargeback(immo_pj_bigint(p, 'payment_id'), immo_pj_int(p, 'bank_transaction_id'), immo_p3_num(p, 'fee'), immo_pj_text(p, 'reason'), immo_current_employee()));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_payment_reject(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('payment.book', jsonb_build_object('contract_id', (SELECT contract_id FROM payment_suggestions_immo WHERE id = immo_pj_bigint(p, 'suggestion_id'))));
    RETURN immo_ok(immo_payment_reject(immo_pj_bigint(p, 'suggestion_id'), immo_pj_text(p, 'reason'), immo_current_employee(), immo_pj_bool(p, 'learn', true)));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_account_statement(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('payment.read', p);
    RETURN immo_ok(immo_account_statement(immo_pj_int(p, 'contract_id'), immo_pj_date(p, 'from'), immo_pj_date(p, 'to'), COALESCE(immo_pj_text(p, 'basis'), 'due')));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_open_items(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('payment.read', p);
    RETURN immo_ok(immo_open_items(immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'contract_id'), immo_pj_int(p, 'building_id'), COALESCE(immo_pj_date(p, 'stichtag'), CURRENT_DATE), COALESCE(immo_pj_int(p, 'min_days'), 0)));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_charges_generate(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('charge.write', p);
    PERFORM immo_p3_assert_ref('owner', immo_pj_int(p, 'owner_id'));
    PERFORM immo_p3_assert_ref('building', immo_pj_int(p, 'building_id'));
    PERFORM immo_p3_assert_ref('contract', immo_pj_int(p, 'contract_id'));
    RETURN immo_ok(immo_charges_generate(immo_pj_date(p, 'period_from'), immo_pj_date(p, 'period_to'), immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'building_id'), immo_pj_int(p, 'contract_id'),
                   immo_pj_bool(p, 'dry_run', false), immo_current_employee(), immo_pj_bool(p, 'repair', false), immo_pj_bool(p, 'ignore_horizon', false)));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_charge_cancel(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('charge.write', p);
    RETURN immo_ok(immo_charge_cancel(immo_pj_bigint(p, 'charge_id'), immo_pj_text(p, 'reason'), immo_current_employee()));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_charge_write_off(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('charge.write', p);
    RETURN immo_ok(immo_charge_write_off(immo_pj_bigint(p, 'charge_id'), immo_p3_num(p, 'amount'), immo_pj_text(p, 'reason'), immo_current_employee(),
                   COALESCE(immo_pj_text(p, 'reason_code'), 'other'), COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE)));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_manual_charge_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('charge.write', p);
    RETURN immo_ok(immo_manual_charge_save(immo_pj_int(p, 'contract_id'), immo_pj_text(p, 'charge_kind_code'), immo_pj_date(p, 'period_from'), immo_pj_date(p, 'period_to'),
                   COALESCE(immo_pj_date(p, 'due_date'), immo_pj_date(p, 'period_from')), immo_p3_num(p, 'gross_amount'), COALESCE(immo_p3_num(p, 'tax_rate'), 0), immo_pj_text(p, 'note'), immo_current_employee()));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_dunning_proposals(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('dunning.write', p);
    RETURN immo_ok(immo_dunning_candidates(immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'contract_id'), COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE), COALESCE(immo_p3_num(p, 'min_open'), 0.01)));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_dunning_create(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('dunning.write', p);
    RETURN immo_ok(immo_dunning_create(immo_pj_int(p, 'contract_id'), immo_pj_text(p, 'level_code'), COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE), immo_current_employee(), immo_p3_num(p, 'fee'),
                   immo_p3_bigints(p, 'charge_ids'), COALESCE(immo_pj_int(p, 'pay_days'), 14)));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_dunning_settle(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('dunning.write', p);
    RETURN immo_ok(immo_dunning_mark(immo_pj_int(p, 'dunning_id'), COALESCE(immo_pj_text(p, 'status_code'), 'settled'), immo_current_employee()));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_dunning_cancel(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('dunning.write', p);
    RETURN immo_ok(immo_dunning_withdraw(immo_pj_int(p, 'dunning_id'), immo_pj_text(p, 'reason'), immo_current_employee()));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

-- Zahlungsplan anlegen, aufheben oder prüfen
CREATE OR REPLACE FUNCTION immo_api_payment_plan_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    IF immo_pj_int(p, 'payment_plan_id') IS NOT NULL THEN
        PERFORM immo_api_check_entity('dunning.write', 'contract', (SELECT contract_id FROM payment_plans_immo WHERE id = immo_pj_int(p, 'payment_plan_id')));
        IF immo_pj_bool(p, 'cancel', false) THEN RETURN immo_ok(immo_payment_plan_cancel(immo_pj_int(p, 'payment_plan_id'), immo_pj_text(p, 'reason'), immo_current_employee())); END IF;
        RETURN immo_ok(immo_payment_plan_check(immo_pj_int(p, 'payment_plan_id'), COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE)));
    END IF;
    PERFORM immo_p3_check('dunning.write', p);
    RETURN immo_ok(immo_payment_plan_create(immo_pj_int(p, 'contract_id'), COALESCE(immo_pj_text(p, 'kind_code'), 'installments'), COALESCE(immo_p3_bigints(p, 'charge_ids'), ARRAY[]::bigint[]),
                   COALESCE(immo_pj_int(p, 'installments'), 1), COALESCE(immo_pj_date(p, 'first_due'), CURRENT_DATE), COALESCE(immo_pj_text(p, 'interval_code'), 'monthly'), immo_p3_num(p, 'interest_rate_pct'),
                   immo_pj_bool(p, 'signed', false), immo_pj_bool(p, 'forfeits_on_default', true), COALESCE(immo_pj_int(p, 'default_after_missed'), 2), immo_pj_text(p, 'note'), immo_current_employee()));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_rent_reduction_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('charge.write', p);
    RETURN immo_ok(immo_rent_reduction_save(p));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_rent_reduction_apply(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('charge.write', jsonb_build_object('contract_id', (SELECT contract_id FROM rent_reductions_immo WHERE id = immo_pj_int(p, 'rent_reduction_id'))));
    RETURN immo_ok(immo_rent_reduction_apply(immo_pj_int(p, 'rent_reduction_id'), immo_current_employee()));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_pl(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('ledger.view_profit', p);
    RETURN immo_ok(immo_pl(immo_pj_int(p, 'owner_id'), immo_pj_date(p, 'from'), immo_pj_date(p, 'to'), COALESCE(immo_pj_text(p, 'basis'), 'cash'), immo_pj_int(p, 'building_id'),
                           immo_pj_bool(p, 'compare_prev', true), immo_pj_bool(p, 'forecast', false)));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_profit_badge(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('ledger.view_profit', p);
    RETURN immo_ok(immo_profit_badge(immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'year'), immo_pj_int(p, 'building_id'), immo_pj_text(p, 'basis')));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_liquidity(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('ledger.view_profit', p);
    RETURN immo_ok(immo_liquidity_forecast(immo_pj_int(p, 'owner_id'), COALESCE(immo_pj_int(p, 'months'), 24), immo_pj_date(p, 'from'), COALESCE(immo_p3_num(p, 'opening'), 0)));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_deposit_check(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('payment.read', p);
    RETURN immo_ok(immo_deposit_check(immo_pj_int(p, 'owner_id'), COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE)));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

-- Manueller Ergebnisposten (Abschreibung, Zinsen, sonstige Kosten); Belegbuchung für Eingangsrechnungen
CREATE OR REPLACE FUNCTION immo_api_pl_entry_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_id bigint := immo_pj_bigint(p, 'id'); v_gross numeric := immo_p3_num(p, 'amount_gross');
BEGIN
    PERFORM immo_api_check('ledger.view_profit', p);
    PERFORM immo_p3_require_owner(p);
    IF v_gross IS NULL OR immo_pj_text(p, 'category_code') IS NULL OR immo_pj_date(p, 'period_from') IS NULL THEN PERFORM immo_raise('param', 'Kategorie, Betrag und Beginn sind Pflicht'); END IF;
    IF v_id IS NULL THEN
        INSERT INTO pl_entries_immo (owner_id, plot_id, building_id, unit_id, contract_id, category_code, entry_kind_code, label, amount_net, tax_amount, amount_gross, period_from, period_to, cash_date, tax_year, owner_share_pct, source_code, note)
        VALUES (immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'plot_id'), immo_pj_int(p, 'building_id'), immo_pj_int(p, 'unit_id'), immo_pj_int(p, 'contract_id'), immo_pj_text(p, 'category_code'), immo_pj_text(p, 'entry_kind_code'),
                immo_pj_text(p, 'label'), immo_p3_num(p, 'amount_net'), immo_p3_num(p, 'tax_amount'), v_gross, immo_pj_date(p, 'period_from'), COALESCE(immo_pj_date(p, 'period_to'), immo_pj_date(p, 'period_from')),
                immo_pj_date(p, 'cash_date'), COALESCE(immo_pj_int(p, 'tax_year'), extract(year FROM COALESCE(immo_pj_date(p, 'cash_date'), immo_pj_date(p, 'period_from')))::integer), immo_p3_num(p, 'owner_share_pct'),
                COALESCE(immo_pj_text(p, 'source_code'), 'manual'), immo_pj_text(p, 'note')) RETURNING id INTO v_id;
    ELSE
        UPDATE pl_entries_immo SET plot_id = immo_pj_int(p, 'plot_id'), building_id = immo_pj_int(p, 'building_id'), unit_id = immo_pj_int(p, 'unit_id'), contract_id = immo_pj_int(p, 'contract_id'), category_code = immo_pj_text(p, 'category_code'),
               label = immo_pj_text(p, 'label'), amount_net = immo_p3_num(p, 'amount_net'), tax_amount = immo_p3_num(p, 'tax_amount'), amount_gross = v_gross, period_from = immo_pj_date(p, 'period_from'),
               period_to = COALESCE(immo_pj_date(p, 'period_to'), immo_pj_date(p, 'period_from')), cash_date = immo_pj_date(p, 'cash_date'), owner_share_pct = immo_p3_num(p, 'owner_share_pct'), note = immo_pj_text(p, 'note')
         WHERE id = v_id AND owner_id = immo_pj_int(p, 'owner_id');
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Ergebnisposten nicht gefunden', jsonb_build_object('id', v_id)); END IF;
    END IF;
    RETURN immo_ok(jsonb_build_object('id', v_id));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_pl_entry_delete(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_owner integer;
BEGIN
    SELECT owner_id INTO v_owner FROM pl_entries_immo WHERE id = immo_pj_bigint(p, 'id');
    IF v_owner IS NULL THEN PERFORM immo_raise('not_found', 'Ergebnisposten nicht gefunden', jsonb_build_object('id', immo_pj_bigint(p, 'id'))); END IF;
    PERFORM immo_api_check('ledger.view_profit', jsonb_build_object('owner_id', v_owner));
    DELETE FROM pl_entries_immo WHERE id = immo_pj_bigint(p, 'id');
    RETURN immo_ok(jsonb_build_object('id', immo_pj_bigint(p, 'id'), 'deleted', true));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_pl_booking_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_id bigint := immo_pj_bigint(p, 'id'); v_gross numeric := immo_p3_num(p, 'amount_gross');
BEGIN
    PERFORM immo_api_check('ledger.view_profit', p);
    PERFORM immo_p3_require_owner(p);
    IF v_gross IS NULL OR immo_pj_text(p, 'category_code') IS NULL THEN PERFORM immo_raise('param', 'Kategorie und Betrag sind Pflicht'); END IF;
    IF v_id IS NULL THEN
        INSERT INTO pl_bookings_immo (owner_id, plot_id, building_id, unit_id, category_code, ap_id, ar_id, gl_id, chart_id, amount_gross, amount_net, tax_amount, share_pct, period_from, period_to, cash_date, tax_year, is_excluded, source_code, note)
        VALUES (immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'plot_id'), immo_pj_int(p, 'building_id'), immo_pj_int(p, 'unit_id'), immo_pj_text(p, 'category_code'), immo_pj_int(p, 'ap_id'), immo_pj_int(p, 'ar_id'), immo_pj_int(p, 'gl_id'),
                immo_pj_int(p, 'chart_id'), v_gross, immo_p3_num(p, 'amount_net'), immo_p3_num(p, 'tax_amount'), immo_p3_num(p, 'share_pct'), immo_pj_date(p, 'period_from'), immo_pj_date(p, 'period_to'),
                immo_pj_date(p, 'cash_date'), immo_pj_int(p, 'tax_year'), immo_pj_bool(p, 'is_excluded', false), COALESCE(immo_pj_text(p, 'source_code'), 'manual'), immo_pj_text(p, 'note')) RETURNING id INTO v_id;
    ELSE
        UPDATE pl_bookings_immo SET category_code = immo_pj_text(p, 'category_code'), amount_gross = v_gross, amount_net = immo_p3_num(p, 'amount_net'), tax_amount = immo_p3_num(p, 'tax_amount'),
               share_pct = immo_p3_num(p, 'share_pct'), period_from = immo_pj_date(p, 'period_from'), period_to = immo_pj_date(p, 'period_to'), cash_date = immo_pj_date(p, 'cash_date'),
               is_excluded = immo_pj_bool(p, 'is_excluded', false), note = immo_pj_text(p, 'note') WHERE id = v_id AND owner_id = immo_pj_int(p, 'owner_id');
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Belegbuchung nicht gefunden', jsonb_build_object('id', v_id)); END IF;
    END IF;
    RETURN immo_ok(jsonb_build_object('id', v_id));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_owner_statement_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE s owner_statements_immo%ROWTYPE;
BEGIN
    IF immo_pj_int(p, 'statement_id') IS NOT NULL THEN
        SELECT * INTO s FROM owner_statements_immo WHERE id = immo_pj_int(p, 'statement_id');
    ELSE
        -- Geltungsbereich VOR der Suche prüfen: sonst verriete "keine Abrechnung" etwas über einen fremden Eigentümer
        PERFORM immo_api_check('owner_statement.write', p);
        SELECT * INTO s FROM owner_statements_immo WHERE owner_id = immo_pj_int(p, 'owner_id') ORDER BY period_to DESC, id DESC LIMIT 1;
    END IF;
    IF NOT FOUND THEN RETURN immo_ok(jsonb_build_object('statement', NULL, 'lines', '[]'::jsonb)); END IF;
    PERFORM immo_api_check('owner_statement.write', jsonb_build_object('owner_id', s.owner_id));
    RETURN immo_ok(jsonb_build_object('statement', to_jsonb(s), 'lines', COALESCE((SELECT jsonb_agg(to_jsonb(l) ORDER BY l.line_no) FROM owner_statement_lines_immo l WHERE l.statement_id = s.id), '[]'::jsonb)));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

-- Eigentümerabrechnung anlegen (Entwurf), festschreiben oder als bezahlt/gesendet markieren
CREATE OR REPLACE FUNCTION immo_api_owner_statement_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_res jsonb; v_id integer := immo_pj_int(p, 'statement_id'); v_status text := immo_pj_text(p, 'status_code'); v_owner integer;
BEGIN
    IF v_id IS NOT NULL THEN
        SELECT owner_id INTO v_owner FROM owner_statements_immo WHERE id = v_id;
        IF v_owner IS NULL THEN PERFORM immo_raise('not_found', 'Eigentümerabrechnung nicht gefunden', jsonb_build_object('statement_id', v_id)); END IF;
        PERFORM immo_api_check('owner_statement.write', jsonb_build_object('owner_id', v_owner));
        IF v_status IS NOT NULL THEN
            IF NOT EXISTS (SELECT 1 FROM owner_statement_statuses_immo WHERE code = v_status) THEN PERFORM immo_raise('param', 'Unbekannter Status', jsonb_build_object('status_code', v_status)); END IF;
            UPDATE owner_statements_immo SET status_code = v_status, sent_on = CASE WHEN v_status = 'sent' THEN COALESCE(immo_pj_date(p, 'sent_on'), CURRENT_DATE) ELSE sent_on END WHERE id = v_id;
        END IF;
        RETURN immo_ok(jsonb_build_object('statement_id', v_id, 'status_code', COALESCE(v_status, (SELECT status_code FROM owner_statements_immo WHERE id = v_id))));
    END IF;
    PERFORM immo_api_check('owner_statement.write', p);
    v_res := immo_owner_statement_create(immo_pj_int(p, 'owner_id'), immo_pj_date(p, 'period_from'), immo_pj_date(p, 'period_to'), immo_pj_int(p, 'contract_id'), immo_current_employee());
    RETURN immo_ok(v_res);
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_ledger_settings_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('payment.read', p);
    RETURN immo_ok(jsonb_build_object('settings', (SELECT to_jsonb(s) FROM immo_ledger_setting(immo_pj_int(p, 'owner_id'), COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE)) s WHERE s.id IS NOT NULL),
                                      'bank_accounts', COALESCE((SELECT jsonb_agg(to_jsonb(l) ORDER BY l.id) FROM ledger_bank_accounts_immo l WHERE l.owner_id = immo_pj_int(p, 'owner_id')), '[]'::jsonb)));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_ledger_settings_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_owner integer := immo_pj_int(p, 'owner_id'); v_id integer;
BEGIN
    PERFORM immo_api_check('payment.book', p);
    PERFORM immo_p3_require_owner(p);
    IF COALESCE(immo_p3_num(p, 'auto_book_min_confidence'), 0.9) NOT BETWEEN 0 AND 1 OR COALESCE(immo_p3_num(p, 'amount_tolerance'), 0) < 0
       OR COALESCE(immo_pj_int(p, 'charge_horizon_months'), 3) NOT BETWEEN 0 AND 60 THEN
        PERFORM immo_raise('param', 'Schwelle (0 bis 1), Toleranz (nicht negativ) oder Vorlaufmonate (0 bis 60) liegen außerhalb des Bereichs');
    END IF;
    SELECT id INTO v_id FROM ledger_settings_immo WHERE owner_id = v_owner AND valid_to IS NULL ORDER BY valid_from DESC LIMIT 1;
    IF v_id IS NULL THEN
        INSERT INTO ledger_settings_immo (owner_id, posting_mode_code, pl_basis_code, allocation_strategy_code, default_remainder_code, auto_book_min_confidence, amount_tolerance, charge_horizon_months, apply_ten_day_rule,
                                          late_interest_enabled, dunning_fees_enabled, auto_run_charges, enforce_period_lock, valid_from)
        VALUES (v_owner, COALESCE(immo_pj_text(p, 'posting_mode_code'), 'gl_cash'), COALESCE(immo_pj_text(p, 'pl_basis_code'), 'cash'), COALESCE(immo_pj_text(p, 'allocation_strategy_code'), 'statutory'),
                COALESCE(immo_pj_text(p, 'default_remainder_code'), 'credit'), COALESCE(immo_p3_num(p, 'auto_book_min_confidence'), 0.90), COALESCE(immo_p3_num(p, 'amount_tolerance'), 0.01),
                COALESCE(immo_pj_int(p, 'charge_horizon_months'), 3), immo_pj_bool(p, 'apply_ten_day_rule', true), immo_pj_bool(p, 'late_interest_enabled', true), immo_pj_bool(p, 'dunning_fees_enabled', true),
                immo_pj_bool(p, 'auto_run_charges', false), immo_pj_bool(p, 'enforce_period_lock', true), COALESCE(immo_pj_date(p, 'valid_from'), CURRENT_DATE)) RETURNING id INTO v_id;
    ELSE
        UPDATE ledger_settings_immo SET
            posting_mode_code = COALESCE(immo_pj_text(p, 'posting_mode_code'), posting_mode_code), pl_basis_code = COALESCE(immo_pj_text(p, 'pl_basis_code'), pl_basis_code),
            allocation_strategy_code = COALESCE(immo_pj_text(p, 'allocation_strategy_code'), allocation_strategy_code), default_remainder_code = COALESCE(immo_pj_text(p, 'default_remainder_code'), default_remainder_code),
            auto_book_min_confidence = COALESCE(immo_p3_num(p, 'auto_book_min_confidence'), auto_book_min_confidence), amount_tolerance = COALESCE(immo_p3_num(p, 'amount_tolerance'), amount_tolerance),
            charge_horizon_months = COALESCE(immo_pj_int(p, 'charge_horizon_months'), charge_horizon_months), apply_ten_day_rule = COALESCE(immo_pj_bool(p, 'apply_ten_day_rule', NULL), apply_ten_day_rule),
            late_interest_enabled = COALESCE(immo_pj_bool(p, 'late_interest_enabled', NULL), late_interest_enabled), dunning_fees_enabled = COALESCE(immo_pj_bool(p, 'dunning_fees_enabled', NULL), dunning_fees_enabled),
            auto_run_charges = COALESCE(immo_pj_bool(p, 'auto_run_charges', NULL), auto_run_charges), enforce_period_lock = COALESCE(immo_pj_bool(p, 'enforce_period_lock', NULL), enforce_period_lock)
         WHERE id = v_id;
    END IF;
    RETURN immo_ok(jsonb_build_object('ledger_settings_id', v_id));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_receivable_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('claim.write', p);
    RETURN immo_ok(immo_receivable_save(p));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_receivables_due(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('claim.read', p);
    RETURN immo_ok(immo_receivables_limitation_due(immo_pj_int(p, 'owner_id'), COALESCE(immo_pj_int(p, 'within_days'), 90)));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_management_fee(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('owner_statement.write', p);
    RETURN immo_ok(immo_management_fee_calc(immo_pj_int(p, 'contract_id'), immo_pj_date(p, 'from'), immo_pj_date(p, 'to')));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

CREATE OR REPLACE FUNCTION immo_api_reserves(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    IF immo_pj_int(p, 'reserve_account_id') IS NOT NULL AND immo_pj_text(p, 'kind_code') IS NOT NULL THEN
        PERFORM immo_api_check('owner_statement.write', jsonb_build_object('owner_id', (SELECT owner_id FROM reserve_accounts_immo WHERE id = immo_pj_int(p, 'reserve_account_id'))));
        RETURN immo_ok(immo_reserve_movement_add(immo_pj_int(p, 'reserve_account_id'), COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE), immo_p3_num(p, 'amount'), immo_pj_text(p, 'kind_code'), immo_pj_text(p, 'note'), immo_current_employee()));
    END IF;
    PERFORM immo_api_check('ledger.view_profit', p);
    RETURN immo_ok(immo_reserves_overview(immo_pj_int(p, 'owner_id'), COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE)));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

COMMENT ON FUNCTION immo_p3_check(text, jsonb) IS 'Immo Zahlungen: prüft Recht und Geltungsbereich anhand von Vertrag, Zahlung, Sollstellung, Mahnung oder Eigentümer der Nutzlast, sonst das globale Recht';
COMMENT ON FUNCTION immo_api_payment_inbox(jsonb) IS 'Immo-API (getImmoPaymentInbox): Postfach Bank {owner_id?, bank_account_id?, from?, to?, limit?, refresh?, direction? (in oder out)} mit Vorschlägen je Umsatz, neueste zuerst; total = alle offenen Umsätze des Filters, total_in und total_out je Richtung';
COMMENT ON FUNCTION immo_api_payment_refresh(jsonb) IS 'Immo-API (refreshImmoPaymentSuggestions): berechnet Vorschläge neu {bank_transaction_id?, contract_id?} oder für alle offenen Umsätze';
COMMENT ON FUNCTION immo_api_payment_preview(jsonb) IS 'Immo-API (previewImmoPayment): Vorschau von Zuordnung und Hauptbuchbeinen {bank_transaction_id, contract_id, lines?, payer_role?}';
COMMENT ON FUNCTION immo_api_payment_book(jsonb) IS 'Immo-API (bookImmoPayment): bucht einen Umsatz {suggestion_id} oder {bank_transaction_id, contract_id, lines?, payer_role?, remainder?} oder Sammelzahlung {bank_transaction_id, parts}';
COMMENT ON FUNCTION immo_api_payment_assign(jsonb) IS 'Immo-API (assignImmoPaymentManually): manuelle Zuordnung {bank_transaction_id, contract_id, lines?, payer_role?, remainder?}';
COMMENT ON FUNCTION immo_api_payment_book_batch(jsonb) IS 'Immo-API (bookImmoPaymentsBatch): alle sicheren Vorschläge buchen {owner_id?, bank_account_id?, from?, to?, limit?, dry_run?}';
COMMENT ON FUNCTION immo_api_payment_unbook(jsonb) IS 'Immo-API (unbookImmoPayment): Zahlung rückgängig {payment_id, reason}';
COMMENT ON FUNCTION immo_api_payment_chargeback(jsonb) IS 'Immo-API: Rücklastschrift buchen {payment_id, bank_transaction_id, fee?, reason?}';
COMMENT ON FUNCTION immo_api_payment_reject(jsonb) IS 'Immo-API (rejectImmoPaymentSuggestion): Vorschlag ablehnen und lernen {suggestion_id, reason?, learn?}';
COMMENT ON FUNCTION immo_api_account_statement(jsonb) IS 'Immo-API (getImmoAccountStatement): Mietkonto {contract_id, from?, to?, basis?}';
COMMENT ON FUNCTION immo_api_open_items(jsonb) IS 'Immo-API (getImmoOpenItems): offene Posten {owner_id?, contract_id?, building_id?, stichtag?, min_days?}';
COMMENT ON FUNCTION immo_api_charges_generate(jsonb) IS 'Immo-API (generateImmoCharges): Sollstellungen erzeugen {period_from, period_to, owner_id?, building_id?, contract_id?, dry_run?, repair?, ignore_horizon?}';
COMMENT ON FUNCTION immo_api_charge_cancel(jsonb) IS 'Immo-API (cancelImmoCharge): Sollstellung stornieren {charge_id, reason}';
COMMENT ON FUNCTION immo_api_charge_write_off(jsonb) IS 'Immo-API (writeOffImmoCharge): Sollstellung ausbuchen {charge_id, amount?, reason, reason_code?, on?}';
COMMENT ON FUNCTION immo_api_manual_charge_save(jsonb) IS 'Immo-API (saveImmoManualCharge): manuelle Sollstellung {contract_id, charge_kind_code, period_from, period_to, due_date?, gross_amount, tax_rate?, note?}';
COMMENT ON FUNCTION immo_api_dunning_proposals(jsonb) IS 'Immo-API (getImmoDunningProposals): Mahnvorschläge {owner_id?, contract_id?, on?, min_open?}';
COMMENT ON FUNCTION immo_api_dunning_create(jsonb) IS 'Immo-API (createImmoDunning): Mahnung anlegen {contract_id, level_code, on?, fee?, charge_ids?, pay_days?}';
COMMENT ON FUNCTION immo_api_dunning_settle(jsonb) IS 'Immo-API (settleImmoDunning): Mahnung als versendet oder erledigt markieren {dunning_id, status_code?}';
COMMENT ON FUNCTION immo_api_dunning_cancel(jsonb) IS 'Immo-API (cancelImmoDunning): Mahnung zurückziehen {dunning_id, reason}';
COMMENT ON FUNCTION immo_api_payment_plan_save(jsonb) IS 'Immo-API (savePaymentPlanImmo): Zahlungsplan anlegen {contract_id, kind_code, charge_ids, installments, first_due, ...}, prüfen {payment_plan_id} oder aufheben {payment_plan_id, cancel, reason}';
COMMENT ON FUNCTION immo_api_rent_reduction_save(jsonb) IS 'Immo-API (saveImmoRentReduction): Mietminderung anlegen oder ändern';
COMMENT ON FUNCTION immo_api_rent_reduction_apply(jsonb) IS 'Immo-API (applyImmoRentReduction): Minderung als negative Sollstellungen anwenden {rent_reduction_id}';
COMMENT ON FUNCTION immo_api_pl(jsonb) IS 'Immo-API (getImmoPl): Ergebnisrechnung {owner_id, from, to, basis?, building_id?, compare_prev?, forecast?}';
COMMENT ON FUNCTION immo_api_profit_badge(jsonb) IS 'Immo-API (getImmoProfitBadge): Gewinnanzeige {owner_id, year?, building_id?, basis?}';
COMMENT ON FUNCTION immo_api_liquidity(jsonb) IS 'Immo-API: Liquiditätsvorschau {owner_id, months?, from?, opening?}';
COMMENT ON FUNCTION immo_api_deposit_check(jsonb) IS 'Immo-API: Kautionsprüfer {owner_id, on?}';
COMMENT ON FUNCTION immo_api_pl_entry_save(jsonb) IS 'Immo-API (saveImmoPlEntry): manueller Ergebnisposten {id?, owner_id, category_code, amount_gross, period_from, ...}';
COMMENT ON FUNCTION immo_api_pl_entry_delete(jsonb) IS 'Immo-API (deleteImmoPlEntry): manuellen Ergebnisposten löschen {id}';
COMMENT ON FUNCTION immo_api_pl_booking_save(jsonb) IS 'Immo-API (saveImmoPlBooking): Belegbuchung im Ergebnis {id?, owner_id, category_code, amount_gross, ...}';
COMMENT ON FUNCTION immo_api_owner_statement_get(jsonb) IS 'Immo-API (getImmoOwnerStatement): Eigentümerabrechnung mit Zeilen {statement_id} oder {owner_id} (jüngste)';
COMMENT ON FUNCTION immo_api_owner_statement_save(jsonb) IS 'Immo-API (saveImmoOwnerStatement): Eigentümerabrechnung berechnen {owner_id, period_from, period_to, contract_id?} oder Status setzen {statement_id, status_code}';
COMMENT ON FUNCTION immo_api_ledger_settings_get(jsonb) IS 'Immo-API (getImmoLedgerSettings): Buchungseinstellungen und Bankkonten des Eigentümers {owner_id, on?}';
COMMENT ON FUNCTION immo_api_ledger_settings_save(jsonb) IS 'Immo-API: Buchungseinstellungen des Eigentümers speichern {owner_id, ...}';
COMMENT ON FUNCTION immo_api_receivable_save(jsonb) IS 'Immo-API: Forderung mit Verjährungsende anlegen oder ändern';
COMMENT ON FUNCTION immo_api_receivables_due(jsonb) IS 'Immo-API: Forderungen mit bald endender Verjährung {owner_id?, within_days?}';
COMMENT ON FUNCTION immo_api_management_fee(jsonb) IS 'Immo-API: Verwalterhonorar berechnen {contract_id, from, to}';
COMMENT ON FUNCTION immo_api_reserves(jsonb) IS 'Immo-API: Rücklagen {owner_id} (Übersicht) oder Bewegung {reserve_account_id, kind_code, amount, on?}';
COMMENT ON FUNCTION immo_p3_num(jsonb, text) IS 'Immo Zahlungen: liest eine Dezimalzahl aus der API-Nutzlast; falscher Typ ergibt IMMO_PARAM statt eines PostgreSQL-Rohfehlers';
COMMENT ON FUNCTION immo_p3_bigints(jsonb, text) IS 'Immo Zahlungen: liest eine Liste ganzer Zahlen aus der API-Nutzlast; falscher Typ ergibt IMMO_PARAM';
COMMENT ON FUNCTION immo_p3_assert_ref(text, integer) IS 'Immo Zahlungen: prüft einen Verweis auf Eigentümer, Haus oder Vertrag (NULL erlaubt, unbekannt ergibt IMMO_NOT_FOUND)';
COMMENT ON FUNCTION immo_p3_require_owner(jsonb) IS 'Immo Zahlungen: liest den Pflicht-Eigentümer aus der Nutzlast (fehlt: IMMO_PARAM, unbekannt: IMMO_NOT_FOUND)';
