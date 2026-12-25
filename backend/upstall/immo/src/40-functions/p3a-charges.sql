-- ============================================================================
-- Paket 3 (Teil a): Sollstellung, Kontenfindung, Mietkonto, offene Posten, Vorauszahlungen, Minderung
-- Eigentümer: Arbeitspaket 3. Fachbereich 30 (Zahlungen, Bank, Ergebnis), Funktionsverträge C1, C2, C6, C9, C10, C11.
--
-- Abweichungen vom Entwurf (Schema gewinnt):
--   * Der Zeitraum von immo_charges_generate gilt für den BEGINN der Teilperiode (Segmentbeginn), nicht für die Fälligkeit.
--     So erzeugt der Lauf für 01.03. bis 31.03. alle Märzperioden, gleich wie die Fälligkeit (Werktag, nachträglich) fällt.
--   * Eine rückwirkende Positionsänderung wird je Schlüssel (Position, Periodenbeginn) über die Summe aller nicht stornierten
--     Sollstellungen erkannt; die Reparatur legt Gegen-Sollstellung (negativ, reverses_charge_id) plus Neuanlage an (Herkunft
--     adjustment). Danach stimmt die Summe, ein erneuter Lauf bucht nichts mehr (idempotent).
--   * Zusätzliche Parameter am Ende von immo_charges_generate: p_repair, p_ignore_horizon.
--   * Stornierte Paare (Original und Gegen-Sollstellung) tragen den Status cancelled und gelten in Konto und offenen Posten nicht.
--   * Rücklastschriften werden über negative Zuordnungen gebucht (Original bleibt unverändert, nur die Summe ändert sich).
-- Regeln: nur CREATE OR REPLACE FUNCTION, Trigger mit DROP TRIGGER IF EXISTS, kein ALTER TABLE, Fehler nur über immo_raise.
-- ============================================================================

-- Gebietskürzel für Feiertage: Einstellung default_region_code (kein Gebiet: bundesweite Feiertage)
-- plpgsql statt sql: immo_setting steht in p5 und wird erst zur Laufzeit gebunden (Bau in Namensreihenfolge, frische Datenbank)
CREATE OR REPLACE FUNCTION immo_p3_region(p_owner_id integer) RETURNS text LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN NULLIF(btrim(immo_setting('default_region_code', p_owner_id)), '');
END
$$;

-- Ist der Zeitraum für den Eigentümer festgeschrieben und die Sperre für ihn aktiv (ledger_settings_immo.enforce_period_lock)?
CREATE OR REPLACE FUNCTION immo_p3_period_locked(p_owner_id integer, p_on date) RETURNS boolean LANGUAGE plpgsql STABLE AS $$
BEGIN   -- plpgsql statt sql: immo_period_is_closed steht in p7 (späte Bindung)
    RETURN p_owner_id IS NOT NULL AND p_on IS NOT NULL
       AND COALESCE((SELECT s.enforce_period_lock FROM ledger_settings_immo s
                      WHERE s.owner_id = p_owner_id AND s.valid_from <= p_on AND (s.valid_to IS NULL OR s.valid_to >= p_on)
                      ORDER BY s.valid_from DESC LIMIT 1), true)
       AND immo_period_is_closed(p_owner_id, p_on);
END
$$;

