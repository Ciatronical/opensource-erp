-- p9e-fixes.sql: Nachbesserungen aus dem Praxistest der Abrechnungs-Oberfläche (Kostenpositionen vor der Berechnung, Entschuldigung der Verspätung,
-- Anschreiben-Platzhalter, Mietername importierter Zeilen, Mieterstand-Klärung, Sperrfrist der Mieterhöhung). Geändert wurde je Fall in der Ursprungsdatei
-- (p1b, p1g, p2b, p6e, p9d); hier stehen nur die neuen Hilfen. Wird nach p9d geladen.

-- ---------------------------------------------------------------------------------------------------------------------
-- Kostenpositionen einer Abrechnung vor der ersten Berechnung
-- Auswahl wie Schritt 4 der Berechnung (immo_p1_step_costs): Status zählt in der Abrechnung, Zuordnung zum Kreis (Kreis selbst, Haus, Grundstück oder
-- Einheit des Kreises im Zeitraum; bei Aufteilungen genügt ein Teil im Umfang), angesetzter Anteil größer null (immo_p1_item_fraction).
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p9e_calc_items(p_settlement_id integer) RETURNS TABLE (o_item_id integer, o_base numeric, o_frac numeric, o_ratio numeric, o_prin text)
LANGUAGE plpgsql STABLE AS $$
DECLARE
    s settlements_immo%ROWTYPE;
    v_units integer[]; v_bld integer[]; v_plots integer[];
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_settlement_id;
    IF NOT FOUND THEN RETURN; END IF;
    SELECT COALESCE(array_agg(x.unit_id), '{}') INTO v_units FROM immo_p1_group_units_in(s.billing_group_id, s.period_from, s.period_to) x;
    SELECT COALESCE(array_agg(x.building_id), '{}') INTO v_bld FROM immo_p1_group_buildings(s.billing_group_id, s.period_from, s.period_to) x;
    SELECT COALESCE(array_agg(x.plot_id), '{}') INTO v_plots FROM immo_p1_group_plots(s.billing_group_id, s.period_from, s.period_to) x;
    RETURN QUERY
    SELECT r.id, r.base_amt, r.frac, r.ratio, r.prin
      FROM (SELECT ci.*, immo_p1_item_base_amount(ci, COALESCE(s.costs_gross, true)) AS base_amt,
                   COALESCE(NULLIF(ci.cost_principle_code, ''), s.cost_principle_code, 'accrual_by_period') AS prin
              FROM cost_items_immo ci JOIN cost_item_statuses_immo st ON st.code = ci.status_code AND st.counts_in_settlement) b
      CROSS JOIN LATERAL (SELECT b.id, b.base_amt, b.prin,
                                 immo_p1_item_fraction(b.prin, b.paid_on, b.invoice_date, b.period_from, b.period_to, s.period_from, s.period_to) AS frac,
                                 CASE WHEN NOT EXISTS (SELECT 1 FROM cost_item_splits_immo sp WHERE sp.cost_item_id = b.id) THEN
                                          CASE WHEN (b.billing_group_id = s.billing_group_id OR b.building_id = ANY (v_bld) OR b.plot_id = ANY (v_plots) OR b.unit_id = ANY (v_units)) THEN 1::numeric ELSE 0::numeric END
                                      ELSE (SELECT COALESCE(sum(rt.ratio), 0) FROM cost_item_splits_immo sp
                                              CROSS JOIN LATERAL (SELECT COALESCE(sp.share_pct / 100, sp.amount / NULLIF(b.base_amt, 0), 0) AS ratio) rt
                                             WHERE sp.cost_item_id = b.id
                                               AND ((CASE WHEN num_nonnulls(sp.plot_id, sp.billing_group_id, sp.building_id, sp.unit_id) > 0 THEN sp.billing_group_id ELSE b.billing_group_id END) = s.billing_group_id
                                                    OR (CASE WHEN num_nonnulls(sp.plot_id, sp.billing_group_id, sp.building_id, sp.unit_id) > 0 THEN sp.building_id ELSE b.building_id END) = ANY (v_bld)
                                                    OR (CASE WHEN num_nonnulls(sp.plot_id, sp.billing_group_id, sp.building_id, sp.unit_id) > 0 THEN sp.plot_id ELSE b.plot_id END) = ANY (v_plots)
                                                    OR (CASE WHEN num_nonnulls(sp.plot_id, sp.billing_group_id, sp.building_id, sp.unit_id) > 0 THEN sp.unit_id ELSE b.unit_id END) = ANY (v_units))) END AS ratio) r
     WHERE r.frac > 0 AND r.ratio > 0;
