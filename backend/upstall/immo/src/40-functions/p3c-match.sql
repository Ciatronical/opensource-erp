-- ============================================================================
-- Paket 3 (Teil c): Bankabgleich – Erkennung, Vorschau, "alle sicheren buchen", Ablehnen mit Lernen, manuelle Zuordnung
-- Erkennungsstufen (Grundvertrauen aus match_methods_immo): Referenz, Zahlerkonto, Regel, bekannte IBAN, bekannter Name,
-- Name unscharf, nur Betrag. Der Plan der Zuordnung kommt aus immo_payment_plan.
-- "Sicher" heißt: Vertrauen ab der Schwelle des Eigentümers (ledger_settings_immo.auto_book_min_confidence, sonst 0,90), genau ein Vertrag
-- an der Spitze, keine Besonderheit (Überzahlung, Rücklastschrift, Rückzahlung, Dritter ohne bekanntes Zahlerkonto, Zahlungsplan).
-- ============================================================================

CREATE OR REPLACE FUNCTION immo_p3_norm_iban(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT NULLIF(upper(regexp_replace(COALESCE(p, ''), '\s', '', 'g')), '') $$;

-- Wörter eines Namens für den Vergleich: klein, Umlaute und Umschreibungen gefaltet (ü, ue, u sind gleich: Banken liefern "Kruger" für "Krüger"),
-- ohne Füllwörter und Rechtsformen, in der Reihenfolge des Namens
CREATE OR REPLACE FUNCTION immo_p3_name_tokens(p text) RETURNS text[] LANGUAGE sql IMMUTABLE AS $$
    SELECT COALESCE(array_agg(t.w ORDER BY t.ord), ARRAY[]::text[])
      FROM regexp_split_to_table(
               regexp_replace(translate(replace(lower(COALESCE(p, '')), 'ß', 'ss'), 'äöüéèêáàâóòôúùûçñ', 'aoueeeaaaooouuucn'), '(a|o|u)e', '\1', 'g'),
               '[^a-z0-9]+') WITH ORDINALITY AS t(w, ord)
     WHERE length(t.w) >= 3
       AND t.w <> ALL (ARRAY['und', 'gmbh', 'mbh', 'ohg', 'gbr', 'herr', 'frau', 'familie', 'fam', 'eheleute', 'privat', 'inh', 'inhaber', 'firma', 'haftungsbeschrankt', 'the'])
$$;

-- Zwei Namenswörter gelten als gleich, wenn sie übereinstimmen oder (ab sechs Buchstaben) sich nur durch einen Tippfehler unterscheiden
CREATE OR REPLACE FUNCTION immo_p3_token_eq(p_a text, p_b text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
    SELECT p_a = p_b OR (length(p_a) >= 6 AND length(p_b) >= 6 AND similarity(p_a, p_b) >= 0.55)
$$;

-- Ähnlichkeit des Zahlernamens mit dem Namen einer Vertragspartei, wortweise statt über die ganze Zeichenkette:
-- "Anke Kaden" passt zu "Anke Kaden und Daniel Felix Korff", "Pascal Fiedler" zu "Fiedler/Christensen", "Anatolii Fediuk" zu "Fediuk".
-- Zwei gemeinsame Wörter 0,95; trifft nur eines: der ganze (einwortige) Parteiname 0,85, der Nachname des Zahlers 0,80, der Zahler nennt nur
-- ein Wort 0,60, sonst (nur der Vorname) 0,35. Nachname des Zahlers = letztes Wort, bei "Nachname, Vorname" das erste.
CREATE OR REPLACE FUNCTION immo_p3_name_score(p_payer text, p_party text) RETURNS numeric LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    a text[] := immo_p3_name_tokens(p_payer);
    b text[] := immo_p3_name_tokens(p_party);
    v_hits text[];
    v_surname text;
BEGIN
    IF cardinality(a) = 0 OR cardinality(b) = 0 THEN RETURN 0; END IF;
    SELECT COALESCE(array_agg(DISTINCT x), ARRAY[]::text[]) INTO v_hits FROM unnest(a) x WHERE EXISTS (SELECT 1 FROM unnest(b) y WHERE immo_p3_token_eq(x, y));
    IF cardinality(v_hits) >= 2 THEN RETURN 0.95; END IF;
    IF cardinality(v_hits) = 0 THEN RETURN 0; END IF;
    IF cardinality(b) = 1 THEN RETURN 0.85; END IF;
    v_surname := CASE WHEN position(',' IN COALESCE(p_payer, '')) > 0 THEN (immo_p3_name_tokens(split_part(p_payer, ',', 1)))[1] ELSE a[cardinality(a)] END;
    IF v_surname IS NOT NULL AND v_surname = ANY (v_hits) THEN RETURN 0.80; END IF;
    IF cardinality(a) = 1 THEN RETURN 0.60; END IF;
    RETURN 0.35;
END
$$;

-- Steht der Name einer Vertragspartei im Verwendungszweck? (Zahlung durch Dritte: Amt, Jobcenter, Angehörige; "Miete Fediuk, Anatolii 9/2025")
-- Zwei Wörter des Parteinamens 0,85; ein einwortiger Parteiname ab fünf Buchstaben 0,75; nur der Nachname (letztes Wort, ab fünf Buchstaben) 0,55.
CREATE OR REPLACE FUNCTION immo_p3_purpose_name_score(p_purpose text, p_party text) RETURNS numeric LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    a text[] := immo_p3_name_tokens(p_purpose);
    b text[] := immo_p3_name_tokens(p_party);
    v_hits integer;
    v_long integer;
BEGIN
    IF cardinality(a) = 0 OR cardinality(b) = 0 THEN RETURN 0; END IF;
    SELECT count(DISTINCT y), count(DISTINCT y) FILTER (WHERE length(y) >= 5) INTO v_hits, v_long FROM unnest(b) y WHERE y = ANY (a);
    -- zwei Wörter, davon eines mit Gewicht (kurze Vornamen wie Max oder Jan zählen nur zusammen mit dem Nachnamen)
    IF v_hits >= 2 AND v_long >= 1 THEN RETURN 0.85; END IF;
    IF v_hits = 1 AND cardinality(b) = 1 AND length(b[1]) >= 5 THEN RETURN 0.75; END IF;
    IF v_hits = 1 AND length(b[cardinality(b)]) >= 5 AND b[cardinality(b)] = ANY (a) THEN RETURN 0.55; END IF;
    RETURN 0;
END
$$;

-- Hauptfunktion der Erkennung: berechnet Kandidaten zu einem Bankumsatz und speichert sie als Vorschläge
CREATE OR REPLACE FUNCTION immo_payment_suggest(p_bank_transaction_id integer, p_contract_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    bt     bank_transactions%ROWTYPE;
    v_iban text; v_name text; v_purpose text;
    x      record;
    v_top  numeric := 0; v_second numeric := 0;
    v_fit  boolean;
    v_res  jsonb := '[]'::jsonb;
    v_plan jsonb; v_flags text[]; v_dir text; v_kinds text[]; v_min numeric; v_sug bigint; v_safe boolean; v_reasons text[];
    v_sets ledger_settings_immo%ROWTYPE; v_open numeric; v_conf numeric; v_cb payments_immo%ROWTYPE;
    v_best_by_contract jsonb;
BEGIN
    SELECT * INTO bt FROM bank_transactions WHERE id = p_bank_transaction_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Bankumsatz nicht gefunden', jsonb_build_object('bank_transaction_id', p_bank_transaction_id)); END IF;
    v_iban := immo_p3_norm_iban(bt.remote_account_number);
    v_name := lower(COALESCE(bt.remote_name, ''));
    v_purpose := lower(COALESCE(bt.purpose, ''));

    IF to_regclass('pg_temp.immo_p3_cand') IS NULL THEN
        CREATE TEMP TABLE immo_p3_cand (contract_id integer, method text, conf numeric, payer_account_id integer, payer_role text, rule_id integer, detail text) ON COMMIT DROP;
    END IF;
    DELETE FROM immo_p3_cand;

    -- 1. Referenz im Verwendungszweck (Zahlungsreferenz oder Vertragsnummer)
    INSERT INTO immo_p3_cand SELECT c.id, 'reference', mm.base_confidence, NULL, 'tenant', NULL, COALESCE(c.payment_reference, c.contract_no)
      FROM contracts_immo c, match_methods_immo mm
     WHERE mm.code = 'reference' AND c.status_code NOT IN ('draft', 'cancelled')
       AND ((c.payment_reference IS NOT NULL AND length(c.payment_reference) >= 4 AND position(lower(c.payment_reference) IN v_purpose) > 0)
         OR (c.contract_no IS NOT NULL AND length(c.contract_no) >= 4 AND position(lower(c.contract_no) IN v_purpose) > 0));
    -- 2. Zahlerkonto (IBAN, Namens- oder Zweckmuster)
    INSERT INTO immo_p3_cand SELECT pa.contract_id, 'payer_account', mm.base_confidence, pa.id, pa.payer_role_code, NULL, COALESCE(pa.holder_name, pa.iban)
      FROM payer_accounts_immo pa, match_methods_immo mm
     WHERE mm.code = 'payer_account' AND pa.valid_from <= bt.transdate AND (pa.valid_to IS NULL OR pa.valid_to >= bt.transdate)
       AND ((v_iban IS NOT NULL AND immo_p3_norm_iban(pa.iban) = v_iban)
         OR (pa.name_pattern IS NOT NULL AND v_name ~* pa.name_pattern) OR (pa.purpose_pattern IS NOT NULL AND v_purpose ~* pa.purpose_pattern));
    -- 3. Regeln (Dauerauftrag, Muster)
    INSERT INTO immo_p3_cand SELECT r.contract_id, 'rule', LEAST(mm.base_confidence + COALESCE(r.confidence_boost, 0), 0.99), r.payer_account_id, NULL, r.id, r.name
      FROM payment_match_rules_immo r, match_methods_immo mm
     WHERE mm.code = 'rule' AND r.contract_id IS NOT NULL AND COALESCE(r.confidence_boost, 0) >= 0 AND r.valid_from <= bt.transdate AND (r.valid_to IS NULL OR r.valid_to >= bt.transdate)
       AND (r.direction_code IS NULL OR r.direction_code = CASE WHEN bt.amount >= 0 THEN 'income' ELSE 'expense' END)
       AND (r.match_iban IS NULL OR immo_p3_norm_iban(r.match_iban) = v_iban)
       AND (r.match_name_pattern IS NULL OR v_name ~* r.match_name_pattern)
       AND (r.match_purpose_pattern IS NULL OR v_purpose ~* r.match_purpose_pattern)
       AND (r.match_reference IS NULL OR position(lower(r.match_reference) IN v_purpose) > 0)
       AND (r.expected_amount IS NULL OR abs(abs(bt.amount) - r.expected_amount) <= COALESCE(r.amount_tolerance, 0))
       AND (r.min_amount IS NULL OR abs(bt.amount) >= r.min_amount) AND (r.max_amount IS NULL OR abs(bt.amount) <= r.max_amount)
       AND (r.match_iban IS NOT NULL OR r.match_name_pattern IS NOT NULL OR r.match_purpose_pattern IS NOT NULL OR r.match_reference IS NOT NULL);
    -- 4. bekannte IBAN aus früheren Zahlungen, 5. bekannter Name
    IF v_iban IS NOT NULL THEN
        INSERT INTO immo_p3_cand SELECT p.contract_id, 'history_iban', mm.base_confidence, p.payer_account_id, p.payer_role_code, NULL, p.counterparty_name
          FROM (SELECT DISTINCT ON (contract_id) * FROM payments_immo WHERE status_code <> 'reversed' AND contract_id IS NOT NULL AND immo_p3_norm_iban(counterparty_iban) = v_iban AND NOT is_chargeback ORDER BY contract_id, transdate DESC) p,
               match_methods_immo mm WHERE mm.code = 'history_iban';
    END IF;
    IF length(v_name) >= 4 THEN
        INSERT INTO immo_p3_cand SELECT p.contract_id, 'history_name', mm.base_confidence, p.payer_account_id, p.payer_role_code, NULL, p.counterparty_name
          FROM (SELECT DISTINCT ON (contract_id) * FROM payments_immo WHERE status_code <> 'reversed' AND contract_id IS NOT NULL AND lower(counterparty_name) = v_name AND NOT is_chargeback ORDER BY contract_id, transdate DESC) p,
               match_methods_immo mm WHERE mm.code = 'history_name';
        -- 6. Name unscharf gegen die Gegenparteien der Verträge (Mieter, Pächter, Verpächter; nie der Eigentümer selbst):
        --    Trigramm-Ähnlichkeit der ganzen Namen oder wortweiser Vergleich (immo_p3_name_score), das Bessere zählt
        INSERT INTO immo_p3_cand SELECT s.contract_id, 'name_fuzzy', round(mm.base_confidence * s.sim::numeric, 4), NULL, 'tenant', NULL, s.nm
          FROM match_methods_immo mm,
               LATERAL (SELECT cp2.contract_id, pn.name AS nm, GREATEST(similarity(lower(pn.name), v_name)::numeric, immo_p3_name_score(bt.remote_name, pn.name)) AS sim
                          FROM contract_parties_immo cp2 JOIN party_names_immo pn ON pn.party_id = cp2.party_id
                         WHERE cp2.role_type_code <> 'landlord' AND NOT EXISTS (SELECT 1 FROM owners_immo ow WHERE ow.party_id = cp2.party_id)
                           AND pn.valid_from <= bt.transdate AND (pn.valid_to IS NULL OR pn.valid_to >= bt.transdate)) s
         WHERE mm.code = 'name_fuzzy' AND s.sim >= 0.45;
    END IF;
    -- 6b. Name einer Gegenpartei im Verwendungszweck (Zahlung durch Dritte wie Amt oder Angehörige)
    IF length(v_purpose) >= 4 THEN
        INSERT INTO immo_p3_cand SELECT s.contract_id, 'name_fuzzy', round(mm.base_confidence * s.sim, 4), NULL, 'tenant', NULL, s.nm || ' (im Verwendungszweck)'
          FROM match_methods_immo mm,
               LATERAL (SELECT cp2.contract_id, pn.name AS nm, immo_p3_purpose_name_score(bt.purpose, pn.name) AS sim
                          FROM contract_parties_immo cp2 JOIN party_names_immo pn ON pn.party_id = cp2.party_id
                         WHERE cp2.role_type_code <> 'landlord' AND NOT EXISTS (SELECT 1 FROM owners_immo ow WHERE ow.party_id = cp2.party_id)
                           AND pn.valid_from <= bt.transdate AND (pn.valid_to IS NULL OR pn.valid_to >= bt.transdate)) s
         WHERE mm.code = 'name_fuzzy' AND s.sim >= 0.45;
    END IF;
    -- Vertrag muss um den Zahlungstag gelten (ein Jahr Nachlauf für Nachzahlungen und Abrechnungen nach dem Auszug)
    DELETE FROM immo_p3_cand k USING contracts_immo c
     WHERE k.contract_id = c.id AND k.method = 'name_fuzzy' AND (c.valid_from > bt.transdate + 60 OR (c.valid_to IS NOT NULL AND c.valid_to < bt.transdate - 365));
    IF p_contract_id IS NOT NULL THEN
        INSERT INTO immo_p3_cand SELECT p_contract_id, 'manual', 1, NULL, 'tenant', NULL, 'vorgegeben' WHERE NOT EXISTS (SELECT 1 FROM immo_p3_cand WHERE contract_id = p_contract_id);
        DELETE FROM immo_p3_cand WHERE contract_id <> p_contract_id;
    END IF;
    -- Richtung: Einzahlung auf Einnahmevertrag, Auszahlung auf Ausgabenvertrag; Auszahlung auf Einnahmevertrag nur als Rücklastschrift oder Rückzahlung
    DELETE FROM immo_p3_cand k USING contracts_immo c, contract_types_immo t
     WHERE k.contract_id = c.id AND t.code = c.contract_type_code AND ((bt.amount > 0 AND t.direction_code = 'expense') OR t.direction_code = 'neutral');
    -- abgelehnte Zuordnungen (negative Regel) ausschließen
    DELETE FROM immo_p3_cand k USING payment_match_rules_immo r
     WHERE r.contract_id = k.contract_id AND COALESCE(r.confidence_boost, 0) < 0 AND (r.match_iban IS NULL OR immo_p3_norm_iban(r.match_iban) = v_iban) AND (r.match_name_pattern IS NULL OR v_name ~* r.match_name_pattern)
       AND (r.match_iban IS NOT NULL OR r.match_name_pattern IS NOT NULL);
    -- Eigentümer: Umsatzkonto gehört zu ihm (wenn Bankkonten hinterlegt sind)
    DELETE FROM immo_p3_cand k USING contracts_immo c
     WHERE k.contract_id = c.id AND (c.owner_id IS NULL OR (EXISTS (SELECT 1 FROM ledger_bank_accounts_immo l WHERE l.owner_id = c.owner_id)
            AND NOT EXISTS (SELECT 1 FROM ledger_bank_accounts_immo l WHERE l.owner_id = c.owner_id AND l.bank_account_id = bt.local_bank_account_id AND l.valid_from <= bt.transdate AND (l.valid_to IS NULL OR l.valid_to >= bt.transdate))));
    -- 7. nur Betrag: genau die offene Summe eines Vertrags
    IF NOT EXISTS (SELECT 1 FROM immo_p3_cand) AND p_contract_id IS NULL THEN
        INSERT INTO immo_p3_cand SELECT ch.contract_id, 'amount_only', mm.base_confidence, NULL, 'tenant', NULL, 'Betrag'
          FROM match_methods_immo mm, charges_immo ch JOIN contracts_immo c ON c.id = ch.contract_id
         WHERE mm.code = 'amount_only' AND ch.status_code = 'open' AND ch.cancelled_at IS NULL AND ch.direction_code = CASE WHEN bt.amount >= 0 THEN 'income' ELSE 'expense' END
           AND ch.due_date <= bt.transdate + 10
           AND (NOT EXISTS (SELECT 1 FROM ledger_bank_accounts_immo l WHERE l.owner_id = c.owner_id) OR EXISTS (SELECT 1 FROM ledger_bank_accounts_immo l WHERE l.owner_id = c.owner_id AND l.bank_account_id = bt.local_bank_account_id))
         GROUP BY ch.contract_id, mm.base_confidence
        HAVING abs(sum(ch.gross_amount - COALESCE(ch.allocated_amount, 0)) FILTER (WHERE ch.gross_amount - COALESCE(ch.allocated_amount, 0) > 0) - abs(bt.amount)) < 0.005;
    END IF;

    -- abgelehnte Zuordnungen (negative Regel) ausschließen (auch für die Betragserkennung)
    DELETE FROM immo_p3_cand k USING payment_match_rules_immo r
     WHERE r.contract_id = k.contract_id AND COALESCE(r.confidence_boost, 0) < 0 AND (r.match_iban IS NULL OR immo_p3_norm_iban(r.match_iban) = v_iban) AND (r.match_name_pattern IS NULL OR v_name ~* r.match_name_pattern)
       AND (r.match_iban IS NOT NULL OR r.match_name_pattern IS NOT NULL);
    -- je Vertrag das stärkste Verfahren; Aufschlag bei exakt passender offener Summe
    FOR x IN SELECT contract_id, (array_agg(method ORDER BY conf DESC))[1] AS method, max(conf) AS conf, (array_agg(payer_account_id ORDER BY conf DESC) FILTER (WHERE payer_account_id IS NOT NULL))[1] AS payer_account_id,
                    (array_agg(payer_role ORDER BY conf DESC))[1] AS payer_role, (array_agg(rule_id ORDER BY conf DESC) FILTER (WHERE rule_id IS NOT NULL))[1] AS rule_id,
                    (array_agg(detail ORDER BY conf DESC))[1] AS detail, count(*) AS n_methods
               FROM immo_p3_cand GROUP BY contract_id ORDER BY max(conf) DESC, contract_id LOOP
        v_dir := COALESCE((SELECT t.direction_code FROM contracts_immo c JOIN contract_types_immo t ON t.code = c.contract_type_code WHERE c.id = x.contract_id), 'income');
        v_sets := immo_ledger_setting((SELECT owner_id FROM contracts_immo WHERE id = x.contract_id), bt.transdate);
        v_min := COALESCE(v_sets.auto_book_min_confidence, 0.90);
        v_flags := ARRAY[]::text[]; v_reasons := ARRAY[]::text[]; v_plan := NULL;
        v_conf := x.conf;
        IF x.n_methods > 1 THEN v_conf := LEAST(v_conf + 0.02 * (x.n_methods - 1), 0.99); END IF;
        v_kinds := NULL;
        v_fit := false;
        IF x.payer_account_id IS NOT NULL THEN SELECT array_agg(charge_kind_code) INTO v_kinds FROM payer_account_charge_kinds_immo WHERE payer_account_id = x.payer_account_id; END IF;
        IF bt.amount < 0 AND v_dir = 'income' THEN
            -- Rücklastschrift oder Rückzahlung
            SELECT * INTO v_cb FROM payments_immo p WHERE p.contract_id = x.contract_id AND p.status_code <> 'reversed' AND NOT p.is_chargeback AND abs(p.amount + bt.amount) < 0.005
               AND NOT EXISTS (SELECT 1 FROM payments_immo r WHERE r.reversal_of_payment_id = p.id AND r.status_code <> 'reversed') ORDER BY p.transdate DESC LIMIT 1;
            IF FOUND THEN v_flags := ARRAY['reversal']; v_plan := jsonb_build_object('chargeback_of_payment_id', v_cb.id, 'lines', '[]'::jsonb, 'flags', to_jsonb(v_flags));
            ELSE v_flags := ARRAY['refund']; v_plan := jsonb_build_object('lines', '[]'::jsonb, 'flags', to_jsonb(v_flags)); END IF;
        ELSE
            BEGIN
                v_plan := immo_payment_plan(x.contract_id, abs(bt.amount), bt.transdate, bt.purpose, COALESCE(x.payer_role, 'tenant'), NULL, 'open', v_kinds, v_dir);
            EXCEPTION WHEN OTHERS THEN
                v_plan := jsonb_build_object('lines', '[]'::jsonb, 'error', SQLERRM, 'flags', '["review_plan"]'::jsonb);
            END;
            SELECT COALESCE(array_agg(f), ARRAY[]::text[]) INTO v_flags FROM jsonb_array_elements_text(COALESCE(v_plan -> 'flags', '[]'::jsonb)) f;
            SELECT COALESCE(sum(ch.gross_amount - COALESCE(ch.allocated_amount, 0)) FILTER (WHERE ch.due_date <= bt.transdate + 10), 0) INTO v_open FROM charges_immo ch
             WHERE ch.contract_id = x.contract_id AND ch.status_code = 'open' AND ch.cancelled_at IS NULL AND ch.direction_code = v_dir AND ch.gross_amount - COALESCE(ch.allocated_amount, 0) > 0;
            IF abs(v_open - abs(bt.amount)) < 0.005 AND v_conf < 0.99 THEN v_conf := LEAST(v_conf + 0.02, 0.99); END IF;
            -- Der Betrag entspricht dem Soll eines Monats dieses Vertrags (alle Posten zusammen: starkes Zeichen) oder genau einem Posten.
            -- Das trennt mehrere Verträge desselben Zahlers (Wohnung 890, Schuppen 70) und stützt die Erkennung über den Namen.
            IF EXISTS (SELECT 1 FROM (SELECT ch.period_from, sum(ch.gross_amount) AS soll FROM charges_immo ch
                                       WHERE ch.contract_id = x.contract_id AND ch.cancelled_at IS NULL AND ch.direction_code = v_dir AND ch.origin_code = 'run'
                                         AND ch.period_from >= (date_trunc('month', bt.transdate) - interval '2 months')::date AND ch.period_from <= (date_trunc('month', bt.transdate) + interval '1 month')::date
                                       GROUP BY ch.period_from) q WHERE abs(q.soll - abs(bt.amount)) < 0.005) THEN
                v_conf := LEAST(v_conf + 0.15, 0.99);
                v_fit := true;
            ELSIF EXISTS (SELECT 1 FROM charges_immo ch WHERE ch.contract_id = x.contract_id AND ch.cancelled_at IS NULL AND ch.direction_code = v_dir
                             AND ch.period_from >= (date_trunc('month', bt.transdate) - interval '2 months')::date AND ch.period_from <= (date_trunc('month', bt.transdate) + interval '1 month')::date
                             AND abs(ch.gross_amount - abs(bt.amount)) < 0.005) THEN
                v_conf := LEAST(v_conf + 0.08, 0.99);
                v_fit := true;
            END IF;
            -- Der Betrag trifft genau offene Posten eines Monats (zum Beispiel Kaltmiete + Betriebskosten, der Strom kommt getrennt)
            IF NOT v_fit AND COALESCE((v_plan ->> 'fit')::boolean, false) THEN v_conf := LEAST(v_conf + 0.10, 0.99); v_fit := true; END IF;
            -- Der Vertrag hat am Zahlungstag gar keine Position: ohne Soll wäre jede Zahlung eine "Überzahlung"; gemeint ist, dass die Miete im Vertrag fehlt
            IF v_dir = 'income' AND NOT EXISTS (SELECT 1 FROM contract_items_immo it WHERE it.contract_id = x.contract_id
                    AND it.valid_from <= bt.transdate + 31 AND (it.valid_to IS NULL OR it.valid_to >= bt.transdate - 31)) THEN
                v_flags := array_append(v_flags, 'no_position');
            END IF;
            -- Der Zweck nennt eine Leistung, für die der Vertrag am Zahlungstag keine Position hat: das ist keine Überzahlung, es fehlt die Position
            IF v_flags @> ARRAY['no_position'] THEN
                NULL;
            ELSIF v_dir = 'income' AND v_purpose ~ 'strom' AND NOT EXISTS (SELECT 1 FROM contract_items_immo it WHERE it.contract_id = x.contract_id
                    AND it.item_type_code IN ('prepayment_electricity', 'warm_rent_flat') AND it.valid_from <= bt.transdate + 31 AND (it.valid_to IS NULL OR it.valid_to >= bt.transdate - 31)) THEN
                v_flags := array_append(v_flags, 'no_position_electricity');
            ELSIF v_dir = 'income' AND v_purpose ~ 'stellplatz|parkplatz|schuppen|garage|carport' AND NOT EXISTS (SELECT 1 FROM contract_items_immo it WHERE it.contract_id = x.contract_id
                    AND it.item_type_code IN ('parking_rent', 'garage_rent', 'shed_rent', 'storage_rent') AND it.valid_from <= bt.transdate + 31 AND (it.valid_to IS NULL OR it.valid_to >= bt.transdate - 31)) THEN
                v_flags := array_append(v_flags, 'no_position_ancillary');
                v_conf := GREATEST(v_conf - 0.10, 0.01);
            END IF;
            -- Der Zweck nennt Kaution oder ein Abrechnungsergebnis, im Vertrag ist dafür keine offene Forderung erfasst: nicht als Miete verbuchen
            IF jsonb_exists(v_plan -> 'designation' -> 'kinds', 'deposit') AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_plan -> 'lines') l WHERE l ->> 'kind' = 'deposit') THEN
                v_flags := array_append(v_flags, 'no_position_deposit');
            ELSIF jsonb_exists(v_plan -> 'designation' -> 'kinds', 'settlement_result') AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_plan -> 'lines') l WHERE l ->> 'kind' = 'settlement_result') THEN
                v_flags := array_append(v_flags, 'no_position_settlement');
            END IF;
            -- "Betrag weicht ab" nur, wenn der Betrag weder zum Soll eines Monats noch zu einem Posten passt (mehrere offene Monate allein sind keine Abweichung)
            IF abs(v_open - abs(bt.amount)) >= 0.005 AND NOT v_fit AND NOT v_flags @> ARRAY['overpaid'] AND NOT v_flags @> ARRAY['partial'] THEN v_flags := array_append(v_flags, 'old_amount'); END IF;
            IF EXISTS (SELECT 1 FROM payment_plans_immo pl WHERE pl.contract_id = x.contract_id AND pl.status_code = 'active') THEN v_flags := array_append(v_flags, 'review_plan'); END IF;
        END IF;
        -- "sicher" ja/nein
        v_safe := v_conf >= v_min;
        IF NOT v_safe THEN v_reasons := array_append(v_reasons, 'confidence'); END IF;
        IF v_flags && ARRAY['overpaid', 'reversal', 'refund', 'review_plan', 'old_amount', 'no_position', 'no_position_electricity', 'no_position_ancillary', 'no_position_deposit', 'no_position_settlement'] THEN v_safe := false; v_reasons := array_append(v_reasons, 'flag'); END IF;
        IF v_flags @> ARRAY['third_party'] AND x.payer_account_id IS NULL THEN v_safe := false; v_reasons := array_append(v_reasons, 'third_party_unknown'); END IF;
        INSERT INTO payment_suggestions_immo (bank_transaction_id, contract_id, owner_id, payer_account_id, match_rule_id, confidence, match_method_code, plan, remainder_code, flags, score_details, status_code, computed_at)
        VALUES (bt.id, x.contract_id, (SELECT owner_id FROM contracts_immo WHERE id = x.contract_id), x.payer_account_id, x.rule_id, v_conf, x.method, v_plan,
                COALESCE(v_plan ->> 'remainder_handling', NULL), v_flags,
                jsonb_build_object('payer_role', COALESCE(x.payer_role, 'tenant'), 'detail', x.detail, 'methods', x.n_methods, 'safe', v_safe, 'reasons', to_jsonb(v_reasons)), 'open', now())
        ON CONFLICT (bank_transaction_id, (COALESCE(contract_id, 0))) DO UPDATE SET
            confidence = EXCLUDED.confidence, match_method_code = EXCLUDED.match_method_code, plan = EXCLUDED.plan, flags = EXCLUDED.flags, score_details = EXCLUDED.score_details,
            payer_account_id = EXCLUDED.payer_account_id, match_rule_id = EXCLUDED.match_rule_id, computed_at = now(),
            status_code = CASE WHEN payment_suggestions_immo.status_code IN ('rejected', 'accepted') THEN payment_suggestions_immo.status_code ELSE 'open' END
        RETURNING id INTO v_sug;
        v_res := v_res || jsonb_build_object('suggestion_id', v_sug, 'contract_id', x.contract_id, 'method', x.method, 'confidence', v_conf, 'flags', to_jsonb(v_flags),
                    'safe', v_safe, 'party', immo_p3_contract_label(x.contract_id, bt.transdate), 'place', immo_short_contract(x.contract_id), 'payer_role', COALESCE(x.payer_role, 'tenant'), 'plan', v_plan);
    END LOOP;
    -- Reihenfolge nach dem endgültigen Vertrauen (Aufschläge für Betrag und Verfahren eingerechnet), nicht nach der Kandidatensuche
    SELECT COALESCE(jsonb_agg(e ORDER BY (e ->> 'confidence')::numeric DESC, (e ->> 'contract_id')::integer), '[]'::jsonb) INTO v_res FROM jsonb_array_elements(v_res) e;
    v_top := COALESCE((v_res -> 0 ->> 'confidence')::numeric, 0);
    v_second := COALESCE((v_res -> 1 ->> 'confidence')::numeric, 0);
    -- Eindeutigkeit: liegt ein zweiter Vertrag nahe an der Spitze, ist keiner sicher
    IF jsonb_array_length(v_res) > 1 AND v_top - v_second < 0.10 THEN
        UPDATE payment_suggestions_immo SET score_details = score_details || '{"safe": false, "ambiguous": true}'::jsonb WHERE bank_transaction_id = bt.id AND status_code = 'open';
        SELECT jsonb_agg(e || '{"safe": false, "ambiguous": true}'::jsonb) INTO v_res FROM jsonb_array_elements(v_res) e;
    END IF;
    RETURN jsonb_build_object('bank_transaction_id', bt.id, 'amount', bt.amount, 'transdate', bt.transdate, 'remote_name', bt.remote_name, 'purpose', bt.purpose,
                              'suggestions', v_res, 'best', CASE WHEN jsonb_array_length(v_res) > 0 THEN v_res -> 0 END);
