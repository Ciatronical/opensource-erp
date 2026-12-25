-- ============================================================================
-- Paket 1, Teil g (Kürzel s7): Lebenszyklus der Abrechnung
--   anlegen (Zeitraumvorschlag, Voreinstellungen, Jahreslauf), Vollständigkeits-Check, Kostenpositionen pflegen, Kostenübersicht mit
--   Vorjahresvergleich, Prüfen, Festschreiben (Tor der Rechtsprüfung, Momentaufnahme, Sollstellung, Frist, Signal), neue Fassung,
--   Stornieren, Zustellung mit Zugangsregeln und Fristkappung (§ 556 Abs. 3 BGB), Einwendungen, Abschluss.
-- Regeln: keine Rechtswerte im Code (alles aus immo_legal_param / Einstellungen / Katalogen); Fehler über immo_raise (IMMO_*);
-- die Rechenfunktion immo_settlement_calculate (p1b) wird hier nur aufgerufen, nie verändert.
-- ============================================================================

-- ---------------------------------------------------------------------------------------------------------------------
-- Hilfen
-- ---------------------------------------------------------------------------------------------------------------------

-- Posten des Abrechnungskreises im Zeitraum (direkt am Kreis, an einem Haus, Grundstück oder einer Einheit des Kreises), ohne stornierte
CREATE OR REPLACE FUNCTION immo_p1g_group_items(p_group integer, p_from date, p_to date) RETURNS SETOF cost_items_immo LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN QUERY
    SELECT c.* FROM cost_items_immo c
     WHERE c.status_code <> 'void' AND c.period_from <= p_to AND c.period_to >= p_from
       AND (c.billing_group_id = p_group
            OR c.building_id IN (SELECT b.building_id FROM immo_p1_group_buildings(p_group, p_from, p_to) b)
            OR c.plot_id IN (SELECT pl.plot_id FROM immo_p1_group_plots(p_group, p_from, p_to) pl)
            OR c.unit_id IN (SELECT u.unit_id FROM immo_p1_group_units_in(p_group, p_from, p_to) u));
END
$$;

-- Ist die Abrechnung "wirksam" festgeschrieben (gesperrt und weder ersetzt noch storniert)?
CREATE OR REPLACE FUNCTION immo_p1g_locked_for_item(p_group integer, p_building integer, p_plot integer, p_unit integer, p_from date, p_to date) RETURNS integer LANGUAGE plpgsql STABLE AS $$
DECLARE r record; v_id integer;
BEGIN
    FOR r IN SELECT s.id, s.billing_group_id, s.period_from, s.period_to FROM settlements_immo s
              WHERE s.is_locked AND s.status_code NOT IN ('superseded', 'cancelled') AND s.period_from <= p_to AND s.period_to >= p_from ORDER BY s.id LOOP
        IF p_group = r.billing_group_id
           OR (p_building IS NOT NULL AND EXISTS (SELECT 1 FROM immo_p1_group_buildings(r.billing_group_id, r.period_from, r.period_to) b WHERE b.building_id = p_building))
           OR (p_plot IS NOT NULL AND EXISTS (SELECT 1 FROM immo_p1_group_plots(r.billing_group_id, r.period_from, r.period_to) pl WHERE pl.plot_id = p_plot))
           OR (p_unit IS NOT NULL AND EXISTS (SELECT 1 FROM immo_p1_group_units_in(r.billing_group_id, r.period_from, r.period_to) u WHERE u.unit_id = p_unit))
        THEN
            v_id := r.id;
            EXIT;
        END IF;
    END LOOP;
    RETURN v_id;
END
$$;

-- Trigger: Kostenposten im Zeitraum einer festgeschriebenen Abrechnung sind gesperrt (Ausnahme: Sitzungsvariable oserp.allow_locked_write = on)
CREATE OR REPLACE FUNCTION immo_guard_locked_cost_item() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_sid integer; r cost_items_immo%ROWTYPE; v_chk boolean := false;
BEGIN
    IF current_setting('oserp.allow_locked_write', true) = 'on' THEN RETURN COALESCE(NEW, OLD); END IF;
    IF TG_OP = 'INSERT' THEN r := NEW; ELSE r := OLD; END IF;
    v_sid := immo_p1g_locked_for_item(r.billing_group_id, r.building_id, r.plot_id, r.unit_id, r.period_from, r.period_to);
    IF v_sid IS NOT NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'IMMO_LOCKED',
            DETAIL = jsonb_build_object('text', 'Der Kostenposten gehört zu einer festgeschriebenen Abrechnung', 'settlement_id', v_sid, 'cost_item_id', r.id)::text;
    END IF;
    IF TG_OP = 'UPDATE' THEN
        v_sid := immo_p1g_locked_for_item(NEW.billing_group_id, NEW.building_id, NEW.plot_id, NEW.unit_id, NEW.period_from, NEW.period_to);
        IF v_sid IS NOT NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'IMMO_LOCKED',
                DETAIL = jsonb_build_object('text', 'Der Kostenposten gehört zu einer festgeschriebenen Abrechnung', 'settlement_id', v_sid, 'cost_item_id', r.id)::text;
        END IF;
    END IF;
    RETURN COALESCE(NEW, OLD);
END
$$;

DROP TRIGGER IF EXISTS trg_cost_items_immo_lock ON cost_items_immo;
CREATE TRIGGER trg_cost_items_immo_lock BEFORE INSERT OR UPDATE OR DELETE ON cost_items_immo FOR EACH ROW EXECUTE FUNCTION immo_guard_locked_cost_item();

-- Weitere Ergebnistabellen der Abrechnung (Befunde des Rechenwegs, CO2-Aufteilung) sind nach dem Festschreiben ebenso unveränderlich wie die Zeilen
DO $$
DECLARE r record;
BEGIN
    FOR r IN SELECT unnest(ARRAY['settlement_calc_findings_immo', 'settlement_co2_immo']) AS t LOOP
        IF to_regclass(r.t) IS NOT NULL THEN
            EXECUTE format('DROP TRIGGER IF EXISTS %I ON %I', 'trg_' || r.t || '_lock', r.t);
            EXECUTE format('CREATE TRIGGER %I BEFORE INSERT OR UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION immo_guard_locked_settlement(%L)', 'trg_' || r.t || '_lock', r.t, '');
        END IF;
    END LOOP;
END
$$;

-- Ablesungen im Zeitraum einer festgeschriebenen Abrechnung (vom Vortag des Beginns bis zum Ende) sind Teil der Belegbasis: kein Ändern, Löschen oder Nachtragen
-- ohne neue Fassung (Ausnahme: Sitzungsvariable oserp.allow_locked_write = on; reine Notizen und Bestätigungsvermerke bleiben möglich)
CREATE OR REPLACE FUNCTION immo_p1g_locked_for_reading(p_point integer, p_date date) RETURNS integer LANGUAGE plpgsql STABLE AS $$
DECLARE mp record;
BEGIN
    IF p_point IS NULL OR p_date IS NULL THEN RETURN NULL; END IF;
    SELECT m.building_id, m.plot_id, m.unit_id INTO mp FROM meter_points_immo m WHERE m.id = p_point;
    IF NOT FOUND THEN RETURN NULL; END IF;
    RETURN immo_p1g_locked_for_item(NULL, mp.building_id, mp.plot_id, mp.unit_id, p_date, p_date + 1);
END
$$;

CREATE OR REPLACE FUNCTION immo_guard_locked_reading() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_sid integer;
    v_allowed text[] := ARRAY['note', 'extra', 'updated_at', 'updated_by', 'confirmed_by', 'confirmed_at'];
BEGIN
    IF current_setting('oserp.allow_locked_write', true) = 'on' THEN RETURN COALESCE(NEW, OLD); END IF;
    IF TG_OP = 'UPDATE' AND (to_jsonb(NEW) - v_allowed) = (to_jsonb(OLD) - v_allowed) THEN RETURN NEW; END IF;
    IF TG_OP <> 'INSERT' THEN v_sid := immo_p1g_locked_for_reading(OLD.meter_point_id, OLD.reading_date); END IF;
    IF v_sid IS NULL AND TG_OP <> 'DELETE' THEN v_sid := immo_p1g_locked_for_reading(NEW.meter_point_id, NEW.reading_date); END IF;
    IF v_sid IS NOT NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'IMMO_LOCKED',
            DETAIL = jsonb_build_object('text', 'Die Ablesung gehört zum Zeitraum einer festgeschriebenen Abrechnung; Korrekturen nur über eine neue Fassung', 'settlement_id', v_sid,
                                        'reading_id', CASE WHEN TG_OP = 'INSERT' THEN NULL ELSE OLD.id END)::text;
    END IF;
    RETURN COALESCE(NEW, OLD);
END
$$;

DROP TRIGGER IF EXISTS trg_meter_readings_immo_lock ON meter_readings_immo;
CREATE TRIGGER trg_meter_readings_immo_lock BEFORE INSERT OR UPDATE OR DELETE ON meter_readings_immo FOR EACH ROW EXECUTE FUNCTION immo_guard_locked_reading();
COMMENT ON FUNCTION immo_p1g_locked_for_reading(integer, date) IS 'Kennung der wirksam festgeschriebenen Abrechnung, in deren Zeitraum (ab Vortag des Beginns) die Ablesung einer Messstelle fällt, sonst NULL';
COMMENT ON FUNCTION immo_guard_locked_reading() IS 'Trigger: Ablesungen im Zeitraum einer festgeschriebenen Abrechnung sind unveränderlich (Ausnahme: Sitzungsvariable oserp.allow_locked_write = on; Notiz und Bestätigungsvermerk bleiben änderbar)';

-- Ampel einer Abrechnung nach Frist: ok, soon, overdue, done
CREATE OR REPLACE FUNCTION immo_p1g_deadline_light(p_deadline date, p_delivered date, p_as_of date, p_lead_days integer) RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p_deadline IS NULL THEN 'none'
                WHEN p_delivered IS NOT NULL THEN CASE WHEN p_delivered <= p_deadline THEN 'done' ELSE 'late' END
                WHEN p_as_of > p_deadline THEN 'overdue'
                WHEN p_as_of >= p_deadline - COALESCE(p_lead_days, 0) THEN 'soon'
                ELSE 'ok' END
$$;

-- Mindestlänge der Begründung (Einstellung der Rechtsprüfung)
CREATE OR REPLACE FUNCTION immo_p1g_reason_check(p_reason text) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE v_min integer := COALESCE(immo_setting_num('compliance_reason_min_length')::integer, 10);
BEGIN
    IF p_reason IS NULL OR char_length(btrim(p_reason)) < v_min THEN
        PERFORM immo_raise('reason_required', 'Die Begründung fehlt oder ist zu kurz', jsonb_build_object('min_length', v_min));
    END IF;
    RETURN btrim(p_reason);
END
$$;

-- Abrechnung laden oder IMMO_NOT_FOUND
CREATE OR REPLACE FUNCTION immo_p1g_settlement(p_id integer) RETURNS settlements_immo LANGUAGE plpgsql STABLE AS $$
DECLARE s settlements_immo%ROWTYPE;
BEGIN
    IF p_id IS NULL THEN PERFORM immo_raise('param', 'Die Abrechnung fehlt', jsonb_build_object('field', 'settlement_id')); END IF;
    SELECT * INTO s FROM settlements_immo WHERE id = p_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Abrechnung nicht gefunden', jsonb_build_object('settlement_id', p_id)); END IF;
    RETURN s;
END
$$;

-- Wie immo_p1g_settlement, sperrt aber die Zeile (FOR UPDATE): zwei gleichzeitige Schreibvorgänge auf dieselbe Abrechnung laufen nacheinander;
-- der zweite sieht danach den neuen Stand (festgeschrieben, ersetzt) und scheitert mit einem sauberen IMMO_-Fehler statt doppelt zu buchen
CREATE OR REPLACE FUNCTION immo_p1g_settlement_lock(p_id integer) RETURNS settlements_immo LANGUAGE plpgsql AS $$
DECLARE s settlements_immo%ROWTYPE;
BEGIN
    IF p_id IS NULL THEN PERFORM immo_raise('param', 'Die Abrechnung fehlt', jsonb_build_object('field', 'settlement_id')); END IF;
    SELECT * INTO s FROM settlements_immo WHERE id = p_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Abrechnung nicht gefunden', jsonb_build_object('settlement_id', p_id)); END IF;
    RETURN s;
END
$$;
COMMENT ON FUNCTION immo_p1g_settlement_lock(integer) IS 'Abrechnung laden und die Zeile für die Dauer der Transaktion sperren (Schreibvorgänge je Abrechnung laufen nacheinander) oder IMMO_NOT_FOUND';