END
$$;
COMMENT ON FUNCTION immo_p9e_calc_items(integer) IS 'Kostenpositionen, die Schritt 4 der Berechnung für die Abrechnung ansetzt (Status zählt, Umfang des Kreises, Anteil größer null) mit Basisbetrag, Anteil und Anteil der im Umfang liegenden Aufteilungen; gleiche Hilfsfunktionen wie die Berechnung';

-- Vorschau der Kostenpositionen einer noch nicht berechneten Abrechnung, gleiche Felder wie immo_p9d_settlement_cost_items
CREATE OR REPLACE FUNCTION immo_p9e_cost_items_draft(p_settlement_id integer) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', ci.id, 'cost_item_id', ci.id, 'cost_type_code', ci.cost_type_code, 'cost_type_name', ct.name, 'label', ci.title, 'title', ci.title, 'invoice_no', ci.invoice_no,
               'amount', round(x.o_base * x.o_ratio * x.o_frac, 2), 'amount_applied', round(x.o_base * x.o_ratio * x.o_frac, 2),
               'amount_full', round(x.o_base * x.o_ratio, 2), 'amount_rest', round(x.o_base * x.o_ratio - x.o_base * x.o_ratio * x.o_frac, 2),
               'period_from', ci.period_from, 'period_to', ci.period_to,
               'allocable_share', CASE WHEN NOT (immo_p1_ct_allocable(ci.cost_type_code, NULL, s.period_to) OR immo_p1_ct_allocable(ci.cost_type_code, NULL, s.period_from)) THEN 0
                                       ELSE round((x.o_base - sign(x.o_base) * LEAST(abs(x.o_base), GREATEST(0, COALESCE(abs(ci.non_allocable_amount), abs(x.o_base) * COALESCE(ci.non_allocable_pct, 0) / 100, 0))))
                                                  * x.o_ratio * x.o_frac, 2) END,
               'allocation_key', jsonb_build_object('code', k.code, 'name', k.name),
               'has_document', (ci.document_id IS NOT NULL OR ci.ai_extraction_id IS NOT NULL OR ci.ap_id IS NOT NULL), 'document_id', ci.document_id, 'ap_id', ci.ap_id,
               'is_prorated', x.o_prin <> 'cash_basis' AND d.days_in < d.days_total, 'days_in', d.days_in, 'days_total', d.days_total, 'days_rest', d.days_total - d.days_in,
               'principle', x.o_prin, 'fraction', round(x.o_frac, 8), 'cash_date', CASE WHEN x.o_prin = 'cash_basis' THEN COALESCE(ci.paid_on, ci.invoice_date) END)
               ORDER BY ci.cost_type_code, ci.id), '[]'::jsonb)
      FROM settlements_immo s
      CROSS JOIN LATERAL immo_p9e_calc_items(s.id) x
      JOIN cost_items_immo ci ON ci.id = x.o_item_id
      LEFT JOIN cost_types_immo ct ON ct.code = ci.cost_type_code
      LEFT JOIN alloc_key_types_immo k ON k.code = ct.default_key_type_code
      CROSS JOIN LATERAL (SELECT ((ci.period_to - ci.period_from) + 1) AS days_total,
                                 GREATEST(0, LEAST(ci.period_to, s.period_to) - GREATEST(ci.period_from, s.period_from) + 1) AS days_in) d
     WHERE s.id = p_settlement_id
$$;
COMMENT ON FUNCTION immo_p9e_cost_items_draft(integer) IS 'Kostenpositionen einer noch nicht berechneten Abrechnung für die Oberfläche (gleiche Felder wie nach der Berechnung); Auswahl und Anteil wie in der Berechnung, Verteilerschlüssel aus der Kostenart';

-- Kostenpositionen für die Oberfläche: nach der Berechnung aus den Kostensummen, davor aus der Vorschau
CREATE OR REPLACE FUNCTION immo_p9e_settlement_cost_items(p_settlement_id integer) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN EXISTS (SELECT 1 FROM settlement_cost_totals_immo c WHERE c.settlement_id = p_settlement_id)
                THEN immo_p9d_settlement_cost_items(p_settlement_id) ELSE immo_p9e_cost_items_draft(p_settlement_id) END
$$;
COMMENT ON FUNCTION immo_p9e_settlement_cost_items(integer) IS 'Kostenpositionen einer Abrechnung für die Oberfläche: nach der Berechnung angesetzt (immo_p9d_settlement_cost_items), vorher als Vorschau (immo_p9e_cost_items_draft)';