END
$$;

-- Offene Umsätze der Eigentümer-Bankkonten (noch nicht gebucht, nicht ignoriert)
CREATE OR REPLACE FUNCTION immo_p3_open_transactions(p_owner_id integer DEFAULT NULL, p_bank_account_id integer DEFAULT NULL, p_from date DEFAULT NULL, p_to date DEFAULT NULL, p_limit integer DEFAULT 200)
RETURNS TABLE (id integer) LANGUAGE sql STABLE AS $$
    SELECT bt.id FROM bank_transactions bt
     WHERE COALESCE(bt.cleared, false) = false
       AND COALESCE((SELECT e.match_status FROM bank_transactions_ext e WHERE e.bank_transaction_id = bt.id), 'unmatched') NOT IN ('booked', 'ignored')
       AND NOT EXISTS (SELECT 1 FROM payments_immo p WHERE p.bank_transaction_id = bt.id AND p.status_code <> 'reversed')
       AND (p_bank_account_id IS NULL OR bt.local_bank_account_id = p_bank_account_id)
       AND (p_from IS NULL OR bt.transdate >= p_from) AND (p_to IS NULL OR bt.transdate <= p_to)
       AND (p_owner_id IS NULL OR EXISTS (SELECT 1 FROM ledger_bank_accounts_immo l WHERE l.owner_id = p_owner_id AND l.bank_account_id = bt.local_bank_account_id AND l.use_for_matching))
       AND (p_owner_id IS NOT NULL OR EXISTS (SELECT 1 FROM ledger_bank_accounts_immo l WHERE l.bank_account_id = bt.local_bank_account_id AND l.use_for_matching))
     ORDER BY bt.transdate, bt.id LIMIT GREATEST(p_limit, 1)
