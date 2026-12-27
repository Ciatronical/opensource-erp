-- ============================================================================
-- Paket 6e: Schriftverkehr, Platzhalter, Serienbriefe, Versand und Zugang (A13, A19, Bereich 40)
-- Platzhalter <%code%> und Bausteine <%block:code%> stehen in letter_templates_immo; die Auflösung liest placeholder_catalog_immo.source_path.
-- Ein nicht aufgelöster Platzhalter bleibt im Text stehen und sperrt über LETTER-PLACEHOLDER-UNRESOLVED den Versand (Tor vor dem Versand).
-- Zugang (legal_receipt_at) rechnet nur aus Daten: receipt_rules_immo plus receipt_rule_params_immo (Anker, Werktage), Nachweisart und Kanal.
-- Kein Versandanbieter im SQL: der Versand legt die Versandzeile an (queued) und meldet Rückmeldungen über immo_dispatch_status.
-- ============================================================================

-- Zugangsregeln als Daten: receipt_anchors_immo.p6.csv und receipt_rule_params_immo.p6.csv (Werte sind Vorgaben des Systems, der Kunde ändert sie in der Tabelle; Rechtsstand prüfen)

-- ---------------------------------------------------------------------------------------------------------------------------------------
-- Hilfen: Anschrift, E-Mail, Mieter eines Vertrags
-- ---------------------------------------------------------------------------------------------------------------------------------------

