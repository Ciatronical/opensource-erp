-- ============================================================================
-- Paket 9g: Bildansicht der Objekte
-- Häuser als Karten (mit Foto oder Schema), Haus im Schnitt (Etagen, Wohnungen, Gemeinschaftszähler),
-- Wohnung (wer wohnt dort, Zähler), Mieter (Miete, Nebenkosten, Kontostand, letzte Abrechnung),
-- dazu die Prüfliste des Haus-Assistenten. Je Bildschirm eine Abfrage.
-- ============================================================================

-- Etage als Zahl für die Zeichnung: gepflegte Nummer, sonst aus der Bezeichnung gelesen (Keller -1, EG 0, "2. OG" 2, Dachgeschoss 90 = oben)
CREATE OR REPLACE FUNCTION immo_p9g_floor_no(p_label text, p_number integer) RETURNS integer LANGUAGE sql IMMUTABLE AS $$
    SELECT COALESCE(p_number,
        CASE WHEN p_label IS NULL OR btrim(p_label) = '' THEN NULL
             WHEN lower(p_label) ~ '(^|[^a-zäöü])(keller|kg|ug|untergeschoss|souterrain)' THEN -1
             WHEN lower(p_label) ~ '(^|[^a-zäöü0-9])(eg|erdgeschoss|parterre)' THEN 0
             WHEN lower(p_label) ~ '([0-9]+)\s*\.?\s*(og|obergeschoss|stock|etage|geschoss)' THEN (regexp_match(lower(p_label), '([0-9]+)\s*\.?\s*(og|obergeschoss|stock|etage|geschoss)'))[1]::integer
             WHEN lower(p_label) ~ '(^|[^a-zäöü])(dg|dachgeschoss|dach)' THEN 90
             ELSE NULL END)
$$;

-- Lage in der Etage für die Reihenfolge von links nach rechts: gepflegte Lage, sonst aus Name oder Etagenbezeichnung
CREATE OR REPLACE FUNCTION immo_p9g_position_no(p_position text, p_name text, p_floor text) RETURNS integer LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN t ~ 'links|west|nord' THEN 1 WHEN t ~ 'mitte' THEN 2 WHEN t ~ 'rechts|ost|süd|sued' THEN 3 ELSE 2 END
      FROM (SELECT lower(COALESCE(NULLIF(btrim(p_position), ''), '') || ' ' || CASE WHEN COALESCE(btrim(p_position), '') = '' THEN COALESCE(p_name, '') || ' ' || COALESCE(p_floor, '') ELSE '' END) AS t) x
$$;

-- ───────── Sprechende Kurznamen: Ort-Straße-Etage-Lage (z. B. "Garzin-Dorfstr.34A-EG-links") ─────────

