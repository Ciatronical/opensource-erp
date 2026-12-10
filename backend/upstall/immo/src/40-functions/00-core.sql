CREATE OR REPLACE FUNCTION immo_touch_row() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_emp integer;
BEGIN
    v_emp := NULLIF(current_setting('oserp.employee_id', true), '')::integer;
    IF TG_OP = 'INSERT' THEN
        NEW.created_at := COALESCE(NEW.created_at, now());
        NEW.created_by := COALESCE(NEW.created_by, v_emp);
    ELSIF COALESCE(current_setting('oserp.import_mode', true), '') = 'on' THEN
        RETURN NEW;
    ELSE
        NEW.created_at := OLD.created_at;
        NEW.created_by := OLD.created_by;
        NEW.updated_at := now();
        NEW.updated_by := COALESCE(v_emp, NEW.updated_by);
    END IF;
    RETURN NEW;
END
$$;

CREATE OR REPLACE FUNCTION immo_check_no_overlap() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_keys text[] := string_to_array(TG_ARGV[0], ',');
    v_new  jsonb := to_jsonb(NEW);
    v_from date := (to_jsonb(NEW) ->> 'valid_from')::date;
    v_to   date := COALESCE((to_jsonb(NEW) ->> 'valid_to')::date, 'infinity'::date);
    v_sql  text;
    v_key  text;
    v_hit  text;
BEGIN
    IF v_from IS NULL THEN
        RETURN NEW;
    END IF;
    v_sql := format('SELECT t.id::text FROM %I.%I t WHERE t.valid_from <= $1 AND COALESCE(t.valid_to, ''infinity''::date) >= $2', TG_TABLE_SCHEMA, TG_TABLE_NAME);
    FOREACH v_key IN ARRAY v_keys LOOP
        v_key := btrim(v_key);
        v_sql := v_sql || format(' AND t.%I::text IS NOT DISTINCT FROM %L', v_key, v_new ->> v_key);
    END LOOP;
    IF v_new ->> 'id' IS NOT NULL THEN
        v_sql := v_sql || format(' AND t.id::text <> %L', v_new ->> 'id');
    END IF;
    EXECUTE v_sql || ' LIMIT 1' INTO v_hit USING v_to, v_from;
    IF v_hit IS NOT NULL THEN
        RAISE EXCEPTION 'Zeitraum überschneidet sich mit Datensatz % in % (Schlüssel: %)', v_hit, TG_TABLE_NAME, TG_ARGV[0]
            USING ERRCODE = '23P01';
    END IF;
    RETURN NEW;
END
$$;

CREATE OR REPLACE FUNCTION immo_check_entity_ref() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_cols  text[] := string_to_array(COALESCE(TG_ARGV[0], 'entity_type,entity_id'), ',');
    v_new   jsonb := to_jsonb(NEW);
    v_type  text := v_new ->> btrim(v_cols[1]);
    v_id    text := v_new ->> btrim(v_cols[2]);
    v_table text;
    v_pk    text;
    v_found integer;
BEGIN
    IF v_type IS NULL AND v_id IS NULL THEN
        RETURN NEW;
    END IF;
    SELECT e.table_name, COALESCE(e.pk_column, 'id') INTO v_table, v_pk FROM entity_types_immo e WHERE e.code = v_type;
    IF v_table IS NULL THEN
        RAISE EXCEPTION 'Unbekannter Entitätstyp %', v_type USING ERRCODE = '23503';
    END IF;
    IF to_regclass(v_table) IS NULL THEN
        RETURN NEW;
    END IF;
    EXECUTE format('SELECT 1 FROM %I t WHERE t.%I::text = %L LIMIT 1', v_table, v_pk, v_id) INTO v_found;
    IF v_found IS NULL THEN
        RAISE EXCEPTION 'Entität % mit Schlüssel % existiert nicht in %', v_type, v_id, v_table USING ERRCODE = '23503';
    END IF;
    RETURN NEW;
END
$$;