$$;

-- Erkennung für die Vorgangsvorlage und die Oberfläche: Vorschläge zu allen offenen Umsätzen
CREATE OR REPLACE FUNCTION immo_payment_match(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_items jsonb := '[]'::jsonb; t record; v_res jsonb; v_safe integer := 0; v_n integer := 0;
BEGIN
    PERFORM immo_p3_check('payment.read', p);
    FOR t IN SELECT * FROM immo_p3_open_transactions(immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'bank_account_id'), immo_pj_date(p, 'from'), immo_pj_date(p, 'to'), COALESCE(immo_pj_int(p, 'limit'), 200)) LOOP
        v_res := immo_payment_suggest(t.id);
        v_n := v_n + 1;
        IF COALESCE((v_res -> 'best' ->> 'safe')::boolean, false) THEN v_safe := v_safe + 1; END IF;
        v_items := v_items || v_res;
    END LOOP;
    RETURN immo_ok(jsonb_build_object('transactions', v_n, 'safe', v_safe, 'items', v_items));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

-- Vorschau eines Buchungsschritts: Zuordnung und Hauptbuchbeine, ohne zu buchen
CREATE OR REPLACE FUNCTION immo_payment_preview(p_bank_transaction_id integer, p_contract_id integer, p_plan jsonb DEFAULT NULL, p_payer_role text DEFAULT 'tenant') RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    bt bank_transactions%ROWTYPE; c contracts_immo%ROWTYPE; v_dir text; v_plan jsonb := p_plan; v_sign integer; v_legs jsonb; v_chart integer;
BEGIN
    SELECT * INTO bt FROM bank_transactions WHERE id = p_bank_transaction_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Bankumsatz nicht gefunden', jsonb_build_object('bank_transaction_id', p_bank_transaction_id)); END IF;
    SELECT * INTO c FROM contracts_immo WHERE id = p_contract_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vertrag nicht gefunden', jsonb_build_object('contract_id', p_contract_id)); END IF;
    v_dir := COALESCE((SELECT direction_code FROM contract_types_immo WHERE code = c.contract_type_code), 'income');
    v_sign := CASE WHEN v_dir = 'expense' THEN -1 ELSE 1 END;
    IF v_plan IS NULL THEN v_plan := immo_payment_plan(c.id, abs(bt.amount), bt.transdate, bt.purpose, p_payer_role, NULL, NULL, NULL, v_dir); END IF;
    SELECT chart_id INTO v_chart FROM bank_accounts WHERE id = bt.local_bank_account_id;
    SELECT jsonb_build_array(jsonb_build_object('accno', (SELECT accno FROM chart WHERE id = v_chart), 'amount', bt.amount * -1, 'role', 'bank')) ||
           COALESCE(jsonb_agg(jsonb_build_object('accno', (SELECT accno FROM chart WHERE id = (l ->> 'chart_id')::integer), 'amount', ((l ->> 'net')::numeric) * v_sign, 'role', l ->> 'kind')
                  ) FILTER (WHERE l IS NOT NULL), '[]'::jsonb) ||
           COALESCE(jsonb_agg(jsonb_build_object('accno', (SELECT ch.accno FROM tax t JOIN chart ch ON ch.id = t.chart_id WHERE t.id = (l ->> 'tax_id')::integer), 'amount', ((l ->> 'tax')::numeric) * v_sign, 'role', 'tax')
                  ) FILTER (WHERE l ->> 'tax_id' IS NOT NULL AND (l ->> 'tax')::numeric <> 0), '[]'::jsonb)
      INTO v_legs FROM jsonb_array_elements(v_plan -> 'lines') l;
    RETURN jsonb_build_object('bank_transaction_id', bt.id, 'contract_id', c.id, 'amount', bt.amount, 'plan', v_plan, 'legs', v_legs,
                              'already_booked', EXISTS (SELECT 1 FROM payments_immo WHERE bank_transaction_id = bt.id AND contract_id = c.id AND status_code <> 'reversed'));