-- Kopfzeile einer Abrechnung als JSON (ohne Momentaufnahme)
CREATE OR REPLACE FUNCTION immo_p1g_head(p_id integer) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN   -- plpgsql, weil immo_p9e_settlement_totals (p9e) erst später angelegt wird
    RETURN (SELECT to_jsonb(s) - 'params_snapshot' - 'extra' || jsonb_build_object('billing_group_name', g.name, 'status_name', st.name) || immo_p9e_settlement_totals(s.id)
              FROM settlements_immo s LEFT JOIN billing_groups_immo g ON g.id = s.billing_group_id LEFT JOIN settlement_statuses_immo st ON st.code = s.status_code
             WHERE s.id = p_id);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Anlegen: Zeitraumvorschlag, Abrechnung, Jahreslauf
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_settlement_suggest_period(p_group integer, p_kind text DEFAULT 'operating_costs', p_year integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    g billing_groups_immo%ROWTYPE;
    v_last record;
    v_from date; v_to date;
    v_start integer := COALESCE(immo_setting_num('settlement_period_start_month')::integer, 1);
    v_reason text;
    v_year integer;
BEGIN
    SELECT * INTO g FROM billing_groups_immo WHERE id = p_group;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Abrechnungskreis nicht gefunden', jsonb_build_object('billing_group_id', p_group)); END IF;
    IF v_start < 1 OR v_start > 12 THEN v_start := 1; END IF;
    SELECT s.id, s.period_to INTO v_last FROM settlements_immo s
     WHERE s.billing_group_id = p_group AND s.settlement_kind_code = p_kind AND s.status_code NOT IN ('cancelled', 'superseded') AND s.scenario IS NULL ORDER BY s.period_to DESC, s.id DESC LIMIT 1;
    IF p_year IS NOT NULL THEN
        v_from := make_date(p_year, v_start, 1);
        v_reason := 'year';
    ELSIF v_last.id IS NOT NULL THEN
        v_from := v_last.period_to + 1;
        v_reason := 'after_last';
    ELSE
        v_year := extract(year FROM CURRENT_DATE)::integer - CASE WHEN v_start > extract(month FROM CURRENT_DATE)::integer THEN 2 ELSE 1 END;
        v_from := make_date(v_year, v_start, 1);
        v_reason := 'previous_year';
    END IF;
    IF v_from < g.valid_from THEN v_from := g.valid_from; v_reason := v_reason || '_group_start'; END IF;
    v_to := (v_from + interval '12 months')::date - 1;
    IF g.valid_to IS NOT NULL AND v_to > g.valid_to THEN v_to := g.valid_to; END IF;
    RETURN jsonb_build_object('billing_group_id', p_group, 'settlement_kind_code', p_kind, 'period_from', v_from, 'period_to', v_to,
                              'reason', v_reason, 'last_settlement_id', v_last.id, 'period_ended', v_to < CURRENT_DATE);
END
$$;

-- Abrechnung anlegen: {billing_group_id, settlement_kind_code?, period_from?, period_to?, calc_profile_code?, scenario?, time_basis_code? (days|months|half_months), cost_principle_code?, costs_gross?, note?}
-- Voreinstellungen (Zeitbasis, Abgrenzungsprinzip, Brutto/Netto, Rechenprofil) aus der letzten Abrechnung des Kreises und Art
CREATE OR REPLACE FUNCTION immo_settlement_create(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_group integer := immo_pj_int(p, 'billing_group_id');
    v_kind text := COALESCE(immo_pj_text(p, 'settlement_kind_code'), 'operating_costs');
    g billing_groups_immo%ROWTYPE;
    v_sug jsonb;
    v_from date := immo_pj_date(p, 'period_from');
    v_to date := immo_pj_date(p, 'period_to');
    v_prev settlements_immo%ROWTYPE;
    v_profile text := immo_pj_text(p, 'calc_profile_code');
    v_scen text := immo_pj_text(p, 'scenario');
    v_tb text := COALESCE(immo_pj_text(p, 'time_basis_code'), immo_pj_text(p, 'time_basis'));
    v_prin text := COALESCE(immo_pj_text(p, 'cost_principle_code'), immo_pj_text(p, 'cost_principle'));
    v_gross boolean := CASE WHEN jsonb_exists(p, 'costs_gross') AND p -> 'costs_gross' <> 'null'::jsonb THEN immo_pj_bool(p, 'costs_gross') END;
    v_ov integer;
    v_id integer;
BEGIN
    IF v_group IS NULL THEN PERFORM immo_raise('param', 'Der Abrechnungskreis fehlt', jsonb_build_object('field', 'billing_group_id')); END IF;
    IF v_tb IS NOT NULL AND NOT EXISTS (SELECT 1 FROM time_bases_immo x WHERE x.code = v_tb AND x.active IS NOT FALSE) THEN PERFORM immo_raise('param', 'Unbekannte Zeitbasis (days, months, half_months)', jsonb_build_object('field', 'time_basis_code')); END IF;
    IF v_prin IS NOT NULL AND NOT EXISTS (SELECT 1 FROM cost_principles_immo x WHERE x.code = v_prin AND x.active IS NOT FALSE) THEN PERFORM immo_raise('param', 'Unbekanntes Abgrenzungsprinzip', jsonb_build_object('field', 'cost_principle_code')); END IF;
    SELECT * INTO g FROM billing_groups_immo WHERE id = v_group;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Abrechnungskreis nicht gefunden', jsonb_build_object('billing_group_id', v_group)); END IF;
    IF NOT EXISTS (SELECT 1 FROM settlement_kinds_immo k WHERE k.code = v_kind) THEN PERFORM immo_raise('param', 'Unbekannte Abrechnungsart', jsonb_build_object('field', 'settlement_kind_code')); END IF;
    IF v_profile IS NOT NULL AND NOT EXISTS (SELECT 1 FROM calc_profiles_immo c WHERE c.code = v_profile) THEN PERFORM immo_raise('param', 'Unbekanntes Rechenprofil', jsonb_build_object('field', 'calc_profile_code')); END IF;
    IF v_from IS NULL OR v_to IS NULL THEN
        v_sug := immo_settlement_suggest_period(v_group, v_kind, immo_pj_int(p, 'year'));
        v_from := COALESCE(v_from, (v_sug ->> 'period_from')::date);
        v_to := COALESCE(v_to, (v_sug ->> 'period_to')::date);
    END IF;
    IF v_to < v_from THEN PERFORM immo_raise('param', 'Das Ende des Zeitraums liegt vor dem Beginn', jsonb_build_object('field', 'period_to')); END IF;
    SELECT s.id INTO v_ov FROM settlements_immo s
     WHERE s.billing_group_id = v_group AND s.settlement_kind_code = v_kind AND s.status_code NOT IN ('cancelled', 'superseded')
       AND s.scenario IS NOT DISTINCT FROM v_scen AND s.period_from <= v_to AND s.period_to >= v_from ORDER BY s.id LIMIT 1;
    IF v_ov IS NOT NULL THEN
        PERFORM immo_raise('overlap', 'Für diesen Abrechnungskreis gibt es im Zeitraum schon eine Abrechnung dieser Art', jsonb_build_object('settlement_id', v_ov));
    END IF;
    SELECT * INTO v_prev FROM settlements_immo s
     WHERE s.billing_group_id = v_group AND s.settlement_kind_code = v_kind AND s.status_code NOT IN ('cancelled') AND s.period_to < v_from ORDER BY s.period_to DESC, s.id DESC LIMIT 1;
    INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, owner_id, period_from, period_to, scenario, calc_profile_code, time_basis_code, cost_principle_code, costs_gross, note)
    VALUES (v_group, v_kind, g.owner_id, v_from, v_to, v_scen, COALESCE(v_profile, v_prev.calc_profile_code, 'legal'),
            COALESCE(v_tb, v_prev.time_basis_code, 'days'), COALESCE(v_prin, v_prev.cost_principle_code, 'accrual_by_period'), COALESCE(v_gross, v_prev.costs_gross, true), immo_pj_text(p, 'note'))
    RETURNING id INTO v_id;
    RETURN immo_ok(jsonb_build_object('settlement_id', v_id, 'settlement', immo_p1g_head(v_id), 'copied_from', v_prev.id));
END
$$;

-- Jahreslauf: für alle Abrechnungskreise eines Eigentümers im Jahr eine Abrechnung anlegen (Kreise mit Abrechnung im Zeitraum werden übersprungen)
CREATE OR REPLACE FUNCTION immo_settlement_create_year(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_owner integer := immo_pj_int(p, 'owner_id');
    v_year integer := immo_pj_int(p, 'year');
    v_kind text := COALESCE(immo_pj_text(p, 'settlement_kind_code'), 'operating_costs');
    v_dry boolean := immo_pj_bool(p, 'dry_run', false);
    g record; v_sug jsonb; v_res jsonb; v_created jsonb := '[]'::jsonb; v_skipped jsonb := '[]'::jsonb; v_ov integer; v_ystart date; v_yend date;
    v_smonth integer := COALESCE(immo_setting_num('settlement_period_start_month')::integer, 1);
BEGIN
    IF v_smonth < 1 OR v_smonth > 12 THEN v_smonth := 1; END IF;
    IF v_owner IS NULL THEN PERFORM immo_raise('param', 'Der Eigentümer fehlt', jsonb_build_object('field', 'owner_id')); END IF;
    IF v_year IS NULL OR v_year < 1900 OR v_year > 2200 THEN PERFORM immo_raise('param', 'Das Jahr fehlt oder ist ungültig', jsonb_build_object('field', 'year')); END IF;
    IF NOT EXISTS (SELECT 1 FROM owners_immo o WHERE o.id = v_owner) THEN PERFORM immo_raise('not_found', 'Eigentümer nicht gefunden', jsonb_build_object('owner_id', v_owner)); END IF;
    -- Abrechnungsjahr ohne Vorschlag der Kreise: liegt es ganz vor dem Beginn des Kreises, gibt es dafür nichts anzulegen
    v_ystart := make_date(v_year, v_smonth, 1);
    v_yend := (v_ystart + interval '12 months')::date - 1;
    FOR g IN SELECT * FROM billing_groups_immo bg WHERE bg.owner_id = v_owner ORDER BY bg.id LOOP
        IF g.valid_from > v_yend THEN
            v_skipped := v_skipped || jsonb_build_object('billing_group_id', g.id, 'name', g.name, 'status', 'skipped', 'reason', 'before_group_start', 'group_start', g.valid_from,
                         'text', 'Der Abrechnungskreis beginnt erst am ' || to_char(g.valid_from, 'DD.MM.YYYY'));
            CONTINUE;
        END IF;
        v_sug := immo_settlement_suggest_period(g.id, v_kind, v_year);
        IF g.valid_from > (v_sug ->> 'period_to')::date OR (g.valid_to IS NOT NULL AND g.valid_to < (v_sug ->> 'period_from')::date) THEN
            v_skipped := v_skipped || jsonb_build_object('billing_group_id', g.id, 'name', g.name, 'reason', 'group_not_valid');
            CONTINUE;
        END IF;
        SELECT s.id INTO v_ov FROM settlements_immo s
         WHERE s.billing_group_id = g.id AND s.settlement_kind_code = v_kind AND s.status_code NOT IN ('cancelled', 'superseded') AND s.scenario IS NULL
           AND s.period_from <= (v_sug ->> 'period_to')::date AND s.period_to >= (v_sug ->> 'period_from')::date ORDER BY s.id LIMIT 1;
        IF v_ov IS NOT NULL THEN
            v_skipped := v_skipped || jsonb_build_object('billing_group_id', g.id, 'name', g.name, 'reason', 'exists', 'settlement_id', v_ov);
            CONTINUE;
        END IF;
        IF v_dry THEN
            v_created := v_created || jsonb_build_object('billing_group_id', g.id, 'name', g.name, 'period_from', v_sug -> 'period_from', 'period_to', v_sug -> 'period_to', 'dry_run', true);
        ELSE
            v_res := immo_settlement_create(jsonb_build_object('billing_group_id', g.id, 'settlement_kind_code', v_kind, 'period_from', v_sug ->> 'period_from', 'period_to', v_sug ->> 'period_to',
                                                               'calc_profile_code', immo_pj_text(p, 'calc_profile_code'), 'time_basis_code', immo_pj_text(p, 'time_basis_code'),
                                                               'cost_principle_code', immo_pj_text(p, 'cost_principle_code')));
            v_created := v_created || jsonb_build_object('billing_group_id', g.id, 'name', g.name, 'settlement_id', v_res -> 'settlement_id', 'period_from', v_sug -> 'period_from', 'period_to', v_sug -> 'period_to');
        END IF;
    END LOOP;
    RETURN immo_ok(jsonb_build_object('owner_id', v_owner, 'year', v_year, 'dry_run', v_dry, 'created', v_created, 'skipped', v_skipped));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Kostenübersicht je Kreis mit Vorjahresvergleich und fehlenden wiederkehrenden Kostenarten
-- ---------------------------------------------------------------------------------------------------------------------

-- Summe der anteilig auf den Zeitraum entfallenden Posten je Kostenart (Tagesanteil des Leistungszeitraums)
CREATE OR REPLACE FUNCTION immo_p1g_cost_sums(p_group integer, p_from date, p_to date) RETURNS TABLE (cost_type_code text, amount numeric, item_count integer, provisional_count integer, no_document_count integer)
LANGUAGE sql STABLE AS $$
    SELECT c.cost_type_code,
           COALESCE(sum(COALESCE(c.amount_gross, c.amount_net) * (LEAST(c.period_to, p_to) - GREATEST(c.period_from, p_from) + 1)::numeric / (c.period_to - c.period_from + 1)), 0),
           count(*)::integer, (count(*) FILTER (WHERE c.is_provisional))::integer, (count(*) FILTER (WHERE c.document_id IS NULL AND c.ap_id IS NULL))::integer
      FROM immo_p1g_group_items(p_group, p_from, p_to) c
     WHERE c.status_code = 'confirmed'
     GROUP BY c.cost_type_code
$$;

-- {billing_group_id, period_from, period_to}: je Kostenart Summe, Vorjahr, Veränderung in Prozent, Ausreißer (Schwelle aus Einstellung warn_cost_jump_pct), fehlende Kostenarten
CREATE OR REPLACE FUNCTION immo_settlement_cost_overview(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_group integer := immo_pj_int(p, 'billing_group_id');
    v_from date := immo_pj_date(p, 'period_from');
    v_to date := immo_pj_date(p, 'period_to');
    g billing_groups_immo%ROWTYPE;
    v_pf date; v_pt date;
    v_thr numeric;
    v_rows jsonb; v_missing jsonb; v_imp record;
BEGIN
    IF v_group IS NULL OR v_from IS NULL OR v_to IS NULL THEN PERFORM immo_raise('param', 'Abrechnungskreis und Zeitraum sind nötig', jsonb_build_object('field', 'billing_group_id')); END IF;
    IF v_to < v_from THEN PERFORM immo_raise('param', 'Das Ende des Zeitraums liegt vor dem Beginn', jsonb_build_object('field', 'period_to')); END IF;
    SELECT * INTO g FROM billing_groups_immo WHERE id = v_group;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Abrechnungskreis nicht gefunden', jsonb_build_object('billing_group_id', v_group)); END IF;
    v_pf := (v_from - interval '1 year')::date; v_pt := (v_to - interval '1 year')::date;
    v_thr := immo_setting_num('warn_cost_jump_pct', g.owner_id, NULL, v_to);
    SELECT x.id, x.total_costs, x.total_tenant_share INTO v_imp FROM settlements_immo x
     WHERE x.billing_group_id = v_group AND x.is_imported AND x.status_code NOT IN ('cancelled', 'superseded') AND x.period_from <= v_pt AND x.period_to >= v_pf ORDER BY x.period_to DESC, x.id DESC LIMIT 1;
    WITH cur AS (SELECT * FROM immo_p1g_cost_sums(v_group, v_from, v_to)), pri AS (SELECT * FROM immo_p1g_cost_sums(v_group, v_pf, v_pt)),
    j AS (
        SELECT COALESCE(cur.cost_type_code, pri.cost_type_code) AS ct, cur.amount AS cur_amount, pri.amount AS prior_amount, cur.item_count, cur.provisional_count, cur.no_document_count
          FROM cur FULL JOIN pri ON pri.cost_type_code = cur.cost_type_code
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object('cost_type_code', j.ct, 'cost_type_name', t.name, 'amount', round(COALESCE(j.cur_amount, 0), 2), 'prior_amount', round(j.prior_amount, 2),
               'change_pct', CASE WHEN COALESCE(j.prior_amount, 0) <> 0 THEN round((COALESCE(j.cur_amount, 0) - j.prior_amount) / abs(j.prior_amount) * 100, 1) END,
               'outlier', CASE WHEN v_thr IS NULL OR COALESCE(j.prior_amount, 0) = 0 OR j.cur_amount IS NULL THEN false
                               ELSE abs((j.cur_amount - j.prior_amount) / abs(j.prior_amount) * 100) > v_thr END,
               'missing', (j.cur_amount IS NULL AND COALESCE(j.prior_amount, 0) <> 0), 'new', (j.prior_amount IS NULL AND j.cur_amount IS NOT NULL),
               'item_count', COALESCE(j.item_count, 0), 'provisional_count', COALESCE(j.provisional_count, 0), 'no_document_count', COALESCE(j.no_document_count, 0))
               ORDER BY t.sort, j.ct), '[]'::jsonb)
      INTO v_rows FROM j LEFT JOIN cost_types_immo t ON t.code = j.ct;
    SELECT COALESCE(jsonb_agg(r -> 'cost_type_code'), '[]'::jsonb) INTO v_missing FROM jsonb_array_elements(v_rows) r WHERE (r ->> 'missing')::boolean;
    RETURN immo_ok(jsonb_build_object('billing_group_id', v_group, 'period_from', v_from, 'period_to', v_to, 'prior_from', v_pf, 'prior_to', v_pt, 'threshold_pct', v_thr,
        'rows', v_rows, 'missing_cost_types', v_missing,
        'total', (SELECT round(COALESCE(sum((r ->> 'amount')::numeric), 0), 2) FROM jsonb_array_elements(v_rows) r),
        'prior_total', COALESCE(NULLIF((SELECT round(COALESCE(sum((r ->> 'prior_amount')::numeric), 0), 2) FROM jsonb_array_elements(v_rows) r), 0), v_imp.total_costs, v_imp.total_tenant_share, 0),
        'prior_imported_settlement_id', v_imp.id, 'prior_imported_total_costs', v_imp.total_costs, 'prior_imported_tenant_share', v_imp.total_tenant_share,
        'items', immo_p9d_cost_item_rows(v_group, v_from, v_to)));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Vollständigkeits-Check vor der Berechnung
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_settlement_precheck(p_settlement_id integer) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    s settlements_immo%ROWTYPE;
    v_items jsonb := '[]'::jsonb;
    v_tol integer;
    r record;
    v_cl jsonb;
    v_ov jsonb;
    v_b integer;
BEGIN
    s := immo_p1g_settlement(p_settlement_id);
    v_tol := COALESCE(immo_setting_num('settlement_reading_tolerance_days', s.owner_id, NULL, s.period_to)::integer, 31);
    -- 1. Ablesungen zum Stichtag: je Messstelle des Kreises mit Zuordnung oder Zählerterm eine Ablesung am Beginn und am Ende (Toleranz aus Einstellung)
    FOR r IN SELECT mp.id, mp.name,
                    (SELECT max(rd.reading_date) FROM meter_readings_immo rd WHERE rd.meter_point_id = mp.id AND rd.reading_date BETWEEN s.period_to - v_tol AND s.period_to + v_tol) AS end_reading,
                    (SELECT max(rd.reading_date) FROM meter_readings_immo rd WHERE rd.meter_point_id = mp.id AND rd.reading_date BETWEEN s.period_from - 1 - v_tol AND s.period_from - 1 + v_tol) AS start_reading,
                    (SELECT count(*) FROM meter_readings_immo rd WHERE rd.meter_point_id = mp.id) AS n
               FROM immo_p1_group_points(s.billing_group_id, s.period_from, s.period_to) gp JOIN meter_points_immo mp ON mp.id = gp.point_id
              WHERE mp.point_kind_code = 'physical'
                AND (EXISTS (SELECT 1 FROM meter_assignments_immo a WHERE a.meter_point_id = mp.id) OR EXISTS (SELECT 1 FROM alloc_rule_parts_immo ap WHERE ap.key_type_code = 'consumption'))
              ORDER BY mp.id LOOP
        IF r.end_reading IS NULL THEN
            v_items := v_items || jsonb_build_object('code', 'READING-MISSING-END', 'severity', CASE WHEN r.n = 0 THEN 'blocking' ELSE 'warning' END,
                'message', 'Zähler ' || COALESCE(r.name, r.id::text) || ': keine Ablesung zum Ende des Zeitraums', 'meter_point_id', r.id, 'on', s.period_to);
        END IF;
        IF r.start_reading IS NULL AND r.n > 0 THEN
            v_items := v_items || jsonb_build_object('code', 'READING-MISSING-START', 'severity', 'warning',
                'message', 'Zähler ' || COALESCE(r.name, r.id::text) || ': keine Ablesung zum Beginn des Zeitraums', 'meter_point_id', r.id, 'on', s.period_from - 1);
        END IF;
    END LOOP;
    -- 2. Belege: bestätigte Posten ohne Beleg, vorläufige und noch nicht bestätigte Posten
    FOR r IN SELECT c.id, c.cost_type_code, c.title, c.status_code, c.is_provisional, (c.document_id IS NULL AND c.ap_id IS NULL AND NOT EXISTS (
                     SELECT 1 FROM document_links_immo l WHERE l.entity_type = 'cost_item' AND l.entity_id = c.id AND l.valid_to IS NULL)) AS no_doc
               FROM immo_p1g_group_items(s.billing_group_id, s.period_from, s.period_to) c ORDER BY c.id LOOP
        IF r.status_code = 'draft' THEN
            v_items := v_items || jsonb_build_object('code', 'COST-ITEM-DRAFT', 'severity', 'warning', 'message', 'Kostenposten "' || COALESCE(r.title, r.cost_type_code) || '" ist noch nicht bestätigt und wird nicht gerechnet', 'cost_item_id', r.id, 'cost_type_code', r.cost_type_code);
        ELSE
            IF r.is_provisional THEN
                v_items := v_items || jsonb_build_object('code', 'COST-ITEM-PROVISIONAL', 'severity', 'warning', 'message', 'Kostenposten "' || COALESCE(r.title, r.cost_type_code) || '" ist vorläufig', 'cost_item_id', r.id, 'cost_type_code', r.cost_type_code);
            END IF;
            IF r.no_doc THEN
                v_items := v_items || jsonb_build_object('code', 'COST-ITEM-NO-DOCUMENT', 'severity', 'info', 'message', 'Zum Kostenposten "' || COALESCE(r.title, r.cost_type_code) || '" fehlt der Beleg (Belegeinsicht)', 'cost_item_id', r.id, 'cost_type_code', r.cost_type_code);
            END IF;
        END IF;
    END LOOP;
    -- 3. Kostenarten ohne Schlüssel: weder Regel noch Voreinstellung der Kostenart
    FOR r IN SELECT DISTINCT c.cost_type_code, t.name, t.default_key_type_code FROM immo_p1g_group_items(s.billing_group_id, s.period_from, s.period_to) c
               JOIN cost_types_immo t ON t.code = c.cost_type_code WHERE c.status_code = 'confirmed' ORDER BY 1 LOOP
        IF immo_p1_rule_at(s.id, r.cost_type_code, s.period_to) IS NULL AND immo_p1_rule_at(s.id, r.cost_type_code, s.period_from) IS NULL THEN
            v_items := v_items || jsonb_build_object('code', 'KEY-MISSING', 'severity', CASE WHEN r.default_key_type_code IS NULL THEN 'blocking' ELSE 'info' END,
                'message', 'Für die Kostenart ' || COALESCE(r.name, r.cost_type_code) || ' gibt es keine Verteilregel'
                           || CASE WHEN r.default_key_type_code IS NULL THEN '; es gilt der gesetzliche Flächenschlüssel' ELSE '; es gilt die Voreinstellung der Kostenart' END,
                'cost_type_code', r.cost_type_code);
        END IF;
    END LOOP;
    -- 4. wiederkehrende Kostenarten des Vorjahres ohne Posten
    v_ov := immo_settlement_cost_overview(jsonb_build_object('billing_group_id', s.billing_group_id, 'period_from', s.period_from, 'period_to', s.period_to));
    FOR r IN SELECT x ->> 'cost_type_code' AS ct, x ->> 'cost_type_name' AS nm FROM jsonb_array_elements(v_ov -> 'rows') x WHERE (x ->> 'missing')::boolean LOOP
        v_items := v_items || jsonb_build_object('code', 'COST-TYPE-MISSING', 'severity', 'warning', 'message', COALESCE(r.nm, r.ct) || ' fehlt noch (im Vorjahr vorhanden)', 'cost_type_code', r.ct);
    END LOOP;
    FOR r IN SELECT x ->> 'cost_type_code' AS ct, x ->> 'cost_type_name' AS nm, x ->> 'change_pct' AS pct FROM jsonb_array_elements(v_ov -> 'rows') x WHERE (x ->> 'outlier')::boolean LOOP
        v_items := v_items || jsonb_build_object('code', 'COST-JUMP', 'severity', 'info', 'message', COALESCE(r.nm, r.ct) || ': Veränderung gegenüber dem Vorjahr ' || r.pct || ' Prozent', 'cost_type_code', r.ct);
    END LOOP;
    -- 5. ungeklärte Klärungspunkte (Abrechnung, Kreis, Häuser)
    v_cl := immo_clarification_blockers('settlement', s.id);
    FOR r IN SELECT x FROM jsonb_array_elements(v_cl) x LOOP
        v_items := v_items || jsonb_build_object('code', 'CLARIFICATION-OPEN', 'severity', 'blocking', 'message', 'Ungeklärt: ' || COALESCE(r.x ->> 'question', 'Klärungspunkt'), 'clarification_id', r.x -> 'id');
    END LOOP;
    FOR v_b IN SELECT b.building_id FROM immo_p1_group_buildings(s.billing_group_id, s.period_from, s.period_to) b LOOP
        FOR r IN SELECT x FROM jsonb_array_elements(immo_clarification_blockers('building', v_b)) x LOOP
            v_items := v_items || jsonb_build_object('code', 'CLARIFICATION-OPEN', 'severity', 'blocking', 'message', 'Ungeklärt: ' || COALESCE(r.x ->> 'question', 'Klärungspunkt'), 'clarification_id', r.x -> 'id', 'building_id', v_b);
        END LOOP;
    END LOOP;
    FOR r IN SELECT x FROM jsonb_array_elements(immo_clarification_blockers('billing_group', s.billing_group_id)) x LOOP
        v_items := v_items || jsonb_build_object('code', 'CLARIFICATION-OPEN', 'severity', 'blocking', 'message', 'Ungeklärt: ' || COALESCE(r.x ->> 'question', 'Klärungspunkt'), 'clarification_id', r.x -> 'id');
    END LOOP;
    RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'items', v_items,
        'can_calculate', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_items) i WHERE i ->> 'severity' = 'blocking'),
        'counts', jsonb_build_object('blocking', (SELECT count(*) FROM jsonb_array_elements(v_items) i WHERE i ->> 'severity' = 'blocking'),
                                     'warning', (SELECT count(*) FROM jsonb_array_elements(v_items) i WHERE i ->> 'severity' = 'warning'),
                                     'info', (SELECT count(*) FROM jsonb_array_elements(v_items) i WHERE i ->> 'severity' = 'info'))));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Kostenpositionen pflegen
-- ---------------------------------------------------------------------------------------------------------------------

-- Speichern: {id?, cost_type_code, billing_group_id|building_id|plot_id|unit_id, title, vendor_id, invoice_no, invoice_date, paid_on, period_from, period_to,
--   amount_gross, amount_net, tax_rate, tax_amount, non_allocable_amount, non_allocable_pct, labor_amount, tax35a_type_code, status_code, is_provisional, document_id, note, cost_principle_code (accrual_by_period = nach Leistungszeitraum, Standard | cash_basis = voll im Jahr der Zahlung bzw. Rechnung)}
CREATE OR REPLACE FUNCTION immo_cost_item_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'id');
    c cost_items_immo%ROWTYPE;
    v_warn jsonb := '[]'::jsonb;
    v_dup integer;
    v_sid integer;
    v_status text;