-- Anschrift einer Person am Stichtag: {id, street, zipcode, city, text, complete}; bevorzugt die angegebene Zeile
CREATE OR REPLACE FUNCTION immo_party_address_info(p_party_id integer, p_on date DEFAULT CURRENT_DATE, p_address_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE((SELECT jsonb_build_object('id', a.id, 'street', a.street, 'zipcode', a.zipcode, 'city', a.city, 'country', a.country,
                  'text', concat_ws(', ', NULLIF(btrim(a.street), ''), NULLIF(btrim(concat_ws(' ', a.zipcode, a.city)), '')),
                  'complete', (NULLIF(btrim(a.street), '') IS NOT NULL AND NULLIF(btrim(a.zipcode), '') IS NOT NULL AND NULLIF(btrim(a.city), '') IS NOT NULL),
                  'valid_to', a.valid_to)
              FROM party_addresses_immo a
             WHERE a.party_id = p_party_id AND a.anonymized_on IS NULL AND (a.id = p_address_id OR (a.valid_from <= p_on AND (a.valid_to IS NULL OR a.valid_to >= p_on)))
             ORDER BY (a.id = p_address_id) DESC NULLS LAST, a.valid_from DESC, a.id DESC LIMIT 1),
            jsonb_build_object('id', NULL, 'text', NULL, 'complete', false))
$$;

CREATE OR REPLACE FUNCTION immo_party_email(p_party_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT c.value FROM party_contacts_immo c
     WHERE c.party_id = p_party_id AND c.contact_type_code = 'email' AND c.anonymized_on IS NULL AND c.valid_from <= p_on AND (c.valid_to IS NULL OR c.valid_to >= p_on)
     ORDER BY c.is_preferred DESC NULLS LAST, c.id DESC LIMIT 1
$$;

-- Hauptmieter eines Vertrags am Stichtag (Hauptperson, dann Postempfänger, dann Reihenfolge)
CREATE OR REPLACE FUNCTION immo_contract_tenant(p_contract_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT cp.party_id FROM contract_parties_immo cp
     WHERE cp.contract_id = p_contract_id AND cp.role_type_code IN ('tenant', 'co_tenant', 'lessee') AND COALESCE(cp.valid_from, p_on) <= p_on AND (cp.valid_to IS NULL OR cp.valid_to >= p_on)
     ORDER BY (cp.role_type_code = 'co_tenant'), cp.is_primary DESC NULLS LAST, cp.receives_mail DESC NULLS LAST, cp.id LIMIT 1
$$;

-- ---------------------------------------------------------------------------------------------------------------------------------------
-- Platzhalter und Bausteine
-- ---------------------------------------------------------------------------------------------------------------------------------------

-- Alle einfachen Platzhalter eines Textes (ohne Bausteinverweise)
CREATE OR REPLACE FUNCTION immo_letter_placeholder_codes(p_text text) RETURNS text[] LANGUAGE sql IMMUTABLE AS $$
    SELECT COALESCE(array_agg(DISTINCT m[1] ORDER BY m[1]), ARRAY[]::text[]) FROM regexp_matches(COALESCE(p_text, ''), '<%([a-z0-9_]+)%>', 'g') m
$$;

-- Wert nach Datentyp des Platzhalters für den Text aufbereiten (Datum, Betrag, Prozent, Fläche, Wahrheitswert)
CREATE OR REPLACE FUNCTION immo_letter_format(p_value text, p_type text) RETURNS text LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    n numeric;
    v text;
    v_dec integer := 2;
BEGIN
    IF p_value IS NULL THEN RETURN NULL; END IF;
    IF p_type = 'date' AND p_value ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}' THEN
        RETURN to_char(left(p_value, 10)::date, 'DD.MM.YYYY');
    ELSIF p_type IN ('money', 'percent', 'area', 'decimal', 'number') AND p_value ~ '^-?[0-9]+(\.[0-9]+)?$' THEN
        n := p_value::numeric;
        IF p_type = 'decimal' OR p_type = 'number' THEN v_dec := GREATEST(COALESCE(length(split_part(p_value, '.', 2)), 0), 0); END IF;
        v := to_char(abs(round(n, v_dec)), 'FM999999999990' || CASE WHEN v_dec > 0 THEN '.' || repeat('0', v_dec) ELSE '' END);
        RETURN CASE WHEN n < 0 THEN '-' ELSE '' END || reverse(regexp_replace(reverse(split_part(v, '.', 1)), '([0-9]{3})(?=[0-9])', '\1.', 'g'))
               || CASE WHEN v_dec > 0 THEN ',' || split_part(v, '.', 2) ELSE '' END;
    ELSIF p_type = 'bool' THEN
        RETURN CASE WHEN lower(p_value) IN ('true', 't', 'ja', '1') THEN 'ja' ELSE 'nein' END;
    END IF;
    RETURN p_value;
END
$$;

-- Bausteine <%block:code%> einsetzen (gültige Fassung am Stichtag, Eigentümervorlage vor Systemvorlage); rekursiv bis Tiefe 5.
-- Liefert {text, blocks (verwendete Codes), missing (nicht gefundene Codes)}.
CREATE OR REPLACE FUNCTION immo_letter_expand(p_text text, p_as_of date DEFAULT CURRENT_DATE, p_owner_id integer DEFAULT NULL, p_depth integer DEFAULT 0) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_text text := COALESCE(p_text, '');
    v_blocks text[] := ARRAY[]::text[];
    v_missing text[] := ARRAY[]::text[];
    c text;
    b text;
    v_inner jsonb;
BEGIN
    FOR c IN SELECT DISTINCT m[1] FROM regexp_matches(v_text, '<%block:([a-z0-9_]+)%>', 'g') m LOOP
        SELECT t.body INTO b FROM letter_templates_immo t
         WHERE t.code = c AND t.active AND t.template_kind_code IN ('text_block', 'legal_notice') AND t.valid_from <= p_as_of AND (t.valid_to IS NULL OR t.valid_to >= p_as_of)
           AND (t.owner_id IS NULL OR t.owner_id = p_owner_id)
         ORDER BY (t.owner_id IS NOT NULL) DESC, t.valid_from DESC, t.id DESC LIMIT 1;
        IF NOT FOUND OR p_depth >= 5 THEN
            v_missing := v_missing || c;
            CONTINUE;
        END IF;
        v_inner := immo_letter_expand(b, p_as_of, p_owner_id, p_depth + 1);
        v_text := replace(v_text, '<%block:' || c || '%>', v_inner ->> 'text');
        v_blocks := v_blocks || c || ARRAY(SELECT jsonb_array_elements_text(v_inner -> 'blocks'));
        v_missing := v_missing || ARRAY(SELECT jsonb_array_elements_text(v_inner -> 'missing'));
    END LOOP;
    RETURN jsonb_build_object('text', v_text, 'blocks', to_jsonb(ARRAY(SELECT DISTINCT x FROM unnest(v_blocks) x ORDER BY x)),
                              'missing', to_jsonb(ARRAY(SELECT DISTINCT x FROM unnest(v_missing) x ORDER BY x)));
END
$$;

-- Werte der Platzhalter für eine Sache zum Stichtag. Eintrag in p_entity: contract_id, party_id (Empfänger), rent_increase_id, settlement_id, settlement_tenant_id,
-- owner_id, unit_id, building_id; values = ausdrückliche Werte (Platzhaltercode -> Wert), sie gehen vor. Aufgelöst wird über placeholder_catalog_immo.source_path;
-- was sich nicht aus Daten ergibt, bleibt unaufgelöst (nie geraten).
CREATE OR REPLACE FUNCTION immo_letter_values(p_entity jsonb, p_as_of date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_e jsonb := COALESCE(p_entity, '{}'::jsonb);
    v_contract integer := immo_pj_int(v_e, 'contract_id');
    v_party integer := immo_pj_int(v_e, 'party_id');
    v_ri integer := immo_pj_int(v_e, 'rent_increase_id');
    v_set integer := immo_pj_int(v_e, 'settlement_id');
    v_st integer := immo_pj_int(v_e, 'settlement_tenant_id');
    v_owner integer := immo_pj_int(v_e, 'owner_id');
    v_unit integer := immo_pj_int(v_e, 'unit_id');
    v_bld integer := immo_pj_int(v_e, 'building_id');
    v_src jsonb := '{}'::jsonb;
    v_out jsonb := '{}'::jsonb;
    v_res jsonb;
    ri rent_increases_immo%ROWTYPE;
    st settlement_tenants_immo%ROWTYPE;
    se settlements_immo%ROWTYPE;
    ct contracts_immo%ROWTYPE;
    u units_immo%ROWTYPE;
    b buildings_immo%ROWTYPE;
    v_addr jsonb;
    v_oparty integer;
    v_oaddr jsonb;
    v_names text;
    v_fmt text;
    v_bal numeric;
    v_area numeric;
    v_iban text;
    v_holder text;
    v_rent jsonb;
    v_days integer;
    v_notice text;
    cat record;
    k text;
BEGIN
    IF v_ri IS NOT NULL THEN
        SELECT * INTO ri FROM rent_increases_immo WHERE id = v_ri;
        v_contract := COALESCE(v_contract, ri.contract_id);
    END IF;
    IF v_st IS NOT NULL THEN
        SELECT * INTO st FROM settlement_tenants_immo WHERE id = v_st;
        v_contract := COALESCE(v_contract, st.contract_id);
        v_party := COALESCE(v_party, st.party_id);
        v_set := COALESCE(v_set, st.settlement_id);
        v_unit := COALESCE(v_unit, st.unit_id);
    END IF;
    IF v_set IS NOT NULL THEN
        SELECT * INTO se FROM settlements_immo WHERE id = v_set;
        v_owner := COALESCE(v_owner, se.owner_id);
        IF v_st IS NULL AND v_contract IS NOT NULL THEN SELECT * INTO st FROM settlement_tenants_immo WHERE settlement_id = v_set AND contract_id = v_contract ORDER BY id LIMIT 1; END IF;
    END IF;
    IF v_contract IS NOT NULL THEN
        SELECT * INTO ct FROM contracts_immo WHERE id = v_contract;
        v_owner := COALESCE(v_owner, ct.owner_id);
        v_party := COALESCE(v_party, immo_contract_tenant(v_contract, p_as_of));
        IF v_unit IS NULL THEN SELECT o.unit_id INTO v_unit FROM contract_objects_immo o WHERE o.contract_id = v_contract AND o.unit_id IS NOT NULL ORDER BY o.id LIMIT 1; END IF;
        SELECT string_agg(immo_party_name(x.party_id, p_as_of), ' / ' ORDER BY x.is_primary DESC NULLS LAST, x.id) INTO v_names
          FROM contract_parties_immo x WHERE x.contract_id = v_contract AND x.role_type_code IN ('tenant', 'co_tenant', 'lessee')
           AND COALESCE(x.valid_from, p_as_of) <= p_as_of AND (x.valid_to IS NULL OR x.valid_to >= p_as_of);
        SELECT o.area_m2 INTO v_area FROM contract_objects_immo o WHERE o.contract_id = v_contract AND o.unit_id IS NOT DISTINCT FROM v_unit ORDER BY o.id LIMIT 1;
    END IF;
    IF v_unit IS NOT NULL THEN
        SELECT * INTO u FROM units_immo WHERE id = v_unit;
        v_bld := COALESCE(v_bld, u.building_id);
    END IF;
    IF v_bld IS NULL AND v_contract IS NOT NULL THEN
        SELECT COALESCE(o.building_id, un.building_id) INTO v_bld FROM contract_objects_immo o LEFT JOIN units_immo un ON un.id = o.unit_id
         WHERE o.contract_id = v_contract AND COALESCE(o.building_id, un.building_id) IS NOT NULL ORDER BY o.id LIMIT 1;
    END IF;
    IF v_bld IS NOT NULL THEN SELECT * INTO b FROM buildings_immo WHERE id = v_bld; END IF;

    -- Mieter
    IF v_party IS NOT NULL THEN
        v_addr := immo_party_address_info(v_party, p_as_of, (SELECT cp.address_id FROM contract_parties_immo cp WHERE cp.contract_id = v_contract AND cp.party_id = v_party ORDER BY cp.id LIMIT 1));
        v_fmt := COALESCE(NULLIF(immo_setting('letter_salutation_format', v_owner, v_bld, p_as_of), ''), 'Guten Tag {name}');
        v_src := v_src || jsonb_build_object('tenant.name', immo_party_name(v_party, p_as_of), 'tenant.salutation', replace(v_fmt, '{name}', immo_party_name(v_party, p_as_of)),
                                             'tenant.address', v_addr ->> 'text');
    END IF;
    IF v_names IS NOT NULL THEN v_src := v_src || jsonb_build_object('tenants.names', v_names); END IF;
    -- Objekt, Vertrag
    IF b.id IS NOT NULL THEN v_src := v_src || jsonb_build_object('building.address', concat_ws(', ', NULLIF(btrim(b.street), ''), NULLIF(btrim(concat_ws(' ', b.zipcode, b.city)), ''))); END IF;
    IF u.id IS NOT NULL THEN v_src := v_src || jsonb_build_object('unit.label', concat_ws(', ', COALESCE(NULLIF(u.name, ''), u.unit_no), NULLIF(u.floor_label, ''), NULLIF(u.position_label, ''))); END IF;
    -- Wohnfläche: Fläche am Vertragsgegenstand, sonst die Kennzahl der Einheit (Rückgrat, Paket 2)
    IF v_area IS NULL AND v_unit IS NOT NULL THEN
        SELECT m.value INTO v_area FROM unit_metrics_immo m WHERE m.unit_id = v_unit AND m.metric_type_code = 'living_area'
           AND m.valid_from <= p_as_of AND (m.valid_to IS NULL OR m.valid_to >= p_as_of) ORDER BY m.valid_from DESC LIMIT 1;
    END IF;
    IF v_area IS NOT NULL THEN v_src := v_src || jsonb_build_object('unit.living_area', v_area::text); END IF;
    -- aktuelle Miete des Vertrags (Paket 2); ohne Position am Stichtag bleibt der Platzhalter offen
    IF v_contract IS NOT NULL THEN
        BEGIN
            v_rent := immo_rent_at(v_contract, p_as_of);
            v_src := v_src || jsonb_build_object('rent.net_cold_current', v_rent ->> 'net_cold_rent');
        EXCEPTION WHEN OTHERS THEN
            v_rent := NULL;
        END;
    END IF;
    IF ct.id IS NOT NULL THEN
        v_src := v_src || jsonb_build_object('contract.valid_from', ct.valid_from::text, 'contract.signed_on', ct.signed_on::text, 'letter.reference', ct.contract_no);
    END IF;
    -- Mieterhöhung
    IF ri.id IS NOT NULL THEN
        v_src := v_src || jsonb_build_object('increase.new_net_cold', COALESCE(ri.approved_amount, ri.requested_amount)::text, 'increase.amount', ri.increase_amount::text, 'increase.percent', ri.increase_pct::text,
                'increase.price_per_sqm', ri.requested_per_m2::text, 'increase.valid_from', COALESCE(ri.effective_from, ri.requested_effective_from)::text, 'increase.consent_deadline', ri.consent_deadline::text,
                'increase.justification', COALESCE(ri.justification_text, to_jsonb(ri) ->> 'justification_ref'), 'index.base_value', ri.index_base_value::text, 'index.base_month', to_char(ri.index_base_month, 'TMMonth YYYY'),
                'index.new_value', ri.index_new_value::text, 'index.new_month', to_char(ri.index_new_month, 'TMMonth YYYY'), 'index.change_pct', ri.index_change_pct::text);
    END IF;
    -- Gesamtmiete nach der Erhöhung: neue Kaltmiete plus die übrigen monatlichen Positionen (Vorauszahlungen, Pauschalen) laut aktuellem Stand
    IF ri.id IS NOT NULL AND v_rent IS NOT NULL THEN
        v_src := v_src || jsonb_build_object('increase.new_total', (COALESCE(ri.approved_amount, ri.requested_amount) + (v_rent ->> 'total')::numeric - (v_rent ->> 'net_cold_rent')::numeric)::text);
    END IF;
    -- Abrechnung
    IF se.id IS NOT NULL THEN
        v_bal := COALESCE(st.balance_payable, st.balance);
        v_src := v_src || jsonb_build_object('settlement.year', extract(year FROM se.period_to)::text,
                'settlement.period', to_char(se.period_from, 'DD.MM.YYYY') || ' bis ' || to_char(se.period_to, 'DD.MM.YYYY'));
        IF v_bal IS NOT NULL THEN v_src := v_src || jsonb_build_object('settlement.balance_abs', abs(v_bal)::text, 'settlement.balance_is_due', (v_bal > 0)::text); END IF;
        IF st.id IS NOT NULL THEN
            v_src := v_src || jsonb_build_object('settlement.payment_deadline', st.due_on::text, 'settlement.new_prepayment', st.new_prepay_amount::text, 'settlement.prepayment_valid_from', st.new_prepay_from::text);
        END IF;
        -- Zahlungsfrist einer Nachzahlung ohne erfassten Zugang: Briefdatum plus Prüffrist (Rechtsparameter, sonst 30 Tage)
        IF COALESCE(v_bal, 0) > 0 AND NULLIF(v_src ->> 'settlement.payment_deadline', '') IS NULL THEN
            v_days := COALESCE(immo_p1_legal_num('immo.settlement.review_days', p_as_of, v_owner)::integer, 30);
            v_src := v_src || jsonb_build_object('settlement.payment_deadline', (p_as_of + v_days)::text);
        -- Guthaben (oder Saldo null): keine Zahlungsfrist des Mieters; leerer Text statt fehlendem Platzhalter
        ELSIF v_bal IS NOT NULL AND NULLIF(v_src ->> 'settlement.payment_deadline', '') IS NULL THEN
            v_src := v_src || jsonb_build_object('settlement.payment_deadline', '');
        END IF;
        -- Standardsatz zur Belegeinsicht (§ 259 BGB) aus dem Textbaustein (Eigentümervorlage vor Systemvorlage)
        SELECT t.body INTO v_notice FROM letter_templates_immo t
         WHERE t.code = 'text_evidence_inspection_notice' AND t.active AND t.template_kind_code = 'text_block' AND t.language = 'de' AND t.valid_from <= p_as_of AND (t.valid_to IS NULL OR t.valid_to >= p_as_of)
           AND (t.owner_id IS NULL OR t.owner_id = v_owner) ORDER BY (t.owner_id IS NOT NULL) DESC, t.valid_from DESC, t.id DESC LIMIT 1;
        IF v_notice IS NOT NULL THEN v_src := v_src || jsonb_build_object('settlement.evidence_notice', v_notice); END IF;
    END IF;
    -- Absender: Eigentümer
    IF v_owner IS NOT NULL THEN
        SELECT o.party_id INTO v_oparty FROM owners_immo o WHERE o.id = v_owner;
        IF v_oparty IS NOT NULL THEN
            v_oaddr := immo_party_address_info(v_oparty, p_as_of);
            SELECT x.iban, COALESCE(x.account_holder, immo_party_name(v_oparty, p_as_of)) INTO v_iban, v_holder FROM party_bank_accounts_immo x
             WHERE x.party_id = v_oparty AND x.anonymized_on IS NULL AND x.valid_from <= p_as_of AND (x.valid_to IS NULL OR x.valid_to >= p_as_of) AND x.purpose_code IN ('rent_collection', 'general')
             ORDER BY (x.purpose_code = 'rent_collection') DESC, x.id DESC LIMIT 1;
            v_src := v_src || jsonb_build_object('sender.name', immo_party_name(v_oparty, p_as_of), 'owner.name', immo_party_name(v_oparty, p_as_of), 'sender.address', v_oaddr ->> 'text',
                    'owner.address', v_oaddr ->> 'text', 'sender.account_holder', v_holder, 'sender.iban', v_iban, 'letter.place', v_oaddr ->> 'city',
                    'sender.signature', COALESCE(NULLIF(btrim(immo_setting('letter_signature', v_owner, v_bld, p_as_of)), ''), immo_party_name(v_oparty, p_as_of)));
        END IF;
    END IF;
    v_src := v_src || jsonb_build_object('letter.date', p_as_of::text);

    FOR cat IN SELECT c.code, c.source_path, c.data_type_code FROM placeholder_catalog_immo c WHERE c.active ORDER BY c.sort LOOP
        IF cat.source_path IS NOT NULL AND jsonb_exists(v_src, cat.source_path) AND NULLIF(v_src ->> cat.source_path, '') IS NOT NULL THEN
            v_out := v_out || jsonb_build_object(cat.code, immo_letter_format(v_src ->> cat.source_path, cat.data_type_code));
        END IF;
    END LOOP;
    IF jsonb_typeof(v_e -> 'values') = 'object' THEN
        FOR k IN SELECT jsonb_object_keys(v_e -> 'values') LOOP
            IF NULLIF(v_e -> 'values' ->> k, '') IS NOT NULL THEN
                v_out := v_out || jsonb_build_object(k, immo_letter_format(v_e -> 'values' ->> k, (SELECT c.data_type_code FROM placeholder_catalog_immo c WHERE c.code = k)));
            END IF;
        END LOOP;
    END IF;
    RETURN v_out;
END
$$;

-- Text rendern: Bausteine einsetzen, Platzhalter durch Werte ersetzen (HTML-sicher, wenn p_html). Rückgabe {text, unresolved[], blocks[]}
CREATE OR REPLACE FUNCTION immo_letter_render_text(p_text text, p_values jsonb, p_as_of date DEFAULT CURRENT_DATE, p_owner_id integer DEFAULT NULL, p_html boolean DEFAULT true) RETURNS jsonb
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_exp jsonb := immo_letter_expand(p_text, p_as_of, p_owner_id);
    v_text text := v_exp ->> 'text';
    c text;
    v_val text;
    v_unres text[] := ARRAY[]::text[];
BEGIN
    FOREACH c IN ARRAY immo_letter_placeholder_codes(v_text) LOOP
        v_val := p_values ->> c;
        IF v_val IS NULL THEN
            v_unres := v_unres || c;
        ELSE
            IF p_html THEN v_val := replace(replace(replace(v_val, '&', '&amp;'), '<', '&lt;'), '>', '&gt;'); END IF;
            v_text := replace(v_text, '<%' || c || '%>', v_val);
        END IF;
    END LOOP;
    v_unres := v_unres || ARRAY(SELECT jsonb_array_elements_text(v_exp -> 'missing') x);
    RETURN jsonb_build_object('text', v_text, 'unresolved', to_jsonb(ARRAY(SELECT DISTINCT x FROM unnest(v_unres) x ORDER BY x)), 'blocks', v_exp -> 'blocks');
END
$$;

-- Vorlage zu Code, Sprache und Eigentümer am Stichtag finden (Eigentümervorlage vor Systemvorlage)
CREATE OR REPLACE FUNCTION immo_letter_template_id(p_code text, p_language text DEFAULT 'de', p_owner_id integer DEFAULT NULL, p_as_of date DEFAULT CURRENT_DATE) RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT t.id FROM letter_templates_immo t
     WHERE t.code = p_code AND t.active AND t.language = COALESCE(p_language, 'de') AND t.valid_from <= p_as_of AND (t.valid_to IS NULL OR t.valid_to >= p_as_of)
       AND (t.owner_id IS NULL OR t.owner_id = p_owner_id)
     ORDER BY (t.owner_id IS NOT NULL) DESC, t.valid_from DESC, t.id DESC LIMIT 1
$$;

-- Datenpaket zum Rendern einer Vorlage: Betreff, Text, nicht aufgelöste Platzhalter, verwendete Bausteine
CREATE OR REPLACE FUNCTION immo_letter_render_data(p_template_id integer, p_entity jsonb DEFAULT '{}'::jsonb, p_as_of date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    t letter_templates_immo%ROWTYPE;
    v_vals jsonb;
    v_body jsonb;
    v_subj jsonb;
    v_owner integer;
BEGIN
    SELECT * INTO t FROM letter_templates_immo WHERE id = p_template_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vorlage nicht gefunden', jsonb_build_object('template_id', p_template_id)); END IF;
    v_vals := immo_letter_values(p_entity, COALESCE(p_as_of, CURRENT_DATE));
    v_owner := COALESCE(t.owner_id, immo_pj_int(p_entity, 'owner_id'));
    v_body := immo_letter_render_text(t.body, v_vals, COALESCE(p_as_of, CURRENT_DATE), v_owner, true);
    v_subj := immo_letter_render_text(t.subject, v_vals, COALESCE(p_as_of, CURRENT_DATE), v_owner, false);
    RETURN immo_ok(jsonb_build_object('template', jsonb_build_object('id', t.id, 'code', t.code, 'name', t.name, 'letter_type_code', t.letter_type_code, 'is_reviewed', t.is_reviewed,
                    'requires_form_code', t.requires_form_code, 'template_kind_code', t.template_kind_code, 'attachments_spec', t.attachments_spec),
        'subject', v_subj ->> 'text', 'body', v_body ->> 'text',
        'unresolved', to_jsonb(ARRAY(SELECT DISTINCT x FROM jsonb_array_elements_text((v_body -> 'unresolved') || (v_subj -> 'unresolved')) x ORDER BY x)),
        'blocks', v_body -> 'blocks', 'values', v_vals));
END
$$;

-- Vorlage speichern: eine Änderung legt eine neue Fassung an (alte Fassung endet am Vortag), die Prüfung (is_reviewed) beginnt von vorn.
-- payload: id (bestehende Vorlage, Fassung ersetzen) oder code, name, letter_type_code, template_kind_code, language, owner_id, subject, body, attachments_spec, requires_form_code, legal_basis, note
CREATE OR REPLACE FUNCTION immo_template_save(p_payload jsonb) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    v_old letter_templates_immo%ROWTYPE;
    v_code text := immo_pj_text(p_payload, 'code');
    v_from date;
    v_id integer;
    v_lang text;
    v_owner integer;
    v_body text;
    v_subject text;
BEGIN
    IF immo_pj_int(p_payload, 'id') IS NOT NULL THEN
        SELECT * INTO v_old FROM letter_templates_immo WHERE id = immo_pj_int(p_payload, 'id');
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vorlage nicht gefunden', jsonb_build_object('template_id', immo_pj_int(p_payload, 'id'))); END IF;
        v_code := v_old.code;
    ELSE
        IF v_code IS NULL THEN PERFORM immo_raise('param', 'Der Code der Vorlage fehlt', jsonb_build_object('field', 'code')); END IF;
        v_lang := COALESCE(immo_pj_text(p_payload, 'language'), 'de');
        v_owner := immo_pj_int(p_payload, 'owner_id');
        SELECT * INTO v_old FROM letter_templates_immo t WHERE t.code = v_code AND t.language = v_lang AND t.owner_id IS NOT DISTINCT FROM v_owner AND t.active
           AND (t.valid_to IS NULL OR t.valid_to >= CURRENT_DATE) ORDER BY t.valid_from DESC LIMIT 1;
    END IF;
    v_body := COALESCE(p_payload ->> 'body', v_old.body);
    v_subject := COALESCE(p_payload ->> 'subject', v_old.subject);
    IF v_body IS NULL OR btrim(v_body) = '' THEN PERFORM immo_raise('param', 'Der Text der Vorlage fehlt', jsonb_build_object('field', 'body')); END IF;
    IF immo_pj_text(p_payload, 'template_kind_code') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM template_kinds_immo WHERE code = immo_pj_text(p_payload, 'template_kind_code')) THEN
        PERFORM immo_raise('param', 'Unbekannte Vorlagenart', jsonb_build_object('template_kind_code', immo_pj_text(p_payload, 'template_kind_code')));
    END IF;
    IF immo_pj_text(p_payload, 'letter_type_code') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM letter_types_immo WHERE code = immo_pj_text(p_payload, 'letter_type_code')) THEN
        PERFORM immo_raise('param', 'Unbekannte Schreibenart', jsonb_build_object('letter_type_code', immo_pj_text(p_payload, 'letter_type_code')));
    END IF;
    IF v_old.id IS NOT NULL THEN
        v_from := GREATEST(CURRENT_DATE, v_old.valid_from + 1);
        UPDATE letter_templates_immo SET valid_to = v_from - 1 WHERE id = v_old.id AND (valid_to IS NULL OR valid_to >= v_from);
    ELSE
        v_from := COALESCE(immo_pj_date(p_payload, 'valid_from'), CURRENT_DATE);
    END IF;
    INSERT INTO letter_templates_immo (code, name, letter_type_code, template_kind_code, language, owner_id, subject, body, latex_template, attachments_spec, placeholders_used, requires_form_code,
            is_reviewed, legal_basis, source, is_system, sort, active, valid_from, note, created_by)
    VALUES (v_code, COALESCE(immo_pj_text(p_payload, 'name'), v_old.name, v_code), COALESCE(immo_pj_text(p_payload, 'letter_type_code'), v_old.letter_type_code),
            COALESCE(immo_pj_text(p_payload, 'template_kind_code'), v_old.template_kind_code, 'letter'), COALESCE(immo_pj_text(p_payload, 'language'), v_old.language, 'de'),
            COALESCE(v_old.owner_id, immo_pj_int(p_payload, 'owner_id')), v_subject, v_body, COALESCE(p_payload ->> 'latex_template', v_old.latex_template),
            COALESCE(p_payload -> 'attachments_spec', v_old.attachments_spec),
            to_jsonb(immo_letter_placeholder_codes(COALESCE(v_subject, '') || ' ' || v_body) || ARRAY(SELECT m[1] FROM regexp_matches(v_body, '<%block:([a-z0-9_]+)%>', 'g') m)),
            COALESCE(immo_pj_text(p_payload, 'requires_form_code'), v_old.requires_form_code), false, COALESCE(immo_pj_text(p_payload, 'legal_basis'), v_old.legal_basis),
            COALESCE(immo_pj_text(p_payload, 'source'), v_old.source), false, COALESCE(v_old.sort, 0), true, v_from, immo_pj_text(p_payload, 'note'), immo_current_employee())
    RETURNING id INTO v_id;
    RETURN v_id;
END
$$;

-- Prüfvermerk: die Vorlage wurde rechtlich geprüft (Datum, Person); ohne Vermerk warnt LETTER-TEMPLATE-NOT-REVIEWED
CREATE OR REPLACE FUNCTION immo_template_review(p_template_id integer, p_reviewed_by text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    UPDATE letter_templates_immo SET is_reviewed = true, reviewed_on = CURRENT_DATE, reviewed_by = COALESCE(NULLIF(btrim(p_reviewed_by), ''), 'Benutzer ' || COALESCE(immo_current_employee()::text, '?')) WHERE id = p_template_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vorlage nicht gefunden', jsonb_build_object('template_id', p_template_id)); END IF;
    RETURN immo_ok(jsonb_build_object('template_id', p_template_id, 'is_reviewed', true));
END
$$;

CREATE OR REPLACE FUNCTION immo_templates_list(p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_type text := immo_pj_text(p_filter, 'letter_type_code');
    v_owner integer := immo_pj_int(p_filter, 'owner_id');
    v_kind text := immo_pj_text(p_filter, 'template_kind_code');
BEGIN
    RETURN immo_ok(jsonb_build_object('templates', COALESCE((
        SELECT jsonb_agg(jsonb_build_object('id', t.id, 'code', t.code, 'name', t.name, 'letter_type_code', t.letter_type_code, 'template_kind_code', t.template_kind_code, 'language', t.language,
                         'owner_id', t.owner_id, 'subject', t.subject, 'is_reviewed', t.is_reviewed, 'reviewed_on', t.reviewed_on, 'requires_form_code', t.requires_form_code,
                         'placeholders_used', t.placeholders_used, 'valid_from', t.valid_from, 'valid_to', t.valid_to) ORDER BY t.sort, t.code, t.valid_from DESC)
          FROM letter_templates_immo t
         WHERE t.active AND t.valid_from <= CURRENT_DATE AND (t.valid_to IS NULL OR t.valid_to >= CURRENT_DATE)
           AND (v_type IS NULL OR t.letter_type_code = v_type) AND (v_kind IS NULL OR t.template_kind_code = v_kind)
           AND (t.owner_id IS NULL OR v_owner IS NULL OR t.owner_id = v_owner)), '[]'::jsonb)));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------------------------
-- Empfänger von Serienbriefen
-- ---------------------------------------------------------------------------------------------------------------------------------------

-- Empfänger aus einer Auswahl: building_id (Verträge der Einheiten), owner_id, contract_ids, party_ids. Je Vertrag genau ein Empfänger (Hauptmieter).
-- Verträge ohne Mieter stehen unter skipped, nie stillschweigend weg. Rückgabe {recipients: [{contract_id, party_id}], skipped: [...]}
CREATE OR REPLACE FUNCTION immo_letter_recipients(p_selection jsonb, p_as_of date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_bld integer := immo_pj_int(p_selection, 'building_id');
    v_owner integer := immo_pj_int(p_selection, 'owner_id');
    v_contracts integer[] := ARRAY(SELECT (x)::integer FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(p_selection -> 'contract_ids') = 'array' THEN p_selection -> 'contract_ids' ELSE '[]'::jsonb END) x);
    v_parties integer[] := ARRAY(SELECT (x)::integer FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(p_selection -> 'party_ids') = 'array' THEN p_selection -> 'party_ids' ELSE '[]'::jsonb END) x);
    v_rec jsonb := '[]'::jsonb;
    v_skip jsonb := '[]'::jsonb;
    c record;
    v_p integer;
BEGIN
    IF v_bld IS NULL AND v_owner IS NULL AND cardinality(v_contracts) = 0 AND cardinality(v_parties) = 0 THEN
        PERFORM immo_raise('param', 'Die Auswahl der Empfänger fehlt (building_id, owner_id, contract_ids oder party_ids)', jsonb_build_object('field', 'selection'));
    END IF;
    FOR c IN
        SELECT DISTINCT ct.id FROM contracts_immo ct
         WHERE ct.valid_from <= p_as_of AND (ct.valid_to IS NULL OR ct.valid_to >= p_as_of)
           AND (ct.id = ANY (v_contracts)
                OR (v_bld IS NOT NULL AND EXISTS (SELECT 1 FROM contract_objects_immo o LEFT JOIN units_immo u ON u.id = o.unit_id WHERE o.contract_id = ct.id AND COALESCE(o.building_id, u.building_id) = v_bld))
                OR (v_owner IS NOT NULL AND ct.owner_id = v_owner AND cardinality(v_contracts) = 0 AND v_bld IS NULL))
         ORDER BY ct.id
    LOOP
        v_p := immo_contract_tenant(c.id, p_as_of);
        IF v_p IS NULL THEN
            v_skip := v_skip || jsonb_build_array(jsonb_build_object('contract_id', c.id, 'reason', 'no_tenant'));
        ELSE
            v_rec := v_rec || jsonb_build_array(jsonb_build_object('contract_id', c.id, 'party_id', v_p));
        END IF;
    END LOOP;
    IF cardinality(v_parties) > 0 THEN
        FOR v_p IN SELECT unnest(v_parties) LOOP
            v_rec := v_rec || jsonb_build_array(jsonb_build_object('party_id', v_p));
        END LOOP;
    END IF;
    RETURN jsonb_build_object('recipients', v_rec, 'skipped', v_skip);
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------------------------
-- Entwurf, Änderung, Abruf
-- ---------------------------------------------------------------------------------------------------------------------------------------

-- Verknüpfungen eines Schreibens aus den Sachen im Empfängereintrag anlegen (Sache -> Entitätstyp), Hauptsache zuerst
CREATE OR REPLACE FUNCTION immo_communication_link_entities(p_communication_id bigint, p_entity jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    m record;
    v_first boolean := true;
    v_id bigint;
BEGIN
    FOR m IN SELECT * FROM (VALUES ('rent_increase_id', 'rent_increase', 1), ('settlement_id', 'settlement', 2), ('contract_id', 'contract', 3), ('unit_id', 'unit', 4),
                                   ('building_id', 'building', 5), ('party_id', 'party', 6), ('owner_id', 'owner', 7)) AS x(k, t, o) ORDER BY o LOOP
        v_id := immo_pj_bigint(p_entity, m.k);
        IF v_id IS NOT NULL AND EXISTS (SELECT 1 FROM entity_types_immo e WHERE e.code = m.t)
           AND NOT EXISTS (SELECT 1 FROM communication_links_immo l WHERE l.communication_id = p_communication_id AND l.entity_type = m.t AND l.entity_id = v_id) THEN
            INSERT INTO communication_links_immo (communication_id, entity_type, entity_id, is_primary) VALUES (p_communication_id, m.t, v_id, v_first);
            v_first := false;
        END IF;
    END LOOP;
END
$$;

-- Hauptsache eines Schreibens (für Versand und Akte): erste markierte Verknüpfung
CREATE OR REPLACE FUNCTION immo_communication_primary(p_communication_id bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE((SELECT jsonb_build_object('entity_type', l.entity_type, 'entity_id', l.entity_id) FROM communication_links_immo l
                      WHERE l.communication_id = p_communication_id ORDER BY l.is_primary DESC NULLS LAST, l.id LIMIT 1), '{}'::jsonb)
$$;

-- Schreiben als Entwurf anlegen. payload: type_code (Standard letter), letter_type_code, template_id oder template_code, entity (Sachen und values),
-- recipients (Liste solcher Einträge) oder selection (siehe immo_letter_recipients) für Serienbriefe, channel_code, subject, body (freier Text mit Platzhaltern),
-- owner_id, answer_due_on, ai (true = KI-Entwurf, nur Vorschlag bis zur Freigabe), ai_job_id, as_of, batch_title.
-- Mehrere Empfänger ergeben je Empfänger ein eigenes Schreiben mit einer gemeinsamen Sammlung (communication_batches_immo).
CREATE OR REPLACE FUNCTION immo_communication_draft(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_as_of date := COALESCE(immo_pj_date(p_payload, 'as_of'), CURRENT_DATE);
    v_tpl letter_templates_immo%ROWTYPE;
    v_lt letter_types_immo%ROWTYPE;
    v_type text := COALESCE(immo_pj_text(p_payload, 'type_code'), 'letter');
    v_base jsonb := COALESCE(p_payload -> 'entity', '{}'::jsonb);
    v_recips jsonb;
    v_skipped jsonb := '[]'::jsonb;
    v_serial boolean;
    v_batch integer;
    e jsonb;
    v_ent jsonb;
    v_vals jsonb;
    v_body jsonb;
    v_subj jsonb;
    v_body_src text;
    v_subj_src text;
    v_owner integer;
    v_cid bigint;
    v_ids bigint[] := ARRAY[]::bigint[];
    v_results jsonb := '[]'::jsonb;
    v_party integer;
    v_oparty integer;
    v_channel text;
    v_ai boolean := COALESCE(immo_pj_bool(p_payload, 'ai', false), false);
    v_sel jsonb;
    v_first jsonb;
    v_names text;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM communication_types_immo WHERE code = v_type AND active) THEN PERFORM immo_raise('param', 'Unbekannte Art des Schreibens', jsonb_build_object('type_code', v_type)); END IF;
    IF immo_pj_int(p_payload, 'template_id') IS NOT NULL THEN
        SELECT * INTO v_tpl FROM letter_templates_immo WHERE id = immo_pj_int(p_payload, 'template_id');
    ELSIF immo_pj_text(p_payload, 'template_code') IS NOT NULL THEN
        SELECT * INTO v_tpl FROM letter_templates_immo WHERE id = immo_letter_template_id(immo_pj_text(p_payload, 'template_code'), COALESCE(immo_pj_text(p_payload, 'language'), 'de'),
                                                                                         immo_pj_int(v_base, 'owner_id'), v_as_of);
    END IF;
    IF (immo_pj_int(p_payload, 'template_id') IS NOT NULL OR immo_pj_text(p_payload, 'template_code') IS NOT NULL) AND v_tpl.id IS NULL THEN
        PERFORM immo_raise('not_found', 'Vorlage nicht gefunden oder nicht gültig', jsonb_build_object('template_id', immo_pj_int(p_payload, 'template_id'), 'template_code', immo_pj_text(p_payload, 'template_code')));
    END IF;
    IF v_tpl.id IS NULL AND immo_pj_text(p_payload, 'body') IS NULL THEN PERFORM immo_raise('param', 'Vorlage oder Text fehlt', jsonb_build_object('field', 'template_id')); END IF;
    SELECT * INTO v_lt FROM letter_types_immo WHERE code = COALESCE(immo_pj_text(p_payload, 'letter_type_code'), v_tpl.letter_type_code);
    v_body_src := COALESCE(immo_pj_text(p_payload, 'body'), v_tpl.body);
    v_subj_src := COALESCE(immo_pj_text(p_payload, 'subject'), v_tpl.subject);

    -- Empfänger
    IF jsonb_typeof(p_payload -> 'selection') = 'object' THEN
        v_sel := immo_letter_recipients(p_payload -> 'selection', v_as_of);
        v_recips := v_sel -> 'recipients';
        v_skipped := v_sel -> 'skipped';
    ELSIF jsonb_typeof(p_payload -> 'recipients') = 'array' THEN
        v_recips := p_payload -> 'recipients';
    ELSE
        v_recips := jsonb_build_array('{}'::jsonb);
    END IF;
    IF jsonb_array_length(v_recips) = 0 THEN
        PERFORM immo_raise('no_recipients', 'Die Auswahl ergibt keinen Empfänger', jsonb_build_object('skipped', v_skipped));
    END IF;
    v_serial := jsonb_array_length(v_recips) > 1 OR immo_pj_bool(p_payload, 'serial', false);
    IF v_serial THEN
        INSERT INTO communication_batches_immo (title, letter_type_code, template_id, owner_id, selection, recipient_count, status_code, created_by)
        VALUES (COALESCE(immo_pj_text(p_payload, 'batch_title'), v_tpl.name, v_lt.name, 'Serienbrief'), v_lt.code, v_tpl.id, immo_pj_int(p_payload, 'owner_id'),
                COALESCE(p_payload -> 'selection', p_payload -> 'recipients'), jsonb_array_length(v_recips), 'draft', immo_current_employee())
        RETURNING id INTO v_batch;
    END IF;

    FOR e IN SELECT value FROM jsonb_array_elements(v_recips) LOOP
        v_ent := v_base || e;
        IF jsonb_typeof(v_base -> 'values') = 'object' OR jsonb_typeof(e -> 'values') = 'object' THEN
            v_ent := v_ent || jsonb_build_object('values', COALESCE(v_base -> 'values', '{}'::jsonb) || COALESCE(e -> 'values', '{}'::jsonb));
        END IF;
        v_vals := immo_letter_values(v_ent, v_as_of);
        v_owner := COALESCE(immo_pj_int(p_payload, 'owner_id'), immo_pj_int(v_ent, 'owner_id'), (SELECT c.owner_id FROM contracts_immo c WHERE c.id = immo_pj_int(v_ent, 'contract_id')), v_tpl.owner_id);
        v_body := immo_letter_render_text(v_body_src, v_vals, v_as_of, v_owner, true);
        v_subj := immo_letter_render_text(v_subj_src, v_vals, v_as_of, v_owner, false);
        v_party := COALESCE(immo_pj_int(v_ent, 'party_id'), immo_contract_tenant(immo_pj_int(v_ent, 'contract_id'), v_as_of));
        SELECT o.party_id INTO v_oparty FROM owners_immo o WHERE o.id = v_owner;
        v_channel := COALESCE(immo_pj_text(p_payload, 'channel_code'), v_lt.default_channel_code, (SELECT t.default_channel_code FROM communication_types_immo t WHERE t.code = v_type));
        IF v_channel IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dispatch_channels_immo WHERE code = v_channel AND active) THEN
            PERFORM immo_raise('param', 'Unbekannter Versandkanal', jsonb_build_object('channel_code', v_channel));
        END IF;
        v_names := CASE WHEN v_party IS NOT NULL THEN immo_party_name(v_party, v_as_of) END;
        INSERT INTO communications_immo (direction_code, type_code, status_code, subject, body_text, body_html, letter_type_code, template_id, batch_id, owner_id, sender_party_id, sender_name,
                recipient_summary, occurred_at, ai_drafted, ai_job_id, is_legally_relevant, answer_due_on, language, extra, created_by)
        VALUES ('out', v_type, 'draft', v_subj ->> 'text', regexp_replace(replace(v_body ->> 'text', '</p>', E'\n'), '<[^>]+>', '', 'g'), v_body ->> 'text', v_lt.code, v_tpl.id, v_batch, v_owner, v_oparty,
                CASE WHEN v_oparty IS NOT NULL THEN immo_party_name(v_oparty, v_as_of) END, v_names, now(), v_ai, immo_pj_bigint(p_payload, 'ai_job_id'), COALESCE(v_lt.is_legally_relevant, false),
                immo_pj_date(p_payload, 'answer_due_on'), COALESCE(immo_pj_text(p_payload, 'language'), v_tpl.language, 'de'),
                jsonb_build_object('channel_code', v_channel, 'entity', v_ent - 'values', 'values_given', COALESCE(v_ent -> 'values', '{}'::jsonb), 'blocks', v_body -> 'blocks',
                                   'party_id', v_party, 'as_of', v_as_of, 'ai_reviewed', NOT v_ai, 'source', CASE WHEN v_tpl.id IS NOT NULL THEN 'template' ELSE 'free' END),
                immo_current_employee())
        RETURNING id INTO v_cid;
        UPDATE communications_immo SET thread_id = v_cid WHERE id = v_cid;
        PERFORM immo_communication_link_entities(v_cid, v_ent || CASE WHEN v_party IS NOT NULL THEN jsonb_build_object('party_id', v_party) ELSE '{}'::jsonb END);
        v_ids := v_ids || v_cid;
        v_results := v_results || jsonb_build_array(jsonb_build_object('communication_id', v_cid, 'party_id', v_party, 'recipient', v_names,
                      'unresolved', immo_letter_unresolved(v_cid)));
        IF v_first IS NULL THEN v_first := jsonb_build_object('subject', v_subj ->> 'text', 'body', v_body ->> 'text', 'unresolved', immo_letter_unresolved(v_cid)); END IF;
    END LOOP;
    RETURN immo_ok(jsonb_build_object('communication_id', v_ids[1], 'communication_ids', to_jsonb(v_ids), 'batch_id', v_batch, 'recipient_count', cardinality(v_ids),
                   'preview', v_first, 'recipients', v_results, 'skipped', v_skipped, 'ai_drafted', v_ai));
END
$$;

-- Platzhalter, die im aktuellen Text eines Schreibens noch stehen (Betreff und Text); die Prüfung liest immer den aktuellen Stand
CREATE OR REPLACE FUNCTION immo_letter_unresolved(p_communication_id bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(to_jsonb(ARRAY(SELECT DISTINCT m[1] FROM communications_immo c, regexp_matches(COALESCE(c.subject, '') || ' ' || COALESCE(c.body_html, c.body_text, ''), '<%((?:block:)?[a-z0-9_]+)%>', 'g') m
                                    WHERE c.id = p_communication_id ORDER BY 1)), '[]'::jsonb)
$$;

-- Entwurf ändern: Betreff, Text, Versandkanal, Frist, fehlende Werte nachtragen (values: Text wird aus der Vorlage neu gerendert), Freigabe eines KI-Entwurfs
CREATE OR REPLACE FUNCTION immo_communication_update(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    c communications_immo%ROWTYPE;
    t letter_templates_immo%ROWTYPE;
    v_ent jsonb;
    v_vals jsonb;
    v_body jsonb;
    v_subj jsonb;
    v_as_of date;
    v_extra jsonb;
    v_new_body text;
    v_new_subj text;
BEGIN
    SELECT * INTO c FROM communications_immo WHERE id = immo_pj_bigint(p_payload, 'communication_id') FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Schreiben nicht gefunden', jsonb_build_object('communication_id', immo_pj_bigint(p_payload, 'communication_id'))); END IF;
    IF c.status_code <> 'draft' THEN PERFORM immo_raise('communication_status', 'Ein eingereihtes oder versendetes Schreiben ist nicht mehr änderbar', jsonb_build_object('status_code', c.status_code)); END IF;
    v_extra := COALESCE(c.extra, '{}'::jsonb);
    v_as_of := COALESCE((v_extra ->> 'as_of')::date, CURRENT_DATE);
    v_new_body := c.body_html;
    v_new_subj := c.subject;
    IF jsonb_typeof(p_payload -> 'values') = 'object' AND c.template_id IS NOT NULL THEN
        SELECT * INTO t FROM letter_templates_immo WHERE id = c.template_id;
        v_ent := COALESCE(v_extra -> 'entity', '{}'::jsonb) || jsonb_build_object('values', COALESCE(v_extra -> 'values_given', '{}'::jsonb) || (p_payload -> 'values'));
        v_vals := immo_letter_values(v_ent, v_as_of);
        v_body := immo_letter_render_text(t.body, v_vals, v_as_of, c.owner_id, true);
        v_subj := immo_letter_render_text(t.subject, v_vals, v_as_of, c.owner_id, false);
        v_new_body := v_body ->> 'text';
        v_new_subj := v_subj ->> 'text';
        v_extra := v_extra || jsonb_build_object('values_given', v_ent -> 'values', 'blocks', v_body -> 'blocks');
    END IF;
    IF p_payload ->> 'body_html' IS NOT NULL THEN v_new_body := p_payload ->> 'body_html'; END IF;
    IF p_payload ->> 'subject' IS NOT NULL THEN v_new_subj := p_payload ->> 'subject'; END IF;
    IF immo_pj_text(p_payload, 'channel_code') IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM dispatch_channels_immo WHERE code = immo_pj_text(p_payload, 'channel_code') AND active) THEN PERFORM immo_raise('param', 'Unbekannter Versandkanal', jsonb_build_object('channel_code', immo_pj_text(p_payload, 'channel_code'))); END IF;
        v_extra := v_extra || jsonb_build_object('channel_code', immo_pj_text(p_payload, 'channel_code'));
    END IF;
    IF immo_pj_bool(p_payload, 'ai_reviewed', false) THEN
        IF NOT c.ai_drafted THEN PERFORM immo_raise('param', 'Das Schreiben ist kein KI-Entwurf', jsonb_build_object('communication_id', c.id)); END IF;
        v_extra := v_extra || jsonb_build_object('ai_reviewed', true, 'ai_reviewed_by', immo_current_employee(), 'ai_reviewed_at', now());
    ELSIF c.ai_drafted AND (p_payload ->> 'body_html' IS NOT NULL OR p_payload ->> 'subject' IS NOT NULL) THEN
        v_extra := v_extra || jsonb_build_object('ai_reviewed', false);
    END IF;
    UPDATE communications_immo SET subject = v_new_subj, body_html = v_new_body, body_text = regexp_replace(replace(COALESCE(v_new_body, ''), '</p>', E'\n'), '<[^>]+>', '', 'g'),
           answer_due_on = COALESCE(immo_pj_date(p_payload, 'answer_due_on'), answer_due_on), extra = v_extra, status_code = 'draft' WHERE id = c.id;
    RETURN immo_ok(jsonb_build_object('communication_id', c.id, 'unresolved', immo_letter_unresolved(c.id)));
END
$$;

-- Ein Schreiben mit Verknüpfungen, Versandzeilen, Ereignissen und Anhängen
CREATE OR REPLACE FUNCTION immo_communication_get(p_id bigint) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c communications_immo%ROWTYPE;
BEGIN
    SELECT * INTO c FROM communications_immo WHERE id = p_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Schreiben nicht gefunden', jsonb_build_object('communication_id', p_id)); END IF;
    RETURN immo_ok(jsonb_build_object('communication', to_jsonb(c) - 'body_html' || jsonb_build_object('body', c.body_html),
        'unresolved', immo_letter_unresolved(c.id),
        'links', COALESCE((SELECT jsonb_agg(jsonb_build_object('entity_type', l.entity_type, 'entity_id', l.entity_id, 'is_primary', l.is_primary) ORDER BY l.is_primary DESC NULLS LAST, l.id)
                             FROM communication_links_immo l WHERE l.communication_id = c.id), '[]'::jsonb),
        'documents', COALESCE((SELECT jsonb_agg(jsonb_build_object('document_id', d.document_id, 'role_code', d.role_code) ORDER BY d.sort, d.id) FROM communication_documents_immo d WHERE d.communication_id = c.id), '[]'::jsonb),
        'dispatches', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', x.id, 'channel_code', x.channel_code, 'status_code', x.status_code, 'sent_at', x.sent_at, 'delivered_at', x.delivered_at,
                               'legal_receipt_at', x.legal_receipt_at, 'delivery_proof_code', x.delivery_proof_code, 'deadline_date', x.deadline_date) ORDER BY x.id)
                                FROM dispatches_immo x WHERE x.communication_id = c.id), '[]'::jsonb)));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------------------------
-- Vorprüfung und Versand
-- ---------------------------------------------------------------------------------------------------------------------------------------

-- Vorprüfung vor dem Versand: Kanal wählen (ausdrücklich, Schreiben, bevorzugter Kanal der Person, Schreibenart, Art), Form, Anschrift, E-Mail; Nachweis vorschlagen.
-- Ergebnis {channel_code, proof_code, deadline_date, form_requirement_code, blocking[], warnings[], recipient}. Das Tor (Rechtsprüfung) bleibt maßgeblich.
CREATE OR REPLACE FUNCTION immo_dispatch_prepare(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    c communications_immo%ROWTYPE;
    t letter_templates_immo%ROWTYPE;
    lt letter_types_immo%ROWTYPE;
    ch dispatch_channels_immo%ROWTYPE;
    v_party integer;
    v_channel text;
    v_addr jsonb;
    v_email text;
    v_form text;
    v_block jsonb := '[]'::jsonb;
    v_warn jsonb := '[]'::jsonb;
    v_pc party_channels_immo%ROWTYPE;
    v_proof text;
BEGIN
    SELECT * INTO c FROM communications_immo WHERE id = immo_pj_bigint(p_payload, 'communication_id');
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Schreiben nicht gefunden', jsonb_build_object('communication_id', immo_pj_bigint(p_payload, 'communication_id'))); END IF;
    SELECT * INTO t FROM letter_templates_immo WHERE id = c.template_id;
    SELECT * INTO lt FROM letter_types_immo WHERE code = c.letter_type_code;
    v_party := COALESCE(immo_pj_int(p_payload, 'party_id'), (c.extra ->> 'party_id')::integer);
    SELECT * INTO v_pc FROM party_channels_immo x WHERE x.party_id = v_party AND x.valid_from <= CURRENT_DATE AND (x.valid_to IS NULL OR x.valid_to >= CURRENT_DATE)
       AND (NOT COALESCE(c.is_legally_relevant, false) OR x.for_legal_notices) ORDER BY x.is_preferred DESC NULLS LAST, x.id LIMIT 1;
    v_channel := COALESCE(immo_pj_text(p_payload, 'channel_code'), c.extra ->> 'channel_code', v_pc.channel_code, lt.default_channel_code,
                          (SELECT d.default_channel_code FROM communication_types_immo d WHERE d.code = c.type_code));
    IF v_channel IS NULL THEN PERFORM immo_raise('channel_missing', 'Es ist kein Versandkanal gewählt', jsonb_build_object('communication_id', c.id)); END IF;
    SELECT * INTO ch FROM dispatch_channels_immo WHERE code = v_channel AND active;
    IF NOT FOUND THEN PERFORM immo_raise('param', 'Unbekannter Versandkanal', jsonb_build_object('channel_code', v_channel)); END IF;
    v_form := COALESCE(t.requires_form_code, lt.form_requirement_code, 'none');
    v_addr := immo_party_address_info(v_party, COALESCE((c.extra ->> 'as_of')::date, CURRENT_DATE));
    v_email := immo_party_email(v_party);
    IF v_form = 'text_form' AND NOT COALESCE(ch.satisfies_text_form, false) THEN
        v_block := v_block || jsonb_build_array(jsonb_build_object('code', 'form_not_satisfied', 'message', 'Der Kanal erfüllt die Textform nicht'));
    ELSIF v_form = 'written_form' AND NOT COALESCE(ch.satisfies_written_form, false) THEN
        v_block := v_block || jsonb_build_array(jsonb_build_object('code', 'form_not_satisfied', 'message', 'Der Kanal erfüllt die Schriftform nicht (eigenhändige Unterschrift auf Papier nötig)'));
    ELSIF v_form IN ('electronic_form', 'notarial', 'official_form') THEN
        v_warn := v_warn || jsonb_build_array(jsonb_build_object('code', 'form_manual', 'message', 'Die Form ist von Hand sicherzustellen'));
    END IF;
    IF COALESCE(ch.needs_address, false) AND NOT COALESCE((v_addr ->> 'complete')::boolean, false) THEN
        v_block := v_block || jsonb_build_array(jsonb_build_object('code', 'address_incomplete', 'message', 'Die Anschrift des Empfängers ist unvollständig'));
    END IF;
    IF COALESCE(ch.needs_email, false) AND v_email IS NULL THEN
        v_block := v_block || jsonb_build_array(jsonb_build_object('code', 'email_missing', 'message', 'Für den Empfänger ist keine E-Mail-Adresse erfasst'));
    END IF;
    IF COALESCE(ch.is_electronic, false) AND v_pc.id IS NOT NULL AND v_pc.channel_code = v_channel AND v_pc.consent_status_code NOT IN ('given', 'not_required') THEN
        v_warn := v_warn || jsonb_build_array(jsonb_build_object('code', 'channel_consent', 'message', 'Der Kanal ist ohne Einwilligung des Empfängers erfasst'));
    END IF;
    IF COALESCE(ch.is_electronic, false) AND v_pc.only_letter THEN
        v_warn := v_warn || jsonb_build_array(jsonb_build_object('code', 'only_letter', 'message', 'Der Empfänger wünscht nur Briefpost'));
    END IF;
    v_proof := COALESCE(immo_pj_text(p_payload, 'proof_code'), lt.recommended_proof_code);
    RETURN immo_ok(jsonb_build_object('communication_id', c.id, 'channel_code', v_channel, 'proof_code', v_proof, 'deadline_date', COALESCE(immo_pj_date(p_payload, 'deadline_date'), c.answer_due_on),
        'form_requirement_code', v_form, 'blocking', v_block, 'warnings', v_warn,
        'recipient', jsonb_build_object('party_id', v_party, 'name', CASE WHEN v_party IS NOT NULL THEN immo_party_name(v_party) END, 'address', v_addr ->> 'text', 'email', v_email)));
END
$$;

-- Ereignis an der Versandzeile festhalten
CREATE OR REPLACE FUNCTION immo_dispatch_event(p_dispatch_id bigint, p_event text, p_payload jsonb DEFAULT NULL, p_at timestamptz DEFAULT now()) RETURNS void LANGUAGE sql AS $$
    INSERT INTO dispatch_events_immo (dispatch_id, event_at, event_code, source, payload, employee_id) VALUES (p_dispatch_id, COALESCE(p_at, now()), p_event, 'immo', p_payload, immo_current_employee())
$$;

-- Schreiben versenden. payload: communication_id, channel_code, proof_code (Zugangsnachweis), deadline_date, mark_sent (true = der Versand ist bereits erfolgt, z. B. Einwurf von Hand),
-- sent_at, proof_reference, witness_name. Reihenfolge: Vorprüfung, Rechtsprüfung des Schreibens (Tor), Versandzeile als Entwurf, Rechtsprüfung der Versandzeile (Tor), dann Status queued
-- oder sent. Blockiert das Tor, wird nichts versendet: Ergebnis {sent: false, blocked: true, blocking, warnings} (die Befunde bleiben gespeichert).
CREATE OR REPLACE FUNCTION immo_communication_send(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    c communications_immo%ROWTYPE;
    v_prep jsonb;
    v_gate jsonb;
    v_dgate jsonb;
    v_block jsonb;
    v_warn jsonb;
    v_prim jsonb;
    v_party integer;
    v_ent jsonb;
    v_addr jsonb;
    v_did bigint;
    v_sent boolean := COALESCE(immo_pj_bool(p_payload, 'mark_sent', false), false);
    v_at timestamptz := COALESCE(immo_pj_ts(p_payload, 'sent_at'), now());
    v_status text;
    v_doc integer;
    v_hash text;
    v_pages integer;
BEGIN
    SELECT * INTO c FROM communications_immo WHERE id = immo_pj_bigint(p_payload, 'communication_id') FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Schreiben nicht gefunden', jsonb_build_object('communication_id', immo_pj_bigint(p_payload, 'communication_id'))); END IF;
    IF c.direction_code <> 'out' THEN PERFORM immo_raise('communication_status', 'Nur ausgehende Schreiben lassen sich versenden'); END IF;
    IF c.status_code <> 'draft' THEN PERFORM immo_raise('communication_status', 'Das Schreiben ist bereits eingereiht, versendet oder verworfen', jsonb_build_object('status_code', c.status_code)); END IF;
    v_prep := immo_dispatch_prepare(p_payload);
    v_party := (v_prep -> 'recipient' ->> 'party_id')::integer;
    v_block := v_prep -> 'blocking';
    v_warn := v_prep -> 'warnings';
    -- Kanal und Frist am Schreiben merken, damit die Regeln sie lesen
    UPDATE communications_immo SET extra = COALESCE(extra, '{}'::jsonb) || jsonb_build_object('channel_code', v_prep ->> 'channel_code'),
           answer_due_on = COALESCE(immo_pj_date(p_payload, 'deadline_date'), answer_due_on) WHERE id = c.id;
    v_gate := immo_compliance_gate('communication', c.id);
    IF NOT (v_gate ->> 'can_finalize')::boolean OR jsonb_array_length(v_block) > 0 THEN
        RETURN immo_ok(jsonb_build_object('sent', false, 'blocked', true, 'communication_id', c.id, 'dispatch_ids', '[]'::jsonb,
                       'blocking', COALESCE(v_gate -> 'blocking', '[]'::jsonb) || v_block || CASE WHEN NOT (v_gate ->> 'can_finalize')::boolean THEN COALESCE(v_gate -> 'warning_open', '[]'::jsonb) ELSE '[]'::jsonb END,
                       'warnings', v_warn || CASE WHEN (v_gate ->> 'can_finalize')::boolean THEN COALESCE(v_gate -> 'warning_open', '[]'::jsonb) ELSE '[]'::jsonb END));
    END IF;
    v_prim := immo_communication_primary(c.id);
    v_ent := COALESCE(c.extra -> 'entity', '{}'::jsonb);
    v_addr := immo_party_address_info(v_party);
    v_doc := c.document_id;
    SELECT d.file_hash, d.page_count INTO v_hash, v_pages FROM documents_immo d WHERE d.id = v_doc;
    -- ohne Dokument gilt der Inhalt als Fingerabdruck: derselbe Inhalt an dieselbe Person im selben Kanal ist eine Dublette, ein anderer Brief nicht
    v_hash := COALESCE(v_hash, encode(sha256(convert_to(COALESCE(c.subject, '') || E'\n' || COALESCE(c.body_html, c.body_text, ''), 'UTF8')), 'hex'));
    INSERT INTO dispatches_immo (entity_type, entity_id, settlement_id, settlement_revision, contract_id, party_id, owner_id, communication_id, document_id, document_sha256, channel_code, status_code,
            recipient_name, recipient_email, recipient_address, recipient_address_id, subject, body_snapshot, pages, delivery_proof_code, proof_reference, witness_name, deadline_date, employee_id,
            settlement_tenant_id, created_by)
    VALUES (COALESCE(v_prim ->> 'entity_type', 'communication'), COALESCE((v_prim ->> 'entity_id')::bigint, c.id), immo_pj_int(v_ent, 'settlement_id'),
            (SELECT s.version_no FROM settlements_immo s WHERE s.id = immo_pj_int(v_ent, 'settlement_id')), immo_pj_int(v_ent, 'contract_id'), v_party, c.owner_id, c.id, v_doc, v_hash,
            v_prep ->> 'channel_code', 'draft', v_prep -> 'recipient' ->> 'name', v_prep -> 'recipient' ->> 'email', v_prep -> 'recipient' ->> 'address', (v_addr ->> 'id')::integer, c.subject,
            COALESCE(c.body_html, c.body_text), v_pages, v_prep ->> 'proof_code', immo_pj_text(p_payload, 'proof_reference'), immo_pj_text(p_payload, 'witness_name'),
            (v_prep ->> 'deadline_date')::date, immo_current_employee(), immo_pj_int(v_ent, 'settlement_tenant_id'), immo_current_employee())
    RETURNING id INTO v_did;
    v_dgate := immo_compliance_gate('dispatch', v_did);
    IF NOT (v_dgate ->> 'can_finalize')::boolean THEN
        RETURN immo_ok(jsonb_build_object('sent', false, 'blocked', true, 'communication_id', c.id, 'dispatch_ids', '[]'::jsonb, 'draft_dispatch_id', v_did,
                       'blocking', COALESCE(v_dgate -> 'blocking', '[]'::jsonb) || COALESCE(v_dgate -> 'warning_open', '[]'::jsonb), 'warnings', v_warn));
    END IF;
    v_status := CASE WHEN v_sent THEN 'sent' ELSE 'queued' END;
    UPDATE dispatches_immo SET status_code = v_status, sent_at = CASE WHEN v_sent THEN v_at END WHERE id = v_did;
    PERFORM immo_dispatch_event(v_did, CASE WHEN v_sent THEN 'sent' ELSE 'queued' END, jsonb_build_object('channel_code', v_prep ->> 'channel_code'), v_at);
    UPDATE communications_immo SET status_code = CASE WHEN v_sent THEN 'sent' ELSE 'ready' END, occurred_at = CASE WHEN v_sent THEN v_at ELSE occurred_at END WHERE id = c.id;
    IF v_sent THEN PERFORM immo_dispatch_after_sent(v_did); END IF;
    RETURN immo_ok(jsonb_build_object('sent', v_sent, 'queued', NOT v_sent, 'blocked', false, 'communication_id', c.id, 'dispatch_ids', jsonb_build_array(v_did), 'dispatch_id', v_did,
                   'blocking', '[]'::jsonb, 'warnings', v_warn || COALESCE(v_dgate -> 'warning_open', '[]'::jsonb), 'channel_code', v_prep ->> 'channel_code'));
END
$$;

-- Folgen einer Absendung: Abrechnung beim Mieter als versendet, Ereignis an die Vorgangsmaschine
CREATE OR REPLACE FUNCTION immo_dispatch_after_sent(p_dispatch_id bigint) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    d dispatches_immo%ROWTYPE;
BEGIN
    SELECT * INTO d FROM dispatches_immo WHERE id = p_dispatch_id;
    IF d.settlement_tenant_id IS NOT NULL THEN
        UPDATE settlement_tenants_immo SET delivery_status_code = 'sent', sent_on = COALESCE(immo_local_date(d.sent_at), CURRENT_DATE) WHERE id = d.settlement_tenant_id AND delivery_status_code IN ('pending', 'prepared');
    END IF;
    PERFORM immo_process_signal('dispatch.sent', 'dispatch', p_dispatch_id, jsonb_build_object('communication_id', d.communication_id, 'channel_code', d.channel_code));
END
$$;

-- Serienbrief versenden: jedes Schreiben der Sammlung einzeln durch Vorprüfung und Tor; blockierte bleiben Entwurf. payload wie bei immo_communication_send (ohne communication_id)
CREATE OR REPLACE FUNCTION immo_communication_batch_send(p_batch_id integer, p_payload jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    c record;
    r jsonb;
    v_res jsonb := '[]'::jsonb;
    v_sent integer := 0;
    v_blocked integer := 0;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM communication_batches_immo WHERE id = p_batch_id) THEN PERFORM immo_raise('not_found', 'Sammlung nicht gefunden', jsonb_build_object('batch_id', p_batch_id)); END IF;
    FOR c IN SELECT id FROM communications_immo WHERE batch_id = p_batch_id AND status_code = 'draft' ORDER BY id LOOP
        BEGIN
            r := immo_communication_send(COALESCE(p_payload, '{}'::jsonb) || jsonb_build_object('communication_id', c.id));
        EXCEPTION WHEN OTHERS THEN
            r := jsonb_build_object('ok', false, 'sent', false, 'blocked', true, 'communication_id', c.id, 'error', SQLERRM);
        END;
        IF COALESCE((r ->> 'blocked')::boolean, true) THEN v_blocked := v_blocked + 1; ELSE v_sent := v_sent + 1; END IF;
        v_res := v_res || jsonb_build_array(jsonb_build_object('communication_id', c.id, 'sent', COALESCE((r ->> 'sent')::boolean, false), 'queued', COALESCE((r ->> 'queued')::boolean, false),
                   'blocked', COALESCE((r ->> 'blocked')::boolean, true), 'blocking', r -> 'blocking', 'error', r ->> 'error'));
    END LOOP;
    UPDATE communication_batches_immo SET status_code = CASE WHEN v_blocked = 0 AND v_sent > 0 THEN 'sent' ELSE status_code END, executed_at = CASE WHEN v_sent > 0 THEN now() ELSE executed_at END WHERE id = p_batch_id;
    RETURN immo_ok(jsonb_build_object('batch_id', p_batch_id, 'sent_or_queued', v_sent, 'blocked', v_blocked, 'results', v_res));
END
$$;

-- ---------------------------------------------------------------------------------------------------------------------------------------
-- Rückmeldungen und Zugang
-- ---------------------------------------------------------------------------------------------------------------------------------------

-- Rückmeldung zur Versandzeile. event: event_code (queued, sent, delivered, returned, bounced, read, failed, canceled, proof_added, retried), event_at,
-- tracking_code, tracking_status, provider_status, cost_net, cost_gross, proof_code, proof_reference, proof_document_id, witness_name, error.
-- Nach dem Status sent sind Empfänger, Dokument, Text und Kanal unveränderlich (Trigger); hier ändern sich nur Status und Nachweise.
CREATE OR REPLACE FUNCTION immo_dispatch_status(p_dispatch_id bigint, p_event jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    d dispatches_immo%ROWTYPE;
    v_code text := immo_pj_text(p_event, 'event_code');
    v_at timestamptz := COALESCE(immo_pj_ts(p_event, 'event_at'), now());
    v_new text;
    v_final boolean;
    v_rec jsonb;
BEGIN
    SELECT * INTO d FROM dispatches_immo WHERE id = p_dispatch_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Versand nicht gefunden', jsonb_build_object('dispatch_id', p_dispatch_id)); END IF;
    IF v_code IS NULL OR NOT EXISTS (SELECT 1 FROM dispatch_event_codes_immo WHERE code = v_code AND active) THEN PERFORM immo_raise('param', 'Unbekanntes Ereignis', jsonb_build_object('event_code', v_code)); END IF;
    SELECT is_final INTO v_final FROM dispatch_statuses_immo WHERE code = d.status_code;
    IF COALESCE(v_final, false) AND v_code NOT IN ('proof_added', 'read') AND NOT (d.status_code = 'delivered' AND v_code = 'delivered') THEN
        PERFORM immo_raise('dispatch_final', 'Der Versand ist abgeschlossen', jsonb_build_object('status_code', d.status_code));
    END IF;
    IF d.status_code = 'draft' AND v_code <> 'queued' AND v_code <> 'canceled' THEN
        PERFORM immo_raise('dispatch_not_released', 'Der Versand ist noch nicht freigegeben (Entwurf)', jsonb_build_object('dispatch_id', p_dispatch_id));
    END IF;
    v_new := CASE v_code WHEN 'queued' THEN 'queued' WHEN 'retried' THEN 'queued' WHEN 'sent' THEN 'sent' WHEN 'delivered' THEN 'delivered' WHEN 'returned' THEN 'returned'
                         WHEN 'bounced' THEN 'bounced' WHEN 'failed' THEN 'failed' WHEN 'canceled' THEN 'canceled' ELSE d.status_code END;
    UPDATE dispatches_immo SET status_code = v_new,
           sent_at = CASE WHEN v_code = 'sent' THEN v_at ELSE sent_at END,
           delivered_at = CASE WHEN v_code = 'delivered' THEN v_at ELSE delivered_at END,
           read_at = CASE WHEN v_code = 'read' THEN v_at ELSE read_at END,
           tracking_code = COALESCE(immo_pj_text(p_event, 'tracking_code'), tracking_code), tracking_status = COALESCE(immo_pj_text(p_event, 'tracking_status'), tracking_status),
           provider_status = COALESCE(immo_pj_text(p_event, 'provider_status'), provider_status), provider_job_id = COALESCE(immo_pj_text(p_event, 'provider_job_id'), provider_job_id),
           cost_net = COALESCE(immo_parse_number(p_event ->> 'cost_net'), cost_net), cost_gross = COALESCE(immo_parse_number(p_event ->> 'cost_gross'), cost_gross),
           delivery_proof_code = COALESCE(immo_pj_text(p_event, 'proof_code'), delivery_proof_code), proof_reference = COALESCE(immo_pj_text(p_event, 'proof_reference'), proof_reference),
           proof_document_id = COALESCE(immo_pj_int(p_event, 'proof_document_id'), proof_document_id), witness_name = COALESCE(immo_pj_text(p_event, 'witness_name'), witness_name),
           error = CASE WHEN v_code = 'failed' THEN COALESCE(immo_pj_text(p_event, 'error'), 'Fehlgeschlagen') ELSE error END WHERE id = p_dispatch_id;
    PERFORM immo_dispatch_event(p_dispatch_id, v_code, p_event, v_at);
    IF v_code = 'sent' THEN
        UPDATE communications_immo SET status_code = 'sent', occurred_at = v_at WHERE id = d.communication_id AND status_code IN ('draft', 'ready');
        PERFORM immo_dispatch_after_sent(p_dispatch_id);
    ELSIF v_code = 'canceled' AND d.communication_id IS NOT NULL THEN
        UPDATE communications_immo SET status_code = 'draft' WHERE id = d.communication_id AND status_code = 'ready';
    ELSIF v_code IN ('bounced', 'failed', 'returned') AND d.communication_id IS NOT NULL THEN
        UPDATE communications_immo SET status_code = 'failed' WHERE id = d.communication_id AND status_code IN ('ready', 'sent');
    END IF;
    IF v_code = 'delivered' AND d.settlement_tenant_id IS NOT NULL THEN
        UPDATE settlement_tenants_immo SET delivery_status_code = 'delivered', delivered_on = v_at::date WHERE id = d.settlement_tenant_id;
    END IF;
    IF v_code IN ('delivered', 'proof_added') THEN
        BEGIN
            v_rec := immo_legal_receipt(p_dispatch_id, p_event);
        EXCEPTION WHEN OTHERS THEN
            IF SQLERRM <> 'IMMO_PROOF_MISSING' THEN RAISE; END IF;
            v_rec := NULL;
        END;
    END IF;
    IF v_code = 'delivered' THEN
        PERFORM immo_process_signal('dispatch.delivered', 'dispatch', p_dispatch_id, jsonb_build_object('communication_id', d.communication_id));
        IF d.settlement_id IS NOT NULL THEN PERFORM immo_process_signal('settlement.delivered', 'settlement', d.settlement_id, jsonb_build_object('dispatch_id', p_dispatch_id)); END IF;
    END IF;
    RETURN immo_ok(jsonb_build_object('dispatch_id', p_dispatch_id, 'status_code', v_new, 'legal_receipt', v_rec,
                   'events', (SELECT jsonb_agg(jsonb_build_object('event_code', e.event_code, 'event_at', e.event_at) ORDER BY e.event_at, e.id) FROM dispatch_events_immo e WHERE e.dispatch_id = p_dispatch_id)));
END
$$;

-- Zugang (Rechtswirkung) berechnen. Regel = Regel der Nachweisart, sonst des Kanals; Rechengrundlage steht in receipt_rule_params_immo (Anker, Werktage, Uhrzeit).
-- override: receipt_on (Tag laut Zeugenerklärung oder Protokoll), delivered_at, proof_code. Ohne belegbaren Zugang: Fehler IMMO_PROOF_MISSING.
-- Vergleicht mit deadline_date: within_deadline = false, wenn der Zugang nach der Frist liegt.
CREATE OR REPLACE FUNCTION immo_legal_receipt(p_dispatch_id bigint, p_override jsonb DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    d dispatches_immo%ROWTYPE;
    ch dispatch_channels_immo%ROWTYPE;
    pt delivery_proof_types_immo%ROWTYPE;
    pr receipt_rule_params_immo%ROWTYPE;
    v_proof text;
    v_rule text;
    v_anchor timestamptz;
    v_day date;
    v_left integer;
    v_receipt timestamptz;
    v_region text := NULLIF(immo_setting('default_region_code'), '');
    v_override timestamptz;
    v_within boolean;
BEGIN
    SELECT * INTO d FROM dispatches_immo WHERE id = p_dispatch_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Versand nicht gefunden', jsonb_build_object('dispatch_id', p_dispatch_id)); END IF;
    SELECT * INTO ch FROM dispatch_channels_immo WHERE code = d.channel_code;
    v_proof := COALESCE(immo_pj_text(p_override, 'proof_code'), d.delivery_proof_code);
    SELECT * INTO pt FROM delivery_proof_types_immo WHERE code = v_proof;
    v_rule := CASE WHEN pt.code IS NOT NULL AND pt.code <> 'none' THEN COALESCE(pt.receipt_rule_code, ch.receipt_rule_code) ELSE ch.receipt_rule_code END;
    SELECT * INTO pr FROM receipt_rule_params_immo WHERE rule_code = v_rule;
    IF v_rule IS NULL OR pr.rule_code IS NULL OR pr.anchor_code = 'none' THEN
        PERFORM immo_raise('proof_missing', 'Der Zugang lässt sich so nicht belegen: bitte Versandweg und Nachweis prüfen', jsonb_build_object('dispatch_id', p_dispatch_id, 'channel_code', d.channel_code, 'proof_code', v_proof));
    END IF;
    v_override := COALESCE(immo_pj_ts(p_override, 'receipt_on'), immo_pj_ts(p_override, 'receipt_at'));
    v_anchor := CASE pr.anchor_code WHEN 'sent_at' THEN d.sent_at
                                    WHEN 'delivered_at' THEN COALESCE(immo_pj_ts(p_override, 'delivered_at'), d.delivered_at)
                                    WHEN 'override' THEN v_override
                                    WHEN 'delivered_or_override' THEN COALESCE(v_override, immo_pj_ts(p_override, 'delivered_at'), d.delivered_at) END;
    IF v_anchor IS NULL THEN
        PERFORM immo_raise('proof_missing', 'Für die Zugangsregel fehlt der Zeitpunkt (Absendung, Zustellung oder Nachweisdatum)', jsonb_build_object('dispatch_id', p_dispatch_id, 'rule_code', v_rule, 'anchor', pr.anchor_code));
    END IF;
    v_day := v_anchor::date;
    v_left := pr.working_days;
    IF pr.cutoff_hour IS NOT NULL AND extract(hour FROM v_anchor) >= pr.cutoff_hour THEN v_left := v_left + 1; END IF;
    IF v_left = 0 THEN
        v_receipt := v_anchor;
    ELSE
        WHILE v_left > 0 LOOP
            v_day := v_day + 1;
            IF immo_is_workday(v_day, v_region) THEN v_left := v_left - 1; END IF;
        END LOOP;
        v_receipt := v_day::timestamptz;
    END IF;
    UPDATE dispatches_immo SET legal_receipt_at = v_receipt, legal_receipt_basis = v_rule || COALESCE(' / ' || v_proof, ''), delivery_proof_code = COALESCE(v_proof, delivery_proof_code) WHERE id = p_dispatch_id;
    PERFORM immo_dispatch_event(p_dispatch_id, 'proof_added', jsonb_build_object('rule_code', v_rule, 'legal_receipt_at', v_receipt), now());
    v_within := CASE WHEN d.deadline_date IS NULL THEN NULL ELSE v_receipt::date <= d.deadline_date END;
    RETURN immo_ok(jsonb_build_object('dispatch_id', p_dispatch_id, 'legal_receipt_at', v_receipt, 'rule_code', v_rule, 'rule_name', (SELECT name FROM receipt_rules_immo WHERE code = v_rule),
                   'proof_code', v_proof, 'deadline_date', d.deadline_date, 'within_deadline', v_within));
END
$$;

-- Versandzeile mit Ereignissen
CREATE OR REPLACE FUNCTION immo_dispatch_get(p_dispatch_id bigint) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    d dispatches_immo%ROWTYPE;
BEGIN
    SELECT * INTO d FROM dispatches_immo WHERE id = p_dispatch_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Versand nicht gefunden', jsonb_build_object('dispatch_id', p_dispatch_id)); END IF;
    RETURN immo_ok(jsonb_build_object('dispatch', to_jsonb(d) - 'body_snapshot', 'events', COALESCE((SELECT jsonb_agg(jsonb_build_object('event_code', e.event_code, 'event_at', e.event_at, 'source', e.source)
                                                                                                          ORDER BY e.event_at, e.id) FROM dispatch_events_immo e WHERE e.dispatch_id = d.id), '[]'::jsonb)));
END
$$;

-- Schutz der Versandzeile nach der Absendung: Empfänger, Dokument, Text und Kanal bleiben, nur Status und Nachweise ändern sich
CREATE OR REPLACE FUNCTION immo_dispatches_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.status_code IN ('sent', 'delivered', 'returned', 'bounced') AND (
           NEW.recipient_name IS DISTINCT FROM OLD.recipient_name OR NEW.recipient_email IS DISTINCT FROM OLD.recipient_email OR NEW.recipient_address IS DISTINCT FROM OLD.recipient_address
        OR NEW.document_sha256 IS DISTINCT FROM OLD.document_sha256 OR NEW.body_snapshot IS DISTINCT FROM OLD.body_snapshot OR NEW.channel_code IS DISTINCT FROM OLD.channel_code
        OR NEW.document_id IS DISTINCT FROM OLD.document_id OR NEW.subject IS DISTINCT FROM OLD.subject) THEN
        PERFORM immo_raise('locked', 'Ein versendeter Versand ist unveränderlich (Empfänger, Dokument, Text, Kanal)', jsonb_build_object('dispatch_id', OLD.id));
    END IF;
    RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS trg_dispatches_immo_guard ON dispatches_immo;
CREATE TRIGGER trg_dispatches_immo_guard BEFORE UPDATE ON dispatches_immo FOR EACH ROW EXECUTE FUNCTION immo_dispatches_guard();

-- ---------------------------------------------------------------------------------------------------------------------------------------
-- Eingang und Schriftverkehrsakte
-- ---------------------------------------------------------------------------------------------------------------------------------------

-- Eingehendes Schreiben erfassen (Brief, E-Mail, Telefonat, Vermerk). payload: type_code, subject, body_text, sender_party_id, sender_name, occurred_at, document_id (Scan),
-- entity (Sachen wie beim Entwurf), owner_id, in_reply_to_id, is_legally_relevant, answer_due_on (legt eine Frist an, wenn die Hauptsache Fristen erlaubt), email_message_id.
CREATE OR REPLACE FUNCTION immo_communication_receive(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_type text := COALESCE(immo_pj_text(p_payload, 'type_code'), 'letter');
    v_ent jsonb := COALESCE(p_payload -> 'entity', '{}'::jsonb);
    v_parent communications_immo%ROWTYPE;
    v_id bigint;
    v_prim jsonb;
    v_dl bigint;
    v_due date := immo_pj_date(p_payload, 'answer_due_on');
    v_doc integer := immo_pj_int(p_payload, 'document_id');
    v_sender integer := immo_pj_int(p_payload, 'sender_party_id');
    v_owner integer := COALESCE(immo_pj_int(p_payload, 'owner_id'), immo_pj_int(v_ent, 'owner_id'), (SELECT c.owner_id FROM contracts_immo c WHERE c.id = immo_pj_int(v_ent, 'contract_id')));
BEGIN
    IF NOT EXISTS (SELECT 1 FROM communication_types_immo WHERE code = v_type AND active) THEN PERFORM immo_raise('param', 'Unbekannte Art des Schreibens', jsonb_build_object('type_code', v_type)); END IF;
    IF immo_pj_text(p_payload, 'subject') IS NULL AND immo_pj_text(p_payload, 'body_text') IS NULL AND v_doc IS NULL THEN
        PERFORM immo_raise('param', 'Betreff, Text oder Dokument fehlt', jsonb_build_object('field', 'subject'));
    END IF;
    IF immo_pj_bigint(p_payload, 'in_reply_to_id') IS NOT NULL THEN
        SELECT * INTO v_parent FROM communications_immo WHERE id = immo_pj_bigint(p_payload, 'in_reply_to_id');
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Das beantwortete Schreiben besteht nicht', jsonb_build_object('communication_id', immo_pj_bigint(p_payload, 'in_reply_to_id'))); END IF;
    END IF;
    IF v_sender IS NULL AND immo_pj_int(v_ent, 'party_id') IS NOT NULL THEN v_sender := immo_pj_int(v_ent, 'party_id'); END IF;
    INSERT INTO communications_immo (direction_code, type_code, status_code, subject, body_text, owner_id, sender_party_id, sender_name, occurred_at, document_id, email_message_id, is_legally_relevant,
            answer_due_on, in_reply_to_id, thread_id, language, extra, created_by)
    VALUES ('in', v_type, 'received', immo_pj_text(p_payload, 'subject'), immo_pj_text(p_payload, 'body_text'), v_owner, v_sender,
            COALESCE(immo_pj_text(p_payload, 'sender_name'), CASE WHEN v_sender IS NOT NULL THEN immo_party_name(v_sender) END), COALESCE(immo_pj_ts(p_payload, 'occurred_at'), now()), v_doc,
            immo_pj_text(p_payload, 'email_message_id'), COALESCE(immo_pj_bool(p_payload, 'is_legally_relevant', false), false), v_due, v_parent.id, COALESCE(v_parent.thread_id, v_parent.id),
            immo_pj_text(p_payload, 'language'), jsonb_build_object('entity', v_ent), immo_current_employee())
    RETURNING id INTO v_id;
    IF v_parent.id IS NULL THEN UPDATE communications_immo SET thread_id = v_id WHERE id = v_id; END IF;
    PERFORM immo_communication_link_entities(v_id, v_ent || CASE WHEN v_sender IS NOT NULL THEN jsonb_build_object('party_id', v_sender) ELSE '{}'::jsonb END);
    IF v_doc IS NOT NULL THEN
        INSERT INTO communication_documents_immo (communication_id, document_id, role_code) VALUES (v_id, v_doc, 'correspondence');
        FOR v_prim IN SELECT jsonb_build_object('t', l.entity_type, 'i', l.entity_id) FROM communication_links_immo l WHERE l.communication_id = v_id ORDER BY l.is_primary DESC NULLS LAST, l.id LIMIT 1 LOOP
            PERFORM immo_document_link(v_doc, v_prim ->> 't', (v_prim ->> 'i')::bigint, 'correspondence');
        END LOOP;
    END IF;
    v_prim := immo_communication_primary(v_id);
    IF v_due IS NOT NULL AND v_prim ->> 'entity_type' IS NOT NULL AND EXISTS (SELECT 1 FROM entity_types_immo e WHERE e.code = v_prim ->> 'entity_type' AND e.allow_deadlines) THEN
        v_dl := immo_deadline_create(jsonb_build_object('entity_type', v_prim ->> 'entity_type', 'entity_id', (v_prim ->> 'entity_id')::bigint, 'deadline_type_code', 'answer_due', 'due_on', v_due::text,
                'title', 'Antwort auf: ' || COALESCE(immo_pj_text(p_payload, 'subject'), 'Schreiben'), 'owner_id', v_owner, 'source_code', 'manual'));
        UPDATE communications_immo SET deadline_id = v_dl WHERE id = v_id;
    END IF;
    PERFORM immo_process_signal('communication.received', 'communication', v_id, jsonb_build_object('type_code', v_type));
    RETURN immo_ok(jsonb_build_object('communication_id', v_id, 'thread_id', COALESCE(v_parent.thread_id, v_parent.id, v_id), 'deadline_id', v_dl));
END
$$;

-- Schriftverkehrsakte einer Sache: ein- und ausgehende Schreiben, neueste zuerst, mit Versandstand. Filter: direction, from, to, with_related, limit, offset
CREATE OR REPLACE FUNCTION immo_correspondence_file(p_entity_type text, p_entity_id bigint, p_filter jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_dir text := immo_pj_text(p_filter, 'direction');
    v_from date := immo_pj_date(p_filter, 'from');
    v_to date := immo_pj_date(p_filter, 'to');
    v_rel boolean := COALESCE(immo_pj_bool(p_filter, 'with_related', false), false);
    v_limit integer := GREATEST(LEAST(COALESCE(immo_pj_int(p_filter, 'limit'), 200), 1000), 1);
    v_off integer := GREATEST(COALESCE(immo_pj_int(p_filter, 'offset'), 0), 0);
    v_rows jsonb;
    v_total integer;
BEGIN
    WITH ents AS (
        SELECT p_entity_type AS entity_type, p_entity_id AS entity_id
        UNION SELECT r.entity_type, r.entity_id FROM immo_entity_related(p_entity_type, p_entity_id) r WHERE v_rel
    ), sel AS (
        SELECT DISTINCT c.id FROM communications_immo c JOIN communication_links_immo l ON l.communication_id = c.id JOIN ents e ON e.entity_type = l.entity_type AND e.entity_id = l.entity_id
         WHERE (v_dir IS NULL OR c.direction_code = v_dir) AND (v_from IS NULL OR c.occurred_at::date >= v_from) AND (v_to IS NULL OR c.occurred_at::date <= v_to)
    )
    SELECT count(*) INTO v_total FROM sel;
    SELECT COALESCE(jsonb_agg(x ORDER BY (x ->> 'occurred_at') DESC, (x ->> 'id')::bigint DESC), '[]'::jsonb) INTO v_rows FROM (
        WITH ents AS (
            SELECT p_entity_type AS entity_type, p_entity_id AS entity_id
            UNION SELECT r.entity_type, r.entity_id FROM immo_entity_related(p_entity_type, p_entity_id) r WHERE v_rel
        )
        SELECT jsonb_build_object('id', c.id, 'direction_code', c.direction_code, 'type_code', c.type_code, 'status_code', c.status_code, 'subject', c.subject, 'occurred_at', c.occurred_at,
                 'recipient_summary', c.recipient_summary, 'sender_name', c.sender_name, 'is_legally_relevant', c.is_legally_relevant, 'ai_drafted', c.ai_drafted, 'thread_id', c.thread_id,
                 'answer_due_on', c.answer_due_on, 'document_id', c.document_id, 'batch_id', c.batch_id,
                 'dispatch', (SELECT jsonb_build_object('id', d.id, 'channel_code', d.channel_code, 'status_code', d.status_code, 'sent_at', d.sent_at, 'delivered_at', d.delivered_at,
                                  'legal_receipt_at', d.legal_receipt_at, 'delivery_proof_code', d.delivery_proof_code) FROM dispatches_immo d WHERE d.communication_id = c.id ORDER BY d.id DESC LIMIT 1)) AS x
          FROM communications_immo c
         WHERE c.id IN (SELECT DISTINCT c2.id FROM communications_immo c2 JOIN communication_links_immo l ON l.communication_id = c2.id JOIN ents e ON e.entity_type = l.entity_type AND e.entity_id = l.entity_id
                         WHERE (v_dir IS NULL OR c2.direction_code = v_dir) AND (v_from IS NULL OR c2.occurred_at::date >= v_from) AND (v_to IS NULL OR c2.occurred_at::date <= v_to))
         ORDER BY c.occurred_at DESC, c.id DESC LIMIT v_limit OFFSET v_off) s;
    RETURN immo_ok(jsonb_build_object('communications', v_rows, 'total', v_total));
END
$$;

-- Kanalvorgabe einer Person (bevorzugter Kanal, nur Brief, Einwilligung mit Quelle und Datum)
CREATE OR REPLACE FUNCTION immo_party_channel_save(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_party integer := immo_pj_int(p_payload, 'party_id');
    v_ch text := immo_pj_text(p_payload, 'channel_code');
    v_cons text := COALESCE(immo_pj_text(p_payload, 'consent_status_code'), 'unknown');
    v_id integer;
BEGIN
    IF v_party IS NULL OR v_ch IS NULL THEN PERFORM immo_raise('param', 'Person und Kanal sind nötig', jsonb_build_object('field', 'party_id')); END IF;
    IF NOT EXISTS (SELECT 1 FROM dispatch_channels_immo WHERE code = v_ch) THEN PERFORM immo_raise('param', 'Unbekannter Versandkanal', jsonb_build_object('channel_code', v_ch)); END IF;
    IF NOT EXISTS (SELECT 1 FROM consent_statuses_immo WHERE code = v_cons) THEN PERFORM immo_raise('param', 'Unbekannter Einwilligungsstatus', jsonb_build_object('consent_status_code', v_cons)); END IF;
    SELECT id INTO v_id FROM party_channels_immo WHERE party_id = v_party AND channel_code = v_ch AND valid_to IS NULL ORDER BY id DESC LIMIT 1;
    IF v_id IS NULL THEN
        INSERT INTO party_channels_immo (party_id, channel_code, contact_id, address_id, is_preferred, only_letter, for_legal_notices, consent_status_code, consented_on, consent_source, consent_document_id, valid_from, note, created_by)
        VALUES (v_party, v_ch, immo_pj_int(p_payload, 'contact_id'), immo_pj_int(p_payload, 'address_id'), COALESCE(immo_pj_bool(p_payload, 'is_preferred', false), false),
                COALESCE(immo_pj_bool(p_payload, 'only_letter', false), false), COALESCE(immo_pj_bool(p_payload, 'for_legal_notices', true), true), v_cons,
                CASE WHEN v_cons = 'given' THEN COALESCE(immo_pj_date(p_payload, 'consented_on'), CURRENT_DATE) END, immo_pj_text(p_payload, 'consent_source'), immo_pj_int(p_payload, 'consent_document_id'),
                COALESCE(immo_pj_date(p_payload, 'valid_from'), CURRENT_DATE), immo_pj_text(p_payload, 'note'), immo_current_employee())
        RETURNING id INTO v_id;
    ELSE
        UPDATE party_channels_immo SET is_preferred = COALESCE(immo_pj_bool(p_payload, 'is_preferred'), is_preferred), only_letter = COALESCE(immo_pj_bool(p_payload, 'only_letter'), only_letter),
               for_legal_notices = COALESCE(immo_pj_bool(p_payload, 'for_legal_notices'), for_legal_notices), consent_status_code = v_cons,
               consented_on = CASE WHEN v_cons = 'given' THEN COALESCE(immo_pj_date(p_payload, 'consented_on'), consented_on, CURRENT_DATE) ELSE consented_on END,
               consent_source = COALESCE(immo_pj_text(p_payload, 'consent_source'), consent_source), consent_document_id = COALESCE(immo_pj_int(p_payload, 'consent_document_id'), consent_document_id) WHERE id = v_id;
    END IF;
    RETURN immo_ok(jsonb_build_object('party_channel_id', v_id, 'consent_status_code', v_cons));
END
$$;

COMMENT ON FUNCTION immo_party_address_info(integer, date, integer) IS 'Anschrift einer Person am Stichtag mit Vollständigkeitsangabe (Straße, Postleitzahl, Ort)';
COMMENT ON FUNCTION immo_party_email(integer, date) IS 'Bevorzugte gültige E-Mail-Adresse einer Person';
COMMENT ON FUNCTION immo_contract_tenant(integer, date) IS 'Hauptmieter eines Vertrags am Stichtag (Hauptperson, Postempfänger)';
COMMENT ON FUNCTION immo_letter_placeholder_codes(text) IS 'Alle einfachen Platzhalter eines Textes (ohne Bausteinverweise)';
COMMENT ON FUNCTION immo_letter_format(text, text) IS 'Bereitet einen Wert nach Datentyp des Platzhalters für den Text auf (Datum, Betrag, Prozent, Fläche, Wahrheitswert)';
COMMENT ON FUNCTION immo_letter_expand(text, date, integer, integer) IS 'Setzt Textbausteine (Verweis mit block:) ein, rekursiv; meldet verwendete und fehlende Bausteine';
COMMENT ON FUNCTION immo_letter_values(jsonb, date) IS 'Werte der Platzhalter für eine Sache zum Stichtag aus dem Platzhalterkatalog (Quellpfad); Nicht-Auflösbares bleibt offen, ausdrückliche Werte gehen vor';
COMMENT ON FUNCTION immo_letter_render_text(text, jsonb, date, integer, boolean) IS 'Rendert einen Text: Bausteine einsetzen, Platzhalter ersetzen (HTML-sicher), nicht aufgelöste melden';
COMMENT ON FUNCTION immo_letter_template_id(text, text, integer, date) IS 'Findet die gültige Vorlage zu Code, Sprache und Eigentümer am Stichtag (Eigentümervorlage vor Systemvorlage)';
COMMENT ON FUNCTION immo_letter_render_data(integer, jsonb, date) IS 'Datenpaket einer Vorlage für Vorschau und Druck: Betreff, Text, nicht aufgelöste Platzhalter, verwendete Bausteine';
COMMENT ON FUNCTION immo_template_save(jsonb) IS 'Speichert eine Vorlage als neue Fassung (alte endet am Vortag); die rechtliche Prüfung beginnt von vorn';
COMMENT ON FUNCTION immo_template_review(integer, text) IS 'Vermerkt die rechtliche Prüfung einer Vorlage (Datum und Person)';
COMMENT ON FUNCTION immo_templates_list(jsonb) IS 'Gültige Vorlagen nach Schreibenart, Vorlagenart und Eigentümer';
COMMENT ON FUNCTION immo_letter_recipients(jsonb, date) IS 'Empfänger eines Serienbriefs aus einer Auswahl (Haus, Eigentümer, Verträge, Personen); je Vertrag der Hauptmieter, Verträge ohne Mieter werden gemeldet';
COMMENT ON FUNCTION immo_communication_link_entities(bigint, jsonb) IS 'Verknüpft ein Schreiben mit den Sachen aus dem Empfängereintrag (Mieterhöhung, Abrechnung, Vertrag, Einheit, Haus, Person, Eigentümer)';
COMMENT ON FUNCTION immo_communication_primary(bigint) IS 'Hauptsache eines Schreibens (erste markierte Verknüpfung)';
COMMENT ON FUNCTION immo_communication_draft(jsonb) IS 'Legt Schreiben als Entwurf an (Vorlage oder freier Text, Platzhalter aufgelöst); mehrere Empfänger ergeben je Empfänger ein Schreiben in einer Sammlung; KI-Entwurf nur als Vorschlag';
COMMENT ON FUNCTION immo_letter_unresolved(bigint) IS 'Platzhalter, die im aktuellen Text eines Schreibens noch stehen';
COMMENT ON FUNCTION immo_communication_update(jsonb) IS 'Ändert einen Entwurf (Text, Kanal, Frist, nachgetragene Werte mit Neurendern) und vermerkt die Freigabe eines KI-Entwurfs';
COMMENT ON FUNCTION immo_communication_get(bigint) IS 'Ein Schreiben mit Verknüpfungen, Anhängen und Versandzeilen';
COMMENT ON FUNCTION immo_dispatch_prepare(jsonb) IS 'Vorprüfung vor dem Versand: Kanalwahl, Formvorgabe, Anschrift, E-Mail, Einwilligung; schlägt den Zugangsnachweis vor';
COMMENT ON FUNCTION immo_dispatch_event(bigint, text, jsonb, timestamp with time zone) IS 'Hält ein Ereignis an einer Versandzeile fest';
COMMENT ON FUNCTION immo_communication_send(jsonb) IS 'Versendet ein Schreiben: Vorprüfung, Rechtsprüfung des Schreibens, Versandzeile, Rechtsprüfung des Versands; bei Sperre wird nichts versendet und die Befunde werden gemeldet';
COMMENT ON FUNCTION immo_dispatch_after_sent(bigint) IS 'Folgen einer Absendung: Abrechnung beim Mieter als versendet, Ereignis an die Vorgangsmaschine';
COMMENT ON FUNCTION immo_communication_batch_send(integer, jsonb) IS 'Versendet alle Schreiben einer Serienbrief-Sammlung einzeln durch Vorprüfung und Tor; gesperrte bleiben Entwurf';
COMMENT ON FUNCTION immo_dispatch_status(bigint, jsonb) IS 'Rückmeldung zu einer Versandzeile (gesendet, zugestellt, zurück, Fehler, Nachweis); berechnet bei Zustellung den Zugang und meldet Ereignisse an die Vorgangsmaschine';
COMMENT ON FUNCTION immo_legal_receipt(bigint, jsonb) IS 'Berechnet den Zugang (legal_receipt_at) nach der Zugangsregel von Nachweis oder Kanal aus Daten und vergleicht mit der Frist; ohne Beleg IMMO_PROOF_MISSING';
COMMENT ON FUNCTION immo_dispatch_get(bigint) IS 'Versandzeile mit Ereignissen';
COMMENT ON FUNCTION immo_dispatches_guard() IS 'Trigger: nach der Absendung bleiben Empfänger, Dokument, Text und Kanal einer Versandzeile unveränderlich';
COMMENT ON FUNCTION immo_communication_receive(jsonb) IS 'Erfasst ein eingehendes Schreiben mit Verknüpfungen, Scan und auf Wunsch einer Antwortfrist';
COMMENT ON FUNCTION immo_correspondence_file(text, bigint, jsonb) IS 'Schriftverkehrsakte einer Sache: ein- und ausgehende Schreiben mit Versandstand, neueste zuerst';
COMMENT ON FUNCTION immo_party_channel_save(jsonb) IS 'Speichert die Kanalvorgabe einer Person (bevorzugt, nur Brief, Einwilligung mit Quelle und Datum)';