-- Ort eines Hauses für die Anzeige: gepflegter Ortsteil, sonst der Ortsteil hinter "OT", sonst der Ort ohne Klammerzusatz
CREATE OR REPLACE FUNCTION immo_place_name(p_city text, p_locality text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT NULLIF(btrim(regexp_replace(COALESCE(NULLIF(btrim(p_locality), ''), (regexp_match(COALESCE(p_city, ''), '\mOT\s+(.+)$'))[1], p_city, ''), '\s*\([^)]*\)', '', 'g')), '')
$$;

-- Straße und Hausnummer kurz und ohne Leerzeichen: "Dorfstraße 34 A" wird "Dorfstr.34A"
CREATE OR REPLACE FUNCTION immo_short_street(p_street text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT NULLIF(regexp_replace(regexp_replace(regexp_replace(btrim(COALESCE(p_street, '')), 'Stra(ß|ss)e', 'Str.', 'g'), 'stra(ß|ss)e', 'str.', 'g'), '\s+', '', 'g'), '')
$$;

-- Kurzname eines Hauses: Ort-Straße ("Garzin-Dorfstr.34A"); ohne Anschrift der Name
CREATE OR REPLACE FUNCTION immo_short_building(p_id integer) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT COALESCE(NULLIF(concat_ws('-', regexp_replace(immo_place_name(b.city, b.locality), '\s+', '', 'g'), immo_short_street(b.street)), ''), NULLIF(b.name, ''), b.code, '#' || b.id)
      FROM buildings_immo b WHERE b.id = p_id
$$;

-- Namensteil je Einheit eines Hauses: Wohnungen nach Etage und Lage ("EG-links", "1.OG-rechts", "DG"), alles andere nach dem
-- ersten Wort der Bezeichnung ("Gaststätte", "Schuppenbereich", "Haus2"); gleiche Teile im selben Haus werden durchgezählt ("-2")
CREATE OR REPLACE FUNCTION immo_short_unit_parts(p_building_id integer) RETURNS TABLE (unit_id integer, part text) LANGUAGE sql STABLE AS $$
    SELECT x.id, x.part || CASE WHEN x.n > 1 THEN '-' || x.n ELSE '' END
      FROM (SELECT r.id, r.part, row_number() OVER (PARTITION BY r.part ORDER BY r.sort NULLS LAST, r.id) AS n
              FROM (SELECT u.id, u.sort,
                           CASE WHEN u.unit_type_code IN ('apartment', 'guest_room') AND fl.no IS NOT NULL AND position('+' IN COALESCE(u.floor_label, '')) = 0
                                THEN concat_ws('-', CASE fl.no WHEN -1 THEN 'KG' WHEN 0 THEN 'EG' WHEN 90 THEN 'DG' ELSE fl.no || '.OG' END, pos.p)
                                ELSE COALESCE(regexp_replace(nm.w, '\s+', '', 'g'), split_part(ut.name, ' ', 1), 'Einheit') END AS part
                      FROM units_immo u
                      LEFT JOIN unit_types_immo ut ON ut.code = u.unit_type_code,
                           LATERAL (SELECT immo_p9g_floor_no(COALESCE(NULLIF(btrim(u.floor_label), ''), u.name), u.floor_number) AS no) fl,
                           LATERAL (SELECT lower((regexp_match(concat_ws(' ', u.position_label, u.name, u.floor_label), '(?i)\m(links|rechts|mitte|nord|süd|ost|west|vorn|vorne|hinten)\M'))[1]) AS p) pos,
                           LATERAL (SELECT NULLIF((regexp_match(btrim(regexp_replace(u.name, '\s*\([^)]*\)', '', 'g')), '^(\S+(\s+\d+)?)'))[1], '') AS w) nm
                     WHERE u.building_id = p_building_id) r) x
$$;

-- Kurzname einer Einheit: Haus-Teil ("Garzin-Dorfstr.34A-EG-links"). Das Durchzählen gleicher Teile braucht alle Einheiten des Hauses;
-- bei Anlagen mit mehr als 300 Einheiten (kommt bei Wohnhäusern nicht vor) steht deshalb die Bezeichnung der Einheit ohne Leerzeichen
CREATE OR REPLACE FUNCTION immo_short_unit(p_id integer) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT COALESCE(NULLIF(concat_ws('-', immo_short_building(u.building_id),
                                     CASE WHEN (SELECT count(*) FROM (SELECT 1 FROM units_immo s WHERE s.building_id = u.building_id LIMIT 301) x) <= 300
                                          THEN (SELECT sp.part FROM immo_short_unit_parts(u.building_id) sp WHERE sp.unit_id = u.id)
                                          ELSE NULLIF(regexp_replace(u.name, '\s+', '', 'g'), '') END), ''), NULLIF(u.name, ''), '#' || u.id)
      FROM units_immo u WHERE u.id = p_id
$$;

-- Kurznamen der Wohnungen eines Vertrags ("Garzin-Dorfstr.34A-EG-links"), mehrere mit Komma
CREATE OR REPLACE FUNCTION immo_short_contract(p_id integer) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT string_agg(immo_short_unit(co.unit_id), ', ' ORDER BY co.id) FROM contract_objects_immo co WHERE co.contract_id = p_id AND co.unit_id IS NOT NULL
$$;

-- Kurzname einer beliebigen Sache für Listen: Wohnung und Haus mit Kurznamen, Vertrag als "Wohnung · Mieter", sonst die übliche Bezeichnung
CREATE OR REPLACE FUNCTION immo_short_entity(p_entity_type text, p_entity_id bigint) RETURNS text LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF p_entity_type IS NULL OR p_entity_id IS NULL THEN RETURN NULL; END IF;
    IF p_entity_type = 'unit' THEN RETURN immo_short_unit(p_entity_id::integer); END IF;
    IF p_entity_type = 'building' THEN RETURN immo_short_building(p_entity_id::integer); END IF;
    IF p_entity_type = 'contract' THEN
        RETURN (SELECT NULLIF(concat_ws(' · ', immo_short_contract(c.id), immo_p3_contract_label(c.id, LEAST(CURRENT_DATE, COALESCE(c.valid_to, CURRENT_DATE)))), '')
                  FROM contracts_immo c WHERE c.id = p_entity_id::integer);
    END IF;
    RETURN immo_label_entity(p_entity_type, p_entity_id);
EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END
$$;
COMMENT ON FUNCTION immo_short_contract(integer) IS 'Immo Kurznamen: Wohnungen eines Vertrags als Kurznamen, mehrere mit Komma';
COMMENT ON FUNCTION immo_short_entity(text, bigint) IS 'Immo Kurznamen: Sache für Listen (Wohnung, Haus, Vertrag als Wohnung · Mieter, sonst die übliche Bezeichnung)';

-- ---------------------------------------------------------------------------------------------------------------------
-- „Heute“: was als Nächstes zu tun ist. Die Reihenfolge legt die Datenbank fest (level 3 = überfällig, 2 = steht an, 1 = bei Gelegenheit).
-- Jede Quelle ist für sich abgesichert: fehlt das Recht oder eine Fachfunktion, fällt nur ihre Zeile weg.
-- ---------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_p9g_next_item(p_key text, p_n integer, p_level integer, p_sort integer, p_detail text DEFAULT NULL, p_sum numeric DEFAULT NULL, p_extra jsonb DEFAULT NULL) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
    SELECT jsonb_strip_nulls(jsonb_build_object('key', p_key, 'n', p_n, 'level', p_level, 'sort', p_sort, 'detail', NULLIF(btrim(p_detail), ''), 'sum', p_sum)) || COALESCE(p_extra, '{}'::jsonb)
$$;

-- Erinnerung als eine Zeile: Titel ohne Vertragsnummer in Klammern, bei Verträgen und Wohnungen mit Kurznamen, dazu das Datum
CREATE OR REPLACE FUNCTION immo_p9g_reminder_text(r jsonb) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT concat_ws(' · ',
        CASE WHEN r ->> 'entity_type' IN ('contract', 'unit') THEN regexp_replace(r ->> 'title', '\s*\([^)]*\)\s*$', '') ELSE r ->> 'title' END,
        CASE WHEN r ->> 'entity_type' IN ('contract', 'unit') THEN immo_short_entity(r ->> 'entity_type', (r ->> 'entity_id')::bigint) END,
        NULLIF(r ->> 'due_text', ''))
$$;

CREATE OR REPLACE FUNCTION immo_api_visual_next(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_items jsonb := '[]'::jsonb;
    v       jsonb;
    x       jsonb;
    v_n     integer;
    v_m     integer;
    v_sum   numeric;
    v_own   text[] := ARRAY['clarifications_open', 'recommendations_open', 'charges_overdue'];   -- stehen in eigenen Zeilen
BEGIN
    PERFORM immo_api_check('masterdata.read', p);
    -- Fristen und Erinnerungen (ohne Ablesungen, die eine eigene Zeile haben)
    BEGIN
        v := immo_api_immo_reminders_list('{}'::jsonb) -> 'reminders';
        SELECT count(*) INTO v_n FROM jsonb_array_elements(v) r WHERE r ->> 'state' = 'overdue' AND r ->> 'source' <> ALL (v_own) AND r ->> 'source' !~* 'reading|ablesung';
        IF v_n > 0 THEN
            SELECT r INTO x FROM jsonb_array_elements(v) r WHERE r ->> 'state' = 'overdue' AND r ->> 'source' <> ALL (v_own) AND r ->> 'source' !~* 'reading|ablesung' ORDER BY r ->> 'due_on' NULLS LAST LIMIT 1;
            v_items := v_items || immo_p9g_next_item('overdue_deadlines', v_n, 3, 10, immo_p9g_reminder_text(x));
        END IF;
        SELECT count(*) INTO v_n FROM jsonb_array_elements(v) r WHERE r ->> 'state' = 'due' AND r ->> 'source' <> ALL (v_own) AND r ->> 'source' !~* 'reading|ablesung';
        IF v_n > 0 THEN
            SELECT r INTO x FROM jsonb_array_elements(v) r WHERE r ->> 'state' = 'due' AND r ->> 'source' <> ALL (v_own) AND r ->> 'source' !~* 'reading|ablesung' ORDER BY r ->> 'due_on' NULLS LAST LIMIT 1;
            v_items := v_items || immo_p9g_next_item('due_deadlines', v_n, 2, 60, immo_p9g_reminder_text(x));
        END IF;
        SELECT count(*) INTO v_n FROM jsonb_array_elements(v) r WHERE r ->> 'state' IN ('due', 'overdue') AND r ->> 'source' ~* 'reading|ablesung';
        IF v_n > 0 THEN
            SELECT r INTO x FROM jsonb_array_elements(v) r WHERE r ->> 'state' IN ('due', 'overdue') AND r ->> 'source' ~* 'reading|ablesung' ORDER BY r ->> 'due_on' NULLS LAST LIMIT 1;
            v_items := v_items || immo_p9g_next_item('readings', v_n, 2, 80, immo_p9g_reminder_text(x));
        END IF;
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
    -- Vorgangsschritte
    BEGIN
        v := immo_process_today('{}'::jsonb) -> 'items';
        SELECT count(*) FILTER (WHERE COALESCE((i ->> 'overdue_days')::integer, 0) > 0), count(*) FILTER (WHERE COALESCE((i ->> 'overdue_days')::integer, 0) <= 0) INTO v_n, v_m FROM jsonb_array_elements(v) i;
        IF v_n > 0 THEN
            SELECT i INTO x FROM jsonb_array_elements(v) i WHERE COALESCE((i ->> 'overdue_days')::integer, 0) > 0 ORDER BY (i ->> 'overdue_days')::integer DESC LIMIT 1;
            v_items := v_items || immo_p9g_next_item('overdue_steps', v_n, 3, 20, concat_ws(' · ', x ->> 'step_name', x ->> 'process_name'), NULL, jsonb_build_object('process_id', x -> 'process_id'));
        END IF;
        IF v_m > 0 THEN
            SELECT i INTO x FROM jsonb_array_elements(v) i WHERE COALESCE((i ->> 'overdue_days')::integer, 0) <= 0 ORDER BY i ->> 'due_on' NULLS LAST LIMIT 1;
            v_items := v_items || immo_p9g_next_item('steps', v_m, 2, 50, concat_ws(' · ', x ->> 'step_name', x ->> 'process_name'), NULL, jsonb_build_object('process_id', x -> 'process_id'));
        END IF;
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
    -- Mahnvorschläge, die nicht gesperrt sind
    BEGIN
        v := immo_api_dunning_proposals('{}'::jsonb) -> 'items';
        SELECT count(*), COALESCE(sum(COALESCE((d ->> 'total')::numeric, (d ->> 'open')::numeric, 0)), 0) INTO v_n, v_sum FROM jsonb_array_elements(v) d WHERE jsonb_array_length(COALESCE(d -> 'blocked', '[]'::jsonb)) = 0;
        IF v_n > 0 THEN
            SELECT d INTO x FROM jsonb_array_elements(v) d WHERE jsonb_array_length(COALESCE(d -> 'blocked', '[]'::jsonb)) = 0 ORDER BY COALESCE((d ->> 'total')::numeric, (d ->> 'open')::numeric, 0) DESC LIMIT 1;
            v_items := v_items || immo_p9g_next_item('dunning', v_n, 3, 30, COALESCE(immo_short_entity('contract', (x ->> 'contract_id')::bigint), x ->> 'party'), v_sum);
        END IF;
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
    -- Bank-Eingang: Zahlungseingänge, die noch keiner Miete zugewiesen sind (Ausgänge zählen nicht mit); safe = davon mit sicherem Vorschlag
    BEGIN
        PERFORM immo_p3_check('payment.read', '{}'::jsonb);
        SELECT count(*), count(*) FILTER (WHERE EXISTS (SELECT 1 FROM payment_suggestions_immo s WHERE s.bank_transaction_id = o.id AND s.status_code = 'open' AND COALESCE((s.score_details ->> 'safe')::boolean, false)))
          INTO v_n, v_m FROM immo_p3_open_transactions(NULL, NULL, NULL, NULL, 1000000) o JOIN bank_transactions b ON b.id = o.id WHERE b.amount > 0;
        IF v_n > 0 THEN v_items := v_items || immo_p9g_next_item('bank', v_n, 2, 40, NULL, NULL, jsonb_build_object('safe', v_m)); END IF;
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
    -- Belege, die die KI gelesen hat und die auf Bestätigung warten
    BEGIN
        IF immo_user_can(immo_current_employee(), 'document.read') THEN
            SELECT count(*) INTO v_n FROM ai_extractions_immo e WHERE e.status_code IN ('proposed', 'in_review');
            IF v_n > 0 THEN
                v_items := v_items || immo_p9g_next_item('extractions', v_n, 2, 70,
                    (SELECT COALESCE(NULLIF(d.title, ''), d.original_name) FROM ai_extractions_immo e JOIN documents_immo d ON d.id = e.document_id WHERE e.status_code IN ('proposed', 'in_review') ORDER BY e.id LIMIT 1));
            END IF;
        END IF;
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
    -- Offene Fragen; halten sie eine Abrechnung auf, stehen sie weiter oben
    BEGIN
        v := immo_api_immo_clarifications_list('{}'::jsonb);
        v_n := COALESCE((v ->> 'total')::integer, jsonb_array_length(v -> 'clarifications'));
        v_m := COALESCE((v ->> 'blocking')::integer, 0);
        IF v_n > 0 THEN
            SELECT c INTO x FROM jsonb_array_elements(v -> 'clarifications') c ORDER BY COALESCE((c ->> 'blocks_finalize')::boolean, false) DESC LIMIT 1;
            v_items := v_items || immo_p9g_next_item(CASE WHEN v_m > 0 THEN 'clarifications_blocking' ELSE 'clarifications' END, CASE WHEN v_m > 0 THEN v_m ELSE v_n END, CASE WHEN v_m > 0 THEN 2 ELSE 1 END,
                                                     CASE WHEN v_m > 0 THEN 45 ELSE 90 END, x ->> 'question');
        END IF;
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
    RETURN immo_ok(jsonb_build_object('items', COALESCE((SELECT jsonb_agg(i - 'sort' ORDER BY (i ->> 'level')::integer DESC, (i ->> 'sort')::integer) FROM jsonb_array_elements(v_items) i), '[]'::jsonb)));
END
$$;
COMMENT ON FUNCTION immo_p9g_next_item(text, integer, integer, integer, text, numeric, jsonb) IS 'Heute: eine Zeile der Aufgabenliste (Schlüssel, Anzahl, Dringlichkeit, Reihenfolge, Beispiel, Summe)';
COMMENT ON FUNCTION immo_p9g_reminder_text(jsonb) IS 'Heute: Erinnerung als eine Zeile mit Kurznamen der Wohnung statt Vertragsnummer';
COMMENT ON FUNCTION immo_api_visual_next(jsonb) IS 'Immo-API (getImmoVisualNext): was als Nächstes zu tun ist, nach Dringlichkeit geordnet; die erste Zeile ist der nächste Schritt {}';

-- Die Firma als einziger Vermieter: der eine Eigentümer-Datensatz, an dem intern alle Geldflüsse hängen (die Oberfläche fragt nie danach)
CREATE OR REPLACE FUNCTION immo_company_owner_id() RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT o.id FROM owners_immo o WHERE o.valid_from <= CURRENT_DATE AND (o.valid_to IS NULL OR o.valid_to >= CURRENT_DATE)
     ORDER BY (o.management_type_code = 'own') DESC, o.id LIMIT 1
$$;

-- Voller Name aus Vor- und Nachname (wird nie von Hand eingegeben)
CREATE OR REPLACE FUNCTION immo_p9g_full_name(p_first text, p_last text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT NULLIF(btrim(COALESCE(btrim(p_first), '') || ' ' || COALESCE(btrim(p_last), '')), '')
$$;

-- Steckt in einem Namen mehr als eine Person ("Anna Beispiel / Bernd Muster", "Anna und Bernd Muster")? Dann der Vorschlag zum Aufteilen, sonst NULL
CREATE OR REPLACE FUNCTION immo_p9g_guess_persons(p_name text) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_parts text[] := regexp_split_to_array(btrim(COALESCE(p_name, '')), '\s*/\s*|\s*&\s*|\s+und\s+|\s+u\.\s+');
    v_tok   text[];
    v_last  text[];
    v_multi boolean;
    v_res   jsonb := '[]'::jsonb;
    v_p     text;
BEGIN
    v_parts := ARRAY(SELECT btrim(x) FROM unnest(v_parts) x WHERE btrim(x) <> '');
    IF COALESCE(cardinality(v_parts), 0) < 2 THEN RETURN NULL; END IF;
    v_last := regexp_split_to_array(v_parts[cardinality(v_parts)], '\s+');
    v_multi := cardinality(v_last) > 1;
    FOREACH v_p IN ARRAY v_parts LOOP
        v_tok := regexp_split_to_array(v_p, '\s+');
        IF cardinality(v_tok) = 1 AND v_multi THEN
            v_res := v_res || jsonb_build_object('first_name', v_tok[1], 'last_name', v_last[cardinality(v_last)]);
        ELSIF cardinality(v_tok) = 1 THEN
            v_res := v_res || jsonb_build_object('first_name', NULL, 'last_name', v_tok[1]);
        ELSE
            v_res := v_res || jsonb_build_object('first_name', array_to_string(v_tok[1:cardinality(v_tok) - 1], ' '), 'last_name', v_tok[cardinality(v_tok)]);
        END IF;
    END LOOP;
    RETURN v_res;
END
$$;

-- Telefon oder E-Mail einer Person setzen: leer lässt alles, wie es ist; sonst den vorhandenen Eintrag der Art ändern oder einen anlegen
CREATE OR REPLACE FUNCTION immo_p9g_contact_set(p_party_id integer, p_type text, p_value text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_val text := NULLIF(btrim(COALESCE(p_value, '')), '');
    v_id  integer;
BEGIN
    IF v_val IS NULL THEN RETURN; END IF;
    SELECT pc.id INTO v_id FROM party_contacts_immo pc
     WHERE pc.party_id = p_party_id AND pc.anonymized_on IS NULL AND (pc.valid_to IS NULL OR pc.valid_to >= CURRENT_DATE)
       AND (pc.contact_type_code = p_type OR (p_type = 'phone' AND pc.contact_type_code = 'mobile'))
     ORDER BY COALESCE(pc.is_preferred, false) DESC, pc.id LIMIT 1;
    IF v_id IS NULL THEN
        INSERT INTO party_contacts_immo (party_id, contact_type_code, value, valid_from) VALUES (p_party_id, p_type, v_val, CURRENT_DATE);
    ELSE
        UPDATE party_contacts_immo SET value = v_val WHERE id = v_id AND value IS DISTINCT FROM v_val;
    END IF;
END
$$;

-- Neue natürliche Person mit Vor- und Nachname anlegen
CREATE OR REPLACE FUNCTION immo_p9g_person_create(p_first text, p_last text, p_from date) RETURNS integer LANGUAGE plpgsql AS $$
DECLARE
    v_id integer;
    v_name text := immo_p9g_full_name(p_first, p_last);
BEGIN
    IF NULLIF(btrim(COALESCE(p_last, '')), '') IS NULL THEN PERFORM immo_raise('param', 'Nachname fehlt', jsonb_build_object('field', 'last_name')); END IF;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_id;
    INSERT INTO party_names_immo (party_id, name, last_name, first_name, valid_from)
    VALUES (v_id, v_name, btrim(p_last), NULLIF(btrim(COALESCE(p_first, '')), ''), COALESCE(p_from, CURRENT_DATE));
    RETURN v_id;
END
$$;

-- Bewohner eines Vertrags am Stichtag, einzeln, mit Einzug und Vorschlag zum Aufteilen eines Doppelnamens
CREATE OR REPLACE FUNCTION immo_p9g_residents(p_contract_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'party_id', cp.party_id, 'name', immo_party_name(cp.party_id, p_on), 'since', cp.valid_from, 'since_unsure', COALESCE(cp.valid_from_unsure, false),
               'is_primary', COALESCE(cp.is_primary, false), 'role', cp.role_type_code, 'until', cp.valid_to,
               'split', CASE WHEN pt.party_type_code IN ('natural_person', 'person_group') THEN immo_p9g_guess_persons(immo_party_name(cp.party_id, p_on)) END)
               ORDER BY COALESCE(cp.is_primary, false) DESC, cp.valid_from, cp.id), '[]'::jsonb)
      FROM contract_parties_immo cp JOIN contracts_immo c ON c.id = cp.contract_id JOIN parties_immo pt ON pt.id = cp.party_id
      LEFT JOIN owners_immo ow ON ow.id = c.owner_id
     WHERE cp.contract_id = p_contract_id AND cp.role_type_code NOT IN ('landlord', 'lessor') AND cp.party_id IS DISTINCT FROM ow.party_id
       AND cp.valid_from <= p_on AND (cp.valid_to IS NULL OR cp.valid_to >= p_on)
$$;

-- Mülltonnen eines Hauses (Gemeinschaft, p_unit_id leer) oder einer Einheit
CREATE OR REPLACE FUNCTION immo_p9g_bins(p_building_id integer, p_unit_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', a.id, 'asset_type_code', a.asset_type_code, 'type_name', t.name, 'name', a.name, 'litres', a.capacity_value, 'number', a.serial_no,
                                                 'location', a.location_text, 'note', a.note) ORDER BY t.sort, a.id), '[]'::jsonb)
      FROM assets_immo a JOIN asset_types_immo t ON t.code = a.asset_type_code AND t.group_code = 'waste'
     WHERE a.valid_from <= p_on AND (a.valid_to IS NULL OR a.valid_to >= p_on)
       AND EXISTS (SELECT 1 FROM asset_units_immo au WHERE au.asset_id = a.id AND au.valid_from <= p_on AND (au.valid_to IS NULL OR au.valid_to >= p_on)
                      AND ((p_unit_id IS NOT NULL AND au.unit_id = p_unit_id) OR (p_unit_id IS NULL AND au.building_id = p_building_id)))
$$;

-- Jüngstes Foto eines Hauses (Dokumentart Foto, Bilddatei, am Haus abgelegt)
CREATE OR REPLACE FUNCTION immo_p9g_photo(p_building_id integer) RETURNS bigint LANGUAGE sql STABLE AS $$
    SELECT d.id FROM documents_immo d
     WHERE d.deleted_at IS NULL AND d.document_type_code = 'photo' AND d.mime_type LIKE 'image/%'
       AND ((d.main_entity_type = 'building' AND d.main_entity_id = p_building_id)
            OR EXISTS (SELECT 1 FROM document_links_immo l WHERE l.document_id = d.id AND l.entity_type = 'building' AND l.entity_id = p_building_id))
     ORDER BY d.created_at DESC, d.id DESC LIMIT 1
$$;

-- Zähler eines Hauses (ohne Einheit = Gemeinschaftszähler) oder einer Einheit mit Gerätenummer und letztem Stand
CREATE OR REPLACE FUNCTION immo_p9g_meters(p_building_id integer, p_unit_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', mp.id, 'name', mp.name, 'medium_code', mp.medium_code, 'medium_name', md.name, 'point_kind_code', mp.point_kind_code, 'location', mp.location_text,
               'serial_no', dv.serial_no, 'calibration_valid_until', dv.calibration_valid_until,
               'last_value', lr.value, 'last_date', lr.reading_date, 'unit_code', COALESCE(lr.unit_code, mp.unit_code), 'is_estimated', lr.is_estimated,
               'unit_symbol', (SELECT mu.symbol FROM measure_units_immo mu WHERE mu.code = COALESCE(lr.unit_code, mp.unit_code)),
               'has_tariff', EXISTS (SELECT 1 FROM supply_contract_points_immo sl WHERE sl.meter_point_id = mp.id AND (sl.valid_to IS NULL OR sl.valid_to >= p_on))
           ) ORDER BY md.sort NULLS LAST, mp.sort NULLS LAST, mp.id), '[]'::jsonb)
      FROM meter_points_immo mp
      LEFT JOIN media_immo md ON md.code = mp.medium_code
      LEFT JOIN LATERAL (SELECT d.serial_no, d.calibration_valid_until FROM meter_devices_immo d WHERE d.meter_point_id = mp.id AND (d.valid_to IS NULL OR d.valid_to >= p_on) ORDER BY d.valid_from DESC LIMIT 1) dv ON true
      LEFT JOIN LATERAL (SELECT r.value, r.reading_date, r.unit_code, r.is_estimated FROM meter_readings_immo r WHERE r.meter_point_id = mp.id ORDER BY r.reading_date DESC, r.id DESC LIMIT 1) lr ON true
     WHERE (mp.valid_to IS NULL OR mp.valid_to >= p_on)
       AND ((p_unit_id IS NOT NULL AND mp.unit_id = p_unit_id) OR (p_unit_id IS NULL AND mp.building_id = p_building_id AND mp.unit_id IS NULL))
$$;

