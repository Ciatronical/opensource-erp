-- P2a: Verträge und Miete, Rechenkern (Bereich 10)
-- Miete zum Stichtag, Miethistorie, Index (§ 557b BGB), Staffel (§ 557a BGB), Kappungsgrenze, Vergleichsmiete, Fristen der Mieterhöhung.
--
-- Abweichungen vom Entwurf (10-vertraege-miete.md), Schema und 99-entwurf.md gehen vor:
-- * Fehler werden nicht als {ok:false} geliefert, sondern über immo_raise geworfen (Regel 2 des Entwurfs 99), Codes kleingeschrieben
--   (IMMO_CONTRACT_NOT_FOUND usw.).
-- * Indexmiete Wohnraum: wirksam mit Beginn des übernächsten Monats nach Zugang (§ 557b Abs. 3 BGB, Parameter
--   immo.557b.effective_month_offset). Der Beispieltext des Entwurfs (T4: 01.01.2027) widerspricht dem Gesetz und der Fachrecherche 08
--   (01.02.2027); es gilt das Gesetz.
-- * Alle Rechtswerte kommen aus immo_legal_param (Gebiet der Einheit über das Haus), nichts steht im Code.

-- ---------------------------------------------------------------------------------------------------------------------
-- Hilfsfunktionen (intern, Namensraum immo_p2_)
-- ---------------------------------------------------------------------------------------------------------------------

-- Zahl aus einer Nutzlast lesen: leer ergibt NULL, ein ungültiger Wert wirft einen Eingabefehler statt eines Datenbankfehlers
CREATE OR REPLACE FUNCTION immo_p2_pj_num(p jsonb, k text) RETURNS numeric LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v text := NULLIF(btrim(p ->> k), '');
BEGIN
    IF v IS NULL THEN RETURN NULL; END IF;
    -- größer als jede Spalte fasst (numeric(12,2)): als Eingabefehler melden statt als Überlauf
    IF abs(v::numeric) >= 1000000000 THEN
        PERFORM immo_raise('param', 'Der Wert ist zu groß', jsonb_build_object('field', k, 'value', v));
    END IF;
    RETURN v::numeric;
EXCEPTION WHEN invalid_text_representation THEN
    PERFORM immo_raise('param', 'Der Wert ist keine Zahl', jsonb_build_object('field', k, 'value', v));
    RETURN NULL;
END
$$;

-- Stichtag auf ein vernünftiges Jahr begrenzen: Rechnungen über Jahrtausende wären nur Rechenlast (Zeitüberschreitung) und nie ein fachlicher Fall
CREATE OR REPLACE FUNCTION immo_p2_chk_date(p_date date, p_field text DEFAULT 'date') RETURNS date LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF p_date IS NOT NULL AND (p_date < DATE '1900-01-01' OR p_date > DATE '2200-12-31') THEN
        PERFORM immo_raise('param', 'Das Datum liegt außerhalb des zulässigen Bereichs (Jahre 1900 bis 2200)', jsonb_build_object('field', p_field, 'value', p_date));
    END IF;
    RETURN p_date;
END
$$;

COMMENT ON FUNCTION immo_p2_chk_date(date, text) IS 'Immo P2: begrenzt Stichtage auf die Jahre 1900 bis 2200 (Schutz vor Rechenlast durch absurde Daten)';

CREATE OR REPLACE FUNCTION immo_p2_first_of(p_date date) RETURNS date LANGUAGE sql IMMUTABLE AS $$
    SELECT date_trunc('month', p_date::timestamp)::date
$$;

CREATE OR REPLACE FUNCTION immo_p2_last_of(p_date date) RETURNS date LANGUAGE sql IMMUTABLE AS $$
    SELECT (date_trunc('month', p_date::timestamp) + interval '1 month' - interval '1 day')::date
$$;

-- Monate addieren, Tag auf das Monatsende des Zielmonats gekürzt (31.03. + 1 Monat = 30.04.)
CREATE OR REPLACE FUNCTION immo_p2_add_months(p_date date, p_months integer) RETURNS date LANGUAGE sql IMMUTABLE AS $$
    SELECT (p_date::timestamp + make_interval(months => p_months))::date
$$;

-- Vertragszeile lesen oder IMMO_CONTRACT_NOT_FOUND werfen
CREATE OR REPLACE FUNCTION immo_p2_contract(p_contract integer) RETURNS contracts_immo LANGUAGE plpgsql STABLE AS $$
DECLARE v_c contracts_immo%ROWTYPE;
BEGIN
    SELECT * INTO v_c FROM contracts_immo WHERE id = p_contract;
    IF NOT FOUND THEN
        PERFORM immo_raise('contract_not_found', 'Vertrag nicht gefunden', jsonb_build_object('contract_id', p_contract));
    END IF;
    RETURN v_c;
END
$$;

-- Hauptgegenstand (Einheit) des Vertrags am Tag; ohne Tag die zuletzt gültige
CREATE OR REPLACE FUNCTION immo_p2_unit_of(p_contract integer, p_on date DEFAULT CURRENT_DATE) RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT o.unit_id FROM contract_objects_immo o
     WHERE o.contract_id = p_contract AND o.unit_id IS NOT NULL
     ORDER BY (o.valid_from <= p_on AND (o.valid_to IS NULL OR o.valid_to >= p_on)) DESC, (o.object_role_code = 'main') DESC, o.valid_from DESC, o.id
     LIMIT 1
$$;

-- Gebiet einer Einheit (Gemeinde des Hauses, sonst Bund); steuert die Vererbung der Rechtsparameter
CREATE OR REPLACE FUNCTION immo_p2_region_of_unit(p_unit integer) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT COALESCE((SELECT b.municipality_code FROM units_immo u JOIN buildings_immo b ON b.id = u.building_id WHERE u.id = p_unit), 'DE')
$$;

CREATE OR REPLACE FUNCTION immo_p2_region_of_contract(p_contract integer, p_on date DEFAULT CURRENT_DATE) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN immo_p2_unit_of(p_contract, p_on) IS NULL THEN
                COALESCE((SELECT b.municipality_code FROM contract_objects_immo o JOIN buildings_immo b ON b.id = o.building_id WHERE o.contract_id = p_contract ORDER BY o.valid_from DESC LIMIT 1), 'DE')
           ELSE immo_p2_region_of_unit(immo_p2_unit_of(p_contract, p_on)) END