-- ---------------------------------------------------------------------------------------------------------------------
-- Entschuldigung der Verspätung: Ist sie für die Mieterzeile möglich? {can_excuse, excuse_reason: {code, text}}
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p9e_excuse_info(p_settlement_id integer, p_tenant_id integer) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    s settlements_immo%ROWTYPE; t settlement_tenants_immo%ROWTYPE; v_code text; v_text text;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_settlement_id;
    SELECT * INTO t FROM settlement_tenants_immo WHERE id = p_tenant_id;
    IF COALESCE(s.is_imported, false) THEN
        v_code := 'imported';
        v_text := 'Bei einer nacherfassten Abrechnung wird die Verspätung nicht hier entschuldigt: Zustelldatum und Frist stammen aus der Altabrechnung. Ob der Vermieter die Verspätung nicht zu vertreten hat (§ 556 Abs. 3 Satz 3 BGB), ist dort zu prüfen und zu belegen.';
    ELSIF immo_p1g_excused(p_settlement_id, p_tenant_id) THEN
        v_code := 'already_excused'; v_text := 'Die Verspätung wurde für diese Zeile bereits als nicht zu vertreten bestätigt.';
    ELSIF NOT COALESCE(t.claim_capped, false) THEN
        v_code := 'not_capped'; v_text := 'Für diese Zeile wurde keine Nachforderung gekappt; es gibt nichts zu entschuldigen.';
    END IF;
    RETURN jsonb_build_object('can_excuse', v_code IS NULL, 'excuse_reason', CASE WHEN v_code IS NOT NULL THEN jsonb_build_object('code', v_code, 'text', v_text) END);
END
$$;
COMMENT ON FUNCTION immo_p9e_excuse_info(integer, integer) IS 'Ist die Entschuldigung der Verspätung (§ 556 Abs. 3 Satz 3 BGB) für die Mieterzeile möglich? {can_excuse, excuse_reason: {code (imported, already_excused, not_capped), text}}';

-- ---------------------------------------------------------------------------------------------------------------------
-- Mieter eines Vertrags und Name einer Mieterzeile
-- ---------------------------------------------------------------------------------------------------------------------
-- Hauptmieter des Vertrags am Stichtag, sonst der zuletzt gültige Mieter des Vertrags
CREATE OR REPLACE FUNCTION immo_p9e_contract_tenant(p_contract integer, p_on date) RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT COALESCE(immo_contract_tenant(p_contract, p_on),
                    (SELECT cp.party_id FROM contract_parties_immo cp WHERE cp.contract_id = p_contract AND cp.role_type_code IN ('tenant', 'co_tenant', 'lessee')
                      ORDER BY COALESCE(cp.valid_to, 'infinity'::date) DESC, (cp.role_type_code = 'co_tenant'), cp.is_primary DESC NULLS LAST, cp.id LIMIT 1))
$$;
COMMENT ON FUNCTION immo_p9e_contract_tenant(integer, date) IS 'Hauptmieter des Vertrags am Stichtag, sonst der zuletzt gültige Mieter des Vertrags';

-- Name der Mieterzeile: gespeicherter Empfängername, sonst Person der Zeile, sonst Hauptmieter des Vertrags zum Ende des Nutzungszeitraums (nur zur Laufzeit, ohne Datenänderung)
CREATE OR REPLACE FUNCTION immo_p9e_tenant_name(p_tenant_id integer) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT COALESCE(NULLIF(btrim(t.recipient_name), ''),
                    immo_party_name(COALESCE(t.party_id, CASE WHEN t.contract_id IS NOT NULL THEN immo_p9e_contract_tenant(t.contract_id, COALESCE(t.use_to, s.period_to)) END), COALESCE(t.use_to, s.period_to)))
      FROM settlement_tenants_immo t JOIN settlements_immo s ON s.id = t.settlement_id WHERE t.id = p_tenant_id
$$;
COMMENT ON FUNCTION immo_p9e_tenant_name(integer) IS 'Name der Mieterzeile: gespeicherter Empfängername, sonst Person der Zeile oder Hauptmieter des Vertrags zum Ende des Nutzungszeitraums';

-- ---------------------------------------------------------------------------------------------------------------------
-- Klärungspunkt "Mieterstand ungeklärt" erledigt sich mit der ersten Belegung oder dem ersten aktiven Vertrag der Einheit
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p9e_close_tenancy_clarification(p_unit_id integer, p_note text) RETURNS integer LANGUAGE plpgsql AS $$
DECLARE v_n integer;
BEGIN
    IF p_unit_id IS NULL THEN RETURN 0; END IF;
    UPDATE clarifications_immo c SET status_code = 'answered', answer_text = p_note, answer_value = to_jsonb(p_note), answered_at = now(), answered_by = immo_current_employee(), snoozed_until = NULL
     WHERE c.entity_type = 'unit' AND c.entity_id = p_unit_id AND c.topic_code = 'tenancy_status'
       AND c.status_code IN (SELECT cs.code FROM clarification_statuses_immo cs WHERE cs.is_open);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN v_n;