BEGIN
    IF v_id IS NOT NULL THEN
        SELECT * INTO c FROM cost_items_immo WHERE id = v_id;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Kostenposten nicht gefunden', jsonb_build_object('cost_item_id', v_id)); END IF;
    END IF;
    c.cost_type_code := COALESCE(immo_pj_text(p, 'cost_type_code'), c.cost_type_code);
    IF c.cost_type_code IS NULL THEN PERFORM immo_raise('param', 'Die Kostenart fehlt', jsonb_build_object('field', 'cost_type_code')); END IF;
    IF NOT EXISTS (SELECT 1 FROM cost_types_immo t WHERE t.code = c.cost_type_code AND t.active) THEN PERFORM immo_raise('param', 'Unbekannte Kostenart', jsonb_build_object('field', 'cost_type_code')); END IF;
    IF jsonb_exists(p, 'billing_group_id') OR jsonb_exists(p, 'building_id') OR jsonb_exists(p, 'plot_id') OR jsonb_exists(p, 'unit_id') THEN
        c.billing_group_id := immo_pj_int(p, 'billing_group_id'); c.building_id := immo_pj_int(p, 'building_id');
        c.plot_id := immo_pj_int(p, 'plot_id'); c.unit_id := immo_pj_int(p, 'unit_id');
    END IF;
    IF num_nonnulls(c.billing_group_id, c.building_id, c.plot_id, c.unit_id) <> 1 THEN
        PERFORM immo_raise('param', 'Genau eines von Abrechnungskreis, Haus, Grundstück oder Einheit muss gesetzt sein', jsonb_build_object('field', 'billing_group_id'));
    END IF;
    c.title := COALESCE(CASE WHEN jsonb_exists(p, 'title') THEN immo_pj_text(p, 'title') ELSE c.title END, c.title);
    c.vendor_id := CASE WHEN jsonb_exists(p, 'vendor_id') THEN immo_pj_int(p, 'vendor_id') ELSE c.vendor_id END;
    c.invoice_no := CASE WHEN jsonb_exists(p, 'invoice_no') THEN immo_pj_text(p, 'invoice_no') ELSE c.invoice_no END;
    c.invoice_date := CASE WHEN jsonb_exists(p, 'invoice_date') THEN immo_pj_date(p, 'invoice_date') ELSE c.invoice_date END;
    c.paid_on := CASE WHEN jsonb_exists(p, 'paid_on') THEN immo_pj_date(p, 'paid_on') ELSE c.paid_on END;
    c.period_from := COALESCE(immo_pj_date(p, 'period_from'), c.period_from);
    c.period_to := COALESCE(immo_pj_date(p, 'period_to'), c.period_to);
    IF c.period_from IS NULL OR c.period_to IS NULL THEN PERFORM immo_raise('param', 'Der Leistungszeitraum fehlt', jsonb_build_object('field', 'period_from')); END IF;
    IF c.period_to < c.period_from THEN PERFORM immo_raise('param', 'Das Ende des Leistungszeitraums liegt vor dem Beginn', jsonb_build_object('field', 'period_to')); END IF;
    c.amount_gross := CASE WHEN jsonb_exists(p, 'amount_gross') THEN immo_try_numeric(p ->> 'amount_gross') ELSE c.amount_gross END;
    c.amount_net := CASE WHEN jsonb_exists(p, 'amount_net') THEN immo_try_numeric(p ->> 'amount_net') ELSE c.amount_net END;
    c.tax_rate := CASE WHEN jsonb_exists(p, 'tax_rate') THEN immo_try_numeric(p ->> 'tax_rate') ELSE c.tax_rate END;
    c.tax_amount := CASE WHEN jsonb_exists(p, 'tax_amount') THEN immo_try_numeric(p ->> 'tax_amount') ELSE c.tax_amount END;
    c.non_allocable_amount := CASE WHEN jsonb_exists(p, 'non_allocable_amount') THEN immo_try_numeric(p ->> 'non_allocable_amount') ELSE c.non_allocable_amount END;
    c.non_allocable_pct := CASE WHEN jsonb_exists(p, 'non_allocable_pct') THEN immo_try_numeric(p ->> 'non_allocable_pct') ELSE c.non_allocable_pct END;
    c.labor_amount := CASE WHEN jsonb_exists(p, 'labor_amount') THEN immo_try_numeric(p ->> 'labor_amount') ELSE c.labor_amount END;
    c.tax35a_type_code := CASE WHEN jsonb_exists(p, 'tax35a_type_code') THEN immo_pj_text(p, 'tax35a_type_code') ELSE c.tax35a_type_code END;
    c.is_provisional := CASE WHEN jsonb_exists(p, 'is_provisional') THEN immo_pj_bool(p, 'is_provisional', false) ELSE COALESCE(c.is_provisional, false) END;
    c.document_id := CASE WHEN jsonb_exists(p, 'document_id') THEN immo_pj_int(p, 'document_id') ELSE c.document_id END;
    c.note := CASE WHEN jsonb_exists(p, 'note') THEN immo_pj_text(p, 'note') ELSE c.note END;
    c.cost_principle_code := CASE WHEN jsonb_exists(p, 'cost_principle_code') THEN COALESCE(immo_pj_text(p, 'cost_principle_code'), 'accrual_by_period') ELSE c.cost_principle_code END;
    IF c.cost_principle_code IS NOT NULL AND NOT EXISTS (SELECT 1 FROM cost_principles_immo x WHERE x.code = c.cost_principle_code AND x.active IS NOT FALSE) THEN
        PERFORM immo_raise('param', 'Unbekanntes Abgrenzungsprinzip (accrual_by_period, cash_basis, consumption)', jsonb_build_object('field', 'cost_principle_code'));
    END IF;
    v_status := COALESCE(immo_pj_text(p, 'status_code'), c.status_code, 'confirmed');
    IF NOT EXISTS (SELECT 1 FROM cost_item_statuses_immo s WHERE s.code = v_status) THEN PERFORM immo_raise('param', 'Unbekannter Status', jsonb_build_object('field', 'status_code')); END IF;
    IF num_nonnulls(c.amount_gross, c.amount_net) = 0 THEN PERFORM immo_raise('param', 'Der Betrag fehlt', jsonb_build_object('field', 'amount_gross')); END IF;
    IF c.non_allocable_pct IS NOT NULL AND (c.non_allocable_pct < 0 OR c.non_allocable_pct > 100) THEN PERFORM immo_raise('param', 'Der nicht umlagefähige Anteil liegt außerhalb von 0 bis 100 Prozent', jsonb_build_object('field', 'non_allocable_pct')); END IF;
    IF c.labor_amount IS NOT NULL AND c.labor_amount > COALESCE(c.amount_gross, c.amount_net) AND COALESCE(c.amount_gross, c.amount_net) >= 0 THEN
        PERFORM immo_raise('param', 'Der Lohnanteil ist größer als der Betrag', jsonb_build_object('field', 'labor_amount'));
    END IF;
    -- Sperre: weder der alte noch der neue Stand darf in einer festgeschriebenen Abrechnung liegen (der Auslöser prüft beides; hier die klare Meldung vorab)
    IF v_id IS NOT NULL THEN
        v_sid := immo_p1g_locked_for_item(c.billing_group_id, c.building_id, c.plot_id, c.unit_id, c.period_from, c.period_to);
        IF v_sid IS NOT NULL THEN
            PERFORM immo_raise('locked', 'Der Kostenposten gehört zu einer festgeschriebenen Abrechnung', jsonb_build_object('settlement_id', v_sid, 'cost_item_id', v_id));
        END IF;
    END IF;
    -- Dublettenwarnung: gleiche Rechnungsnummer und gleicher Lieferant
    IF c.invoice_no IS NOT NULL THEN
        SELECT x.id INTO v_dup FROM cost_items_immo x WHERE x.invoice_no = c.invoice_no AND x.vendor_id IS NOT DISTINCT FROM c.vendor_id AND x.status_code <> 'void' AND x.id IS DISTINCT FROM v_id ORDER BY x.id LIMIT 1;
        IF v_dup IS NOT NULL THEN v_warn := v_warn || jsonb_build_object('code', 'DUPLICATE', 'message', 'Es gibt schon einen Kostenposten mit dieser Rechnungsnummer', 'cost_item_id', v_dup); END IF;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM cost_types_immo t WHERE t.code = c.cost_type_code AND (t.allocable_residential OR t.allocable_commercial)) THEN
        v_warn := v_warn || jsonb_build_object('code', 'NOT-ALLOCABLE', 'message', 'Die Kostenart ist nach der Betriebskostenverordnung nicht umlagefähig');
    END IF;
    IF v_id IS NULL THEN
        INSERT INTO cost_items_immo (cost_type_code, plot_id, billing_group_id, building_id, unit_id, title, vendor_id, invoice_no, invoice_date, paid_on, period_from, period_to,
                amount_net, tax_rate, tax_amount, amount_gross, non_allocable_pct, non_allocable_amount, labor_amount, tax35a_type_code, is_provisional, status_code, document_id, note, source_code, cost_principle_code)
        VALUES (c.cost_type_code, c.plot_id, c.billing_group_id, c.building_id, c.unit_id, c.title, c.vendor_id, c.invoice_no, c.invoice_date, c.paid_on, c.period_from, c.period_to,
                c.amount_net, c.tax_rate, c.tax_amount, c.amount_gross, c.non_allocable_pct, c.non_allocable_amount, c.labor_amount, c.tax35a_type_code, c.is_provisional, v_status, c.document_id, c.note,
                COALESCE(immo_pj_text(p, 'source_code'), 'manual'), COALESCE(c.cost_principle_code, 'accrual_by_period'))
        RETURNING id INTO v_id;
    ELSE
        UPDATE cost_items_immo SET cost_type_code = c.cost_type_code, plot_id = c.plot_id, billing_group_id = c.billing_group_id, building_id = c.building_id, unit_id = c.unit_id, title = c.title,
               vendor_id = c.vendor_id, invoice_no = c.invoice_no, invoice_date = c.invoice_date, paid_on = c.paid_on, period_from = c.period_from, period_to = c.period_to,
               amount_net = c.amount_net, tax_rate = c.tax_rate, tax_amount = c.tax_amount, amount_gross = c.amount_gross, non_allocable_pct = c.non_allocable_pct,
               non_allocable_amount = c.non_allocable_amount, labor_amount = c.labor_amount, tax35a_type_code = c.tax35a_type_code, is_provisional = c.is_provisional,
               status_code = v_status, document_id = c.document_id, note = c.note, cost_principle_code = COALESCE(c.cost_principle_code, cost_principle_code), updated_at = now()
         WHERE id = v_id;
    END IF;
    RETURN immo_ok(jsonb_build_object('cost_item_id', v_id, 'warnings', v_warn));
END
$$;

CREATE OR REPLACE FUNCTION immo_cost_item_delete(p_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE c cost_items_immo%ROWTYPE; v_sid integer;
BEGIN
    IF p_id IS NULL THEN PERFORM immo_raise('param', 'Der Kostenposten fehlt', jsonb_build_object('field', 'cost_item_id')); END IF;
    SELECT * INTO c FROM cost_items_immo WHERE id = p_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Kostenposten nicht gefunden', jsonb_build_object('cost_item_id', p_id)); END IF;
    v_sid := immo_p1g_locked_for_item(c.billing_group_id, c.building_id, c.plot_id, c.unit_id, c.period_from, c.period_to);
    IF v_sid IS NOT NULL THEN PERFORM immo_raise('locked', 'Der Kostenposten gehört zu einer festgeschriebenen Abrechnung', jsonb_build_object('settlement_id', v_sid, 'cost_item_id', p_id)); END IF;
    DELETE FROM cost_item_splits_immo WHERE cost_item_id = p_id;
    DELETE FROM cost_items_immo WHERE id = p_id;
    RETURN immo_ok(jsonb_build_object('cost_item_id', p_id, 'deleted', true));
END
$$;

-- Aus einer Eingangsrechnung des ERP zuordnen: {ap_id, cost_type_code, period_from, period_to, billing_group_id|building_id|plot_id|unit_id}
CREATE OR REPLACE FUNCTION immo_cost_item_from_ap(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_ap integer := immo_pj_int(p, 'ap_id');
    a ap%ROWTYPE;
    v_res jsonb;
    v_pl jsonb;
    v_id integer;
BEGIN
    IF v_ap IS NULL THEN PERFORM immo_raise('param', 'Die Eingangsrechnung fehlt', jsonb_build_object('field', 'ap_id')); END IF;
    SELECT * INTO a FROM ap WHERE id = v_ap;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Eingangsrechnung nicht gefunden', jsonb_build_object('ap_id', v_ap)); END IF;
    IF EXISTS (SELECT 1 FROM cost_items_immo c WHERE c.ap_id = v_ap AND c.status_code <> 'void') AND NOT immo_pj_bool(p, 'allow_duplicate', false) THEN
        PERFORM immo_raise('duplicate', 'Diese Eingangsrechnung ist schon einem Kostenposten zugeordnet', jsonb_build_object('ap_id', v_ap));
    END IF;
    v_pl := jsonb_build_object('cost_type_code', p -> 'cost_type_code', 'billing_group_id', p -> 'billing_group_id', 'building_id', p -> 'building_id', 'plot_id', p -> 'plot_id', 'unit_id', p -> 'unit_id',
        'title', COALESCE(immo_pj_text(p, 'title'), 'Eingangsrechnung ' || COALESCE(a.invnumber, a.id::text)), 'vendor_id', a.vendor_id, 'invoice_no', a.invnumber, 'invoice_date', a.transdate,
        'paid_on', CASE WHEN COALESCE(a.paid, 0) >= COALESCE(a.amount, 0) AND COALESCE(a.amount, 0) <> 0 THEN a.datepaid END,
        'period_from', COALESCE(immo_pj_date(p, 'period_from'), a.transdate), 'period_to', COALESCE(immo_pj_date(p, 'period_to'), a.transdate),
        'amount_gross', a.amount, 'amount_net', a.netamount, 'tax_amount', a.amount - a.netamount, 'status_code', COALESCE(immo_pj_text(p, 'status_code'), 'confirmed'), 'source_code', 'import');
    v_res := immo_cost_item_save(v_pl);
    v_id := (v_res ->> 'cost_item_id')::integer;
    UPDATE cost_items_immo SET ap_id = v_ap WHERE id = v_id;
    RETURN v_res || jsonb_build_object('ap_id', v_ap);
END
$$;

-- Aus einem Dokument-Vorschlag (Auslesung, P6) übernehmen: {extraction_id, decisions?, cost_type_code?, billing_group_id?}
CREATE OR REPLACE FUNCTION immo_cost_item_from_proposal(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_ext bigint := immo_pj_bigint(p, 'extraction_id');
    v_res jsonb;
    v_ids jsonb;
BEGIN
    IF v_ext IS NULL THEN PERFORM immo_raise('param', 'Die Auslesung fehlt', jsonb_build_object('field', 'extraction_id')); END IF;
    IF NOT EXISTS (SELECT 1 FROM ai_extraction_proposals_immo pr WHERE pr.extraction_id = v_ext AND pr.target_table = 'cost_items_immo') THEN
        PERFORM immo_raise('not_found', 'Zur Auslesung gibt es keinen Kostenposten-Vorschlag', jsonb_build_object('extraction_id', v_ext));
    END IF;
    v_res := immo_extraction_apply(v_ext, COALESCE(p -> 'decisions', '{}'::jsonb));
    SELECT COALESCE(jsonb_agg(pr.resulting_id), '[]'::jsonb) INTO v_ids FROM ai_extraction_proposals_immo pr WHERE pr.extraction_id = v_ext AND pr.target_table = 'cost_items_immo' AND pr.resulting_id IS NOT NULL;
    IF immo_pj_text(p, 'cost_type_code') IS NOT NULL OR immo_pj_int(p, 'billing_group_id') IS NOT NULL THEN
        UPDATE cost_items_immo SET cost_type_code = COALESCE(immo_pj_text(p, 'cost_type_code'), cost_type_code),
               billing_group_id = CASE WHEN immo_pj_int(p, 'billing_group_id') IS NOT NULL THEN immo_pj_int(p, 'billing_group_id') ELSE billing_group_id END,
               building_id = CASE WHEN immo_pj_int(p, 'billing_group_id') IS NOT NULL THEN NULL ELSE building_id END
         WHERE id IN (SELECT jsonb_array_elements_text(v_ids)::integer);
    END IF;
    RETURN immo_ok(jsonb_build_object('extraction_id', v_ext, 'cost_item_ids', v_ids, 'apply', v_res));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Neue Vorauszahlung nach § 560 Abs. 4 BGB (Vorschlag aus den Jahreskosten; Rundung und Wirksamkeit aus Daten)
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p1g_prepay_rows(p_settlement_id integer, p_as_of date DEFAULT CURRENT_DATE) RETURNS TABLE (
    settlement_tenant_id integer, annual_costs numeric, monthly_current numeric, monthly_new numeric, new_from date, basis text)
LANGUAGE plpgsql STABLE AS $$
DECLARE
    s settlements_immo%ROWTYPE;
    t record;
    v_step numeric := COALESCE(immo_setting_num('prepayment_rounding_eur', NULL, NULL, p_as_of), 1);
    v_mode text := COALESCE(immo_setting('prepayment_rounding_mode'), 'up');
    v_off integer;
    v_anchor date;
    v_annual numeric; v_cur numeric; v_new numeric; v_months numeric;
BEGIN
    s := immo_p1g_settlement(p_settlement_id);
    IF v_step <= 0 THEN v_step := 1; END IF;
    v_off := immo_p1_legal_num('immo.560.effective_month_offset', s.period_to, s.owner_id)::integer;
    FOR t IN SELECT st.* FROM settlement_tenants_immo st JOIN recipient_kinds_immo rk ON rk.code = st.recipient_kind_code
              WHERE st.settlement_id = s.id AND NOT rk.is_landlord_side AND st.contract_id IS NOT NULL AND COALESCE(st.use_days, 0) > 0 AND st.total_costs IS NOT NULL ORDER BY st.use_from, st.id LOOP
        v_annual := round(t.total_costs * COALESCE(t.period_days, (s.period_to - s.period_from + 1))::numeric / t.use_days, 2);
        v_months := t.use_days::numeric / COALESCE(t.period_days, (s.period_to - s.period_from + 1)) * 12;
        v_cur := CASE WHEN v_months > 0 AND t.prepay_used IS NOT NULL THEN round(t.prepay_used / v_months, 2) END;
        v_new := v_annual / 12;
        v_new := CASE WHEN v_mode = 'nearest' THEN round(v_new / v_step) * v_step ELSE ceil(v_new / v_step) * v_step END;
        IF v_new < 0 THEN v_new := 0; END IF;
        v_anchor := COALESCE(t.delivered_on, p_as_of);
        settlement_tenant_id := t.id; annual_costs := v_annual; monthly_current := v_cur; monthly_new := v_new;
        new_from := (date_trunc('month', v_anchor) + make_interval(months => v_off))::date;
        basis := 'Jahreskosten laut Abrechnung ' || to_char(s.period_from, 'DD.MM.YYYY') || ' bis ' || to_char(s.period_to, 'DD.MM.YYYY') || ': ' || immo_p1_fmt(v_annual, 2)
                 || ' EUR; ein Zwölftel ergibt ' || immo_p1_fmt(v_annual / 12, 2) || ' EUR, '
                 || CASE WHEN v_mode = 'nearest' THEN 'gerundet' ELSE 'aufgerundet' END || ' auf ' || immo_p1_fmt(v_step, 2) || ' EUR: ' || immo_p1_fmt(v_new, 2)
                 || ' EUR monatlich'
                 || COALESCE('; bisher ' || immo_p1_fmt(v_cur, 2) || ' EUR monatlich', '')
                 || '. Anpassung nach einer Abrechnung auf angemessene Höhe (§ 560 Abs. 4 BGB), wirksam ab ' || to_char(new_from, 'DD.MM.YYYY') || '.';
        RETURN NEXT;
    END LOOP;
END
$$;

-- Vorschlag je Mieter {settlement_id, as_of?, apply?}; apply schreibt die Felder new_prepay_* auf die Mieterzeilen (nur bei nicht festgeschriebener Abrechnung)
CREATE OR REPLACE FUNCTION immo_settlement_prepay_proposal(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s settlements_immo%ROWTYPE;
    v_asof date := COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE);
    v_rows jsonb;
    v_apply boolean := immo_pj_bool(p, 'apply', false);
BEGIN
    s := immo_p1g_settlement(immo_pj_int(p, 'settlement_id'));
    SELECT COALESCE(jsonb_agg(jsonb_build_object('settlement_tenant_id', r.settlement_tenant_id, 'annual_costs', r.annual_costs, 'monthly_current', r.monthly_current,
               'monthly_new', r.monthly_new, 'change', CASE WHEN r.monthly_current IS NOT NULL THEN r.monthly_new - r.monthly_current END, 'new_from', r.new_from, 'basis', r.basis,
               'recipient_name', immo_p9e_tenant_name(t.id), 'unit_label', t.unit_label) ORDER BY t.use_from, t.id), '[]'::jsonb)
      INTO v_rows FROM immo_p1g_prepay_rows(s.id, v_asof) r JOIN settlement_tenants_immo t ON t.id = r.settlement_tenant_id;
    IF v_apply THEN
        IF s.is_locked AND NOT COALESCE(s.is_imported, false) THEN PERFORM immo_raise('locked', 'Die Abrechnung ist festgeschrieben', jsonb_build_object('settlement_id', s.id)); END IF;
        IF s.is_locked THEN PERFORM set_config('oserp.allow_locked_write', 'on', true); END IF;
        UPDATE settlement_tenants_immo t SET new_prepay_amount = r.monthly_new, new_prepay_from = r.new_from, new_prepay_basis = r.basis
          FROM immo_p1g_prepay_rows(s.id, v_asof) r WHERE t.id = r.settlement_tenant_id;
        IF s.is_locked THEN PERFORM set_config('oserp.allow_locked_write', 'off', true); END IF;
    END IF;
    RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'as_of', v_asof, 'applied', v_apply, 'rows', v_rows));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Prüfen (Status berechnet -> geprüft)
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_settlement_review(p_settlement_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s settlements_immo%ROWTYPE;
    v_run jsonb;
BEGIN
    s := immo_p1g_settlement_lock(p_settlement_id);
    IF s.is_locked OR s.status_code NOT IN ('calculated', 'confirmed') THEN
        PERFORM immo_raise('state', 'Prüfen ist nur für eine berechnete, noch nicht fertiggestellte Abrechnung möglich', jsonb_build_object('settlement_id', s.id, 'status', s.status_code));
    END IF;
    v_run := immo_compliance_run('settlement', s.id, 'finalize');
    UPDATE settlements_immo SET status_code = CASE WHEN (v_run ->> 'can_finalize')::boolean THEN 'confirmed' ELSE 'calculated' END WHERE id = s.id;
    RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'status', (SELECT status_code FROM settlements_immo WHERE id = s.id),
        'can_finalize', (v_run ->> 'can_finalize')::boolean, 'counts', v_run -> 'counts', 'findings', v_run -> 'findings', 'not_checked', v_run -> 'not_checked'));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Festschreiben
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p1g_input_stamp(p_settlement_id integer) RETURNS timestamptz LANGUAGE plpgsql STABLE AS $$
DECLARE s settlements_immo%ROWTYPE; v1 timestamptz; v2 timestamptz; v3 timestamptz;
BEGIN
    s := immo_p1g_settlement(p_settlement_id);
    SELECT max(COALESCE(c.updated_at, c.created_at)) INTO v1 FROM immo_p1g_group_items(s.billing_group_id, s.period_from, s.period_to) c;
    SELECT max(COALESCE(rd.updated_at, rd.created_at)) INTO v2 FROM meter_readings_immo rd
     WHERE rd.meter_point_id IN (SELECT gp.point_id FROM immo_p1_group_points(s.billing_group_id, s.period_from, s.period_to) gp);
    SELECT max(COALESCE(r.updated_at, r.created_at)) INTO v3 FROM alloc_rules_immo r WHERE r.billing_group_id = s.billing_group_id;
    RETURN GREATEST(v1, v2, v3);