CREATE OR REPLACE FUNCTION immo_attach_standard_triggers(p_table text, p_overlap_keys text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF to_regclass(p_table) IS NULL THEN
        RAISE EXCEPTION 'Tabelle % existiert nicht', p_table;
    END IF;
    IF EXISTS (SELECT 1 FROM information_schema.columns c WHERE c.table_schema = 'public' AND c.table_name = p_table AND c.column_name = 'updated_at') THEN
        EXECUTE format('DROP TRIGGER IF EXISTS %I ON %I', 'trg_' || p_table || '_touch', p_table);
        EXECUTE format('CREATE TRIGGER %I BEFORE INSERT OR UPDATE ON %I FOR EACH ROW EXECUTE FUNCTION immo_touch_row()', 'trg_' || p_table || '_touch', p_table);
    END IF;
    IF p_overlap_keys IS NOT NULL THEN
        EXECUTE format('DROP TRIGGER IF EXISTS %I ON %I', 'trg_' || p_table || '_overlap', p_table);
        EXECUTE format('CREATE TRIGGER %I BEFORE INSERT OR UPDATE ON %I FOR EACH ROW EXECUTE FUNCTION immo_check_no_overlap(%L)', 'trg_' || p_table || '_overlap', p_table, p_overlap_keys);
    END IF;
END
$$;

CREATE OR REPLACE FUNCTION immo_party_name(p_party_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT COALESCE(
        (SELECT n.name FROM party_names_immo n
          WHERE n.party_id = p_party_id AND n.name_kind_code = 'legal'
            AND n.valid_from <= p_on AND (n.valid_to IS NULL OR n.valid_to >= p_on)
          ORDER BY n.valid_from DESC LIMIT 1),
        (SELECT c.name FROM parties_immo p JOIN customer c ON c.id = p.customer_id WHERE p.id = p_party_id),
        (SELECT v.name FROM parties_immo p JOIN vendor v ON v.id = p.vendor_id WHERE p.id = p_party_id)
    )
$$;

CREATE OR REPLACE FUNCTION immo_metric_value(p_metric_type_code text, p_on date, p_unit_id integer DEFAULT NULL, p_building_id integer DEFAULT NULL, p_plot_id integer DEFAULT NULL, p_room_id integer DEFAULT NULL) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT m.value FROM unit_metrics_immo m
     WHERE m.metric_type_code = p_metric_type_code
       AND m.unit_id IS NOT DISTINCT FROM p_unit_id
       AND m.building_id IS NOT DISTINCT FROM p_building_id
       AND m.plot_id IS NOT DISTINCT FROM p_plot_id
       AND m.room_id IS NOT DISTINCT FROM p_room_id
       AND m.valid_from <= p_on AND (m.valid_to IS NULL OR m.valid_to >= p_on)
     ORDER BY m.valid_from DESC LIMIT 1
$$;

CREATE OR REPLACE FUNCTION immo_item_amount_on(p_contract_id integer, p_item_type_code text, p_on date DEFAULT CURRENT_DATE) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT SUM(i.amount) FROM contract_items_immo i
     WHERE i.contract_id = p_contract_id AND i.item_type_code = p_item_type_code AND NOT i.is_planned
       AND i.valid_from <= p_on AND (i.valid_to IS NULL OR i.valid_to >= p_on)
$$;

CREATE OR REPLACE FUNCTION immo_unit_status(p_unit_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT COALESCE(
        (SELECT o.occupancy_status_code FROM occupancies_immo o
          WHERE o.unit_id = p_unit_id AND o.valid_from <= p_on AND (o.valid_to IS NULL OR o.valid_to >= p_on)
          ORDER BY o.valid_from DESC LIMIT 1),
        (SELECT 'let'::text FROM contract_objects_immo co
           JOIN contracts_immo c ON c.id = co.contract_id
           JOIN contract_types_immo ct ON ct.code = c.contract_type_code
          WHERE co.unit_id = p_unit_id AND ct.occupies_object
            AND c.status_code NOT IN ('draft', 'offered', 'cancelled')
            AND co.valid_from <= p_on AND (co.valid_to IS NULL OR co.valid_to >= p_on)
            AND c.valid_from <= p_on AND (c.valid_to IS NULL OR c.valid_to >= p_on)
          LIMIT 1),
        'vacant'
    )
$$;

CREATE OR REPLACE FUNCTION immo_region_chain(p_code text) RETURNS text[] LANGUAGE sql STABLE AS $$
    WITH RECURSIVE r(code, parent_code, depth) AS (
        SELECT g.code, g.parent_code, 0 FROM regions_immo g WHERE g.code = p_code
        UNION ALL
        SELECT g.code, g.parent_code, r.depth + 1 FROM regions_immo g JOIN r ON g.code = r.parent_code WHERE r.depth < 10
    )
    SELECT COALESCE(array_agg(code ORDER BY depth), ARRAY[]::text[]) FROM r
$$;

SELECT immo_attach_standard_triggers('parties_immo');

SELECT immo_attach_standard_triggers('party_names_immo', 'party_id,name_kind_code');

SELECT immo_attach_standard_triggers('party_addresses_immo', 'party_id,address_type_code');

SELECT immo_attach_standard_triggers('party_contacts_immo');

SELECT immo_attach_standard_triggers('party_bank_accounts_immo', 'party_id,iban');

SELECT immo_attach_standard_triggers('party_members_immo', 'party_id,member_party_id');

SELECT immo_attach_standard_triggers('owners_immo');

SELECT immo_attach_standard_triggers('owner_tax_profiles_immo', 'owner_id');

SELECT immo_attach_standard_triggers('plots_immo');

SELECT immo_attach_standard_triggers('parcels_immo', 'plot_id,cadastral_district,flur,parcel_no');

SELECT immo_attach_standard_triggers('buildings_immo');

SELECT immo_attach_standard_triggers('plot_buildings_immo', 'plot_id,building_id');

SELECT immo_attach_standard_triggers('units_immo');

SELECT immo_attach_standard_triggers('rooms_immo');

SELECT immo_attach_standard_triggers('unit_metrics_immo', 'metric_type_code,plot_id,building_id,unit_id,room_id');

SELECT immo_attach_standard_triggers('ownerships_immo', 'plot_id,building_id,unit_id,holder_owner_id,holder_party_id');

SELECT immo_attach_standard_triggers('billing_groups_immo');

SELECT immo_attach_standard_triggers('billing_group_members_immo', 'billing_group_id,plot_id,building_id,unit_id');

SELECT immo_attach_standard_triggers('contracts_immo');

SELECT immo_attach_standard_triggers('contract_parties_immo', 'contract_id,party_id,role_type_code');

SELECT immo_attach_standard_triggers('contract_objects_immo', 'contract_id,unit_id,plot_id,building_id,parcel_id,room_id,asset_id');

SELECT immo_attach_standard_triggers('contract_items_immo', 'contract_id,item_type_code,position_no,contract_object_id,is_planned');

SELECT immo_attach_standard_triggers('occupancies_immo', 'unit_id,contract_id');

SELECT immo_attach_standard_triggers('plot_tenures_immo', 'plot_id,tenure_type_code,owner_id');

SELECT immo_attach_standard_triggers('party_roles_immo');

DROP VIEW IF EXISTS contract_object_conflicts_immo CASCADE;

DROP VIEW IF EXISTS units_status_today_immo CASCADE;

DROP VIEW IF EXISTS unit_metrics_current_immo CASCADE;

DROP VIEW IF EXISTS contract_items_current_immo CASCADE;

DROP VIEW IF EXISTS parties_current_immo CASCADE;

CREATE VIEW parties_current_immo AS
SELECT p.id, p.party_type_code, p.customer_id, p.vendor_id,
       immo_party_name(p.id, CURRENT_DATE) AS name,
       p.birth_date, p.country, p.active, p.is_demo
  FROM parties_immo p;

CREATE VIEW contract_items_current_immo AS
SELECT i.*, t.name AS item_type_name, t.is_net_cold_rent AS type_is_net_cold_rent, t.is_prepayment, t.is_flat_rate,
       t.is_settlement_relevant, t.is_inclusive_rent
  FROM contract_items_immo i
  JOIN contract_item_types_immo t ON t.code = i.item_type_code
 WHERE NOT i.is_planned
   AND i.valid_from <= CURRENT_DATE AND (i.valid_to IS NULL OR i.valid_to >= CURRENT_DATE);

CREATE VIEW unit_metrics_current_immo AS
SELECT m.*, t.name AS metric_type_name, t.is_key_value
  FROM unit_metrics_immo m
  JOIN metric_types_immo t ON t.code = m.metric_type_code
 WHERE m.valid_from <= CURRENT_DATE AND (m.valid_to IS NULL OR m.valid_to >= CURRENT_DATE);

CREATE VIEW units_status_today_immo AS
SELECT u.id AS unit_id, u.building_id, u.plot_id, u.unit_type_code, immo_unit_status(u.id, CURRENT_DATE) AS occupancy_status_code
  FROM units_immo u
 WHERE u.valid_from <= CURRENT_DATE AND (u.valid_to IS NULL OR u.valid_to >= CURRENT_DATE);

CREATE VIEW contract_object_conflicts_immo AS
SELECT a.id AS object_a_id, b.id AS object_b_id, ca.id AS contract_a_id, cb.id AS contract_b_id,
       COALESCE(a.unit_id, a.room_id, a.parcel_id, a.building_id, a.plot_id) AS target_id,
       GREATEST(a.valid_from, b.valid_from) AS overlap_from,
       LEAST(COALESCE(a.valid_to, ca.valid_to, 'infinity'::date), COALESCE(b.valid_to, cb.valid_to, 'infinity'::date)) AS overlap_to
  FROM contract_objects_immo a
  JOIN contract_objects_immo b ON a.id < b.id AND a.contract_id <> b.contract_id
  JOIN contracts_immo ca ON ca.id = a.contract_id
  JOIN contracts_immo cb ON cb.id = b.contract_id
  JOIN contract_types_immo ta ON ta.code = ca.contract_type_code
  JOIN contract_types_immo tb ON tb.code = cb.contract_type_code
 WHERE a.is_exclusive AND b.is_exclusive
   AND ta.occupies_object AND tb.occupies_object
   AND ca.status_code NOT IN ('draft', 'offered', 'cancelled')
   AND cb.status_code NOT IN ('draft', 'offered', 'cancelled')
   AND ca.parent_contract_id IS DISTINCT FROM cb.id AND cb.parent_contract_id IS DISTINCT FROM ca.id
   AND a.valid_from <= COALESCE(b.valid_to, cb.valid_to, 'infinity'::date) AND b.valid_from <= COALESCE(a.valid_to, ca.valid_to, 'infinity'::date)
   AND (
        (a.unit_id IS NOT NULL AND a.unit_id = b.unit_id)
        OR (a.room_id IS NOT NULL AND a.room_id = b.room_id)
        OR (a.parcel_id IS NOT NULL AND a.parcel_id = b.parcel_id AND a.area_m2 IS NULL AND b.area_m2 IS NULL)
        OR (a.building_id IS NOT NULL AND a.building_id = b.building_id AND a.area_m2 IS NULL AND b.area_m2 IS NULL)
        OR (a.plot_id IS NOT NULL AND a.plot_id = b.plot_id AND a.area_m2 IS NULL AND b.area_m2 IS NULL)
   );

COMMENT ON FUNCTION immo_touch_row() IS 'Trigger: setzt created_at, created_by, updated_at, updated_by der Standardspalten';

COMMENT ON FUNCTION immo_check_no_overlap() IS 'Trigger: verbietet überlappende Zeiträume derselben Schlüsselkombination; Argument = kommagetrennte Schlüsselspalten';

COMMENT ON FUNCTION immo_check_entity_ref() IS 'Trigger: prüft polymorphe Verweise (entity_type, entity_id) gegen entity_types_immo und die Zieltabelle';

COMMENT ON FUNCTION immo_attach_standard_triggers(text, text) IS 'Hängt Zeitstempel- und Überlappungs-Trigger an eine Tabelle; wiederholbar';

COMMENT ON FUNCTION immo_party_name(integer, date) IS 'Rechtlicher Name einer Person zum Stichtag';

COMMENT ON FUNCTION immo_metric_value(text, date, integer, integer, integer, integer) IS 'Wert einer Metrik zum Stichtag; Bezug genau einer von Einheit, Haus, Grundstück, Raum';

COMMENT ON FUNCTION immo_item_amount_on(integer, text, date) IS 'Summe der gültigen Vertragspositionen einer Art zum Stichtag (ohne geplante)';

COMMENT ON FUNCTION immo_unit_status(integer, date) IS 'Belegungszustand einer Einheit zum Stichtag: ausdrückliche Belegung, sonst belegender Vertrag, sonst Leerstand';

COMMENT ON FUNCTION immo_region_chain(text) IS 'Gebiet und alle übergeordneten Gebiete, vom Gebiet bis zum Land';

COMMENT ON VIEW parties_current_immo IS 'Personen mit heute gültigem rechtlichem Namen';

COMMENT ON VIEW contract_items_current_immo IS 'Heute gültige, nicht nur geplante Vertragspositionen mit Merkmalen der Positionsart';

COMMENT ON VIEW unit_metrics_current_immo IS 'Heute gültige Metriken';

COMMENT ON VIEW units_status_today_immo IS 'Belegungszustand aller Einheiten heute';

COMMENT ON VIEW contract_object_conflicts_immo IS 'Überschneidende ausschließliche Vertragsgegenstände verschiedener Verträge (Plausibilitätsliste)';

DO $$
DECLARE r record;
BEGIN
    FOR r IN
        SELECT c.table_name
        FROM information_schema.columns c
        JOIN information_schema.tables x ON x.table_schema = c.table_schema AND x.table_name = c.table_name AND x.table_type = 'BASE TABLE'
        WHERE c.table_schema = 'public' AND c.table_name LIKE '%\_immo'
          AND c.column_name IN ('created_at', 'created_by', 'updated_at', 'updated_by')
          AND NOT EXISTS (SELECT 1 FROM pg_trigger g WHERE g.tgname = 'trg_' || c.table_name || '_touch')
        GROUP BY c.table_name HAVING count(*) = 4
        ORDER BY c.table_name
    LOOP
        PERFORM immo_attach_standard_triggers(r.table_name);
    END LOOP;
END
$$;

SELECT immo_attach_standard_triggers('meter_assignments_immo', 'meter_point_id,target_code,unit_id,building_id,plot_id,cost_type_code');

SELECT immo_attach_standard_triggers('meter_terms_immo', 'parent_point_id,child_point_id');

SELECT immo_attach_standard_triggers('alloc_rules_immo', 'plot_id,billing_group_id,building_id,cost_type_code,parent_rule_id,calc_profile_code');

SELECT immo_attach_standard_triggers('loan_terms_immo', 'loan_id');

SELECT immo_attach_standard_triggers('supply_prices_immo', 'contract_id,price_kind_code,register_type_code');

SELECT immo_attach_standard_triggers('meter_holders_immo', 'meter_point_id');

SELECT immo_attach_standard_triggers('unit_usages_immo', 'unit_id');

SELECT immo_attach_standard_triggers('lease_terms_immo', 'contract_id');

SELECT immo_attach_standard_triggers('lease_cost_agreements_immo', 'contract_id,cost_type_code');

SELECT immo_attach_standard_triggers('supply_contract_points_immo', 'contract_id,meter_point_id');

SELECT immo_attach_standard_triggers('cost_type_rules_immo', 'cost_type_code,usage_class_code');

CREATE OR REPLACE FUNCTION immo_raise(p_code text, p_text text DEFAULT NULL, p_params jsonb DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'IMMO_' || upper(p_code),
        DETAIL = jsonb_build_object('text', p_text, 'params', p_params)::text;
END
$$;

CREATE OR REPLACE FUNCTION immo_ok(p_payload jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
    SELECT jsonb_build_object('ok', true) || COALESCE(p_payload, '{}'::jsonb)
$$;

CREATE OR REPLACE FUNCTION immo_guard_locked_settlement() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_row    jsonb;
    v_old    jsonb;
    v_sid    integer;
    v_locked boolean;
    v_allowed text[] := string_to_array(COALESCE(TG_ARGV[0], ''), ',') || ARRAY['updated_at', 'updated_by'];
BEGIN
    IF current_setting('oserp.allow_locked_write', true) = 'on' THEN
        RETURN COALESCE(NEW, OLD);
    END IF;
    IF TG_OP = 'DELETE' THEN v_row := to_jsonb(OLD); ELSE v_row := to_jsonb(NEW); END IF;
    IF TG_TABLE_NAME = 'settlements_immo' THEN
        IF TG_OP = 'INSERT' THEN RETURN NEW; END IF;
        v_locked := COALESCE(OLD.is_locked, false);
        v_sid := OLD.id;
    ELSE
        v_sid := (v_row ->> 'settlement_id')::integer;
        IF v_sid IS NULL AND (v_row -> 'settlement_tenant_id') IS NOT NULL THEN
            SELECT t.settlement_id INTO v_sid FROM settlement_tenants_immo t WHERE t.id = (v_row ->> 'settlement_tenant_id')::integer;
        END IF;
        SELECT s.is_locked INTO v_locked FROM settlements_immo s WHERE s.id = v_sid;
    END IF;
    IF COALESCE(v_locked, false) THEN
        IF TG_OP = 'UPDATE' THEN
            v_old := to_jsonb(OLD);
            IF (v_row - v_allowed) = (v_old - v_allowed) THEN
                RETURN NEW;
            END IF;
        END IF;
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'IMMO_LOCKED',
            DETAIL = jsonb_build_object('text', 'Abrechnung ist festgeschrieben', 'settlement_id', v_sid)::text;
    END IF;
    RETURN COALESCE(NEW, OLD);
END
$$;

CREATE OR REPLACE FUNCTION immo_check_adjustment_pair() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_sum numeric;
BEGIN
    IF NEW.pair_key IS NOT NULL THEN
        SELECT COALESCE(SUM(a.amount), 0) INTO v_sum FROM settlement_adjustments_immo a WHERE a.settlement_id = NEW.settlement_id AND a.pair_key = NEW.pair_key;
        IF v_sum <> 0 THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'IMMO_ADJUSTMENT_PAIR',
                DETAIL = jsonb_build_object('text', 'Die Handkorrekturen eines Paares müssen sich auf null summieren', 'pair_key', NEW.pair_key, 'sum', v_sum)::text;
        END IF;
    END IF;
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_guard_contract_delete() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.status_code <> 'draft' AND NOT COALESCE(OLD.is_demo, false) AND COALESCE(current_setting('oserp.allow_contract_delete', true), '') <> 'on' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'IMMO_CONTRACT_NOT_DELETABLE',
            DETAIL = jsonb_build_object('text', 'Nur Entwürfe und Demo-Verträge sind löschbar; sonst beenden oder stornieren', 'contract_id', OLD.id)::text;
    END IF;
    RETURN OLD;
END
$$;

CREATE OR REPLACE FUNCTION immo_check_function_name() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_ARGV[0] IS NOT NULL AND (to_jsonb(NEW) ->> TG_ARGV[0]) IS NOT NULL AND (to_jsonb(NEW) ->> TG_ARGV[0]) !~ '^immo_[a-z0-9_]+$' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'IMMO_FUNCTION_NAME',
            DETAIL = jsonb_build_object('text', 'Funktionsname muss mit immo_ beginnen und darf nur Kleinbuchstaben, Ziffern und Unterstriche enthalten', 'value', to_jsonb(NEW) ->> TG_ARGV[0])::text;
    END IF;
    RETURN NEW;
END
$$;

CREATE OR REPLACE FUNCTION immo_cleanup_entity_refs() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_type text;
BEGIN
    SELECT e.code INTO v_type FROM entity_types_immo e WHERE e.table_name = TG_TABLE_NAME AND COALESCE(e.pk_column, 'id') = 'id';
    IF v_type IS NOT NULL THEN
        DELETE FROM document_links_immo WHERE entity_type = v_type AND entity_id = OLD.id;
        DELETE FROM notes_immo WHERE entity_type = v_type AND entity_id = OLD.id;
        DELETE FROM communication_links_immo WHERE entity_type = v_type AND entity_id = OLD.id;
        DELETE FROM deadlines_immo WHERE entity_type = v_type AND entity_id = OLD.id AND status_code <> 'done';
        DELETE FROM clarifications_immo WHERE entity_type = v_type AND entity_id = OLD.id;
    END IF;
    RETURN OLD;
END
$$;

CREATE OR REPLACE FUNCTION immo_api(p_function text, p_payload jsonb DEFAULT '{}'::jsonb, p_employee_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_def api_functions_immo%ROWTYPE;
    v_res jsonb;
    v_state text; v_msg text; v_detail text; v_col text; v_con text; v_tab text; v_field text; v_code text; v_text text;
BEGIN
    SELECT * INTO v_def FROM api_functions_immo WHERE function_name = p_function AND active;
    IF NOT FOUND OR p_function !~ '^immo_[a-z0-9_]+$' OR to_regprocedure(p_function || '(jsonb)') IS NULL THEN
        PERFORM immo_raise('function_unknown', 'Unbekannte oder nicht freigegebene Funktion', jsonb_build_object('function', p_function));
    END IF;
    PERFORM set_config('oserp.employee_id', COALESCE(p_employee_id::text, ''), true);
    BEGIN
        EXECUTE format('SELECT %I($1)', p_function) INTO v_res USING COALESCE(p_payload, '{}'::jsonb);
    EXCEPTION WHEN integrity_constraint_violation OR data_exception THEN
        -- zentrale Übersetzung: Typ-, Fremdschlüssel-, Check-, Eindeutigkeits- und NOT-NULL-Fehler (Klassen 22 und 23) werden zu IMMO_INVALID_INPUT, IMMO_REFERENCE
        -- oder IMMO_DUPLICATE mit Feldbezug; Fachfehler (P0001, IMMO_*) laufen unverändert durch, weil sie nicht in diese Klassen fallen. Werte werden nie zurückgegeben.
        GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT, v_detail = PG_EXCEPTION_DETAIL, v_col = COLUMN_NAME, v_con = CONSTRAINT_NAME, v_tab = TABLE_NAME;
        v_field := COALESCE(NULLIF(v_col, ''), substring(COALESCE(v_detail, '') FROM 'Key \(([^)=]+)\)'), substring(v_msg FROM 'column "([^"]+)"'));
        IF v_field IS NOT NULL AND v_field !~ '^[a-z_][a-z0-9_, ]*$' THEN v_field := NULL; END IF;
        v_code := CASE v_state WHEN '23503' THEN 'reference' WHEN '23505' THEN 'duplicate' WHEN '23P01' THEN 'duplicate' ELSE 'invalid_input' END;
        v_text := CASE v_code WHEN 'reference' THEN 'Der Verweis zeigt auf einen Datensatz, den es nicht gibt, oder der Datensatz wird noch gebraucht'
                              WHEN 'duplicate' THEN 'Dieser Eintrag existiert bereits oder kollidiert mit einem vorhandenen'
                              ELSE 'Die Eingabe ist ungültig (Pflichtfeld fehlt, Typ, Länge oder Wertebereich stimmt nicht)' END;
        PERFORM immo_raise(v_code, v_text, jsonb_strip_nulls(jsonb_build_object('field', v_field, 'constraint', NULLIF(v_con, ''), 'table', NULLIF(v_tab, ''), 'sqlstate', v_state)));
    WHEN OTHERS THEN
        -- alles Übrige (Programmfehler, Kardinalität, fehlende Objekte): nie als Rohfehler nach außen. Fachfehler (IMMO_*), Sperren, Abbrüche und Ressourcenfehler
        -- laufen unverändert durch, damit Wiederholung und Abbruch weiter möglich sind. Der Originaltext geht nur ins Serverprotokoll, nie in die Antwort.
        GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
        IF (v_state = 'P0001' AND v_msg LIKE 'IMMO\_%') OR v_state LIKE '40%' OR v_state LIKE '53%' OR v_state LIKE '55%' OR v_state LIKE '57%' OR v_state LIKE 'XX%' THEN
            RAISE;
        END IF;
        RAISE LOG 'immo_api % : % (%)', p_function, v_msg, v_state;
        PERFORM immo_raise('internal', 'Interner Fehler bei der Verarbeitung; der Vorgang wurde nicht ausgeführt', jsonb_build_object('function', p_function, 'sqlstate', v_state));
    END;
    RETURN v_res;
END
$$;

COMMENT ON FUNCTION immo_api(text, jsonb, integer) IS 'Einziger Eintrittspunkt der PHP-Schicht: ruft eine in api_functions_immo freigegebene Fachfunktion (jsonb nach jsonb) auf und setzt die Benutzerkennung der Sitzung (oserp.employee_id)';

DROP VIEW IF EXISTS building_owners_immo CASCADE;

CREATE VIEW building_owners_immo AS
SELECT b.id AS building_id, o.holder_owner_id AS owner_id, o.valid_from, o.valid_to
  FROM buildings_immo b JOIN ownerships_immo o ON o.building_id = b.id AND o.holder_owner_id IS NOT NULL
UNION ALL
SELECT pb.building_id, o.holder_owner_id, GREATEST(o.valid_from, pb.valid_from), LEAST(COALESCE(o.valid_to, 'infinity'::date), COALESCE(pb.valid_to, 'infinity'::date))
  FROM plot_buildings_immo pb JOIN ownerships_immo o ON o.plot_id = pb.plot_id AND o.holder_owner_id IS NOT NULL;

-- Sichtbarkeit: dieselbe Regel wie die Rechteprüfung der Plattform (immo_user_can). Solange der Mandant offen ist (keine Geltungsbereiche
-- angelegt und rights_enforced aus, immo_rights_open) sieht jeder angemeldete Mitarbeiter alles; sobald Geltungsbereiche bestehen,
-- zählen nur die gültigen Zeilen des Mitarbeiters mit einer Rolle des Moduls (kein Portal). Ohne Zeile: nichts. Ohne Mitarbeiter
-- (Wartung, Cron) gilt die Prüfung als bestanden. LANGUAGE plpgsql, weil immo_rights_open erst in p5 definiert wird.
CREATE OR REPLACE FUNCTION immo_owner_visible(p_owner_id integer, p_employee_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS boolean LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF p_employee_id IS NULL OR immo_rights_open() THEN RETURN true; END IF;
    RETURN EXISTS (
        SELECT 1 FROM user_scopes_immo s JOIN module_roles_immo r ON r.code = s.role_code AND r.active AND NOT r.is_portal
         WHERE s.employee_id = p_employee_id AND s.valid_from <= p_on AND (s.valid_to IS NULL OR s.valid_to >= p_on)
           AND ((s.owner_id IS NULL AND s.plot_id IS NULL AND s.building_id IS NULL)
                OR s.owner_id = p_owner_id
                OR (s.building_id IS NOT NULL AND EXISTS (SELECT 1 FROM building_owners_immo bo WHERE bo.building_id = s.building_id AND bo.owner_id = p_owner_id
                                                           AND bo.valid_from <= p_on AND (bo.valid_to IS NULL OR bo.valid_to >= p_on)))
                OR (s.plot_id IS NOT NULL AND EXISTS (SELECT 1 FROM ownerships_immo o WHERE o.plot_id = s.plot_id AND o.holder_owner_id = p_owner_id
                                                       AND o.valid_from <= p_on AND (o.valid_to IS NULL OR o.valid_to >= p_on)))));
END
$$;

CREATE OR REPLACE FUNCTION immo_building_visible(p_building_id integer, p_employee_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS boolean LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF p_employee_id IS NULL OR immo_rights_open() THEN RETURN true; END IF;
    RETURN EXISTS (
        SELECT 1 FROM user_scopes_immo s JOIN module_roles_immo r ON r.code = s.role_code AND r.active AND NOT r.is_portal
         WHERE s.employee_id = p_employee_id AND s.valid_from <= p_on AND (s.valid_to IS NULL OR s.valid_to >= p_on)
           AND ((s.owner_id IS NULL AND s.plot_id IS NULL AND s.building_id IS NULL)
                OR s.building_id = p_building_id
                OR (s.plot_id IS NOT NULL AND EXISTS (SELECT 1 FROM plot_buildings_immo pb WHERE pb.plot_id = s.plot_id AND pb.building_id = p_building_id))
                OR (s.owner_id IS NOT NULL AND EXISTS (SELECT 1 FROM building_owners_immo bo WHERE bo.building_id = p_building_id AND bo.owner_id = s.owner_id
                                                        AND bo.valid_from <= p_on AND (bo.valid_to IS NULL OR bo.valid_to >= p_on)))));
END
$$;

-- Kalendertag eines Zeitstempels in der festen Zeitzone der Einstellung send_timezone (Standard Europe/Berlin), unabhängig von der Zeitzone der Sitzung oder des Servers.
-- Gilt für Absende-, Zugangs- und Empfangsdatum von Schreiben und Versand; eine unbekannte Zeitzone ergibt Europe/Berlin.
CREATE OR REPLACE FUNCTION immo_local_date(p_ts timestamptz) RETURNS date LANGUAGE plpgsql STABLE AS $$
DECLARE v_tz text;
BEGIN
    IF p_ts IS NULL THEN RETURN NULL; END IF;
    BEGIN
        v_tz := COALESCE(NULLIF(btrim(immo_setting('send_timezone')), ''), 'Europe/Berlin');
    EXCEPTION WHEN OTHERS THEN v_tz := 'Europe/Berlin';
    END;
    IF NOT EXISTS (SELECT 1 FROM pg_timezone_names WHERE name = v_tz) THEN v_tz := 'Europe/Berlin'; END IF;
    RETURN (p_ts AT TIME ZONE v_tz)::date;
END
$$;

COMMENT ON FUNCTION immo_local_date(timestamptz) IS 'Kalendertag eines Zeitstempels in der festen Zeitzone der Einstellung send_timezone (Absende- und Zugangsdatum unabhängig von der Serverzeitzone)';

DROP VIEW IF EXISTS settlement_deliveries_immo CASCADE;

CREATE VIEW settlement_deliveries_immo AS
SELECT d.id, d.settlement_tenant_id, d.settlement_id, d.settlement_revision, d.channel_code, d.id AS dispatch_id, d.party_id AS recipient_party_id,
       d.recipient_address_id AS address_id, immo_local_date(d.sent_at) AS sent_on, immo_local_date(d.delivered_at) AS delivered_on, immo_local_date(d.legal_receipt_at) AS legal_receipt_on,
       d.delivery_proof_code AS proof_code, d.proof_reference AS proof_ref, d.document_id, d.proof_document_id, d.status_code
  FROM dispatches_immo d
 WHERE d.settlement_id IS NOT NULL;

DO $$
DECLARE r record;
BEGIN
    FOR r IN SELECT * FROM (VALUES
        ('settlements_immo', 'status_code,note,extra'),
        ('settlement_tenants_immo', 'delivery_status_code,sent_on,delivered_on,objection_until,statement_document_id,note'),
        ('settlement_lines_immo', ''), ('settlement_segments_immo', ''), ('settlement_cost_totals_immo', ''),
        ('settlement_meter_values_immo', ''), ('settlement_adjustments_immo', ''), ('settlement_prepayments_immo', '')
    ) AS v(t, allowed) LOOP
        EXECUTE format('DROP TRIGGER IF EXISTS %I ON %I', 'trg_' || r.t || '_lock', r.t);
        EXECUTE format('CREATE TRIGGER %I BEFORE INSERT OR UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION immo_guard_locked_settlement(%L)', 'trg_' || r.t || '_lock', r.t, r.allowed);
    END LOOP;
    FOR r IN SELECT * FROM (VALUES
        ('document_links_immo', 'entity_type,entity_id'), ('notes_immo', 'entity_type,entity_id'), ('deadlines_immo', 'entity_type,entity_id'),
        ('clarifications_immo', 'entity_type,entity_id'), ('recommendations_immo', 'entity_type,entity_id'), ('communication_links_immo', 'entity_type,entity_id'),
        ('dispatches_immo', 'entity_type,entity_id'), ('generated_documents_immo', 'entity_type,entity_id'), ('compliance_findings_immo', 'entity_type,entity_id'),
        ('documents_immo', 'main_entity_type,main_entity_id'), ('ai_jobs_immo', 'entity_type,entity_id')
    ) AS v(t, cols) LOOP
        EXECUTE format('DROP TRIGGER IF EXISTS %I ON %I', 'trg_' || r.t || '_entity', r.t);
        EXECUTE format('CREATE TRIGGER %I BEFORE INSERT OR UPDATE ON %I FOR EACH ROW EXECUTE FUNCTION immo_check_entity_ref(%L)', 'trg_' || r.t || '_entity', r.t, r.cols);
    END LOOP;
END
$$;

DROP TRIGGER IF EXISTS trg_settlement_adjustments_immo_pair ON settlement_adjustments_immo;

CREATE CONSTRAINT TRIGGER trg_settlement_adjustments_immo_pair AFTER INSERT OR UPDATE ON settlement_adjustments_immo DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION immo_check_adjustment_pair();

DROP TRIGGER IF EXISTS trg_contracts_immo_delete_guard ON contracts_immo;

CREATE TRIGGER trg_contracts_immo_delete_guard BEFORE DELETE ON contracts_immo FOR EACH ROW EXECUTE FUNCTION immo_guard_contract_delete();

DROP TRIGGER IF EXISTS trg_reminder_sources_immo_fn ON reminder_sources_immo;

CREATE TRIGGER trg_reminder_sources_immo_fn BEFORE INSERT OR UPDATE ON reminder_sources_immo FOR EACH ROW EXECUTE FUNCTION immo_check_function_name('function_name');

DROP TRIGGER IF EXISTS trg_recommendation_rules_immo_fn ON recommendation_rules_immo;

CREATE TRIGGER trg_recommendation_rules_immo_fn BEFORE INSERT OR UPDATE ON recommendation_rules_immo FOR EACH ROW EXECUTE FUNCTION immo_check_function_name('trigger_function');

COMMENT ON FUNCTION immo_raise(text, text, jsonb) IS 'Wirft einen Fachfehler: MESSAGE = IMMO_<CODE>, DETAIL = JSON mit Text und Parametern; die PHP-Schicht übersetzt ihn in resultInfo(false, CODE, Text)';

COMMENT ON FUNCTION immo_ok(jsonb) IS 'Einheitlicher Erfolgsrückgabewert der API-Funktionen: {ok: true} zusammengeführt mit dem Nutzinhalt';

COMMENT ON FUNCTION immo_guard_locked_settlement() IS 'Trigger: verbietet Schreiben auf festgeschriebene Abrechnungen und ihre Kinder (Ausnahme: Versandstatusfelder laut Argument, Sitzungsvariable oserp.allow_locked_write = on bei Finalisierung und Entsperren)';

COMMENT ON FUNCTION immo_check_adjustment_pair() IS 'Constraint-Trigger: die Handkorrekturen eines Paares (pair_key) summieren sich je Abrechnung auf null';

COMMENT ON FUNCTION immo_guard_contract_delete() IS 'Trigger: nur Entwürfe und Demo-Verträge sind löschbar';

COMMENT ON FUNCTION immo_check_function_name() IS 'Trigger: Funktionsnamen aus Daten müssen dem Muster immo_<name> folgen (Erlaubnisprüfung vor dynamischem Aufruf)';

COMMENT ON FUNCTION immo_cleanup_entity_refs() IS 'Trigger: entfernt polymorphe Verknüpfungen (Dokumente, Notizen, Fristen, Klärungsfragen) einer gelöschten Entität; Versand, Befunde und Protokolle bleiben als Revisionsmaterial';

COMMENT ON FUNCTION immo_owner_visible(integer, integer, date) IS 'Pflichtweg der Rechteprüfung: darf der Mitarbeiter Daten dieses Eigentümers sehen (offener Mandant ohne Geltungsbereiche = alle, sonst nur laut Geltungsbereich; gleiche Regel wie immo_user_can)';

COMMENT ON FUNCTION immo_building_visible(integer, integer, date) IS 'Pflichtweg der Rechteprüfung: darf der Mitarbeiter dieses Haus sehen (offener Mandant = alle, sonst Eigentümer, Grundstück oder Haus laut Geltungsbereich; gleiche Regel wie immo_user_can)';

COMMENT ON VIEW building_owners_immo IS 'Eigentümer je Haus mit Gültigkeit (direkt oder über das Grundstück); einziger Ableitungspunkt für Rechte';

COMMENT ON VIEW settlement_deliveries_immo IS 'Zustellung der Abrechnungen an Mieter (Sicht auf dispatches_immo mit Abrechnungsbezug)';