-- Einheiten eines Hauses mit Belegung am Stichtag, Mietern, Fläche, laufender Miete und Zählern (als JSON-Liste)
CREATE OR REPLACE FUNCTION immo_p9g_units(p_building_id integer, p_on date DEFAULT CURRENT_DATE, p_with_meters boolean DEFAULT true) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', u.id, 'unit_no', u.unit_no, 'name', u.name, 'part', sp.part, 'short', concat_ws('-', immo_short_building(u.building_id), sp.part),
               'open_due', (SELECT COALESCE(sum(ch.gross_amount - COALESCE(ch.allocated_amount, 0)), 0) FROM charges_immo ch
                             WHERE ch.contract_id = oc.contract_id AND ch.direction_code = 'income' AND ch.cancelled_at IS NULL AND ch.status_code = 'open' AND ch.due_date <= p_on),
               'bin_count', (SELECT count(*) FROM asset_units_immo au JOIN assets_immo a ON a.id = au.asset_id JOIN asset_types_immo t ON t.code = a.asset_type_code AND t.group_code = 'waste'
                              WHERE au.unit_id = u.id AND (a.valid_to IS NULL OR a.valid_to >= p_on) AND (au.valid_to IS NULL OR au.valid_to >= p_on)), 'unit_type_code', u.unit_type_code, 'unit_type_name', ut.name,
               'is_ancillary', COALESCE(ut.is_ancillary, false), 'is_rentable', COALESCE(ut.is_rentable, true),
               'floor', immo_p9g_floor_no(u.floor_label, u.floor_number), 'floor_label', u.floor_label, 'floor_number', u.floor_number,
               'position_label', u.position_label, 'position', immo_p9g_position_no(u.position_label, u.name, u.floor_label),
               'area', (SELECT m.value FROM unit_metrics_current_immo m WHERE m.unit_id = u.id AND m.metric_type_code = 'living_area' ORDER BY m.valid_from DESC LIMIT 1),
               'persons', (SELECT m.value FROM unit_metrics_current_immo m WHERE m.unit_id = u.id AND m.metric_type_code = 'persons' ORDER BY m.valid_from DESC LIMIT 1),
               'status', COALESCE(oc.occupancy_status_code, 'vacant'), 'vacant_since', CASE WHEN oc.id IS NULL THEN lo.valid_to + 1 END,
               'contract_id', oc.contract_id, 'contract_no', c.contract_no, 'since', COALESCE(c.valid_from, oc.valid_from), 'until', COALESCE(c.valid_to, oc.valid_to),
               'tenants', immo_p9g_residents(oc.contract_id, p_on),
               'rent_total', (SELECT sum(round(it.amount * (1 + COALESCE(it.tax_rate, 0) / 100), 2)) FROM contract_items_immo it
                               WHERE it.contract_id = oc.contract_id AND it.valid_from <= p_on AND (it.valid_to IS NULL OR it.valid_to >= p_on) AND COALESCE(it.interval_code, 'monthly') = 'monthly'),
               'meter_count', (SELECT count(*) FROM meter_points_immo mp WHERE mp.unit_id = u.id AND (mp.valid_to IS NULL OR mp.valid_to >= p_on)),
               'meters', CASE WHEN p_with_meters THEN immo_p9g_meters(NULL, u.id, p_on) END
           ) ORDER BY immo_p9g_floor_no(u.floor_label, u.floor_number) NULLS LAST, immo_p9g_position_no(u.position_label, u.name, u.floor_label), u.sort NULLS LAST, u.id), '[]'::jsonb)
      FROM units_immo u
      LEFT JOIN unit_types_immo ut ON ut.code = u.unit_type_code
      LEFT JOIN immo_short_unit_parts(p_building_id) sp ON sp.unit_id = u.id
      LEFT JOIN LATERAL (SELECT o.* FROM occupancies_immo o WHERE o.unit_id = u.id AND o.valid_from <= p_on AND (o.valid_to IS NULL OR o.valid_to >= p_on)
                          ORDER BY (o.occupancy_status_code = 'let') DESC, o.valid_from DESC LIMIT 1) oc ON true
      LEFT JOIN LATERAL (SELECT o.valid_to FROM occupancies_immo o WHERE o.unit_id = u.id AND o.valid_to < p_on ORDER BY o.valid_to DESC LIMIT 1) lo ON true
      LEFT JOIN contracts_immo c ON c.id = oc.contract_id
     WHERE u.building_id = p_building_id AND u.valid_from <= p_on AND (u.valid_to IS NULL OR u.valid_to >= p_on)
$$;

-- Prüfliste des Haus-Assistenten: was ist erfasst, was fehlt (jede Zeile mit Schritt, Zustand und Zählern)
CREATE OR REPLACE FUNCTION immo_p9g_checks(p_building_id integer, p_on date DEFAULT CURRENT_DATE) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    b buildings_immo%ROWTYPE;
    v_units jsonb := immo_p9g_units(p_building_id, p_on, false);
    v_main integer; v_n integer;
    v jsonb := '[]'::jsonb;
BEGIN
    SELECT * INTO b FROM buildings_immo WHERE id = p_building_id;
    SELECT count(*) INTO v_main FROM jsonb_array_elements(v_units) u WHERE NOT (u ->> 'is_ancillary')::boolean;
    v := v || jsonb_build_object('step', 'house', 'code', 'address', 'ok', b.street IS NOT NULL AND b.city IS NOT NULL);
    v := v || jsonb_build_object('step', 'house', 'code', 'year_built', 'ok', b.year_built IS NOT NULL);
    v := v || jsonb_build_object('step', 'house', 'code', 'storeys', 'ok', b.storeys IS NOT NULL);
    v := v || jsonb_build_object('step', 'house', 'code', 'photo', 'ok', immo_p9g_photo(p_building_id) IS NOT NULL, 'optional', true);
    v := v || jsonb_build_object('step', 'units', 'code', 'units_exist', 'ok', v_main > 0, 'total', v_main);
    SELECT count(*) INTO v_n FROM jsonb_array_elements(v_units) u WHERE NOT (u ->> 'is_ancillary')::boolean AND u ->> 'floor_number' IS NULL;
    v := v || jsonb_build_object('step', 'units', 'code', 'floors', 'ok', v_n = 0, 'missing', v_n, 'total', v_main);
    SELECT count(*) INTO v_n FROM jsonb_array_elements(v_units) u WHERE NOT (u ->> 'is_ancillary')::boolean AND u ->> 'area' IS NULL;
    v := v || jsonb_build_object('step', 'units', 'code', 'areas', 'ok', v_n = 0, 'missing', v_n, 'total', v_main);
    SELECT count(*) INTO v_n FROM jsonb_array_elements(v_units) u WHERE (u ->> 'unit_type_code') = 'apartment' AND u ->> 'persons' IS NULL;
    v := v || jsonb_build_object('step', 'units', 'code', 'persons', 'ok', v_n = 0, 'missing', v_n);
    SELECT count(*) INTO v_n FROM jsonb_array_elements(v_units) u WHERE NOT (u ->> 'is_ancillary')::boolean AND (u ->> 'status') = 'let' AND u ->> 'rent_total' IS NULL;
    v := v || jsonb_build_object('step', 'tenants', 'code', 'rent', 'ok', v_n = 0, 'missing', v_n);
    SELECT count(*) INTO v_n FROM jsonb_array_elements(v_units) u WHERE NOT (u ->> 'is_ancillary')::boolean AND (u ->> 'status') = 'vacant';
    v := v || jsonb_build_object('step', 'tenants', 'code', 'vacant', 'ok', v_n = 0, 'missing', v_n, 'optional', true);
    SELECT count(*) INTO v_n FROM meter_points_immo mp WHERE mp.building_id = p_building_id AND mp.unit_id IS NULL AND (mp.valid_to IS NULL OR mp.valid_to >= p_on);
    v := v || jsonb_build_object('step', 'meters', 'code', 'common_meters', 'ok', v_n > 0, 'total', v_n);
    SELECT count(*) INTO v_n FROM jsonb_array_elements(v_units) u WHERE NOT (u ->> 'is_ancillary')::boolean AND (u ->> 'meter_count')::integer = 0;
    v := v || jsonb_build_object('step', 'meters', 'code', 'unit_meters', 'ok', v_n = 0, 'missing', v_n, 'total', v_main);
    SELECT count(*) INTO v_n FROM meter_points_immo mp WHERE (mp.building_id = p_building_id OR mp.unit_id IN (SELECT id FROM units_immo WHERE building_id = p_building_id))
       AND mp.point_kind_code = 'physical' AND (mp.valid_to IS NULL OR mp.valid_to >= p_on)
       AND NOT EXISTS (SELECT 1 FROM meter_readings_immo r WHERE r.meter_point_id = mp.id AND r.reading_date >= p_on - 400);
    v := v || jsonb_build_object('step', 'meters', 'code', 'readings', 'ok', v_n = 0, 'missing', v_n);
    SELECT count(*) INTO v_n FROM cost_items_immo ci WHERE ci.building_id = p_building_id;
    v := v || jsonb_build_object('step', 'costs', 'code', 'costs', 'ok', v_n > 0, 'total', v_n);
    RETURN v;
END
$$;

-- Übersicht: alle Häuser (eines Eigentümers) als Karten mit Belegung in Etagen für die Schemazeichnung
CREATE OR REPLACE FUNCTION immo_api_visual_portfolio(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_owner integer := immo_pj_int(p, 'owner_id');
    v_on date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE);
    v_items jsonb;
BEGIN
    PERFORM immo_api_check('masterdata.read', p);
    SELECT COALESCE(jsonb_agg(x.j ORDER BY x.name), '[]'::jsonb) INTO v_items FROM (
        SELECT immo_short_building(b.id) AS name, jsonb_build_object(
                   'id', b.id, 'code', b.code, 'name', b.name, 'short', immo_short_building(b.id), 'place', COALESCE(immo_place_name(b.city, b.locality), ''),
                   'street', b.street, 'zipcode', b.zipcode, 'city', b.city, 'year_built', b.year_built, 'storeys', b.storeys,
                   'open_due', (SELECT sum((e ->> 'open_due')::numeric) FROM jsonb_array_elements(u.units) e),
                   'photo_document_id', immo_p9g_photo(b.id),
                   'plot_id', (SELECT pb.plot_id FROM plot_buildings_immo pb WHERE pb.building_id = b.id ORDER BY pb.id LIMIT 1),
                   'units', u.units,
                   'unit_count', (SELECT count(*) FROM jsonb_array_elements(u.units) e WHERE NOT (e ->> 'is_ancillary')::boolean),
                   'let_count', (SELECT count(*) FROM jsonb_array_elements(u.units) e WHERE NOT (e ->> 'is_ancillary')::boolean AND e ->> 'status' = 'let'),
                   'vacant_count', (SELECT count(*) FROM jsonb_array_elements(u.units) e WHERE NOT (e ->> 'is_ancillary')::boolean AND e ->> 'status' = 'vacant'),
                   'rent_total', (SELECT sum((e ->> 'rent_total')::numeric) FROM jsonb_array_elements(u.units) e),
                   'meter_count', (SELECT count(*) FROM meter_points_immo mp WHERE (mp.building_id = b.id OR mp.unit_id IN (SELECT id FROM units_immo WHERE building_id = b.id)) AND (mp.valid_to IS NULL OR mp.valid_to >= v_on)),
                   'open_checks', (SELECT count(*) FROM jsonb_array_elements(immo_p9g_checks(b.id, v_on)) c WHERE NOT (c ->> 'ok')::boolean AND NOT COALESCE((c ->> 'optional')::boolean, false))
               ) AS j
          FROM buildings_immo b, LATERAL (SELECT immo_p9g_units(b.id, v_on, false) AS units) u
         WHERE b.valid_from <= v_on AND (b.valid_to IS NULL OR b.valid_to >= v_on)
           AND (v_owner IS NULL
                OR EXISTS (SELECT 1 FROM ownerships_immo o WHERE o.holder_owner_id = v_owner AND (o.building_id = b.id OR o.plot_id IN (SELECT pb.plot_id FROM plot_buildings_immo pb WHERE pb.building_id = b.id)))
                OR EXISTS (SELECT 1 FROM contracts_immo c JOIN contract_objects_immo co ON co.contract_id = c.id LEFT JOIN units_immo cu ON cu.id = co.unit_id
                            WHERE c.owner_id = v_owner AND (co.building_id = b.id OR cu.building_id = b.id)))
    ) x;
    RETURN immo_ok(jsonb_build_object('on', v_on, 'buildings', v_items));
END
$$;

-- Ein Haus im Schnitt: Stammdaten, Foto, Einheiten mit Mietern und Zählern, Gemeinschaftszähler, Prüfliste des Assistenten
CREATE OR REPLACE FUNCTION immo_api_visual_building(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'building_id');
    v_on date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE);
    b buildings_immo%ROWTYPE;
BEGIN
    IF v_id IS NULL AND immo_pj_int(p, 'unit_id') IS NOT NULL THEN SELECT building_id INTO v_id FROM units_immo WHERE id = immo_pj_int(p, 'unit_id'); END IF;
    IF v_id IS NULL AND immo_pj_int(p, 'plot_id') IS NOT NULL THEN SELECT building_id INTO v_id FROM plot_buildings_immo WHERE plot_id = immo_pj_int(p, 'plot_id') ORDER BY id LIMIT 1; END IF;
    IF v_id IS NULL THEN PERFORM immo_raise('param', 'Haus fehlt'); END IF;
    PERFORM immo_api_check('masterdata.read', immo_entity_scope('building', v_id::bigint));
    SELECT * INTO b FROM buildings_immo WHERE id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Haus nicht gefunden', jsonb_build_object('building_id', v_id)); END IF;
    RETURN immo_ok(jsonb_build_object(
        'on', v_on,
        'building', jsonb_build_object('id', b.id, 'code', b.code, 'name', b.name, 'short', immo_short_building(b.id), 'place', COALESCE(immo_place_name(b.city, b.locality), ''), 'building_type_code', b.building_type_code, 'street', b.street, 'zipcode', b.zipcode, 'city', b.city,
                                       'year_built', b.year_built, 'storeys', b.storeys, 'has_basement', b.has_basement, 'photo_document_id', immo_p9g_photo(b.id),
                                       'plot_id', (SELECT pb.plot_id FROM plot_buildings_immo pb WHERE pb.building_id = b.id ORDER BY pb.id LIMIT 1),
                                       'plot_building_count', (SELECT count(*) FROM plot_buildings_immo pb WHERE pb.plot_id IN (SELECT plot_id FROM plot_buildings_immo WHERE building_id = b.id))),
        'units', immo_p9g_units(b.id, v_on, true),
        'common_meters', immo_p9g_meters(b.id, NULL, v_on),
        'common_bins', immo_p9g_bins(b.id, NULL, v_on),
        'checks', immo_p9g_checks(b.id, v_on)));
END
$$;

-- Ein Mietverhältnis auf einen Blick: wer, seit wann, was wird monatlich gezahlt, Kontostand, letzte Zahlungen, letzte Abrechnung
CREATE OR REPLACE FUNCTION immo_api_visual_tenant(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'contract_id');
    v_on date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE);
    c contracts_immo%ROWTYPE;