END
$$;

-- Hash über Kopf, Zeilen und Momentaufnahme der Parameter
CREATE OR REPLACE FUNCTION immo_p1g_snapshot_hash(p_settlement_id integer) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE s settlements_immo%ROWTYPE; v_text text;
BEGIN
    s := immo_p1g_settlement(p_settlement_id);
    SELECT concat_ws('#', s.id, s.version_no, s.period_from, s.period_to, s.total_costs, s.total_balance, s.params_snapshot::text,
        COALESCE((SELECT string_agg(concat_ws('|', l.settlement_tenant_id, l.cost_type_code, l.line_kind_code, l.part_role_code, l.amount, l.key_value, l.key_total), ';' ORDER BY l.settlement_tenant_id NULLS FIRST, l.cost_type_code, l.line_kind_code, l.part_role_code NULLS FIRST, l.id)
                    FROM settlement_lines_immo l WHERE l.settlement_id = s.id), ''),
        COALESCE((SELECT string_agg(concat_ws('|', t.id, t.contract_id, t.use_from, t.use_to, t.total_costs, t.prepay_used, t.balance, t.balance_payable), ';' ORDER BY t.id) FROM settlement_tenants_immo t WHERE t.settlement_id = s.id), ''))
      INTO v_text;
    RETURN encode(sha256(convert_to(v_text, 'UTF8')), 'hex');
END
$$;

-- Frist "Abrechnung versenden" anlegen (einmal je Abrechnung)
CREATE OR REPLACE FUNCTION immo_p1g_send_deadline(p_settlement_id integer) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE s settlements_immo%ROWTYPE; v_id bigint;
BEGIN
    s := immo_p1g_settlement(p_settlement_id);
    IF s.deadline_on IS NULL THEN RETURN NULL; END IF;
    SELECT d.id INTO v_id FROM deadlines_immo d WHERE d.entity_type = 'settlement' AND d.entity_id = s.id AND d.deadline_type_code = 'settlement_send' AND d.status_code <> 'done' LIMIT 1;
    IF v_id IS NOT NULL THEN RETURN v_id; END IF;
    RETURN immo_deadline_create(jsonb_build_object('deadline_type_code', 'settlement_send', 'entity_type', 'settlement', 'entity_id', s.id, 'owner_id', s.owner_id,
        'due_on', s.deadline_on::text, 'title', 'Abrechnung ' || to_char(s.period_from, 'DD.MM.YYYY') || ' bis ' || to_char(s.period_to, 'DD.MM.YYYY') || ' spätestens zustellen',
        'is_legal_deadline', true, 'legal_basis', '§ 556 Abs. 3 BGB', 'source_code', 'calculation'));
END
$$;

-- p_confirmations: [{finding_id, reason}] (alternativ check_id): bestätigt offene Befunde vor dem Tor. Scheitert das Tor, wird alles zurückgenommen.
CREATE OR REPLACE FUNCTION immo_settlement_finalize(p_settlement_id integer, p_user_id integer DEFAULT NULL, p_confirmations jsonb DEFAULT '[]'::jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s settlements_immo%ROWTYPE;
    v_conf jsonb;
    c jsonb;
    v_n integer := 0;
    v_gate jsonb;
    v_stamp timestamptz;
    v_cl jsonb;
    v_hash text;
    v_prev text := COALESCE(current_setting('oserp.allow_locked_write', true), '');
    v_charges jsonb;
    v_snap jsonb;
    v_notes jsonb;
    v_dl bigint;
BEGIN
    s := immo_p1g_settlement_lock(p_settlement_id);
    IF p_user_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_user_id::text, true); END IF;
    IF s.is_locked THEN PERFORM immo_raise('locked', 'Die Abrechnung ist schon festgeschrieben', jsonb_build_object('settlement_id', s.id, 'status', s.status_code)); END IF;
    IF s.status_code NOT IN ('calculated', 'confirmed') THEN
        PERFORM immo_raise('state', 'Fertigstellen ist nur für eine berechnete Abrechnung möglich; bitte zuerst berechnen', jsonb_build_object('settlement_id', s.id, 'status', s.status_code));
    END IF;
    v_stamp := immo_p1g_input_stamp(s.id);
    IF v_stamp IS NOT NULL AND s.calculated_at IS NOT NULL AND v_stamp > s.calculated_at THEN
        PERFORM immo_raise('stale', 'Rechnungen, Ablesungen oder die Verteilung haben sich seit der Berechnung geändert; bitte neu berechnen', jsonb_build_object('settlement_id', s.id, 'changed_at', v_stamp, 'calculated_at', s.calculated_at));
    END IF;
    v_conf := CASE WHEN p_confirmations IS NULL OR jsonb_typeof(p_confirmations) <> 'array' THEN '[]'::jsonb ELSE p_confirmations END;
    FOR c IN SELECT value FROM jsonb_array_elements(v_conf) LOOP
        IF jsonb_typeof(c) <> 'object' THEN PERFORM immo_raise('param', 'Eine Bestätigung ist ungültig', jsonb_build_object('field', 'confirmations')); END IF;
        PERFORM immo_compliance_confirm(COALESCE(immo_pj_bigint(c, 'finding_id'), immo_pj_bigint(c, 'check_id')), immo_pj_text(c, 'reason'));
        v_n := v_n + 1;
    END LOOP;
    -- Tor: Rechtsprüfung mit sperrenden Befunden, unbestätigten Warnungen und offenen Klärungspunkten
    v_gate := immo_compliance_gate('settlement', s.id);
    v_cl := immo_clarification_blockers('settlement', s.id);
    IF NOT (v_gate ->> 'can_finalize')::boolean OR jsonb_array_length(v_cl) > 0 THEN
        PERFORM immo_raise('blocked', 'Die Abrechnung kann noch nicht fertiggestellt werden: Die Prüfung hat Punkte gefunden, die zuerst behoben oder bestätigt werden müssen',
            jsonb_build_object('settlement_id', s.id, 'blocking', v_gate -> 'blocking', 'warning_open', v_gate -> 'warning_open', 'clarifications', v_cl, 'not_checked', v_gate -> 'not_checked'));
    END IF;
    -- neue Vorauszahlung (§ 560 Abs. 4 BGB) vor der Sperre auf die Mieterzeilen schreiben
    UPDATE settlement_tenants_immo t SET new_prepay_amount = r.monthly_new, new_prepay_from = r.new_from, new_prepay_basis = r.basis
      FROM immo_p1g_prepay_rows(s.id, CURRENT_DATE) r WHERE t.id = r.settlement_tenant_id;
    v_notes := immo_compliance_document_notes('settlement', s.id);
    v_snap := COALESCE(s.params_snapshot, '{}'::jsonb) || jsonb_build_object('finalize', jsonb_build_object('at', now(), 'compliance_run_id', v_gate -> 'run_id',
              'confirmed_deviations', v_notes, 'confirmed_count', jsonb_array_length(COALESCE(v_gate -> 'confirmed', '[]'::jsonb)),
              'legal_params', immo_legal_param_list('DE', s.period_to, NULL, s.owner_id)));
    PERFORM set_config('oserp.allow_locked_write', 'on', true);
    UPDATE settlements_immo SET params_snapshot = v_snap WHERE id = s.id;
    v_hash := immo_p1g_snapshot_hash(s.id);
    UPDATE settlements_immo SET is_locked = true, status_code = 'final', finalized_at = now(), finalized_by = immo_current_employee(), snapshot_hash = v_hash WHERE id = s.id;
    PERFORM set_config('oserp.allow_locked_write', v_prev, true);
    -- Sollstellung der Salden (idempotent), Frist, Signal, Protokoll
    v_charges := immo_charges_from_settlement(s.id, p_user_id);
    v_dl := immo_p1g_send_deadline(s.id);
    PERFORM immo_process_signal('settlement.finalized', 'settlement', s.id, jsonb_build_object('settlement_id', s.id, 'snapshot_hash', v_hash), NULL, NULL);
    PERFORM immo_audit_event('finalize', 'settlement', s.id, NULL, jsonb_build_object('table', 'settlements_immo', 'snapshot_hash', v_hash, 'version_no', s.version_no, 'confirmed', v_n));
    RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'status', 'final', 'snapshot_hash', v_hash, 'confirmed_findings', jsonb_array_length(COALESCE(v_gate -> 'confirmed', '[]'::jsonb)),
        'confirmed_now', v_n, 'charges', v_charges, 'deadline_id', v_dl, 'deviation_notes', v_notes));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Vergleich zweier Abrechnungen (Fassungen oder Vorjahr) je Mieter und Kostenart
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_settlement_compare(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    a settlements_immo%ROWTYPE; b settlements_immo%ROWTYPE;
    v_other integer := immo_pj_int(p, 'other_settlement_id');
    v_ten jsonb; v_ct jsonb;
BEGIN
    a := immo_p1g_settlement(immo_pj_int(p, 'settlement_id'));
    IF v_other IS NULL THEN
        SELECT * INTO b FROM settlements_immo x WHERE x.id = a.supersedes_id;
        IF NOT FOUND THEN
            SELECT * INTO b FROM settlements_immo x WHERE x.billing_group_id = a.billing_group_id AND x.settlement_kind_code = a.settlement_kind_code AND x.period_to < a.period_from
               AND x.status_code NOT IN ('cancelled', 'superseded') ORDER BY x.period_to DESC LIMIT 1;
        END IF;
        IF b.id IS NULL THEN RETURN immo_ok(jsonb_build_object('settlement_id', a.id, 'other_settlement_id', NULL, 'tenants', '[]'::jsonb, 'cost_types', '[]'::jsonb, 'note', 'Es gibt keine Vergleichsabrechnung')); END IF;
    ELSE
        b := immo_p1g_settlement(v_other);
    END IF;
    WITH x AS (
        SELECT COALESCE(n.unit_id, o.unit_id) AS unit_id, COALESCE(n.contract_id, o.contract_id) AS contract_id, COALESCE(n.recipient_kind_code, o.recipient_kind_code) AS kind,
               COALESCE(n.recipient_name, o.recipient_name) AS name, COALESCE(n.unit_label, o.unit_label) AS unit_label,
               n.total_costs AS new_total, o.total_costs AS old_total, n.prepay_used AS new_prepay, o.prepay_used AS old_prepay, n.balance AS new_balance, o.balance AS old_balance,
               n.balance_payable AS new_payable, o.balance_payable AS old_payable
          FROM (SELECT * FROM settlement_tenants_immo WHERE settlement_id = a.id) n
          FULL JOIN (SELECT * FROM settlement_tenants_immo WHERE settlement_id = b.id) o
            ON o.unit_id = n.unit_id AND o.contract_id IS NOT DISTINCT FROM n.contract_id AND o.recipient_kind_code = n.recipient_kind_code
               AND (a.supersedes_id = b.id OR extract(year FROM o.use_from) = extract(year FROM n.use_from) - 1 OR o.use_from = n.use_from)
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object('unit_id', unit_id, 'contract_id', contract_id, 'recipient_kind_code', kind, 'recipient_name', name, 'unit_label', unit_label,
               'total_costs', new_total, 'other_total_costs', old_total, 'diff_total_costs', COALESCE(new_total, 0) - COALESCE(old_total, 0),
               'balance', new_balance, 'other_balance', old_balance, 'diff_balance', COALESCE(new_balance, 0) - COALESCE(old_balance, 0),
               'balance_payable', new_payable, 'other_balance_payable', old_payable, 'prepay_used', new_prepay, 'other_prepay_used', old_prepay,
               'change_pct', CASE WHEN COALESCE(old_total, 0) <> 0 THEN round((COALESCE(new_total, 0) - old_total) / abs(old_total) * 100, 1) END)
               ORDER BY unit_id, contract_id), '[]'::jsonb) INTO v_ten FROM x;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('cost_type_code', COALESCE(n.cost_type_code, o.cost_type_code), 'gross_total', n.gross_total, 'other_gross_total', o.gross_total,
               'diff', COALESCE(n.gross_total, 0) - COALESCE(o.gross_total, 0),
               'change_pct', CASE WHEN COALESCE(o.gross_total, 0) <> 0 THEN round((COALESCE(n.gross_total, 0) - o.gross_total) / abs(o.gross_total) * 100, 1) END)
               ORDER BY COALESCE(n.cost_type_code, o.cost_type_code)), '[]'::jsonb) INTO v_ct
      FROM (SELECT * FROM settlement_cost_totals_immo WHERE settlement_id = a.id) n FULL JOIN (SELECT * FROM settlement_cost_totals_immo WHERE settlement_id = b.id) o ON o.cost_type_code = n.cost_type_code;
    RETURN immo_ok(jsonb_build_object('settlement_id', a.id, 'other_settlement_id', b.id, 'version_no', a.version_no, 'other_version_no', b.version_no,
        'kind', CASE WHEN a.supersedes_id = b.id THEN 'version' ELSE 'prior_period' END,
        'total_costs', a.total_costs, 'other_total_costs', b.total_costs, 'diff_total_costs', COALESCE(a.total_costs, 0) - COALESCE(b.total_costs, 0), 'tenants', v_ten, 'cost_types', v_ct));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Neue Fassung nach dem Festschreiben (Korrektur) und Stornieren
-- ---------------------------------------------------------------------------------------------------------------------
-- {settlement_id, reason, calculate?: bool}; die alte Fassung wird "ersetzt" und bleibt unverändert (Beweis für versendete Fassungen)
CREATE OR REPLACE FUNCTION immo_settlement_new_version(p_settlement_id integer, p_reason text, p_opts jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s settlements_immo%ROWTYPE;
    v_reason text;
    v_new integer;
    v_prev text := COALESCE(current_setting('oserp.allow_locked_write', true), '');
    v_calc jsonb;
    v_cmp jsonb;
BEGIN
    s := immo_p1g_settlement_lock(p_settlement_id);
    v_reason := immo_p1g_reason_check(p_reason);
    IF NOT s.is_locked OR s.status_code NOT IN ('final', 'sent', 'delivered', 'closed') THEN
        PERFORM immo_raise('state', 'Eine neue Fassung gibt es nur für eine fertiggestellte Abrechnung; eine noch nicht fertiggestellte wird einfach neu berechnet', jsonb_build_object('settlement_id', s.id, 'status', s.status_code));
    END IF;
    IF EXISTS (SELECT 1 FROM settlements_immo x WHERE x.supersedes_id = s.id) THEN
        PERFORM immo_raise('state', 'Es gibt schon eine neuere Fassung', jsonb_build_object('settlement_id', s.id));
    END IF;
    PERFORM set_config('oserp.allow_locked_write', 'on', true);
    UPDATE settlements_immo SET status_code = 'superseded' WHERE id = s.id;
    INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, owner_id, period_from, period_to, version_no, supersedes_id, version_reason, scenario, calc_profile_code, status_code,
            time_basis_code, cost_principle_code, costs_gross, is_demo, currency, note)
    VALUES (s.billing_group_id, s.settlement_kind_code, s.owner_id, s.period_from, s.period_to, s.version_no + 1, s.id, v_reason, s.scenario, s.calc_profile_code, 'draft',
            s.time_basis_code, s.cost_principle_code, s.costs_gross, s.is_demo, s.currency, s.note)
    RETURNING id INTO v_new;
    INSERT INTO settlement_adjustments_immo (settlement_id, adjustment_kind_code, cost_type_code, unit_id, contract_id, amount, pair_key, reason, contract_basis, note, extra)
    SELECT v_new, a.adjustment_kind_code, a.cost_type_code, a.unit_id, a.contract_id, a.amount, a.pair_key, a.reason, a.contract_basis, a.note, a.extra
      FROM settlement_adjustments_immo a WHERE a.settlement_id = s.id ORDER BY a.id;
    -- Handfelder der Mieterzeilen (Vorauszahlungskorrektur) bleiben erhalten
    INSERT INTO settlement_tenants_immo (settlement_id, unit_id, contract_id, party_id, recipient_kind_code, use_from, use_to, prepay_mode_code, prepay_manual_corr, prepay_manual_reason)
    SELECT v_new, t.unit_id, t.contract_id, t.party_id, t.recipient_kind_code, t.use_from, t.use_to, t.prepay_mode_code, t.prepay_manual_corr, t.prepay_manual_reason
      FROM settlement_tenants_immo t WHERE t.settlement_id = s.id AND (COALESCE(t.prepay_manual_corr, 0) <> 0 OR t.prepay_mode_code IS NOT NULL AND t.prepay_mode_code <> 'contract_target');
    PERFORM set_config('oserp.allow_locked_write', v_prev, true);
    PERFORM immo_audit_event('new_version', 'settlement', v_new, v_reason, jsonb_build_object('table', 'settlements_immo', 'supersedes_id', s.id, 'version_no', s.version_no + 1));
    IF immo_pj_bool(p_opts, 'calculate', false) THEN
        v_calc := immo_settlement_calculate(v_new, COALESCE(p_opts -> 'calc_opts', '{}'::jsonb));
        v_cmp := immo_settlement_compare(jsonb_build_object('settlement_id', v_new, 'other_settlement_id', s.id));
    END IF;
    RETURN immo_ok(jsonb_build_object('settlement_id', v_new, 'supersedes_id', s.id, 'version_no', s.version_no + 1, 'reason', v_reason, 'calculation', v_calc, 'comparison', v_cmp));
END
$$;

-- Stornieren: Entwurf und berechnete Abrechnung ohne Weiteres; festgeschriebene nur mit Begründung (Sollstellungen werden gegengebucht)
CREATE OR REPLACE FUNCTION immo_settlement_cancel(p_settlement_id integer, p_reason text, p_user_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s settlements_immo%ROWTYPE;
    v_reason text;
    v_prev text := COALESCE(current_setting('oserp.allow_locked_write', true), '');
    ch record;
    v_cancelled integer := 0;
BEGIN
    s := immo_p1g_settlement_lock(p_settlement_id);
    IF p_user_id IS NOT NULL THEN PERFORM set_config('oserp.employee_id', p_user_id::text, true); END IF;
    v_reason := immo_p1g_reason_check(p_reason);
    IF s.status_code IN ('cancelled', 'superseded') THEN
        PERFORM immo_raise('state', 'Die Abrechnung ist schon storniert oder ersetzt', jsonb_build_object('settlement_id', s.id, 'status', s.status_code));
    END IF;
    IF s.is_locked THEN
        FOR ch IN SELECT x.id FROM charges_immo x WHERE x.settlement_id = s.id AND x.origin_code = 'settlement' AND x.reverses_charge_id IS NULL AND x.status_code <> 'cancelled' ORDER BY x.id LOOP
            PERFORM immo_charge_cancel(ch.id, v_reason, p_user_id);
            v_cancelled := v_cancelled + 1;
        END LOOP;
    END IF;
    PERFORM set_config('oserp.allow_locked_write', 'on', true);
    UPDATE settlements_immo SET status_code = 'cancelled', note = concat_ws(E'\n', note, 'Storniert: ' || v_reason) WHERE id = s.id;
    PERFORM set_config('oserp.allow_locked_write', v_prev, true);
    UPDATE deadlines_immo SET status_code = 'cancelled' WHERE entity_type = 'settlement' AND entity_id = s.id AND status_code = 'open'
       AND EXISTS (SELECT 1 FROM deadline_statuses_immo ds WHERE ds.code = 'cancelled');
    PERFORM immo_audit_event('update', 'settlement', s.id, v_reason, jsonb_build_object('table', 'settlements_immo', 'action', 'cancel', 'charges_cancelled', v_cancelled));
    RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'status', 'cancelled', 'charges_cancelled', v_cancelled));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Zustellung, Zugang, Fristkappung (§ 556 Abs. 3 BGB), Einwendungsfrist
-- ---------------------------------------------------------------------------------------------------------------------