END
$$;
COMMENT ON FUNCTION immo_p9e_close_tenancy_clarification(integer, text) IS 'Markiert offene Klärungspunkte "Mieterstand ungeklärt" (tenancy_status) einer Einheit als beantwortet, mit Vermerk der Ursache';

CREATE OR REPLACE FUNCTION immo_p9e_trg_occupancy_tenancy() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_no text;
BEGIN
    SELECT c.contract_no INTO v_no FROM contracts_immo c WHERE c.id = NEW.contract_id;
    PERFORM immo_p9e_close_tenancy_clarification(NEW.unit_id,
        CASE WHEN NEW.contract_id IS NOT NULL THEN 'durch Vertrag ' || COALESCE(v_no, NEW.contract_id::text) || ' erledigt'
             ELSE 'durch Belegung (' || COALESCE((SELECT o.name FROM occupancy_statuses_immo o WHERE o.code = NEW.occupancy_status_code), NEW.occupancy_status_code) || ') erledigt' END);
    RETURN NEW;
END
$$;
DROP TRIGGER IF EXISTS trg_occupancies_immo_tenancy ON occupancies_immo;
CREATE TRIGGER trg_occupancies_immo_tenancy AFTER INSERT ON occupancies_immo FOR EACH ROW EXECUTE FUNCTION immo_p9e_trg_occupancy_tenancy();
COMMENT ON FUNCTION immo_p9e_trg_occupancy_tenancy() IS 'Trigger: eine neue Belegung erledigt den Klärungspunkt "Mieterstand ungeklärt" der Einheit';

-- aktiver Vertrag (belegender Vertragstyp, nicht Entwurf, Angebot oder storniert) mit Gegenstand Einheit
CREATE OR REPLACE FUNCTION immo_p9e_trg_contract_object_tenancy() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_no text;
BEGIN
    IF NEW.unit_id IS NULL THEN RETURN NEW; END IF;
    SELECT c.contract_no INTO v_no FROM contracts_immo c JOIN contract_types_immo ct ON ct.code = c.contract_type_code
     WHERE c.id = NEW.contract_id AND ct.occupies_object AND c.status_code NOT IN ('draft', 'offered', 'cancelled');
    IF FOUND THEN PERFORM immo_p9e_close_tenancy_clarification(NEW.unit_id, 'durch Vertrag ' || COALESCE(v_no, NEW.contract_id::text) || ' erledigt'); END IF;
    RETURN NEW;
END
$$;
DROP TRIGGER IF EXISTS trg_contract_objects_immo_tenancy ON contract_objects_immo;
CREATE TRIGGER trg_contract_objects_immo_tenancy AFTER INSERT OR UPDATE OF unit_id, contract_id ON contract_objects_immo FOR EACH ROW EXECUTE FUNCTION immo_p9e_trg_contract_object_tenancy();
COMMENT ON FUNCTION immo_p9e_trg_contract_object_tenancy() IS 'Trigger: ein aktiver Vertrag über eine Einheit erledigt den Klärungspunkt "Mieterstand ungeklärt" der Einheit';

-- Vertrag wird aktiv (Status wechselt aus Entwurf oder Angebot)
CREATE OR REPLACE FUNCTION immo_p9e_trg_contract_status_tenancy() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE o record;
BEGIN
    IF NEW.status_code IN ('draft', 'offered', 'cancelled') OR NEW.status_code IS NOT DISTINCT FROM OLD.status_code THEN RETURN NEW; END IF;
    IF NOT EXISTS (SELECT 1 FROM contract_types_immo ct WHERE ct.code = NEW.contract_type_code AND ct.occupies_object) THEN RETURN NEW; END IF;
    FOR o IN SELECT DISTINCT co.unit_id FROM contract_objects_immo co WHERE co.contract_id = NEW.id AND co.unit_id IS NOT NULL LOOP
        PERFORM immo_p9e_close_tenancy_clarification(o.unit_id, 'durch Vertrag ' || COALESCE(NEW.contract_no, NEW.id::text) || ' erledigt');
    END LOOP;
    RETURN NEW;
END
$$;
DROP TRIGGER IF EXISTS trg_contracts_immo_tenancy ON contracts_immo;
CREATE TRIGGER trg_contracts_immo_tenancy AFTER UPDATE OF status_code ON contracts_immo FOR EACH ROW EXECUTE FUNCTION immo_p9e_trg_contract_status_tenancy();
COMMENT ON FUNCTION immo_p9e_trg_contract_status_tenancy() IS 'Trigger: wird ein Vertrag aktiv, erledigt er den Klärungspunkt "Mieterstand ungeklärt" seiner Einheiten';