BEGIN
    IF v_id IS NULL THEN PERFORM immo_raise('param', 'Vertrag fehlt'); END IF;
    PERFORM immo_api_check('contract.read', immo_entity_scope('contract', v_id::bigint));
    SELECT * INTO c FROM contracts_immo WHERE id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vertrag nicht gefunden', jsonb_build_object('contract_id', v_id)); END IF;
    RETURN immo_ok(jsonb_build_object(
        'contract', jsonb_build_object('id', c.id, 'contract_no', c.contract_no, 'contract_type_code', c.contract_type_code,
                                       'contract_type_name', (SELECT name FROM contract_types_immo WHERE code = c.contract_type_code),
                                       'status_code', c.status_code, 'valid_from', c.valid_from, 'valid_to', c.valid_to, 'vat_option', COALESCE(c.vat_option, false)),
        'parties', COALESCE((SELECT jsonb_agg(jsonb_build_object('party_id', cp.party_id, 'name', immo_party_name(cp.party_id, v_on), 'role_type_code', cp.role_type_code) ORDER BY COALESCE(cp.is_primary, false) DESC, cp.id)
                               FROM contract_parties_immo cp LEFT JOIN owners_immo ow ON ow.id = c.owner_id
                              WHERE cp.contract_id = c.id AND cp.role_type_code <> 'landlord' AND cp.party_id IS DISTINCT FROM ow.party_id
                                AND cp.valid_from <= v_on AND (cp.valid_to IS NULL OR cp.valid_to >= v_on)), '[]'::jsonb),
        'units', COALESCE((SELECT jsonb_agg(jsonb_build_object('unit_id', u.id, 'name', u.name, 'short', immo_short_unit(u.id), 'building_id', u.building_id) ORDER BY co.id)
                             FROM contract_objects_immo co JOIN units_immo u ON u.id = co.unit_id WHERE co.contract_id = c.id), '[]'::jsonb),
        'items', COALESCE((SELECT jsonb_agg(jsonb_build_object('item_type_code', it.item_type_code, 'name', COALESCE(it.label, t.name), 'net', it.amount, 'tax_rate', COALESCE(it.tax_rate, 0),
                                                                'gross', round(it.amount * (1 + COALESCE(it.tax_rate, 0) / 100), 2), 'is_prepayment', COALESCE(t.is_prepayment, false),
                                                                'valid_from', it.valid_from, 'source_code', it.source_code, 'note', it.note) ORDER BY it.position_no, it.id)
                             FROM contract_items_immo it JOIN contract_item_types_immo t ON t.code = it.item_type_code
                            WHERE it.contract_id = c.id AND it.valid_from <= v_on AND (it.valid_to IS NULL OR it.valid_to >= v_on)), '[]'::jsonb),
        'monthly_total', (SELECT sum(round(it.amount * (1 + COALESCE(it.tax_rate, 0) / 100), 2)) FROM contract_items_immo it
                           WHERE it.contract_id = c.id AND it.valid_from <= v_on AND (it.valid_to IS NULL OR it.valid_to >= v_on) AND COALESCE(it.interval_code, 'monthly') = 'monthly'),
        'prepayment_total', (SELECT sum(round(it.amount * (1 + COALESCE(it.tax_rate, 0) / 100), 2)) FROM contract_items_immo it JOIN contract_item_types_immo t ON t.code = it.item_type_code
                              WHERE it.contract_id = c.id AND t.is_prepayment AND it.valid_from <= v_on AND (it.valid_to IS NULL OR it.valid_to >= v_on)),
        'open_due', (SELECT COALESCE(sum(ch.gross_amount - COALESCE(ch.allocated_amount, 0)), 0) FROM charges_immo ch
                      WHERE ch.contract_id = c.id AND ch.direction_code = 'income' AND ch.cancelled_at IS NULL AND ch.status_code = 'open' AND ch.due_date <= v_on),
        'open_months', (SELECT count(DISTINCT ch.period_from) FROM charges_immo ch
                         WHERE ch.contract_id = c.id AND ch.direction_code = 'income' AND ch.cancelled_at IS NULL AND ch.status_code = 'open' AND ch.due_date <= v_on
                           AND ch.gross_amount - COALESCE(ch.allocated_amount, 0) > 0.004),
        'booked_payments', (SELECT count(*) FROM payments_immo pm WHERE pm.contract_id = c.id AND pm.status_code <> 'reversed'),
        'payments', COALESCE((SELECT jsonb_agg(q.j) FROM (SELECT jsonb_build_object('payment_id', pm.id, 'transdate', pm.transdate, 'amount', pm.amount) AS j
                                                           FROM payments_immo pm WHERE pm.contract_id = c.id AND pm.status_code <> 'reversed' ORDER BY pm.transdate DESC, pm.id DESC LIMIT 6) q), '[]'::jsonb),
        'settlements', COALESCE((SELECT jsonb_agg(q.j) FROM (SELECT jsonb_build_object('settlement_id', s.id, 'kind_code', s.settlement_kind_code, 'period_from', s.period_from, 'period_to', s.period_to,
                                                                    'status_code', s.status_code, 'status_name', (SELECT name FROM settlement_statuses_immo WHERE code = s.status_code),
                                                                    'total_costs', st.total_costs, 'prepay_used', st.prepay_used, 'balance', st.balance, 'new_prepay_amount', st.new_prepay_amount) AS j
                                                               FROM settlement_tenants_immo st JOIN settlements_immo s ON s.id = st.settlement_id
                                                              WHERE st.contract_id = c.id AND s.status_code NOT IN ('superseded', 'cancelled') ORDER BY s.period_to DESC, s.id DESC LIMIT 3) q), '[]'::jsonb)));
END
$$;

-- Haus-Assistent: Etage und Lage mehrerer Einheiten in einem Schritt speichern {building_id, units:[{id, floor_number, position_label}]}
CREATE OR REPLACE FUNCTION immo_api_visual_units_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'building_id');
    e jsonb; v_n integer := 0;
BEGIN
    IF v_id IS NULL THEN PERFORM immo_raise('param', 'Haus fehlt'); END IF;
    PERFORM immo_api_check('masterdata.write', immo_entity_scope('building', v_id::bigint));
    IF jsonb_typeof(p -> 'units') IS DISTINCT FROM 'array' THEN PERFORM immo_raise('param', 'Einheiten fehlen'); END IF;
    FOR e IN SELECT value FROM jsonb_array_elements(p -> 'units') LOOP
        UPDATE units_immo SET floor_number = immo_pj_int(e, 'floor_number'), position_label = NULLIF(btrim(COALESCE(e ->> 'position_label', '')), '')
         WHERE id = immo_pj_int(e, 'id') AND building_id = v_id
           AND (floor_number IS DISTINCT FROM immo_pj_int(e, 'floor_number') OR position_label IS DISTINCT FROM NULLIF(btrim(COALESCE(e ->> 'position_label', '')), ''));
        IF FOUND THEN v_n := v_n + 1; END IF;
    END LOOP;
    RETURN immo_ok(jsonb_build_object('updated', v_n));
END
$$;

-- Eine Einheit mit allem, was zu ihr gehört: Stammdaten, wer sie bewohnt (mit Erreichbarkeit), Zähler, Mülltonnen, Schlüssel, frühere Bewohner
CREATE OR REPLACE FUNCTION immo_api_visual_unit(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'unit_id');
    v_on date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE);
    u units_immo%ROWTYPE;
    v_unit jsonb;
BEGIN
    IF v_id IS NULL THEN PERFORM immo_raise('param', 'Einheit fehlt'); END IF;
    PERFORM immo_api_check('masterdata.read', immo_entity_scope('unit', v_id::bigint));
    SELECT * INTO u FROM units_immo WHERE id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Einheit nicht gefunden', jsonb_build_object('unit_id', v_id)); END IF;
    SELECT e INTO v_unit FROM jsonb_array_elements(immo_p9g_units(u.building_id, v_on, true)) e WHERE (e ->> 'id')::integer = v_id;
    RETURN immo_ok(jsonb_build_object(
        'on', v_on,
        'unit', COALESCE(v_unit, jsonb_build_object('id', u.id, 'name', u.name, 'short', immo_short_unit(u.id), 'status', 'ended', 'tenants', '[]'::jsonb, 'meters', immo_p9g_meters(NULL, u.id, v_on)))
                || jsonb_build_object('note', u.note, 'valid_to', u.valid_to,
                                      'rooms', (SELECT m.value FROM unit_metrics_current_immo m WHERE m.unit_id = u.id AND m.metric_type_code = 'rooms' ORDER BY m.valid_from DESC LIMIT 1)),
        'building', (SELECT jsonb_build_object('id', b.id, 'short', immo_short_building(b.id), 'name', b.name, 'street', b.street, 'zipcode', b.zipcode, 'city', b.city) FROM buildings_immo b WHERE b.id = u.building_id),
        'contacts', COALESCE((SELECT jsonb_agg(jsonb_build_object('party_id', pc.party_id, 'type', pc.contact_type_code, 'value', pc.value, 'label', pc.label) ORDER BY COALESCE(pc.is_preferred, false) DESC, pc.id)
                                FROM party_contacts_immo pc
                               WHERE pc.anonymized_on IS NULL AND (pc.valid_to IS NULL OR pc.valid_to >= v_on)
                                 AND pc.party_id IN (SELECT (t ->> 'party_id')::integer FROM jsonb_array_elements(COALESCE(v_unit -> 'tenants', '[]'::jsonb)) t)), '[]'::jsonb),
        'bins', immo_p9g_bins(u.building_id, u.id, v_on),
        'keys', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', k.id, 'type_name', kt.name, 'key_no', k.key_no, 'status_name', ks.name, 'status_code', k.status_code) ORDER BY kt.sort, k.id)
                            FROM keys_immo k JOIN key_types_immo kt ON kt.code = k.key_type_code LEFT JOIN key_statuses_immo ks ON ks.code = k.status_code
                           WHERE k.unit_id = u.id AND (k.valid_to IS NULL OR k.valid_to >= v_on)), '[]'::jsonb),
        'former', COALESCE((SELECT jsonb_agg(q.j) FROM (
                      SELECT jsonb_build_object('contract_id', c.id, 'contract_no', c.contract_no, 'from', c.valid_from, 'until', c.valid_to,
                                                'names', (SELECT string_agg(immo_party_name(cp.party_id, c.valid_to), ', ' ORDER BY COALESCE(cp.is_primary, false) DESC, cp.id)
                                                            FROM contract_parties_immo cp LEFT JOIN owners_immo ow ON ow.id = c.owner_id
                                                           WHERE cp.contract_id = c.id AND cp.role_type_code <> 'landlord' AND cp.party_id IS DISTINCT FROM ow.party_id)) AS j
                        FROM contracts_immo c
                       WHERE c.valid_to IS NOT NULL AND c.valid_to < v_on AND c.id IS DISTINCT FROM (v_unit ->> 'contract_id')::integer
                         AND EXISTS (SELECT 1 FROM contract_objects_immo co WHERE co.contract_id = c.id AND co.unit_id = u.id)
                       ORDER BY c.valid_to DESC LIMIT 12) q), '[]'::jsonb)));
END
$$;

-- Mülltonne anlegen oder ändern {unit_id | building_id, asset_type_code, litres?, number?, location?, note?, id?}; an der Einheit oder (ohne Einheit) am Haus für alle
CREATE OR REPLACE FUNCTION immo_api_visual_bin_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'id');
    v_unit integer := immo_pj_int(p, 'unit_id');
    v_building integer := immo_pj_int(p, 'building_id');
    v_type text := immo_pj_text(p, 'asset_type_code');
    v_name text;
BEGIN
    IF v_id IS NOT NULL THEN
        SELECT a.building_id INTO v_building FROM assets_immo a JOIN asset_types_immo t ON t.code = a.asset_type_code AND t.group_code = 'waste' WHERE a.id = v_id;
        IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Mülltonne nicht gefunden', jsonb_build_object('id', v_id)); END IF;
    ELSIF v_unit IS NOT NULL THEN
        SELECT building_id INTO v_building FROM units_immo WHERE id = v_unit;
    END IF;
    IF v_building IS NULL THEN PERFORM immo_raise('param', 'Haus oder Einheit fehlt'); END IF;
    PERFORM immo_api_check('masterdata.write', immo_entity_scope('building', v_building::bigint));
    SELECT t.name INTO v_name FROM asset_types_immo t WHERE t.code = v_type AND t.group_code = 'waste' AND t.active;
    IF v_name IS NULL THEN PERFORM immo_raise('param', 'Art der Tonne fehlt', jsonb_build_object('field', 'asset_type_code')); END IF;
    IF v_id IS NOT NULL THEN
        UPDATE assets_immo SET asset_type_code = v_type, name = v_name, capacity_value = (p ->> 'litres')::numeric, serial_no = NULLIF(btrim(COALESCE(p ->> 'number', '')), ''),
                               location_text = NULLIF(btrim(COALESCE(p ->> 'location', '')), ''), note = NULLIF(btrim(COALESCE(p ->> 'note', '')), '')
         WHERE id = v_id;
    ELSE
        INSERT INTO assets_immo (building_id, asset_type_code, name, capacity_value, serial_no, location_text, note, valid_from)
        VALUES (v_building, v_type, v_name, (p ->> 'litres')::numeric, NULLIF(btrim(COALESCE(p ->> 'number', '')), ''), NULLIF(btrim(COALESCE(p ->> 'location', '')), ''),
                NULLIF(btrim(COALESCE(p ->> 'note', '')), ''), CURRENT_DATE)
        RETURNING id INTO v_id;
        INSERT INTO asset_units_immo (asset_id, unit_id, building_id, valid_from)
        VALUES (v_id, v_unit, CASE WHEN v_unit IS NULL THEN v_building END, CURRENT_DATE);
    END IF;
    RETURN immo_ok(jsonb_build_object('id', v_id));
END
$$;

-- Mülltonne abmelden {id}: endet heute (bleibt für frühere Abrechnungen erhalten)
CREATE OR REPLACE FUNCTION immo_api_visual_bin_remove(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'id');
    v_building integer;
BEGIN
    SELECT a.building_id INTO v_building FROM assets_immo a JOIN asset_types_immo t ON t.code = a.asset_type_code AND t.group_code = 'waste' WHERE a.id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Mülltonne nicht gefunden', jsonb_build_object('id', v_id)); END IF;
    PERFORM immo_api_check('masterdata.write', immo_entity_scope('building', v_building::bigint));
    UPDATE assets_immo SET valid_to = GREATEST(CURRENT_DATE - 1, valid_from) WHERE id = v_id;
    UPDATE asset_units_immo SET valid_to = GREATEST(CURRENT_DATE - 1, valid_from) WHERE asset_id = v_id AND valid_to IS NULL;
    RETURN immo_ok(jsonb_build_object('id', v_id));
END
$$;