-- Zugangstag aus der Zugangsregel (Daten: Kanal, Nachweis, receipt_rule_params): Werktage nach Absendung oder Tag laut Nachweis; NULL = nicht belegbar
CREATE OR REPLACE FUNCTION immo_p1g_receipt_date(p_channel text, p_proof text, p_sent_on date, p_delivered_on date) RETURNS date LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_rule text; pr receipt_rule_params_immo%ROWTYPE; v_day date; v_left integer; v_region text := NULLIF(immo_setting('default_region_code'), '');
BEGIN
    SELECT COALESCE(CASE WHEN pt.code IS NOT NULL AND pt.code <> 'none' THEN pt.receipt_rule_code END, ch.receipt_rule_code) INTO v_rule
      FROM (SELECT 1) x LEFT JOIN delivery_proof_types_immo pt ON pt.code = p_proof LEFT JOIN dispatch_channels_immo ch ON ch.code = p_channel;
    IF v_rule IS NULL THEN RETURN p_delivered_on; END IF;
    SELECT * INTO pr FROM receipt_rule_params_immo WHERE rule_code = v_rule;
    IF NOT FOUND THEN RETURN p_delivered_on; END IF;
    IF pr.anchor_code = 'none' THEN RETURN NULL; END IF;
    IF pr.anchor_code = 'sent_at' THEN
        IF p_sent_on IS NULL THEN RETURN NULL; END IF;
        v_day := p_sent_on; v_left := COALESCE(pr.working_days, 0);
        WHILE v_left > 0 LOOP
            v_day := v_day + 1;
            IF immo_is_workday(v_day, v_region) THEN v_left := v_left - 1; END IF;
        END LOOP;
        RETURN v_day;
    END IF;
    RETURN p_delivered_on;
END
$$;

CREATE OR REPLACE FUNCTION immo_p1g_tenant_relevant(p_tenant_id integer) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM settlement_tenants_immo t JOIN recipient_kinds_immo rk ON rk.code = t.recipient_kind_code WHERE t.id = p_tenant_id AND t.contract_id IS NOT NULL AND NOT rk.is_landlord_side)
$$;

-- Ausnahme "Verspätung nicht zu vertreten" für den Mieter bestätigt (Befund SETTLEMENT-DEADLINE-EXCEEDED, bestätigt)?
CREATE OR REPLACE FUNCTION immo_p1g_excused(p_settlement_id integer, p_tenant_id integer) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM compliance_findings_immo f WHERE f.entity_type = 'settlement' AND f.entity_id = p_settlement_id AND f.rule_code = 'SETTLEMENT-DEADLINE-EXCEEDED'
                    AND f.status_code = 'confirmed' AND (f.details ->> 'settlement_tenant_id')::integer = p_tenant_id)
$$;

-- Zustellung erfassen: {settlement_tenant_id, channel_code, sent_on, delivered_on?, proof_code?}
-- Der Zugang folgt aus der Zugangsregel (oder dem angegebenen Tag); nach Fristablauf wird eine Nachzahlung auf 0 gekappt (Guthaben bleibt), Sollstellung wird gegengebucht.
CREATE OR REPLACE FUNCTION immo_settlement_record_delivery(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_tid integer := immo_pj_int(p, 'settlement_tenant_id');
    t settlement_tenants_immo%ROWTYPE;
    s settlements_immo%ROWTYPE;
    v_channel text := immo_pj_text(p, 'channel_code');
    v_proof text := immo_pj_text(p, 'proof_code');
    v_sent date := immo_pj_date(p, 'sent_on');
    v_deliv date := immo_pj_date(p, 'delivered_on');
    v_receipt date;
    v_obj_months integer;
    v_days integer;
    v_prev text := COALESCE(current_setting('oserp.allow_locked_write', true), '');
    v_capped boolean := false;
    v_status text;
    v_obj_until date;
    v_rel integer; v_sent_n integer; v_deliv_n integer;
    ch record;
    v_dl bigint;
    v_old_dl bigint;
BEGIN
    IF v_tid IS NULL THEN PERFORM immo_raise('param', 'Die Mieterzeile fehlt', jsonb_build_object('field', 'settlement_tenant_id')); END IF;
    SELECT * INTO t FROM settlement_tenants_immo WHERE id = v_tid;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Mieterzeile nicht gefunden', jsonb_build_object('settlement_tenant_id', v_tid)); END IF;
    s := immo_p1g_settlement_lock(t.settlement_id);
    IF NOT s.is_locked OR s.status_code NOT IN ('final', 'sent', 'delivered') THEN
        PERFORM immo_raise('state', 'Zugestellt wird erst nach dem Fertigstellen', jsonb_build_object('settlement_id', s.id, 'status', s.status_code));
    END IF;
    IF NOT immo_p1g_tenant_relevant(v_tid) THEN PERFORM immo_raise('state', 'Für diese Zeile gibt es keine Mieterabrechnung zuzustellen', jsonb_build_object('settlement_tenant_id', v_tid)); END IF;
    IF v_channel IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dispatch_channels_immo c WHERE c.code = v_channel) THEN PERFORM immo_raise('param', 'Unbekannter Versandweg', jsonb_build_object('field', 'channel_code')); END IF;
    IF v_proof IS NOT NULL AND NOT EXISTS (SELECT 1 FROM delivery_proof_types_immo c WHERE c.code = v_proof) THEN PERFORM immo_raise('param', 'Unbekannte Nachweisart', jsonb_build_object('field', 'proof_code')); END IF;
    IF v_sent IS NULL AND v_deliv IS NULL THEN PERFORM immo_raise('param', 'Absendetag oder Zugangstag fehlt', jsonb_build_object('field', 'sent_on')); END IF;
    IF v_sent IS NOT NULL AND v_deliv IS NOT NULL AND v_deliv < v_sent THEN PERFORM immo_raise('param', 'Der Zugang liegt vor der Absendung', jsonb_build_object('field', 'delivered_on')); END IF;
    v_receipt := CASE WHEN v_channel IS NULL AND v_proof IS NULL THEN v_deliv ELSE immo_p1g_receipt_date(v_channel, v_proof, v_sent, v_deliv) END;
    v_obj_months := immo_p1_legal_num('immo.556.objection_months', s.period_to, s.owner_id)::integer;
    v_days := COALESCE(immo_p1_legal_num('immo.settlement.review_days', s.period_to, s.owner_id)::integer, 30);
    v_obj_until := CASE WHEN v_receipt IS NOT NULL THEN (v_receipt + make_interval(months => v_obj_months))::date END;
    PERFORM set_config('oserp.allow_locked_write', 'on', true);
    UPDATE settlement_tenants_immo SET sent_on = COALESCE(v_sent, sent_on), delivered_on = v_receipt, delivery_status_code = CASE WHEN v_receipt IS NOT NULL THEN 'delivered' ELSE 'sent' END,
           objection_until = v_obj_until, due_on = CASE WHEN v_receipt IS NOT NULL THEN v_receipt + v_days ELSE due_on END WHERE id = v_tid;
    -- Fristkappung: Zugang nach Ablauf der Abrechnungsfrist, Nachzahlung entfällt (Wohnraum, § 556 Abs. 3 Satz 3 BGB), außer die Verspätung ist bestätigt nicht zu vertreten
    IF v_receipt IS NOT NULL AND t.balance > 0 AND v_receipt > COALESCE(t.deadline_on, s.deadline_on) AND NOT immo_p1g_excused(s.id, v_tid)
       AND COALESCE(t.claim_capped, false) = false AND immo_p1_usage_class(t.contract_id) = 'residential' THEN
        UPDATE settlement_tenants_immo SET balance_payable = 0, claim_capped = true WHERE id = v_tid;
        v_capped := true;
        FOR ch IN SELECT x.id FROM charges_immo x WHERE x.settlement_id = s.id AND x.contract_id = t.contract_id AND x.origin_code = 'settlement' AND x.reverses_charge_id IS NULL AND x.status_code <> 'cancelled' LOOP
            BEGIN
                PERFORM immo_charge_cancel(ch.id, 'Nachforderung nach Ablauf der Abrechnungsfrist ausgeschlossen (§ 556 Abs. 3 BGB)', NULL);
            EXCEPTION WHEN OTHERS THEN
                IF SQLERRM NOT LIKE 'IMMO\_%' THEN RAISE; END IF;
                -- bereits bezahlte oder gebuchte Sollstellung: nicht rückgängig, der Befund bleibt als Hinweis
                PERFORM immo_p1_finding_add(s.id, 'delivery', 'CLAIM-CAPPED', 'warning', 'Die Sollstellung konnte nach dem Fristablauf nicht storniert werden: ' || SQLERRM, p_contract => t.contract_id, p_tenant => v_tid);
            END;
        END LOOP;
        PERFORM immo_p1_finding_add(s.id, 'delivery', 'CLAIM-CAPPED', 'warning',
            'Die Abrechnung ging nach Ablauf der Abrechnungsfrist (' || to_char(COALESCE(t.deadline_on, s.deadline_on), 'DD.MM.YYYY') || ') zu; die Nachzahlung von ' || immo_p1_fmt(t.balance, 2) || ' EUR kann nicht mehr gefordert werden',
            p_unit => t.unit_id, p_contract => t.contract_id, p_tenant => v_tid, p_amount => t.balance, p_params => jsonb_build_object('deadline_on', COALESCE(t.deadline_on, s.deadline_on), 'delivered_on', v_receipt),
            p_legal_ref => '§ 556 Abs. 3 Satz 3 BGB', p_consequence => 'Nachforderungen sind nach Fristablauf ausgeschlossen, Guthaben bleiben bestehen');
    ELSIF v_receipt IS NOT NULL THEN
        UPDATE charges_immo SET due_date = v_receipt + v_days, note = NULL, extra = COALESCE(extra, '{}'::jsonb) || jsonb_build_object('delivery_pending', false)
         WHERE settlement_id = s.id AND contract_id = t.contract_id AND origin_code = 'settlement' AND reverses_charge_id IS NULL AND status_code <> 'cancelled';
    END IF;
    -- Status der Abrechnung
    SELECT count(*), count(*) FILTER (WHERE x.sent_on IS NOT NULL OR x.delivered_on IS NOT NULL), count(*) FILTER (WHERE x.delivered_on IS NOT NULL)
      INTO v_rel, v_sent_n, v_deliv_n FROM settlement_tenants_immo x JOIN recipient_kinds_immo rk ON rk.code = x.recipient_kind_code
     WHERE x.settlement_id = s.id AND x.contract_id IS NOT NULL AND NOT rk.is_landlord_side;
    v_status := CASE WHEN v_deliv_n = v_rel THEN 'delivered' WHEN v_sent_n > 0 THEN 'sent' ELSE s.status_code END;
    IF s.status_code IN ('final', 'sent', 'delivered') AND v_status <> s.status_code THEN
        UPDATE settlements_immo SET status_code = v_status WHERE id = s.id;
    END IF;
    PERFORM set_config('oserp.allow_locked_write', v_prev, true);
    -- Fristen: Zustellfrist erledigt, wenn alle versendet; Einwendungsfrist des Mieters ab Zugang
    IF v_sent_n = v_rel THEN
        FOR v_old_dl IN SELECT d.id FROM deadlines_immo d WHERE d.entity_type = 'settlement' AND d.entity_id = s.id AND d.deadline_type_code = 'settlement_send' AND d.status_code = 'open' LOOP
            PERFORM immo_deadline_done(v_old_dl, 'Alle Mieterabrechnungen versendet');
        END LOOP;
    END IF;
    IF v_obj_until IS NOT NULL THEN
        SELECT d.id INTO v_old_dl FROM deadlines_immo d WHERE d.entity_type = 'settlement_tenant' AND d.entity_id = v_tid AND d.deadline_type_code = 'settlement_objection' AND d.status_code = 'open' LIMIT 1;
        IF v_old_dl IS NULL THEN
            v_dl := immo_deadline_create(jsonb_build_object('deadline_type_code', 'settlement_objection', 'entity_type', 'settlement_tenant', 'entity_id', v_tid, 'owner_id', s.owner_id, 'due_on', v_obj_until::text,
                'title', 'Einwendungsfrist des Mieters ' || COALESCE(t.recipient_name, t.unit_label, ''), 'is_legal_deadline', true, 'legal_basis', '§ 556 Abs. 3 Satz 5 BGB', 'source_code', 'calculation'));
        ELSE
            UPDATE deadlines_immo SET due_on = v_obj_until, remind_on = v_obj_until - COALESCE(lead_days, 0) WHERE id = v_old_dl;
            v_dl := v_old_dl;
        END IF;
    END IF;
    IF v_capped THEN PERFORM immo_compliance_run('settlement', s.id, 'manual'); END IF;
    IF v_status = 'delivered' AND s.status_code <> 'delivered' THEN PERFORM immo_process_signal('settlement.delivered', 'settlement', s.id, jsonb_build_object('settlement_id', s.id, 'delivered_on', v_receipt), NULL, NULL);
    ELSIF v_status = 'sent' AND s.status_code <> 'sent' THEN PERFORM immo_process_signal('settlement.sent', 'settlement', s.id, jsonb_build_object('settlement_id', s.id, 'sent_on', v_sent), NULL, NULL); END IF;
    RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'settlement_tenant_id', v_tid, 'sent_on', COALESCE(v_sent, t.sent_on), 'delivered_on', v_receipt, 'objection_until', v_obj_until,
        'deadline_on', COALESCE(t.deadline_on, s.deadline_on), 'claim_capped', v_capped, 'status', (SELECT status_code FROM settlements_immo WHERE id = s.id), 'objection_deadline_id', v_dl,
        'receipt_basis', CASE WHEN v_receipt IS NULL THEN 'Zugang nicht belegt' WHEN v_channel IS NULL AND v_proof IS NULL THEN 'Zugangstag angegeben' ELSE 'Zugangsregel von Versandweg und Nachweis' END));
END
$$;

-- Verspätung "nicht zu vertreten" bestätigen: Begründung Pflicht; die Kappung der Nachzahlung wird aufgehoben, die Sollstellung entsteht neu
CREATE OR REPLACE FUNCTION immo_settlement_deadline_excuse(p_settlement_tenant_id integer, p_reason text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    t settlement_tenants_immo%ROWTYPE;
    s settlements_immo%ROWTYPE;
    f compliance_findings_immo%ROWTYPE;
    v_prev text := COALESCE(current_setting('oserp.allow_locked_write', true), '');
    v_reason text;
    v_ch jsonb;
BEGIN
    SELECT * INTO t FROM settlement_tenants_immo WHERE id = p_settlement_tenant_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Mieterzeile nicht gefunden', jsonb_build_object('settlement_tenant_id', p_settlement_tenant_id)); END IF;
    s := immo_p1g_settlement_lock(t.settlement_id);
    IF COALESCE(s.is_imported, false) THEN
        PERFORM immo_raise('not_applicable', immo_p9e_excuse_info(s.id, t.id) -> 'excuse_reason' ->> 'text', jsonb_build_object('settlement_tenant_id', t.id, 'settlement_id', s.id, 'code', 'imported'));
    END IF;
    v_reason := immo_p1g_reason_check(p_reason);
    IF NOT COALESCE(t.claim_capped, false) THEN PERFORM immo_raise('state', 'Für diese Zeile wurde keine Nachforderung gekappt', jsonb_build_object('settlement_tenant_id', t.id)); END IF;
    PERFORM immo_compliance_run('settlement', s.id, 'manual');
    SELECT * INTO f FROM compliance_findings_immo x WHERE x.entity_type = 'settlement' AND x.entity_id = s.id AND x.rule_code = 'SETTLEMENT-DEADLINE-EXCEEDED'
       AND (x.details ->> 'settlement_tenant_id')::integer = t.id AND x.status_code = 'open' ORDER BY x.id DESC LIMIT 1;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Zur Zeile liegt kein offener Befund zur Abrechnungsfrist vor', jsonb_build_object('settlement_tenant_id', t.id)); END IF;
    PERFORM immo_compliance_confirm(f.id, v_reason);
    PERFORM set_config('oserp.allow_locked_write', 'on', true);
    UPDATE settlement_tenants_immo SET balance_payable = balance, claim_capped = false WHERE id = t.id;
    PERFORM set_config('oserp.allow_locked_write', v_prev, true);
    v_ch := immo_charges_from_settlement(s.id, NULL);
    RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'settlement_tenant_id', t.id, 'balance_payable', t.balance, 'finding_id', f.id, 'charges', v_ch));
END
$$;

-- Einwendung des Mieters erfassen {settlement_tenant_id, received_on, channel_code?, summary, document_id?, due_answer_on?, items?: [{cost_type_code, claim_text}]}
CREATE OR REPLACE FUNCTION immo_settlement_objection_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_tid integer := immo_pj_int(p, 'settlement_tenant_id');
    t settlement_tenants_immo%ROWTYPE;
    s settlements_immo%ROWTYPE;
    v_recv date := COALESCE(immo_pj_date(p, 'received_on'), CURRENT_DATE);
    v_id bigint;
    v_prev text := COALESCE(current_setting('oserp.allow_locked_write', true), '');
    i jsonb;
    v_in_time boolean;
BEGIN
    IF v_tid IS NULL THEN PERFORM immo_raise('param', 'Die Mieterzeile fehlt', jsonb_build_object('field', 'settlement_tenant_id')); END IF;
    SELECT * INTO t FROM settlement_tenants_immo WHERE id = v_tid;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Mieterzeile nicht gefunden', jsonb_build_object('settlement_tenant_id', v_tid)); END IF;
    s := immo_p1g_settlement_lock(t.settlement_id);
    IF NOT s.is_locked THEN PERFORM immo_raise('state', 'Einwendungen gibt es erst gegen eine fertiggestellte Abrechnung', jsonb_build_object('settlement_id', s.id)); END IF;
    IF immo_pj_text(p, 'channel_code') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dispatch_channels_immo c WHERE c.code = immo_pj_text(p, 'channel_code')) THEN
        PERFORM immo_raise('param', 'Unbekannter Weg', jsonb_build_object('field', 'channel_code'));
    END IF;
    IF p -> 'items' IS NOT NULL AND jsonb_typeof(p -> 'items') <> 'array' THEN PERFORM immo_raise('param', 'Die Einwendungspunkte müssen eine Liste sein', jsonb_build_object('field', 'items')); END IF;
    v_in_time := CASE WHEN t.objection_until IS NULL THEN NULL ELSE v_recv <= t.objection_until END;
    INSERT INTO settlement_objections_immo (settlement_tenant_id, received_on, channel_code, status_code, summary, document_id, due_answer_on, note, extra)
    VALUES (v_tid, v_recv, immo_pj_text(p, 'channel_code'), 'received', immo_pj_text(p, 'summary'), immo_pj_int(p, 'document_id'), immo_pj_date(p, 'due_answer_on'), immo_pj_text(p, 'note'),
            jsonb_build_object('in_time', v_in_time, 'objection_until', t.objection_until))
    RETURNING id INTO v_id;
    FOR i IN SELECT value FROM jsonb_array_elements(COALESCE(p -> 'items', '[]'::jsonb)) LOOP
        IF jsonb_typeof(i) <> 'object' THEN PERFORM immo_raise('param', 'Ein Einwendungspunkt ist ungültig', jsonb_build_object('field', 'items')); END IF;
        INSERT INTO settlement_objection_items_immo (objection_id, cost_type_code, claim_text) VALUES (v_id, immo_pj_text(i, 'cost_type_code'), immo_pj_text(i, 'claim_text'));
    END LOOP;
    PERFORM set_config('oserp.allow_locked_write', 'on', true);
    UPDATE settlement_tenants_immo SET delivery_status_code = 'objected' WHERE id = v_tid;
    PERFORM set_config('oserp.allow_locked_write', v_prev, true);
    RETURN immo_ok(jsonb_build_object('objection_id', v_id, 'settlement_id', s.id, 'in_time', v_in_time, 'objection_until', t.objection_until));
END
$$;