-- Einstellungen des Eigentümers zum Stichtag (jüngste gültige Zeile)
CREATE OR REPLACE FUNCTION immo_ledger_setting(p_owner_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS ledger_settings_immo LANGUAGE sql STABLE AS $$
    SELECT s.* FROM ledger_settings_immo s
     WHERE s.owner_id = p_owner_id AND s.valid_from <= p_on AND (s.valid_to IS NULL OR s.valid_to >= p_on)
     ORDER BY s.valid_from DESC, s.id DESC LIMIT 1
$$;

-- Rahmen des Kontenplans aus defaults.coa (SKR03, SKR04), sonst NULL = Profile aller Rahmen passen
CREATE OR REPLACE FUNCTION immo_p3_framework() RETURNS text LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN d.coa ILIKE '%skr03%' THEN 'skr03' WHEN d.coa ILIKE '%skr04%' THEN 'skr04' ELSE NULL END
      FROM (SELECT coa FROM defaults LIMIT 1) d
$$;

-- Steuerschlüssel zu Satz und Konto: zuerst der Steuerschlüssel des Kontos zum Stichtag (taxkeys), wenn der Satz passt,
-- sonst der Schlüssel der Ausgangs- bzw. Vorsteuer mit diesem Satz. NULL bei Satz 0 oder wenn nichts passt.
CREATE OR REPLACE FUNCTION immo_resolve_tax(p_chart_id integer, p_rate numeric, p_on date, p_expense boolean DEFAULT false) RETURNS integer LANGUAGE plpgsql STABLE AS $$
DECLARE v_tax integer;
BEGIN
    IF p_rate IS NULL OR p_rate = 0 THEN RETURN NULL; END IF;
    SELECT k.tax_id INTO v_tax FROM taxkeys k JOIN tax t ON t.id = k.tax_id
     WHERE k.chart_id = p_chart_id AND k.startdate <= COALESCE(p_on, CURRENT_DATE)
     ORDER BY k.startdate DESC, k.id DESC LIMIT 1;
    IF v_tax IS NOT NULL AND EXISTS (SELECT 1 FROM tax t WHERE t.id = v_tax AND abs(t.rate * 100 - p_rate) < 0.001 AND t.chart_id IS NOT NULL) THEN RETURN v_tax; END IF;
    SELECT t.id INTO v_tax FROM tax t JOIN chart c ON c.id = t.chart_id
     WHERE abs(t.rate * 100 - p_rate) < 0.001 AND c.link ~ (CASE WHEN p_expense THEN '(^|:)AP_tax($|:)' ELSE '(^|:)AR_tax($|:)' END)
     ORDER BY (t.taxdescription ~* '^(umsatzsteuer|vorsteuer)') DESC, t.id LIMIT 1;
    RETURN v_tax;
END
$$;

-- Fälligkeit aus Regel, Tag und Periode: n-ter Werktag mit Feiertagen (§ 556b Abs. 1 BGB, Samstagsregel als Rechtsparameter),
-- fester Tag, nachträglich am Periodenende oder n Tage danach, sonst Periodenbeginn
CREATE OR REPLACE FUNCTION immo_due_date(p_rule_code text, p_day integer, p_period_from date, p_period_to date, p_owner_id integer DEFAULT NULL) RETURNS date LANGUAGE plpgsql STABLE AS $$
DECLARE
    r       due_rules_immo%ROWTYPE;
    v_sat   boolean;
    v_n     integer;
    v_d     date;
    v_cnt   integer := 0;
    v_guard integer := 0;
BEGIN
    SELECT * INTO r FROM due_rules_immo WHERE code = COALESCE(p_rule_code, 'in_advance_first');
    IF NOT FOUND THEN RETURN p_period_from; END IF;
    IF r.code = 'in_advance_working_day' THEN
        v_sat := COALESCE(r.saturday_counts, immo_legal_bool('immo.556b.saturday_counts', 'DE', p_period_from, '', p_owner_id), false);
        v_n   := COALESCE(p_day, immo_legal_num('immo.556b.due_day', 'DE', p_period_from, '', p_owner_id)::integer, 3);
        v_d := p_period_from;
        WHILE v_guard < 400 LOOP
            v_guard := v_guard + 1;
            IF immo_is_workday(v_d, immo_p3_region(p_owner_id), v_sat) THEN
                v_cnt := v_cnt + 1;
                IF v_cnt >= v_n THEN RETURN v_d; END IF;
            END IF;
            v_d := v_d + 1;
        END LOOP;
        RETURN v_d;
    ELSIF r.code IN ('in_advance_day', 'fixed_date') THEN
        RETURN p_period_from + (GREATEST(COALESCE(p_day, 1), 1) - 1);
    ELSIF r.code = 'arrears_last_day' THEN
        RETURN p_period_to;
    ELSIF r.code = 'arrears_day' THEN
        RETURN p_period_to + COALESCE(p_day, 0);
    END IF;
    RETURN p_period_from;
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- C9 Kontenfindung: Konto und Steuerschlüssel aus den Buchungsprofilen (Daten), nie feste Kontonummern im Code
-- Eingabe: owner_id, plot_id, building_id, unit_id, contract_id, contract_type_code, item_type_code, charge_kind_code,
--          vat_treatment_code, vat_option, tax_rate, on, account_role_code (sonst aus Positions- bzw. Sollstellungsart)
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_posting_resolve(p_charge_context jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c        jsonb := COALESCE(p_charge_context, '{}'::jsonb);
    v_on     date := COALESCE(immo_pj_date(c, 'on'), CURRENT_DATE);
    v_role   text := immo_pj_text(c, 'account_role_code');
    v_item   text := immo_pj_text(c, 'item_type_code');
    v_kind   text := immo_pj_text(c, 'charge_kind_code');
    v_vat    text := immo_pj_text(c, 'vat_treatment_code');
    v_opt    boolean := immo_pj_bool(c, 'vat_option', false);
    v_rate   numeric := NULLIF(c ->> 'tax_rate', '')::numeric;
    v_owner  integer := immo_pj_int(c, 'owner_id');
    v_expense boolean;
    v_fw     text := COALESCE(immo_pj_text(c, 'framework_code'), immo_p3_framework());
    p        posting_profiles_immo%ROWTYPE;
    v_chart  integer;
    v_accno  text;
    v_tax    integer;
    v_warn   jsonb := '[]'::jsonb;
BEGIN
    IF v_role IS NULL AND v_item IS NOT NULL THEN
        SELECT m.account_role_code INTO v_role FROM charge_kind_item_types_immo m WHERE m.item_type_code = v_item AND m.account_role_code IS NOT NULL ORDER BY m.sort LIMIT 1;
    END IF;
    IF v_role IS NULL AND v_kind IS NOT NULL THEN
        SELECT k.default_account_role_code INTO v_role FROM charge_kinds_immo k WHERE k.code = v_kind;
    END IF;
    IF v_role IS NULL THEN
        RETURN jsonb_build_object('profile_id', NULL, 'role', NULL, 'warnings', jsonb_build_array(jsonb_build_object('code', 'NO_ROLE')));
    END IF;
    v_expense := COALESCE((SELECT k.direction_code = 'expense' FROM charge_kinds_immo k WHERE k.code = v_kind), false);

    SELECT pp.* INTO p FROM posting_profiles_immo pp
     WHERE pp.account_role_code = v_role
       AND pp.valid_from <= v_on AND (pp.valid_to IS NULL OR pp.valid_to >= v_on)
       AND (pp.framework_code IS NULL OR v_fw IS NULL OR pp.framework_code = v_fw)
       AND (pp.owner_id IS NULL OR pp.owner_id = v_owner)
       AND (pp.plot_id IS NULL OR pp.plot_id = immo_pj_int(c, 'plot_id'))
       AND (pp.building_id IS NULL OR pp.building_id = immo_pj_int(c, 'building_id'))
       AND (pp.unit_id IS NULL OR pp.unit_id = immo_pj_int(c, 'unit_id'))
       AND (pp.contract_id IS NULL OR pp.contract_id = immo_pj_int(c, 'contract_id'))
       AND (pp.contract_type_code IS NULL OR pp.contract_type_code = immo_pj_text(c, 'contract_type_code'))
       AND (pp.item_type_code IS NULL OR pp.item_type_code = v_item)
       AND (pp.charge_kind_code IS NULL OR pp.charge_kind_code = v_kind)
       AND (pp.vat_treatment_code IS NULL OR pp.vat_treatment_code = v_vat)
       AND (NOT COALESCE(pp.vat_option_only, false) OR v_opt)
     ORDER BY (CASE WHEN pp.contract_id IS NOT NULL THEN 5 WHEN pp.unit_id IS NOT NULL THEN 4 WHEN pp.building_id IS NOT NULL THEN 3
                    WHEN pp.plot_id IS NOT NULL THEN 2 WHEN pp.owner_id IS NOT NULL THEN 1 ELSE 0 END) DESC,
              (pp.item_type_code IS NOT NULL)::int + (pp.charge_kind_code IS NOT NULL)::int + (pp.vat_treatment_code IS NOT NULL)::int
                + (pp.contract_type_code IS NOT NULL)::int + COALESCE(pp.vat_option_only, false)::int DESC,
              pp.priority, pp.id
     LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('profile_id', NULL, 'role', v_role, 'warnings', jsonb_build_array(jsonb_build_object('code', 'NO_PROFILE', 'role', v_role)));
    END IF;

    v_chart := p.chart_id;
    v_accno := p.chart_accno;
    IF v_chart IS NULL AND v_accno IS NOT NULL THEN
        SELECT ch.id INTO v_chart FROM chart ch WHERE ch.accno = v_accno ORDER BY ch.id LIMIT 1;
        IF v_chart IS NULL THEN v_warn := v_warn || jsonb_build_object('code', 'CHART_NOT_FOUND', 'accno', v_accno); END IF;
    ELSIF v_chart IS NOT NULL AND v_accno IS NULL THEN
        SELECT ch.accno INTO v_accno FROM chart ch WHERE ch.id = v_chart;
    END IF;
    v_tax := p.tax_id;
    IF v_tax IS NULL AND v_chart IS NOT NULL THEN
        v_tax := immo_resolve_tax(v_chart, COALESCE(v_rate, p.tax_rate), v_on, v_expense);
    END IF;
    RETURN jsonb_build_object('role', v_role, 'chart_id', v_chart, 'chart_accno', v_accno, 'tax_id', v_tax,
                              'tax_rate', COALESCE(v_rate, p.tax_rate), 'profile_id', p.id, 'warnings', v_warn);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Wächter auf charges_immo: gebuchte Sollstellungen sind unveränderbar (CHG-IMMUTABLE), festgeschriebene Zeiträume gesperrt
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_guard_charge_change() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_booked boolean;
    v_old    charges_immo%ROWTYPE;
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF immo_p3_period_locked(NEW.owner_id, NEW.period_from) THEN
            PERFORM immo_raise('period_closed', 'Der Zeitraum ist abgeschlossen; dort lässt sich keine Forderung mehr anlegen', jsonb_build_object('period_from', NEW.period_from));
        END IF;
        IF NEW.gross_amount IS NOT NULL AND NEW.net_amount IS NOT NULL AND NEW.tax_amount IS NOT NULL AND abs(NEW.gross_amount - (NEW.net_amount + NEW.tax_amount)) > 0.01 THEN
            PERFORM immo_raise('charge_sum', 'Brutto muss Netto plus Steuer entsprechen', jsonb_build_object('gross', NEW.gross_amount, 'net', NEW.net_amount, 'tax', NEW.tax_amount));
        END IF;
        RETURN NEW;
    END IF;
    v_old := OLD;
    v_booked := EXISTS (SELECT 1 FROM payment_allocations_immo a WHERE a.charge_id = v_old.id)
             OR v_old.ar_id IS NOT NULL OR v_old.accrual_gl_id IS NOT NULL
             OR EXISTS (SELECT 1 FROM dunning_items_immo d WHERE d.charge_id = v_old.id);
    IF TG_OP = 'DELETE' THEN
        IF v_booked THEN
            PERFORM immo_raise('chg_immutable', 'Eine Forderung, zu der es schon Zahlungen, Buchungen oder Mahnungen gibt, lässt sich nicht mehr ändern; bitte stornieren und neu erfassen', jsonb_build_object('charge_id', v_old.id));
        END IF;
        IF immo_p3_period_locked(v_old.owner_id, v_old.period_from) THEN
            PERFORM immo_raise('period_closed', 'Der Zeitraum ist abgeschlossen und lässt sich nicht mehr ändern', jsonb_build_object('charge_id', v_old.id));
        END IF;
        RETURN OLD;
    END IF;
    -- UPDATE: Betrag, Zeitraum und Bezüge sind unveränderbar, sobald etwas daran hängt
    IF (NEW.gross_amount IS DISTINCT FROM OLD.gross_amount OR NEW.net_amount IS DISTINCT FROM OLD.net_amount OR NEW.tax_amount IS DISTINCT FROM OLD.tax_amount
        OR NEW.period_from IS DISTINCT FROM OLD.period_from OR NEW.period_to IS DISTINCT FROM OLD.period_to
        OR NEW.contract_id IS DISTINCT FROM OLD.contract_id OR NEW.contract_item_id IS DISTINCT FROM OLD.contract_item_id
        OR NEW.charge_kind_code IS DISTINCT FROM OLD.charge_kind_code OR NEW.chart_id IS DISTINCT FROM OLD.chart_id
        OR NEW.tax_id IS DISTINCT FROM OLD.tax_id) THEN
        IF v_booked THEN
            PERFORM immo_raise('chg_immutable', 'Eine Forderung, zu der es schon Zahlungen, Buchungen oder Mahnungen gibt, lässt sich nicht mehr ändern; bitte stornieren und neu erfassen', jsonb_build_object('charge_id', OLD.id));
        END IF;
        IF immo_p3_period_locked(OLD.owner_id, OLD.period_from) OR immo_p3_period_locked(NEW.owner_id, NEW.period_from) THEN
            PERFORM immo_raise('period_closed', 'Der Zeitraum ist abgeschlossen und lässt sich nicht mehr ändern', jsonb_build_object('charge_id', OLD.id));
        END IF;
    ELSIF (NEW.status_code IS DISTINCT FROM OLD.status_code OR NEW.cancelled_at IS DISTINCT FROM OLD.cancelled_at)
          AND immo_p3_period_locked(OLD.owner_id, OLD.period_from) THEN
        PERFORM immo_raise('period_closed', 'Der Zeitraum ist abgeschlossen; der Stand lässt sich nicht mehr ändern', jsonb_build_object('charge_id', OLD.id));
    END IF;
    RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS trg_charges_immo_guard ON charges_immo;
CREATE TRIGGER trg_charges_immo_guard BEFORE INSERT OR UPDATE OR DELETE ON charges_immo FOR EACH ROW EXECUTE FUNCTION immo_guard_charge_change();

-- Cache allocated_amount und settled_on je Sollstellung aus den nicht aufgehobenen Zuordnungen
CREATE OR REPLACE FUNCTION immo_alloc_cache() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_ids bigint[];
BEGIN
    v_ids := ARRAY[]::bigint[];
    IF TG_OP IN ('UPDATE', 'DELETE') AND OLD.charge_id IS NOT NULL THEN v_ids := v_ids || OLD.charge_id; END IF;
    IF TG_OP IN ('UPDATE', 'INSERT') AND NEW.charge_id IS NOT NULL THEN v_ids := v_ids || NEW.charge_id; END IF;
    IF array_length(v_ids, 1) IS NULL THEN RETURN COALESCE(NEW, OLD); END IF;
    UPDATE charges_immo c SET
        allocated_amount = COALESCE(s.total, 0),
        settled_on = CASE WHEN COALESCE(s.total, 0) = c.gross_amount AND c.gross_amount <> 0 THEN s.last_on ELSE NULL END
      FROM (SELECT ch.id, (SELECT sum(a.amount) FROM payment_allocations_immo a WHERE a.charge_id = ch.id AND a.reversed_at IS NULL) AS total,
                   (SELECT max(p.transdate) FROM payment_allocations_immo a JOIN payments_immo p ON p.id = a.payment_id WHERE a.charge_id = ch.id AND a.reversed_at IS NULL) AS last_on
              FROM charges_immo ch WHERE ch.id = ANY (v_ids)) s
     WHERE c.id = s.id AND (c.allocated_amount IS DISTINCT FROM COALESCE(s.total, 0) OR c.settled_on IS DISTINCT FROM
            (CASE WHEN COALESCE(s.total, 0) = c.gross_amount AND c.gross_amount <> 0 THEN s.last_on ELSE NULL END));
    RETURN COALESCE(NEW, OLD);
END
$$;

DROP TRIGGER IF EXISTS trg_payment_allocations_immo_cache ON payment_allocations_immo;
CREATE TRIGGER trg_payment_allocations_immo_cache AFTER INSERT OR UPDATE OR DELETE ON payment_allocations_immo FOR EACH ROW EXECUTE FUNCTION immo_alloc_cache();

-- ---------------------------------------------------------------------------------------------------------------------
-- C1 Sollstellungen erzeugen
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_charges_generate(
    p_period_from date, p_period_to date, p_owner_id integer DEFAULT NULL, p_building_id integer DEFAULT NULL, p_contract_id integer DEFAULT NULL,
    p_dry_run boolean DEFAULT false, p_employee_id integer DEFAULT NULL, p_repair boolean DEFAULT false, p_ignore_horizon boolean DEFAULT false
) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    c            record;
    i            record;
    v_run_id     integer;
    v_created    integer := 0;
    v_skipped    integer := 0;
    v_horizon_skipped integer := 0;
    v_total      numeric := 0;
    v_charges    jsonb := '[]'::jsonb;
    v_corr       jsonb := '[]'::jsonb;
    v_warn       jsonb := '[]'::jsonb;
    v_seen_warn  text[] := ARRAY[]::text[];
    v_expected   text[] := ARRAY[]::text[];
    v_cids       integer[] := ARRAY[]::integer[];
    v_months     integer;
    v_eff_from   date;
    v_eff_to     date;
    v_anchor     integer;
    v_idx        integer;
    v_ps         date;
    v_pe         date;
    v_seg_from   date;
    v_seg_to     date;
    v_factor     numeric;
    v_amount     numeric;
    v_base       numeric;
    v_rate       numeric;
    v_gross      numeric;
    v_net        numeric;
    v_tax        numeric;
    v_kind       text;
    v_kind_row   charge_kinds_immo%ROWTYPE;
    v_map        charge_kind_item_types_immo%ROWTYPE;
    v_item_type  contract_item_types_immo%ROWTYPE;
    v_due_rule   text;
    v_due_day    integer;
    v_due        date;
    v_vat        text;
    v_ctx        jsonb;
    v_res        jsonb;
    v_unit       integer;
    v_building   integer;
    v_plot       integer;
    v_party      integer;
    v_owner_party integer;
    v_set        ledger_settings_immo%ROWTYPE;
    v_horizon    date;
    v_cat        text;
    v_actual     numeric;
    v_base_id    bigint;
    v_exists_cnt integer;
    v_key        text;
    v_charge_id  bigint;
    v_wkey       text;
    e            record;
    v_new_id     bigint;
    v_counter    boolean;
    v_cap        integer := (CASE WHEN p_contract_id IS NULL THEN 500 ELSE 5000 END);   -- Obergrenze der gelieferten Zeilen (Nutzlast); mit Vertrag großzügiger
BEGIN
    IF p_period_from IS NULL OR p_period_to IS NULL OR p_period_to < p_period_from THEN
        PERFORM immo_raise('period_invalid', 'Der Zeitraum ist ungültig', jsonb_build_object('from', p_period_from, 'to', p_period_to));
    END IF;
    IF p_employee_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee_id::text, true); END IF;

    IF NOT p_dry_run THEN
        INSERT INTO charge_runs_immo (owner_id, building_id, contract_id, period_from, period_to, status_code, is_dry_run, started_at, params, employee_id)
        VALUES (p_owner_id, p_building_id, p_contract_id, p_period_from, p_period_to, 'running', false, now(),
                jsonb_build_object('repair', p_repair, 'ignore_horizon', p_ignore_horizon), COALESCE(p_employee_id, immo_current_employee()))
        RETURNING id INTO v_run_id;
    END IF;

    FOR c IN
        SELECT ct.*, cty.direction_code AS contract_direction, o.party_id AS owner_party_id
          FROM contracts_immo ct
          JOIN contract_types_immo cty ON cty.code = ct.contract_type_code
          LEFT JOIN owners_immo o ON o.id = ct.owner_id
         WHERE ct.status_code NOT IN ('draft', 'offered', 'cancelled')   -- Entwurf, Angebot und nie wirksam gewordene Verträge erzeugen nichts
           AND (p_owner_id IS NULL OR ct.owner_id = p_owner_id)
           AND (p_contract_id IS NULL OR ct.id = p_contract_id)
           AND ct.valid_from <= p_period_to AND (ct.valid_to IS NULL OR ct.valid_to >= p_period_from)
           AND (p_building_id IS NULL OR EXISTS (SELECT 1 FROM contract_objects_immo co LEFT JOIN units_immo u ON u.id = co.unit_id
                                                  WHERE co.contract_id = ct.id AND COALESCE(co.building_id, u.building_id) = p_building_id))
         ORDER BY ct.id
    LOOP
        IF c.owner_id IS NULL THEN
            v_warn := v_warn || jsonb_build_object('code', 'NO_OWNER', 'contract_id', c.id);
            CONTINUE;
        END IF;
        v_cids := v_cids || c.id;
        v_set := immo_ledger_setting(c.owner_id, p_period_from);
        v_horizon := (date_trunc('month', CURRENT_DATE) + (COALESCE(v_set.charge_horizon_months, 3) + 1) * interval '1 month' - interval '1 day')::date;

        FOR i IN
            SELECT it.* FROM contract_items_immo it
             WHERE it.contract_id = c.id AND NOT it.is_planned
               AND it.valid_from <= p_period_to AND (it.valid_to IS NULL OR it.valid_to >= p_period_from)
             ORDER BY it.position_no, it.valid_from, it.id
        LOOP
            SELECT * INTO v_item_type FROM contract_item_types_immo WHERE code = i.item_type_code;
            -- Sollstellungsart: bei Aufwandsverträgen die Aufwandsart
            SELECT * INTO v_map FROM charge_kind_item_types_immo m WHERE m.item_type_code = i.item_type_code ORDER BY m.sort LIMIT 1;
            IF NOT FOUND THEN
                v_wkey := 'NO_CHARGE_KIND:' || i.item_type_code;
                IF NOT v_wkey = ANY (v_seen_warn) THEN
                    v_seen_warn := v_seen_warn || v_wkey;
                    v_warn := v_warn || jsonb_build_object('code', 'NO_CHARGE_KIND', 'contract_id', c.id, 'item_type_code', i.item_type_code);
                END IF;
                CONTINUE;
            END IF;
            v_kind := CASE WHEN c.contract_direction = 'expense' AND v_map.expense_charge_kind_code IS NOT NULL THEN v_map.expense_charge_kind_code ELSE v_map.charge_kind_code END;
            SELECT * INTO v_kind_row FROM charge_kinds_immo WHERE code = v_kind;

            v_months := (SELECT b.months FROM billing_intervals_immo b WHERE b.code = COALESCE(i.interval_code, v_item_type.default_interval_code, 'monthly'));
            IF COALESCE(i.interval_code, v_item_type.default_interval_code, 'monthly') = 'per_use' THEN CONTINUE; END IF;   -- nach Inanspruchnahme: keine feste Sollstellung
            v_eff_from := GREATEST(i.valid_from, c.valid_from);
            v_eff_to   := CASE WHEN i.valid_to IS NULL THEN c.valid_to WHEN c.valid_to IS NULL THEN i.valid_to ELSE LEAST(i.valid_to, c.valid_to) END;

            v_due_rule := COALESCE(i.due_rule_code, c.due_rule_code);
            v_due_day  := COALESCE(i.due_day, c.due_day);
            IF v_due_rule IS NULL THEN
                v_wkey := 'NO_DUE_DAY:' || c.id;
                IF NOT v_wkey = ANY (v_seen_warn) THEN
                    v_seen_warn := v_seen_warn || v_wkey;
                    v_warn := v_warn || jsonb_build_object('code', 'NO_DUE_DAY', 'contract_id', c.id);
                END IF;
            END IF;

            -- Perioden der Position: einmalig = ein Segment, sonst Raster der Intervalle (Anker: erste Fälligkeitsmonat oder Positionsbeginn)
            IF v_months IS NULL THEN
                v_ps := v_eff_from; v_pe := COALESCE(v_eff_to, v_eff_from);
            ELSE
                v_anchor := COALESCE(i.first_due_month, extract(month FROM i.valid_from)::integer) - 1;
                v_idx := extract(year FROM v_eff_from)::integer * 12 + extract(month FROM v_eff_from)::integer - 1;
                v_idx := v_idx - ((((v_idx - v_anchor) % v_months) + v_months) % v_months);
                v_ps := make_date(v_idx / 12, (v_idx % 12) + 1, 1);
            END IF;

            LOOP
                IF v_months IS NOT NULL THEN
                    v_pe := (v_ps + v_months * interval '1 month' - interval '1 day')::date;
                END IF;
                EXIT WHEN v_ps > p_period_to;
                EXIT WHEN v_eff_to IS NOT NULL AND v_ps > v_eff_to;
                v_seg_from := GREATEST(v_ps, v_eff_from);
                v_seg_to   := CASE WHEN v_eff_to IS NULL THEN v_pe ELSE LEAST(v_pe, v_eff_to) END;
                IF v_seg_from >= p_period_from AND v_seg_from <= p_period_to AND v_seg_to >= v_seg_from THEN
                    v_key := i.id || '|' || v_seg_from;
                    v_expected := v_expected || v_key;
                    IF NOT p_ignore_horizon AND v_seg_from > v_horizon THEN
                        v_horizon_skipped := v_horizon_skipped + 1;
                    ELSE
                        -- Betrag der Periode (Positionsart: fest, Prozent einer anderen Position, Menge mal Preis oder Kennzahl mal Preis)
                        v_factor := CASE WHEN v_months IS NULL OR (v_seg_from = v_ps AND v_seg_to = v_pe) THEN 1
                                         ELSE (v_seg_to - v_seg_from + 1)::numeric / (v_pe - v_ps + 1) END;
                        SELECT co.unit_id, COALESCE(co.building_id, u.building_id) INTO v_unit, v_building
                          FROM contract_objects_immo co LEFT JOIN units_immo u ON u.id = co.unit_id
                         WHERE co.contract_id = c.id AND (i.contract_object_id IS NULL OR co.id = i.contract_object_id)
                           AND co.valid_from <= v_seg_from AND (co.valid_to IS NULL OR co.valid_to >= v_seg_from)
                         ORDER BY (co.id = i.contract_object_id) DESC NULLS LAST, (co.object_role_code = 'main') DESC, co.id LIMIT 1;
                        v_plot := (SELECT pb.plot_id FROM plot_buildings_immo pb WHERE pb.building_id = v_building ORDER BY pb.valid_from DESC LIMIT 1);
                        IF v_plot IS NULL THEN
                            SELECT co.plot_id INTO v_plot FROM contract_objects_immo co WHERE co.contract_id = c.id AND co.plot_id IS NOT NULL ORDER BY co.id LIMIT 1;
                        END IF;
                        v_amount := i.amount;
                        IF i.calc_mode_code = 'percent_of_item' AND i.percent_base_item_type_code IS NOT NULL THEN
                            v_base := immo_item_amount_on(c.id, i.percent_base_item_type_code, v_seg_from);
                            v_amount := COALESCE(v_base, 0) * COALESCE(i.percent_rate, 0) / 100;
                        ELSIF i.calc_mode_code <> 'fixed' AND i.unit_price IS NOT NULL THEN
                            IF i.metric_type_code IS NOT NULL THEN
                                v_amount := COALESCE(immo_metric_value(i.metric_type_code, v_seg_from, v_unit, v_building, v_plot), 0) * i.unit_price;
                            ELSE
                                v_amount := COALESCE(i.quantity, 1) * i.unit_price;
                            END IF;
                        END IF;
                        v_vat := NULL;
                        v_rate := COALESCE(i.tax_rate, 0);
                        IF v_rate = 0 THEN v_vat := 'exempt_4_12';
                        ELSIF c.vat_option THEN v_vat := 'option_9';
                        ELSIF EXISTS (SELECT 1 FROM vat_treatments_immo t WHERE t.code = 'taxable_' || round(v_rate)::text) THEN v_vat := 'taxable_' || round(v_rate)::text;
                        ELSE v_vat := 'option_9'; END IF;
                        IF COALESCE(i.amount_is_gross, false) THEN
                            v_gross := round(v_amount * v_factor, 2);
                            v_net := round(v_gross / (1 + v_rate / 100), 2);
                            v_tax := v_gross - v_net;
                        ELSE
                            v_net := round(v_amount * v_factor, 2);
                            v_tax := round(v_net * v_rate / 100, 2);
                            v_gross := v_net + v_tax;
                        END IF;

                        v_due := immo_due_date(v_due_rule, v_due_day, v_ps, v_pe, c.owner_id);
                        IF v_due < v_seg_from THEN v_due := v_seg_from; END IF;   -- Fälligkeit nie vor dem Leistungsbeginn

                        -- vorhandene Sollstellungen zum Schlüssel (Position, Periodenbeginn): Summe vergleichen
                        SELECT count(*), COALESCE(sum(x.gross_amount), 0), min(x.id) FILTER (WHERE x.origin_code = 'run' AND x.reverses_charge_id IS NULL)
                          INTO v_exists_cnt, v_actual, v_base_id
                          FROM charges_immo x
                         WHERE x.contract_item_id = i.id AND x.period_from = v_seg_from AND x.status_code <> 'cancelled' AND x.cancelled_at IS NULL;
                        IF v_exists_cnt > 0 THEN
                            v_skipped := v_skipped + 1;
                            IF abs(v_actual - v_gross) > 0.005 THEN
                                v_corr := v_corr || jsonb_build_object('charge_id', COALESCE(v_base_id, (SELECT min(id) FROM charges_immo WHERE contract_item_id = i.id AND period_from = v_seg_from)),
                                              'contract_id', c.id, 'contract_item_id', i.id, 'period_from', v_seg_from, 'expected', v_gross, 'actual', v_actual);
                            END IF;
                        ELSIF immo_p3_period_locked(c.owner_id, v_seg_from) THEN
                            v_warn := v_warn || jsonb_build_object('code', 'CLOSED_PERIOD', 'contract_id', c.id, 'period_from', v_seg_from);
                        ELSE
                            v_ctx := jsonb_build_object('owner_id', c.owner_id, 'plot_id', v_plot, 'building_id', v_building, 'unit_id', v_unit, 'contract_id', c.id,
                                'contract_type_code', c.contract_type_code, 'item_type_code', i.item_type_code, 'charge_kind_code', v_kind,
                                'vat_treatment_code', v_vat, 'vat_option', COALESCE(c.vat_option, false), 'tax_rate', v_rate, 'on', v_seg_from,
                                'account_role_code', v_map.account_role_code);
                            v_res := immo_posting_resolve(v_ctx);
                            IF v_res ->> 'profile_id' IS NULL THEN
                                v_wkey := 'NO_PROFILE:' || c.id || ':' || COALESCE(v_res ->> 'role', '');
                                IF NOT v_wkey = ANY (v_seen_warn) THEN
                                    v_seen_warn := v_seen_warn || v_wkey;
                                    v_warn := v_warn || jsonb_build_object('code', 'NO_PROFILE', 'contract_id', c.id, 'role', v_res ->> 'role');
                                END IF;
                            END IF;
                            IF i.tax_id IS NOT NULL THEN v_res := jsonb_set(v_res, '{tax_id}', to_jsonb(i.tax_id)); END IF;
                            SELECT cp.party_id INTO v_party FROM contract_parties_immo cp
                             WHERE cp.contract_id = c.id AND cp.party_id IS DISTINCT FROM c.owner_party_id
                               AND cp.valid_from <= v_seg_from AND (cp.valid_to IS NULL OR cp.valid_to >= v_seg_from)
                             ORDER BY COALESCE(cp.is_primary, false) DESC, cp.id LIMIT 1;
                            v_cat := COALESCE(i.pl_category_code, v_kind_row.pl_category_code);
                            IF NOT p_dry_run THEN
                                INSERT INTO charges_immo (contract_id, contract_item_id, owner_id, plot_id, building_id, unit_id, party_id, direction_code, charge_kind_code,
                                        origin_code, run_id, period_from, period_to, due_date, factor, net_amount, tax_rate, tax_amount, gross_amount,
                                        vat_treatment_code, account_role_code, posting_profile_id, chart_accno, chart_id, tax_id, pl_category_code, tax_year,
                                        status_code, allocation_rank, reference_text)
                                VALUES (c.id, i.id, c.owner_id, v_plot, v_building, v_unit, v_party, COALESCE(v_kind_row.direction_code, c.contract_direction, 'income'), v_kind,
                                        'run', v_run_id, v_seg_from, v_seg_to, v_due, v_factor, v_net, v_rate, v_tax, v_gross,
                                        v_vat, v_res ->> 'role', NULLIF(v_res ->> 'profile_id', '')::integer, v_res ->> 'chart_accno', NULLIF(v_res ->> 'chart_id', '')::integer,
                                        NULLIF(v_res ->> 'tax_id', '')::integer, v_cat, extract(year FROM v_seg_from)::integer,
                                        'open', v_kind_row.allocation_rank,
                                        trim(COALESCE(c.payment_reference, c.contract_no, '') || ' ' || to_char(v_seg_from, 'MM/YYYY')))
                                RETURNING id INTO v_charge_id;
                            ELSE
                                v_charge_id := NULL;
                            END IF;
                            v_created := v_created + 1;
                            v_total := v_total + v_gross;
                            IF jsonb_array_length(v_charges) < v_cap THEN
                                v_charges := v_charges || jsonb_build_object('id', v_charge_id, 'contract_id', c.id, 'contract_item_id', i.id, 'kind', v_kind,
                                    'item_type_code', i.item_type_code, 'settlement_kind_code', COALESCE(i.settlement_kind_code, v_item_type.settlement_kind_code), 'period_from', v_seg_from, 'period_to', v_seg_to,
                                    'due_date', v_due, 'net', v_net, 'tax', v_tax, 'gross', v_gross, 'factor', round(v_factor, 6));
                            END IF;
                        END IF;
                    END IF;
                END IF;
                IF v_months IS NULL THEN EXIT; END IF;
                v_ps := (v_ps + v_months * interval '1 month')::date;
            END LOOP;
        END LOOP;
    END LOOP;

    -- Sollstellungen im Zeitraum, die zu keiner Position mehr passen (Position nachträglich verkürzt oder entfernt)
    IF array_length(v_cids, 1) IS NOT NULL THEN
        FOR e IN
            SELECT x.contract_id, x.contract_item_id, x.period_from, sum(x.gross_amount) AS total, min(x.id) AS first_id
              FROM charges_immo x
             WHERE x.contract_id = ANY (v_cids) AND x.contract_item_id IS NOT NULL AND x.origin_code IN ('run', 'adjustment')
               AND x.period_from BETWEEN p_period_from AND p_period_to AND x.status_code <> 'cancelled' AND x.cancelled_at IS NULL
             GROUP BY x.contract_id, x.contract_item_id, x.period_from
            HAVING abs(sum(x.gross_amount)) > 0.005
        LOOP
            IF NOT (e.contract_item_id || '|' || e.period_from) = ANY (v_expected) AND NOT EXISTS (
                    SELECT 1 FROM contract_items_immo it WHERE it.id = e.contract_item_id AND it.is_planned) THEN
                v_corr := v_corr || jsonb_build_object('charge_id', e.first_id, 'contract_id', e.contract_id, 'contract_item_id', e.contract_item_id,
                                                       'period_from', e.period_from, 'expected', 0, 'actual', e.total);
            END IF;
        END LOOP;
    END IF;

    -- Reparatur: Gegen-Sollstellung über die Summe plus Neuanlage des erwarteten Betrags (nur auf Wunsch, nie im Probelauf)
    IF p_repair AND NOT p_dry_run AND jsonb_array_length(v_corr) > 0 THEN
        FOR e IN SELECT * FROM jsonb_to_recordset(v_corr) AS t(charge_id bigint, contract_id integer, contract_item_id integer, period_from date, expected numeric, actual numeric) LOOP
            SELECT * INTO c FROM charges_immo WHERE id = e.charge_id;
            IF NOT FOUND THEN CONTINUE; END IF;
            INSERT INTO charges_immo (contract_id, contract_item_id, owner_id, plot_id, building_id, unit_id, party_id, direction_code, charge_kind_code, origin_code, run_id,
                    period_from, period_to, due_date, factor, net_amount, tax_rate, tax_amount, gross_amount, vat_treatment_code, account_role_code, posting_profile_id,
                    chart_accno, chart_id, tax_id, pl_category_code, tax_year, status_code, reverses_charge_id, allocation_rank, reference_text, note)
            SELECT x.contract_id, x.contract_item_id, x.owner_id, x.plot_id, x.building_id, x.unit_id, x.party_id, x.direction_code, x.charge_kind_code, 'adjustment', v_run_id,
                   x.period_from, x.period_to, x.due_date, x.factor,
                   CASE WHEN x.gross_amount = 0 THEN 0 ELSE round(-e.actual * x.net_amount / x.gross_amount, 2) END,
                   x.tax_rate,
                   CASE WHEN x.gross_amount = 0 THEN 0 ELSE -e.actual - round(-e.actual * x.net_amount / x.gross_amount, 2) END,
                   -e.actual, x.vat_treatment_code, x.account_role_code, x.posting_profile_id, x.chart_accno, x.chart_id, x.tax_id, x.pl_category_code, x.tax_year,
                   'open', x.id, x.allocation_rank, x.reference_text, 'Gegenbuchung zur Korrektur einer rückwirkend geänderten Position'
              FROM charges_immo x WHERE x.id = e.charge_id;
            IF e.expected <> 0 THEN
                INSERT INTO charges_immo (contract_id, contract_item_id, owner_id, plot_id, building_id, unit_id, party_id, direction_code, charge_kind_code, origin_code, run_id,
                        period_from, period_to, due_date, factor, net_amount, tax_rate, tax_amount, gross_amount, vat_treatment_code, account_role_code, posting_profile_id,
                        chart_accno, chart_id, tax_id, pl_category_code, tax_year, status_code, allocation_rank, reference_text, note)
                SELECT x.contract_id, x.contract_item_id, x.owner_id, x.plot_id, x.building_id, x.unit_id, x.party_id, x.direction_code, x.charge_kind_code, 'adjustment', v_run_id,
                       x.period_from, x.period_to, x.due_date, x.factor,
                       CASE WHEN COALESCE(x.tax_rate, 0) = 0 THEN e.expected ELSE round(e.expected / (1 + x.tax_rate / 100), 2) END,
                       x.tax_rate,
                       e.expected - CASE WHEN COALESCE(x.tax_rate, 0) = 0 THEN e.expected ELSE round(e.expected / (1 + x.tax_rate / 100), 2) END,
                       e.expected, x.vat_treatment_code, x.account_role_code, x.posting_profile_id, x.chart_accno, x.chart_id, x.tax_id, x.pl_category_code, x.tax_year,
                       'open', x.allocation_rank, x.reference_text, 'Neuanlage nach rückwirkender Änderung der Position'
                  FROM charges_immo x WHERE x.id = e.charge_id;
            END IF;
            v_new_id := e.charge_id;
        END LOOP;
        v_corr := '[]'::jsonb;   -- repariert: nichts mehr zu melden
    END IF;

    IF NOT p_dry_run THEN
        UPDATE charge_runs_immo SET status_code = 'done', charges_created = v_created, charges_skipped = v_skipped, total_gross = v_total, finished_at = now()
         WHERE id = v_run_id;
    END IF;
    RETURN jsonb_build_object('run_id', v_run_id, 'dry_run', p_dry_run, 'created', v_created, 'skipped', v_skipped, 'skipped_horizon', v_horizon_skipped,
                              'total_gross', v_total, 'corrections_needed', v_corr, 'warnings', v_warn, 'charges', v_charges);
END
$$;

-- Vorschau der Sollstellung (Probelauf), Name aus der Vorgangsvorlage
CREATE OR REPLACE FUNCTION immo_charges_preview(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_p3_check('charge.write', p);
    RETURN immo_ok(immo_charges_generate(immo_pj_date(p, 'period_from'), immo_pj_date(p, 'period_to'), immo_pj_int(p, 'owner_id'), immo_pj_int(p, 'building_id'),
                   immo_pj_int(p, 'contract_id'), true, NULL, false, immo_pj_bool(p, 'ignore_horizon', false)));
EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
    -- Eingaben, die eine Bedingung der Datenbank verletzen (unbekannter Code, Zahl außerhalb des Bereichs, Fremdschlüssel): IMMO_PARAM statt PostgreSQL-Rohfehler
    PERFORM immo_raise('param', 'Die Eingabe ist ungültig (Wert, Code oder Verweis stimmt nicht)', jsonb_build_object('sqlstate', SQLSTATE));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Hilfsfunktionen: Vertragsbezug, Parteien, Schuldnername
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p3_contract_label(p_contract_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT COALESCE(
        (SELECT string_agg(immo_party_name(cp.party_id, p_on), ' / ' ORDER BY COALESCE(cp.is_primary, false) DESC, cp.id)
           FROM contract_parties_immo cp JOIN contracts_immo c ON c.id = cp.contract_id
           LEFT JOIN owners_immo o ON o.id = c.owner_id
          WHERE cp.contract_id = p_contract_id AND cp.party_id IS DISTINCT FROM o.party_id
            AND cp.valid_from <= p_on AND (cp.valid_to IS NULL OR cp.valid_to >= p_on)),
        (SELECT COALESCE(c.title, c.contract_no) FROM contracts_immo c WHERE c.id = p_contract_id))
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- C2 Mietkonto (Kontoauszug je Vertrag) mit Saldo, Guthaben, fällig, überfällig
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_account_statement(p_contract_id integer, p_from date DEFAULT NULL, p_to date DEFAULT NULL, p_basis text DEFAULT 'due') RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_c       contracts_immo%ROWTYPE;
    v_lines   jsonb;
    v_open    jsonb;
    v_bal     jsonb;
    v_plan    jsonb;
    v_parties jsonb;
    v_unit    text;
    v_today   date := CURRENT_DATE;
BEGIN
    SELECT * INTO v_c FROM contracts_immo WHERE id = p_contract_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vertrag nicht gefunden', jsonb_build_object('contract_id', p_contract_id)); END IF;
    IF p_basis NOT IN ('due', 'period') THEN PERFORM immo_raise('param', 'Die Basis muss due oder period sein', jsonb_build_object('basis', p_basis)); END IF;

    -- Zeilen: Sollstellungen (Soll) und Zuordnungen je Zahlung (Haben), laufender Saldo nach Datum, Soll vor Haben
    WITH ev AS (
        SELECT CASE WHEN p_basis = 'period' THEN ch.period_from ELSE ch.due_date END AS d, 0 AS ord, 'charge'::text AS type, ch.id AS id, NULL::bigint AS payment_id,
               ch.charge_kind_code AS kind, COALESCE(ch.reference_text, k.name) AS text,
               GREATEST(ch.gross_amount, 0) AS debit, GREATEST(-ch.gross_amount, 0) AS credit, ch.status_code AS status, NULL::text AS payer_role,
               ch.gross_amount AS delta
          FROM charges_immo ch JOIN charge_kinds_immo k ON k.code = ch.charge_kind_code
         WHERE ch.contract_id = p_contract_id AND ch.status_code <> 'cancelled' AND ch.cancelled_at IS NULL
        UNION ALL
        SELECT p.transdate, 1, CASE WHEN a.allocation_kind_code IN ('credit', 'credit_use') THEN 'credit' ELSE 'payment' END, NULL::bigint, p.id,
               a.allocation_kind_code, COALESCE(NULLIF(p.counterparty_name, ''), pt.name) || CASE WHEN p.is_chargeback THEN ' (Rücklastschrift)' ELSE '' END,
               GREATEST(-a.amount, 0), GREATEST(a.amount, 0), p.status_code, p.payer_role_code, -a.amount
          FROM payment_allocations_immo a JOIN payments_immo p ON p.id = a.payment_id JOIN payment_sources_immo pt ON pt.code = p.source_code
         WHERE p.contract_id = p_contract_id AND a.reversed_at IS NULL AND p.status_code <> 'reversed'
    ), f AS (
        SELECT *, sum(delta) OVER (ORDER BY d, ord, id NULLS LAST, payment_id NULLS LAST ROWS UNBOUNDED PRECEDING) AS balance
          FROM ev
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object('date', d, 'type', type, 'id', id, 'payment_id', payment_id, 'kind', kind, 'text', text,
                'debit', NULLIF(debit, 0), 'credit', NULLIF(credit, 0), 'balance', balance, 'status', status, 'payer_role', payer_role)
                ORDER BY d, ord, id NULLS LAST, payment_id NULLS LAST), '[]'::jsonb)
      INTO v_lines
      FROM f WHERE (p_from IS NULL OR d >= p_from) AND (p_to IS NULL OR d <= p_to);

    -- offene Posten, Guthaben, fällig, überfällig
    SELECT COALESCE(jsonb_agg(jsonb_build_object('charge_id', o.id, 'kind', o.charge_kind_code, 'open', o.open, 'due_date', o.due_date,
                'days_overdue', GREATEST(v_today - o.due_date, 0), 'status', o.status_code) ORDER BY o.due_date, o.id), '[]'::jsonb)
      INTO v_open
      FROM (SELECT ch.*, ch.gross_amount - COALESCE(ch.allocated_amount, 0) AS open FROM charges_immo ch
             WHERE ch.contract_id = p_contract_id AND ch.status_code NOT IN ('cancelled', 'written_off') AND ch.cancelled_at IS NULL) o
     WHERE o.open > 0;

    SELECT jsonb_build_object(
        'open',     GREATEST(COALESCE(sum(o.open), 0), 0),
        'credit',   GREATEST(COALESCE(-sum(o.open), 0), 0) + COALESCE((SELECT sum(a.amount) FROM payment_allocations_immo a JOIN payments_immo p ON p.id = a.payment_id
                      WHERE p.contract_id = p_contract_id AND a.charge_id IS NULL AND a.allocation_kind_code IN ('credit', 'credit_use') AND a.reversed_at IS NULL AND p.status_code <> 'reversed'), 0),
        'due_now',  GREATEST(COALESCE(sum(o.open) FILTER (WHERE o.due_date <= v_today), 0), 0),
        'overdue',  GREATEST(COALESCE(sum(o.open) FILTER (WHERE o.due_date < v_today), 0), 0))
      INTO v_bal
      FROM (SELECT ch.due_date, ch.gross_amount - COALESCE(ch.allocated_amount, 0) AS open FROM charges_immo ch
             WHERE ch.contract_id = p_contract_id AND ch.status_code NOT IN ('cancelled', 'written_off') AND ch.cancelled_at IS NULL) o;

    SELECT jsonb_agg(jsonb_build_object('party_id', cp.party_id, 'name', immo_party_name(cp.party_id, v_today), 'role', cp.role_type_code) ORDER BY COALESCE(cp.is_primary, false) DESC, cp.id)
      INTO v_parties FROM contract_parties_immo cp WHERE cp.contract_id = p_contract_id AND cp.valid_from <= v_today AND (cp.valid_to IS NULL OR cp.valid_to >= v_today);
    SELECT string_agg(COALESCE(immo_short_unit(u.id), u.name, u.unit_no), ', ' ORDER BY co.id) INTO v_unit
      FROM contract_objects_immo co JOIN units_immo u ON u.id = co.unit_id WHERE co.contract_id = p_contract_id AND co.object_role_code = 'main';
    SELECT jsonb_build_object('id', pp.id, 'kind', pp.kind_code, 'next_due', i.due_date, 'next_amount', i.amount - COALESCE(i.paid_amount, 0))
      INTO v_plan
      FROM payment_plans_immo pp JOIN LATERAL (SELECT * FROM payment_plan_installments_immo x WHERE x.payment_plan_id = pp.id AND COALESCE(x.paid_amount, 0) < x.amount ORDER BY x.due_date LIMIT 1) i ON true
     WHERE pp.contract_id = p_contract_id AND pp.status_code = 'active' ORDER BY pp.id DESC LIMIT 1;

    RETURN jsonb_build_object('contract', jsonb_build_object('id', v_c.id, 'no', v_c.contract_no, 'parties', COALESCE(v_parties, '[]'::jsonb), 'unit', v_unit),
                              'balance', v_bal, 'lines', v_lines, 'open_items', v_open, 'plan', v_plan, 'basis', p_basis);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- C6 Offene Posten: Alter, Mahnstufe, Summen je Vertrag und Alterungsliste
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_open_items(p_owner_id integer DEFAULT NULL, p_contract_id integer DEFAULT NULL, p_building_id integer DEFAULT NULL, p_stichtag date DEFAULT CURRENT_DATE, p_min_days integer DEFAULT 0) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_contracts jsonb;
    v_total     numeric;
    v_aging     jsonb;
    v_credit    numeric;
BEGIN
    WITH o AS (
        SELECT ch.id, ch.contract_id, ch.charge_kind_code, ch.due_date, ch.status_code, ch.direction_code, ch.owner_id, ch.building_id,
               ch.gross_amount - COALESCE(ch.allocated_amount, 0) AS open,
               p_stichtag - ch.due_date AS days_over
          FROM charges_immo ch JOIN charge_statuses_immo st ON st.code = ch.status_code
         WHERE ch.cancelled_at IS NULL AND st.counts_as_receivable AND ch.status_code <> 'cancelled'
           AND (p_owner_id IS NULL OR ch.owner_id = p_owner_id) AND (p_contract_id IS NULL OR ch.contract_id = p_contract_id)
           AND (p_building_id IS NULL OR ch.building_id = p_building_id)
           AND ch.due_date <= p_stichtag + 100000
    ), pos AS (SELECT * FROM o WHERE open <> 0 AND days_over >= COALESCE(p_min_days, 0))
    SELECT
        COALESCE(sum(open) FILTER (WHERE direction_code = 'income'), 0),
        jsonb_build_object('not_due', COALESCE(sum(open) FILTER (WHERE direction_code = 'income' AND days_over <= 0), 0),
            'd0_30', COALESCE(sum(open) FILTER (WHERE direction_code = 'income' AND days_over BETWEEN 1 AND 30), 0),
            'd31_60', COALESCE(sum(open) FILTER (WHERE direction_code = 'income' AND days_over BETWEEN 31 AND 60), 0),
            'd61_90', COALESCE(sum(open) FILTER (WHERE direction_code = 'income' AND days_over BETWEEN 61 AND 90), 0),
            'd90_plus', COALESCE(sum(open) FILTER (WHERE direction_code = 'income' AND days_over > 90), 0))
      INTO v_total, v_aging FROM pos;

    SELECT COALESCE(sum(-open), 0) INTO v_credit FROM (
        SELECT ch.gross_amount - COALESCE(ch.allocated_amount, 0) AS open FROM charges_immo ch
         WHERE ch.cancelled_at IS NULL AND ch.status_code NOT IN ('cancelled', 'written_off')
           AND (p_owner_id IS NULL OR ch.owner_id = p_owner_id) AND (p_contract_id IS NULL OR ch.contract_id = p_contract_id)
           AND (p_building_id IS NULL OR ch.building_id = p_building_id)) x WHERE open < 0;

    SELECT COALESCE(jsonb_agg(row_json ORDER BY oldest_due, contract_id), '[]'::jsonb) INTO v_contracts FROM (
        SELECT g.contract_id, g.oldest_due, jsonb_build_object('contract_id', g.contract_id, 'party', immo_p3_contract_label(g.contract_id, p_stichtag),
                'direction', g.direction_code, 'open', g.open, 'overdue', g.overdue, 'oldest_due', g.oldest_due,
                'level', (SELECT d.level_code FROM dunnings_immo d WHERE d.contract_id = g.contract_id AND d.status_code <> 'cancelled' ORDER BY d.dunning_date DESC NULLS LAST, d.id DESC LIMIT 1),
                'plan_id', (SELECT pp.id FROM payment_plans_immo pp WHERE pp.contract_id = g.contract_id AND pp.status_code = 'active' ORDER BY pp.id DESC LIMIT 1),
                'items', g.items) AS row_json
          FROM (
            SELECT x.contract_id, x.direction_code, min(x.due_date) AS oldest_due, sum(x.open) AS open,
                   GREATEST(COALESCE(sum(x.open) FILTER (WHERE x.days_over > 0), 0), 0) AS overdue,
                   jsonb_agg(jsonb_build_object('charge_id', x.id, 'kind', x.charge_kind_code, 'open', x.open, 'due_date', x.due_date,
                             'days_overdue', GREATEST(x.days_over, 0), 'status', x.status_code) ORDER BY x.due_date, x.id) FILTER (WHERE x.open > 0) AS items
              FROM (
                SELECT ch.id, ch.contract_id, ch.charge_kind_code, ch.due_date, ch.status_code, ch.direction_code,
                       ch.gross_amount - COALESCE(ch.allocated_amount, 0) AS open, p_stichtag - ch.due_date AS days_over
                  FROM charges_immo ch JOIN charge_statuses_immo st ON st.code = ch.status_code
                 WHERE ch.cancelled_at IS NULL AND st.counts_as_receivable AND ch.status_code <> 'cancelled'
                   AND (p_owner_id IS NULL OR ch.owner_id = p_owner_id) AND (p_contract_id IS NULL OR ch.contract_id = p_contract_id)
                   AND (p_building_id IS NULL OR ch.building_id = p_building_id)
              ) x WHERE x.open <> 0 AND x.days_over >= COALESCE(p_min_days, 0)
              GROUP BY x.contract_id, x.direction_code
              HAVING sum(x.open) > 0
          ) g
    ) r;
    RETURN jsonb_build_object('stichtag', p_stichtag, 'total_open', v_total, 'credit_total', v_credit, 'aging', v_aging, 'contracts', v_contracts);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- C10 Vorauszahlungen für die Abrechnung (Domäne 20): Modus soll (Sollstellungen) oder ist (Zahlungen nach Leistungsmonat)
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_prepayments_for_settlement(p_contract_id integer, p_period_from date, p_period_to date, p_mode text, p_settlement_kind_code text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_c       contracts_immo%ROWTYPE;
    v_cnt     integer;
    v_gen     jsonb := '[]'::jsonb;
    v_by_kind jsonb;
    v_soll    numeric;
    v_ist     numeric;
    v_ids     jsonb;
BEGIN
    IF p_mode IS NULL OR p_mode NOT IN ('soll', 'ist') THEN PERFORM immo_raise('mode_invalid', 'Der Modus muss soll oder ist sein', jsonb_build_object('mode', p_mode)); END IF;
    IF p_period_from IS NULL OR p_period_to IS NULL OR p_period_to < p_period_from THEN PERFORM immo_raise('period_invalid', 'Der Zeitraum ist ungültig', jsonb_build_object('from', p_period_from, 'to', p_period_to)); END IF;
    SELECT * INTO v_c FROM contracts_immo WHERE id = p_contract_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vertrag nicht gefunden', jsonb_build_object('contract_id', p_contract_id)); END IF;

    -- Gibt es Sollstellungen der Vorauszahlungsarten im Zeitraum? Sonst (historische Abrechnung ohne Sollstellungslauf) gleiche Periodenlogik im Probelauf
    -- aus den Vertragspositionen. Ohne Zwischentabelle (die Funktion ist STABLE und darf keine Tabelle anlegen), alles in einer Abfrage.
    SELECT count(*) INTO v_cnt FROM charges_immo ch JOIN charge_kinds_immo k ON k.code = ch.charge_kind_code
     WHERE ch.contract_id = p_contract_id AND k.include_in_settlement AND ch.status_code <> 'cancelled' AND ch.cancelled_at IS NULL
       AND ch.period_from <= p_period_to AND ch.period_to >= p_period_from;
    IF v_cnt = 0 THEN
        v_gen := COALESCE(immo_charges_generate(date_trunc('month', p_period_from)::date, p_period_to, NULL, NULL, p_contract_id, true, NULL, false, true) -> 'charges', '[]'::jsonb);
    END IF;

    WITH prepay AS (
        -- vorhandene Sollstellungen, anteilig nach Tagen des Zeitraums
        SELECT ch.id AS charge_id, COALESCE(it.item_type_code, ch.charge_kind_code) AS item_type_code, COALESCE(it.settlement_kind_code, itt.settlement_kind_code) AS settlement_kind_code,
               GREATEST(ch.period_from, p_period_from) AS period_from, LEAST(ch.period_to, p_period_to) AS period_to,
               ch.gross_amount * f.frac AS gross, COALESCE(ch.net_amount, ch.gross_amount) * f.frac AS net, COALESCE(ch.tax_amount, 0) * f.frac AS tax,
               COALESCE((SELECT sum(a.amount) FROM payment_allocations_immo a JOIN payments_immo p ON p.id = a.payment_id JOIN payment_sources_immo s ON s.code = p.source_code
                          WHERE a.charge_id = ch.id AND a.reversed_at IS NULL AND p.status_code <> 'reversed' AND (s.is_cash OR p.source_code = 'offset')), 0) * f.frac AS alloc
          FROM charges_immo ch JOIN charge_kinds_immo k ON k.code = ch.charge_kind_code
          LEFT JOIN contract_items_immo it ON it.id = ch.contract_item_id
          LEFT JOIN contract_item_types_immo itt ON itt.code = it.item_type_code
          CROSS JOIN LATERAL (SELECT (LEAST(ch.period_to, p_period_to) - GREATEST(ch.period_from, p_period_from) + 1)::numeric / (ch.period_to - ch.period_from + 1) AS frac) f
         WHERE v_cnt > 0 AND ch.contract_id = p_contract_id AND k.include_in_settlement AND ch.status_code <> 'cancelled' AND ch.cancelled_at IS NULL
           AND ch.period_from <= p_period_to AND ch.period_to >= p_period_from
           AND (p_settlement_kind_code IS NULL OR COALESCE(it.settlement_kind_code, itt.settlement_kind_code) = p_settlement_kind_code)
        UNION ALL
        SELECT NULL::bigint, x.item_type_code, x.settlement_kind_code, GREATEST(x.period_from, p_period_from), LEAST(x.period_to, p_period_to),
               x.gross * f.frac, x.net * f.frac, x.tax * f.frac, 0::numeric
          FROM jsonb_to_recordset(v_gen) AS x(kind text, item_type_code text, settlement_kind_code text, period_from date, period_to date, gross numeric, net numeric, tax numeric)
          JOIN charge_kinds_immo k ON k.code = x.kind AND k.include_in_settlement
          CROSS JOIN LATERAL (SELECT (LEAST(x.period_to, p_period_to) - GREATEST(x.period_from, p_period_from) + 1)::numeric / (x.period_to - x.period_from + 1) AS frac) f
         WHERE v_cnt = 0 AND x.period_from <= p_period_to AND x.period_to >= p_period_from
           AND (p_settlement_kind_code IS NULL OR x.settlement_kind_code = p_settlement_kind_code)
    ), grp AS (
        SELECT settlement_kind_code, item_type_code, count(DISTINCT date_trunc('month', period_from)) AS months, sum(gross) AS gross, sum(net) AS net, sum(tax) AS tax, sum(alloc) AS alloc,
               jsonb_agg(jsonb_build_object('period_from', period_from, 'period_to', period_to, 'amount', round(CASE WHEN p_mode = 'ist' THEN alloc ELSE gross END, 2), 'charge_id', charge_id)
                         ORDER BY period_from, charge_id) AS lines
          FROM prepay GROUP BY settlement_kind_code, item_type_code
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object('settlement_kind_code', g.settlement_kind_code, 'item_type', g.item_type_code, 'months', g.months,
                'amount_gross', round(g.gross, 2), 'amount_net', round(g.net, 2), 'tax_amount', round(g.tax, 2), 'amount_ist', round(g.alloc, 2), 'lines', g.lines)
                ORDER BY g.settlement_kind_code NULLS LAST, g.item_type_code), '[]'::jsonb),
           COALESCE(sum(g.gross), 0), COALESCE(sum(g.alloc), 0),
           COALESCE((SELECT jsonb_agg(DISTINCT charge_id) FROM prepay WHERE charge_id IS NOT NULL), '[]'::jsonb)
      INTO v_by_kind, v_soll, v_ist, v_ids
      FROM grp g;
    RETURN jsonb_build_object('contract_id', p_contract_id, 'mode', p_mode, 'derived', v_cnt = 0, 'by_kind', v_by_kind,
        'total_gross', round(CASE WHEN p_mode = 'ist' THEN v_ist ELSE v_soll END, 2),
        'soll_vs_ist', jsonb_build_object('soll', round(v_soll, 2), 'ist', round(v_ist, 2), 'diff', round(v_soll - v_ist, 2)), 'charge_ids', v_ids);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- C11 Sollstellung aus dem Abrechnungsergebnis (je Mieter eine Zeile; Nachzahlung positiv, Guthaben negativ)
-- F-33: Fälligkeit = Zugang plus Prüffrist (Rechtsparameter immo.settlement.review_days); ohne Zugang vorläufig ab heute
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_charges_from_settlement(p_settlement_id integer, p_employee_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s        settlements_immo%ROWTYPE;
    t        record;
    v_days   integer;
    v_due    date;
    v_amount numeric;
    v_rate   numeric := 0;
    v_net    numeric;
    v_res    jsonb;
    v_ctx    jsonb;
    v_ids    jsonb := '[]'::jsonb;
    v_old    charges_immo%ROWTYPE;
    v_new    bigint;
    v_kind   text := 'settlement_result';
    v_k      charge_kinds_immo%ROWTYPE;
    v_unit   integer; v_building integer; v_plot integer;
    v_created integer := 0; v_skipped integer := 0;
    v_ctype  text; v_vatopt boolean; v_owner_party integer;
BEGIN
    SELECT * INTO s FROM settlements_immo WHERE id = p_settlement_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Abrechnung nicht gefunden', jsonb_build_object('settlement_id', p_settlement_id)); END IF;
    IF s.status_code NOT IN ('final', 'sent', 'delivered') THEN
        PERFORM immo_raise('settlement_not_final', 'Die Abrechnung ist noch nicht fertiggestellt', jsonb_build_object('settlement_id', p_settlement_id, 'status', s.status_code));
    END IF;
    IF p_employee_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee_id::text, true); END IF;
    SELECT * INTO v_k FROM charge_kinds_immo WHERE code = v_kind;
    v_days := COALESCE(immo_legal_num('immo.settlement.review_days', 'DE', CURRENT_DATE, '', s.owner_id)::integer, 30);

    FOR t IN SELECT st.*, COALESCE(st.balance_payable, st.balance) AS amount FROM settlement_tenants_immo st
              WHERE st.settlement_id = p_settlement_id AND st.contract_id IS NOT NULL ORDER BY st.id LOOP
        v_amount := COALESCE(t.amount, 0);
        -- idempotent je Abrechnung und Mieter; eine neue Fassung (supersedes) ersetzt die alte durch Gegenbuchung
        IF EXISTS (SELECT 1 FROM charges_immo x WHERE x.settlement_id = p_settlement_id AND x.contract_id = t.contract_id AND x.origin_code = 'settlement' AND x.reverses_charge_id IS NULL AND x.status_code <> 'cancelled') THEN
            v_skipped := v_skipped + 1;
            CONTINUE;
        END IF;
        IF s.supersedes_id IS NOT NULL THEN
            FOR v_old IN SELECT x.* FROM charges_immo x WHERE x.settlement_id = s.supersedes_id AND x.contract_id = t.contract_id AND x.origin_code = 'settlement'
                            AND x.reverses_charge_id IS NULL AND x.status_code <> 'cancelled'
                            AND NOT EXISTS (SELECT 1 FROM charges_immo r WHERE r.reverses_charge_id = x.id) LOOP
                INSERT INTO charges_immo (contract_id, owner_id, plot_id, building_id, unit_id, party_id, direction_code, charge_kind_code, origin_code, settlement_id,
                        period_from, period_to, due_date, factor, net_amount, tax_rate, tax_amount, gross_amount, vat_treatment_code, account_role_code, posting_profile_id,
                        chart_accno, chart_id, tax_id, pl_category_code, tax_year, status_code, reverses_charge_id, allocation_rank, reference_text, note)
                VALUES (v_old.contract_id, v_old.owner_id, v_old.plot_id, v_old.building_id, v_old.unit_id, v_old.party_id, v_old.direction_code, v_old.charge_kind_code, 'adjustment', v_old.settlement_id,
                        v_old.period_from, v_old.period_to, v_old.due_date, 1, -COALESCE(v_old.net_amount, v_old.gross_amount), v_old.tax_rate, -COALESCE(v_old.tax_amount, 0), -v_old.gross_amount,
                        v_old.vat_treatment_code, v_old.account_role_code, v_old.posting_profile_id, v_old.chart_accno, v_old.chart_id, v_old.tax_id, v_old.pl_category_code, v_old.tax_year,
                        'open', v_old.id, v_old.allocation_rank, v_old.reference_text, 'Gegenbuchung: Abrechnung durch neue Fassung ersetzt');
            END LOOP;
        END IF;
        v_due := COALESCE(t.due_on, t.delivered_on + v_days, CURRENT_DATE + v_days);
        SELECT co.unit_id, COALESCE(co.building_id, u.building_id) INTO v_unit, v_building FROM contract_objects_immo co LEFT JOIN units_immo u ON u.id = co.unit_id
         WHERE co.contract_id = t.contract_id AND co.object_role_code = 'main' ORDER BY co.id LIMIT 1;
        v_unit := COALESCE(v_unit, t.unit_id);
        v_plot := (SELECT pb.plot_id FROM plot_buildings_immo pb WHERE pb.building_id = v_building ORDER BY pb.valid_from DESC LIMIT 1);
        SELECT c.contract_type_code, c.vat_option INTO v_ctype, v_vatopt FROM contracts_immo c WHERE c.id = t.contract_id;
        v_ctx := jsonb_build_object('owner_id', s.owner_id, 'plot_id', v_plot, 'building_id', v_building, 'unit_id', v_unit, 'contract_id', t.contract_id,
                'contract_type_code', v_ctype, 'charge_kind_code', v_kind, 'vat_option', COALESCE(v_vatopt, false), 'tax_rate', v_rate, 'on', s.period_to);
        v_res := immo_posting_resolve(v_ctx);
        v_net := v_amount;
        INSERT INTO charges_immo (contract_id, owner_id, plot_id, building_id, unit_id, party_id, direction_code, charge_kind_code, origin_code, settlement_id,
                period_from, period_to, due_date, factor, net_amount, tax_rate, tax_amount, gross_amount, vat_treatment_code, account_role_code, posting_profile_id,
                chart_accno, chart_id, tax_id, pl_category_code, tax_year, status_code, allocation_rank, reference_text, note, extra)
        VALUES (t.contract_id, s.owner_id, v_plot, v_building, v_unit, t.party_id, 'income', v_kind, 'settlement', p_settlement_id,
                s.period_from, s.period_to, v_due, 1, v_net, v_rate, 0, v_amount, CASE WHEN v_amount < 0 THEN NULL ELSE 'exempt_4_12' END,
                v_res ->> 'role', NULLIF(v_res ->> 'profile_id', '')::integer, v_res ->> 'chart_accno', NULLIF(v_res ->> 'chart_id', '')::integer, NULLIF(v_res ->> 'tax_id', '')::integer,
                v_k.pl_category_code, extract(year FROM s.period_to)::integer, 'open', v_k.allocation_rank,
                'Abrechnung ' || to_char(s.period_from, 'YYYY') || CASE WHEN s.version_no > 1 THEN ' Fassung ' || s.version_no ELSE '' END,
                CASE WHEN t.delivered_on IS NULL THEN 'Zugang noch nicht erfasst: Fälligkeit vorläufig, Verzug erst nach Zugang (§ 286 BGB)' END,
                jsonb_build_object('delivery_pending', t.delivered_on IS NULL, 'settlement_tenant_id', t.id, 'version_no', s.version_no))
        RETURNING id INTO v_new;
        v_ids := v_ids || to_jsonb(v_new);
        v_created := v_created + 1;
    END LOOP;
    RETURN jsonb_build_object('settlement_id', p_settlement_id, 'created', v_created, 'skipped', v_skipped, 'charge_ids', v_ids);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Stornieren (Gegen-Sollstellung, beide Zeilen gelten als storniert) und Ausbuchen (Erlass)
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_charge_cancel(p_charge_id bigint, p_reason text, p_employee_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    x charges_immo%ROWTYPE;
    v_new bigint;
BEGIN
    IF p_reason IS NULL OR length(btrim(p_reason)) < 3 THEN PERFORM immo_raise('reason_required', 'Das Stornieren braucht eine Begründung'); END IF;
    SELECT * INTO x FROM charges_immo WHERE id = p_charge_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Sollstellung nicht gefunden', jsonb_build_object('charge_id', p_charge_id)); END IF;
    IF x.status_code = 'cancelled' THEN RETURN jsonb_build_object('charge_id', p_charge_id, 'status', 'cancelled', 'already_cancelled', true); END IF;
    IF p_employee_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee_id::text, true); END IF;
    IF COALESCE(x.allocated_amount, 0) <> 0 OR EXISTS (SELECT 1 FROM payment_allocations_immo a WHERE a.charge_id = x.id AND a.reversed_at IS NULL) THEN
        PERFORM immo_raise('charge_allocated', 'Zu dieser Forderung gibt es Zahlungen: bitte zuerst die Zahlung rückgängig machen', jsonb_build_object('charge_id', p_charge_id));
    END IF;
    IF x.ar_id IS NOT NULL OR x.accrual_gl_id IS NOT NULL THEN
        PERFORM immo_raise('charge_posted', 'Die Forderung ist bereits in der Buchhaltung gebucht und muss dort storniert werden', jsonb_build_object('charge_id', p_charge_id));
    END IF;
    INSERT INTO charges_immo (contract_id, contract_item_id, owner_id, plot_id, building_id, unit_id, party_id, direction_code, charge_kind_code, origin_code, run_id, settlement_id,
            period_from, period_to, due_date, factor, net_amount, tax_rate, tax_amount, gross_amount, vat_treatment_code, account_role_code, posting_profile_id,
            chart_accno, chart_id, tax_id, pl_category_code, tax_year, status_code, reverses_charge_id, cancelled_at, cancelled_by, cancel_reason, allocation_rank, reference_text, note)
    VALUES (x.contract_id, x.contract_item_id, x.owner_id, x.plot_id, x.building_id, x.unit_id, x.party_id, x.direction_code, x.charge_kind_code, 'adjustment', x.run_id, x.settlement_id,
            x.period_from, x.period_to, x.due_date, x.factor, -COALESCE(x.net_amount, x.gross_amount), x.tax_rate, -COALESCE(x.tax_amount, 0), -x.gross_amount, x.vat_treatment_code, x.account_role_code,
            x.posting_profile_id, x.chart_accno, x.chart_id, x.tax_id, x.pl_category_code, x.tax_year, 'cancelled', x.id, now(), COALESCE(p_employee_id, immo_current_employee()), p_reason,
            x.allocation_rank, x.reference_text, 'Stornobuchung')
    RETURNING id INTO v_new;
    UPDATE charges_immo SET status_code = 'cancelled', cancelled_at = now(), cancelled_by = COALESCE(p_employee_id, immo_current_employee()), cancel_reason = p_reason WHERE id = x.id;
    RETURN jsonb_build_object('charge_id', x.id, 'counter_charge_id', v_new, 'status', 'cancelled');
END
$$;

-- Ausbuchen (Erlass oder Abschreibung): Zahlung der Quelle write_off mit Zuordnung write_off; Vollerlass setzt den Status written_off
CREATE OR REPLACE FUNCTION immo_charge_write_off(p_charge_id bigint, p_amount numeric DEFAULT NULL, p_reason text DEFAULT NULL, p_employee_id integer DEFAULT NULL,
                                                 p_reason_code text DEFAULT 'other', p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    x       charges_immo%ROWTYPE;
    v_open  numeric;
    v_amt   numeric;
    v_pay   bigint;
    v_dir   text;
BEGIN
    IF p_reason IS NULL OR length(btrim(p_reason)) < 3 THEN PERFORM immo_raise('reason_required', 'Das Ausbuchen braucht eine Begründung'); END IF;
    IF NOT EXISTS (SELECT 1 FROM write_off_reasons_immo WHERE code = COALESCE(p_reason_code, 'other')) THEN PERFORM immo_raise('param', 'Unbekannter Ausbuchungsgrund', jsonb_build_object('reason_code', p_reason_code)); END IF;
    SELECT * INTO x FROM charges_immo WHERE id = p_charge_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Sollstellung nicht gefunden', jsonb_build_object('charge_id', p_charge_id)); END IF;
    IF x.status_code IN ('cancelled', 'written_off') THEN PERFORM immo_raise('charge_closed', 'Die Forderung ist bereits storniert oder abgeschrieben', jsonb_build_object('charge_id', p_charge_id)); END IF;
    IF p_employee_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee_id::text, true); END IF;
    v_open := x.gross_amount - COALESCE(x.allocated_amount, 0);
    IF v_open <= 0 THEN PERFORM immo_raise('nothing_open', 'Es ist nichts offen', jsonb_build_object('charge_id', p_charge_id)); END IF;
    v_amt := COALESCE(p_amount, v_open);
    IF v_amt <= 0 OR v_amt > v_open THEN PERFORM immo_raise('amount_invalid', 'Der Betrag muss zwischen 0 und dem offenen Betrag liegen', jsonb_build_object('open', v_open, 'amount', v_amt)); END IF;
    IF immo_p3_period_locked(x.owner_id, p_on) THEN PERFORM immo_raise('period_closed', 'Der Zeitraum ist abgeschlossen und lässt sich nicht mehr ändern', jsonb_build_object('on', p_on)); END IF;
    v_dir := x.direction_code;
    INSERT INTO payments_immo (owner_id, contract_id, direction_code, source_code, status_code, transdate, amount, unallocated_amount, posting_mode_code, tax_year, booked_at, booked_by, note)
    VALUES (x.owner_id, x.contract_id, v_dir, 'write_off', 'booked', p_on, CASE WHEN v_dir = 'expense' THEN -v_amt ELSE v_amt END, 0, NULL, extract(year FROM p_on)::integer, now(),
            COALESCE(p_employee_id, immo_current_employee()), p_reason)
    RETURNING id INTO v_pay;
    INSERT INTO payment_allocations_immo (payment_id, charge_id, allocation_kind_code, amount, chart_accno, chart_id, tax_id, pl_category_code, accrual_period_from, accrual_period_to, tax_year, note)
    VALUES (v_pay, x.id, 'write_off', v_amt, x.chart_accno, x.chart_id, x.tax_id, x.pl_category_code, x.period_from, x.period_to, extract(year FROM p_on)::integer, p_reason);
    INSERT INTO charge_write_offs_immo (charge_id, payment_id, amount, reason_code, written_off_on, note) VALUES (x.id, v_pay, v_amt, COALESCE(p_reason_code, 'other'), p_on, p_reason);
    IF v_amt = v_open THEN UPDATE charges_immo SET status_code = 'written_off', status_reason = p_reason WHERE id = x.id; END IF;
    RETURN jsonb_build_object('charge_id', x.id, 'payment_id', v_pay, 'written_off', v_amt, 'status', CASE WHEN v_amt = v_open THEN 'written_off' ELSE x.status_code END);
END
$$;

-- Manuelle Sollstellung (z. B. Schlüsselersatz, Nachforderung); Konto und Steuer über die Kontenfindung
CREATE OR REPLACE FUNCTION immo_manual_charge_save(p_contract_id integer, p_charge_kind_code text, p_period_from date, p_period_to date, p_due_date date, p_gross_amount numeric,
                                                   p_tax_rate numeric DEFAULT 0, p_note text DEFAULT NULL, p_employee_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    c        contracts_immo%ROWTYPE;
    k        charge_kinds_immo%ROWTYPE;
    v_ctx    jsonb;
    v_res    jsonb;
    v_unit   integer; v_building integer; v_plot integer; v_party integer;
    v_net    numeric; v_rate numeric := COALESCE(p_tax_rate, 0);
    v_id     bigint; v_vat text;
BEGIN
    SELECT * INTO c FROM contracts_immo WHERE id = p_contract_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vertrag nicht gefunden', jsonb_build_object('contract_id', p_contract_id)); END IF;
    SELECT * INTO k FROM charge_kinds_immo WHERE code = p_charge_kind_code AND active;
    IF NOT FOUND THEN PERFORM immo_raise('param', 'Unbekannte Sollstellungsart', jsonb_build_object('charge_kind_code', p_charge_kind_code)); END IF;
    IF c.owner_id IS NULL THEN PERFORM immo_raise('no_owner', 'Der Vertrag hat keinen Eigentümer', jsonb_build_object('contract_id', p_contract_id)); END IF;
    IF p_gross_amount IS NULL OR p_period_from IS NULL OR p_period_to IS NULL OR p_period_to < p_period_from OR p_due_date IS NULL THEN PERFORM immo_raise('param', 'Betrag, Zeitraum und Fälligkeit sind Pflicht'); END IF;
    IF p_employee_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee_id::text, true); END IF;
    SELECT co.unit_id, COALESCE(co.building_id, u.building_id) INTO v_unit, v_building FROM contract_objects_immo co LEFT JOIN units_immo u ON u.id = co.unit_id
     WHERE co.contract_id = c.id AND co.object_role_code = 'main' ORDER BY co.id LIMIT 1;
    v_plot := (SELECT pb.plot_id FROM plot_buildings_immo pb WHERE pb.building_id = v_building ORDER BY pb.valid_from DESC LIMIT 1);
    SELECT cp.party_id INTO v_party FROM contract_parties_immo cp LEFT JOIN owners_immo o ON o.id = c.owner_id WHERE cp.contract_id = c.id AND cp.party_id IS DISTINCT FROM o.party_id
     ORDER BY COALESCE(cp.is_primary, false) DESC, cp.id LIMIT 1;
    v_vat := CASE WHEN v_rate = 0 THEN 'exempt_4_12' WHEN c.vat_option THEN 'option_9' ELSE 'taxable_' || round(v_rate)::text END;
    IF NOT EXISTS (SELECT 1 FROM vat_treatments_immo WHERE code = v_vat) THEN v_vat := NULL; END IF;
    v_ctx := jsonb_build_object('owner_id', c.owner_id, 'plot_id', v_plot, 'building_id', v_building, 'unit_id', v_unit, 'contract_id', c.id, 'contract_type_code', c.contract_type_code,
            'charge_kind_code', k.code, 'vat_treatment_code', v_vat, 'vat_option', COALESCE(c.vat_option, false), 'tax_rate', v_rate, 'on', p_period_from);
    v_res := immo_posting_resolve(v_ctx);
    v_net := CASE WHEN v_rate = 0 THEN p_gross_amount ELSE round(p_gross_amount / (1 + v_rate / 100), 2) END;
    INSERT INTO charges_immo (contract_id, owner_id, plot_id, building_id, unit_id, party_id, direction_code, charge_kind_code, origin_code, period_from, period_to, due_date, factor,
            net_amount, tax_rate, tax_amount, gross_amount, vat_treatment_code, account_role_code, posting_profile_id, chart_accno, chart_id, tax_id, pl_category_code, tax_year,
            status_code, allocation_rank, reference_text, note)
    VALUES (c.id, c.owner_id, v_plot, v_building, v_unit, v_party, COALESCE(k.direction_code, 'income'), k.code, 'manual', p_period_from, p_period_to, p_due_date, 1,
            v_net, v_rate, p_gross_amount - v_net, p_gross_amount, v_vat, v_res ->> 'role', NULLIF(v_res ->> 'profile_id', '')::integer, v_res ->> 'chart_accno',
            NULLIF(v_res ->> 'chart_id', '')::integer, NULLIF(v_res ->> 'tax_id', '')::integer, k.pl_category_code, extract(year FROM p_period_from)::integer,
            'open', k.allocation_rank, trim(COALESCE(c.payment_reference, c.contract_no, '') || ' ' || k.name), p_note)
    RETURNING id INTO v_id;
    RETURN jsonb_build_object('charge_id', v_id, 'warnings', v_res -> 'warnings');
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Mietminderung (§ 536 BGB): anlegen und als negative Sollstellungen anwenden
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_rent_reduction_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id     integer := immo_pj_int(p, 'rent_reduction_id');
    v_kind   text := COALESCE(immo_pj_text(p, 'reduction_kind_code'), 'percent');
    v_from   date := immo_pj_date(p, 'valid_from');
    v_to     date := immo_pj_date(p, 'valid_to');
    v_cid    integer := immo_pj_int(p, 'contract_id');
    v_pct    numeric := immo_p3_num(p, 'percent');
    v_fix    numeric := immo_p3_num(p, 'fixed_amount');
    v_notice date := immo_pj_date(p, 'defect_notified_on');
    v_warn   jsonb := '[]'::jsonb;
BEGIN
    IF v_cid IS NULL OR v_from IS NULL THEN PERFORM immo_raise('param', 'Vertrag und Beginn der Minderung sind Pflicht'); END IF;
    IF v_kind = 'percent' AND (v_pct IS NULL OR v_pct <= 0 OR v_pct > 100) THEN PERFORM immo_raise('param', 'Der Prozentsatz muss zwischen 0 und 100 liegen', jsonb_build_object('percent', v_pct)); END IF;
    IF v_kind = 'fixed_amount' AND (v_fix IS NULL OR v_fix <= 0) THEN PERFORM immo_raise('param', 'Der Festbetrag muss größer 0 sein'); END IF;
    IF v_to IS NOT NULL AND v_to < v_from THEN PERFORM immo_raise('period_invalid', 'Das Ende liegt vor dem Beginn'); END IF;
    IF v_notice IS NULL THEN
        v_warn := v_warn || jsonb_build_object('code', 'RED-DEFECT-NOTICE', 'text', 'Ohne Mängelanzeige besteht nach § 536c BGB kein Minderungsrecht, solange sie unterbleibt');
    ELSIF v_notice > v_from THEN
        v_warn := v_warn || jsonb_build_object('code', 'RED-DEFECT-NOTICE', 'text', 'Die Minderung beginnt vor der Mängelanzeige');
    END IF;
    IF v_id IS NULL THEN
        INSERT INTO rent_reductions_immo (contract_id, reduction_kind_code, base_code, percent, fixed_amount, reason_text, defect_notified_on, valid_from, valid_to, status_code, defect_id, note)
        VALUES (v_cid, v_kind, COALESCE(immo_pj_text(p, 'base_code'), 'gross_rent'), v_pct, v_fix, immo_pj_text(p, 'reason_text'), v_notice, v_from, v_to,
                COALESCE(immo_pj_text(p, 'status_code'), 'announced'), immo_pj_int(p, 'defect_id'), immo_pj_text(p, 'note'))
        RETURNING id INTO v_id;
    ELSE
        UPDATE rent_reductions_immo SET reduction_kind_code = v_kind, base_code = COALESCE(immo_pj_text(p, 'base_code'), base_code), percent = v_pct, fixed_amount = v_fix,
               reason_text = COALESCE(immo_pj_text(p, 'reason_text'), reason_text), defect_notified_on = v_notice, valid_from = v_from, valid_to = v_to,
               status_code = COALESCE(immo_pj_text(p, 'status_code'), status_code), note = COALESCE(immo_pj_text(p, 'note'), note)
         WHERE id = v_id AND contract_id = v_cid;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Minderung nicht gefunden', jsonb_build_object('rent_reduction_id', v_id)); END IF;
    END IF;
    RETURN jsonb_build_object('rent_reduction_id', v_id, 'warnings', v_warn);
END
$$;

CREATE OR REPLACE FUNCTION immo_rent_reduction_apply(p_rent_reduction_id integer, p_employee_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    r        rent_reductions_immo%ROWTYPE;
    c        contracts_immo%ROWTYPE;
    m        record;
    v_to     date;
    v_gross  numeric;
    v_net    numeric;
    v_rate   numeric;
    v_tax    numeric;
    v_id     bigint;
    v_last   bigint;
    v_created jsonb := '[]'::jsonb;
    v_k      charge_kinds_immo%ROWTYPE;
    v_res    jsonb;
    v_unit integer; v_building integer; v_plot integer; v_party integer;
    v_base   text;
BEGIN
    SELECT * INTO r FROM rent_reductions_immo WHERE id = p_rent_reduction_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Minderung nicht gefunden', jsonb_build_object('rent_reduction_id', p_rent_reduction_id)); END IF;
    SELECT * INTO c FROM contracts_immo WHERE id = r.contract_id;
    IF c.owner_id IS NULL THEN PERFORM immo_raise('no_owner', 'Der Vertrag hat keinen Eigentümer'); END IF;
    IF r.status_code IN ('rejected') THEN PERFORM immo_raise('reduction_rejected', 'Die Minderung ist zurückgewiesen', jsonb_build_object('rent_reduction_id', r.id)); END IF;
    IF p_employee_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee_id::text, true); END IF;
    SELECT * INTO v_k FROM charge_kinds_immo WHERE code = 'rent_reduction';
    v_to := COALESCE(r.valid_to, (SELECT max(period_to) FROM charges_immo WHERE contract_id = r.contract_id AND status_code <> 'cancelled'), r.valid_from);
    v_base := COALESCE(r.base_code, 'gross_rent');
    SELECT co.unit_id, COALESCE(co.building_id, u.building_id) INTO v_unit, v_building FROM contract_objects_immo co LEFT JOIN units_immo u ON u.id = co.unit_id
     WHERE co.contract_id = c.id AND co.object_role_code = 'main' ORDER BY co.id LIMIT 1;
    v_plot := (SELECT pb.plot_id FROM plot_buildings_immo pb WHERE pb.building_id = v_building ORDER BY pb.valid_from DESC LIMIT 1);
    SELECT cp.party_id INTO v_party FROM contract_parties_immo cp LEFT JOIN owners_immo o ON o.id = c.owner_id WHERE cp.contract_id = c.id AND cp.party_id IS DISTINCT FROM o.party_id
     ORDER BY COALESCE(cp.is_primary, false) DESC, cp.id LIMIT 1;

    -- je Kalendermonat und Steuersatz eine Gutschrift aus den Sollstellungen der Basis, anteilig nach Tagen der Überschneidung
    FOR m IN
        SELECT date_trunc('month', ch.period_from)::date AS mon, COALESCE(ch.tax_rate, 0) AS rate,
               sum(ch.gross_amount * ((LEAST(ch.period_to, v_to, (date_trunc('month', ch.period_from) + interval '1 month - 1 day')::date) - GREATEST(ch.period_from, r.valid_from) + 1)::numeric
                                      / (ch.period_to - ch.period_from + 1))) AS base_gross
          FROM charges_immo ch
          JOIN contract_items_immo it ON it.id = ch.contract_item_id
          JOIN contract_item_types_immo itt ON itt.code = it.item_type_code
         WHERE ch.contract_id = r.contract_id AND ch.status_code <> 'cancelled' AND ch.cancelled_at IS NULL AND ch.origin_code = 'run'
           AND ch.period_from <= v_to AND ch.period_to >= r.valid_from AND ch.gross_amount > 0
           AND ((v_base = 'net_cold_rent' AND itt.is_net_cold_rent) OR (v_base <> 'net_cold_rent' AND (itt.is_rent_component OR itt.is_prepayment)))
         GROUP BY 1, 2 ORDER BY 1, 2
    LOOP
        IF EXISTS (SELECT 1 FROM charges_immo x WHERE x.contract_id = r.contract_id AND x.charge_kind_code = 'rent_reduction' AND x.period_from = GREATEST(m.mon, r.valid_from)
                    AND (x.extra ->> 'rent_reduction_id')::integer = r.id AND COALESCE(x.tax_rate, 0) = m.rate AND x.status_code <> 'cancelled') THEN
            CONTINUE;
        END IF;
        IF r.reduction_kind_code = 'fixed_amount' THEN
            v_gross := -round(COALESCE(r.fixed_amount, 0) * (LEAST(v_to, (m.mon + interval '1 month - 1 day')::date) - GREATEST(m.mon, r.valid_from) + 1)::numeric
                              / ((m.mon + interval '1 month')::date - m.mon), 2);
        ELSE
            v_gross := -round(m.base_gross * COALESCE(r.percent, 0) / 100, 2);
        END IF;
        v_rate := m.rate;
        v_net := CASE WHEN v_rate = 0 THEN v_gross ELSE round(v_gross / (1 + v_rate / 100), 2) END;
        v_tax := v_gross - v_net;
        v_res := immo_posting_resolve(jsonb_build_object('owner_id', c.owner_id, 'plot_id', v_plot, 'building_id', v_building, 'unit_id', v_unit, 'contract_id', c.id,
                'contract_type_code', c.contract_type_code, 'charge_kind_code', 'rent_reduction', 'vat_option', COALESCE(c.vat_option, false), 'tax_rate', v_rate, 'on', m.mon));
        INSERT INTO charges_immo (contract_id, owner_id, plot_id, building_id, unit_id, party_id, direction_code, charge_kind_code, origin_code, period_from, period_to, due_date, factor,
                net_amount, tax_rate, tax_amount, gross_amount, vat_treatment_code, account_role_code, posting_profile_id, chart_accno, chart_id, tax_id, pl_category_code, tax_year,
                status_code, allocation_rank, reference_text, note, extra)
        VALUES (c.id, c.owner_id, v_plot, v_building, v_unit, v_party, 'income', 'rent_reduction', 'adjustment', GREATEST(m.mon, r.valid_from),
                LEAST(v_to, (m.mon + interval '1 month - 1 day')::date), GREATEST(m.mon, r.valid_from), 1, v_net, v_rate, v_tax, v_gross,
                CASE WHEN v_rate = 0 THEN 'exempt_4_12' ELSE NULL END, v_res ->> 'role', NULLIF(v_res ->> 'profile_id', '')::integer, v_res ->> 'chart_accno',
                NULLIF(v_res ->> 'chart_id', '')::integer, NULLIF(v_res ->> 'tax_id', '')::integer, v_k.pl_category_code, extract(year FROM m.mon)::integer,
                'open', v_k.allocation_rank, 'Mietminderung ' || to_char(m.mon, 'MM/YYYY'), COALESCE(r.reason_text, 'Mietminderung'), jsonb_build_object('rent_reduction_id', r.id))
        RETURNING id INTO v_id;
        v_last := v_id;
        v_created := v_created || to_jsonb(v_id);
    END LOOP;
    IF v_last IS NOT NULL THEN UPDATE rent_reductions_immo SET credit_charge_id = v_last WHERE id = r.id; END IF;
    RETURN jsonb_build_object('rent_reduction_id', r.id, 'charge_ids', v_created, 'created', jsonb_array_length(v_created));
END
$$;

-- Guthaben des Mieters (Überzahlungen) mit offenen Sollstellungen verrechnen: Zahlung der Quelle offset, Zuordnungen charge und credit_use
CREATE OR REPLACE FUNCTION immo_credit_apply(p_contract_id integer, p_employee_id integer DEFAULT NULL, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    c      contracts_immo%ROWTYPE;
    v_cred numeric;
    v_pay  bigint;
    x      record;
    v_left numeric;
    v_take numeric;
    v_used numeric := 0;
    v_role_chart integer;
    v_res  jsonb;
BEGIN
    SELECT * INTO c FROM contracts_immo WHERE id = p_contract_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vertrag nicht gefunden', jsonb_build_object('contract_id', p_contract_id)); END IF;
    IF p_employee_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_employee_id::text, true); END IF;
    SELECT COALESCE(sum(a.amount), 0) INTO v_cred FROM payment_allocations_immo a JOIN payments_immo p ON p.id = a.payment_id
     WHERE p.contract_id = p_contract_id AND a.charge_id IS NULL AND a.allocation_kind_code IN ('credit', 'credit_use') AND a.reversed_at IS NULL AND p.status_code <> 'reversed';
    IF v_cred <= 0 THEN RETURN jsonb_build_object('contract_id', p_contract_id, 'applied', 0, 'credit_before', GREATEST(v_cred, 0)); END IF;
    IF immo_p3_period_locked(c.owner_id, p_on) THEN PERFORM immo_raise('period_closed', 'Der Zeitraum ist abgeschlossen und lässt sich nicht mehr ändern', jsonb_build_object('on', p_on)); END IF;
    v_res := immo_posting_resolve(jsonb_build_object('owner_id', c.owner_id, 'account_role_code', 'tenant_credit', 'on', p_on, 'contract_id', c.id));
    v_role_chart := NULLIF(v_res ->> 'chart_id', '')::integer;
    v_left := v_cred;
    INSERT INTO payments_immo (owner_id, contract_id, direction_code, source_code, status_code, transdate, amount, unallocated_amount, tax_year, booked_at, booked_by, note)
    VALUES (c.owner_id, c.id, 'income', 'offset', 'booked', p_on, 0, 0, extract(year FROM p_on)::integer, now(), COALESCE(p_employee_id, immo_current_employee()), 'Verrechnung des Guthabens')
    RETURNING id INTO v_pay;
    FOR x IN SELECT ch.* FROM charges_immo ch
              WHERE ch.contract_id = p_contract_id AND ch.direction_code = 'income' AND ch.status_code IN ('open') AND ch.cancelled_at IS NULL
                AND ch.gross_amount - COALESCE(ch.allocated_amount, 0) > 0 AND ch.due_date <= p_on
              ORDER BY ch.due_date, ch.allocation_rank, ch.id LOOP
        EXIT WHEN v_left <= 0;
        v_take := LEAST(v_left, x.gross_amount - COALESCE(x.allocated_amount, 0));
        INSERT INTO payment_allocations_immo (payment_id, charge_id, allocation_kind_code, amount, chart_accno, chart_id, tax_id, pl_category_code, accrual_period_from, accrual_period_to, tax_year)
        VALUES (v_pay, x.id, 'charge', v_take, x.chart_accno, x.chart_id, x.tax_id, x.pl_category_code, x.period_from, x.period_to, extract(year FROM p_on)::integer);
        v_left := v_left - v_take;
        v_used := v_used + v_take;
    END LOOP;
    IF v_used = 0 THEN
        DELETE FROM payments_immo WHERE id = v_pay;
        RETURN jsonb_build_object('contract_id', p_contract_id, 'applied', 0, 'credit_before', v_cred);
    END IF;
    INSERT INTO payment_allocations_immo (payment_id, charge_id, allocation_kind_code, amount, chart_id, note)
    VALUES (v_pay, NULL, 'credit_use', -v_used, v_role_chart, 'Verbrauch des Guthabens');
    RETURN jsonb_build_object('contract_id', p_contract_id, 'applied', v_used, 'credit_before', v_cred, 'credit_after', v_left, 'payment_id', v_pay);
END
$$;

COMMENT ON FUNCTION immo_p3_region(integer) IS 'Immo Zahlungen: Gebietskürzel der Feiertage aus der Einstellung default_region_code';
COMMENT ON FUNCTION immo_p3_period_locked(integer, date) IS 'Immo Zahlungen: ist der Tag für den Eigentümer festgeschrieben und die Sperre aktiv (ledger_settings_immo.enforce_period_lock)';
COMMENT ON FUNCTION immo_ledger_setting(integer, date) IS 'Immo Zahlungen: Buchungseinstellungen des Eigentümers zum Stichtag (jüngste gültige Zeile)';
COMMENT ON FUNCTION immo_p3_framework() IS 'Immo Zahlungen: Kontenrahmen aus defaults.coa (skr03, skr04) oder NULL';
COMMENT ON FUNCTION immo_resolve_tax(integer, numeric, date, boolean) IS 'Immo Zahlungen: Steuerschlüssel zu Satz und Konto (zuerst Steuerschlüssel des Kontos, sonst Umsatz- bzw. Vorsteuer mit diesem Satz); NULL bei Satz 0';
COMMENT ON FUNCTION immo_due_date(text, integer, date, date, integer) IS 'Immo Zahlungen: Fälligkeit aus Regel, Tag und Periode (n-ter Werktag mit Feiertagen nach § 556b BGB, Samstagsregel als Rechtsparameter, fester Tag, nachträglich)';
COMMENT ON FUNCTION immo_posting_resolve(jsonb) IS 'Immo Zahlungen: Kontenfindung über Buchungsprofile (Geltungsbereich Vertrag vor Einheit vor Haus vor Grundstück vor Eigentümer, mehr Filter vor weniger, Priorität); liefert Konto, Steuerschlüssel und Warnungen';
COMMENT ON FUNCTION immo_guard_charge_change() IS 'Trigger: gebuchte Sollstellungen sind unveränderbar (nur Gegenbuchung), festgeschriebene Zeiträume sind gesperrt (IMMO_CHG_IMMUTABLE, IMMO_PERIOD_CLOSED)';
COMMENT ON FUNCTION immo_alloc_cache() IS 'Trigger: pflegt allocated_amount und settled_on der Sollstellung aus den nicht aufgehobenen Zuordnungen';
COMMENT ON FUNCTION immo_charges_generate(date, date, integer, integer, integer, boolean, integer, boolean, boolean) IS 'Immo Zahlungen: erzeugt Sollstellungen je Vertragsposition und Periode (idempotent, taggenau anteilig, Fälligkeit nach Regel, Kontenfindung); Probelauf, Korrekturbedarf und Reparatur durch Gegenbuchung';
COMMENT ON FUNCTION immo_charges_preview(jsonb) IS 'Immo Zahlungen: Vorschau der Sollstellung (Probelauf) für die Vorgangsvorlage';
COMMENT ON FUNCTION immo_p3_contract_label(integer, date) IS 'Immo Zahlungen: Anzeigename des Schuldners eines Vertrags (Vertragsparteien ohne Eigentümer)';
COMMENT ON FUNCTION immo_account_statement(integer, date, date, text) IS 'Immo Zahlungen: Mietkonto je Vertrag mit laufendem Saldo, offenen Posten, Guthaben, fällig und überfällig';
COMMENT ON FUNCTION immo_open_items(integer, integer, integer, date, integer) IS 'Immo Zahlungen: offene Posten mit Alter, Mahnstufe, Summen je Vertrag und Alterungsliste';
COMMENT ON FUNCTION immo_prepayments_for_settlement(integer, date, date, text, text) IS 'Immo Zahlungen: Vorauszahlungen für die Abrechnung, Modus soll (Sollstellungen anteilig nach Tagen) oder ist (Zahlungen nach Leistungsmonat), je Abrechnungsart';
COMMENT ON FUNCTION immo_charges_from_settlement(integer, integer) IS 'Immo Zahlungen: Sollstellung aus dem Abrechnungsergebnis je Mieter (Nachzahlung positiv, Guthaben negativ), Fälligkeit nach Zugang plus Prüffrist (F-33); idempotent, neue Fassung ersetzt durch Gegenbuchung';
COMMENT ON FUNCTION immo_charge_cancel(bigint, text, integer) IS 'Immo Zahlungen: storniert eine Sollstellung durch Gegen-Sollstellung (nur ohne Zahlung), Begründung Pflicht';
COMMENT ON FUNCTION immo_charge_write_off(bigint, numeric, text, integer, text, date) IS 'Immo Zahlungen: bucht eine Sollstellung ganz oder teilweise aus (Erlass), Zahlung der Quelle write_off, Begründung Pflicht';
COMMENT ON FUNCTION immo_manual_charge_save(integer, text, date, date, date, numeric, numeric, text, integer) IS 'Immo Zahlungen: legt eine manuelle Sollstellung an (Konto und Steuer über die Kontenfindung)';
COMMENT ON FUNCTION immo_rent_reduction_save(jsonb) IS 'Immo-API: Mietminderung anlegen oder ändern {contract_id, reduction_kind_code, percent?, fixed_amount?, base_code?, valid_from, valid_to?, reason_text, defect_notified_on}';
COMMENT ON FUNCTION immo_rent_reduction_apply(integer, integer) IS 'Immo Zahlungen: erzeugt je Monat und Steuersatz eine negative Sollstellung aus der Minderung (idempotent)';
COMMENT ON FUNCTION immo_credit_apply(integer, integer, date) IS 'Immo Zahlungen: verrechnet das Mietergutschaben mit offenen fälligen Sollstellungen (Quelle offset, credit_use)';