-- Stellt sicher, dass es den einen Vermieter-Datensatz der Firma gibt (neue Firma: wird aus dem Firmennamen angelegt)
CREATE OR REPLACE FUNCTION immo_api_company_owner_ensure(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_company_owner_id();
    v_name text;
BEGIN
    IF v_id IS NULL THEN
        PERFORM immo_api_check('masterdata.write', '{}'::jsonb, true);
        SELECT NULLIF(btrim(d.company), '') INTO v_name FROM defaults d LIMIT 1;
        PERFORM immo_owner_save(jsonb_build_object('name', COALESCE(v_name, 'Firma'), 'party_kind', 'company'));
        v_id := immo_company_owner_id();
    END IF;
    RETURN immo_ok(jsonb_build_object('owner_id', v_id));
END
$$;

COMMENT ON FUNCTION immo_p9g_floor_no(text, integer) IS 'Immo Bildansicht: Etage als Zahl (gepflegte Nummer, sonst aus der Bezeichnung gelesen)';
COMMENT ON FUNCTION immo_p9g_position_no(text, text, text) IS 'Immo Bildansicht: Lage in der Etage als Reihenfolge von links nach rechts';
COMMENT ON FUNCTION immo_p9g_photo(integer) IS 'Immo Bildansicht: jüngstes Foto eines Hauses (Dokument)';
COMMENT ON FUNCTION immo_p9g_units(integer, date, boolean) IS 'Immo Bildansicht: Einheiten eines Hauses mit Belegung, Mietern, Fläche, Miete und Zählern';
COMMENT ON FUNCTION immo_p9g_meters(integer, integer, date) IS 'Immo Bildansicht: Zähler eines Hauses (Gemeinschaft) oder einer Einheit mit letztem Stand';
COMMENT ON FUNCTION immo_p9g_checks(integer, date) IS 'Immo Bildansicht: Prüfliste des Haus-Assistenten (erfasst oder fehlt)';
COMMENT ON FUNCTION immo_api_visual_portfolio(jsonb) IS 'Immo-API (getImmoVisualPortfolio): Häuser als Karten mit Belegung {owner_id?, on?}';
COMMENT ON FUNCTION immo_api_visual_building(jsonb) IS 'Immo-API (getImmoVisualBuilding): Haus im Schnitt mit Einheiten, Mietern, Zählern, Prüfliste {building_id | unit_id | plot_id, on?}';
COMMENT ON FUNCTION immo_api_visual_tenant(jsonb) IS 'Immo-API (getImmoVisualTenant): Mietverhältnis auf einen Blick {contract_id, on?}';
COMMENT ON FUNCTION immo_api_visual_units_save(jsonb) IS 'Immo-API (saveImmoVisualUnits): Etage und Lage der Einheiten eines Hauses speichern {building_id, units:[{id, floor_number, position_label}]}';
COMMENT ON FUNCTION immo_place_name(text, text) IS 'Immo Kurznamen: Ort eines Hauses für die Anzeige (Ortsteil vor Ort)';
COMMENT ON FUNCTION immo_short_street(text) IS 'Immo Kurznamen: Straße und Hausnummer kurz und ohne Leerzeichen';
COMMENT ON FUNCTION immo_short_building(integer) IS 'Immo Kurznamen: Haus als Ort-Straße (Garzin-Dorfstr.34A)';
COMMENT ON FUNCTION immo_short_unit_parts(integer) IS 'Immo Kurznamen: Namensteil je Einheit eines Hauses (Etage-Lage oder erstes Wort der Bezeichnung, durchgezählt)';
COMMENT ON FUNCTION immo_short_unit(integer) IS 'Immo Kurznamen: Einheit als Ort-Straße-Etage-Lage (Garzin-Dorfstr.34A-EG-links)';
COMMENT ON FUNCTION immo_company_owner_id() IS 'Immo: der eine Eigentümer-Datensatz der Firma (die Oberfläche kennt keine Eigentümerwahl)';
COMMENT ON FUNCTION immo_p9g_bins(integer, integer, date) IS 'Immo Bildansicht: Mülltonnen eines Hauses (Gemeinschaft) oder einer Einheit';
COMMENT ON FUNCTION immo_api_visual_unit(jsonb) IS 'Immo-API (getImmoVisualUnit): Einheit mit Bewohnern, Zählern, Mülltonnen, Schlüsseln und früheren Bewohnern {unit_id, on?}';
COMMENT ON FUNCTION immo_api_visual_bin_save(jsonb) IS 'Immo-API (saveImmoVisualBin): Mülltonne an Einheit oder Haus anlegen oder ändern {unit_id | building_id, asset_type_code, litres?, number?, location?, note?, id?}';
COMMENT ON FUNCTION immo_api_visual_bin_remove(jsonb) IS 'Immo-API (removeImmoVisualBin): Mülltonne abmelden {id}';
COMMENT ON FUNCTION immo_api_company_owner_ensure(jsonb) IS 'Immo-API (ensureImmoCompanyOwner): liefert den Vermieter-Datensatz der Firma und legt ihn bei einer neuen Firma aus dem Firmennamen an';

-- ---------------------------------------------------------------------------------------------------------------------
-- Bewohner: einzelne Personen je Mietverhältnis (Einzug, Auszug, Trennung, Todesfall), Namen ohne Doppeleingabe
-- ---------------------------------------------------------------------------------------------------------------------

-- Person für den Dialog {party_id}: Vor- und Nachname, Telefon, E-Mail, frühere Namen, wo sie wohnt
CREATE OR REPLACE FUNCTION immo_api_visual_person(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'party_id');
    pt parties_immo%ROWTYPE;
    n party_names_immo%ROWTYPE;
BEGIN
    PERFORM immo_api_check('masterdata.read', immo_entity_scope('party', v_id::bigint));
    SELECT * INTO pt FROM parties_immo WHERE id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Person nicht gefunden', jsonb_build_object('party_id', v_id)); END IF;
    SELECT * INTO n FROM party_names_immo x WHERE x.party_id = v_id AND x.name_kind_code = 'legal' AND x.valid_from <= CURRENT_DATE AND (x.valid_to IS NULL OR x.valid_to >= CURRENT_DATE)
     ORDER BY x.valid_from DESC LIMIT 1;
    RETURN immo_ok(jsonb_build_object('person', jsonb_build_object(
        'party_id', pt.id, 'is_person', pt.party_type_code IN ('natural_person', 'person_group'), 'name', COALESCE(n.name, immo_party_name(pt.id)),
        'first_name', n.first_name, 'last_name', n.last_name, 'name_since', n.valid_from, 'death_date', pt.death_date,
        'guess', CASE WHEN n.last_name IS NULL AND pt.party_type_code IN ('natural_person', 'person_group') THEN
                          COALESCE(immo_p9g_guess_persons(n.name) -> 0,
                                   CASE WHEN position(' ' IN btrim(COALESCE(n.name, ''))) > 0
                                        THEN jsonb_build_object('first_name', regexp_replace(btrim(n.name), '\s+\S+$', ''), 'last_name', regexp_replace(btrim(n.name), '^.*\s+', ''))
                                        ELSE jsonb_build_object('first_name', NULL, 'last_name', btrim(n.name)) END) END,
        'phone', (SELECT pc.value FROM party_contacts_immo pc WHERE pc.party_id = pt.id AND pc.contact_type_code IN ('phone', 'mobile') AND pc.anonymized_on IS NULL
                     AND (pc.valid_to IS NULL OR pc.valid_to >= CURRENT_DATE) ORDER BY COALESCE(pc.is_preferred, false) DESC, pc.id LIMIT 1),
        'email', (SELECT pc.value FROM party_contacts_immo pc WHERE pc.party_id = pt.id AND pc.contact_type_code = 'email' AND pc.anonymized_on IS NULL
                     AND (pc.valid_to IS NULL OR pc.valid_to >= CURRENT_DATE) ORDER BY COALESCE(pc.is_preferred, false) DESC, pc.id LIMIT 1),
        'former_names', COALESCE((SELECT jsonb_agg(jsonb_build_object('name', x.name, 'from', x.valid_from, 'until', x.valid_to, 'reason', x.reason) ORDER BY x.valid_from DESC)
                                    FROM party_names_immo x WHERE x.party_id = pt.id AND x.id IS DISTINCT FROM n.id AND x.anonymized_on IS NULL), '[]'::jsonb),
        'homes', COALESCE((SELECT jsonb_agg(jsonb_build_object('contract_id', cp.contract_id, 'unit_id', co.unit_id, 'building_id', u.building_id, 'short', immo_short_unit(co.unit_id),
                                                                'since', cp.valid_from, 'until', LEAST(cp.valid_to, c.valid_to)) ORDER BY COALESCE(cp.valid_to, 'infinity'::date) DESC, cp.valid_from DESC)
                             FROM contract_parties_immo cp JOIN contracts_immo c ON c.id = cp.contract_id
                             JOIN contract_objects_immo co ON co.contract_id = c.id AND co.unit_id IS NOT NULL JOIN units_immo u ON u.id = co.unit_id
                            WHERE cp.party_id = pt.id AND cp.role_type_code IN ('tenant', 'co_tenant', 'lessee', 'subtenant', 'occupant')), '[]'::jsonb))));
END
$$;

-- Person speichern {party_id, first_name, last_name | name, phone?, email?, changed_on?, reason?}: der volle Name entsteht aus Vor- und Nachname.
-- Mit changed_on ist es ein Namenswechsel (z. B. Heirat): der alte Name bleibt bis zum Vortag in der Historie. Ohne ist es eine Berichtigung.
CREATE OR REPLACE FUNCTION immo_api_visual_person_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id    integer := immo_pj_int(p, 'party_id');
    v_first text := NULLIF(btrim(COALESCE(p ->> 'first_name', '')), '');
    v_last  text := NULLIF(btrim(COALESCE(p ->> 'last_name', '')), '');
    v_name  text;
    v_on    date := immo_pj_date(p, 'changed_on');
    pt parties_immo%ROWTYPE;
    n party_names_immo%ROWTYPE;
BEGIN
    IF v_id IS NULL THEN
        -- neue Person oder Firma: {first_name, last_name} oder {is_company: true, name}
        PERFORM immo_api_check('masterdata.write', immo_entity_scope('owner', immo_company_owner_id()::bigint));
        IF COALESCE((p ->> 'is_company')::boolean, false) THEN
            v_name := NULLIF(btrim(COALESCE(p ->> 'name', '')), '');
            IF v_name IS NULL THEN PERFORM immo_raise('param', 'Name fehlt', jsonb_build_object('field', 'name')); END IF;
            INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_id;
            INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_id, v_name, CURRENT_DATE);
        ELSE
            v_id := immo_p9g_person_create(v_first, v_last, CURRENT_DATE);
            v_name := immo_p9g_full_name(v_first, v_last);
        END IF;
        PERFORM immo_p9g_contact_set(v_id, 'phone', p ->> 'phone');
        PERFORM immo_p9g_contact_set(v_id, 'email', p ->> 'email');
        RETURN immo_ok(jsonb_build_object('party_id', v_id, 'name', v_name, 'created', true));
    END IF;
    PERFORM immo_api_check('masterdata.write', immo_entity_scope('party', v_id::bigint));
    SELECT * INTO pt FROM parties_immo WHERE id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Person nicht gefunden', jsonb_build_object('party_id', v_id)); END IF;
    IF pt.party_type_code IN ('natural_person', 'person_group') THEN
        IF v_last IS NULL THEN PERFORM immo_raise('param', 'Nachname fehlt', jsonb_build_object('field', 'last_name')); END IF;
        v_name := immo_p9g_full_name(v_first, v_last);
    ELSE
        v_name := NULLIF(btrim(COALESCE(p ->> 'name', '')), '');
        v_first := NULL; v_last := NULL;
        IF v_name IS NULL THEN PERFORM immo_raise('param', 'Name fehlt', jsonb_build_object('field', 'name')); END IF;
    END IF;
    SELECT * INTO n FROM party_names_immo x WHERE x.party_id = v_id AND x.name_kind_code = 'legal' AND x.valid_from <= CURRENT_DATE AND (x.valid_to IS NULL OR x.valid_to >= CURRENT_DATE)
     ORDER BY x.valid_from DESC LIMIT 1;
    IF n.id IS NULL THEN
        INSERT INTO party_names_immo (party_id, name, last_name, first_name, valid_from) VALUES (v_id, v_name, v_last, v_first, COALESCE(v_on, CURRENT_DATE));
    ELSIF v_on IS NOT NULL AND v_on > n.valid_from AND n.name IS DISTINCT FROM v_name THEN
        IF v_on > CURRENT_DATE THEN PERFORM immo_raise('param', 'Das Datum des Namenswechsels liegt in der Zukunft', jsonb_build_object('field', 'changed_on')); END IF;
        UPDATE party_names_immo SET valid_to = v_on - 1 WHERE id = n.id;
        INSERT INTO party_names_immo (party_id, name, last_name, first_name, title, reason, valid_from)
        VALUES (v_id, v_name, v_last, v_first, n.title, NULLIF(btrim(COALESCE(p ->> 'reason', '')), ''), v_on);
    ELSE
        UPDATE party_names_immo SET name = v_name, last_name = v_last, first_name = v_first WHERE id = n.id;
    END IF;
    PERFORM immo_p9g_contact_set(v_id, 'phone', p ->> 'phone');
    PERFORM immo_p9g_contact_set(v_id, 'email', p ->> 'email');
    RETURN immo_ok(jsonb_build_object('party_id', v_id, 'name', v_name));
END
$$;

-- Person zieht ein {contract_id, party_id | first_name + last_name, phone?, email?, from?}: weiterer Mieter im selben Mietverhältnis
CREATE OR REPLACE FUNCTION immo_api_visual_tenant_add(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_contract integer := immo_pj_int(p, 'contract_id');
    v_party    integer := immo_pj_int(p, 'party_id');
    v_from     date := COALESCE(immo_pj_date(p, 'from'), CURRENT_DATE);
    c contracts_immo%ROWTYPE;
    v_has boolean;
BEGIN
    IF v_contract IS NULL THEN PERFORM immo_raise('param', 'Vertrag fehlt'); END IF;
    PERFORM immo_api_check('contract.write', immo_entity_scope('contract', v_contract::bigint));
    SELECT * INTO c FROM contracts_immo WHERE id = v_contract;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Vertrag nicht gefunden', jsonb_build_object('contract_id', v_contract)); END IF;
    IF v_from < c.valid_from THEN v_from := c.valid_from; END IF;
    IF c.valid_to IS NOT NULL AND v_from > c.valid_to THEN PERFORM immo_raise('conflict', 'Das Mietverhältnis ist an diesem Tag schon beendet', jsonb_build_object('field', 'from')); END IF;
    IF v_party IS NULL THEN
        v_party := immo_p9g_person_create(p ->> 'first_name', p ->> 'last_name', v_from);
    ELSIF NOT EXISTS (SELECT 1 FROM parties_immo WHERE id = v_party) THEN
        PERFORM immo_raise('not_found', 'Person nicht gefunden', jsonb_build_object('party_id', v_party));
    END IF;
    IF EXISTS (SELECT 1 FROM contract_parties_immo cp WHERE cp.contract_id = v_contract AND cp.party_id = v_party AND cp.role_type_code IN ('tenant', 'co_tenant', 'lessee')
                  AND (cp.valid_to IS NULL OR cp.valid_to >= v_from)) THEN
        PERFORM immo_raise('conflict', 'Diese Person steht schon im Mietverhältnis', jsonb_build_object('party_id', v_party));
    END IF;
    PERFORM immo_p9g_contact_set(v_party, 'phone', p ->> 'phone');
    PERFORM immo_p9g_contact_set(v_party, 'email', p ->> 'email');
    SELECT EXISTS (SELECT 1 FROM contract_parties_immo cp WHERE cp.contract_id = v_contract AND cp.role_type_code IN ('tenant', 'co_tenant', 'lessee')
                      AND cp.valid_from <= v_from AND (cp.valid_to IS NULL OR cp.valid_to >= v_from)) INTO v_has;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, is_joint_liable, receives_mail, valid_from)
    VALUES (v_contract, v_party, CASE WHEN v_has THEN 'co_tenant' ELSE 'tenant' END, NOT v_has, true, true, v_from);
    RETURN immo_ok(jsonb_build_object('party_id', v_party, 'residents', immo_p9g_residents(v_contract, GREATEST(v_from, CURRENT_DATE))));