-- Status einer Einwendung führen {objection_id, status_code, note?, correction_settlement_id?, items?: [{item_id, review_result_code, review_note}]}
CREATE OR REPLACE FUNCTION immo_settlement_objection_status(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id bigint := immo_pj_bigint(p, 'objection_id');
    o settlement_objections_immo%ROWTYPE;
    v_status text := immo_pj_text(p, 'status_code');
    v_prev text := COALESCE(current_setting('oserp.allow_locked_write', true), '');
    i jsonb;
    v_open integer;
BEGIN
    IF v_id IS NULL THEN PERFORM immo_raise('param', 'Die Einwendung fehlt', jsonb_build_object('field', 'objection_id')); END IF;
    SELECT * INTO o FROM settlement_objections_immo WHERE id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Einwendung nicht gefunden', jsonb_build_object('objection_id', v_id)); END IF;
    IF v_status IS NULL OR NOT EXISTS (SELECT 1 FROM objection_statuses_immo st WHERE st.code = v_status) THEN PERFORM immo_raise('param', 'Unbekannter Status', jsonb_build_object('field', 'status_code')); END IF;
    IF p -> 'items' IS NOT NULL AND jsonb_typeof(p -> 'items') <> 'array' THEN PERFORM immo_raise('param', 'Die Prüfergebnisse müssen eine Liste sein', jsonb_build_object('field', 'items')); END IF;
    FOR i IN SELECT value FROM jsonb_array_elements(COALESCE(p -> 'items', '[]'::jsonb)) LOOP
        IF jsonb_typeof(i) <> 'object' THEN PERFORM immo_raise('param', 'Ein Prüfergebnis ist ungültig', jsonb_build_object('field', 'items')); END IF;
        UPDATE settlement_objection_items_immo SET review_result_code = immo_pj_text(i, 'review_result_code'), review_note = immo_pj_text(i, 'review_note')
         WHERE id = immo_pj_bigint(i, 'item_id') AND objection_id = v_id;
    END LOOP;
    UPDATE settlement_objections_immo SET status_code = v_status, note = COALESCE(immo_pj_text(p, 'note'), note), correction_settlement_id = COALESCE(immo_pj_int(p, 'correction_settlement_id'), correction_settlement_id),
           closed_on = CASE WHEN v_status IN ('closed', 'rejected', 'corrected') THEN CURRENT_DATE ELSE closed_on END WHERE id = v_id;
    SELECT count(*) INTO v_open FROM settlement_objections_immo x WHERE x.settlement_tenant_id = o.settlement_tenant_id AND x.status_code IN ('received', 'in_review');
    IF v_open = 0 THEN
        PERFORM set_config('oserp.allow_locked_write', 'on', true);
        UPDATE settlement_tenants_immo SET delivery_status_code = CASE WHEN delivered_on IS NOT NULL THEN 'delivered' ELSE 'sent' END WHERE id = o.settlement_tenant_id AND delivery_status_code = 'objected';
        PERFORM set_config('oserp.allow_locked_write', v_prev, true);
    END IF;
    RETURN immo_ok(jsonb_build_object('objection_id', v_id, 'status_code', v_status, 'open_objections', v_open));
END
$$;

-- Abschließen: alle Mieterabrechnungen zugegangen, keine offene Einwendung
CREATE OR REPLACE FUNCTION immo_settlement_close(p_settlement_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    s settlements_immo%ROWTYPE;
    v_prev text := COALESCE(current_setting('oserp.allow_locked_write', true), '');
    v_open integer; v_undelivered integer;
BEGIN
    s := immo_p1g_settlement_lock(p_settlement_id);
    IF NOT s.is_locked OR s.status_code NOT IN ('sent', 'delivered') THEN
        PERFORM immo_raise('state', 'Abgeschlossen werden kann eine zugestellte Abrechnung', jsonb_build_object('settlement_id', s.id, 'status', s.status_code));
    END IF;
    SELECT count(*) INTO v_undelivered FROM settlement_tenants_immo x JOIN recipient_kinds_immo rk ON rk.code = x.recipient_kind_code
     WHERE x.settlement_id = s.id AND x.contract_id IS NOT NULL AND NOT rk.is_landlord_side AND x.delivered_on IS NULL;
    SELECT count(*) INTO v_open FROM settlement_objections_immo o JOIN settlement_tenants_immo x ON x.id = o.settlement_tenant_id WHERE x.settlement_id = s.id AND o.status_code IN ('received', 'in_review');
    IF v_undelivered > 0 OR v_open > 0 THEN
        PERFORM immo_raise('state', 'Es gibt noch nicht zugegangene Abrechnungen oder offene Einwendungen', jsonb_build_object('settlement_id', s.id, 'not_delivered', v_undelivered, 'open_objections', v_open));
    END IF;
    PERFORM set_config('oserp.allow_locked_write', 'on', true);
    UPDATE settlements_immo SET status_code = 'closed' WHERE id = s.id;
    PERFORM set_config('oserp.allow_locked_write', v_prev, true);
    PERFORM immo_process_signal('settlement.closed', 'settlement', s.id, jsonb_build_object('settlement_id', s.id), NULL, NULL);
    RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'status', 'closed'));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Bankverbindung des Eigentümers (Zweck Miete), Absender, Empfänger
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p1g_owner_bank(p_owner integer, p_on date) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_party integer; r jsonb;
BEGIN
    SELECT o.party_id INTO v_party FROM owners_immo o WHERE o.id = p_owner;
    SELECT jsonb_build_object('iban', b.iban, 'bic', b.bic, 'bank_name', b.bank_name, 'account_holder', b.account_holder, 'purpose_code', b.purpose_code) INTO r
      FROM ledger_bank_accounts_immo l JOIN party_bank_accounts_immo b ON b.id = l.party_bank_account_id
     WHERE l.owner_id = p_owner AND l.purpose_code IN ('rent_collection', 'operating_costs') AND l.valid_from <= p_on AND (l.valid_to IS NULL OR l.valid_to >= p_on) AND b.anonymized_on IS NULL
     ORDER BY (l.purpose_code = 'rent_collection') DESC, l.is_default DESC NULLS LAST, l.id LIMIT 1;
    IF r IS NULL THEN
        SELECT jsonb_build_object('iban', b.iban, 'bic', b.bic, 'bank_name', b.bank_name, 'account_holder', b.account_holder, 'purpose_code', b.purpose_code) INTO r
          FROM party_bank_accounts_immo b WHERE b.party_id = v_party AND b.purpose_code IN ('rent_collection', 'operating_costs') AND b.anonymized_on IS NULL AND b.valid_from <= p_on AND (b.valid_to IS NULL OR b.valid_to >= p_on)
         ORDER BY (b.purpose_code = 'rent_collection') DESC, b.id LIMIT 1;
    END IF;
    RETURN r;
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Formprüfung der Mieterabrechnung (formelle Mindestangaben nach der Rechtsprechung des BGH)
-- ---------------------------------------------------------------------------------------------------------------------
-- Prüfliste je Mieterzeile: Zusammenstellung der Gesamtkosten, Angabe und Erläuterung der Schlüssel, Berechnung des Anteils, Abzug der Vorauszahlungen
CREATE OR REPLACE FUNCTION immo_settlement_form_check(p_settlement_tenant_id integer) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    t settlement_tenants_immo%ROWTYPE;
    s settlements_immo%ROWTYPE;
    v_items jsonb := '[]'::jsonb;
    r record;
    v_nlines integer;
BEGIN
    SELECT * INTO t FROM settlement_tenants_immo WHERE id = p_settlement_tenant_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Mieterzeile nicht gefunden', jsonb_build_object('settlement_tenant_id', p_settlement_tenant_id)); END IF;
    s := immo_p1g_settlement(t.settlement_id);
    SELECT count(*) INTO v_nlines FROM settlement_lines_immo l WHERE l.settlement_tenant_id = t.id AND l.line_kind_code NOT IN ('pre_deduction', 'owner_share', 'vacancy_share', 'co2_landlord');
    v_items := v_items || jsonb_build_object('code', 'FORM-RECIPIENT', 'ok', NOT immo_blank(t.recipient_name), 'severity', 'blocking', 'message', 'Der Empfänger der Abrechnung ist benannt', 'missing_text', 'Der Empfänger der Abrechnung ist nicht benannt');
    v_items := v_items || jsonb_build_object('code', 'FORM-PERIOD', 'ok', (t.use_from IS NOT NULL AND t.use_to IS NOT NULL AND t.use_days IS NOT NULL), 'severity', 'blocking', 'message', 'Abrechnungszeitraum und Nutzungszeit sind angegeben', 'missing_text', 'Abrechnungszeitraum oder Nutzungszeit fehlen');
    v_items := v_items || jsonb_build_object('code', 'FORM-LINES', 'ok', v_nlines > 0 OR COALESCE(t.total_costs, 0) = 0, 'severity', 'blocking', 'message', 'Es gibt Abrechnungszeilen je Kostenart', 'missing_text', 'Es gibt keine Abrechnungszeilen je Kostenart');
    FOR r IN SELECT c.cost_type_code, COALESCE(ct.name, c.cost_type_code) AS name, c.gross_total, c.key_text, c.key_total FROM settlement_cost_totals_immo c LEFT JOIN cost_types_immo ct ON ct.code = c.cost_type_code
              WHERE c.settlement_id = s.id AND EXISTS (SELECT 1 FROM settlement_lines_immo l WHERE l.settlement_tenant_id = t.id AND l.cost_type_code = c.cost_type_code) ORDER BY c.sort, c.cost_type_code LOOP
        v_items := v_items || jsonb_build_object('code', 'FORM-TOTAL-COSTS', 'ok', r.gross_total IS NOT NULL, 'severity', 'blocking', 'cost_type_code', r.cost_type_code,
                       'message', 'Gesamtkosten der Kostenart ' || r.name || ' sind zusammengestellt', 'missing_text', 'Gesamtkosten der Kostenart ' || r.name || ' sind nicht zusammengestellt');
        v_items := v_items || jsonb_build_object('code', 'FORM-KEY-EXPLAINED', 'ok', NOT immo_blank(r.key_text), 'severity', 'blocking', 'cost_type_code', r.cost_type_code,
                       'message', 'Verteilerschlüssel der Kostenart ' || r.name || ' ist angegeben und erläutert', 'missing_text', 'Verteilerschlüssel der Kostenart ' || r.name || ' ist nicht angegeben oder nicht erläutert');
        v_items := v_items || jsonb_build_object('code', 'FORM-SHARE-CALC', 'ok', NOT EXISTS (
                           SELECT 1 FROM settlement_lines_immo l WHERE l.settlement_tenant_id = t.id AND l.cost_type_code = r.cost_type_code AND l.line_kind_code IN ('cost_share', 'direct_cost')
                              AND (immo_blank(l.explanation) OR immo_blank(l.key_label))),
                       'severity', 'blocking', 'cost_type_code', r.cost_type_code, 'message', 'Der Anteil der Kostenart ' || r.name || ' ist nachvollziehbar berechnet (Schlüssel, Erläuterung)', 'missing_text', 'Der Anteil der Kostenart ' || r.name || ' ist nicht nachvollziehbar berechnet (Schlüssel oder Erläuterung fehlt)');
    END LOOP;
    v_items := v_items || jsonb_build_object('code', 'FORM-PREPAYMENTS', 'ok', t.prepay_used IS NOT NULL AND t.total_costs IS NOT NULL AND t.balance IS NOT NULL, 'severity', 'blocking',
                   'message', 'Die Vorauszahlungen sind abgezogen und der Saldo ist ausgewiesen', 'missing_text', 'Vorauszahlungen oder Saldo sind nicht ausgewiesen');
    v_items := v_items || jsonb_build_object('code', 'FORM-RECIPIENT-ADDRESS', 'ok', COALESCE((immo_party_address_info(t.party_id, s.period_to) ->> 'complete')::boolean, false), 'severity', 'warning',
                   'message', 'Die Anschrift des Empfängers ist vollständig', 'missing_text', 'Die Anschrift des Empfängers ist unvollständig');
    RETURN jsonb_build_object('settlement_tenant_id', t.id, 'items', v_items,
        'complete', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_items) i WHERE NOT (i ->> 'ok')::boolean AND i ->> 'severity' = 'blocking'),
        'missing', COALESCE((SELECT jsonb_agg(i) FROM jsonb_array_elements(v_items) i WHERE NOT (i ->> 'ok')::boolean), '[]'::jsonb));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Mieterblatt: alle Daten für Ausdruck und Schreiben
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p1g_sheet_one(p_tenant_id integer) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    t settlement_tenants_immo%ROWTYPE;
    s settlements_immo%ROWTYPE;
    o owners_immo%ROWTYPE;
    v_costs jsonb; v_heating jsonb; v_tax35a jsonb; v_prepay jsonb; v_co2 jsonb; v_cut jsonb; v_notices jsonb; v_form jsonb;
    v_ten_sum numeric;
    v_obj_months integer; v_review_days integer; v_deadline_light text;
    v_settle_co2 jsonb := '[]'::jsonb;
BEGIN
    SELECT * INTO t FROM settlement_tenants_immo WHERE id = p_tenant_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Mieterzeile nicht gefunden', jsonb_build_object('settlement_tenant_id', p_tenant_id)); END IF;
    s := immo_p1g_settlement(t.settlement_id);
    SELECT * INTO o FROM owners_immo WHERE id = s.owner_id;
    -- Kostenarten (ohne Heizung/Warmwasser/CO2-Teile): Gesamtkosten, Schlüssel, Gesamtmenge, Anteil, Betrag
    SELECT COALESCE(jsonb_agg(x ORDER BY (x ->> 'sort')::integer, x ->> 'cost_type_code'), '[]'::jsonb) INTO v_costs FROM (
        SELECT (jsonb_build_object('cost_type_code', l.cost_type_code, 'cost_type_label', COALESCE(max(l.cost_type_label), max(ct.name), l.cost_type_code), 'sort', COALESCE(min(c.sort), 0),
               'total_cost', max(c.gross_total), 'non_allocable', max(c.non_allocable_total), 'allocable', max(c.allocable_total), 'landlord_part', max(c.landlord_total), 'tenant_total', max(c.tenant_total),
               'key_text', max(c.key_text), 'key_total', max(c.key_total), 'key_unit_code', max(c.key_unit_code), 'is_estimated', bool_or(COALESCE(l.is_estimated, false) OR COALESCE(c.is_estimated, false)),
               'tenant_key_value', sum(l.key_value) FILTER (WHERE l.line_kind_code IN ('cost_share', 'direct_cost')),
               'time_share', (array_agg(l.time_numerator || '/' || l.time_denominator ORDER BY l.sort, l.id) FILTER (WHERE l.time_numerator IS NOT NULL))[1],
               'amount', sum(l.amount), 'lines', jsonb_agg(jsonb_build_object('line_kind_code', l.line_kind_code, 'part_role_code', l.part_role_code, 'key_label', l.key_label, 'key_value', l.key_value,
                    'key_total', l.key_total, 'time_numerator', l.time_numerator, 'time_denominator', l.time_denominator, 'time_share', l.time_share, 'basis_amount', l.basis_amount, 'amount', l.amount,
                    'explanation', l.explanation, 'is_estimated', l.is_estimated) ORDER BY l.sort, l.id))) || immo_p9d_key_info(t.settlement_id, l.cost_type_code) AS x
          FROM settlement_lines_immo l LEFT JOIN settlement_cost_totals_immo c ON c.settlement_id = l.settlement_id AND c.cost_type_code = l.cost_type_code LEFT JOIN cost_types_immo ct ON ct.code = l.cost_type_code
         WHERE l.settlement_tenant_id = t.id AND COALESCE(l.part_role_code, 'general') NOT IN ('heating_base', 'heating_consumption', 'hot_water_base', 'hot_water_consumption', 'co2')
           AND l.line_kind_code NOT IN ('heating_cut', 'co2_landlord', 'adjustment')
         GROUP BY l.cost_type_code) q;
    -- Heizkosten und Warmwasser: Trennung Grund- und Verbrauchskosten mit Einheitenpreisen
    SELECT COALESCE(jsonb_agg(jsonb_build_object('cost_type_code', l.cost_type_code, 'cost_type_label', COALESCE(l.cost_type_label, l.cost_type_code), 'part_role_code', l.part_role_code, 'key_label', l.key_label,
               'key_value', l.key_value, 'key_total', l.key_total, 'key_unit_code', l.key_unit_code, 'basis_amount', l.basis_amount,
               'unit_price', CASE WHEN COALESCE(l.key_total, 0) <> 0 AND l.basis_amount IS NOT NULL THEN round(l.basis_amount / l.key_total, 6) END,
               'amount', l.amount, 'explanation', l.explanation, 'is_estimated', l.is_estimated) ORDER BY l.cost_type_code, l.sort, l.id), '[]'::jsonb) INTO v_heating
      FROM settlement_lines_immo l WHERE l.settlement_tenant_id = t.id AND l.part_role_code IN ('heating_base', 'heating_consumption', 'hot_water_base', 'hot_water_consumption');
    v_cut := jsonb_build_object('cut_pct', t.cut_pct, 'cut_amount', t.cut_amount, 'lines', COALESCE((SELECT jsonb_agg(jsonb_build_object('cost_type_code', l.cost_type_code, 'amount', l.amount, 'explanation', l.explanation))
                                                                                                         FROM settlement_lines_immo l WHERE l.settlement_tenant_id = t.id AND l.line_kind_code = 'heating_cut'), '[]'::jsonb),
                                'legal_ref', CASE WHEN t.cut_pct IS NOT NULL THEN '§ 12 HeizkostenV' END);
    -- CO2: Pflichtangaben aus dem Rechenweg (Tabelle des CO2-Schritts, falls vorhanden)
    IF to_regclass('settlement_co2_immo') IS NOT NULL THEN
        EXECUTE 'SELECT COALESCE(jsonb_agg(jsonb_build_object(''group_no'', c.group_no, ''model_code'', c.model_code, ''co2_kg'', c.co2_kg, ''co2_cost'', c.co2_cost, ''area_m2'', c.area_m2, ''kg_per_m2_year'', c.kg_per_m2_year,
                    ''tenant_pct'', c.tenant_pct, ''landlord_pct'', c.landlord_pct, ''tenant_amount'', c.tenant_amount, ''landlord_amount'', c.landlord_amount, ''is_split'', c.is_split, ''disclosure'', c.disclosure) ORDER BY c.group_no), ''[]''::jsonb)
                   FROM settlement_co2_immo c WHERE c.settlement_id = $1' INTO v_settle_co2 USING s.id;
    END IF;
    v_co2 := jsonb_build_object('tenant_amount', t.co2_tenant_amount, 'landlord_amount', t.co2_landlord_amount, 'groups', v_settle_co2, 'legal_ref', '§ 7 Abs. 3 CO2KostAufG',
                'applicable', (COALESCE(t.co2_tenant_amount, 0) <> 0 OR COALESCE(t.co2_landlord_amount, 0) <> 0 OR jsonb_array_length(v_settle_co2) > 0));
    -- § 35a EStG: Lohnanteil je Kostenart anteilig (Beleg-Lohnanteil mal Anteil des Mieters an den umlagefähigen Kosten)
    SELECT COALESCE(jsonb_agg(jsonb_build_object('cost_type_code', q.cost_type_code, 'cost_type_label', q.label, 'tax35a_type_code', q.tp, 'tax35a_type_name', (SELECT n.name FROM tax35a_types_immo n WHERE n.code = q.tp),
               'labor_amount', round(q.lab * q.amt / NULLIF(q.alloc, 0), 2), 'tenant_amount', q.amt) ORDER BY q.cost_type_code), '[]'::jsonb) INTO v_tax35a FROM (
        SELECT c.cost_type_code, COALESCE(ct.name, c.cost_type_code) AS label, ct.tax35a_type_code AS tp, c.allocable_total AS alloc,
               (SELECT COALESCE(sum((e ->> 'labor_amount')::numeric), 0) FROM jsonb_array_elements(COALESCE(c.source_items, '[]'::jsonb)) e) AS lab,
               (SELECT sum(l.amount) FROM settlement_lines_immo l WHERE l.settlement_tenant_id = t.id AND l.cost_type_code = c.cost_type_code AND l.line_kind_code NOT IN ('pre_deduction', 'owner_share', 'vacancy_share', 'co2_landlord', 'adjustment')) AS amt
          FROM settlement_cost_totals_immo c LEFT JOIN cost_types_immo ct ON ct.code = c.cost_type_code WHERE c.settlement_id = s.id) q
     WHERE q.lab > 0 AND q.amt IS NOT NULL;
    v_tax35a := jsonb_build_object('items', v_tax35a, 'total_labor_amount', t.tax35a_labor_amount,
        'max_household_eur', immo_legal_num('tax.tax35a_household_max_eur', 'DE', s.period_to, '', s.owner_id), 'max_craftsman_eur', immo_legal_num('tax.tax35a_craftsman_max_eur', 'DE', s.period_to, '', s.owner_id),
        'household_rate_pct', immo_legal_num('tax.tax35a_household_rate_pct', 'DE', s.period_to, '', s.owner_id), 'legal_ref', '§ 35a EStG', 'note', 'Höchstbeträge und Satz nur als Hinweis; maßgeblich ist die Steuerveranlagung des Mieters');
    SELECT COALESCE(jsonb_agg(jsonb_build_object('period_from', p.period_from, 'period_to', p.period_to, 'settlement_kind_code', p.settlement_kind_code, 'amount_target', p.amount_target, 'amount_actual', p.amount_actual,
               'amount_used', p.amount_used) ORDER BY p.period_from, p.id), '[]'::jsonb) INTO v_prepay FROM settlement_prepayments_immo p WHERE p.settlement_tenant_id = t.id;
    v_obj_months := immo_p1_legal_num('immo.556.objection_months', s.period_to, s.owner_id)::integer;
    v_review_days := COALESCE(immo_p1_legal_num('immo.settlement.review_days', s.period_to, s.owner_id)::integer, 30);
    v_notices := jsonb_build_array(
        jsonb_build_object('code', 'EVIDENCE_INSPECTION', 'legal_ref', '§ 259 BGB', 'text', 'Die Belege zu dieser Abrechnung können beim Vermieter eingesehen werden.'),
        jsonb_build_object('code', 'OBJECTION_PERIOD', 'legal_ref', '§ 556 Abs. 3 Satz 5 BGB', 'months', v_obj_months, 'until', t.objection_until,
                           'text', 'Einwendungen gegen die Abrechnung sind dem Vermieter spätestens ' || v_obj_months || ' Monate nach Zugang mitzuteilen.'),
        jsonb_build_object('code', 'PAYMENT_DUE', 'legal_ref', '§ 556b BGB', 'days', v_review_days, 'due_on', t.due_on, 'text', 'Ein Nachzahlungsbetrag ist fällig nach Ablauf der Prüffrist.'));
    IF COALESCE(t.claim_capped, false) THEN
        v_notices := v_notices || jsonb_build_object('code', 'CLAIM_CAPPED', 'legal_ref', '§ 556 Abs. 3 Satz 3 BGB', 'amount', t.balance, 'text', 'Eine Nachforderung ist wegen Fristablaufs ausgeschlossen.');
    END IF;
    v_form := immo_settlement_form_check(t.id);
    v_deadline_light := immo_p1g_deadline_light(COALESCE(t.deadline_on, s.deadline_on), t.delivered_on, CURRENT_DATE, 14);
    RETURN jsonb_build_object(
        'settlement_id', s.id, 'settlement_tenant_id', t.id, 'version_no', s.version_no, 'status_code', s.status_code, 'is_locked', s.is_locked, 'snapshot_hash', s.snapshot_hash,
        'sender', jsonb_build_object('owner_id', s.owner_id, 'name', immo_party_name(o.party_id, s.period_to), 'address', immo_party_address_info(o.party_id, s.period_to)),
        'recipient', jsonb_build_object('party_id', t.party_id, 'name', immo_p9e_tenant_name(t.id), 'address', immo_party_address_info(t.party_id, s.period_to),
                                        'recipient_kind_code', t.recipient_kind_code, 'unit_label', t.unit_label, 'contract_no', t.contract_no, 'unit_id', t.unit_id, 'contract_id', t.contract_id),
        'period', jsonb_build_object('from', s.period_from, 'to', s.period_to, 'use_from', t.use_from, 'use_to', t.use_to, 'use_days', t.use_days, 'period_days', t.period_days,
                                     'time_basis_code', s.time_basis_code, 'cost_principle_code', s.cost_principle_code),
        'cost_types', v_costs, 'heating', v_heating, 'heating_cut', v_cut, 'co2', v_co2, 'tax35a', v_tax35a, 'prepayments', v_prepay,
        'result', jsonb_build_object('total_costs', t.total_costs, 'prepay_used', t.prepay_used, 'prepay_target', t.prepay_target, 'prepay_actual', t.prepay_actual, 'prepay_manual_corr', t.prepay_manual_corr,
                                     'prepay_manual_reason', t.prepay_manual_reason, 'balance', t.balance, 'balance_payable', t.balance_payable, 'claim_capped', t.claim_capped,
                                     'is_credit', COALESCE(t.balance, 0) < 0, 'due_on', t.due_on, 'currency', s.currency),
        'bank', immo_p1g_owner_bank(s.owner_id, s.period_to),
        'deadlines', jsonb_build_object('deadline_on', COALESCE(t.deadline_on, s.deadline_on), 'light', v_deadline_light, 'sent_on', t.sent_on, 'delivered_on', t.delivered_on, 'objection_until', t.objection_until),
        'new_prepayment', jsonb_build_object('amount', t.new_prepay_amount, 'from', t.new_prepay_from, 'basis', t.new_prepay_basis, 'legal_ref', '§ 560 Abs. 4 BGB'),
        'notices', v_notices, 'deviations', immo_compliance_document_notes('settlement', s.id), 'form_check', v_form);