$$;

-- Fläche des Vertragsgegenstands: Angabe am Gegenstand, sonst Wohnfläche der Einheit (tatsächliche vor vertraglicher Fläche)
CREATE OR REPLACE FUNCTION immo_p2_area(p_contract integer, p_on date DEFAULT CURRENT_DATE) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT COALESCE(
        (SELECT SUM(o.area_m2) FROM contract_objects_immo o
          WHERE o.contract_id = p_contract AND o.area_m2 IS NOT NULL AND o.object_role_code = 'main' AND o.valid_from <= p_on AND (o.valid_to IS NULL OR o.valid_to >= p_on)),
        immo_metric_value('living_area', p_on, immo_p2_unit_of(p_contract, p_on)),
        immo_metric_value('living_area_contract', p_on, immo_p2_unit_of(p_contract, p_on)))
$$;

-- Monatsbetrag einer Position (Halbjahres-, Quartals- und Jahresbeträge werden auf den Monat umgerechnet; einmalige Beträge zählen nicht)
CREATE OR REPLACE FUNCTION immo_p2_monthly(p_amount numeric, p_interval text) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN p_interval IS NULL THEN p_amount
                ELSE p_amount / NULLIF((SELECT bi.months FROM billing_intervals_immo bi WHERE bi.code = p_interval), 0) END
$$;

-- Nettokaltmiete (Summe der Positionen mit Kennzeichen oder Positionsart "Nettokaltmiete") am Tag, Monatsbetrag, ungerundet
CREATE OR REPLACE FUNCTION immo_p2_net_rent_on(p_contract integer, p_on date) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT SUM(immo_p2_monthly(i.amount, i.interval_code))
      FROM contract_items_immo i JOIN contract_item_types_immo t ON t.code = i.item_type_code
     WHERE i.contract_id = p_contract AND NOT i.is_planned
       AND i.valid_from <= p_on AND (i.valid_to IS NULL OR i.valid_to >= p_on)
       AND COALESCE(i.counts_as_net_cold_rent, t.is_net_cold_rent)
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- immo_rent_at: Miete eines Vertrags an einem Tag
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_rent_at(p_contract integer, p_date date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_c       contracts_immo%ROWTYPE;
    v_date    date := immo_p2_chk_date(COALESCE(p_date, CURRENT_DATE), 'date');
    v_items   jsonb;
    v_net     numeric;
    v_prepay  jsonb;
    v_prepay_total numeric;
    v_total   numeric;
    v_vat     numeric;
    v_upcoming jsonb;
    v_next    date;
    v_payers  jsonb;
BEGIN
    v_c := immo_p2_contract(p_contract);

    SELECT COALESCE(jsonb_agg(x.j ORDER BY x.sort, x.position_no, x.id), '[]'::jsonb),
           SUM(x.monthly) FILTER (WHERE x.is_net),
           SUM(x.monthly) FILTER (WHERE x.is_prepay),
           SUM(x.monthly) FILTER (WHERE x.counts_total),
           SUM(x.vat) FILTER (WHERE x.counts_total),
           COALESCE(jsonb_object_agg(x.item_type_code, x.monthly) FILTER (WHERE x.is_prepay), '{}'::jsonb)
      INTO v_items, v_net, v_prepay_total, v_total, v_vat, v_prepay
      FROM (
        SELECT i.id, i.position_no, t.sort, i.item_type_code,
               CASE WHEN t.is_discount THEN -abs(immo_p2_monthly(i.amount, i.interval_code)) ELSE immo_p2_monthly(i.amount, i.interval_code) END AS monthly,
               COALESCE(i.counts_as_net_cold_rent, t.is_net_cold_rent) AS is_net,
               t.is_prepayment AS is_prepay,
               (t.is_rent_component OR t.is_prepayment OR t.is_flat_rate) AND i.interval_code IS DISTINCT FROM 'once' AND i.interval_code IS DISTINCT FROM 'per_use' AS counts_total,
               CASE WHEN COALESCE(i.tax_rate, 0) > 0 THEN
                   CASE WHEN i.amount_is_gross THEN immo_p2_monthly(i.amount, i.interval_code) - immo_p2_monthly(i.amount, i.interval_code) / (1 + i.tax_rate / 100)
                        ELSE immo_p2_monthly(i.amount, i.interval_code) * i.tax_rate / 100 END
                    ELSE 0 END AS vat,
               jsonb_build_object('item_id', i.id, 'item_type_code', i.item_type_code, 'position_no', i.position_no, 'label', i.label,
                                  'amount', i.amount, 'interval_code', i.interval_code, 'monthly_amount', round(immo_p2_monthly(i.amount, i.interval_code), 2),
                                  'tax_rate', i.tax_rate, 'amount_is_gross', i.amount_is_gross, 'valid_from', i.valid_from, 'valid_to', i.valid_to,
                                  'change_reason_code', i.change_reason_code,
                                  'counts_as_net_cold_rent', COALESCE(i.counts_as_net_cold_rent, t.is_net_cold_rent)) AS j
          FROM contract_items_immo i JOIN contract_item_types_immo t ON t.code = i.item_type_code
         WHERE i.contract_id = p_contract AND NOT i.is_planned
           AND i.valid_from <= v_date AND (i.valid_to IS NULL OR i.valid_to >= v_date)
      ) x;

    IF jsonb_array_length(v_items) = 0 THEN
        SELECT MIN(i.valid_from) INTO v_next FROM contract_items_immo i WHERE i.contract_id = p_contract AND i.valid_from > v_date;
        PERFORM immo_raise('no_item_on_date', 'Am Stichtag ist im Vertrag kein Betrag vereinbart', jsonb_build_object('contract_id', p_contract, 'date', v_date, 'next_valid_from', v_next));
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('item_id', i.id, 'item_type_code', i.item_type_code, 'position_no', i.position_no, 'amount', i.amount,
                                                 'valid_from', i.valid_from, 'change_reason_code', i.change_reason_code) ORDER BY i.valid_from, i.id), '[]'::jsonb)
      INTO v_upcoming FROM contract_items_immo i WHERE i.contract_id = p_contract AND i.valid_from > v_date;

    -- Zahler (Dritte, z. B. Jobcenter) stehen als Vertragsparteien mit Zahlungsanteil
    SELECT COALESCE(jsonb_agg(jsonb_build_object('party_id', cp.party_id, 'role_type_code', cp.role_type_code, 'payment_share_pct', cp.payment_share_pct,
                                                 'name', immo_party_name(cp.party_id, v_date)) ORDER BY cp.id), '[]'::jsonb)
      INTO v_payers FROM contract_parties_immo cp
     WHERE cp.contract_id = p_contract AND cp.valid_from <= v_date AND (cp.valid_to IS NULL OR cp.valid_to >= v_date)
       AND (cp.role_type_code = 'payer' OR cp.payment_share_pct IS NOT NULL);

    RETURN immo_ok(jsonb_build_object(
        'contract_id', p_contract, 'date', v_date,
        'net_cold_rent', round(COALESCE(v_net, 0), 2),
        'items', v_items,
        'prepayments', v_prepay, 'prepayment_total', round(COALESCE(v_prepay_total, 0), 2),
        'total', round(COALESCE(v_total, 0), 2), 'vat_total', round(COALESCE(v_vat, 0), 2),
        'upcoming', v_upcoming, 'payers', v_payers, 'is_planned_only', false));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- immo_rent_history: Verlauf der Mietpositionen mit Änderungsgrund
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_rent_history(p_contract integer, p_all_types boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_res jsonb;
BEGIN
    PERFORM immo_p2_contract(p_contract);
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'item_id', i.id, 'item_type_code', i.item_type_code, 'position_no', i.position_no, 'amount', i.amount, 'interval_code', i.interval_code,
               'valid_from', i.valid_from, 'valid_to', i.valid_to, 'is_planned', i.is_planned,
               'change_reason_code', i.change_reason_code, 'change_reason', r.name,
               'counts_for_558_waiting', COALESCE(r.counts_for_558_waiting, false), 'counts_for_558_lock', COALESCE(r.counts_for_558_lock, false),
               'counts_for_558_cap', COALESCE(r.counts_for_558_cap, false),
               'rent_increase_id', (SELECT ri.id FROM rent_increases_immo ri WHERE ri.resulting_item_id = i.id ORDER BY ri.id DESC LIMIT 1),
               'predecessor_item_id', i.predecessor_item_id, 'agreed_on', i.agreed_on, 'notified_on', i.notified_on)
              ORDER BY i.item_type_code, i.position_no, i.valid_from, i.id), '[]'::jsonb)
      INTO v_res
      FROM contract_items_immo i
      JOIN contract_item_types_immo t ON t.code = i.item_type_code
      JOIN change_reasons_immo r ON r.code = i.change_reason_code
     WHERE i.contract_id = p_contract AND (p_all_types OR COALESCE(i.counts_as_net_cold_rent, t.is_net_cold_rent));
    RETURN immo_ok(jsonb_build_object('contract_id', p_contract, 'history', v_res));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Index (§ 557b BGB, Gewerbe nach Vertrag und Preisklauselgesetz)