END
$$;

-- Person scheidet aus {contract_id, party_id, on?, reason: left | deceased}: der Vertrag läuft mit den übrigen Mietern weiter.
-- Der letzte Mieter kann so nicht ausscheiden: dann endet das Mietverhältnis (Kündigung).
CREATE OR REPLACE FUNCTION immo_api_visual_tenant_leave(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_contract integer := immo_pj_int(p, 'contract_id');
    v_party    integer := immo_pj_int(p, 'party_id');
    v_on       date := COALESCE(immo_pj_date(p, 'on'), CURRENT_DATE);
    v_reason   text := COALESCE(immo_pj_text(p, 'reason'), 'left');
    v_primary  boolean;
    v_n        integer;
BEGIN
    IF v_contract IS NULL OR v_party IS NULL THEN PERFORM immo_raise('param', 'Vertrag oder Person fehlt'); END IF;
    IF v_reason NOT IN ('left', 'deceased') THEN PERFORM immo_raise('param', 'Unbekannter Grund', jsonb_build_object('field', 'reason')); END IF;
    PERFORM immo_api_check('contract.write', immo_entity_scope('contract', v_contract::bigint));
    IF NOT EXISTS (SELECT 1 FROM contract_parties_immo cp WHERE cp.contract_id = v_contract AND cp.party_id = v_party AND cp.role_type_code IN ('tenant', 'co_tenant', 'lessee')
                      AND cp.valid_from <= v_on AND (cp.valid_to IS NULL OR cp.valid_to > v_on)) THEN
        PERFORM immo_raise('conflict', 'Die Person steht an diesem Tag nicht im Mietverhältnis', jsonb_build_object('field', 'on'));
    END IF;
    SELECT count(*) INTO v_n FROM contract_parties_immo cp WHERE cp.contract_id = v_contract AND cp.party_id <> v_party AND cp.role_type_code IN ('tenant', 'co_tenant', 'lessee')
       AND cp.valid_from <= v_on AND (cp.valid_to IS NULL OR cp.valid_to > v_on);
    IF v_n = 0 THEN
        PERFORM immo_raise('conflict', 'Das ist der letzte Mieter. Scheidet er aus, endet das Mietverhältnis: bitte den Vertrag kündigen oder beenden.', jsonb_build_object('code', 'last_tenant'));
    END IF;
    SELECT bool_or(COALESCE(cp.is_primary, false)) INTO v_primary FROM contract_parties_immo cp
     WHERE cp.contract_id = v_contract AND cp.party_id = v_party AND cp.role_type_code IN ('tenant', 'co_tenant', 'lessee') AND (cp.valid_to IS NULL OR cp.valid_to > v_on);
    UPDATE contract_parties_immo cp
       SET valid_to = v_on, note = concat_ws(' · ', NULLIF(cp.note, ''), CASE v_reason WHEN 'deceased' THEN 'verstorben' ELSE 'aus dem Mietverhältnis ausgeschieden' END)
     WHERE cp.contract_id = v_contract AND cp.party_id = v_party AND cp.role_type_code IN ('tenant', 'co_tenant', 'lessee') AND cp.valid_from <= v_on AND (cp.valid_to IS NULL OR cp.valid_to > v_on);
    IF v_reason = 'deceased' THEN UPDATE parties_immo SET death_date = v_on WHERE id = v_party AND death_date IS NULL; END IF;
    IF v_primary THEN
        UPDATE contract_parties_immo SET is_primary = true
         WHERE id = (SELECT cp.id FROM contract_parties_immo cp WHERE cp.contract_id = v_contract AND cp.party_id <> v_party AND cp.role_type_code IN ('tenant', 'co_tenant', 'lessee')
                        AND cp.valid_from <= v_on AND (cp.valid_to IS NULL OR cp.valid_to > v_on) ORDER BY (cp.role_type_code = 'co_tenant'), cp.valid_from, cp.id LIMIT 1);
    END IF;
    RETURN immo_ok(jsonb_build_object('party_id', v_party, 'residents', immo_p9g_residents(v_contract, GREATEST(v_on + 1, CURRENT_DATE))));
END
$$;

-- Doppelnamen aufteilen {party_id, persons: [{first_name, last_name}, ...]}: aus "Anna Beispiel / Bernd Muster" werden einzelne Personen.
-- Die erste Person behält den bisherigen Datensatz (Mietkonto, Schriftverkehr), die weiteren werden Mitmieter in denselben laufenden Verträgen ab demselben Tag.
CREATE OR REPLACE FUNCTION immo_api_visual_tenant_split(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_party integer := immo_pj_int(p, 'party_id');
    v_list  jsonb := COALESCE(p -> 'persons', '[]'::jsonb);
    v_first jsonb;
    e       jsonb;
    r       record;
    v_new   integer;
    v_ids   integer[] := ARRAY[]::integer[];
    n party_names_immo%ROWTYPE;
BEGIN
    PERFORM immo_api_check('contract.write', immo_entity_scope('party', v_party::bigint));
    IF jsonb_typeof(v_list) <> 'array' OR jsonb_array_length(v_list) < 2 THEN PERFORM immo_raise('param', 'Zum Aufteilen braucht es mindestens zwei Personen'); END IF;
    IF NOT EXISTS (SELECT 1 FROM parties_immo WHERE id = v_party AND party_type_code IN ('natural_person', 'person_group')) THEN
        PERFORM immo_raise('not_found', 'Person nicht gefunden', jsonb_build_object('party_id', v_party));
    END IF;
    FOR e IN SELECT x FROM jsonb_array_elements(v_list) x LOOP
        IF NULLIF(btrim(COALESCE(e ->> 'last_name', '')), '') IS NULL THEN PERFORM immo_raise('param', 'Nachname fehlt', jsonb_build_object('field', 'last_name')); END IF;
    END LOOP;
    v_first := v_list -> 0;
    SELECT * INTO n FROM party_names_immo x WHERE x.party_id = v_party AND x.name_kind_code = 'legal' AND x.valid_from <= CURRENT_DATE AND (x.valid_to IS NULL OR x.valid_to >= CURRENT_DATE)
     ORDER BY x.valid_from DESC LIMIT 1;
    IF n.id IS NULL THEN PERFORM immo_raise('conflict', 'Die Person hat keinen gültigen Namen'); END IF;
    UPDATE party_names_immo SET name = immo_p9g_full_name(v_first ->> 'first_name', v_first ->> 'last_name'), last_name = btrim(v_first ->> 'last_name'),
                                first_name = NULLIF(btrim(COALESCE(v_first ->> 'first_name', '')), '')
     WHERE id = n.id;
    UPDATE parties_immo SET party_type_code = 'natural_person' WHERE id = v_party AND party_type_code = 'person_group';
    FOR e IN SELECT x FROM jsonb_array_elements(v_list) WITH ORDINALITY q(x, i) WHERE q.i > 1 ORDER BY q.i LOOP
        v_new := immo_p9g_person_create(e ->> 'first_name', e ->> 'last_name', n.valid_from);
        v_ids := v_ids || v_new;
        -- gleiche Anschrift (gemeinsamer Haushalt), damit Schreiben an beide gehen können
        INSERT INTO party_addresses_immo
        SELECT (jsonb_populate_record(NULL::party_addresses_immo, to_jsonb(a) - 'created_at' - 'updated_at' - 'created_by' - 'updated_by'
                || jsonb_build_object('id', nextval(pg_get_serial_sequence('party_addresses_immo', 'id')), 'party_id', v_new))).*
          FROM party_addresses_immo a WHERE a.party_id = v_party AND (a.valid_to IS NULL OR a.valid_to >= CURRENT_DATE);
        FOR r IN SELECT cp.contract_id, min(cp.valid_from) AS valid_from, bool_or(cp.is_joint_liable) AS joint FROM contract_parties_immo cp
                  WHERE cp.party_id = v_party AND cp.role_type_code IN ('tenant', 'co_tenant') AND (cp.valid_to IS NULL OR cp.valid_to >= CURRENT_DATE) GROUP BY cp.contract_id LOOP
            INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, is_joint_liable, receives_mail, valid_from)
            VALUES (r.contract_id, v_new, 'co_tenant', false, COALESCE(r.joint, true), true, r.valid_from);
        END LOOP;
    END LOOP;
    RETURN immo_ok(jsonb_build_object('party_id', v_party, 'new_party_ids', to_jsonb(v_ids)));
END
$$;

COMMENT ON FUNCTION immo_p9g_full_name(text, text) IS 'Voller Name aus Vor- und Nachname';
COMMENT ON FUNCTION immo_p9g_guess_persons(text) IS 'Vorschlag, einen Doppelnamen (mit /, &, und) in einzelne Personen aufzuteilen; NULL bei einer Person';
COMMENT ON FUNCTION immo_p9g_contact_set(integer, text, text) IS 'Telefon oder E-Mail einer Person setzen (leer lässt den Bestand unverändert)';
COMMENT ON FUNCTION immo_p9g_person_create(text, text, date) IS 'Legt eine natürliche Person mit Vor- und Nachname an';
COMMENT ON FUNCTION immo_p9g_residents(integer, date) IS 'Bewohner eines Vertrags am Stichtag, einzeln, mit Einzugstag und Vorschlag zum Aufteilen eines Doppelnamens';
COMMENT ON FUNCTION immo_api_visual_person(jsonb) IS 'Immo-API (getImmoVisualPerson): Person mit Vor- und Nachname, Telefon, E-Mail, früheren Namen und Wohnungen {party_id}';
COMMENT ON FUNCTION immo_api_visual_person_save(jsonb) IS 'Immo-API (saveImmoVisualPerson): Person speichern, voller Name entsteht aus Vor- und Nachname; mit changed_on als Namenswechsel {party_id?, first_name, last_name | is_company + name, phone?, email?, changed_on?, reason?}; ohne party_id wird die Person angelegt';
COMMENT ON FUNCTION immo_api_visual_tenant_add(jsonb) IS 'Immo-API (addImmoVisualTenant): weitere Person zieht in ein Mietverhältnis ein {contract_id, party_id | first_name, last_name, phone?, email?, from?}';
COMMENT ON FUNCTION immo_api_visual_tenant_leave(jsonb) IS 'Immo-API (leaveImmoVisualTenant): Person scheidet aus dem Mietverhältnis aus (Auszug, Trennung, Todesfall) {contract_id, party_id, on?, reason}';
COMMENT ON FUNCTION immo_api_visual_tenant_split(jsonb) IS 'Immo-API (splitImmoVisualTenant): Doppelnamen in einzelne Personen aufteilen {party_id, persons: [{first_name, last_name}]}';

-- Bewohner eines Vertrags für die Vertragsakte {contract_id}: Personen einzeln mit Telefon und E-Mail
CREATE OR REPLACE FUNCTION immo_api_visual_residents(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'contract_id');
    v_res jsonb;
BEGIN
    IF v_id IS NULL THEN PERFORM immo_raise('param', 'Vertrag fehlt'); END IF;
    PERFORM immo_api_check('contract.read', immo_entity_scope('contract', v_id::bigint));
    v_res := immo_p9g_residents(v_id, CURRENT_DATE);
    RETURN immo_ok(jsonb_build_object(
        'residents', v_res,
        'contacts', COALESCE((SELECT jsonb_agg(jsonb_build_object('party_id', pc.party_id, 'type', pc.contact_type_code, 'value', pc.value) ORDER BY COALESCE(pc.is_preferred, false) DESC, pc.id)
                                FROM party_contacts_immo pc
                               WHERE pc.anonymized_on IS NULL AND (pc.valid_to IS NULL OR pc.valid_to >= CURRENT_DATE)
                                 AND pc.party_id IN (SELECT (t ->> 'party_id')::integer FROM jsonb_array_elements(v_res) t)), '[]'::jsonb)));
END
$$;
COMMENT ON FUNCTION immo_api_visual_residents(jsonb) IS 'Immo-API (getImmoVisualResidents): Bewohner eines Vertrags einzeln mit Telefon und E-Mail {contract_id}';

-- ---------------------------------------------------------------------------------------------------------------------
-- Steckbrief eines Hauses: freie Beschreibung, daraus Angaben zum Haus und ein Vorschlag zur Verteilung der Nebenkosten
-- ---------------------------------------------------------------------------------------------------------------------

-- Verteilarten in Alltagssprache (Werte, die die Auswertung verwenden darf)
CREATE OR REPLACE FUNCTION immo_p9g_alloc_keys() RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
    SELECT jsonb_build_array(
        jsonb_build_object('key', 'area', 'name', 'nach Wohnfläche'),
        jsonb_build_object('key', 'persons', 'name', 'nach Personen'),
        jsonb_build_object('key', 'units', 'name', 'zu gleichen Teilen je Wohnung'),
        jsonb_build_object('key', 'consumption', 'name', 'nach Verbrauch (Zähler)'),
        jsonb_build_object('key', 'heating_70_30', 'name', '70 % nach Verbrauch, 30 % nach Wohnfläche'),
        jsonb_build_object('key', 'heating_50_50', 'name', '50 % nach Verbrauch, 50 % nach Wohnfläche'),
        jsonb_build_object('key', 'direct', 'name', 'direkt einer Wohnung zugeordnet'),
        jsonb_build_object('key', 'not_allocable', 'name', 'trägt der Vermieter'))
$$;

-- Verteilart einer bestehenden Verteilregel in Alltagssprache (Schlüssel aus immo_p9g_alloc_keys; other = zusammengesetzt, NULL = ohne Teile)
CREATE OR REPLACE FUNCTION immo_p9g_rule_key(p_rule integer) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT CASE
        WHEN count(*) = 0 THEN NULL
        WHEN count(*) = 1 THEN (array_agg(CASE pt.key_type_code
                 WHEN 'metric' THEN CASE WHEN pt.metric_type_code IN ('persons', 'persons_official') THEN 'persons'
                                         WHEN pt.metric_type_code IN ('billing_area', 'living_area', 'living_area_contract', 'usable_area', 'heated_area') THEN 'area' ELSE 'other' END
                 WHEN 'equal' THEN 'units' WHEN 'consumption' THEN 'consumption' WHEN 'direct' THEN 'direct' ELSE 'other' END))[1]
        WHEN count(*) = 2 AND count(*) FILTER (WHERE pt.key_type_code = 'consumption' AND pt.share_kind_code = 'pct_of_original') = 1 AND count(*) FILTER (WHERE pt.key_type_code = 'metric') = 1
            THEN CASE max(pt.share_value) FILTER (WHERE pt.key_type_code = 'consumption') WHEN 70 THEN 'heating_70_30' WHEN 50 THEN 'heating_50_50' ELSE 'other' END
        ELSE 'other' END
      FROM alloc_rule_parts_immo pt WHERE pt.rule_id = p_rule
$$;

-- Verteilregel, die für ein Haus und eine Kostenart ab einem Tag gilt (Haus vor Abrechnungskreis vor Grundstück; gibt es am Tag keine, die nächste spätere)
CREATE OR REPLACE FUNCTION immo_p9g_rule_current(p_building integer, p_group integer, p_cost_type text, p_from date) RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT r.id FROM alloc_rules_immo r
     WHERE r.cost_type_code = p_cost_type AND r.parent_rule_id IS NULL AND r.calc_profile_code = 'legal' AND (r.valid_to IS NULL OR r.valid_to >= p_from)
       AND (r.building_id = p_building OR r.billing_group_id = p_group OR r.plot_id IN (SELECT pb.plot_id FROM plot_buildings_immo pb WHERE pb.building_id = p_building))
     ORDER BY (r.valid_from <= p_from) DESC, (r.building_id IS NOT NULL) DESC, (r.billing_group_id IS NOT NULL) DESC,
              CASE WHEN r.valid_from <= p_from THEN r.valid_from END DESC NULLS LAST, r.valid_from, r.id DESC LIMIT 1
$$;

-- Plan der Übernahme: vergleicht den Verteilvorschlag des Steckbriefs mit den Verteilregeln der Abrechnung.
-- from = Tag nach der letzten abgeschlossenen Abrechnung (abgeschlossene Abrechnungen bleiben unberührt), sonst Beginn der ältesten Regel, sonst Jahresbeginn.
-- Je Kostenart: state same (gilt schon so), new, change oder skip mit why (no_group, heating, direct, landlord, no_meter, no_persons, not_allocated, unknown).
CREATE OR REPLACE FUNCTION immo_p9g_profile_plan(p_building integer) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_grp   integer := immo_s3_chg_group_of(p_building, CURRENT_DATE);
    v_from  date;
    v_sole  boolean := false;
    v_rules jsonb := '[]'::jsonb;
    r       jsonb;
    ct      cost_types_immo%ROWTYPE;
    v_cur   integer;
    v_ck    text;
    v_key   text;
    v_state text;
    v_why   text;
    v_heat  boolean;
BEGIN
    IF v_grp IS NOT NULL THEN
        SELECT max(s.period_to) + 1 INTO v_from FROM settlements_immo s JOIN settlement_statuses_immo st ON st.code = s.status_code WHERE s.billing_group_id = v_grp AND st.is_final;
        IF v_from IS NULL THEN SELECT min(a.valid_from) INTO v_from FROM alloc_rules_immo a WHERE a.billing_group_id = v_grp OR a.building_id = p_building; END IF;
        v_sole := NOT EXISTS (SELECT 1 FROM billing_group_members_immo m WHERE m.billing_group_id = v_grp AND (m.valid_to IS NULL OR m.valid_to >= CURRENT_DATE) AND m.building_id IS DISTINCT FROM p_building);
    END IF;
    v_from := COALESCE(v_from, date_trunc('year', CURRENT_DATE)::date);
    FOR r IN SELECT value FROM jsonb_array_elements(COALESCE((SELECT bp.alloc_proposal FROM building_profiles_immo bp WHERE bp.building_id = p_building), '[]'::jsonb)) LOOP
        v_key := r ->> 'key';
        SELECT * INTO ct FROM cost_types_immo WHERE code = r ->> 'cost_type_code';
        IF ct.code IS NULL THEN CONTINUE; END IF;
        v_cur := NULL; v_ck := NULL; v_why := NULL;
        IF v_grp IS NULL THEN
            v_state := 'skip'; v_why := 'no_group';
        ELSE
            v_cur := immo_p9g_rule_current(p_building, v_grp, ct.code, v_from);
            v_ck := immo_p9g_rule_key(v_cur);
            v_heat := v_key LIKE 'heating\_%'
                      OR EXISTS (SELECT 1 FROM alloc_rule_parts_immo pt WHERE pt.rule_id = v_cur AND pt.part_role_code NOT IN ('general', 'pre_deduction'))
                      OR (v_cur IS NULL AND ct.heating_role_code IS NOT NULL AND ct.default_key_type_code = 'consumption');
            IF v_key = 'not_allocable' THEN
                IF COALESCE(ct.is_landlord_cost, false) OR ct.billing_mode_code = 'info_only' THEN v_state := 'same'; ELSE v_state := 'skip'; v_why := 'landlord'; END IF;
            ELSIF v_ck IS NOT DISTINCT FROM v_key THEN v_state := 'same';
            ELSIF v_heat THEN v_state := 'skip'; v_why := 'heating';
            ELSIF v_key = 'direct' THEN v_state := 'skip'; v_why := 'direct';
            ELSIF v_key NOT IN ('area', 'persons', 'units', 'consumption') THEN v_state := 'skip'; v_why := 'unknown';
            ELSIF ct.billing_mode_code <> 'allocate' THEN v_state := 'skip'; v_why := 'not_allocated';
            ELSIF v_key = 'consumption' AND NOT EXISTS (SELECT 1 FROM meter_points_immo mp WHERE mp.meter_class_code = ct.default_meter_class_code AND (mp.valid_to IS NULL OR mp.valid_to >= CURRENT_DATE)
                        AND (mp.building_id = p_building OR mp.unit_id IN (SELECT u.id FROM units_immo u WHERE u.building_id = p_building)
                             OR mp.plot_id IN (SELECT pb.plot_id FROM plot_buildings_immo pb WHERE pb.building_id = p_building))) THEN v_state := 'skip'; v_why := 'no_meter';
            ELSIF v_key = 'persons' AND NOT EXISTS (SELECT 1 FROM units_immo u WHERE u.building_id = p_building AND (u.valid_to IS NULL OR u.valid_to >= CURRENT_DATE)
                        AND immo_metric_value('persons', CURRENT_DATE, u.id) IS NOT NULL) THEN v_state := 'skip'; v_why := 'no_persons';
            ELSE v_state := CASE WHEN v_cur IS NULL THEN 'new' ELSE 'change' END;
            END IF;
        END IF;
        v_rules := v_rules || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('cost_type_code', ct.code, 'key', v_key, 'state', v_state, 'why', v_why, 'rule_id', v_cur, 'current_key', v_ck,
            'current_name', CASE WHEN v_ck IS NULL THEN NULL WHEN v_ck = 'other' THEN (SELECT a.key_text FROM alloc_rules_immo a WHERE a.id = v_cur)
                                 ELSE (SELECT k ->> 'name' FROM jsonb_array_elements(immo_p9g_alloc_keys()) k WHERE k ->> 'key' = v_ck) END)));
    END LOOP;
    RETURN jsonb_build_object('from', v_from, 'group_id', v_grp, 'sole', v_sole, 'rules', v_rules);