-- ---------------------------------------------------------------------------------------------------------------------
-- Klärungspunkte und Eigentümer: der Eigentümer einer Frage kommt aus ihr selbst oder wird aus der Sache abgeleitet, auf die sie sich bezieht
-- (Haus, Einheit, Vertrag, Messstelle, Abrechnung ...). Liste, Zähler und Dashboard rechnen alle über diese eine Quelle.
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p9e_clar_owner(p_entity_type text, p_entity_id bigint, p_owner_id integer) RETURNS integer LANGUAGE plpgsql STABLE AS $$
DECLARE v_owner integer;
BEGIN
    IF p_owner_id IS NOT NULL THEN RETURN p_owner_id; END IF;
    IF p_entity_type IS NULL OR p_entity_id IS NULL THEN RETURN NULL; END IF;
    BEGIN
        v_owner := NULLIF(immo_process_scope(p_entity_type, p_entity_id) ->> 'owner_id', '')::integer;
        IF v_owner IS NULL AND p_entity_type = 'plot' THEN
            SELECT o.holder_owner_id INTO v_owner FROM ownerships_immo o
             WHERE o.plot_id = p_entity_id AND o.valid_from <= CURRENT_DATE AND (o.valid_to IS NULL OR o.valid_to >= CURRENT_DATE) ORDER BY o.valid_from DESC LIMIT 1;
        END IF;
    EXCEPTION WHEN OTHERS THEN
        v_owner := NULL;
    END;
    RETURN v_owner;
END
$$;
COMMENT ON FUNCTION immo_p9e_clar_owner(text, bigint, integer) IS 'Eigentümer eines Klärungspunkts: eigener owner_id, sonst über entity_type und entity_id abgeleitet (immo_process_scope: Haus, Einheit, Vertrag, Messstelle, Abrechnung ...); NULL, wenn nicht ableitbar';

-- Zahl der aktiven Klärungspunkte (offen oder fällig zurückgestellt) eines Eigentümers (NULL = alle), im Sichtbereich des Mitarbeiters; die Quelle der Zähler fürs Dashboard
CREATE OR REPLACE FUNCTION immo_p9e_clar_count(p_owner integer DEFAULT NULL, p_blocking boolean DEFAULT false) RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT count(*)::integer FROM (SELECT immo_p9e_clar_owner(c.entity_type, c.entity_id, c.owner_id) AS o, c.blocks_finalize
              FROM clarifications_immo c WHERE c.status_code = 'open' OR (c.status_code = 'snoozed' AND c.snoozed_until <= CURRENT_DATE)) x
     WHERE (p_owner IS NULL OR x.o = p_owner) AND (NOT COALESCE(p_blocking, false) OR x.blocks_finalize)
       AND (immo_current_employee() IS NULL OR x.o IS NULL OR immo_owner_visible(x.o, immo_current_employee()))
$$;
COMMENT ON FUNCTION immo_p9e_clar_count(integer, boolean) IS 'Zahl der aktiven Klärungspunkte (offen oder fällig zurückgestellt), je Eigentümer (abgeleitet über die Sache) oder insgesamt, optional nur sperrende; gemeinsame Quelle von Liste, Boot-Zähler und Dashboard';

-- Aktive Klärungspunkte je Eigentümer als Objekt {owner_id: Zahl}; ohne ableitbaren Eigentümer unter "none"
CREATE OR REPLACE FUNCTION immo_p9e_clar_count_by_owner() RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_object_agg(COALESCE(x.o::text, 'none'), x.n), '{}'::jsonb)
      FROM (SELECT o, count(*) AS n FROM (SELECT immo_p9e_clar_owner(c.entity_type, c.entity_id, c.owner_id) AS o FROM clarifications_immo c
                                           WHERE c.status_code = 'open' OR (c.status_code = 'snoozed' AND c.snoozed_until <= CURRENT_DATE)) y
             WHERE immo_current_employee() IS NULL OR y.o IS NULL OR immo_owner_visible(y.o, immo_current_employee()) GROUP BY o) x
$$;
COMMENT ON FUNCTION immo_p9e_clar_count_by_owner() IS 'Aktive Klärungspunkte je Eigentümer als Objekt {owner_id: Zahl} (ohne ableitbaren Eigentümer: none)';

-- ---------------------------------------------------------------------------------------------------------------------
-- Formatierung und Bezeichnungen für Texte (deutsch): Geld "1.255,20 €", Datum "TT.MM.JJJJ", Sachen mit ihrer Bezeichnung statt interner Nummer
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_fmt_money(p_amount numeric) RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p_amount IS NULL THEN NULL
                ELSE CASE WHEN p_amount < 0 THEN '-' ELSE '' END
                     || replace(replace(replace(to_char(abs(round(p_amount, 2)), 'FM999,999,999,990.00'), ',', '#'), '.', ','), '#', '.') || ' €' END