-- ---------------------------------------------------------------------------------------------------------------------

-- Indexwert eines Monats; fehlt der Monat, ergibt das NULL (keine Schätzung, kein Auffüllen)
CREATE OR REPLACE FUNCTION immo_index_value(p_series text, p_month date) RETURNS numeric LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_m   date := immo_p2_first_of(p_month);
    v_val numeric;
    v_s   index_series_immo%ROWTYPE;
BEGIN
    IF p_series IS NULL OR p_month IS NULL THEN RETURN NULL; END IF;
    SELECT v.value INTO v_val FROM index_values_immo v WHERE v.series_code = p_series AND v.ref_month = v_m;
    IF v_val IS NOT NULL THEN RETURN v_val; END IF;
    -- Nachfolgerreihe mit Verkettungsfaktor: Wert der Nachfolgerreihe mal Faktor ergibt den Wert in der Basis dieser Reihe
    SELECT * INTO v_s FROM index_series_immo WHERE code = p_series;
    IF FOUND AND v_s.successor_code IS NOT NULL AND v_s.link_factor IS NOT NULL THEN
        SELECT v.value * v_s.link_factor INTO v_val FROM index_values_immo v WHERE v.series_code = v_s.successor_code AND v.ref_month = v_m;
    END IF;
    RETURN v_val;
END
$$;

-- Wirksamkeitstermin einer Indexanpassung nach der Regel der Klausel; bei Wohnraum gilt mindestens die gesetzliche Frist
-- (§ 557b Abs. 3 BGB: Beginn des übernächsten Monats nach Zugang), zugunsten des Mieters darf die Klausel nicht abweichen.
CREATE OR REPLACE FUNCTION immo_p2_index_effective(p_clause lease_index_clauses_immo, p_receipt date, p_residential boolean, p_region text) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_off   integer;
    v_stat  integer := COALESCE(immo_legal_num('immo.557b.effective_month_offset', COALESCE(p_region, 'DE'), p_receipt), 2)::integer;
    v_eff   date;
    v_hint  text;
BEGIN
    v_off := CASE p_clause.effective_rule_code
                 WHEN 'next_month_after_receipt' THEN 1
                 WHEN 'months_after_receipt' THEN COALESCE(p_clause.effective_months, v_stat)
                 ELSE v_stat END;
    IF p_residential AND v_off < v_stat THEN
        v_hint := 'statutory_effective_used';
        v_off := v_stat;
    END IF;
    v_eff := immo_p2_add_months(immo_p2_first_of(p_receipt), v_off);
    RETURN jsonb_build_object('effective_from', v_eff, 'month_offset', v_off, 'hint', v_hint, 'rule_code', p_clause.effective_rule_code);
END
$$;