END
$$;

-- Steckbrief als JSON für die Oberfläche (ohne Rechteprüfung)
CREATE OR REPLACE FUNCTION immo_p9g_profile(p_building_id integer) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object(
        'building_id', p_building_id,
        'description', bp.description, 'summary', bp.summary,
        'facts', COALESCE(bp.facts, '[]'::jsonb),
        'rules', COALESCE((SELECT jsonb_agg(r || jsonb_build_object(
                                 'cost_name', COALESCE((SELECT ct.name FROM cost_types_immo ct WHERE ct.code = r ->> 'cost_type_code'), r ->> 'cost_type_code'),
                                 'key_name', COALESCE((SELECT k ->> 'name' FROM jsonb_array_elements(immo_p9g_alloc_keys()) k WHERE k ->> 'key' = r ->> 'key'), r ->> 'key'))
                                 || COALESCE((SELECT x - 'cost_type_code' - 'key' FROM jsonb_array_elements(pl.plan -> 'rules') x WHERE x ->> 'cost_type_code' = r ->> 'cost_type_code' AND x ->> 'key' = r ->> 'key' LIMIT 1), '{}'::jsonb))
                             FROM jsonb_array_elements(COALESCE(bp.alloc_proposal, '[]'::jsonb)) r), '[]'::jsonb),
        'apply', jsonb_build_object('from', pl.plan -> 'from',
                                    'open', (SELECT count(*) FROM jsonb_array_elements(pl.plan -> 'rules') x WHERE x ->> 'state' IN ('new', 'change')),
                                    'same', (SELECT count(*) FROM jsonb_array_elements(pl.plan -> 'rules') x WHERE x ->> 'state' = 'same'),
                                    'skip', (SELECT count(*) FROM jsonb_array_elements(pl.plan -> 'rules') x WHERE x ->> 'state' = 'skip')),
        'questions', COALESCE(bp.open_questions, '[]'::jsonb),
        'analysed_at', bp.analysed_at,
        'outdated', bp.analysed_at IS NOT NULL AND bp.analysed_hash IS DISTINCT FROM md5(COALESCE(bp.description, '')),
        'job', (SELECT jsonb_build_object('id', j.id, 'status', j.status_code, 'message', j.message, 'error_code', j.error_code)
                  FROM ai_jobs_immo j WHERE j.id = bp.ai_job_id))
      FROM (SELECT immo_p9g_profile_plan(p_building_id) AS plan) pl LEFT JOIN building_profiles_immo bp ON bp.building_id = p_building_id
$$;

-- Steckbrief lesen {building_id}; dazu, ob die KI-Auswertung bereitsteht und was dafür fehlt
CREATE OR REPLACE FUNCTION immo_api_visual_profile(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'building_id');
    v_owner integer := immo_company_owner_id();
    v_ai jsonb;
    v_missing jsonb;
    v_ext text;
    v_key boolean;
BEGIN
    IF v_id IS NULL OR NOT EXISTS (SELECT 1 FROM buildings_immo WHERE id = v_id) THEN PERFORM immo_raise('not_found', 'Haus nicht gefunden', jsonb_build_object('building_id', v_id)); END IF;
    PERFORM immo_api_check('masterdata.read', immo_entity_scope('building', v_id::bigint));
    BEGIN
        v_ai := immo_ai_consent_status(v_owner, 'context_analysis', NULL);
    EXCEPTION WHEN OTHERS THEN
        v_ai := jsonb_build_object('ok', false, 'missing', jsonb_build_array('provider'));
    END;
    v_missing := COALESCE(v_ai -> 'missing', '[]'::jsonb);
    -- Schalter und Zugangsschlüssel des Programms (defaults_oserp, nur lesend): ohne sie bleibt jeder Auftrag in der Warteschlange liegen
    IF to_regclass('defaults_oserp') IS NOT NULL THEN
        EXECUTE 'SELECT (SELECT lower(btrim(d.value)) FROM defaults_oserp d WHERE d.key = ''ai_external_enabled''),
                        EXISTS (SELECT 1 FROM defaults_oserp d WHERE d.key = ''anthropic_api_key'' AND btrim(COALESCE(d.value, '''')) <> '''')'
           INTO v_ext, v_key;
        IF v_ext IS NOT NULL AND v_ext NOT IN ('1', 'true', 't') THEN v_missing := v_missing || '["AI-EXTERNAL-DISABLED"]'::jsonb; END IF;
        IF NOT COALESCE(v_key, false) THEN v_missing := v_missing || '["AI-NO-KEY"]'::jsonb; END IF;
    END IF;
    RETURN immo_ok(jsonb_build_object('profile', immo_p9g_profile(v_id), 'owner_id', v_owner,
                                      'ai', jsonb_build_object('ok', jsonb_array_length(v_missing) = 0 AND COALESCE((v_ai ->> 'ok')::boolean, false), 'missing', v_missing)));
END
$$;

-- Steckbrief speichern {building_id, description?, facts?: [{label, value}]}; von Hand geänderte Angaben gelten als eigene (source manual)
CREATE OR REPLACE FUNCTION immo_api_visual_profile_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'building_id');
    v_facts jsonb;
BEGIN
    IF v_id IS NULL OR NOT EXISTS (SELECT 1 FROM buildings_immo WHERE id = v_id) THEN PERFORM immo_raise('not_found', 'Haus nicht gefunden', jsonb_build_object('building_id', v_id)); END IF;
    PERFORM immo_api_check('masterdata.write', immo_entity_scope('building', v_id::bigint));
    INSERT INTO building_profiles_immo (building_id) VALUES (v_id) ON CONFLICT (building_id) DO NOTHING;
    IF jsonb_exists(p, 'description') THEN
        UPDATE building_profiles_immo SET description = NULLIF(btrim(COALESCE(p ->> 'description', '')), '') WHERE building_id = v_id;
    END IF;
    IF jsonb_typeof(p -> 'facts') = 'array' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object('label', btrim(q.f ->> 'label'), 'value', btrim(q.f ->> 'value'),
                                                     'source', CASE WHEN o.old IS NOT NULL AND o.old ->> 'source' = 'ai' THEN 'ai' ELSE 'manual' END) ORDER BY q.i), '[]'::jsonb)
          INTO v_facts
          FROM jsonb_array_elements(p -> 'facts') WITH ORDINALITY q(f, i)
          LEFT JOIN LATERAL (SELECT x AS old FROM building_profiles_immo bp, jsonb_array_elements(COALESCE(bp.facts, '[]'::jsonb)) x
                              WHERE bp.building_id = v_id AND x ->> 'label' = btrim(q.f ->> 'label') AND x ->> 'value' = btrim(q.f ->> 'value') LIMIT 1) o ON true
         WHERE NULLIF(btrim(COALESCE(q.f ->> 'label', '')), '') IS NOT NULL AND NULLIF(btrim(COALESCE(q.f ->> 'value', '')), '') IS NOT NULL;
        UPDATE building_profiles_immo SET facts = v_facts WHERE building_id = v_id;
    END IF;
    RETURN immo_ok(jsonb_build_object('profile', immo_p9g_profile(v_id)));
END
$$;

-- Beschreibung auswerten lassen {building_id}: reiht einen KI-Auftrag ein. Mitgegeben werden die Beschreibung, die Hausdaten (Wohnungen, Flächen, Zähler)
-- und die Kataloge der Kostenarten und Verteilarten. Namen von Mietern werden nicht mitgegeben.
CREATE OR REPLACE FUNCTION immo_api_visual_profile_analyse(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'building_id');
    v_owner integer := immo_company_owner_id();
    b buildings_immo%ROWTYPE;
    v_desc text;
    v_ctx jsonb;
    v_res jsonb;