$$;
COMMENT ON FUNCTION immo_fmt_money(numeric) IS 'Betrag deutsch formatiert für Texte: 1.255,20 € (zwei Nachkommastellen, Tausenderpunkt, Dezimalkomma)';

CREATE OR REPLACE FUNCTION immo_fmt_date(p_date date) RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT to_char(p_date, 'DD.MM.YYYY')
$$;
COMMENT ON FUNCTION immo_fmt_date(date) IS 'Datum deutsch formatiert für Texte: TT.MM.JJJJ';

-- Freitext nachträglich eindeutschen: "1255.20 EUR" wird "1.255,20 €", "2015-01-01" wird "01.01.2015" (Auffangnetz für Regeltexte, die Zahlen roh anhängen)
CREATE OR REPLACE FUNCTION immo_fmt_text(p_text text) RETURNS text LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v_t text := p_text; m text[]; n integer := 0;
BEGIN
    IF v_t IS NULL THEN RETURN NULL; END IF;
    LOOP
        m := regexp_match(v_t, '(?<![0-9.,])(-?[0-9]+(?:\.[0-9]+)?) EUR(?![A-Za-z])');
        EXIT WHEN m IS NULL OR n > 60;
        v_t := regexp_replace(v_t, '(?<![0-9.,])' || replace(m[1], '.', '\.') || ' EUR(?![A-Za-z])', immo_fmt_money(m[1]::numeric), '');
        n := n + 1;
    END LOOP;
    n := 0;
    LOOP   -- bereits deutsche Beträge ohne Tausenderpunkt: "1255,20 EUR" wird "1.255,20 €"
        m := regexp_match(v_t, '(?<![0-9.,])(-?[0-9]+),([0-9]{2}) EUR(?![A-Za-z])');
        EXIT WHEN m IS NULL OR n > 60;
        v_t := regexp_replace(v_t, '(?<![0-9.,])' || m[1] || ',' || m[2] || ' EUR(?![A-Za-z])', immo_fmt_money((m[1] || '.' || m[2])::numeric), '');
        n := n + 1;
    END LOOP;
    n := 0;
    LOOP
        m := regexp_match(v_t, '(?<![0-9-])([0-9]{4})-([0-9]{2})-([0-9]{2})(?![0-9])');
        EXIT WHEN m IS NULL OR n > 60;
        v_t := regexp_replace(v_t, '(?<![0-9-])' || m[1] || '-' || m[2] || '-' || m[3] || '(?![0-9])', m[3] || '.' || m[2] || '.' || m[1], '');
        n := n + 1;
    END LOOP;
    RETURN v_t;
END
$$;
COMMENT ON FUNCTION immo_fmt_text(text) IS 'Eindeutschen von Freitext: Beträge "1255.20 EUR" werden "1.255,20 €", ISO-Daten "2015-01-01" werden "01.01.2015"';

-- Bezeichnung einer Abrechnung: "Abrechnung <Kreis> <Jahr>" bei vollem Kalenderjahr, sonst mit Zeitraum
CREATE OR REPLACE FUNCTION immo_label_settlement(p_id integer) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT 'Abrechnung ' || COALESCE(NULLIF(g.name, ''), g.code, '#' || s.billing_group_id) || ' '
           || CASE WHEN s.period_from = make_date(EXTRACT(year FROM s.period_from)::integer, 1, 1) AND s.period_to = make_date(EXTRACT(year FROM s.period_from)::integer, 12, 31)
                   THEN EXTRACT(year FROM s.period_from)::integer::text
                   ELSE to_char(s.period_from, 'DD.MM.YYYY') || ' bis ' || to_char(s.period_to, 'DD.MM.YYYY') END
           || CASE WHEN COALESCE(s.version_no, 1) > 1 THEN ' (Fassung ' || s.version_no || ')' ELSE '' END
           || CASE WHEN s.scenario IS NOT NULL THEN ' [' || s.scenario || ']' ELSE '' END
      FROM settlements_immo s LEFT JOIN billing_groups_immo g ON g.id = s.billing_group_id WHERE s.id = p_id
$$;
COMMENT ON FUNCTION immo_label_settlement(integer) IS 'Bezeichnung einer Abrechnung: Abrechnung <Kreis> <Jahr> (volles Kalenderjahr) oder mit Zeitraum, Fassung und Szenario';

CREATE OR REPLACE FUNCTION immo_label_building(p_id integer) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT COALESCE(NULLIF(b.name, ''), b.code, '#' || b.id) FROM buildings_immo b WHERE b.id = p_id
$$;
COMMENT ON FUNCTION immo_label_building(integer) IS 'Bezeichnung eines Hauses (Name, sonst Kürzel)';