-- Indexmiete: neue Miete aus Basisindex und aktuellem Index; fehlender Indexmonat ergibt NULL und einen Befund
CREATE OR REPLACE FUNCTION immo_index_rent(p_clause integer, p_as_of date DEFAULT CURRENT_DATE, p_ref_month date DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_cl      lease_index_clauses_immo%ROWTYPE;
    v_as_of   date := immo_p2_chk_date(COALESCE(p_as_of, CURRENT_DATE), 'as_of');
    v_c       contracts_immo%ROWTYPE;
    v_resid   boolean;
    v_region  text;
    v_last    rent_increases_immo%ROWTYPE;
    v_base_m  date;
    v_base_v  numeric;
    v_new_m   date;
    v_new_v   numeric;
    v_prov    boolean;
    v_cur     numeric;
    v_item_id integer;
    v_chg_pct numeric;
    v_chg_pts numeric;
    v_reached boolean := true;
    v_new_rent numeric;
    v_findings jsonb := '[]'::jsonb;
    v_hints   jsonb := '[]'::jsonb;
    v_eff     jsonb;
    v_lock_until date;
    v_anchor  date;
    v_missing date[];
    v_m       date;
    v_pass    numeric;
BEGIN
    SELECT * INTO v_cl FROM lease_index_clauses_immo WHERE id = p_clause;
    IF NOT FOUND THEN PERFORM immo_raise('index_clause_not_found', 'Indexklausel nicht gefunden', jsonb_build_object('clause_id', p_clause)); END IF;
    v_c := immo_p2_contract(v_cl.contract_id);
    v_resid := EXISTS (SELECT 1 FROM leases_immo l WHERE l.contract_id = v_c.id AND l.usage_class_code = 'residential');
    v_region := immo_p2_region_of_contract(v_c.id, v_as_of);
    v_pass := COALESCE(v_cl.pass_through_pct, 100);

    -- Basis: letzte wirksame Anpassung dieser Klausel (wenn die Klausel neu basiert), sonst Ausgangsindex der Klausel
    SELECT * INTO v_last FROM rent_increases_immo ri
     WHERE ri.lease_index_clause_id = p_clause AND ri.status_code = 'effective' AND ri.index_new_value IS NOT NULL
     ORDER BY ri.effective_from DESC NULLS LAST, ri.id DESC LIMIT 1;
    IF FOUND AND COALESCE(v_cl.rebase_on_adjustment, true) THEN
        v_base_m := v_last.index_new_month; v_base_v := v_last.index_new_value; v_anchor := v_last.effective_from;
    ELSE
        v_base_m := v_cl.base_month;
        v_base_v := COALESCE(v_cl.base_value, immo_index_value(v_cl.series_code, v_cl.base_month));
        SELECT MAX(i.valid_from) INTO v_anchor FROM contract_items_immo i
         WHERE i.contract_id = v_c.id AND i.item_type_code = v_cl.item_type_code AND i.position_no = v_cl.position_no AND NOT i.is_planned AND i.valid_from <= v_as_of;
        v_anchor := GREATEST(v_anchor, v_cl.valid_from);
    END IF;
    IF v_base_v IS NULL THEN
        v_findings := v_findings || jsonb_build_array(jsonb_build_object('code', 'index_base_missing', 'severity', 'block', 'message', 'Der Ausgangsindex fehlt (Bezugsmonat ohne Wert in der Reihe)'));
    END IF;

    -- neuer Indexstand: verlangter Monat oder jüngster veröffentlichter Wert (nicht in der Zukunft)
    IF p_ref_month IS NOT NULL THEN
        v_new_m := immo_p2_first_of(p_ref_month);
        v_new_v := immo_index_value(v_cl.series_code, v_new_m);
        IF v_new_v IS NULL THEN
            v_findings := v_findings || jsonb_build_array(jsonb_build_object('code', 'index_gap', 'severity', 'block', 'month', v_new_m,
                           'message', 'Für den verlangten Monat liegt kein Indexwert vor; es wird nichts geschätzt'));
        END IF;
    ELSE
        SELECT v.ref_month, v.value, COALESCE(v.is_provisional, false) INTO v_new_m, v_new_v, v_prov
          FROM index_values_immo v
         WHERE v.series_code = v_cl.series_code AND v.ref_month <= immo_p2_first_of(v_as_of) AND (v.published_on IS NULL OR v.published_on <= v_as_of)
         ORDER BY v.ref_month DESC LIMIT 1;
        IF v_new_v IS NULL THEN
            v_findings := v_findings || jsonb_build_array(jsonb_build_object('code', 'index_gap', 'severity', 'block', 'message', 'Die Reihe enthält keinen Wert bis zum Stichtag'));
        ELSE
            -- Lücken zwischen dem jüngsten Wert und dem Vormonat des Stichtags melden (z. B. Monat noch nicht veröffentlicht)
            v_m := immo_p2_add_months(v_new_m, 1);
            WHILE v_m < immo_p2_first_of(v_as_of) AND COALESCE(cardinality(v_missing), 0) < 36 LOOP
                v_missing := array_append(v_missing, v_m);
                v_m := immo_p2_add_months(v_m, 1);
            END LOOP;
            IF v_missing IS NOT NULL THEN
                v_findings := v_findings || jsonb_build_array(jsonb_build_object('code', 'index_gap', 'severity', 'info', 'months', to_jsonb(v_missing),
                               'message', 'Für die genannten Monate liegt kein Indexwert vor; verwendet wird der jüngste vorhandene Wert'));
            END IF;
        END IF;
        IF COALESCE(v_prov, false) THEN
            v_hints := v_hints || to_jsonb('index_provisional'::text);
        END IF;
    END IF;

    -- aktuelle Miete der Position
    SELECT i.amount, i.id INTO v_cur, v_item_id FROM contract_items_immo i
     WHERE i.contract_id = v_c.id AND i.item_type_code = v_cl.item_type_code AND i.position_no = v_cl.position_no AND NOT i.is_planned
       AND i.valid_from <= v_as_of AND (i.valid_to IS NULL OR i.valid_to >= v_as_of)
     ORDER BY i.valid_from DESC LIMIT 1;
    IF v_cur IS NULL THEN
        v_findings := v_findings || jsonb_build_array(jsonb_build_object('code', 'no_rent', 'severity', 'block', 'message', 'Keine laufende Mietposition für die Indexklausel'));
    END IF;

    IF v_base_v IS NOT NULL AND v_new_v IS NOT NULL THEN
        v_chg_pct := (v_new_v / v_base_v - 1) * 100;
        v_chg_pts := v_new_v - v_base_v;
        IF v_cl.threshold_kind_code = 'percent' AND v_cl.threshold_value IS NOT NULL THEN
            v_reached := abs(v_chg_pct) >= v_cl.threshold_value;
        ELSIF v_cl.threshold_kind_code = 'points' AND v_cl.threshold_value IS NOT NULL THEN
            v_reached := abs(v_chg_pts) >= v_cl.threshold_value;
        END IF;
        IF v_cl.upwards_only AND v_new_v <= v_base_v THEN
            v_reached := false;
            v_hints := v_hints || to_jsonb('no_increase'::text);
        END IF;
        IF v_cur IS NOT NULL THEN
            -- Weitergabeanteil: nur dieser Teil der Indexänderung geht in die Miete (100 Prozent: Miete mal Neuindex durch Altindex)
            v_new_rent := round(v_cur * (1 + (v_new_v / v_base_v - 1) * v_pass / 100), 2);
        END IF;
    END IF;

    -- Sperrfrist zwischen zwei Anpassungen und Mindestlaufzeit
    IF v_anchor IS NOT NULL AND v_cl.lock_months IS NOT NULL THEN
        v_lock_until := immo_p2_add_months(immo_p2_first_of(v_anchor), v_cl.lock_months);
    END IF;
    v_eff := immo_p2_index_effective(v_cl, v_as_of, v_resid, v_region);
    IF v_lock_until IS NOT NULL AND (v_eff ->> 'effective_from')::date < v_lock_until THEN
        v_eff := v_eff || jsonb_build_object('effective_from', v_lock_until, 'pushed_by', 'lock_months');
    END IF;

    IF NOT v_resid THEN
        v_hints := v_hints || to_jsonb('commercial_index_review'::text);   -- § 3 PrKG und AGB-Kontrolle: anwaltlich prüfen
    END IF;
    IF v_cl.is_automatic THEN v_hints := v_hints || to_jsonb('automatic_adjustment'::text); END IF;
    IF COALESCE(v_prov, false) THEN NULL; END IF;

    RETURN immo_ok(jsonb_build_object(
        'clause_id', p_clause, 'contract_id', v_c.id, 'as_of', v_as_of, 'series_code', v_cl.series_code,
        'base_month', v_base_m, 'base_value', v_base_v, 'new_month', v_new_m, 'new_value', v_new_v, 'is_provisional', COALESCE(v_prov, false),
        'change_pct', round(v_chg_pct, 4), 'change_points', round(v_chg_pts, 3),
        'threshold_kind_code', v_cl.threshold_kind_code, 'threshold_value', v_cl.threshold_value, 'threshold_reached', v_reached,
        'pass_through_pct', v_pass, 'current_rent', v_cur, 'item_id', v_item_id,
        'new_rent', CASE WHEN v_reached THEN v_new_rent ELSE NULL END, 'increase_amount', CASE WHEN v_reached AND v_new_rent IS NOT NULL THEN v_new_rent - v_cur END,
        'effective_from', (v_eff ->> 'effective_from')::date, 'effective', v_eff, 'lock_until', v_lock_until,
        'findings', v_findings, 'hints', v_hints,
        'legal_review_note', v_cl.legal_review_note, 'requires_legal_review', NOT v_resid));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- immo_step_schedule: Staffelplan (§ 557a BGB)
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_step_schedule(p_contract integer, p_as_of date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_c        contracts_immo%ROWTYPE;
    v_as_of    date := immo_p2_chk_date(COALESCE(p_as_of, CURRENT_DATE), 'as_of');
    v_region   text;
    v_resid    boolean;
    v_min      integer;
    v_steps    jsonb := '[]'::jsonb;
    v_findings jsonb := '[]'::jsonb;
    r          record;
    v_prev_type text;
    v_prev_pos integer;
    v_prev_from date;
    v_has_prev boolean := false;
    v_item     integer;
BEGIN
    v_c := immo_p2_contract(p_contract);
    v_region := immo_p2_region_of_contract(p_contract, v_as_of);
    v_resid := EXISTS (SELECT 1 FROM leases_immo l WHERE l.contract_id = p_contract AND l.usage_class_code = 'residential');
    v_min := immo_legal_num('immo.557a.min_months_between_steps', v_region, v_as_of)::integer;

    FOR r IN SELECT s.* FROM lease_steps_immo s WHERE s.contract_id = p_contract ORDER BY s.item_type_code, s.position_no, s.step_no LOOP
        v_item := r.contract_item_id;
        v_steps := v_steps || jsonb_build_array(jsonb_build_object(
            'step_id', r.id, 'step_no', r.step_no, 'valid_from', r.valid_from, 'valid_to', r.valid_to, 'amount', r.amount, 'raise_amount', r.raise_amount,
            'is_euro_amount', r.is_euro_amount, 'contract_item_id', v_item,
            'status', CASE WHEN r.valid_from <= v_as_of THEN 'effective' ELSE 'planned' END));
        IF v_has_prev AND v_prev_type = r.item_type_code AND v_prev_pos = r.position_no THEN
            -- Abstand zur Vorstufe (§ 557a Abs. 2 Satz 1: mindestens ein Jahr, Wohnraum)
            IF v_resid AND v_min IS NOT NULL AND r.valid_from < immo_p2_add_months(v_prev_from, v_min) THEN
                v_findings := v_findings || jsonb_build_array(jsonb_build_object('code', 'step_gap_short', 'severity', 'warn', 'step_no', r.step_no,
                               'message', 'Zwischen zwei Staffelstufen liegen weniger als ' || v_min || ' Monate (§ 557a Abs. 2 BGB)'));
            END IF;
        END IF;
        IF v_resid AND NOT COALESCE(r.is_euro_amount, true) THEN
            v_findings := v_findings || jsonb_build_array(jsonb_build_object('code', 'step_not_euro', 'severity', 'warn', 'step_no', r.step_no,
                           'message', 'Die Staffel ist nicht als Euro-Betrag angegeben (§ 557a Abs. 1 BGB verlangt Betrag oder Erhöhung in Euro)'));
        END IF;
        IF v_item IS NULL THEN
            v_findings := v_findings || jsonb_build_array(jsonb_build_object('code', 'step_without_item', 'severity', 'info', 'step_no', r.step_no,
                           'message', 'Zur Stufe gibt es noch keine geplante Vertragsposition'));
        END IF;
        v_prev_type := r.item_type_code; v_prev_pos := r.position_no; v_prev_from := r.valid_from;
        v_has_prev := true;
    END LOOP;
    RETURN immo_ok(jsonb_build_object('contract_id', p_contract, 'as_of', v_as_of,
        'next_step', (SELECT s FROM jsonb_array_elements(v_steps) s WHERE s ->> 'status' = 'planned' ORDER BY (s ->> 'valid_from')::date LIMIT 1),
        'steps', v_steps, 'findings', v_findings, 'min_months_between_steps', v_min));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Kappungsgrenze und Vergleichsmiete
-- ---------------------------------------------------------------------------------------------------------------------

-- Kappungsprozentsatz einer Einheit zum Stichtag: 15 Prozent in der Gebietskulisse (Gemeinde-Parameter), sonst 20 Prozent (Bundeswert)
CREATE OR REPLACE FUNCTION immo_cap_pct(p_unit integer, p_date date DEFAULT CURRENT_DATE) RETURNS numeric LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_region text := immo_p2_region_of_unit(p_unit);
    v_muni   jsonb;
BEGIN
    v_muni := immo_legal_param('immo.558.cap_pct.municipality', v_region, COALESCE(p_date, CURRENT_DATE), '', NULL, false);
    IF COALESCE((v_muni ->> 'found')::boolean, true) AND NOT COALESCE((v_muni ->> 'from_default')::boolean, false) AND v_muni ->> 'value_numeric' IS NOT NULL THEN
        RETURN (v_muni ->> 'value_numeric')::numeric;
    END IF;
    RETURN immo_legal_num('immo.558.cap_pct', v_region, COALESCE(p_date, CURRENT_DATE));
END
$$;

-- Ortsübliche Vergleichsmiete der Einheit: Treffer nach Bezug (Einheit vor Haus vor Gebiet), Art der Quelle (Mietspiegel vor Datenbank
-- vor Gutachten vor eigenen Werten) und Stand; Portalschätzwerte und Marktberichte liefern nur einen Hinweis, nie einen Wert.
CREATE OR REPLACE FUNCTION immo_comparative_rent_for(p_unit integer, p_as_of date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_as_of  date := COALESCE(p_as_of, CURRENT_DATE);
    v_u      units_immo%ROWTYPE;
    v_b      buildings_immo%ROWTYPE;
    v_chain  text[];
    v_area   numeric;
    v_row    record;
    v_hint   jsonb := '[]'::jsonb;
BEGIN
    SELECT * INTO v_u FROM units_immo WHERE id = p_unit;
    IF NOT FOUND THEN PERFORM immo_raise('unit_not_found', 'Wohnung nicht gefunden', jsonb_build_object('unit_id', p_unit)); END IF;
    SELECT * INTO v_b FROM buildings_immo WHERE id = v_u.building_id;
    v_chain := immo_region_chain(COALESCE(v_b.municipality_code, 'DE'));
    v_area := COALESCE(immo_metric_value('living_area', v_as_of, p_unit), immo_metric_value('living_area_contract', v_as_of, p_unit));

    -- Portalwerte und Berichte nur als Hinweis
    IF EXISTS (SELECT 1 FROM comparative_rents_immo c JOIN comparative_rent_sources_immo s ON s.code = c.source_kind_code
                WHERE s.is_orientation_only AND (c.unit_id = p_unit OR c.building_id = v_b.id OR c.region_code = ANY (v_chain))
                  AND c.valid_from <= v_as_of AND (c.valid_to IS NULL OR c.valid_to >= v_as_of)) THEN
        v_hint := v_hint || to_jsonb('orientation_value_not_usable'::text);
    END IF;

    SELECT c.*, s.name AS source_name_cat, s.is_legal_means, s.sort AS source_sort,
           CASE WHEN c.unit_id = p_unit THEN 0 WHEN c.building_id = v_b.id THEN 1 ELSE 2 + COALESCE(array_position(v_chain, c.region_code), 9) END AS scope_rank
      INTO v_row
      FROM comparative_rents_immo c JOIN comparative_rent_sources_immo s ON s.code = c.source_kind_code
     WHERE s.is_legal_means
       AND COALESCE(c.usage_class_code, 'residential') = 'residential'
       AND (c.unit_id = p_unit OR c.building_id = v_b.id OR (c.unit_id IS NULL AND c.building_id IS NULL AND c.region_code = ANY (v_chain)))
       AND (c.unit_type_code IS NULL OR c.unit_type_code = v_u.unit_type_code)
       AND c.valid_from <= v_as_of AND (c.valid_to IS NULL OR c.valid_to >= v_as_of)
       AND (v_area IS NULL OR ((c.size_from_m2 IS NULL OR v_area >= c.size_from_m2) AND (c.size_to_m2 IS NULL OR v_area <= c.size_to_m2)))
       AND (v_b.year_built IS NULL OR ((c.year_built_from IS NULL OR v_b.year_built >= c.year_built_from) AND (c.year_built_to IS NULL OR v_b.year_built <= c.year_built_to)))
       AND COALESCE(c.rent_per_m2_mid, c.rent_per_m2_high, c.rent_per_m2_low) IS NOT NULL
     ORDER BY CASE WHEN c.unit_id = p_unit THEN 0 WHEN c.building_id = v_b.id THEN 1 ELSE 2 + COALESCE(array_position(v_chain, c.region_code), 9) END,
              s.sort, c.is_qualified DESC, COALESCE(c.reference_date, c.published_on, c.valid_from) DESC, c.id DESC
     LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('found', false, 'unit_id', p_unit, 'as_of', v_as_of, 'hints', v_hint || to_jsonb('no_comparative_rent'::text));
    END IF;
    RETURN jsonb_build_object('found', true, 'unit_id', p_unit, 'as_of', v_as_of, 'comparative_rent_id', v_row.id,
        'per_m2_low', v_row.rent_per_m2_low, 'per_m2_mid', COALESCE(v_row.rent_per_m2_mid, v_row.rent_per_m2_high, v_row.rent_per_m2_low), 'per_m2_high', v_row.rent_per_m2_high,
        'source_kind', v_row.source_kind_code, 'source_name', COALESCE(v_row.source_name, v_row.source_name_cat), 'is_qualified', COALESCE(v_row.is_qualified, false),
        'usable_as_justification', v_row.is_legal_means, 'reference_date', v_row.reference_date, 'published_on', v_row.published_on, 'hints', v_hint);
END
$$;

-- Vergleichswohnungen aus dem eigenen Bestand (§ 558a Abs. 2 Nr. 4 BGB): gleiche Gemeinde und Einheitenart, Größe und Baujahr in Grenzen,
-- jüngere Miete; ohne Mieternamen, damit nur die Wohnung (nicht der Mieter) bezeichnet wird.
CREATE OR REPLACE FUNCTION immo_comparables_suggest(p_unit integer, p_limit integer DEFAULT 6) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_u       units_immo%ROWTYPE;
    v_b       buildings_immo%ROWTYPE;
    v_area    numeric;
    v_years   numeric;
    v_res     jsonb;
    v_size_pct numeric := COALESCE(immo_setting('rent_comparables_size_pct')::numeric, 25);
    v_year_tol integer := COALESCE(immo_setting('rent_comparables_year_tolerance')::integer, 15);
BEGIN
    SELECT * INTO v_u FROM units_immo WHERE id = p_unit;
    IF NOT FOUND THEN PERFORM immo_raise('unit_not_found', 'Wohnung nicht gefunden', jsonb_build_object('unit_id', p_unit)); END IF;
    SELECT * INTO v_b FROM buildings_immo WHERE id = v_u.building_id;
    v_area := COALESCE(immo_metric_value('living_area', CURRENT_DATE, p_unit), immo_metric_value('living_area_contract', CURRENT_DATE, p_unit));
    v_years := immo_p4_preq('rent.comparative_rent_years', CURRENT_DATE, NULL, COALESCE(v_b.municipality_code, 'DE'));

    SELECT COALESCE(jsonb_agg(x.j ORDER BY x.dist), '[]'::jsonb) INTO v_res FROM (
        SELECT jsonb_build_object('unit_id', u2.id, 'contract_id', c.id, 'is_own_stock', true, 'street', b2.street, 'zipcode', b2.zipcode, 'city', b2.city,
                   'location_text', u2.name, 'living_area_m2', a2.value, 'year_built', b2.year_built, 'rent_net', round(immo_p2_net_rent_on(c.id, CURRENT_DATE), 2),
                   'rent_per_m2', CASE WHEN a2.value > 0 THEN round(immo_p2_net_rent_on(c.id, CURRENT_DATE) / a2.value, 4) END,
                   'rent_since', (SELECT MAX(i.valid_from) FROM contract_items_immo i JOIN contract_item_types_immo t ON t.code = i.item_type_code
                                   WHERE i.contract_id = c.id AND NOT i.is_planned AND COALESCE(i.counts_as_net_cold_rent, t.is_net_cold_rent) AND i.valid_from <= CURRENT_DATE)) AS j,
               abs(COALESCE(a2.value, 0) - COALESCE(v_area, 0)) AS dist
          FROM units_immo u2
          JOIN buildings_immo b2 ON b2.id = u2.building_id
          JOIN contract_objects_immo o ON o.unit_id = u2.id AND o.object_role_code = 'main' AND o.valid_from <= CURRENT_DATE AND (o.valid_to IS NULL OR o.valid_to >= CURRENT_DATE)
          JOIN contracts_immo c ON c.id = o.contract_id AND c.status_code = 'active'
          JOIN leases_immo l ON l.contract_id = c.id AND l.usage_class_code = 'residential' AND NOT COALESCE(l.is_price_bound, false) AND NOT COALESCE(l.is_free_of_charge, false)
          LEFT JOIN LATERAL (SELECT immo_metric_value('living_area', CURRENT_DATE, u2.id) AS value) a2 ON true
         WHERE u2.id <> p_unit AND u2.unit_type_code = v_u.unit_type_code
           AND COALESCE(b2.municipality_code, '') = COALESCE(v_b.municipality_code, '')
           AND (v_area IS NULL OR a2.value IS NULL OR abs(a2.value - v_area) <= v_area * v_size_pct / 100)
           AND (v_b.year_built IS NULL OR b2.year_built IS NULL OR abs(b2.year_built - v_b.year_built) <= v_year_tol)
           AND immo_p2_net_rent_on(c.id, CURRENT_DATE) IS NOT NULL
           -- nur Mieten, die innerhalb des Betrachtungszeitraums vereinbart oder geändert wurden (§ 558 Abs. 2 BGB)
           AND (SELECT MAX(i.valid_from) FROM contract_items_immo i JOIN contract_item_types_immo t ON t.code = i.item_type_code
                 WHERE i.contract_id = c.id AND NOT i.is_planned AND COALESCE(i.counts_as_net_cold_rent, t.is_net_cold_rent) AND i.valid_from <= CURRENT_DATE)
               >= immo_p2_add_months(CURRENT_DATE, -(v_years * 12)::integer)
         ORDER BY abs(COALESCE(a2.value, 0) - COALESCE(v_area, 0)), u2.id
         LIMIT GREATEST(COALESCE(p_limit, 6), 1)) x;
    RETURN immo_ok(jsonb_build_object('unit_id', p_unit, 'comparables', v_res,
        'hints', jsonb_build_array('identifiable_without_tenant_name', 'min_three_comparables')));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Fristen der Mieterhöhung (§ 558b BGB u. a.); die Versätze stehen in increase_kinds_immo und in Rechtsparametern
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_rent_increase_dates(p_receipt date, p_kind text DEFAULT 'sec_558', p_region text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_k       increase_kinds_immo%ROWTYPE;
    v_region  text := COALESCE(p_region, 'DE');
    v_eff_off integer;
    v_cons    integer;
    v_suit    integer;
    v_fm      date;
    v_consent date;
BEGIN
    IF p_receipt IS NULL THEN PERFORM immo_raise('param', 'Das Zugangsdatum fehlt'); END IF;
    PERFORM immo_p2_chk_date(p_receipt, 'receipt');
    SELECT * INTO v_k FROM increase_kinds_immo WHERE code = COALESCE(p_kind, 'sec_558');
    IF NOT FOUND THEN PERFORM immo_raise('increase_kind_unknown', 'Unbekannte Art der Mieterhöhung', jsonb_build_object('kind', p_kind)); END IF;
    -- Katalogwert, sonst Rechtsparameter (die Katalogspalten bleiben leer, wenn der Gesetzgeber den Wert ändert)
    v_eff_off := COALESCE(v_k.effective_month_offset, immo_legal_num('immo.558.effective_month_offset', v_region, p_receipt)::integer);
    v_cons := COALESCE(v_k.consent_period_months, immo_legal_num('immo.558.consent_months', v_region, p_receipt)::integer);
    v_suit := COALESCE(v_k.suit_period_months, immo_legal_num('immo.558.suit_months', v_region, p_receipt)::integer);
    v_fm := immo_p2_first_of(p_receipt);
    v_consent := immo_p2_last_of(immo_p2_add_months(v_fm, v_cons));
    RETURN immo_ok(jsonb_build_object(
        'kind', v_k.code, 'receipt', p_receipt,
        'effective_from', immo_p2_add_months(v_fm, v_eff_off),
        'consent_deadline', CASE WHEN v_k.needs_consent THEN v_consent END,
        'suit_deadline', CASE WHEN v_k.needs_consent THEN immo_p2_last_of(immo_p2_add_months(v_consent, v_suit)) END,
        'special_termination_until', CASE WHEN v_k.has_special_termination THEN v_consent END,
        -- § 561: Kündigung zum Ablauf des übernächsten Monats nach Ablauf der Erklärungsfrist (Monat der Erklärung plus zwei)
        'special_termination_end', CASE WHEN v_k.has_special_termination THEN immo_p2_last_of(immo_p2_add_months(v_consent, 2)) END,
        'needs_consent', v_k.needs_consent, 'legal_basis', v_k.legal_basis));
END
$$;

COMMENT ON FUNCTION immo_p2_pj_num(jsonb, text) IS 'Immo P2: liest eine Zahl aus einer Nutzlast; ungültige Werte ergeben einen Eingabefehler';
COMMENT ON FUNCTION immo_p2_first_of(date) IS 'Immo P2: Erster Tag des Monats';
COMMENT ON FUNCTION immo_p2_last_of(date) IS 'Immo P2: Letzter Tag des Monats';
COMMENT ON FUNCTION immo_p2_add_months(date, integer) IS 'Immo P2: Monate addieren, Tag auf das Monatsende des Zielmonats gekürzt';
COMMENT ON FUNCTION immo_p2_contract(integer) IS 'Immo P2: Vertragszeile lesen, sonst IMMO_CONTRACT_NOT_FOUND';
COMMENT ON FUNCTION immo_p2_unit_of(integer, date) IS 'Immo P2: Haupteinheit des Vertrags am Tag';
COMMENT ON FUNCTION immo_p2_region_of_unit(integer) IS 'Immo P2: Gebiet (Gemeinde des Hauses, sonst Bund) einer Einheit für die Vererbung der Rechtsparameter';
COMMENT ON FUNCTION immo_p2_region_of_contract(integer, date) IS 'Immo P2: Gebiet des Vertragsgegenstands';
COMMENT ON FUNCTION immo_p2_area(integer, date) IS 'Immo P2: Fläche des Vertragsgegenstands (Angabe am Gegenstand, sonst Wohnfläche der Einheit)';
COMMENT ON FUNCTION immo_p2_monthly(numeric, text) IS 'Immo P2: Betrag einer Position auf den Monat umgerechnet (Halbjahr, Vierteljahr, Jahr)';
COMMENT ON FUNCTION immo_p2_net_rent_on(integer, date) IS 'Immo P2: Nettokaltmiete eines Vertrags am Tag als Monatsbetrag, ungerundet';
COMMENT ON FUNCTION immo_rent_at(integer, date) IS 'Immo: Miete eines Vertrags an einem Tag je Position (Kaltmiete, Vorauszahlungen, Pauschalen, Umsatzsteuer) mit Änderungsgrund und Zahlern; ohne Position am Tag IMMO_NO_ITEM_ON_DATE';
COMMENT ON FUNCTION immo_rent_history(integer, boolean) IS 'Immo: Verlauf der Mietpositionen mit Änderungsgrund, Erhöhungsvorgang und den Kennzeichen für Wartefrist, Sperrfrist und Kappung';
COMMENT ON FUNCTION immo_index_value(text, date) IS 'Immo: Indexwert eines Monats; fehlt der Monat, NULL (keine Schätzung); Nachfolgerreihen über den Verkettungsfaktor';
COMMENT ON FUNCTION immo_p2_index_effective(lease_index_clauses_immo, date, boolean, text) IS 'Immo P2: Wirksamkeitstermin einer Indexanpassung nach der Regel der Klausel, bei Wohnraum mindestens nach § 557b Abs. 3 BGB';
COMMENT ON FUNCTION immo_index_rent(integer, date, date) IS 'Immo: Indexmiete aus Basisindex und aktuellem Index mit Schwelle in Prozent oder Punkten, Weitergabeanteil, Sperrfrist und Wirksamkeit; fehlender Monat ergibt NULL und einen Befund';
COMMENT ON FUNCTION immo_step_schedule(integer, date) IS 'Immo: Staffelplan eines Vertrags mit Status und Prüfung von Jahresabstand und Euro-Angabe (§ 557a BGB)';
COMMENT ON FUNCTION immo_cap_pct(integer, date) IS 'Immo: Kappungsgrenze (§ 558 Abs. 3 BGB) einer Einheit: Gemeinde-Parameter der Gebietskulisse, sonst Bundeswert';
COMMENT ON FUNCTION immo_comparative_rent_for(integer, date) IS 'Immo: ortsübliche Vergleichsmiete einer Einheit (Einheit vor Haus vor Gebiet; Mietspiegel vor Datenbank vor Gutachten); Portalwerte nur als Hinweis';
COMMENT ON FUNCTION immo_comparables_suggest(integer, integer) IS 'Immo: Vorschlag von Vergleichswohnungen aus dem eigenen Bestand (Gemeinde, Art, Größe, Baujahr, jüngere Miete), ohne Mietername';
COMMENT ON FUNCTION immo_rent_increase_dates(date, text, text) IS 'Immo: Fristen einer Mieterhöhung aus dem Zugang (Wirksamwerden, Zustimmungsfrist, Klagefrist, Sonderkündigung nach § 561) mit Versätzen aus Katalog und Rechtsparametern';