END
$$;

-- Mieterblatt(er): mit settlement_tenant_id eines, sonst alle Mieterzeilen der Abrechnung
CREATE OR REPLACE FUNCTION immo_settlement_sheet(p_settlement_id integer, p_tenant integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE s settlements_immo%ROWTYPE; v_sheets jsonb;
BEGIN
    s := immo_p1g_settlement(p_settlement_id);
    IF p_tenant IS NOT NULL AND NOT EXISTS (SELECT 1 FROM settlement_tenants_immo x WHERE x.id = p_tenant AND x.settlement_id = s.id) THEN
        PERFORM immo_raise('not_found', 'Mieterzeile gehört nicht zu dieser Abrechnung', jsonb_build_object('settlement_tenant_id', p_tenant));
    END IF;
    SELECT COALESCE(jsonb_agg(immo_p1g_sheet_one(x.id) ORDER BY x.use_from, x.id), '[]'::jsonb) INTO v_sheets
      FROM settlement_tenants_immo x JOIN recipient_kinds_immo rk ON rk.code = x.recipient_kind_code
     WHERE x.settlement_id = s.id AND (x.id = p_tenant OR (p_tenant IS NULL AND NOT rk.is_landlord_side AND x.contract_id IS NOT NULL));
    RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'sheets', v_sheets, 'sheet', CASE WHEN p_tenant IS NOT NULL THEN v_sheets -> 0 END));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Belegeinsicht (§ 259 BGB): Belege je Kostenposition für den Mieter
-- ---------------------------------------------------------------------------------------------------------------------
-- {settlement_id, settlement_tenant_id?}: Kostenarten, an denen der Mieter beteiligt ist, mit den Posten der Berechnung und ihren Dokumenten;
-- Schwärzungs-Kennzeichen, wenn das Dokument personenbezogene Daten enthält oder nicht allgemein sichtbar ist
CREATE OR REPLACE FUNCTION immo_settlement_evidence_for_tenant(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    s settlements_immo%ROWTYPE;
    v_tid integer := immo_pj_int(p, 'settlement_tenant_id');
    v_items jsonb;
BEGIN
    s := immo_p1g_settlement(immo_pj_int(p, 'settlement_id'));
    IF v_tid IS NOT NULL AND NOT EXISTS (SELECT 1 FROM settlement_tenants_immo x WHERE x.id = v_tid AND x.settlement_id = s.id) THEN
        PERFORM immo_raise('not_found', 'Mieterzeile gehört nicht zu dieser Abrechnung', jsonb_build_object('settlement_tenant_id', v_tid));
    END IF;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('cost_type_code', q.cost_type_code, 'cost_type_label', q.label, 'total_cost', q.gross_total, 'items', q.items) ORDER BY q.sort, q.cost_type_code), '[]'::jsonb) INTO v_items FROM (
        SELECT c.cost_type_code, COALESCE(ct.name, c.cost_type_code) AS label, c.gross_total, c.sort, (
            SELECT COALESCE(jsonb_agg(jsonb_build_object('cost_item_id', ci.id, 'title', ci.title, 'invoice_no', ci.invoice_no, 'invoice_date', ci.invoice_date, 'period_from', ci.period_from, 'period_to', ci.period_to,
                       'amount_gross', ci.amount_gross, 'amount_counted', (e ->> 'amount')::numeric, 'non_allocable', (e ->> 'non_allocable')::numeric, 'vendor', (SELECT v.name FROM vendor v WHERE v.id = ci.vendor_id),
                       'has_document', EXISTS (SELECT 1 FROM documents_immo d WHERE d.deleted_at IS NULL AND (d.id = ci.document_id OR EXISTS (SELECT 1 FROM document_links_immo l WHERE l.document_id = d.id AND l.valid_to IS NULL AND l.entity_type = 'cost_item' AND l.entity_id = ci.id))) OR ci.ap_id IS NOT NULL,
                       'ap_id', ci.ap_id,
                       'documents', COALESCE((SELECT jsonb_agg(jsonb_build_object('document_id', d.id, 'title', d.title, 'doc_date', d.doc_date, 'document_type_code', d.document_type_code,
                                   'redact', (COALESCE(d.contains_personal_data, false) OR COALESCE(d.visibility_code, 'normal') NOT IN ('normal', 'all', 'internal', 'public')), 'redact_reason',
                                   CASE WHEN COALESCE(d.contains_personal_data, false) THEN 'personal_data' END) ORDER BY d.doc_date, d.id)
                              FROM documents_immo d WHERE d.deleted_at IS NULL AND (d.id = ci.document_id OR EXISTS (SELECT 1 FROM document_links_immo l WHERE l.document_id = d.id AND l.valid_to IS NULL AND l.entity_type = 'cost_item' AND l.entity_id = ci.id))), '[]'::jsonb))
                       ORDER BY ci.period_from, ci.id), '[]'::jsonb)
              FROM jsonb_array_elements(COALESCE(c.source_items, '[]'::jsonb)) e JOIN cost_items_immo ci ON ci.id = (e ->> 'item_id')::integer) AS items
          FROM settlement_cost_totals_immo c LEFT JOIN cost_types_immo ct ON ct.code = c.cost_type_code
         WHERE c.settlement_id = s.id AND (v_tid IS NULL OR EXISTS (SELECT 1 FROM settlement_lines_immo l WHERE l.settlement_tenant_id = v_tid AND l.cost_type_code = c.cost_type_code))) q;
    RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'settlement_tenant_id', v_tid, 'cost_types', v_items,
        'missing', COALESCE((SELECT jsonb_agg(jsonb_build_object('cost_type_code', ct ->> 'cost_type_code', 'cost_item_id', it -> 'cost_item_id', 'title', it -> 'title'))
                               FROM jsonb_array_elements(v_items) ct, jsonb_array_elements(ct -> 'items') it WHERE NOT (it ->> 'has_document')::boolean), '[]'::jsonb),
        'inspection_legal_ref', '§ 259 BGB'));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Fristen-Ampel je Mieter (§ 556 Abs. 3 BGB): Abrechnungsfrist, Zugang, Einwendungsfrist, Verjährung
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p1g_deadline_rows(p_settlement_id integer, p_as_of date) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    s settlements_immo%ROWTYPE;
    v_lead integer := COALESCE((SELECT d.default_lead_days FROM deadline_types_immo d WHERE d.code = 'settlement_send'), 0);
BEGIN
    s := immo_p1g_settlement(p_settlement_id);
    RETURN COALESCE((SELECT jsonb_agg(jsonb_build_object(
        'settlement_tenant_id', t.id, 'recipient_name', immo_p9e_tenant_name(t.id), 'unit_label', t.unit_label, 'deadline_on', COALESCE(t.deadline_on, s.deadline_on),
        'days_left', CASE WHEN COALESCE(s.is_imported, false) AND t.delivered_on IS NULL THEN NULL ELSE COALESCE(t.deadline_on, s.deadline_on) - p_as_of END, 'sent_on', t.sent_on, 'delivered_on', t.delivered_on,
        'light', CASE WHEN COALESCE(s.is_imported, false) AND t.delivered_on IS NULL THEN 'unknown' ELSE immo_p1g_deadline_light(COALESCE(t.deadline_on, s.deadline_on), t.delivered_on, p_as_of, v_lead) END,
        'deadline_state', CASE WHEN COALESCE(s.is_imported, false) AND t.delivered_on IS NULL THEN 'delivery_unknown' ELSE immo_p1g_deadline_light(COALESCE(t.deadline_on, s.deadline_on), t.delivered_on, p_as_of, v_lead) END,
        'deadline_state_text', CASE WHEN COALESCE(s.is_imported, false) AND t.delivered_on IS NULL THEN 'Zustelldatum fehlt'
                                    ELSE CASE immo_p1g_deadline_light(COALESCE(t.deadline_on, s.deadline_on), t.delivered_on, p_as_of, v_lead)
                                         WHEN 'done' THEN 'zugestellt' WHEN 'late' THEN 'nach Fristablauf zugestellt' WHEN 'overdue' THEN 'Frist überschritten' WHEN 'soon' THEN 'Frist läuft bald ab' WHEN 'ok' THEN 'Frist läuft' ELSE 'ohne Frist' END END,
        'is_imported', COALESCE(s.is_imported, false),
        'balance', t.balance, 'balance_payable', t.balance_payable, 'claim_capped', t.claim_capped, 'objection_until', t.objection_until,
        'objection_light', CASE WHEN t.objection_until IS NULL THEN 'none' WHEN p_as_of > t.objection_until THEN 'expired' WHEN p_as_of >= t.objection_until - 30 THEN 'soon' ELSE 'open' END,
        'open_objections', (SELECT count(*) FROM settlement_objections_immo o WHERE o.settlement_tenant_id = t.id AND o.status_code IN ('received', 'in_review')),
        'limitation_ends_on', immo_claim_limitation_end('regular_195', COALESCE(t.due_on, t.delivered_on, s.deadline_on)),
        'excused', immo_p1g_excused(s.id, t.id)) || immo_p9e_excuse_info(s.id, t.id) ORDER BY t.use_from, t.id)
        FROM settlement_tenants_immo t JOIN recipient_kinds_immo rk ON rk.code = t.recipient_kind_code WHERE t.settlement_id = s.id AND t.contract_id IS NOT NULL AND NOT rk.is_landlord_side), '[]'::jsonb);
END
$$;

-- {settlement_id, as_of?}
CREATE OR REPLACE FUNCTION immo_settlement_deadlines(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE s settlements_immo%ROWTYPE; v_asof date := COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE); v_rows jsonb;
BEGIN
    s := immo_p1g_settlement(immo_pj_int(p, 'settlement_id'));
    v_rows := immo_p1g_deadline_rows(s.id, v_asof);
    RETURN immo_ok(jsonb_build_object('settlement_id', s.id, 'as_of', v_asof, 'deadline_on', s.deadline_on, 'rows', v_rows,
        'is_imported', COALESCE(s.is_imported, false),
        'light', CASE WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_rows) r WHERE r ->> 'light' IN ('overdue', 'late')) THEN 'overdue'
                      WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_rows) r WHERE r ->> 'light' = 'soon') THEN 'soon'
                      WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_rows) r WHERE r ->> 'light' = 'unknown') THEN 'unknown'
                      WHEN jsonb_array_length(v_rows) > 0 AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_rows) r WHERE r ->> 'light' <> 'done') THEN 'done' ELSE 'ok' END));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Abrechnung lesen, Cockpit je Eigentümer und Jahr
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_settlement_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    s settlements_immo%ROWTYPE;
    v_lines boolean := immo_pj_bool(p, 'include_lines', false);
BEGIN
    s := immo_p1g_settlement(immo_pj_int(p, 'settlement_id'));
    RETURN immo_ok(jsonb_build_object('settlement', immo_p1g_head(s.id),
        'tenants', COALESCE((SELECT jsonb_agg((to_jsonb(t) - 'extra') || jsonb_build_object('recipient_name', immo_p9e_tenant_name(t.id)) ORDER BY t.use_from, t.id) FROM settlement_tenants_immo t WHERE t.settlement_id = s.id), '[]'::jsonb),
        'cost_totals', COALESCE((SELECT jsonb_agg((to_jsonb(c) - 'source_items') || immo_p9d_key_info(c.settlement_id, c.cost_type_code) ORDER BY c.sort, c.cost_type_code) FROM settlement_cost_totals_immo c WHERE c.settlement_id = s.id), '[]'::jsonb),
        'cost_items', immo_p9e_settlement_cost_items(s.id),
        'lines', CASE WHEN v_lines THEN COALESCE((SELECT jsonb_agg(to_jsonb(l) ORDER BY l.settlement_tenant_id, l.cost_type_code, l.sort, l.id) FROM settlement_lines_immo l WHERE l.settlement_id = s.id), '[]'::jsonb) END,
        'segments', COALESCE((SELECT jsonb_agg(to_jsonb(g) ORDER BY g.segment_no) FROM settlement_segments_immo g WHERE g.settlement_id = s.id), '[]'::jsonb),
        'calc_findings', COALESCE((SELECT jsonb_agg(jsonb_build_object('rule_code', f.rule_code, 'severity_code', f.severity_code, 'step_code', f.step_code, 'message', f.message, 'cost_type_code', f.cost_type_code,
                              'settlement_tenant_id', f.settlement_tenant_id, 'amount', f.amount, 'legal_ref', f.legal_ref) ORDER BY f.id) FROM settlement_calc_findings_immo f WHERE f.settlement_id = s.id), '[]'::jsonb),
        'compliance', immo_compliance_findings_json('settlement', s.id, ARRAY['open', 'confirmed']),
        'adjustments', COALESCE((SELECT jsonb_agg(to_jsonb(a) - 'extra' ORDER BY a.id) FROM settlement_adjustments_immo a WHERE a.settlement_id = s.id), '[]'::jsonb),
        'objections', COALESCE((SELECT jsonb_agg(to_jsonb(o) - 'extra' ORDER BY o.id) FROM settlement_objections_immo o JOIN settlement_tenants_immo t ON t.id = o.settlement_tenant_id WHERE t.settlement_id = s.id), '[]'::jsonb),
        'deadlines', immo_p1g_deadline_rows(s.id, CURRENT_DATE),
        'predecessor_id', s.supersedes_id, 'successor_id', (SELECT x.id FROM settlements_immo x WHERE x.supersedes_id = s.id)));
END
$$;

-- {owner_id, year?, as_of?}: Kreise, Status, Fristampel, Summen, offene Punkte; dazu Kreise des Eigentümers ohne Abrechnung im Jahr
CREATE OR REPLACE FUNCTION immo_settlement_cockpit(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_owner integer := immo_pj_int(p, 'owner_id');
    v_year integer := immo_pj_int(p, 'year');
    v_asof date := COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE);
    v_lead integer := COALESCE((SELECT d.default_lead_days FROM deadline_types_immo d WHERE d.code = 'settlement_send'), 0);
    v_rows jsonb; v_missing jsonb;
BEGIN
    IF v_owner IS NULL THEN PERFORM immo_raise('param', 'Der Eigentümer fehlt', jsonb_build_object('field', 'owner_id')); END IF;
    IF NOT EXISTS (SELECT 1 FROM owners_immo o WHERE o.id = v_owner) THEN PERFORM immo_raise('not_found', 'Eigentümer nicht gefunden', jsonb_build_object('owner_id', v_owner)); END IF;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('settlement_id', s.id, 'billing_group_id', s.billing_group_id, 'billing_group_name', g.name, 'settlement_kind_code', s.settlement_kind_code,
               'period_from', s.period_from, 'period_to', s.period_to, 'version_no', s.version_no, 'status_code', s.status_code, 'status_name', st.name, 'is_locked', s.is_locked,
               'total_costs', (immo_p9e_settlement_totals(s.id) ->> 'total_costs')::numeric, 'total_tenant_share', (immo_p9e_settlement_totals(s.id) ->> 'total_tenant_share')::numeric,
               'total_landlord_share', (immo_p9e_settlement_totals(s.id) ->> 'total_landlord_share')::numeric, 'total_prepayments', s.total_prepayments, 'total_balance', s.total_balance,
               'deadline_on', s.deadline_on,
               'is_imported', COALESCE(s.is_imported, false), 'import_source', s.import_source,
               'light', CASE WHEN s.status_code IN ('cancelled', 'superseded') THEN 'none'
                             WHEN COALESCE(s.is_imported, false) THEN
                                  CASE WHEN EXISTS (SELECT 1 FROM settlement_tenants_immo t WHERE t.settlement_id = s.id AND t.contract_id IS NOT NULL AND t.delivered_on IS NULL) THEN 'unknown'
                                       WHEN EXISTS (SELECT 1 FROM settlement_tenants_immo t WHERE t.settlement_id = s.id AND t.contract_id IS NOT NULL AND t.delivered_on > COALESCE(t.deadline_on, s.deadline_on)) THEN 'late'
                                       ELSE 'done' END
                             WHEN s.status_code IN ('delivered', 'closed') THEN 'done'
                             ELSE immo_p1g_deadline_light(s.deadline_on, NULL, v_asof, v_lead) END,
               'tenants', (SELECT count(*) FROM settlement_tenants_immo t JOIN recipient_kinds_immo rk ON rk.code = t.recipient_kind_code WHERE t.settlement_id = s.id AND t.contract_id IS NOT NULL AND NOT rk.is_landlord_side),
               'sent', (SELECT count(*) FROM settlement_tenants_immo t WHERE t.settlement_id = s.id AND (t.sent_on IS NOT NULL OR t.delivered_on IS NOT NULL)),
               'delivered', (SELECT count(*) FROM settlement_tenants_immo t WHERE t.settlement_id = s.id AND t.delivered_on IS NOT NULL),
               'open_findings', jsonb_build_object('blocking', COALESCE((SELECT count(*) FROM compliance_findings_immo f WHERE f.entity_type = 'settlement' AND f.entity_id = s.id AND f.status_code = 'open' AND f.blocks_finalize), 0),
                    'warning', COALESCE((SELECT count(*) FROM compliance_findings_immo f WHERE f.entity_type = 'settlement' AND f.entity_id = s.id AND f.status_code = 'open' AND NOT f.blocks_finalize AND f.severity_code = 'warning'), 0)),
               'open_clarifications', jsonb_array_length(immo_clarification_blockers('settlement', s.id)),
               'open_objections', (SELECT count(*) FROM settlement_objections_immo o JOIN settlement_tenants_immo t ON t.id = o.settlement_tenant_id WHERE t.settlement_id = s.id AND o.status_code IN ('received', 'in_review')))
               ORDER BY s.period_to DESC, g.name, s.id), '[]'::jsonb)
      INTO v_rows FROM settlements_immo s JOIN billing_groups_immo g ON g.id = s.billing_group_id LEFT JOIN settlement_statuses_immo st ON st.code = s.status_code
     WHERE s.owner_id = v_owner AND s.status_code NOT IN ('superseded', 'cancelled') AND (v_year IS NULL OR extract(year FROM s.period_to) = v_year);
    SELECT COALESCE(jsonb_agg(jsonb_build_object('billing_group_id', g.id, 'name', g.name) ORDER BY g.id), '[]'::jsonb) INTO v_missing
      FROM billing_groups_immo g WHERE g.owner_id = v_owner AND v_year IS NOT NULL AND g.valid_from <= make_date(v_year, 12, 31) AND (g.valid_to IS NULL OR g.valid_to >= make_date(v_year, 1, 1))
       AND NOT EXISTS (SELECT 1 FROM settlements_immo s WHERE s.billing_group_id = g.id AND s.status_code NOT IN ('superseded', 'cancelled') AND extract(year FROM s.period_to) = v_year);
    RETURN immo_ok(jsonb_build_object('owner_id', v_owner, 'year', v_year, 'as_of', v_asof, 'settlements', v_rows, 'without_settlement', v_missing,
        'sums', jsonb_build_object('total_costs', (SELECT COALESCE(sum((r ->> 'total_costs')::numeric), 0) FROM jsonb_array_elements(v_rows) r),
                                   'total_balance', (SELECT COALESCE(sum((r ->> 'total_balance')::numeric), 0) FROM jsonb_array_elements(v_rows) r),
                                   'count', jsonb_array_length(v_rows),
                                   'overdue', (SELECT count(*) FROM jsonb_array_elements(v_rows) r WHERE r ->> 'light' = 'overdue'),
                                   'soon', (SELECT count(*) FROM jsonb_array_elements(v_rows) r WHERE r ->> 'light' = 'soon'),
                                   'imported', (SELECT count(*) FROM jsonb_array_elements(v_rows) r WHERE (r ->> 'is_imported')::boolean),
                                   'unknown_delivery', (SELECT count(*) FROM jsonb_array_elements(v_rows) r WHERE r ->> 'light' = 'unknown'))));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Vorschau (Hochrechnung) jederzeit: laufendes Jahr mit bisherigen Kosten, voraussichtliche Nachzahlung oder Guthaben je Mieter