CREATE OR REPLACE FUNCTION immo_label_unit(p_id integer) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT COALESCE(NULLIF(u.name, ''), NULLIF(u.unit_no, ''), '#' || u.id) || COALESCE(', ' || immo_label_building(u.building_id), '') FROM units_immo u WHERE u.id = p_id
$$;
COMMENT ON FUNCTION immo_label_unit(integer) IS 'Bezeichnung einer Einheit mit Haus';

-- Vertrag mit Nummer und Mieter(n): "Vertrag REAL-01 (Mieter Muster)"
CREATE OR REPLACE FUNCTION immo_label_contract(p_id integer) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT 'Vertrag ' || COALESCE(NULLIF(c.contract_no, ''), '#' || c.id)
           || COALESCE((SELECT ' (' || string_agg(DISTINCT immo_party_name(cp.party_id), ', ') || ')' FROM contract_parties_immo cp
                         WHERE cp.contract_id = c.id AND cp.role_type_code IN ('tenant', 'co_tenant', 'lessee') AND immo_party_name(cp.party_id) IS NOT NULL), '')
      FROM contracts_immo c WHERE c.id = p_id
$$;
COMMENT ON FUNCTION immo_label_contract(integer) IS 'Bezeichnung eines Vertrags mit Vertragsnummer und Mietern; ohne Nummer die interne Nummer';

-- Bezeichnung einer beliebigen Sache (Entitätstyp und Id): eigene Bezeichnung für Vertrag, Einheit, Haus, Abrechnung, sonst die Bezeichnung der generischen Schicht
CREATE OR REPLACE FUNCTION immo_label_entity(p_entity_type text, p_entity_id bigint) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE v_tab text; v_pk text; v_lab text;
BEGIN
    IF p_entity_type IS NULL OR p_entity_id IS NULL THEN RETURN NULL; END IF;
    IF p_entity_type = 'contract' THEN RETURN immo_label_contract(p_entity_id::integer); END IF;
    IF p_entity_type = 'unit' THEN RETURN immo_label_unit(p_entity_id::integer); END IF;
    IF p_entity_type = 'building' THEN RETURN immo_label_building(p_entity_id::integer); END IF;
    IF p_entity_type = 'settlement' THEN RETURN immo_label_settlement(p_entity_id::integer); END IF;
    SELECT e.table_name, COALESCE(e.pk_column, 'id') INTO v_tab, v_pk FROM entity_types_immo e WHERE e.code = p_entity_type;
    IF v_tab IS NULL OR to_regclass(v_tab) IS NULL OR v_pk <> 'id' THEN RETURN NULL; END IF;
    EXECUTE format('SELECT %s FROM %I t WHERE t.id = $1', immo_gen_label_expr(v_tab, 't', 1), v_tab) INTO v_lab USING p_entity_id;
    RETURN v_lab;
EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END
$$;
COMMENT ON FUNCTION immo_label_entity(text, bigint) IS 'Bezeichnung einer Sache für Texte: Vertrag (Nummer, Mieter), Einheit, Haus, Abrechnung eigens, sonst die Bezeichnung der generischen Schicht; NULL, wenn unbekannt';