END
$$;

-- Vorschlag buchen (Zahlung oder Rücklastschrift)
CREATE OR REPLACE FUNCTION immo_payment_book_suggestion(p_suggestion_id bigint, p_employee_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE s payment_suggestions_immo%ROWTYPE; v_role text; v_res jsonb;
BEGIN
    SELECT * INTO s FROM payment_suggestions_immo WHERE id = p_suggestion_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vorschlag nicht gefunden', jsonb_build_object('suggestion_id', p_suggestion_id)); END IF;
    IF s.status_code = 'rejected' THEN PERFORM immo_raise('suggestion_rejected', 'Der Vorschlag wurde abgelehnt', jsonb_build_object('suggestion_id', s.id)); END IF;
    v_role := COALESCE(s.score_details ->> 'payer_role', 'tenant');
    IF jsonb_exists(s.plan, 'chargeback_of_payment_id') THEN
        v_res := immo_payment_chargeback((s.plan ->> 'chargeback_of_payment_id')::bigint, s.bank_transaction_id, NULL, 'Rücklastschrift aus Vorschlag', p_employee_id);
        UPDATE payment_suggestions_immo SET status_code = 'accepted', payment_id = (v_res ->> 'payment_id')::bigint WHERE id = s.id;
        RETURN v_res;
    END IF;
    RETURN immo_payment_book(s.bank_transaction_id, s.contract_id, NULL, p_employee_id, v_role, s.payer_account_id, s.match_method_code, s.confidence, s.id, true);
END
$$;

-- Alle sicheren Vorschläge buchen (idempotent: gebuchte Umsätze fehlen in der Liste; je Umsatz eine Teiltransaktion)
CREATE OR REPLACE FUNCTION immo_payments_book_safe(p_owner_id integer DEFAULT NULL, p_bank_account_id integer DEFAULT NULL, p_from date DEFAULT NULL, p_to date DEFAULT NULL,
        p_employee_id integer DEFAULT NULL, p_limit integer DEFAULT 500, p_dry_run boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    t record; v_s jsonb; v_best jsonb; v_booked jsonb := '[]'::jsonb; v_skipped jsonb := '[]'::jsonb; v_errors jsonb := '[]'::jsonb; v_r jsonb; v_n integer := 0;
BEGIN
    FOR t IN SELECT * FROM immo_p3_open_transactions(p_owner_id, p_bank_account_id, p_from, p_to, p_limit) LOOP
        v_n := v_n + 1;
        BEGIN
            v_s := immo_payment_suggest(t.id);
            v_best := v_s -> 'best';
            IF v_best IS NULL OR NOT COALESCE((v_best ->> 'safe')::boolean, false) THEN
                v_skipped := v_skipped || jsonb_build_object('bank_transaction_id', t.id, 'reason', CASE WHEN v_best IS NULL THEN 'no_match' ELSE 'not_safe' END,
                                                             'confidence', v_best -> 'confidence', 'flags', v_best -> 'flags');
            ELSIF p_dry_run THEN
                v_booked := v_booked || jsonb_build_object('bank_transaction_id', t.id, 'contract_id', v_best -> 'contract_id', 'dry_run', true);
            ELSE
                v_r := immo_payment_book_suggestion((v_best ->> 'suggestion_id')::bigint, p_employee_id);
                v_booked := v_booked || jsonb_build_object('bank_transaction_id', t.id, 'contract_id', v_best -> 'contract_id', 'payment_id', v_r -> 'payment_id', 'already_booked', v_r -> 'already_booked');
            END IF;
        EXCEPTION WHEN OTHERS THEN
            v_errors := v_errors || jsonb_build_object('bank_transaction_id', t.id, 'error', SQLERRM);
        END;
    END LOOP;
    RETURN jsonb_build_object('checked', v_n, 'booked', v_booked, 'booked_count', jsonb_array_length(v_booked), 'skipped', v_skipped, 'errors', v_errors, 'dry_run', p_dry_run);
END
$$;

-- Ablehnen mit Lernen: der Vorschlag wird verworfen, die Zuordnung IBAN oder Name zu diesem Vertrag künftig ausgeschlossen
CREATE OR REPLACE FUNCTION immo_payment_reject(p_suggestion_id bigint, p_reason text DEFAULT NULL, p_employee_id integer DEFAULT NULL, p_learn boolean DEFAULT true) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE s payment_suggestions_immo%ROWTYPE; bt bank_transactions%ROWTYPE; v_iban text; v_rule integer;
BEGIN
    SELECT * INTO s FROM payment_suggestions_immo WHERE id = p_suggestion_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vorschlag nicht gefunden', jsonb_build_object('suggestion_id', p_suggestion_id)); END IF;
    IF s.status_code = 'accepted' THEN PERFORM immo_raise('suggestion_booked', 'Der Vorschlag ist bereits gebucht', jsonb_build_object('suggestion_id', s.id)); END IF;
    UPDATE payment_suggestions_immo SET status_code = 'rejected', rejected_by = COALESCE(p_employee_id, immo_current_employee()), rejected_at = now(), reject_reason = p_reason WHERE id = s.id;
    IF p_learn AND s.contract_id IS NOT NULL THEN
        SELECT * INTO bt FROM bank_transactions WHERE id = s.bank_transaction_id;
        v_iban := immo_p3_norm_iban(bt.remote_account_number);
        IF v_iban IS NOT NULL OR length(COALESCE(bt.remote_name, '')) >= 4 THEN
            SELECT id INTO v_rule FROM payment_match_rules_immo WHERE contract_id = s.contract_id AND COALESCE(confidence_boost, 0) < 0 AND immo_p3_norm_iban(match_iban) IS NOT DISTINCT FROM v_iban LIMIT 1;
            IF v_rule IS NULL THEN
                INSERT INTO payment_match_rules_immo (owner_id, name, contract_id, match_iban, match_name_pattern, priority, confidence_boost, is_learned, hit_count, last_hit_at, source_code, valid_from, note)
                VALUES (s.owner_id, 'Abgelehnt: ' || COALESCE(bt.remote_name, v_iban), s.contract_id, v_iban, CASE WHEN v_iban IS NULL THEN regexp_replace(lower(bt.remote_name), '([.*+?^${}()|\[\]\\])', '\\\1', 'g') END,
                        100, -1, true, 1, now(), 'import', bt.transdate, COALESCE(p_reason, 'abgelehnte Zuordnung')) RETURNING id INTO v_rule;
            ELSE
                UPDATE payment_match_rules_immo SET hit_count = COALESCE(hit_count, 0) + 1, last_hit_at = now() WHERE id = v_rule;
            END IF;
        END IF;
    END IF;
    RETURN jsonb_build_object('suggestion_id', s.id, 'status', 'rejected', 'rule_id', v_rule);
END
$$;

-- Plan aus ausdrücklich gewählten Sollstellungen [{charge_id, amount}] (manuelle Zuordnung); Rest als Guthaben
CREATE OR REPLACE FUNCTION immo_p3_plan_from_lines(p_contract_id integer, p_amount numeric, p_lines jsonb, p_on date, p_remainder text DEFAULT 'credit') RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c contracts_immo%ROWTYPE; v_lines jsonb := '[]'::jsonb; e jsonb; ch charges_immo%ROWTYPE; v_amt numeric; v_sum numeric := 0; v_left numeric; v_cr jsonb; v_flags text[] := ARRAY[]::text[]; v_role text;
BEGIN
    SELECT * INTO c FROM contracts_immo WHERE id = p_contract_id;
    IF p_lines IS NOT NULL AND jsonb_typeof(p_lines) <> 'array' THEN PERFORM immo_raise('param', 'Die Zeilen müssen eine Liste sein'); END IF;
    FOR e IN SELECT * FROM jsonb_array_elements(COALESCE(p_lines, '[]'::jsonb)) LOOP
        IF jsonb_typeof(e) <> 'object' THEN PERFORM immo_raise('param', 'Jede Zeile muss ein Objekt mit charge_id und amount sein'); END IF;
        SELECT * INTO ch FROM charges_immo WHERE id = immo_pj_bigint(e, 'charge_id') AND contract_id = p_contract_id;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Sollstellung gehört nicht zum Vertrag', jsonb_build_object('charge_id', e ->> 'charge_id')); END IF;
        v_amt := immo_p3_num(e, 'amount');
        IF v_amt IS NULL OR v_amt <= 0 THEN PERFORM immo_raise('amount_invalid', 'Der Betrag je Zeile muss größer 0 sein', jsonb_build_object('charge_id', ch.id)); END IF;
        IF v_amt > ch.gross_amount - COALESCE(ch.allocated_amount, 0) + 0.005 THEN
            PERFORM immo_raise('amount_exceeds_open', 'Der Betrag ist höher als der offene Betrag der Forderung', jsonb_build_object('charge_id', ch.id, 'open', ch.gross_amount - COALESCE(ch.allocated_amount, 0), 'amount', v_amt));
        END IF;
        v_sum := v_sum + v_amt;
        v_lines := v_lines || jsonb_build_object('charge_id', ch.id, 'kind', ch.charge_kind_code, 'amount', v_amt, 'open_before', ch.gross_amount - COALESCE(ch.allocated_amount, 0),
            'open_after', ch.gross_amount - COALESCE(ch.allocated_amount, 0) - v_amt, 'chart_id', ch.chart_id, 'tax_id', ch.tax_id,
            'net', CASE WHEN ch.gross_amount = 0 THEN v_amt ELSE round(v_amt * COALESCE(ch.net_amount, ch.gross_amount) / ch.gross_amount, 2) END,
            'tax', v_amt - CASE WHEN ch.gross_amount = 0 THEN v_amt ELSE round(v_amt * COALESCE(ch.net_amount, ch.gross_amount) / ch.gross_amount, 2) END,
            'allocation_kind', CASE WHEN ch.charge_kind_code IN ('deposit', 'deposit_refund') THEN 'deposit' WHEN ch.charge_kind_code IN ('dunning_fee', 'late_interest') THEN 'fee' ELSE 'charge' END,
            'pl_category_code', ch.pl_category_code, 'period_from', ch.period_from, 'period_to', ch.period_to, 'due_date', ch.due_date, 'tax_year', ch.tax_year, 'designated', true);
    END LOOP;
    IF v_sum > p_amount + 0.005 THEN PERFORM immo_raise('plan_sum', 'Die gewählten Beträge sind zusammen höher als der Umsatz', jsonb_build_object('lines', v_sum, 'amount', p_amount)); END IF;
    v_left := p_amount - v_sum;
    IF v_left > 0.005 THEN
        IF p_remainder = 'refuse' THEN PERFORM immo_raise('overpayment', 'Es bleibt ein Rest; bitte festlegen, was damit geschehen soll', jsonb_build_object('remainder', v_left)); END IF;
        v_role := CASE WHEN p_remainder = 'open' THEN 'transit' ELSE 'tenant_credit' END;
        v_cr := immo_posting_resolve(jsonb_build_object('owner_id', c.owner_id, 'account_role_code', v_role, 'on', p_on, 'contract_id', c.id));
        v_lines := v_lines || jsonb_build_object('charge_id', NULL, 'kind', v_role, 'amount', v_left, 'chart_id', NULLIF(v_cr ->> 'chart_id', '')::integer, 'net', v_left, 'tax', 0,
                                                 'allocation_kind', 'credit', 'remainder', true, 'remainder_handling', p_remainder);
        v_flags := array_append(v_flags, 'overpaid');
    END IF;
    RETURN jsonb_build_object('contract_id', p_contract_id, 'strategy', 'manual', 'amount', p_amount, 'allocated', v_sum, 'remainder', GREATEST(v_left, 0), 'remainder_handling', p_remainder, 'lines', v_lines, 'flags', to_jsonb(v_flags));
END
$$;

-- Manuelle Zuordnung eines Umsatzes zu einem Vertrag (optional mit gewählten Sollstellungen)
CREATE OR REPLACE FUNCTION immo_payment_assign(p_bank_transaction_id integer, p_contract_id integer, p_lines jsonb DEFAULT NULL, p_employee_id integer DEFAULT NULL,
        p_payer_role text DEFAULT 'tenant', p_remainder text DEFAULT 'credit') RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE bt bank_transactions%ROWTYPE; v_plan jsonb; v_pa integer;
BEGIN
    SELECT * INTO bt FROM bank_transactions WHERE id = p_bank_transaction_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Bankumsatz nicht gefunden', jsonb_build_object('bank_transaction_id', p_bank_transaction_id)); END IF;
    IF p_lines IS NOT NULL AND jsonb_typeof(p_lines) = 'array' AND jsonb_array_length(p_lines) > 0 THEN
        v_plan := immo_p3_plan_from_lines(p_contract_id, abs(bt.amount), p_lines, bt.transdate, p_remainder);
    END IF;
    SELECT id INTO v_pa FROM payer_accounts_immo WHERE contract_id = p_contract_id AND immo_p3_norm_iban(iban) = immo_p3_norm_iban(bt.remote_account_number) AND valid_to IS NULL ORDER BY id LIMIT 1;
    RETURN immo_payment_book(bt.id, p_contract_id, v_plan, p_employee_id, p_payer_role, v_pa, 'manual', 1, NULL, true);
END
$$;

COMMENT ON FUNCTION immo_p3_norm_iban(text) IS 'Immo Zahlungen: IBAN ohne Leerzeichen in Großbuchstaben';
COMMENT ON FUNCTION immo_p3_name_tokens(text) IS 'Immo Zahlungen: Wörter eines Namens für den Vergleich (klein, Umlaute und Umschreibungen gefaltet, ohne Füllwörter und Rechtsformen)';
COMMENT ON FUNCTION immo_p3_token_eq(text, text) IS 'Immo Zahlungen: zwei Namenswörter gleich oder nur durch einen Tippfehler verschieden';
COMMENT ON FUNCTION immo_p3_name_score(text, text) IS 'Immo Zahlungen: wortweise Ähnlichkeit von Zahlername und Name einer Vertragspartei (0 bis 0,95)';
COMMENT ON FUNCTION immo_p3_purpose_name_score(text, text) IS 'Immo Zahlungen: steht der Name einer Vertragspartei im Verwendungszweck (0 bis 0,85)';
COMMENT ON FUNCTION immo_payment_suggest(integer, integer) IS 'Immo Zahlungen: Erkennung zu einem Bankumsatz (Referenz, Zahlerkonto, Regel, bekannte IBAN, Name, Name unscharf, Betrag); speichert Vorschläge mit Plan, Vertrauen und Besonderheiten, kennzeichnet sichere Fälle';
COMMENT ON FUNCTION immo_p3_open_transactions(integer, integer, date, date, integer) IS 'Immo Zahlungen: noch nicht gebuchte Umsätze der Bankkonten, die für den Abgleich vorgesehen sind';
COMMENT ON FUNCTION immo_payment_match(jsonb) IS 'Immo-API: Erkennung für alle offenen Umsätze {owner_id?, bank_account_id?, from?, to?, limit?}; liefert Vorschläge je Umsatz';
COMMENT ON FUNCTION immo_payment_preview(integer, integer, jsonb, text) IS 'Immo Zahlungen: Vorschau von Zuordnung und Hauptbuchbeinen ohne zu buchen';
COMMENT ON FUNCTION immo_payment_book_suggestion(bigint, integer) IS 'Immo Zahlungen: bucht einen gespeicherten Vorschlag (Zahlung oder Rücklastschrift)';
COMMENT ON FUNCTION immo_payments_book_safe(integer, integer, date, date, integer, integer, boolean) IS 'Immo Zahlungen: bucht alle sicheren Vorschläge (je Umsatz eine Teiltransaktion, wiederholbar ohne Doppelbuchung, Probelauf möglich)';
COMMENT ON FUNCTION immo_payment_reject(bigint, text, integer, boolean) IS 'Immo Zahlungen: lehnt einen Vorschlag ab und lernt, dass diese IBAN oder dieser Name nicht zu diesem Vertrag gehört';
COMMENT ON FUNCTION immo_p3_plan_from_lines(integer, numeric, jsonb, date, text) IS 'Immo Zahlungen: Zahlungsplan aus ausdrücklich gewählten Sollstellungen, Rest als Guthaben, offen oder abgelehnt';
COMMENT ON FUNCTION immo_payment_assign(integer, integer, jsonb, integer, text, text) IS 'Immo Zahlungen: manuelle Zuordnung eines Umsatzes zu einem Vertrag, optional mit gewählten Sollstellungen';