-- ---------------------------------------------------------------------------------------------------------------------
-- {billing_group_id, period_from?, period_to?, as_of?, save?}. Die Kosten je Kostenart werden vom gedeckten Teil des Zeitraums auf den ganzen Zeitraum
-- hochgerechnet; gerechnet wird mit dem echten Rechenweg in einer Probeabrechnung, die danach vollständig zurückgenommen wird.
CREATE OR REPLACE FUNCTION immo_settlement_forecast(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_group integer := immo_pj_int(p, 'billing_group_id');
    g billing_groups_immo%ROWTYPE;
    v_from date := immo_pj_date(p, 'period_from');
    v_to date := immo_pj_date(p, 'period_to');
    v_asof date := COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE);
    v_kind text := COALESCE(immo_pj_text(p, 'settlement_kind_code'), 'operating_costs');
    v_start integer := COALESCE(immo_setting_num('settlement_period_start_month')::integer, 1);
    v_prev text := COALESCE(current_setting('oserp.allow_locked_write', true), '');
    v_sug jsonb;
    v_days integer; v_elapsed integer;
    v_sid integer; v_costs jsonb := '[]'::jsonb; v_tenants jsonb := '[]'::jsonb; v_prop jsonb := '[]'::jsonb; v_totals jsonb; v_calc jsonb;
    r record; v_factor numeric; v_extra numeric; v_cov numeric; v_fid integer; v_ok boolean := false; v_err text;
BEGIN
    IF v_group IS NULL THEN PERFORM immo_raise('param', 'Der Abrechnungskreis fehlt', jsonb_build_object('field', 'billing_group_id')); END IF;
    SELECT * INTO g FROM billing_groups_immo WHERE id = v_group;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Abrechnungskreis nicht gefunden', jsonb_build_object('billing_group_id', v_group)); END IF;
    IF v_from IS NULL OR v_to IS NULL THEN
        v_sug := immo_settlement_suggest_period(v_group, v_kind, extract(year FROM v_asof)::integer - CASE WHEN v_start > extract(month FROM v_asof)::integer THEN 1 ELSE 0 END);
        v_from := COALESCE(v_from, (v_sug ->> 'period_from')::date);
        v_to := COALESCE(v_to, (v_sug ->> 'period_to')::date);
    END IF;
    IF v_to < v_from THEN PERFORM immo_raise('param', 'Das Ende des Zeitraums liegt vor dem Beginn', jsonb_build_object('field', 'period_to')); END IF;
    v_days := v_to - v_from + 1;
    v_elapsed := GREATEST(1, LEAST(v_days, v_asof - v_from + 1));
    -- Hochrechnung je Kostenart: bisher gebuchte anteilige Kosten und gedeckte Tage; Rest wird mit der bisherigen Tagesrate fortgeschrieben
    FOR r IN SELECT c.cost_type_code,
                    sum(COALESCE(c.amount_gross, c.amount_net) * (LEAST(c.period_to, v_to) - GREATEST(c.period_from, v_from) + 1)::numeric / (c.period_to - c.period_from + 1)) AS booked,
                    sum(LEAST(c.period_to, v_to) - GREATEST(c.period_from, v_from) + 1) AS covered
               FROM immo_p1g_group_items(v_group, v_from, v_to) c WHERE c.status_code = 'confirmed' GROUP BY c.cost_type_code ORDER BY 1 LOOP
        v_cov := LEAST(r.covered, v_days);
        v_factor := CASE WHEN v_cov >= v_days THEN 1 ELSE v_days::numeric / NULLIF(v_cov, 0) END;
        v_extra := round(r.booked * (v_factor - 1), 2);
        v_costs := v_costs || jsonb_build_object('cost_type_code', r.cost_type_code, 'booked', round(r.booked, 2), 'covered_days', v_cov, 'period_days', v_days, 'factor', round(v_factor, 6),
                       'projected', round(r.booked + v_extra, 2), 'extra', v_extra, 'method', CASE WHEN v_extra = 0 THEN 'booked' ELSE 'run_rate' END);
    END LOOP;
    -- Probeabrechnung in einem Teilblock, danach vollständig zurückgenommen (die Variablen bleiben erhalten)
    BEGIN
        PERFORM set_config('oserp.allow_locked_write', 'on', true);
        INSERT INTO settlements_immo (billing_group_id, settlement_kind_code, owner_id, period_from, period_to, scenario, calc_profile_code, status_code)
        VALUES (v_group, v_kind, g.owner_id, v_from, v_to, 'forecast', 'legal', 'draft') RETURNING id INTO v_sid;
        FOR r IN SELECT x ->> 'cost_type_code' AS ct, (x ->> 'extra')::numeric AS extra FROM jsonb_array_elements(v_costs) x WHERE (x ->> 'extra')::numeric <> 0 LOOP
            INSERT INTO cost_items_immo (cost_type_code, billing_group_id, title, period_from, period_to, amount_gross, status_code, source_code, is_provisional, note)
            VALUES (r.ct, v_group, 'Hochrechnung', v_from, v_to, r.extra, 'confirmed', 'estimate', true, 'Vorschau: Fortschreibung der bisherigen Tagesrate');
        END LOOP;
        v_calc := immo_settlement_calculate(v_sid, jsonb_build_object('partial', true, 'as_of', v_to::text));
        SELECT COALESCE(jsonb_agg(jsonb_build_object('settlement_tenant_id', t.id, 'unit_id', t.unit_id, 'contract_id', t.contract_id, 'recipient_kind_code', t.recipient_kind_code,
                   'recipient_name', t.recipient_name, 'unit_label', t.unit_label, 'use_from', t.use_from, 'use_to', t.use_to, 'projected_costs', t.total_costs, 'prepay_used', t.prepay_used,
                   'expected_balance', t.balance, 'kind', CASE WHEN t.balance IS NULL THEN NULL WHEN t.balance > 0 THEN 'additional_payment' WHEN t.balance < 0 THEN 'credit' ELSE 'even' END)
                   ORDER BY t.use_from, t.id), '[]'::jsonb) INTO v_tenants
          FROM settlement_tenants_immo t WHERE t.settlement_id = v_sid;
        SELECT COALESCE(jsonb_agg(jsonb_build_object('settlement_tenant_id', pr.settlement_tenant_id, 'annual_costs', pr.annual_costs, 'monthly_current', pr.monthly_current,
                   'monthly_new', pr.monthly_new, 'new_from', pr.new_from, 'basis', pr.basis) ORDER BY pr.settlement_tenant_id), '[]'::jsonb) INTO v_prop FROM immo_p1g_prepay_rows(v_sid, v_asof) pr;
        v_totals := jsonb_build_object('projected_costs', (SELECT total_costs FROM settlements_immo WHERE id = v_sid), 'expected_balance', (SELECT total_balance FROM settlements_immo WHERE id = v_sid),
                                       'prepayments', (SELECT total_prepayments FROM settlements_immo WHERE id = v_sid));
        v_ok := true;
        RAISE EXCEPTION 'IMMO_FORECAST_ROLLBACK';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM <> 'IMMO_FORECAST_ROLLBACK' THEN v_err := SQLERRM; END IF;
    END;
    PERFORM set_config('oserp.allow_locked_write', v_prev, true);
    IF NOT v_ok THEN
        PERFORM immo_raise('forecast_failed', 'Die Vorschau konnte nicht gerechnet werden', jsonb_build_object('billing_group_id', v_group, 'cause', v_err));
    END IF;
    IF immo_pj_bool(p, 'save', false) THEN
        INSERT INTO settlement_forecasts_immo (billing_group_id, period_from, period_to, method_code, assumptions, expected_costs, expected_prepayments, expected_balance, note)
        VALUES (v_group, v_from, v_to, 'run_rate', jsonb_build_object('as_of', v_asof, 'elapsed_days', v_elapsed, 'period_days', v_days, 'cost_types', v_costs, 'tenants', v_tenants, 'prepayment_proposal', v_prop),
                (v_totals ->> 'projected_costs')::numeric, (v_totals ->> 'prepayments')::numeric, (v_totals ->> 'expected_balance')::numeric, immo_pj_text(p, 'note')) RETURNING id INTO v_fid;
        INSERT INTO settlement_forecast_lines_immo (forecast_id, cost_type_code, expected_amount, basis_text)
        SELECT v_fid, x ->> 'cost_type_code', (x ->> 'projected')::numeric, 'bisher ' || (x ->> 'booked') || ' EUR für ' || (x ->> 'covered_days') || ' von ' || (x ->> 'period_days') || ' Tagen' FROM jsonb_array_elements(v_costs) x;
    END IF;
    RETURN immo_ok(jsonb_build_object('billing_group_id', v_group, 'period_from', v_from, 'period_to', v_to, 'as_of', v_asof, 'elapsed_days', v_elapsed, 'period_days', v_days, 'cost_types', v_costs,
        'tenants', v_tenants, 'prepayment_proposal', v_prop, 'totals', v_totals, 'forecast_id', v_fid, 'findings', v_calc -> 'findings'));
END
$$;

-- Funktionskommentare
COMMENT ON FUNCTION immo_p1g_group_items(integer, date, date) IS 'Posten des Abrechnungskreises im Zeitraum (direkt am Kreis, an einem Haus, Grundstück oder einer Einheit des Kreises), ohne stornierte';
COMMENT ON FUNCTION immo_p1g_locked_for_item(integer, integer, integer, integer, date, date) IS 'Ist die Abrechnung "wirksam" festgeschrieben (gesperrt und weder ersetzt noch storniert)?';
COMMENT ON FUNCTION immo_guard_locked_cost_item() IS 'Trigger: Kostenposten im Zeitraum einer festgeschriebenen Abrechnung sind gesperrt (Ausnahme: Sitzungsvariable oserp.allow_locked_write = on)';
COMMENT ON FUNCTION immo_p1g_deadline_light(date, date, date, integer) IS 'Ampel einer Abrechnung nach Frist: ok, soon, overdue, done';
COMMENT ON FUNCTION immo_p1g_reason_check(text) IS 'Mindestlänge der Begründung (Einstellung der Rechtsprüfung)';
COMMENT ON FUNCTION immo_p1g_settlement(integer) IS 'Abrechnung laden oder IMMO_NOT_FOUND';
COMMENT ON FUNCTION immo_p1g_head(integer) IS 'Kopfzeile einer Abrechnung als JSON (ohne Momentaufnahme)';
COMMENT ON FUNCTION immo_settlement_suggest_period(integer, text, integer) IS 'Zeitraumvorschlag für die Abrechnung eines Kreises: ohne frühere Abrechnung das Vorjahr (Beginnmonat aus der Einstellung), sonst der Anschluss an die letzte Abrechnung';
COMMENT ON FUNCTION immo_settlement_create(jsonb) IS 'Abrechnung anlegen: {billing_group_id, settlement_kind_code?, period_from?, period_to?, calc_profile_code?, scenario?, note?} Voreinstellungen (Zeitbasis, Abgrenzungsprinzip, Brutto/Netto, Rechenprofil) aus der letzten Abrechnung des Kreises und Art';
COMMENT ON FUNCTION immo_settlement_create_year(jsonb) IS 'Jahreslauf: für alle Abrechnungskreise eines Eigentümers im Jahr eine Abrechnung anlegen (Kreise mit Abrechnung im Zeitraum werden übersprungen)';
COMMENT ON FUNCTION immo_p1g_cost_sums(integer, date, date) IS 'Summe der anteilig auf den Zeitraum entfallenden Posten je Kostenart (Tagesanteil des Leistungszeitraums)';
COMMENT ON FUNCTION immo_settlement_cost_overview(jsonb) IS '{billing_group_id, period_from, period_to}: je Kostenart Summe, Vorjahr, Veränderung in Prozent, Ausreißer (Schwelle aus Einstellung warn_cost_jump_pct), fehlende Kostenarten';
COMMENT ON FUNCTION immo_settlement_precheck(integer) IS 'Vollständigkeitsprüfung vor der Berechnung: Kostenarten des Vorjahres ohne Posten, Posten ohne Beleg, vorläufige Posten, Entwürfe, offene Klärungen, fehlende Schlüssel und Ablesungen, Kostensprünge; liefert can_calculate';
COMMENT ON FUNCTION immo_cost_item_save(jsonb) IS 'Speichern: {id?, cost_type_code, billing_group_id|building_id|plot_id|unit_id, title, vendor_id, invoice_no, invoice_date, paid_on, period_from, period_to, amount_gross, amount_net, tax_rate, tax_amount, non_allocable_amount, non_allocable_pct, labor_amount, tax35a_type_code, status_code, is_provisional, document_id, note}';
COMMENT ON FUNCTION immo_cost_item_delete(integer) IS 'Kostenposition löschen (Status void); im Zeitraum einer festgeschriebenen Abrechnung gesperrt (IMMO_LOCKED)';
COMMENT ON FUNCTION immo_cost_item_from_ap(jsonb) IS 'Aus einer Eingangsrechnung des ERP zuordnen: {ap_id, cost_type_code, period_from, period_to, billing_group_id|building_id|plot_id|unit_id}';
COMMENT ON FUNCTION immo_cost_item_from_proposal(jsonb) IS 'Aus einem Dokument-Vorschlag (Auslesung, P6) übernehmen: {extraction_id, decisions?, cost_type_code?, billing_group_id?}';
COMMENT ON FUNCTION immo_p1g_prepay_rows(integer, date) IS 'Vorschlag der neuen Vorauszahlung je Mieterzeile: ein Zwölftel der auf das Jahr gerechneten Kosten, Rundung (Schritt und Art) aus Einstellungen, Wirksamkeit aus dem Rechtsparameter immo.560.effective_month_offset, Begründungstext';
COMMENT ON FUNCTION immo_settlement_prepay_proposal(jsonb) IS 'Vorschlag je Mieter {settlement_id, as_of?, apply?}; apply schreibt die Felder new_prepay_* auf die Mieterzeilen (nur bei nicht festgeschriebener Abrechnung)';
COMMENT ON FUNCTION immo_settlement_review(integer) IS 'Berechnete Abrechnung als geprüft markieren (Status berechnet nach geprüft); erneute Compliance-Läufe laufen mit';
COMMENT ON FUNCTION immo_p1g_input_stamp(integer) IS 'Jüngster Änderungszeitpunkt der Eingaben einer Abrechnung (Kosten, Zähler, Verträge); Vergleich mit dem Berechnungszeitpunkt erkennt veraltete Berechnungen';
COMMENT ON FUNCTION immo_p1g_snapshot_hash(integer) IS 'Hash über Kopf, Zeilen und Momentaufnahme der Parameter';
COMMENT ON FUNCTION immo_p1g_send_deadline(integer) IS 'Frist "Abrechnung versenden" anlegen (einmal je Abrechnung)';
COMMENT ON FUNCTION immo_settlement_finalize(integer, integer, jsonb) IS 'Festschreiben: Tor der Prüfregeln (IMMO_BLOCKED mit Liste), Bestätigungen mit Begründung [{finding_id, reason}], Momentaufnahme mit Hash, Sperre, Sollstellung genau einmal, Signal settlement.finalized, Zustellfrist; scheitert das Tor, wird alles zurückgenommen';
COMMENT ON FUNCTION immo_settlement_compare(jsonb) IS 'Vergleich zweier Abrechnungen (Fassungen oder Vorjahr) je Mieter und Kostenart mit Differenz und Veränderung in Prozent';
COMMENT ON FUNCTION immo_settlement_new_version(integer, text, jsonb) IS '{settlement_id, reason, calculate?: bool}; die alte Fassung wird "ersetzt" und bleibt unverändert (Beweis für versendete Fassungen)';
COMMENT ON FUNCTION immo_settlement_cancel(integer, text, integer) IS 'Stornieren: Entwurf und berechnete Abrechnung ohne Weiteres; festgeschriebene nur mit Begründung (Sollstellungen werden gegengebucht)';
COMMENT ON FUNCTION immo_p1g_receipt_date(text, text, date, date) IS 'Zugangstag aus der Zugangsregel (Daten: Kanal, Nachweis, receipt_rule_params): Werktage nach Absendung oder Tag laut Nachweis; NULL = nicht belegbar';
COMMENT ON FUNCTION immo_p1g_tenant_relevant(integer) IS 'Ist die Mieterzeile eine Zeile, für die eine Mieterabrechnung zuzustellen ist (nicht Vermieteranteil, mit Vertrag)?';
COMMENT ON FUNCTION immo_p1g_excused(integer, integer) IS 'Ausnahme "Verspätung nicht zu vertreten" für den Mieter bestätigt (Befund SETTLEMENT-DEADLINE-EXCEEDED, bestätigt)?';
COMMENT ON FUNCTION immo_settlement_record_delivery(jsonb) IS 'Zustellung erfassen: {settlement_tenant_id, channel_code, sent_on, delivered_on?, proof_code?} Der Zugang folgt aus der Zugangsregel (oder dem angegebenen Tag); nach Fristablauf wird eine Nachzahlung auf 0 gekappt (Guthaben bleibt), Sollstellung wird gegengebucht.';
COMMENT ON FUNCTION immo_settlement_deadline_excuse(integer, text) IS 'Verspätung "nicht zu vertreten" bestätigen: Begründung Pflicht; die Kappung der Nachzahlung wird aufgehoben, die Sollstellung entsteht neu';
COMMENT ON FUNCTION immo_settlement_objection_save(jsonb) IS 'Einwendung des Mieters erfassen {settlement_tenant_id, received_on, channel_code?, summary, document_id?, due_answer_on?, items?: [{cost_type_code, claim_text}]}';
COMMENT ON FUNCTION immo_settlement_objection_status(jsonb) IS 'Status einer Einwendung führen {objection_id, status_code, note?, correction_settlement_id?, items?: [{item_id, review_result_code, review_note}]}';
COMMENT ON FUNCTION immo_settlement_close(integer) IS 'Abschließen: alle Mieterabrechnungen zugegangen, keine offene Einwendung';
COMMENT ON FUNCTION immo_p1g_owner_bank(integer, date) IS 'Bankverbindung des Eigentümers (Zweck Miete) für das Mieterblatt';
COMMENT ON FUNCTION immo_settlement_form_check(integer) IS 'Prüfliste je Mieterzeile: Zusammenstellung der Gesamtkosten, Angabe und Erläuterung der Schlüssel, Berechnung des Anteils, Abzug der Vorauszahlungen';
COMMENT ON FUNCTION immo_p1g_sheet_one(integer) IS 'Mieterblatt einer Mieterzeile: Absender, Empfänger, Zeitraum, Kostenarten mit Schlüssel und Anteil, Heizung, CO2, § 35a, Vorauszahlungen, Ergebnis, Bank, Fristen, Hinweise, Formprüfung';
COMMENT ON FUNCTION immo_settlement_sheet(integer, integer) IS 'Mieterblatt(er): mit settlement_tenant_id eines, sonst alle Mieterzeilen der Abrechnung';
COMMENT ON FUNCTION immo_settlement_evidence_for_tenant(jsonb) IS '{settlement_id, settlement_tenant_id?}: Kostenarten, an denen der Mieter beteiligt ist, mit den Posten der Berechnung und ihren Dokumenten; Schwärzungs-Kennzeichen, wenn das Dokument personenbezogene Daten enthält oder nicht allgemein sichtbar ist';
COMMENT ON FUNCTION immo_p1g_deadline_rows(integer, date) IS 'Fristen-Ampel je Mieterzeile: Abrechnungsfrist, Zugang, Einwendungsfrist, Verjährung';
COMMENT ON FUNCTION immo_settlement_deadlines(jsonb) IS '{settlement_id, as_of?}';
COMMENT ON FUNCTION immo_settlement_get(jsonb) IS 'Abrechnung lesen {settlement_id, include_lines?}: Kopf, Summen, Mieterzeilen, offene Befunde, Fristen';
COMMENT ON FUNCTION immo_settlement_cockpit(jsonb) IS '{owner_id, year?, as_of?}: Kreise, Status, Fristampel, Summen, offene Punkte; dazu Kreise des Eigentümers ohne Abrechnung im Jahr';
COMMENT ON FUNCTION immo_settlement_forecast(jsonb) IS '{billing_group_id, period_from?, period_to?, as_of?, save?}. Die Kosten je Kostenart werden vom gedeckten Teil des Zeitraums auf den ganzen Zeitraum hochgerechnet; gerechnet wird mit dem echten Rechenweg in einer Probeabrechnung, die danach vollständig zurückgenommen wird.';
