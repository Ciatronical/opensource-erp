-- ============================================================================
-- Paket 9b: lose Enden der Stufe 2
--   * Vorgangsmaschine führt Prüf- und Zielfunktionen aus (Rechtsprüfung der Regel, Zielfunktionen über die Erlaubnisliste)
--   * Verkauf: immo_disposal_valuation, immo_disposal_final_settlement
--   * Fehlende Fälligkeitsquellen (immo_due_*), Ampel der Erinnerungen
--   * Fehlende Empfehlungsauslöser (immo_rule_*)
--   * Kopfzeilen-Gewinnanzeige für alle sichtbaren Eigentümer
-- Alle Schwellen und Rechtswerte stehen in Einstellungen, Rechtsparametern oder Katalogen, nie im Code.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- A  Vorgangsmaschine: Automatik beim Erledigen eines Schritts
-- ---------------------------------------------------------------------------

-- Nutzlast der Zielfunktion eines Schritts: Bezug des Vorgangs (Ids), einfache Werte des Kontexts, Zuordnung target_fields (Feld -> Pfad im Kontext), Eingabe des Benutzers
CREATE OR REPLACE FUNCTION immo_process_target_payload(p_process_id bigint, p_step_code text, p_input jsonb DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_p processes_immo%ROWTYPE; v_s process_template_steps_immo%ROWTYPE; v_pl jsonb; k text; v jsonb; v_map jsonb;
BEGIN
    SELECT * INTO v_p FROM processes_immo WHERE id = p_process_id;
    SELECT s.* INTO v_s FROM process_step_instances_immo i JOIN process_template_steps_immo s ON s.id = i.template_step_id
     WHERE i.process_id = p_process_id AND i.code = p_step_code AND i.is_current;
    v_pl := '{}'::jsonb;
    -- einfache Werte des Kontexts (Zahlen, Texte, Wahrheitswerte); Schrittergebnisse (Objekte) und interne Schlüssel bleiben draußen
    FOR k, v IN SELECT key, value FROM jsonb_each(COALESCE(v_p.context, '{}'::jsonb)) LOOP
        IF left(k, 1) <> '_' AND jsonb_typeof(v) IN ('number', 'string', 'boolean') THEN v_pl := v_pl || jsonb_build_object(k, v); END IF;
    END LOOP;
    v_map := v_s.target_fields;
    IF v_map IS NOT NULL AND jsonb_typeof(v_map) = 'object' THEN
        FOR k, v IN SELECT key, value FROM jsonb_each(v_map) LOOP
            IF jsonb_typeof(v) = 'string' AND v_p.context #> string_to_array(v #>> '{}', '.') IS NOT NULL THEN
                v_pl := v_pl || jsonb_build_object(k, v_p.context #> string_to_array(v #>> '{}', '.'));
            END IF;
        END LOOP;
    END IF;
    v_pl := v_pl || jsonb_strip_nulls(jsonb_build_object('process_id', v_p.id, 'step_code', p_step_code, 'entity_type', v_p.entity_type, 'entity_id', v_p.entity_id,
            'owner_id', v_p.owner_id, 'plot_id', v_p.plot_id, 'building_id', v_p.building_id, 'unit_id', v_p.unit_id, 'contract_id', v_p.contract_id,
            'party_id', v_p.party_id, 'acquisition_id', v_p.acquisition_id));
    IF v_p.entity_type IS NOT NULL AND NOT jsonb_exists(v_pl, v_p.entity_type || '_id') THEN
        v_pl := v_pl || jsonb_build_object(v_p.entity_type || '_id', v_p.entity_id);
    END IF;
    -- Eingaben des Benutzers ergänzen und überschreiben Werte des Kontexts, aber nie die Kennungen des Vorgangs (kein Umlenken auf ein fremdes Objekt)
    IF p_input IS NOT NULL AND jsonb_typeof(p_input) = 'object' THEN
        v_pl := v_pl || (p_input - 'manual' - ARRAY['process_id', 'step_code', 'entity_type', 'entity_id', 'owner_id', 'plot_id', 'building_id', 'unit_id', 'contract_id', 'party_id', 'acquisition_id',
                                                  COALESCE(v_p.entity_type || '_id', 'entity_id')]);
    END IF;
    RETURN v_pl;
END
$$;

-- Automatik eines Schritts, aufgerufen von immo_process_complete_step vor dem Abschluss:
--   1. Hat der Schritt eine Prüfregel (rule_code), läuft die Rechtsprüfung nur dieser Regel für den Bezug; offene sperrende Befunde verhindern das Erledigen (IMMO_BLOCKED mit Liste).
--   2. Hat der Schritt eine Zielfunktion (target_function), wird sie aufgerufen, wenn sie in der Erlaubnisliste api_functions_immo steht und als (jsonb) existiert;
--      Eingabe {"manual": true} überspringt den Aufruf. Fehlt die Funktion, bleibt der Schritt manuell, der Hinweis steht im Ergebnis.
-- Ergebnis: {result: Ergänzung für das Schrittergebnis, notes: [Hinweise]}
CREATE OR REPLACE FUNCTION immo_process_step_automation(p_process_id bigint, p_step_code text, p_input jsonb DEFAULT NULL, p_employee integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_p processes_immo%ROWTYPE; v_s process_template_steps_immo%ROWTYPE; v_rule compliance_rules_immo%ROWTYPE;
    v_type text; v_id bigint; v_run jsonb; v_block jsonb; v_out jsonb := '{}'::jsonb; v_notes jsonb := '[]'::jsonb; v_manual boolean;
    v_fn text; v_res jsonb; v_pl jsonb; v_reg boolean;
BEGIN
    SELECT * INTO v_p FROM processes_immo WHERE id = p_process_id;
    SELECT s.* INTO v_s FROM process_step_instances_immo i JOIN process_template_steps_immo s ON s.id = i.template_step_id
     WHERE i.process_id = p_process_id AND i.code = p_step_code AND i.is_current;
    IF NOT FOUND OR (v_s.rule_code IS NULL AND v_s.target_function IS NULL) THEN RETURN '{}'::jsonb; END IF;
    v_manual := COALESCE(p_input ->> 'manual', 'false') = 'true';

    -- 1  Rechtsprüfung der genannten Regel
    IF v_s.rule_code IS NOT NULL THEN
        SELECT * INTO v_rule FROM compliance_rules_immo WHERE code = v_s.rule_code AND active;
        IF NOT FOUND THEN
            v_notes := v_notes || jsonb_build_array(jsonb_build_object('code', 'rule_inactive', 'text', 'Die Prüfregel ' || v_s.rule_code || ' ist nicht vorhanden oder nicht aktiv; Schritt manuell bestätigt', 'rule_code', v_s.rule_code));
        ELSE
            v_type := COALESCE(v_rule.applies_to_entity_type, v_p.entity_type);
            v_id := CASE WHEN v_type = v_p.entity_type THEN v_p.entity_id
                         WHEN v_type = 'contract' THEN v_p.contract_id WHEN v_type = 'unit' THEN v_p.unit_id WHEN v_type = 'building' THEN v_p.building_id
                         WHEN v_type = 'plot' THEN v_p.plot_id WHEN v_type = 'party' THEN v_p.party_id WHEN v_type = 'acquisition' THEN v_p.acquisition_id
                         WHEN v_type = 'owner' THEN v_p.owner_id END;
            IF v_id IS NULL THEN
                v_notes := v_notes || jsonb_build_array(jsonb_build_object('code', 'rule_no_subject', 'text', 'Für die Prüfregel ' || v_s.rule_code || ' ist im Vorgang kein Bezug (' || COALESCE(v_type, '?') || ') bekannt; manuell zu prüfen', 'rule_code', v_s.rule_code));
            ELSIF NOT immo_rule_function_exists(immo_rule_function_name(v_rule.code, v_rule.rule_function)) THEN
                v_notes := v_notes || jsonb_build_array(jsonb_build_object('code', 'rule_not_automatic', 'text', 'Die Prüfregel ' || v_s.rule_code || ' ist eine Checkliste ohne Regelfunktion; manuell bestätigt', 'rule_code', v_s.rule_code));
            ELSE
                v_run := immo_compliance_run(v_type, v_id, 'manual', jsonb_build_object('only_rules', jsonb_build_array(v_s.rule_code), 'process_id', p_process_id, 'step_code', p_step_code));
                SELECT COALESCE(jsonb_agg(jsonb_build_object('finding_id', f.id, 'rule_code', f.rule_code, 'severity_code', f.severity_code, 'message', f.message, 'legal_ref', f.legal_ref,
                                                             'consequence', f.consequence) ORDER BY f.id), '[]'::jsonb)
                  INTO v_block
                  FROM compliance_findings_immo f
                 WHERE f.entity_type = v_type AND f.entity_id = v_id AND f.rule_code = v_s.rule_code AND f.status_code = 'open' AND f.blocks_finalize;
                IF jsonb_array_length(v_block) > 0 THEN
                    PERFORM immo_raise('blocked', 'Der Schritt kann noch nicht erledigt werden: Die Rechtsprüfung hat Punkte gefunden, die zuerst behoben werden müssen',
                                       jsonb_build_object('step_code', p_step_code, 'rule_code', v_s.rule_code, 'findings', v_block, 'run_id', v_run ->> 'run_id'));
                END IF;
                v_out := v_out || jsonb_build_object('compliance', jsonb_build_object('rule_code', v_s.rule_code, 'run_id', (v_run ->> 'run_id')::bigint, 'counts', v_run -> 'counts'));
            END IF;
        END IF;
    END IF;

    -- 2  Zielfunktion über die Erlaubnisliste
    IF v_s.target_function IS NOT NULL THEN
        v_fn := v_s.target_function;
        -- Erlaubnisliste: freigegebene API-Funktionen, aber nie Verwaltungsfunktionen (Rollen, Einstellungen, Rechtsparameter, Löschung, Taktgeber, Demo: Mindestrolle admin)
        -- und nie die generische Schicht, in der die Tabelle erst aus der Nutzlast folgt; die Rechte des ausführenden Benutzers prüft die Funktion selbst
        v_reg := v_fn ~ '^immo_[a-z0-9_]+$'
                 AND EXISTS (SELECT 1 FROM api_functions_immo a WHERE a.function_name = v_fn AND a.active AND a.min_role_code IS DISTINCT FROM 'admin' AND a.function_name NOT LIKE 'immo\_api\_entity\_%')
                 AND to_regprocedure(v_fn || '(jsonb)') IS NOT NULL;
        IF v_manual THEN
            v_notes := v_notes || jsonb_build_array(jsonb_build_object('code', 'target_skipped', 'text', 'Zielfunktion ' || v_fn || ' bewusst nicht ausgeführt (manuell erledigt)', 'function', v_fn));
        ELSIF NOT v_reg THEN
            v_notes := v_notes || jsonb_build_array(jsonb_build_object('code', 'target_missing', 'text', 'Die Zielfunktion ' || v_fn || ' ist nicht freigegeben oder nicht vorhanden; der Schritt bleibt manuell', 'function', v_fn));
        ELSE
            v_pl := immo_process_target_payload(p_process_id, p_step_code, p_input);
            EXECUTE format('SELECT %I($1)', v_fn) INTO v_res USING v_pl;
            IF v_res IS NOT NULL AND jsonb_typeof(v_res) = 'object' AND v_res ->> 'ok' = 'false' THEN
                PERFORM immo_raise('process_target_failed', 'Der Schritt konnte nicht ausgeführt werden', jsonb_build_object('step_code', p_step_code, 'function', v_fn, 'response', v_res));
            END IF;
            v_out := v_out || jsonb_build_object('target_function', v_fn, 'target_result', v_res);
        END IF;
    END IF;
    IF jsonb_array_length(v_notes) > 0 THEN
        v_out := v_out || jsonb_build_object('notes', v_notes);
        UPDATE process_step_instances_immo SET note = (SELECT string_agg(n ->> 'text', ' / ') FROM jsonb_array_elements(v_notes) n)
         WHERE process_id = p_process_id AND code = p_step_code AND is_current;
    END IF;
    RETURN v_out;
END
$$;

COMMENT ON FUNCTION immo_process_target_payload(bigint, text, jsonb) IS 'Immo Vorgänge: Nutzlast der Zielfunktion eines Schritts aus Bezug, einfachen Kontextwerten, target_fields und Eingabe';
COMMENT ON FUNCTION immo_process_step_automation(bigint, text, jsonb, integer) IS 'Immo Vorgänge: Automatik beim Erledigen eines Schritts (Rechtsprüfung der Regel mit Sperre durch offene sperrende Befunde, Zielfunktion über die Erlaubnisliste; fehlende Funktion bleibt manuell mit Hinweis)';

-- ---------------------------------------------------------------------------
-- B  Verkauf: Wertermittlung und Übergangsabrechnung
-- ---------------------------------------------------------------------------

-- Umfang eines Verkaufs: aus dem Verkaufsprojekt (disposal_id) oder aus Haus, Einheit, Grundstück der Nutzlast (so liefert die Vorgangsmaschine den Bezug).
-- Ergebnis: {disposal_id, owner_id, building_ids, unit_ids, plot_ids, acquisition_id, target_price, minimum_price, handover_on}
CREATE OR REPLACE FUNCTION immo_p9b_disposal_scope(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    d disposal_projects_immo%ROWTYPE; v_did integer := immo_pj_int(p, 'disposal_id');
    v_b integer[] := ARRAY[]::integer[]; v_u integer[] := ARRAY[]::integer[]; v_pl integer[] := ARRAY[]::integer[]; v_acq integer := immo_pj_int(p, 'acquisition_id'); v_owner integer := immo_pj_int(p, 'owner_id');
    o record;
BEGIN
    IF v_did IS NOT NULL THEN
        SELECT * INTO d FROM disposal_projects_immo WHERE id = v_did;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Verkaufsprojekt nicht gefunden', jsonb_build_object('disposal_id', v_did)); END IF;
        FOR o IN SELECT * FROM disposal_objects_immo WHERE disposal_id = v_did LOOP
            IF o.building_id IS NOT NULL THEN v_b := v_b || o.building_id; END IF;
            IF o.unit_id IS NOT NULL THEN v_u := v_u || o.unit_id; END IF;
            IF o.plot_id IS NOT NULL THEN v_pl := v_pl || o.plot_id; END IF;
        END LOOP;
        v_owner := COALESCE(v_owner, d.owner_id);
        v_acq := COALESCE(v_acq, d.acquisition_id);
    ELSE
        IF immo_pj_int(p, 'building_id') IS NOT NULL THEN v_b := v_b || immo_pj_int(p, 'building_id'); END IF;
        IF immo_pj_int(p, 'unit_id') IS NOT NULL THEN v_u := v_u || immo_pj_int(p, 'unit_id'); END IF;
        IF immo_pj_int(p, 'plot_id') IS NOT NULL THEN v_pl := v_pl || immo_pj_int(p, 'plot_id'); END IF;
    END IF;
    IF cardinality(v_pl) > 0 THEN v_b := v_b || ARRAY(SELECT pb.building_id FROM plot_buildings_immo pb WHERE pb.plot_id = ANY (v_pl) AND (pb.valid_to IS NULL OR pb.valid_to >= CURRENT_DATE)); END IF;
    IF cardinality(v_b) = 0 AND cardinality(v_u) = 0 THEN
        PERFORM immo_raise('param', 'Es fehlt der Bezug des Verkaufs (Verkaufsprojekt, Haus, Einheit oder Grundstück)', jsonb_build_object('field', 'disposal_id,building_id,unit_id,plot_id'));
    END IF;
    SELECT COALESCE(array_agg(DISTINCT x), ARRAY[]::integer[]) INTO v_b FROM unnest(v_b || ARRAY(SELECT u.building_id FROM units_immo u WHERE u.id = ANY (v_u))) x;
    IF v_owner IS NULL THEN
        SELECT bo.owner_id INTO v_owner FROM building_owners_immo bo WHERE bo.building_id = ANY (v_b) AND bo.valid_from <= CURRENT_DATE AND (bo.valid_to IS NULL OR bo.valid_to >= CURRENT_DATE) ORDER BY bo.valid_from DESC LIMIT 1;
    END IF;
    IF v_acq IS NULL THEN
        SELECT a.id INTO v_acq FROM acquisitions_immo a JOIN acquisition_objects_immo ao ON ao.acquisition_id = a.id
         WHERE (ao.building_id = ANY (v_b) OR ao.unit_id = ANY (v_u)) AND a.disposed_acquisition_id IS NULL ORDER BY a.acquisition_date DESC NULLS LAST, a.id DESC LIMIT 1;
    END IF;
    RETURN jsonb_build_object('disposal_id', v_did, 'owner_id', v_owner, 'building_ids', to_jsonb(v_b), 'unit_ids', to_jsonb(v_u), 'plot_ids', to_jsonb(v_pl), 'acquisition_id', v_acq,
                              'target_price', d.target_price, 'minimum_price', d.minimum_price, 'handover_on', d.planned_handover_on);
END
$$;

-- Alle Einheiten des Verkaufsumfangs (Häuser samt Einheiten, einzeln genannte Einheiten)
CREATE OR REPLACE FUNCTION immo_p9b_scope_units(p_scope jsonb, p_on date) RETURNS integer[] LANGUAGE sql STABLE AS $$
    SELECT COALESCE(array_agg(DISTINCT u.id), ARRAY[]::integer[])
      FROM units_immo u
     WHERE u.valid_from <= p_on AND (u.valid_to IS NULL OR u.valid_to >= p_on)
       AND (u.building_id IN (SELECT jsonb_array_elements_text(p_scope -> 'building_ids')::integer)
            OR u.id IN (SELECT jsonb_array_elements_text(p_scope -> 'unit_ids')::integer))
$$;

-- Wertermittlung beim Verkauf, ausdrücklich unverbindlich und überschlägig. Alle Annahmen stammen aus Daten: Mieten aus den Verträgen, Zinssatz, Restnutzungsdauer
-- und Bodenwert aus der jüngsten Bewertung (valuations_immo) oder der Nutzlast, Bewirtschaftungskosten und Vergleichsfaktor aus Nutzlast oder Einstellung
-- (disposal_management_cost_pct, disposal_rent_multiple). Fehlt eine Angabe, entfällt das Verfahren und die Lücke steht unter missing.
-- Nutzlast: {disposal_id | building_id | unit_id | plot_id, on?, sale_price?, sale_date?, repay_on?, management_cost_pct?, rent_multiple?, cap_rate_pct?, remaining_life_years?, land_value?}
CREATE OR REPLACE FUNCTION immo_disposal_valuation(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_scope jsonb := immo_p9b_disposal_scope(p);
    v_on date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE);
    v_sale date := COALESCE(immo_pj_date(p, 'sale_date'), (v_scope ->> 'handover_on')::date, v_on);
    v_repay date := COALESCE(immo_pj_date(p, 'repay_on'), v_sale);
    v_units integer[] := immo_p9b_scope_units(v_scope, v_on);
    v_owner integer := (v_scope ->> 'owner_id')::integer;
    v_acq integer := (v_scope ->> 'acquisition_id')::integer;
    v_price numeric := COALESCE(immo_p3_num(p, 'sale_price'), (v_scope ->> 'target_price')::numeric);
    v_rent numeric; v_leases integer; v_vacant integer; v_total_units integer;
    v_val valuations_immo%ROWTYPE;
    v_cap numeric; v_life numeric; v_land numeric; v_mgmt numeric; v_mult numeric;
    v_q numeric; v_factor numeric; v_net numeric; v_land_int numeric; v_bld_net numeric; v_ertrag numeric; v_vergleich numeric;
    v_missing jsonb := '[]'::jsonb; v_methods jsonb := '[]'::jsonb; v_spec jsonb; v_loans jsonb := '[]'::jsonb; v_hints jsonb := '[]'::jsonb; v_offers jsonb;
    l record; v_lt loan_terms_immo%ROWTYPE; v_bal numeric; v_mr numeric; v_rtype text; v_left numeric; v_est numeric; v_total_vfe numeric := 0; v_total_bal numeric := 0;
    v_ap numeric;
BEGIN
    PERFORM immo_require(immo_current_employee(), 'masterdata.read', v_owner, (v_scope -> 'building_ids' ->> 0)::integer, NULL);
    -- Rohertrag: Nettokaltmieten der laufenden Verträge der Einheiten, auf das Jahr umgerechnet
    SELECT COALESCE(sum(i.amount * 12.0 / bi.months), 0), count(DISTINCT c.id)
      INTO v_rent, v_leases
      FROM contracts_immo c
      JOIN contract_objects_immo co ON co.contract_id = c.id AND co.unit_id = ANY (v_units) AND co.valid_from <= v_on AND (co.valid_to IS NULL OR co.valid_to >= v_on)
      JOIN contract_items_immo i ON i.contract_id = c.id AND NOT i.is_planned AND i.valid_from <= v_on AND (i.valid_to IS NULL OR i.valid_to >= v_on)
      JOIN contract_item_types_immo t ON t.code = i.item_type_code AND COALESCE(i.counts_as_net_cold_rent, t.is_net_cold_rent)
      JOIN billing_intervals_immo bi ON bi.code = i.interval_code AND bi.months IS NOT NULL
     WHERE c.valid_from <= v_on AND (c.valid_to IS NULL OR c.valid_to >= v_on);
    v_total_units := cardinality(v_units);
    SELECT count(*) INTO v_vacant FROM unnest(v_units) x WHERE immo_unit_status(x, v_on) = 'vacant';
    -- Bewertung und Annahmen aus Daten
    SELECT * INTO v_val FROM valuations_immo v
     WHERE v.building_id IN (SELECT jsonb_array_elements_text(v_scope -> 'building_ids')::integer) OR v.unit_id = ANY (v_units) OR v.plot_id IN (SELECT jsonb_array_elements_text(v_scope -> 'plot_ids')::integer)
     ORDER BY v.valuation_date DESC, v.id DESC LIMIT 1;
    v_cap := COALESCE(immo_p3_num(p, 'cap_rate_pct'), v_val.cap_rate_pct);
    v_life := COALESCE(immo_p3_num(p, 'remaining_life_years'), v_val.remaining_life_years);
    v_land := COALESCE(immo_p3_num(p, 'land_value'), v_val.land_value);
    v_mgmt := COALESCE(immo_p3_num(p, 'management_cost_pct'), (v_val.calc_input ->> 'management_cost_pct')::numeric, immo_setting_num('disposal_management_cost_pct', v_owner));
    v_mult := COALESCE(immo_p3_num(p, 'rent_multiple'), immo_setting_num('disposal_rent_multiple', v_owner));
    -- Ertragswertverfahren (vereinfacht): Reinertrag minus Bodenwertverzinsung, kapitalisiert mit dem Vervielfältiger, plus Bodenwert
    IF v_rent > 0 THEN
        IF v_cap IS NULL OR v_cap <= 0 THEN v_missing := v_missing || jsonb_build_array(jsonb_build_object('field', 'cap_rate_pct', 'text', 'Liegenschaftszinssatz fehlt (Bewertung oder Nutzlast)')); END IF;
        IF v_life IS NULL OR v_life <= 0 THEN v_missing := v_missing || jsonb_build_array(jsonb_build_object('field', 'remaining_life_years', 'text', 'Restnutzungsdauer fehlt (Bewertung oder Nutzlast)')); END IF;
        IF v_land IS NULL THEN v_missing := v_missing || jsonb_build_array(jsonb_build_object('field', 'land_value', 'text', 'Bodenwert fehlt (Bewertung oder Nutzlast)')); END IF;
        IF v_mgmt IS NULL THEN v_missing := v_missing || jsonb_build_array(jsonb_build_object('field', 'management_cost_pct', 'text', 'Bewirtschaftungskosten fehlen (Einstellung disposal_management_cost_pct oder Nutzlast)')); END IF;
        IF v_cap > 0 AND v_life > 0 AND v_land IS NOT NULL AND v_mgmt IS NOT NULL THEN
            v_q := 1 + v_cap / 100;
            v_factor := (power(v_q, v_life) - 1) / (power(v_q, v_life) * (v_q - 1));
            v_net := v_rent * (1 - v_mgmt / 100);
            v_land_int := v_land * v_cap / 100;
            v_bld_net := v_net - v_land_int;
            v_ertrag := round(GREATEST(v_bld_net, 0) * v_factor + v_land, 2);
            v_methods := v_methods || jsonb_build_array(jsonb_build_object('method', 'income_approach', 'name', 'Ertragswert (vereinfacht)', 'value', v_ertrag,
                'calculation', jsonb_build_object('gross_annual_rent', round(v_rent, 2), 'management_cost_pct', v_mgmt, 'net_income', round(v_net, 2), 'land_value', v_land, 'cap_rate_pct', v_cap,
                    'land_interest', round(v_land_int, 2), 'building_net_income', round(v_bld_net, 2), 'remaining_life_years', v_life, 'multiplier', round(v_factor, 4)),
                'formula', 'Ertragswert = (Rohertrag x (1 - Bewirtschaftungskosten) - Bodenwert x Zinssatz) x Vervielfältiger + Bodenwert; Vervielfältiger = (q^n - 1) / (q^n x (q - 1)), q = 1 + Zinssatz'));
        END IF;
        IF v_mult IS NULL THEN
            v_missing := v_missing || jsonb_build_array(jsonb_build_object('field', 'rent_multiple', 'text', 'Vergleichsfaktor fehlt (Einstellung disposal_rent_multiple oder Nutzlast)'));
        ELSE
            v_vergleich := round(v_rent * v_mult, 2);
            v_methods := v_methods || jsonb_build_array(jsonb_build_object('method', 'rent_multiple', 'name', 'Vergleichsfaktor (Vielfaches der Jahresnettokaltmiete)', 'value', v_vergleich,
                'calculation', jsonb_build_object('gross_annual_rent', round(v_rent, 2), 'multiple', v_mult), 'formula', 'Wert = Jahresnettokaltmiete x Vergleichsfaktor'));
        END IF;
    ELSE
        v_missing := v_missing || jsonb_build_array(jsonb_build_object('field', 'rent', 'text', 'Keine laufende Nettokaltmiete im Umfang gefunden; ohne Mieten entfallen beide Ertragsverfahren'));
    END IF;
    IF v_val.id IS NOT NULL THEN
        v_methods := v_methods || jsonb_build_array(jsonb_build_object('method', 'last_valuation', 'name', 'Jüngste hinterlegte Bewertung', 'value', v_val.value, 'valuation_id', v_val.id, 'valuation_date', v_val.valuation_date));
    END IF;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('offer_id', o.id, 'offered_on', o.offered_on, 'amount', o.amount, 'status_code', o.status_code) ORDER BY o.offered_on DESC), '[]'::jsonb) INTO v_offers
      FROM disposal_offers_immo o WHERE o.disposal_id = (v_scope ->> 'disposal_id')::integer;
    -- Spekulationsfrist (§ 23 EStG) über die vorhandene Prüfung
    IF v_acq IS NOT NULL THEN
        v_spec := immo_speculation_check(v_acq, v_sale, v_price);
    ELSE
        v_hints := v_hints || jsonb_build_array(jsonb_build_object('code', 'NO_ACQUISITION', 'text', 'Kein Erwerb zum Objekt hinterlegt: die Spekulationsfrist kann nicht geprüft werden'));
    END IF;
    -- Vorfälligkeitsentschädigung: Darlehen mit Objektanteil im Verkaufsumfang, vereinfachter Zinsmargenschaden (unverbindlich, ohne Abzinsung und Bankabzüge)
    FOR l IN SELECT DISTINCT s.loan_id FROM loan_object_shares_immo s
              WHERE (s.building_id IN (SELECT jsonb_array_elements_text(v_scope -> 'building_ids')::integer) OR s.unit_id = ANY (v_units) OR s.plot_id IN (SELECT jsonb_array_elements_text(v_scope -> 'plot_ids')::integer))
                AND s.valid_from <= v_repay AND (s.valid_to IS NULL OR s.valid_to >= v_repay) ORDER BY 1 LOOP
        v_bal := COALESCE((immo_loan_balance(l.loan_id, v_repay) ->> 'balance')::numeric, 0);
        CONTINUE WHEN v_bal <= 0.005;
        v_lt := immo_p4_loan_term(l.loan_id, v_repay);
        v_est := NULL; v_mr := NULL; v_rtype := NULL;
        IF v_lt.id IS NOT NULL AND v_lt.fixed_rate_until IS NOT NULL AND v_lt.fixed_rate_until > v_repay AND NOT COALESCE(v_lt.is_variable_rate, false) THEN
            v_left := (v_lt.fixed_rate_until - v_repay) / 365.25;
            SELECT code INTO v_rtype FROM market_rate_types_immo WHERE active AND term_years IS NOT NULL ORDER BY abs(term_years - GREATEST(v_left, 1)), sort LIMIT 1;
            SELECT value INTO v_mr FROM market_rates_immo WHERE rate_type_code = v_rtype AND rate_date <= v_repay ORDER BY rate_date DESC LIMIT 1;
            IF v_mr IS NOT NULL THEN v_est := round(GREATEST(v_lt.rate_nominal - v_mr, 0) / 100 * v_bal * v_left, 2); v_total_vfe := v_total_vfe + v_est; END IF;
        END IF;
        v_total_bal := v_total_bal + v_bal;
        v_loans := v_loans || jsonb_build_array(jsonb_build_object('loan_id', l.loan_id, 'balance', v_bal, 'rate_nominal', v_lt.rate_nominal, 'fixed_rate_until', v_lt.fixed_rate_until,
            'is_variable_rate', COALESCE(v_lt.is_variable_rate, false), 'market_rate_pct', v_mr, 'market_rate_type', v_rtype, 'prepayment_penalty_estimate', v_est,
            'special_termination_hint', CASE WHEN COALESCE(v_lt.is_variable_rate, false) THEN 'variabler Zins: jederzeit mit Frist kündbar, keine Vorfälligkeitsentschädigung' END,
            'estimate_note', CASE WHEN v_est IS NULL AND v_lt.fixed_rate_until > v_repay THEN 'Kein Marktzins in der Zeitreihe: Schätzung entfällt' WHEN v_est IS NULL THEN 'Zinsbindung abgelaufen oder variabel: voraussichtlich keine Entschädigung' END));
    END LOOP;
    -- Steuer-Hinweise (ohne Rechenwerte, soweit der Rechtsparameter fehlt)
    v_hints := v_hints || jsonb_build_array(
        jsonb_build_object('code', 'TAX-SPECULATION', 'text', 'Veräußerungsgewinn innerhalb der Spekulationsfrist ist einkommensteuerpflichtig, außer bei Selbstnutzung', 'legal_ref', '§ 23 Abs. 1 Nr. 1 EStG'),
        jsonb_build_object('code', 'TAX-6B', 'text', 'Eine Rücklage nach § 6b EStG kommt nur für Betriebsvermögen in Betracht; für die Reinvestition gilt eine Frist', 'legal_ref', '§ 6b EStG'),
        jsonb_build_object('code', 'TAX-15A-UST', 'text', 'Bei umsatzsteuerpflichtiger Vermietung (Option) ist eine Vorsteuerberichtigung für den Berichtigungszeitraum zu prüfen; der Verkauf ist nach § 4 Nr. 9a UStG umsatzsteuerfrei, eine Option nach § 9 UStG ist im Kaufvertrag zu regeln', 'legal_ref', '§ 15a UStG, § 4 Nr. 9a UStG, § 9 UStG'),
        jsonb_build_object('code', 'TAX-ANLAGE-V', 'text', 'Im Jahr des Verkaufs ist die Anlage V bis zum Übergang zu erstellen; die Abschreibung endet zeitanteilig', 'legal_ref', '§ 21 EStG'));
    BEGIN
        v_ap := immo_p4_pnum('tax.15a_years', v_sale, v_owner);
    EXCEPTION WHEN OTHERS THEN v_ap := NULL;
    END;
    IF v_ap IS NULL THEN
        v_missing := v_missing || jsonb_build_array(jsonb_build_object('field', 'tax.15a_years', 'code', 'IMMO_LEGAL_PARAM_MISSING', 'text', 'Berichtigungszeitraum § 15a UStG ist nicht als Rechtsparameter gepflegt; es wird nichts angenommen'));
    END IF;
    RETURN immo_ok(jsonb_build_object('binding', false, 'disclaimer', 'Überschlägige Wertermittlung ohne Verbindlichkeit; ersetzt kein Gutachten und keine Steuerberatung',
        'scope', v_scope, 'as_of', v_on, 'sale_date', v_sale,
        'rent', jsonb_build_object('annual_net_cold_rent', round(v_rent, 2), 'leases', v_leases, 'units', v_total_units, 'vacant_units', v_vacant),
        'sale_price', v_price, 'methods', v_methods, 'missing', v_missing, 'offers', v_offers, 'speculation', v_spec,
        'loans', jsonb_build_object('items', v_loans, 'total_balance', round(v_total_bal, 2), 'total_prepayment_penalty_estimate', round(v_total_vfe, 2), 'repay_on', v_repay,
                                    'note', 'Vereinfachter Zinsmargenschaden ohne Abzinsung und Bankabzüge; verbindlich ist nur die Berechnung der Bank'),
        'tax_hints', v_hints,
        'net_proceeds_estimate', CASE WHEN v_price IS NULL THEN NULL ELSE round(v_price - v_total_bal - v_total_vfe, 2) END));
END
$$;

COMMENT ON FUNCTION immo_p9b_disposal_scope(jsonb) IS 'Immo Verkauf: Umfang eines Verkaufs aus Verkaufsprojekt oder Haus, Einheit, Grundstück (mit Eigentümer, Erwerb, Zielpreis, Übergabetermin)';
COMMENT ON FUNCTION immo_p9b_scope_units(jsonb, date) IS 'Immo Verkauf: alle Einheiten des Verkaufsumfangs zum Stichtag';
COMMENT ON FUNCTION immo_disposal_valuation(jsonb) IS 'Immo Verkauf: überschlägige, ausdrücklich unverbindliche Wertermittlung (Ertragswert, Vergleichsfaktor, jüngste Bewertung) aus Daten, Spekulationsfrist über immo_speculation_check, Vorfälligkeitsschätzung über die Darlehensdaten, Steuer-Hinweise; fehlende Annahmen stehen unter missing';

-- Übergangsabrechnung beim Verkauf (Übergang von Nutzen und Lasten): Abgrenzung der Mieten und Vorauszahlungen im Übergangsmonat, Kautionen mit Übergabe an den Erwerber
-- (§ 566a BGB), Zwischenablesung an allen Messstellen, offene Posten, nicht abgeschlossene Abrechnungen und - bei apply - Abschluss der Stammdaten (valid_to) mit
-- Übergabeprotokoll in management_transfers_immo. Ohne apply nur Vorschau, es wird nichts geschrieben.
-- Nutzlast: {disposal_id | building_id | unit_id | plot_id, transfer_on?, apply?, new_owner_party_id?, open_items_to? ('seller' Standard | 'buyer'), readings?: [{meter_point_id, value}]}
CREATE OR REPLACE FUNCTION immo_disposal_final_settlement(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_scope jsonb := immo_p9b_disposal_scope(p);
    v_on date := COALESCE(immo_pj_date(p, 'transfer_on'), (v_scope ->> 'handover_on')::date);
    v_apply boolean := COALESCE(immo_pj_bool(p, 'apply', false), false);
    v_buyer integer := immo_pj_int(p, 'new_owner_party_id');
    v_open_to text := COALESCE(immo_pj_text(p, 'open_items_to'), 'seller');
    v_owner integer := (v_scope ->> 'owner_id')::integer;
    v_units integer[];
    v_blds integer[] := ARRAY(SELECT jsonb_array_elements_text(v_scope -> 'building_ids')::integer);
    v_plots integer[] := ARRAY(SELECT jsonb_array_elements_text(v_scope -> 'plot_ids')::integer);
    v_prorate jsonb := '[]'::jsonb; v_dep jsonb := '[]'::jsonb; v_read jsonb := '[]'::jsonb; v_open jsonb := '[]'::jsonb; v_set jsonb := '[]'::jsonb;
    v_applied jsonb := '{}'::jsonb; v_warn jsonb := '[]'::jsonb;
    v_ms date; v_days integer; v_before integer;
    c record; d record; mp record; rd jsonb; v_st jsonb; v_bal numeric; v_dep_total numeric := 0; v_open_total numeric := 0; v_n integer; v_tr integer; v_cnt integer;
    v_res jsonb; v_closed integer := 0;
BEGIN
    IF v_on IS NULL THEN PERFORM immo_raise('param', 'Der Übergangsstichtag fehlt (transfer_on oder geplanter Übergabetermin des Verkaufsprojekts)', jsonb_build_object('field', 'transfer_on')); END IF;
    PERFORM immo_require(immo_current_employee(), CASE WHEN v_apply THEN 'disposal.write' ELSE 'masterdata.read' END, v_owner, v_blds[1], NULL);
    v_units := immo_p9b_scope_units(v_scope, v_on);
    v_ms := date_trunc('month', v_on)::date;
    v_days := ((v_ms + interval '1 month')::date - v_ms);
    v_before := v_on - v_ms;   -- Tage des Übergangsmonats vor dem Stichtag (Verkäufer); der Stichtag selbst gehört dem Erwerber

    -- 1  Abgrenzung der Miete und Vorauszahlungen im Übergangsmonat je Vertrag und Position
    SELECT COALESCE(jsonb_agg(x ORDER BY x ->> 'contract_id', x ->> 'item_id'), '[]'::jsonb) INTO v_prorate FROM (
        SELECT jsonb_build_object('contract_id', c2.id, 'item_id', i.id, 'item_type_code', i.item_type_code, 'label', COALESCE(i.label, t.name), 'monthly_amount', i.amount,
                   'seller_amount', round(i.amount * v_before / v_days, 2), 'buyer_amount', i.amount - round(i.amount * v_before / v_days, 2),
                   'days_seller', v_before, 'days_buyer', v_days - v_before, 'days_in_month', v_days) AS x
          FROM contracts_immo c2
          JOIN contract_objects_immo co ON co.contract_id = c2.id AND co.unit_id = ANY (v_units) AND co.valid_from <= v_on AND (co.valid_to IS NULL OR co.valid_to >= v_on)
          JOIN contract_items_immo i ON i.contract_id = c2.id AND NOT i.is_planned AND i.valid_from <= v_on AND (i.valid_to IS NULL OR i.valid_to >= v_on)
          JOIN contract_item_types_immo t ON t.code = i.item_type_code AND (COALESCE(i.counts_as_net_cold_rent, t.is_net_cold_rent) OR t.is_prepayment OR t.is_flat_rate)
          JOIN billing_intervals_immo bi ON bi.code = i.interval_code AND bi.months = 1
         WHERE c2.valid_from <= v_on AND (c2.valid_to IS NULL OR c2.valid_to >= v_on)) q;

    -- 2  Kautionen: Bestand zum Stichtag, Übergabe an den Erwerber (§ 566a BGB)
    FOR d IN SELECT dp.id, dp.contract_id, dp.deposit_kind_code, dp.status_code FROM deposits_immo dp
              WHERE dp.contract_id IN (SELECT co.contract_id FROM contract_objects_immo co WHERE co.unit_id = ANY (v_units) AND co.valid_from <= v_on AND (co.valid_to IS NULL OR co.valid_to >= v_on))
              ORDER BY dp.id LOOP
        v_st := immo_deposit_status(d.id, v_on);
        v_bal := COALESCE((v_st ->> 'balance')::numeric, 0);
        v_dep_total := v_dep_total + v_bal;
        v_dep := v_dep || jsonb_build_array(jsonb_build_object('deposit_id', d.id, 'contract_id', d.contract_id, 'deposit_kind_code', d.deposit_kind_code, 'status_code', d.status_code,
            'balance', v_bal, 'interest', v_st -> 'interest', 'to_hand_over', v_bal, 'legal_ref', '§ 566a BGB',
            'hint', CASE WHEN d.deposit_kind_code <> 'cash' THEN 'Bürgschaft oder andere Sicherheit: Übergang und Mitteilung an den Bürgen prüfen' WHEN v_bal <= 0 THEN 'Kein Bestand zur Übergabe' ELSE 'Bestand samt Zinsen an den Erwerber auszahlen oder übertragen; der Erwerber haftet dem Mieter, der Verkäufer bleibt bei Nichtauszahlung mithaftend' END));
    END LOOP;

    -- 3  Zwischenablesung: Messstellen des Umfangs mit letztem Stand
    FOR mp IN SELECT m.id, m.name, m.medium_code, m.unit_code,
                     (SELECT r.reading_date FROM meter_readings_immo r WHERE r.meter_point_id = m.id AND r.reading_date <= v_on ORDER BY r.reading_date DESC, r.id DESC LIMIT 1) AS last_date,
                     (SELECT r.value FROM meter_readings_immo r WHERE r.meter_point_id = m.id AND r.reading_date <= v_on ORDER BY r.reading_date DESC, r.id DESC LIMIT 1) AS last_value,
                     (SELECT r.reading_date FROM meter_readings_immo r WHERE r.meter_point_id = m.id AND r.reading_date = v_on AND r.reading_kind_code = 'key_date' LIMIT 1) AS key_date_done
                FROM meter_points_immo m
               WHERE m.point_kind_code <> 'virtual' AND m.valid_from <= v_on AND (m.valid_to IS NULL OR m.valid_to >= v_on)
                 AND (m.building_id = ANY (v_blds) OR m.unit_id = ANY (v_units) OR m.plot_id = ANY (v_plots)) ORDER BY m.id LOOP
        v_read := v_read || jsonb_build_array(jsonb_build_object('meter_point_id', mp.id, 'name', mp.name, 'medium_code', mp.medium_code, 'unit_code', mp.unit_code,
            'last_reading_date', mp.last_date, 'last_value', mp.last_value, 'key_date_reading_done', mp.key_date_done IS NOT NULL, 'reading_kind_code', 'key_date'));
    END LOOP;

    -- 4  offene Posten bis zum Stichtag (Sollstellungen der Verträge im Umfang)
    SELECT COALESCE(jsonb_agg(jsonb_build_object('contract_id', g.contract_id, 'open', round(g.open, 2), 'oldest_due', g.oldest, 'charges', g.n) ORDER BY g.contract_id), '[]'::jsonb), COALESCE(sum(g.open), 0)
      INTO v_open, v_open_total
      FROM (SELECT ch.contract_id, sum(ch.gross_amount - COALESCE(ch.allocated_amount, 0)) AS open, min(ch.due_date) AS oldest, count(*) AS n
              FROM charges_immo ch JOIN charge_statuses_immo st ON st.code = ch.status_code
             WHERE ch.cancelled_at IS NULL AND st.counts_as_receivable AND ch.direction_code = 'income' AND ch.due_date <= v_on AND ch.gross_amount - COALESCE(ch.allocated_amount, 0) > 0
               AND ch.contract_id IN (SELECT co.contract_id FROM contract_objects_immo co WHERE co.unit_id = ANY (v_units))
             GROUP BY ch.contract_id) g;

    -- 5  noch nicht festgeschriebene Abrechnungen mit Zeitraum bis zum Stichtag
    SELECT COALESCE(jsonb_agg(jsonb_build_object('settlement_id', s.id, 'period_from', s.period_from, 'period_to', s.period_to, 'status_code', s.status_code) ORDER BY s.period_from), '[]'::jsonb) INTO v_set
      FROM settlements_immo s JOIN settlement_statuses_immo st ON st.code = s.status_code
     WHERE s.owner_id = v_owner AND s.period_from <= v_on AND NOT st.is_final AND st.is_active_version AND s.status_code <> 'cancelled';
    IF jsonb_array_length(v_set) > 0 THEN
        v_warn := v_warn || jsonb_build_array(jsonb_build_object('code', 'SETTLEMENTS-OPEN', 'text', 'Abrechnungen für Zeiträume bis zum Übergang sind nicht festgeschrieben; wer sie erstellt, regelt der Kaufvertrag (der Verkäufer bleibt gegenüber dem Mieter für die Zeit seines Eigentums verantwortlich, die Abrechnungsfrist läuft weiter)', 'legal_ref', '§ 556 Abs. 3 BGB, § 566 BGB'));
    END IF;
    IF jsonb_array_length(v_read) > 0 AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_read) r WHERE (r ->> 'key_date_reading_done')::boolean) AND NOT jsonb_exists(p, 'readings') THEN
        v_warn := v_warn || jsonb_build_array(jsonb_build_object('code', 'READINGS-DUE', 'text', 'Zum Übergangsstichtag liegt noch keine Zwischenablesung vor', 'legal_ref', '§ 9b HeizkostenV'));
    END IF;

    -- 6  Ausführen: Zwischenablesungen, Kautionsübergabe, Stammdaten abschließen, Übergabeprotokoll
    IF v_apply THEN
        IF v_buyer IS NULL THEN PERFORM immo_raise('param', 'Für das Ausführen fehlt der Erwerber (new_owner_party_id)', jsonb_build_object('field', 'new_owner_party_id')); END IF;
        -- Zwischenablesung
        v_n := 0;
        IF jsonb_typeof(p -> 'readings') = 'array' THEN
            FOR rd IN SELECT value FROM jsonb_array_elements(p -> 'readings') LOOP
                v_res := immo_save_reading(jsonb_build_object('meter_point_id', rd -> 'meter_point_id', 'reading_date', v_on, 'value', rd -> 'value', 'reading_kind_code', 'key_date', 'source_code', 'manual', 'note', 'Zwischenablesung beim Verkauf'));
                v_n := v_n + 1;
            END LOOP;
        END IF;
        v_applied := v_applied || jsonb_build_object('readings_saved', v_n);
        -- Kautionen: Umbuchung (ohne Wirkung auf den Bestand, Vorzeichen null) mit Vermerk, Status abgeschlossen
        v_n := 0;
        FOR d IN SELECT x ->> 'deposit_id' AS id, (x ->> 'to_hand_over')::numeric AS amt FROM jsonb_array_elements(v_dep) x WHERE (x ->> 'to_hand_over')::numeric > 0 LOOP
            PERFORM immo_deposit_book(jsonb_build_object('deposit_id', d.id::integer, 'transaction_kind_code', 'transfer', 'amount', d.amt, 'booked_on', v_on, 'party_id', v_buyer, 'reason', 'Übergabe an den Erwerber nach § 566a BGB'));
            UPDATE deposits_immo SET status_code = 'closed', valid_to = LEAST(COALESCE(valid_to, v_on - 1), GREATEST(valid_from, v_on - 1)), updated_at = now(),
                   extra = COALESCE(extra, '{}'::jsonb) || jsonb_build_object('handed_over_to_party_id', v_buyer, 'handed_over_on', v_on, 'handed_over_amount', d.amt)
             WHERE id = d.id::integer;
            v_n := v_n + 1;
        END LOOP;
        v_applied := v_applied || jsonb_build_object('deposits_handed_over', v_n);
        -- Übergabeprotokoll
        INSERT INTO management_transfers_immo (owner_id, direction_code, effective_on, counterparty_party_id, status_code, process_id, note, extra)
        VALUES (v_owner, 'out', v_on, v_buyer, 'planned', immo_pj_bigint(p, 'process_id'), 'Verkauf: Übergang von Nutzen und Lasten', jsonb_build_object('source', 'disposal_final_settlement', 'open_items_to', v_open_to))
        RETURNING id INTO v_tr;
        INSERT INTO management_transfer_items_immo (transfer_id, item_kind_code, note)
        SELECT v_tr, k.code, CASE k.code WHEN 'lease_contracts' THEN jsonb_array_length(v_prorate) || ' Positionen abgegrenzt' WHEN 'deposits' THEN jsonb_array_length(v_dep) || ' Kautionen'
                                          WHEN 'open_items' THEN round(v_open_total, 2) || ' EUR offen, Übernahme: ' || v_open_to WHEN 'meter_readings' THEN jsonb_array_length(v_read) || ' Messstellen'
                                          WHEN 'settlements' THEN jsonb_array_length(v_set) || ' offene Abrechnungen' END
          FROM transfer_item_kinds_immo k WHERE k.active AND k.code IN ('lease_contracts', 'deposits', 'open_items', 'meter_readings', 'settlements');
        v_applied := v_applied || jsonb_build_object('management_transfer_id', v_tr);
        -- Stammdaten abschließen: Eigentum, Darlehensanteile, Vertragsgegenstände und Verträge enden am Tag vor dem Übergang
        UPDATE ownerships_immo SET valid_to = GREATEST(valid_from, v_on - 1), updated_at = now()
         WHERE (valid_to IS NULL OR valid_to >= v_on) AND valid_from < v_on AND (building_id = ANY (v_blds) OR unit_id = ANY (v_units) OR plot_id = ANY (v_plots));
        GET DIAGNOSTICS v_cnt = ROW_COUNT; v_closed := v_closed + v_cnt;
        UPDATE loan_object_shares_immo SET valid_to = GREATEST(valid_from, v_on - 1), updated_at = now()
         WHERE (valid_to IS NULL OR valid_to >= v_on) AND valid_from < v_on AND (building_id = ANY (v_blds) OR unit_id = ANY (v_units) OR plot_id = ANY (v_plots));
        GET DIAGNOSTICS v_cnt = ROW_COUNT; v_closed := v_closed + v_cnt;
        UPDATE contract_objects_immo SET valid_to = GREATEST(valid_from, v_on - 1), updated_at = now()
         WHERE (valid_to IS NULL OR valid_to >= v_on) AND valid_from < v_on AND unit_id = ANY (v_units);
        GET DIAGNOSTICS v_cnt = ROW_COUNT; v_closed := v_closed + v_cnt;
        UPDATE contracts_immo SET valid_to = GREATEST(valid_from, v_on - 1), updated_at = now(),
               extra = COALESCE(extra, '{}'::jsonb) || jsonb_build_object('transferred_to_party_id', v_buyer, 'transferred_on', v_on)
         WHERE (valid_to IS NULL OR valid_to >= v_on) AND valid_from < v_on
           AND id IN (SELECT co.contract_id FROM contract_objects_immo co WHERE co.unit_id = ANY (v_units))
           AND NOT EXISTS (SELECT 1 FROM contract_objects_immo co2 WHERE co2.contract_id = contracts_immo.id AND (co2.valid_to IS NULL OR co2.valid_to >= v_on) AND (co2.unit_id IS NULL OR NOT (co2.unit_id = ANY (v_units))));
        GET DIAGNOSTICS v_cnt = ROW_COUNT; v_closed := v_closed + v_cnt;
        v_applied := v_applied || jsonb_build_object('master_data_closed', v_closed, 'valid_to', v_on - 1);
        -- Kennzeichen am Verkaufsprojekt
        IF (v_scope ->> 'disposal_id') IS NOT NULL THEN
            UPDATE disposal_projects_immo SET extra = COALESCE(extra, '{}'::jsonb) || jsonb_build_object('final_settlement_on', v_on, 'final_settlement_at', now()), updated_at = now() WHERE id = (v_scope ->> 'disposal_id')::integer;
        END IF;
        PERFORM immo_audit_event('disposal_final_settlement', 'owner', v_owner, 'Übergangsabrechnung beim Verkauf ausgeführt', jsonb_build_object('transfer_on', v_on, 'buyer_party_id', v_buyer, 'applied', v_applied));
    END IF;

    RETURN immo_ok(jsonb_build_object('scope', v_scope, 'transfer_on', v_on, 'applied', v_apply,
        'proration', jsonb_build_object('month_start', v_ms, 'days_in_month', v_days, 'days_seller', v_before, 'days_buyer', v_days - v_before, 'items', v_prorate,
            'rule', 'Nutzen und Lasten gehen am Übergangsstichtag über; Tage vor dem Stichtag stehen dem Verkäufer zu'),
        'deposits', jsonb_build_object('items', v_dep, 'total', round(v_dep_total, 2), 'legal_ref', '§ 566a BGB'),
        'readings', jsonb_build_object('items', v_read, 'reading_kind_code', 'key_date'),
        'open_items', jsonb_build_object('items', v_open, 'total', round(v_open_total, 2), 'to', v_open_to),
        'open_settlements', v_set, 'warnings', v_warn, 'result', v_applied));
END
$$;

COMMENT ON FUNCTION immo_disposal_final_settlement(jsonb) IS 'Immo Verkauf: Übergangsabrechnung zum Stichtag (Abgrenzung Mieten und Vorauszahlungen, Kautionsübergabe § 566a BGB, Zwischenablesung, offene Posten, offene Abrechnungen); mit apply werden Zwischenablesungen und Kautionsübergabe gebucht, Stammdaten per valid_to abgeschlossen und ein Übergabeprotokoll angelegt';

-- ---------------------------------------------------------------------------
-- C  Empfehlungsauslöser, die in p4a noch fehlten (Schwellen aus recommendation_rules_immo.params, Einstellungen oder Rechtsparametern)
-- ---------------------------------------------------------------------------

-- Parameter einer Empfehlungsregel: params der Regel, sonst die Einstellung rec_<regel>_<schlüssel>; sonst NULL (nichts wird angenommen)
CREATE OR REPLACE FUNCTION immo_p9b_rule_param(p_rule text, p_key text) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT COALESCE((SELECT r.params ->> p_key FROM recommendation_rules_immo r WHERE r.code = p_rule AND r.active ORDER BY r.valid_from DESC LIMIT 1),
                    immo_setting('rec_' || p_rule || '_' || p_key))
$$;

-- Wohnfläche eines Hauses (Summe der gültigen Flächenwerte living_area der Einheiten)
CREATE OR REPLACE FUNCTION immo_p9b_building_area(p_building_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT COALESCE(SUM(m.value), 0) FROM unit_metrics_immo m JOIN units_immo u ON u.id = m.unit_id
     WHERE u.building_id = p_building_id AND m.metric_type_code = 'living_area' AND m.valid_from <= p_on AND (m.valid_to IS NULL OR m.valid_to >= p_on)
$$;

-- Variables Darlehen: Festzins prüfen (§ 489 Abs. 2 BGB: Kündigung eines Darlehens mit veränderlichem Zinssatz jederzeit mit Frist)
CREATE OR REPLACE FUNCTION immo_rule_loan_variable_review(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE l record; v_out jsonb := '[]'::jsonb; v_bal numeric; v_mr numeric; v_mrt text; v_notice numeric;
BEGIN
    BEGIN v_notice := immo_p4_pnum('loan.variable_notice_months', CURRENT_DATE, p_owner_id); EXCEPTION WHEN OTHERS THEN v_notice := NULL; END;
    SELECT m.rate_type_code, m.value INTO v_mrt, v_mr FROM market_rates_immo m JOIN market_rate_types_immo t ON t.code = m.rate_type_code AND t.term_years IS NOT NULL
     ORDER BY t.term_years DESC, m.rate_date DESC LIMIT 1;
    FOR l IN SELECT c.id, c.title, t.rate_nominal FROM loans_immo ln JOIN contracts_immo c ON c.id = ln.contract_id JOIN LATERAL immo_p4_loan_term(c.id, CURRENT_DATE) t ON t.id IS NOT NULL
              WHERE c.contract_type_code = 'loan_in' AND (p_owner_id IS NULL OR c.owner_id = p_owner_id) AND COALESCE(t.is_variable_rate, false) AND (c.valid_to IS NULL OR c.valid_to >= CURRENT_DATE) LOOP
        v_bal := COALESCE((immo_loan_balance(l.id, CURRENT_DATE) ->> 'balance')::numeric, 0);
        CONTINUE WHEN v_bal <= 0.005;
        v_out := v_out || jsonb_build_object('entity_type', 'contract', 'entity_id', l.id, 'bucket', 'y' || EXTRACT(year FROM CURRENT_DATE)::integer, 'amount', v_bal,
            'title', 'Variables Darlehen, Festzins prüfen: ' || COALESCE(l.title, 'Darlehen'),
            'saving_per_year', CASE WHEN v_mr IS NOT NULL AND l.rate_nominal > v_mr THEN round(v_bal * (l.rate_nominal - v_mr) / 100, 2) END,
            'text_params', jsonb_build_object('rate', l.rate_nominal, 'market', v_mr, 'balance', v_bal),
            'evidence', jsonb_build_object('source', 'loan_terms_immo.is_variable_rate', 'legal_ref', '§ 489 Abs. 2 BGB', 'rate_nominal', l.rate_nominal, 'balance', v_bal,
                'market_rate_pct', v_mr, 'market_rate_type', v_mrt, 'notice_months', v_notice,
                'calculation', 'mögliche Ersparnis je Jahr = Restschuld x (Sollzins - Marktzins längster Laufzeit) / 100, nur wenn der Sollzins über dem Marktzins liegt'));
    END LOOP;
    RETURN v_out;
END $$;

-- Verbilligte Vermietung (§ 21 Abs. 2 EStG): Miete unter den Schwellen der ortsüblichen Miete (Schwellen aus den Rechtsparametern über immo_own_use_rent_check)
CREATE OR REPLACE FUNCTION immo_rule_own_use_low_rent(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE c record; r jsonb; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR c IN SELECT ct.id, ct.title FROM contracts_immo ct JOIN leases_immo ls ON ls.contract_id = ct.id
              WHERE (p_owner_id IS NULL OR ct.owner_id = p_owner_id) AND ct.status_code = 'active' AND ct.valid_from <= CURRENT_DATE AND (ct.valid_to IS NULL OR ct.valid_to >= CURRENT_DATE) LOOP
        BEGIN
            r := immo_own_use_rent_check(c.id, CURRENT_DATE);
        EXCEPTION WHEN OTHERS THEN CONTINUE;
        END;
        CONTINUE WHEN r ->> 'class' IS NULL OR r ->> 'class' = 'full';
        v_out := v_out || jsonb_build_object('entity_type', 'contract', 'entity_id', c.id, 'bucket', 'y' || EXTRACT(year FROM CURRENT_DATE)::integer, 'amount', (r ->> 'market_rent_total')::numeric - (r ->> 'rent_total')::numeric,
            'title', 'Verbilligte Vermietung prüfen: ' || COALESCE(c.title, 'Vertrag'), 'needs_professional_advice', true,
            'text_params', jsonb_build_object('ratio_pct', r -> 'ratio_pct', 'class', r ->> 'class', 'full_pct', r -> 'full_pct', 'split_pct', r -> 'split_pct'),
            'evidence', jsonb_build_object('source', 'immo_own_use_rent_check', 'legal_ref', '§ 21 Abs. 2 EStG', 'rent_total', r -> 'rent_total', 'market_rent_total', r -> 'market_rent_total', 'ratio_pct', r -> 'ratio_pct',
                'full_pct', r -> 'full_pct', 'split_pct', r -> 'split_pct', 'deductible_share_pct', r -> 'deductible_share_pct',
                'calculation', 'Verhältnis = Miete einschließlich Nebenkosten / (ortsübliche Kaltmiete + Nebenkosten) x Fläche x 100; unter der oberen Schwelle Prognose nötig, unter der unteren Schwelle Aufteilung in entgeltlich und unentgeltlich'));
    END LOOP;
    RETURN v_out;
END $$;

-- Rücklage unter dem Richtwert: Zielbetrag des Kontos, sonst Richtwert je Quadratmeter und Jahr aus reserve_norms_immo nach Alter des Hauses
CREATE OR REPLACE FUNCTION immo_rule_reserve_low(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE a record; v_out jsonb := '[]'::jsonb; v_bal numeric; v_target numeric; v_area numeric; v_age integer; n reserve_norms_immo%ROWTYPE; v_years numeric; v_basis text;
BEGIN
    v_years := COALESCE(immo_p9b_rule_param('reserve_low', 'years_of_norm')::numeric, 1);
    FOR a IN SELECT ra.*, b.year_built FROM reserve_accounts_immo ra LEFT JOIN buildings_immo b ON b.id = ra.building_id
              WHERE ra.valid_from <= CURRENT_DATE AND (ra.valid_to IS NULL OR ra.valid_to >= CURRENT_DATE)
                AND (ra.owner_id = p_owner_id OR p_owner_id IS NULL OR ra.building_id IN (SELECT * FROM immo_p4_owner_buildings(p_owner_id))) LOOP
        v_bal := immo_reserve_balance(a.id, CURRENT_DATE);
        v_target := NULL; v_basis := NULL; v_area := NULL;
        IF a.target_amount IS NOT NULL THEN
            v_target := a.target_amount; v_basis := 'Zielbetrag des Rücklagenkontos';
        ELSIF a.building_id IS NOT NULL AND a.reserve_norm_type_code IS NOT NULL THEN
            v_area := immo_p9b_building_area(a.building_id);
            v_age := CASE WHEN a.year_built IS NOT NULL THEN EXTRACT(year FROM CURRENT_DATE)::integer - a.year_built END;
            SELECT * INTO n FROM reserve_norms_immo x WHERE x.norm_type_code = a.reserve_norm_type_code AND x.valid_from <= CURRENT_DATE AND (x.valid_to IS NULL OR x.valid_to >= CURRENT_DATE)
               AND x.amount_per_m2_year IS NOT NULL AND (v_age IS NULL OR ((x.age_from_years IS NULL OR v_age >= x.age_from_years) AND (x.age_to_years IS NULL OR v_age <= x.age_to_years)))
             ORDER BY x.age_from_years NULLS FIRST LIMIT 1;
            IF FOUND AND v_area > 0 THEN
                v_target := round(v_area * n.amount_per_m2_year * COALESCE(n.period_years, v_years), 2);
                v_basis := 'Richtwert ' || n.amount_per_m2_year || ' EUR je m2 und Jahr (' || COALESCE(n.legal_ref, n.norm_type_code) || ') x ' || v_area || ' m2 x ' || COALESCE(n.period_years, v_years) || ' Jahr(e)';
            END IF;
        END IF;
        CONTINUE WHEN v_target IS NULL OR v_bal >= v_target;
        v_out := v_out || jsonb_build_object('entity_type', CASE WHEN a.building_id IS NOT NULL THEN 'building' ELSE 'plot' END, 'entity_id', COALESCE(a.building_id, a.plot_id),
            'bucket', 'a' || a.id || 'y' || EXTRACT(year FROM CURRENT_DATE)::integer, 'amount', round(v_target - v_bal, 2),
            'title', 'Instandhaltungsrücklage unter dem Richtwert: ' || COALESCE(a.name, a.purpose, 'Rücklage'),
            'text_params', jsonb_build_object('balance', v_bal, 'target', v_target, 'gap', round(v_target - v_bal, 2)),
            'evidence', jsonb_build_object('source', CASE WHEN a.target_amount IS NOT NULL THEN 'reserve_accounts_immo.target_amount' ELSE 'reserve_norms_immo' END, 'reserve_account_id', a.id,
                'balance', v_bal, 'target', v_target, 'basis', v_basis, 'area_m2', v_area, 'building_age', v_age, 'calculation', 'Lücke = Richtwert - Bestand der Rücklage'));
    END LOOP;
    RETURN v_out;
END $$;

-- Heizungsanlagen (Wärmeerzeuger) der Häuser eines Eigentümers: Anlagenart der Gruppe heating mit Leistungsangabe in kW
CREATE OR REPLACE FUNCTION immo_p9b_heaters(p_owner_id integer) RETURNS SETOF assets_immo LANGUAGE sql STABLE AS $$
    SELECT a.* FROM assets_immo a JOIN asset_types_immo t ON t.code = a.asset_type_code
     WHERE t.group_code = 'heating' AND t.power_unit_code = 'kw' AND a.building_id IN (SELECT * FROM immo_p4_owner_buildings(p_owner_id))
       AND a.valid_from <= CURRENT_DATE AND (a.valid_to IS NULL OR a.valid_to >= CURRENT_DATE)
$$;

-- Hydraulischer Abgleich (§ 60c GEG): Wärmeerzeuger eingebaut, Gebäude mit mindestens min_units Wohneinheiten, keine bestandene Bestätigung zur Pflicht hydraulic_balance_60c
CREATE OR REPLACE FUNCTION immo_rule_hydraulic_balance(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE a record; v_min integer := immo_p9b_rule_param('hydraulic_balance', 'min_units')::integer; v_units integer; v_out jsonb := '[]'::jsonb;
BEGIN
    IF v_min IS NULL THEN RETURN v_out; END IF;
    FOR a IN SELECT h.* FROM immo_p9b_heaters(p_owner_id) h LOOP
        SELECT count(*) INTO v_units FROM units_immo u JOIN unit_types_immo t ON t.code = u.unit_type_code
         WHERE u.building_id = a.building_id AND COALESCE(t.counts_as_dwelling, false) AND u.valid_from <= CURRENT_DATE AND (u.valid_to IS NULL OR u.valid_to >= CURRENT_DATE);
        CONTINUE WHEN v_units < v_min;
        CONTINUE WHEN EXISTS (SELECT 1 FROM obligations_immo o JOIN obligation_records_immo r ON r.obligation_id = o.id
                               WHERE o.obligation_type_code = 'hydraulic_balance_60c' AND (o.asset_id = a.id OR (o.asset_id IS NULL AND o.building_id = a.building_id))
                                 AND r.result_code IN ('passed', 'passed_with_findings'));
        v_out := v_out || jsonb_build_object('entity_type', 'asset', 'entity_id', a.id, 'bucket', 'a' || a.id, 'title', 'Hydraulischer Abgleich nicht bestätigt: ' || a.name,
            'due_on', COALESCE(a.commissioned_on, a.installed_on), 'text_params', jsonb_build_object('units', v_units, 'min_units', v_min),
            'evidence', jsonb_build_object('source', 'assets_immo, obligation_records_immo', 'legal_ref', '§ 60c GEG', 'asset_id', a.id, 'building_id', a.building_id, 'units', v_units, 'min_units', v_min,
                'calculation', 'Wärmeerzeuger vorhanden und Wohneinheiten >= ' || v_min || ' und keine bestandene Bestätigung der Pflicht hydraulic_balance_60c'));
    END LOOP;
    RETURN v_out;
END $$;

-- Alter des Wärmeerzeugers: Prüfempfehlung ab years_check Jahren, Warnung ab years_warn Jahren (aus den Parametern der Regel)
CREATE OR REPLACE FUNCTION immo_rule_heater_age(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE a record; v_chk integer := immo_p9b_rule_param('heater_age', 'years_check')::integer; v_warn integer := immo_p9b_rule_param('heater_age', 'years_warn')::integer; v_age integer; v_out jsonb := '[]'::jsonb; v_y integer;
BEGIN
    IF v_chk IS NULL THEN RETURN v_out; END IF;
    FOR a IN SELECT h.* FROM immo_p9b_heaters(p_owner_id) h LOOP
        v_y := COALESCE(a.year_built, EXTRACT(year FROM COALESCE(a.installed_on, a.commissioned_on))::integer);
        CONTINUE WHEN v_y IS NULL;
        v_age := EXTRACT(year FROM CURRENT_DATE)::integer - v_y;
        CONTINUE WHEN v_age < v_chk;
        v_out := v_out || jsonb_build_object('entity_type', 'asset', 'entity_id', a.id, 'bucket', CASE WHEN v_warn IS NOT NULL AND v_age >= v_warn THEN 'warn' ELSE 'check' END,
            'title', 'Wärmeerzeuger ' || v_age || ' Jahre alt: ' || a.name, 'text_params', jsonb_build_object('age', v_age, 'years_check', v_chk, 'years_warn', v_warn),
            'evidence', jsonb_build_object('source', 'assets_immo.year_built', 'legal_ref', 'GEG', 'asset_id', a.id, 'year_built', v_y, 'age_years', v_age, 'years_check', v_chk, 'years_warn', v_warn,
                'calculation', 'Alter = laufendes Jahr - Baujahr; Prüfung ab ' || v_chk || ' Jahren' || CASE WHEN v_warn IS NOT NULL THEN ', Warnung ab ' || v_warn || ' Jahren' ELSE '' END));
    END LOOP;
    RETURN v_out;
END $$;

-- Dach nach Sturm prüfen: Sturmschaden (Versicherungsfall der Schadensart storm_hail) im Fenster window_days und keine dokumentierte Dachkontrolle seit dem Schaden
CREATE OR REPLACE FUNCTION immo_rule_roof_inspection_storm(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE c record; v_win integer := immo_p9b_rule_param('roof_inspection_storm', 'window_days')::integer; v_out jsonb := '[]'::jsonb;
BEGIN
    IF v_win IS NULL THEN RETURN v_out; END IF;
    FOR c IN SELECT ic.id, ic.building_id, COALESCE(ic.damage_on, ic.reported_on) AS d FROM insurance_claims_immo ic
              WHERE ic.damage_kind_code = 'storm_hail' AND ic.building_id IN (SELECT * FROM immo_p4_owner_buildings(p_owner_id))
                AND COALESCE(ic.damage_on, ic.reported_on) BETWEEN CURRENT_DATE - v_win AND CURRENT_DATE LOOP
        CONTINUE WHEN EXISTS (SELECT 1 FROM obligations_immo o JOIN obligation_records_immo r ON r.obligation_id = o.id
                               WHERE o.obligation_type_code = 'roof_inspection' AND o.building_id = c.building_id AND r.done_on >= c.d);
        v_out := v_out || jsonb_build_object('entity_type', 'building', 'entity_id', c.building_id, 'bucket', 'c' || c.id, 'due_on', c.d + v_win, 'title', 'Dach nach Sturm kontrollieren',
            'text_params', jsonb_build_object('damage_on', c.d, 'window_days', v_win),
            'evidence', jsonb_build_object('source', 'insurance_claims_immo, obligation_records_immo', 'legal_ref', 'Verkehrssicherungspflicht', 'claim_id', c.id, 'damage_on', c.d, 'window_days', v_win,
                'calculation', 'Sturmschaden im Fenster von ' || v_win || ' Tagen und keine Dachkontrolle (Pflicht roof_inspection) seit dem Schadentag'));
    END LOOP;
    RETURN v_out;
END $$;

-- Nutzungsänderung wirksam, Checklistenpunkte der Genehmigung noch offen
CREATE OR REPLACE FUNCTION immo_rule_use_change_checklist(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE b record; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR b IN SELECT p.id, p.building_id, p.subject, count(k.id) AS open_items
               FROM building_permits_immo p JOIN building_permit_checks_immo k ON k.permit_id = p.id JOIN checklist_statuses_immo s ON s.code = k.status_code AND NOT s.is_final
              WHERE p.building_id IN (SELECT * FROM immo_p4_owner_buildings(p_owner_id)) AND p.status_code IN ('granted', 'granted_with_conditions', 'completed')
                AND p.to_usage_class_code IS NOT NULL AND p.to_usage_class_code IS DISTINCT FROM p.from_usage_class_code
              GROUP BY p.id, p.building_id, p.subject LOOP
        v_out := v_out || jsonb_build_object('entity_type', 'building', 'entity_id', b.building_id, 'bucket', 'p' || b.id, 'title', 'Folgen der Nutzungsänderung offen: ' || COALESCE(b.subject, 'Genehmigung'),
            'text_params', jsonb_build_object('open_items', b.open_items),
            'evidence', jsonb_build_object('source', 'building_permits_immo, building_permit_checks_immo', 'legal_ref', 'Bauakte', 'permit_id', b.id, 'open_items', b.open_items,
                'calculation', 'Genehmigung mit geänderter Nutzungsart wirksam und ' || b.open_items || ' Checklistenpunkt(e) nicht erledigt'));
    END LOOP;
    RETURN v_out;
END $$;

-- Leerstand ohne Inserat: Einheit leer seit mehr als der eingestellten Zahl von Tagen und kein Inserat im Status veröffentlicht oder reserviert
CREATE OR REPLACE FUNCTION immo_rule_vacancy_no_listing(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE u record; v_days integer := COALESCE(immo_setting_num('vacancy_no_listing_days', p_owner_id)::integer, immo_p9b_rule_param('vacancy_no_listing', 'days')::integer); v_since date; v_out jsonb := '[]'::jsonb;
BEGIN
    IF v_days IS NULL THEN RETURN v_out; END IF;
    FOR u IN SELECT un.id, un.building_id, un.name FROM units_immo un JOIN unit_types_immo t ON t.code = un.unit_type_code
              WHERE COALESCE(t.counts_as_dwelling, false) AND un.building_id IN (SELECT * FROM immo_p4_owner_buildings(p_owner_id))
                AND un.valid_from <= CURRENT_DATE AND (un.valid_to IS NULL OR un.valid_to >= CURRENT_DATE) AND immo_unit_status(un.id, CURRENT_DATE) = 'vacant' LOOP
        v_since := COALESCE((SELECT o.valid_from FROM occupancies_immo o WHERE o.unit_id = u.id AND o.occupancy_status_code = 'vacant' AND o.valid_from <= CURRENT_DATE AND (o.valid_to IS NULL OR o.valid_to >= CURRENT_DATE)
                              ORDER BY o.valid_from DESC LIMIT 1),
                            (SELECT max(c.valid_to) + 1 FROM contracts_immo c JOIN contract_objects_immo co ON co.contract_id = c.id WHERE co.unit_id = u.id AND c.valid_to IS NOT NULL AND c.valid_to < CURRENT_DATE));
        CONTINUE WHEN v_since IS NULL OR CURRENT_DATE - v_since < v_days;
        CONTINUE WHEN EXISTS (SELECT 1 FROM listings_immo l WHERE l.unit_id = u.id AND l.status_code IN ('published', 'reserved') AND l.valid_from <= CURRENT_DATE AND (l.valid_to IS NULL OR l.valid_to >= CURRENT_DATE));
        v_out := v_out || jsonb_build_object('entity_type', 'unit', 'entity_id', u.id, 'bucket', 'v' || to_char(v_since, 'YYYYMMDD'), 'title', 'Leerstand ohne Inserat: ' || u.name,
            'text_params', jsonb_build_object('vacant_since', v_since, 'days', CURRENT_DATE - v_since),
            'evidence', jsonb_build_object('source', 'immo_unit_status, listings_immo', 'legal_ref', 'Neuvermietung', 'unit_id', u.id, 'vacant_since', v_since, 'days', CURRENT_DATE - v_since, 'threshold_days', v_days,
                'calculation', 'Leerstand seit ' || v_since || ' = ' || (CURRENT_DATE - v_since) || ' Tage; Schwelle ' || v_days || ' Tage; kein Inserat veröffentlicht oder reserviert'));
    END LOOP;
    RETURN v_out;
END $$;

-- Versicherungssumme prüfen: versicherte Wohnfläche weicht von der tatsächlichen ab (Toleranz area_tolerance_pct) oder die Summe je Quadratmeter liegt unter der eingestellten Untergrenze
CREATE OR REPLACE FUNCTION immo_rule_insurance_sum_vs_area(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE c record; v_tol numeric := immo_p9b_rule_param('insurance_sum_vs_area', 'area_tolerance_pct')::numeric; v_min numeric := immo_setting_num('insurance_min_sum_per_m2', p_owner_id); v_area numeric; v_dev numeric;
        v_reason text; v_out jsonb := '[]'::jsonb;
BEGIN
    FOR c IN SELECT cv.*, co.building_id AS b_id, p.contract_id FROM insurance_coverages_immo cv JOIN insurance_policies_immo p ON p.contract_id = cv.policy_contract_id
               JOIN contract_objects_immo co ON co.id = cv.contract_object_id
              WHERE co.building_id IN (SELECT * FROM immo_p4_owner_buildings(p_owner_id)) AND cv.valid_from <= CURRENT_DATE AND (cv.valid_to IS NULL OR cv.valid_to >= CURRENT_DATE) LOOP
        v_area := immo_p9b_building_area(c.b_id);
        CONTINUE WHEN v_area IS NULL OR v_area <= 0;
        v_reason := NULL;
        IF v_tol IS NOT NULL AND c.insured_living_area_m2 IS NOT NULL THEN
            v_dev := round(abs(c.insured_living_area_m2 - v_area) / v_area * 100, 2);
            IF v_dev > v_tol THEN v_reason := 'Versicherte Fläche ' || c.insured_living_area_m2 || ' m2 weicht um ' || v_dev || ' Prozent von der tatsächlichen Fläche ' || v_area || ' m2 ab (Toleranz ' || v_tol || ' Prozent)'; END IF;
        END IF;
        IF v_reason IS NULL AND v_min IS NOT NULL AND c.sum_insured IS NOT NULL AND c.sum_insured / v_area < v_min THEN
            v_reason := 'Versicherungssumme je m2 ' || round(c.sum_insured / v_area, 2) || ' liegt unter der Untergrenze ' || v_min;
        END IF;
        CONTINUE WHEN v_reason IS NULL;
        v_out := v_out || jsonb_build_object('entity_type', 'contract', 'entity_id', c.contract_id, 'bucket', 'c' || c.id || 'y' || EXTRACT(year FROM CURRENT_DATE)::integer, 'title', 'Versicherungssumme prüfen',
            'amount', c.sum_insured, 'text_params', jsonb_build_object('reason', v_reason),
            'evidence', jsonb_build_object('source', 'insurance_coverages_immo, unit_metrics_immo', 'coverage_id', c.id, 'building_id', c.b_id, 'actual_area_m2', v_area, 'insured_area_m2', c.insured_living_area_m2,
                'sum_insured', c.sum_insured, 'tolerance_pct', v_tol, 'min_sum_per_m2', v_min, 'calculation', v_reason));
    END LOOP;
    RETURN v_out;
END $$;

-- Schlechte Effizienzklasse: gültiger Ausweis (sonst die jüngste Schätzung) mit einer Klasse aus poor_classes der Regel
CREATE OR REPLACE FUNCTION immo_rule_epc_class_poor(p_owner_id integer, p_scope jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE b integer; v_poor jsonb := (SELECT r.params -> 'poor_classes' FROM recommendation_rules_immo r WHERE r.code = 'epc_class_poor' AND r.active ORDER BY r.valid_from DESC LIMIT 1);
        v_class text; v_src text; v_id integer; v_out jsonb := '[]'::jsonb;
BEGIN
    IF v_poor IS NULL OR jsonb_typeof(v_poor) <> 'array' THEN RETURN v_out; END IF;
    FOR b IN SELECT * FROM immo_p4_owner_buildings(p_owner_id) LOOP
        v_class := NULL; v_src := NULL; v_id := NULL;
        SELECT c.efficiency_class_code, 'energy_certificates_immo', c.id INTO v_class, v_src, v_id FROM energy_certificates_immo c
         WHERE c.building_id = b AND c.unit_id IS NULL AND c.valid_from <= CURRENT_DATE AND (c.valid_to IS NULL OR c.valid_to >= CURRENT_DATE) ORDER BY c.valid_from DESC LIMIT 1;
        IF v_class IS NULL THEN
            SELECT e.efficiency_class_code, 'energy_estimates_immo', e.id INTO v_class, v_src, v_id FROM energy_estimates_immo e WHERE e.building_id = b ORDER BY e.computed_at DESC LIMIT 1;
        END IF;
        CONTINUE WHEN v_class IS NULL OR NOT jsonb_exists(v_poor, v_class);
        v_out := v_out || jsonb_build_object('entity_type', 'building', 'entity_id', b, 'bucket', 'c' || v_class, 'title', 'Schlechte Energieeffizienzklasse ' || v_class,
            'text_params', jsonb_build_object('class', v_class, 'source', v_src),
            'evidence', jsonb_build_object('source', v_src, 'legal_ref', '§ 80 GEG', 'record_id', v_id, 'efficiency_class', v_class, 'poor_classes', v_poor,
                'calculation', 'Effizienzklasse ' || v_class || ' gehört zu den schlechten Klassen ' || v_poor::text || '; Wirkung auf Vermietbarkeit und CO2-Kostenaufteilung prüfen'));
    END LOOP;
    RETURN v_out;
END $$;

COMMENT ON FUNCTION immo_p9b_rule_param(text, text) IS 'Immo Empfehlungen: Parameter einer Empfehlungsregel (params der Regel, sonst Einstellung rec_<regel>_<schlüssel>, sonst NULL)';
COMMENT ON FUNCTION immo_p9b_building_area(integer, date) IS 'Immo Empfehlungen: Wohnfläche eines Hauses aus den gültigen Flächenwerten der Einheiten';
COMMENT ON FUNCTION immo_p9b_heaters(integer) IS 'Immo Empfehlungen: Wärmeerzeuger (Anlagengruppe heating mit Leistung in kW) der Häuser eines Eigentümers';
COMMENT ON FUNCTION immo_rule_loan_variable_review(integer, jsonb) IS 'Empfehlungsregel loan_variable_review: Darlehen mit veränderlichem Zins, Festzins prüfen (§ 489 Abs. 2 BGB)';
COMMENT ON FUNCTION immo_rule_own_use_low_rent(integer, jsonb) IS 'Empfehlungsregel own_use_low_rent: Miete unter den Schwellen der ortsüblichen Miete (§ 21 Abs. 2 EStG)';
COMMENT ON FUNCTION immo_rule_reserve_low(integer, jsonb) IS 'Empfehlungsregel reserve_low: Instandhaltungsrücklage unter Zielbetrag oder Richtwert';
COMMENT ON FUNCTION immo_rule_hydraulic_balance(integer, jsonb) IS 'Empfehlungsregel hydraulic_balance: hydraulischer Abgleich nach § 60c GEG nicht bestätigt';
COMMENT ON FUNCTION immo_rule_heater_age(integer, jsonb) IS 'Empfehlungsregel heater_age: Wärmeerzeuger ab den Schwellen der Regel alt';
COMMENT ON FUNCTION immo_rule_roof_inspection_storm(integer, jsonb) IS 'Empfehlungsregel roof_inspection_storm: Sturmschaden ohne Dachkontrolle im Fenster der Regel';
COMMENT ON FUNCTION immo_rule_use_change_checklist(integer, jsonb) IS 'Empfehlungsregel use_change_checklist: Nutzungsänderung wirksam, Checklistenpunkte offen';
COMMENT ON FUNCTION immo_rule_vacancy_no_listing(integer, jsonb) IS 'Empfehlungsregel vacancy_no_listing: Leerstand ohne Inserat über die eingestellten Tage hinaus';
COMMENT ON FUNCTION immo_rule_insurance_sum_vs_area(integer, jsonb) IS 'Empfehlungsregel insurance_sum_vs_area: versicherte Fläche oder Summe je Quadratmeter passt nicht zur Wohnfläche';
COMMENT ON FUNCTION immo_rule_epc_class_poor(integer, jsonb) IS 'Empfehlungsregel epc_class_poor: Effizienzklasse laut Ausweis oder Schätzung gehört zu den schlechten Klassen der Regel';

-- ---------------------------------------------------------------------------
-- C: fehlende Erinnerungsquellen (immo_due_<code>(Stichtag, Filter) -> jsonb-Array)
-- Ampel: red = überfällig, orange = diese Woche, yellow = dieser Monat, green = später (Grenzen aus den Einstellungen
-- reminder_horizon_week_days und reminder_horizon_month_days)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION immo_p9b_light(p_due date, p_as_of date) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN p_due IS NULL THEN NULL
                WHEN p_due < p_as_of THEN 'red'
                WHEN p_due <= p_as_of + COALESCE(immo_setting_num('reminder_horizon_week_days'), 7)::integer THEN 'orange'
                WHEN p_due <= p_as_of + COALESCE(immo_setting_num('reminder_horizon_month_days'), 30)::integer THEN 'yellow'
                ELSE 'green' END
$$;

-- Wohnungsgeberbestätigung (Anmeldung) nach Einzug: Frist gesetzt, nicht erledigt
CREATE OR REPLACE FUNCTION immo_due_registration_confirmation(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('entity_type', 'contract', 'entity_id', h.contract_id, 'reminder_type', 'registration_confirmation_due',
             'due_on', h.registration_due_on, 'priority', CASE WHEN h.registration_due_on < p_as_of THEN 'high' ELSE 'normal' END,
             'text_key', 'immo.reminder.registration_confirmation', 'title', 'Wohnungsgeberbestätigung ausstellen', 'owner_id', c.owner_id,
             'params', jsonb_build_object('handover_id', h.id, 'unit_id', h.unit_id, 'traffic_light', immo_p9b_light(h.registration_due_on, p_as_of), 'legal_ref', '§ 19 BMG'),
             'action', jsonb_build_object('route', 'immo-contract', 'entity_type', 'contract', 'entity_id', h.contract_id)) ORDER BY h.registration_due_on), '[]'::jsonb)
      FROM handovers_immo h JOIN contracts_immo c ON c.id = h.contract_id
     WHERE h.registration_due_on IS NOT NULL AND h.registration_done_on IS NULL AND h.registration_document_id IS NULL
       AND (immo_pj_int(p_filter, 'owner_id') IS NULL OR c.owner_id = immo_pj_int(p_filter, 'owner_id'))
$$;

-- Abrechnungsfrist (§ 556 Abs. 3 BGB): Ampel je Abrechnungsgruppe und Jahr; Monate aus der Rechtsparameter-Tabelle, sonst aus dem Filter
CREATE OR REPLACE FUNCTION immo_due_utility_statement(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_res jsonb := '[]'::jsonb;
    g record;
    v_y integer;
    v_months integer;
    v_due date;
    v_set record;
    v_owner integer := immo_pj_int(p_filter, 'owner_id');
BEGIN
    FOR g IN SELECT bg.id, bg.code, bg.name, bg.owner_id FROM billing_groups_immo bg
              WHERE (bg.valid_to IS NULL OR bg.valid_to >= p_as_of) AND (v_owner IS NULL OR bg.owner_id = v_owner)
                AND (EXISTS (SELECT 1 FROM settlements_immo s WHERE s.billing_group_id = bg.id) OR EXISTS (SELECT 1 FROM meter_points_immo mp WHERE mp.billing_group_id = bg.id))
              ORDER BY bg.id LOOP
        v_months := COALESCE(immo_p4_pnum('immo.556.settlement_deadline_months', p_as_of, g.owner_id)::integer, immo_pj_int(p_filter, 'months'));
        FOR v_y IN EXTRACT(year FROM p_as_of)::integer - 2 .. EXTRACT(year FROM p_as_of)::integer - 1 LOOP
            CONTINUE WHEN (SELECT bg.valid_from FROM billing_groups_immo bg WHERE bg.id = g.id) > make_date(v_y, 12, 31);
            -- bereits abgeschlossen (endgültige Fassung) oder Gruppe erst später gültig
            CONTINUE WHEN EXISTS (SELECT 1 FROM settlements_immo s JOIN settlement_statuses_immo st ON st.code = s.status_code
                                   WHERE s.billing_group_id = g.id AND st.is_final AND s.period_to >= make_date(v_y, 12, 31) AND s.period_from <= make_date(v_y, 1, 1));
            -- importierte Alt-Abrechnung (vor der Software zugestellt): das Jahr gilt als erledigt, auch bei Teiljahr; ohne Zustelldatum fragt der Klärungspunkt nach
            CONTINUE WHEN EXISTS (SELECT 1 FROM settlements_immo s JOIN settlement_statuses_immo st ON st.code = s.status_code
                                   WHERE s.billing_group_id = g.id AND s.is_imported AND st.is_final AND s.period_to >= make_date(v_y, 1, 1) AND s.period_from <= make_date(v_y, 12, 31));
            SELECT s.* INTO v_set FROM settlements_immo s WHERE s.billing_group_id = g.id AND s.period_to = make_date(v_y, 12, 31) ORDER BY s.version_no DESC LIMIT 1;
            v_due := COALESCE(v_set.deadline_on, CASE WHEN v_months IS NOT NULL THEN (make_date(v_y, 12, 31) + make_interval(months => v_months))::date END);
            CONTINUE WHEN v_due IS NULL;
            CONTINUE WHEN v_due > p_as_of + COALESCE(immo_setting_num('reminder_horizon_month_days'), 30)::integer AND v_due >= p_as_of;
            v_res := v_res || jsonb_build_object('entity_type', 'settlement', 'entity_id', COALESCE(v_set.id, g.id), 'reminder_type', 'utility_statement_due', 'due_on', v_due,
                'priority', CASE WHEN immo_p9b_light(v_due, p_as_of) IN ('red', 'orange') THEN 'high' ELSE 'normal' END,
                'text_key', 'immo.reminder.utility_statement', 'title', 'Betriebskostenabrechnung ' || v_y || ' (' || COALESCE(g.name, g.code) || ')', 'owner_id', g.owner_id,
                'params', jsonb_build_object('billing_group_id', g.id, 'year', v_y, 'settlement_id', v_set.id, 'status', v_set.status_code, 'traffic_light', immo_p9b_light(v_due, p_as_of),
                    'days_left', v_due - p_as_of, 'legal_ref', '§ 556 Abs. 3 BGB'),
                'action', jsonb_build_object('route', 'immo-settlement', 'entity_type', 'settlement', 'entity_id', COALESCE(v_set.id, g.id)));
        END LOOP;
    END LOOP;
    RETURN v_res;
END
$$;

-- Ablesung fällig: offene Ablesebitten (erwartet bis) und geplante, nicht abgeschlossene Ablesedurchläufe im Vorlauf
CREATE OR REPLACE FUNCTION immo_due_meter_reading(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('entity_type', 'meter_point', 'entity_id', q.meter_point_id, 'reminder_type', 'meter_reading_due',
             'due_on', q.due_on, 'priority', CASE WHEN q.due_on < p_as_of THEN 'high' ELSE 'normal' END, 'text_key', 'immo.reminder.meter_reading',
             'title', 'Ablesung fällig', 'owner_id', q.owner_id,
             'params', jsonb_build_object('request_id', q.request_id, 'round_id', q.round_id, 'traffic_light', immo_p9b_light(q.due_on, p_as_of), 'status', q.status_code),
             'action', jsonb_build_object('route', 'immo-meter-point', 'entity_type', 'meter_point', 'entity_id', q.meter_point_id)) ORDER BY q.due_on), '[]'::jsonb)
      FROM (SELECT rq.id AS request_id, rq.round_id, rq.meter_point_id, rq.status_code, COALESCE(rq.expected_by, rr.planned_for, rr.key_date) AS due_on,
                   COALESCE(bg.owner_id, immo_p9_building_owner(COALESCE(mp.building_id, b2.id), p_as_of)) AS owner_id
              FROM reading_requests_immo rq
              JOIN meter_points_immo mp ON mp.id = rq.meter_point_id
              LEFT JOIN reading_rounds_immo rr ON rr.id = rq.round_id
              LEFT JOIN billing_groups_immo bg ON bg.id = COALESCE(mp.billing_group_id, rr.billing_group_id)
              LEFT JOIN units_immo u ON u.id = mp.unit_id
              LEFT JOIN buildings_immo b2 ON b2.id = u.building_id
             WHERE rq.status_code IN ('open', 'link_sent') AND rq.received_on IS NULL AND COALESCE(rr.is_closed, false) = false
               AND COALESCE(rq.expected_by, rr.planned_for, rr.key_date) <= p_as_of + COALESCE(immo_pj_int(p_filter, 'horizon_days'), COALESCE(immo_setting_num('reminder_horizon_month_days'), 30)::integer)) q
     WHERE (immo_pj_int(p_filter, 'owner_id') IS NULL OR q.owner_id = immo_pj_int(p_filter, 'owner_id'))
$$;

-- Offene Plausibilitätsbefunde der Messstellen und Ablesungen (ein Eintrag je Messstelle mit Zahl und höchster Schwere)
CREATE OR REPLACE FUNCTION immo_due_plausibility(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('entity_type', 'meter_point', 'entity_id', q.meter_point_id, 'reminder_type', 'plausibility_open',
             'due_on', q.first_on, 'priority', CASE WHEN q.has_error THEN 'high' ELSE 'normal' END, 'text_key', 'immo.reminder.plausibility_open',
             'title', 'Offene Plausibilitätsbefunde (' || q.n || ')', 'owner_id', q.owner_id,
             'params', jsonb_build_object('findings', q.n, 'rule_codes', q.codes, 'traffic_light', immo_p9b_light(q.first_on, p_as_of)),
             'action', jsonb_build_object('route', 'immo-meter-point', 'entity_type', 'meter_point', 'entity_id', q.meter_point_id)) ORDER BY q.first_on), '[]'::jsonb)
      FROM (SELECT f.meter_point_id, count(*) AS n, min(f.detected_at)::date AS first_on, bool_or(f.severity_code IN ('error', 'blocking')) AS has_error,
                   jsonb_agg(DISTINCT f.rule_code) AS codes,
                   max(COALESCE(bg.owner_id, immo_p9_building_owner(mp.building_id, p_as_of))) AS owner_id
              FROM compliance_findings_immo f
              JOIN compliance_rules_immo r ON r.id = f.rule_id AND r.area_code = 'meters'
              JOIN meter_points_immo mp ON mp.id = f.meter_point_id
              LEFT JOIN billing_groups_immo bg ON bg.id = mp.billing_group_id
             WHERE f.status_code = 'open' AND f.meter_point_id IS NOT NULL
             GROUP BY f.meter_point_id) q
     WHERE (immo_pj_int(p_filter, 'owner_id') IS NULL OR q.owner_id = immo_pj_int(p_filter, 'owner_id'))
$$;

-- Nicht zugeordnete Bankumsätze (erfasst, mit offenem Restbetrag), ein Eintrag je Eigentümer
CREATE OR REPLACE FUNCTION immo_due_bank_unmatched(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('entity_type', 'payment', 'entity_id', q.first_id, 'reminder_type', 'bank_unmatched',
             'due_on', q.oldest, 'priority', CASE WHEN p_as_of - q.oldest > 14 THEN 'high' ELSE 'normal' END, 'amount', q.amount, 'text_key', 'immo.reminder.bank_unmatched',
             'title', 'Nicht zugeordnete Bankumsätze (' || q.n || ')', 'owner_id', q.owner_id,
             'params', jsonb_build_object('payments', q.n, 'days_oldest', p_as_of - q.oldest, 'traffic_light', immo_p9b_light(q.oldest, p_as_of)),
             'action', jsonb_build_object('route', 'immo-payments', 'entity_type', 'payment', 'entity_id', q.first_id)) ORDER BY q.oldest), '[]'::jsonb)
      FROM (SELECT p.owner_id, count(*) AS n, min(p.transdate) AS oldest, sum(p.unallocated_amount) AS amount, (array_agg(p.id ORDER BY p.transdate, p.id))[1] AS first_id
              FROM payments_immo p
             WHERE p.status_code = 'recorded' AND COALESCE(p.unallocated_amount, 0) <> 0 AND p.reversed_at IS NULL AND NOT p.is_chargeback AND p.transdate <= p_as_of
               AND (immo_pj_int(p_filter, 'owner_id') IS NULL OR p.owner_id = immo_pj_int(p_filter, 'owner_id'))
             GROUP BY p.owner_id) q
$$;

-- Sonderkündigung nach § 489 Abs. 1 Nr. 2 BGB: spätester Kündigungstermin im Vorlauf (Lesart early)
CREATE OR REPLACE FUNCTION immo_due_loan_special_termination(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_res jsonb := '[]'::jsonb;
    l record;
    v_r jsonb;
    v_h integer := COALESCE(immo_pj_int(p_filter, 'horizon_days'), 365);
BEGIN
    FOR l IN SELECT c.id, c.owner_id, c.title FROM loans_immo ln JOIN contracts_immo c ON c.id = ln.contract_id
              WHERE c.contract_type_code = 'loan_in' AND (c.valid_to IS NULL OR c.valid_to >= p_as_of)
                AND (immo_pj_int(p_filter, 'owner_id') IS NULL OR c.owner_id = immo_pj_int(p_filter, 'owner_id')) ORDER BY c.id LOOP
        BEGIN
            v_r := immo_loan_489_date(l.id, 'early', p_as_of);
        EXCEPTION WHEN OTHERS THEN CONTINUE;
        END;
        CONTINUE WHEN NOT COALESCE((v_r ->> 'applicable')::boolean, false) OR v_r ->> 'latest_notice_on' IS NULL;
        CONTINUE WHEN (v_r ->> 'latest_notice_on')::date > p_as_of + v_h;
        v_res := v_res || jsonb_build_object('entity_type', 'loan', 'entity_id', l.id, 'reminder_type', 'loan_special_termination', 'due_on', (v_r ->> 'latest_notice_on')::date,
            'priority', CASE WHEN (v_r ->> 'latest_notice_on')::date < p_as_of THEN 'normal' ELSE 'high' END, 'amount', (v_r ->> 'balance_at_effective')::numeric,
            'text_key', 'immo.reminder.loan_special_termination', 'title', 'Sonderkündigung § 489 BGB (' || COALESCE(l.title, '#' || l.id) || ')', 'owner_id', l.owner_id,
            'params', jsonb_build_object('loan_id', l.id, 'effective_on', v_r -> 'effective_on', 'ten_year_end', v_r -> 'ten_year_end', 'traffic_light', immo_p9b_light((v_r ->> 'latest_notice_on')::date, p_as_of),
                'legal_ref', v_r ->> 'legal_ref'),
            'action', jsonb_build_object('route', 'immo-loan', 'entity_type', 'loan', 'entity_id', l.id));
    END LOOP;
    RETURN v_res;
END
$$;

-- Ende der Spekulationsfrist (§ 23 EStG): steuerfrei ab, im Vorlauf
CREATE OR REPLACE FUNCTION immo_due_speculation_end(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_res jsonb := '[]'::jsonb;
    a record;
    v_r jsonb;
    v_h integer := COALESCE(immo_pj_int(p_filter, 'horizon_days'), 365);
BEGIN
    FOR a IN SELECT ac.id, ac.owner_id, ac.title FROM acquisitions_immo ac
              WHERE ac.status_code NOT IN ('cancelled') AND (immo_pj_int(p_filter, 'owner_id') IS NULL OR ac.owner_id = immo_pj_int(p_filter, 'owner_id')) ORDER BY ac.id LOOP
        BEGIN
            v_r := immo_speculation_check(a.id, p_as_of);
        EXCEPTION WHEN OTHERS THEN CONTINUE;
        END;
        CONTINUE WHEN v_r ->> 'free_from' IS NULL OR NOT COALESCE((v_r ->> 'within_period')::boolean, false) OR COALESCE((v_r ->> 'own_use_exempt')::boolean, false);
        CONTINUE WHEN (v_r ->> 'free_from')::date > p_as_of + v_h;
        v_res := v_res || jsonb_build_object('entity_type', 'acquisition', 'entity_id', a.id, 'reminder_type', 'speculation_end', 'due_on', (v_r ->> 'free_from')::date,
            'priority', 'normal', 'text_key', 'immo.reminder.speculation_end', 'title', 'Spekulationsfrist endet (' || COALESCE(a.title, '#' || a.id) || ')', 'owner_id', a.owner_id,
            'params', jsonb_build_object('acquisition_id', a.id, 'days_remaining', v_r -> 'days_remaining', 'traffic_light', immo_p9b_light((v_r ->> 'free_from')::date, p_as_of), 'legal_ref', '§ 23 EStG'),
            'action', jsonb_build_object('route', 'immo-acquisition', 'entity_type', 'acquisition', 'entity_id', a.id));
    END LOOP;
    RETURN v_res;
END
$$;

-- Grundsteuer: unbezahlte Raten fällig im Vorlauf oder überfällig
CREATE OR REPLACE FUNCTION immo_due_property_tax(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('entity_type', 'property_tax', 'entity_id', i.id, 'reminder_type', 'property_tax_due', 'due_on', i.due_on,
             'priority', CASE WHEN i.due_on < p_as_of THEN 'high' ELSE 'normal' END, 'amount', i.amount - COALESCE(i.paid_amount, 0), 'text_key', 'immo.reminder.property_tax',
             'title', 'Grundsteuer fällig', 'owner_id', a.owner_id,
             'params', jsonb_build_object('assessment_id', a.id, 'plot_id', a.plot_id, 'traffic_light', immo_p9b_light(i.due_on, p_as_of)),
             'action', jsonb_build_object('route', 'immo-plot', 'entity_type', 'plot', 'entity_id', a.plot_id)) ORDER BY i.due_on), '[]'::jsonb)
      FROM property_tax_installments_immo i JOIN property_tax_assessments_immo a ON a.id = i.assessment_id
     WHERE i.paid_on IS NULL AND COALESCE(i.paid_amount, 0) < i.amount AND NOT COALESCE(a.is_tax_exempt, false)
       AND i.due_on <= p_as_of + COALESCE(immo_pj_int(p_filter, 'horizon_days'), COALESCE(immo_setting_num('reminder_horizon_month_days'), 30)::integer)
       AND (immo_pj_int(p_filter, 'owner_id') IS NULL OR a.owner_id = immo_pj_int(p_filter, 'owner_id'))
$$;

-- Gewährleistungsende (nutzt die Fristenliste des Pakets 4; Vorlauf aus der Pflichtart warranty_expiry)
CREATE OR REPLACE FUNCTION immo_due_warranty(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object('entity_type', 'warranty', 'entity_id', (w ->> 'warranty_id')::integer, 'reminder_type', 'warranty_end', 'due_on', (w ->> 'ends_on')::date,
             'priority', CASE WHEN w ->> 'state' = 'expired' THEN 'normal' ELSE 'high' END, 'text_key', 'immo.reminder.warranty_end',
             'title', 'Gewährleistung endet (' || COALESCE(w ->> 'description', w ->> 'trade_code', '#' || (w ->> 'warranty_id')) || ')',
             'owner_id', immo_p9_building_owner((w ->> 'building_id')::integer, p_as_of),
             'params', jsonb_build_object('warranty_id', (w ->> 'warranty_id')::integer, 'state', w ->> 'state', 'days_left', (w ->> 'days_left')::integer, 'traffic_light', immo_p9b_light((w ->> 'ends_on')::date, p_as_of)),
             'action', jsonb_build_object('route', 'immo-warranty', 'entity_type', 'warranty', 'entity_id', (w ->> 'warranty_id')::integer))), '[]'::jsonb)
      INTO v_res
      FROM jsonb_array_elements(immo_warranty_deadlines(p_as_of, COALESCE(immo_pj_int(p_filter, 'horizon_days'), 180)) -> 'items') w
     WHERE immo_pj_int(p_filter, 'owner_id') IS NULL OR immo_p9_building_owner((w ->> 'building_id')::integer, p_as_of) = immo_pj_int(p_filter, 'owner_id');
    RETURN v_res;
END
$$;

-- Kündigungsfrist der Versicherung (Kündigung bis, vor der Hauptfälligkeit)
CREATE OR REPLACE FUNCTION immo_due_insurance_notice(p_as_of date, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object('entity_type', 'insurance_policy', 'entity_id', (i ->> 'contract_id')::integer, 'reminder_type', 'insurance_notice', 'due_on', (i ->> 'notice_by')::date,
             'priority', 'normal', 'text_key', 'immo.reminder.insurance_notice', 'title', 'Versicherung kündigen bis (' || COALESCE(i ->> 'title', i ->> 'policy_no', '#' || (i ->> 'contract_id')) || ')',
             'owner_id', c.owner_id,
             'params', jsonb_build_object('contract_id', (i ->> 'contract_id')::integer, 'main_due_on', i ->> 'main_due_on', 'traffic_light', immo_p9b_light((i ->> 'notice_by')::date, p_as_of)),
             'action', jsonb_build_object('route', 'immo-contract', 'entity_type', 'contract', 'entity_id', (i ->> 'contract_id')::integer))), '[]'::jsonb)
      INTO v_res
      FROM jsonb_array_elements(immo_insurance_deadlines(p_as_of, COALESCE(immo_pj_int(p_filter, 'horizon_days'), 180)) -> 'items') i
      JOIN contracts_immo c ON c.id = (i ->> 'contract_id')::integer
     WHERE (i ->> 'notice_by')::date >= p_as_of - 30 AND (immo_pj_int(p_filter, 'owner_id') IS NULL OR c.owner_id = immo_pj_int(p_filter, 'owner_id'));
    RETURN v_res;
END
$$;

COMMENT ON FUNCTION immo_p9b_light(date, date) IS 'Ampel eines Termins: red überfällig, orange diese Woche, yellow dieser Monat, green später (Grenzen aus den Einstellungen reminder_horizon_week_days und reminder_horizon_month_days)';
COMMENT ON FUNCTION immo_due_registration_confirmation(date, jsonb) IS 'Erinnerungsquelle: Wohnungsgeberbestätigung nach Einzug ausstehend (Frist der Übergabe)';
COMMENT ON FUNCTION immo_due_utility_statement(date, jsonb) IS 'Erinnerungsquelle: Abrechnungsfrist nach § 556 Abs. 3 BGB je Abrechnungsgruppe und Jahr mit Ampel; Monate aus dem Rechtsparameter';
COMMENT ON FUNCTION immo_due_meter_reading(date, jsonb) IS 'Erinnerungsquelle: offene Ablesebitten und Ablesedurchläufe im Vorlauf';
COMMENT ON FUNCTION immo_due_plausibility(date, jsonb) IS 'Erinnerungsquelle: offene Plausibilitätsbefunde der Messstellen, ein Eintrag je Messstelle';
COMMENT ON FUNCTION immo_due_bank_unmatched(date, jsonb) IS 'Erinnerungsquelle: nicht zugeordnete Bankumsätze (erfasst, mit offenem Restbetrag) je Eigentümer';
COMMENT ON FUNCTION immo_due_loan_special_termination(date, jsonb) IS 'Erinnerungsquelle: spätester Kündigungstermin nach § 489 BGB (Lesart early) im Vorlauf';
COMMENT ON FUNCTION immo_due_speculation_end(date, jsonb) IS 'Erinnerungsquelle: Spekulationsfrist nach § 23 EStG endet im Vorlauf (ohne Selbstnutzungsausnahme)';
COMMENT ON FUNCTION immo_due_property_tax(date, jsonb) IS 'Erinnerungsquelle: unbezahlte Grundsteuerraten fällig oder überfällig';
COMMENT ON FUNCTION immo_due_warranty(date, jsonb) IS 'Erinnerungsquelle: Gewährleistungsende im Vorlauf (Fristenliste des Pakets 4)';
COMMENT ON FUNCTION immo_due_insurance_notice(date, jsonb) IS 'Erinnerungsquelle: Kündigungsfrist einer Versicherung vor der Hauptfälligkeit';

-- ---------------------------------------------------------------------------
-- I: Gewinnanzeige für alle sichtbaren Eigentümer (API-Alias getImmoProfitBadge)
-- ---------------------------------------------------------------------------

-- Ohne owner_id: Summe über alle Eigentümer, für die der Mitarbeiter das Recht ledger.view_profit hat
CREATE OR REPLACE FUNCTION immo_api_profit_badge_all(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_emp integer;
    v_year integer := COALESCE(immo_pj_int(p, 'year'), extract(year FROM CURRENT_DATE)::integer);
    v_owner integer := immo_pj_int(p, 'owner_id');
    v_building integer := immo_pj_int(p, 'building_id');
    v_basis text := immo_pj_text(p, 'basis');
    o record;
    b jsonb;
    v_by jsonb := '[]'::jsonb;
    v_profit numeric := 0;
    v_prev numeric := 0;
    v_has_prev boolean := false;
    v_fc numeric := 0;
    v_has_fc boolean := false;
    v_m0 date := date_trunc('month', CURRENT_DATE)::date;
    v_month numeric := 0;
    v_pl jsonb;
    v_light text;
    v_n integer := 0;
BEGIN
    PERFORM immo_require_user();
    v_emp := immo_current_employee();
    IF v_owner IS NOT NULL THEN PERFORM immo_require(v_emp, 'ledger.view_profit', v_owner, NULL, NULL); END IF;
    -- das Haus muss unabhängig vom Eigentümer erlaubt sein und zu den Eigentümern gehören (sonst zeigte ein eigener Eigentümer das Ergebnis eines fremden Hauses)
    IF v_building IS NOT NULL THEN PERFORM immo_require(v_emp, 'ledger.view_profit', NULL, v_building, NULL); END IF;
    FOR o IN SELECT ow.id, ow.short_name FROM owners_immo ow
              WHERE (v_owner IS NULL OR ow.id = v_owner) AND (ow.valid_to IS NULL OR ow.valid_to >= make_date(v_year, 1, 1)) AND ow.valid_from <= make_date(v_year, 12, 31)
                AND immo_owner_visible(ow.id, v_emp) AND immo_user_can(v_emp, 'ledger.view_profit', ow.id, v_building, NULL)
              ORDER BY ow.id LOOP
        b := immo_profit_badge(o.id, v_year, v_building, v_basis);
        v_n := v_n + 1;
        v_profit := v_profit + COALESCE((b ->> 'profit')::numeric, 0);
        IF b ->> 'prev_year_profit' IS NOT NULL THEN v_prev := v_prev + (b ->> 'prev_year_profit')::numeric; v_has_prev := true; END IF;
        IF b -> 'forecast' ->> 'profit' IS NOT NULL THEN v_fc := v_fc + (b -> 'forecast' ->> 'profit')::numeric; v_has_fc := true; END IF;
        IF v_year = extract(year FROM CURRENT_DATE)::integer THEN
            v_pl := immo_pl(o.id, v_m0, (v_m0 + interval '1 month - 1 day')::date, COALESCE(b ->> 'basis', 'cash'), v_building, false, false);
            v_month := v_month + COALESCE((v_pl ->> 'profit')::numeric, 0);
        END IF;
        v_by := v_by || jsonb_build_object('owner_id', o.id, 'short_name', o.short_name, 'profit', b -> 'profit', 'prev_year', b -> 'prev_year_profit',
                                           'traffic_light', b -> 'traffic_light', 'forecast', b -> 'forecast');
    END LOOP;
    IF v_n = 0 AND v_owner IS NULL THEN PERFORM immo_raise('forbidden', 'Kein sichtbarer Eigentümer mit dem Recht auf die Gewinnanzeige', jsonb_build_object('action', 'ledger.view_profit')); END IF;
    v_light := CASE WHEN v_profit < 0 THEN 'red' WHEN v_has_prev AND v_prev <> 0 AND v_profit < v_prev * 0.9 THEN 'amber' ELSE 'green' END;
    RETURN immo_ok(jsonb_build_object('profit', v_profit, 'year', v_year,
        'month', CASE WHEN v_year = extract(year FROM CURRENT_DATE)::integer THEN jsonb_build_object('month', extract(month FROM CURRENT_DATE)::integer, 'profit', v_month) END,
        'traffic_light', v_light, 'forecast', CASE WHEN v_has_fc THEN v_fc END, 'prev_year', CASE WHEN v_has_prev THEN v_prev END, 'by_owner', v_by));
END
$$;
COMMENT ON FUNCTION immo_api_profit_badge_all(jsonb) IS 'Immo-API (getImmoProfitBadge): Gewinnanzeige {owner_id?, year?, building_id?, basis?}; ohne Eigentümer die Summe aller sichtbaren Eigentümer mit Aufschlüsselung by_owner';

-- ---------------------------------------------------------------------------
-- H: Aufbewahrungsfristen bestehender Mandanten (Seeds gelten nur für neue Datenbanken, do_nothing)
-- ---------------------------------------------------------------------------
DO $$
BEGIN
    UPDATE document_types_immo SET retention_years = 8, retention_anchor_code = 'doc_year_end',
           retention_basis = 'E-Rechnung ist Buchungsbeleg (§ 147 Abs. 1 Nr. 4 AO, Frist 8 Jahre seit dem Bürokratieentlastungsgesetz IV); Status: to_verify'
     WHERE code = 'einvoice' AND retention_years IS NULL;
    UPDATE document_types_immo SET retention_years = 8, retention_anchor_code = 'doc_year_end',
           retention_basis = 'Hausgeldabrechnung als Buchungsbeleg des Eigentümers (§ 147 Abs. 1 Nr. 4 AO); Status: to_verify'
     WHERE code = 'hausgeld_statement' AND retention_years IS NULL;
    UPDATE document_types_immo SET retention_years = 6, retention_anchor_code = 'doc_year_end',
           retention_basis = 'Behördenbescheid als sonstige Unterlage (§ 147 Abs. 1 Nr. 5 AO), Bescheide zur Steuer mindestens bis zur Bestandskraft; Status: to_verify'
     WHERE code = 'authority_notice' AND retention_years IS NULL;
END
$$;