BEGIN
    SELECT * INTO b FROM buildings_immo WHERE id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Haus nicht gefunden', jsonb_build_object('building_id', v_id)); END IF;
    PERFORM immo_api_check('masterdata.write', immo_entity_scope('building', v_id::bigint));
    PERFORM immo_api_check('ai.use', jsonb_build_object('owner_id', v_owner));
    SELECT bp.description INTO v_desc FROM building_profiles_immo bp WHERE bp.building_id = v_id;
    IF NULLIF(btrim(COALESCE(v_desc, '')), '') IS NULL THEN PERFORM immo_raise('param', 'Bitte zuerst das Haus beschreiben', jsonb_build_object('field', 'description')); END IF;
    v_ctx := jsonb_build_object(
        'description', left(v_desc, 8000),
        'building', jsonb_build_object(
            'name', immo_short_building(b.id), 'street', b.street, 'zipcode', b.zipcode, 'city', b.city, 'year_built', b.year_built, 'storeys', b.storeys,
            'units', (SELECT COALESCE(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('name', u ->> 'part', 'kind', u ->> 'unit_type_name', 'area_m2', u -> 'area', 'persons', u -> 'persons',
                                                'let', (u ->> 'contract_id') IS NOT NULL, 'meters', (SELECT jsonb_agg(m ->> 'name') FROM jsonb_array_elements(COALESCE(u -> 'meters', '[]'::jsonb)) m)))), '[]'::jsonb)
                        FROM jsonb_array_elements(immo_p9g_units(b.id, CURRENT_DATE, true)) u),
            'house_meters', (SELECT COALESCE(jsonb_agg(m ->> 'name'), '[]'::jsonb) FROM jsonb_array_elements(immo_p9g_meters(b.id, NULL, CURRENT_DATE)) m)),
        'cost_types', (SELECT jsonb_agg(jsonb_build_object('code', ct.code, 'name', ct.name) ORDER BY ct.sort, ct.code) FROM cost_types_immo ct WHERE COALESCE(ct.active, true)),
        'allocation_keys', immo_p9g_alloc_keys());
    v_res := immo_ai_enqueue('building_profile', ARRAY[]::integer[], jsonb_build_object('owner_id', v_owner, 'entity_type', 'building', 'entity_id', v_id, 'params', v_ctx), NULL);
    INSERT INTO building_profiles_immo (building_id, ai_job_id) VALUES (v_id, (v_res ->> 'job_id')::bigint)
    ON CONFLICT (building_id) DO UPDATE SET ai_job_id = EXCLUDED.ai_job_id;
    RETURN immo_ok(jsonb_build_object('job_id', (v_res ->> 'job_id')::bigint, 'profile', immo_p9g_profile(v_id)));
END
$$;

-- Ergebnis der Auswertung übernehmen {building_id}: solange der Auftrag läuft, nur der Stand; ist er fertig, kommen Kurzfassung, Angaben und Verteilvorschlag
-- an das Haus. Von Hand eingetragene Angaben bleiben und gehen vor. Die Verteilregeln der Abrechnung werden nicht verändert.
CREATE OR REPLACE FUNCTION immo_api_visual_profile_take(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id integer := immo_pj_int(p, 'building_id');
    bp building_profiles_immo%ROWTYPE;
    j ai_jobs_immo%ROWTYPE;
    v_raw jsonb;
    v_manual jsonb;
    v_facts jsonb;
    v_rules jsonb;
BEGIN
    SELECT * INTO bp FROM building_profiles_immo WHERE building_id = v_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Für dieses Haus gibt es noch keine Beschreibung', jsonb_build_object('building_id', v_id)); END IF;
    PERFORM immo_api_check('masterdata.write', immo_entity_scope('building', v_id::bigint));
    SELECT * INTO j FROM ai_jobs_immo WHERE id = bp.ai_job_id;
    IF j.id IS NULL OR j.status_code <> 'done' THEN
        RETURN immo_ok(jsonb_build_object('taken', false, 'profile', immo_p9g_profile(v_id)));
    END IF;
    SELECT e.raw_response INTO v_raw FROM ai_extractions_immo e WHERE e.job_id = j.id ORDER BY e.id DESC LIMIT 1;
    IF v_raw IS NULL OR (bp.analysed_at IS NOT NULL AND bp.analysed_at >= j.finished_at) THEN
        RETURN immo_ok(jsonb_build_object('taken', false, 'profile', immo_p9g_profile(v_id)));
    END IF;
    SELECT COALESCE(jsonb_agg(f), '[]'::jsonb) INTO v_manual FROM jsonb_array_elements(COALESCE(bp.facts, '[]'::jsonb)) f WHERE f ->> 'source' = 'manual';
    SELECT v_manual || COALESCE(jsonb_agg(jsonb_build_object('label', btrim(f ->> 'label'), 'value', btrim(f ->> 'value'), 'source', 'ai')), '[]'::jsonb) INTO v_facts
      FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_raw -> 'facts') = 'array' THEN v_raw -> 'facts' ELSE '[]'::jsonb END) f
     WHERE NULLIF(btrim(COALESCE(f ->> 'label', '')), '') IS NOT NULL AND NULLIF(btrim(COALESCE(f ->> 'value', '')), '') IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_manual) m WHERE lower(m ->> 'label') = lower(btrim(f ->> 'label')));
    SELECT COALESCE(jsonb_agg(jsonb_build_object('cost_type_code', r ->> 'cost_type_code', 'key', r ->> 'key', 'text', r ->> 'text', 'reason', r ->> 'reason')), '[]'::jsonb) INTO v_rules
      FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_raw -> 'rules') = 'array' THEN v_raw -> 'rules' ELSE '[]'::jsonb END) r
     WHERE EXISTS (SELECT 1 FROM cost_types_immo ct WHERE ct.code = r ->> 'cost_type_code');
    UPDATE building_profiles_immo
       SET summary = NULLIF(btrim(COALESCE(v_raw ->> 'text', '')), ''), facts = v_facts, alloc_proposal = v_rules,
           open_questions = CASE WHEN jsonb_typeof(v_raw -> 'questions') = 'array' THEN v_raw -> 'questions' ELSE '[]'::jsonb END,
           analysed_at = now(), analysed_hash = md5(COALESCE(description, ''))
     WHERE building_id = v_id;
    RETURN immo_ok(jsonb_build_object('taken', true, 'profile', immo_p9g_profile(v_id)));
END
$$;

-- Verteilvorschlag übernehmen {building_id, cost_type_codes?: [..]}: setzt die Verteilregeln der Abrechnung nach dem Steckbrief, ab dem Tag nach der letzten
-- abgeschlossenen Abrechnung. Eine Regel, die schon früher galt, endet am Vortag und bekommt eine Nachfolgerin; Ausschlüsse einzelner Wohnungen laufen weiter.
-- Gehört das Haus allein zu seinem Abrechnungskreis, gilt die Regel für den Kreis, sonst nur für dieses Haus. Heizkostenanteile, Direktzuordnungen und
-- Vermieterkosten werden nicht automatisch geändert (siehe immo_p9g_profile_plan).
CREATE OR REPLACE FUNCTION immo_api_visual_profile_apply(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id     integer := immo_pj_int(p, 'building_id');
    v_plan   jsonb;
    v_from   date;
    v_grp    integer;
    v_sole   boolean;
    x        jsonb;
    ct       cost_types_immo%ROWTYPE;
    old      alloc_rules_immo%ROWTYPE;
    v_own    boolean;
    v_key    text;
    v_text   text;
    v_note   text := 'Aus der Beschreibung des Hauses übernommen am ' || to_char(CURRENT_DATE, 'DD.MM.YYYY');
    v_scopes jsonb;
    v_rule   integer;
    v_part   integer;
    v_start  date;
    v_n      integer := 0;
BEGIN
    IF v_id IS NULL OR NOT EXISTS (SELECT 1 FROM buildings_immo WHERE id = v_id) THEN PERFORM immo_raise('not_found', 'Haus nicht gefunden', jsonb_build_object('building_id', v_id)); END IF;
    PERFORM immo_api_check('masterdata.write', immo_entity_scope('building', v_id::bigint));
    PERFORM immo_api_check('meter.write', immo_entity_scope('building', v_id::bigint));
    v_plan := immo_p9g_profile_plan(v_id);
    v_from := (v_plan ->> 'from')::date;
    v_grp := (v_plan ->> 'group_id')::integer;
    v_sole := COALESCE((v_plan ->> 'sole')::boolean, false);
    FOR x IN SELECT value FROM jsonb_array_elements(v_plan -> 'rules')
              WHERE value ->> 'state' IN ('new', 'change')
                AND (jsonb_typeof(p -> 'cost_type_codes') IS DISTINCT FROM 'array' OR jsonb_exists(p -> 'cost_type_codes', value ->> 'cost_type_code')) LOOP
        SELECT * INTO ct FROM cost_types_immo WHERE code = x ->> 'cost_type_code';
        v_key := x ->> 'key';
        v_text := (SELECT k ->> 'name' FROM jsonb_array_elements(immo_p9g_alloc_keys()) k WHERE k ->> 'key' = v_key);
        old := NULL;
        SELECT * INTO old FROM alloc_rules_immo WHERE id = (x ->> 'rule_id')::integer;
        v_own := old.id IS NOT NULL AND (old.building_id = v_id OR (old.billing_group_id = v_grp AND v_sole));
        SELECT COALESCE(jsonb_agg(DISTINCT jsonb_build_object('unit_id', sc.unit_id, 'unit_type_code', sc.unit_type_code, 'usage_class_code', sc.usage_class_code, 'contract_id', sc.contract_id,
                                                              'is_included', sc.is_included, 'factor', sc.factor, 'reason', sc.reason)), '[]'::jsonb) INTO v_scopes
          FROM alloc_rule_part_scopes_immo sc JOIN alloc_rule_parts_immo pt ON pt.id = sc.part_id
         WHERE pt.rule_id = old.id AND (sc.valid_to IS NULL OR sc.valid_to >= v_from);
        IF v_own AND old.valid_from >= v_from THEN
            -- die Regel beginnt erst im offenen Zeitraum: an Ort und Stelle umstellen
            DELETE FROM alloc_rule_parts_immo WHERE rule_id = old.id;
            UPDATE alloc_rules_immo SET key_text = v_text, note = v_note WHERE id = old.id;
            v_rule := old.id;
            v_start := old.valid_from;
        ELSE
            IF v_own THEN UPDATE alloc_rules_immo SET valid_to = v_from - 1 WHERE id = old.id; END IF;
            INSERT INTO alloc_rules_immo (billing_group_id, building_id, cost_type_code, name, calc_profile_code, time_basis_code, vacancy_mode_code, cost_principle_code, rounding_scale, key_text, valid_from, valid_to, note)
            VALUES (CASE WHEN v_sole THEN v_grp END, CASE WHEN NOT v_sole THEN v_id END, ct.code, COALESCE(old.name, ct.name), 'legal', COALESCE(old.time_basis_code, ct.default_time_basis_code, 'days'),
                    COALESCE(old.vacancy_mode_code, 'landlord_bears'), old.cost_principle_code, COALESCE(old.rounding_scale, 2), v_text, v_from, CASE WHEN v_own THEN old.valid_to END, v_note)
            RETURNING id INTO v_rule;
            v_start := v_from;
        END IF;
        INSERT INTO alloc_rule_parts_immo (rule_id, sort, part_role_code, share_kind_code, key_type_code, metric_type_code, meter_class_code, tenancy_split_code, time_weighted)
        VALUES (v_rule, 10, 'general', 'remainder', CASE v_key WHEN 'units' THEN 'equal' WHEN 'consumption' THEN 'consumption' ELSE 'metric' END,
                CASE v_key WHEN 'area' THEN 'billing_area' WHEN 'persons' THEN 'persons' END, CASE WHEN v_key = 'consumption' THEN ct.default_meter_class_code END, 'by_days', false)
        RETURNING id INTO v_part;
        IF old.id IS NOT NULL THEN
            INSERT INTO alloc_rule_part_scopes_immo (part_id, unit_id, unit_type_code, usage_class_code, contract_id, is_included, factor, reason, valid_from)
            SELECT v_part, (sc ->> 'unit_id')::integer, sc ->> 'unit_type_code', sc ->> 'usage_class_code', (sc ->> 'contract_id')::integer, (sc ->> 'is_included')::boolean, (sc ->> 'factor')::numeric, sc ->> 'reason', v_start
              FROM jsonb_array_elements(v_scopes) sc;
        ELSE
            -- neue Regel: nicht umlagefähig für eine Nutzungsklasse laut Kostenartenkatalog
            INSERT INTO alloc_rule_part_scopes_immo (part_id, usage_class_code, is_included, factor, reason, valid_from)
            SELECT v_part, c.cls, false, 0, 'Nicht umlagefähig laut Kostenartenkatalog (' || COALESCE(ct.legal_ref, 'BetrKV') || ')', v_start
              FROM (VALUES ('residential', ct.allocable_residential), ('commercial', ct.allocable_commercial)) c(cls, ok)
             WHERE NOT COALESCE(c.ok, true)
               AND EXISTS (SELECT 1 FROM units_immo u JOIN unit_types_immo ut ON ut.code = u.unit_type_code WHERE u.building_id = v_id AND u.valid_to IS NULL AND ut.usage_class_code = c.cls);
        END IF;
        v_n := v_n + 1;
    END LOOP;
    RETURN immo_ok(jsonb_build_object('applied', v_n, 'from', v_from, 'profile', immo_p9g_profile(v_id)));
END
$$;

COMMENT ON FUNCTION immo_p9g_alloc_keys() IS 'Verteilarten der Nebenkosten in Alltagssprache (für den Steckbrief eines Hauses)';
COMMENT ON FUNCTION immo_p9g_profile(integer) IS 'Steckbrief eines Hauses als JSON: Beschreibung, Kurzfassung, Angaben, Verteilvorschlag, Rückfragen, Stand der Auswertung';
COMMENT ON FUNCTION immo_api_visual_profile(jsonb) IS 'Immo-API (getImmoVisualProfile): Steckbrief eines Hauses und ob die KI-Auswertung bereitsteht {building_id}';
COMMENT ON FUNCTION immo_api_visual_profile_save(jsonb) IS 'Immo-API (saveImmoVisualProfile): Beschreibung und Angaben eines Hauses speichern {building_id, description?, facts?}';
COMMENT ON FUNCTION immo_api_visual_profile_analyse(jsonb) IS 'Immo-API (analyseImmoVisualProfile): Beschreibung eines Hauses per KI auswerten lassen (ohne Mieternamen) {building_id}';
COMMENT ON FUNCTION immo_api_visual_profile_take(jsonb) IS 'Immo-API (takeImmoVisualProfile): Ergebnis der Auswertung an das Haus übernehmen; ändert keine Verteilregeln (das macht applyImmoVisualProfile) {building_id}';
COMMENT ON FUNCTION immo_p9g_rule_key(integer) IS 'Verteilart einer bestehenden Verteilregel in Alltagssprache (area, persons, units, consumption, heating_70_30, heating_50_50, direct, other)';
COMMENT ON FUNCTION immo_p9g_rule_current(integer, integer, text, date) IS 'Verteilregel, die für ein Haus und eine Kostenart ab einem Tag gilt (Haus vor Abrechnungskreis vor Grundstück)';
COMMENT ON FUNCTION immo_p9g_profile_plan(integer) IS 'Vergleich des Verteilvorschlags im Steckbrief mit den Verteilregeln der Abrechnung: je Kostenart gleich, neu, ändern oder nicht automatisch übernehmbar';
COMMENT ON FUNCTION immo_api_visual_profile_apply(jsonb) IS 'Immo-API (applyImmoVisualProfile): Verteilvorschlag des Steckbriefs als Verteilregeln der Abrechnung übernehmen, ab dem Tag nach der letzten abgeschlossenen Abrechnung {building_id, cost_type_codes?}';