-- ---------------------------------------------------------------------------------------------------------------------
-- Fristen und Erinnerungen: eine Zählweise für Fristenseite und Dashboard
-- Arbeitslisten (offene Klärungspunkte, Empfehlungen, überfällige Sollstellungen) haben eigene Karten und sind keine Fristen; alle übrigen Quellen
-- zählen als Frist. Jede Erinnerung trägt dafür is_deadline. Die Quellen stehen hier fest, weil der Katalog reminder_sources_immo
-- Mandanten-Änderungen nicht überschreibt (Modus do_nothing).
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p9e_reminder_is_work_list(p_source text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
    SELECT p_source IN ('clarifications_open', 'recommendations_open', 'charges_overdue')
$$;
COMMENT ON FUNCTION immo_p9e_reminder_is_work_list(text) IS 'Erinnerungsquellen, die Arbeitslisten statt Fristen sind (Klärungspunkte, Empfehlungen, überfällige Sollstellungen): zählen nicht als Frist';

-- Zähler der Erinnerungen, eine Definition für Fristenseite und Dashboard (nur Fristen, ohne Zurückgestellte):
--   overdue = überfällig; today = heute fällig; this_week = heute bis in 7 Tagen (Einstellung reminder_horizon_week_days); next_30_days = heute bis in 30 Tagen
--   (reminder_horizon_month_days; enthält heute und diese Woche); later = noch weiter entfernt; unknown = Termin fehlt (kein Datum bekannt); snoozed = zurückgestellt.
--   due = Zustand "fällig" nach dem Katalog reminder_horizons_immo, upcoming = Zustand "anstehend", this_month = next_30_days (Altnamen, gleiche Definition).
-- work = Arbeitslisten je Quelle (nicht als Frist gezählt), all = alle Erinnerungen insgesamt.
CREATE OR REPLACE FUNCTION immo_p9e_reminder_counts(p_items jsonb, p_as_of date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE sql STABLE AS $$
    WITH i AS (SELECT r ->> 'state' AS st, NULLIF(r ->> 'due_on', '')::date AS due, COALESCE((r ->> 'is_deadline')::boolean, true) AS dl, r ->> 'source' AS src
                 FROM jsonb_array_elements(COALESCE(p_items, '[]'::jsonb)) r),
         w AS (SELECT COALESCE(immo_setting_num('reminder_horizon_week_days'), 7)::integer AS wk, COALESCE(immo_setting_num('reminder_horizon_month_days'), 30)::integer AS mo)
    SELECT jsonb_build_object(
        'overdue', count(*) FILTER (WHERE dl AND st = 'overdue'),
        'today', count(*) FILTER (WHERE dl AND st NOT IN ('snoozed', 'unknown') AND due = p_as_of),
        'this_week', count(*) FILTER (WHERE dl AND st NOT IN ('snoozed', 'unknown') AND due BETWEEN p_as_of AND p_as_of + (SELECT wk FROM w)),
        'next_30_days', count(*) FILTER (WHERE dl AND st NOT IN ('snoozed', 'unknown') AND due BETWEEN p_as_of AND p_as_of + (SELECT mo FROM w)),
        'later', count(*) FILTER (WHERE dl AND st NOT IN ('snoozed', 'unknown') AND due > p_as_of + (SELECT mo FROM w)),
        'unknown', count(*) FILTER (WHERE dl AND st = 'unknown'),
        'snoozed', count(*) FILTER (WHERE dl AND st = 'snoozed'),
        'due', count(*) FILTER (WHERE dl AND st = 'due'),
        'upcoming', count(*) FILTER (WHERE dl AND st = 'upcoming'),
        'this_month', count(*) FILTER (WHERE dl AND st NOT IN ('snoozed', 'unknown') AND due BETWEEN p_as_of AND p_as_of + (SELECT mo FROM w)),
        'work', COALESCE((SELECT jsonb_object_agg(x.src, x.n) FROM (SELECT src, count(*) AS n FROM i WHERE NOT dl AND st <> 'snoozed' GROUP BY src) x), '{}'::jsonb),
        'all', count(*))
      FROM i
$$;
COMMENT ON FUNCTION immo_p9e_reminder_counts(jsonb, date) IS 'Zähler der Erinnerungen in einer Definition (nur Fristen, ohne Zurückgestellte): overdue, today, this_week, next_30_days, later, unknown (Termin fehlt), snoozed, dazu work je Arbeitslisten-Quelle und all';

-- ---------------------------------------------------------------------------------------------------------------------
-- Importierte Alt-Abrechnungen: fehlen Gesamtkosten und Vermieteranteil im Kopf, werden sie zur Laufzeit aus den Mieterzeilen abgeleitet (ohne Datenänderung)
-- Gesamtkosten = Summe der Kostenanteile der Zeilen, Vermieteranteil = Gesamtkosten minus Mieteranteil (ohne Kopfwert also 0)
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p9e_settlement_totals(p_id integer) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object(
        'total_costs', COALESCE(s.total_costs, CASE WHEN COALESCE(s.is_imported, false) THEN COALESCE(s.total_tenant_share, x.tsum) END),
        'total_tenant_share', COALESCE(s.total_tenant_share, CASE WHEN COALESCE(s.is_imported, false) THEN x.tsum END),
        'total_landlord_share', COALESCE(s.total_landlord_share, CASE WHEN COALESCE(s.is_imported, false) AND x.tsum IS NOT NULL
                                         THEN COALESCE(s.total_costs, COALESCE(s.total_tenant_share, x.tsum)) - COALESCE(s.total_tenant_share, x.tsum) END),
        'totals_derived', COALESCE(s.is_imported, false) AND (s.total_costs IS NULL OR s.total_landlord_share IS NULL))
      FROM settlements_immo s
      LEFT JOIN LATERAL (SELECT sum(t.total_costs) AS tsum FROM settlement_tenants_immo t WHERE t.settlement_id = s.id) x ON true
     WHERE s.id = p_id
$$;
COMMENT ON FUNCTION immo_p9e_settlement_totals(integer) IS 'Summen einer Abrechnung für die Anzeige: bei importierten Abrechnungen ohne Kopfwerte aus den Mieterzeilen abgeleitet (total_costs, total_tenant_share, total_landlord_share, totals_derived)';
