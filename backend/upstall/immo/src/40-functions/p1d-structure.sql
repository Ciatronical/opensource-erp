-- ============================================================================
-- Paket 1d (Kürzel s3): Haus anlegen vollständig (immo_setup_building) und nachträgliche Strukturänderungen (immo_change_*)
--
--   immo_setup_building(p_payload jsonb)   Assistent "Haus anlegen" in EINEM Aufruf: Eigentümer, Grundstück (Eigentum oder gepachtet), Häuser,
--                                          Einheiten mit Kennzahlen, Heizung/Warmwasser, Medien und Zählerbaum (Vorlagenmuster oder frei),
--                                          Abrechnungskreise, Kostenarten mit Verteilregeln, Lieferverträge (Kopfdaten), Mietverträge,
--                                          Vorauszahlungen, Bankverbindungen, Anfangsstände, Pflichtenkalender; dry_run und wiederholbar.
--   immo_setup_building(p_draft_id int)    Übernahme eines Assistentenentwurfs (ruft die jsonb-Fassung)
--   immo_change_*(p_payload jsonb)         Strukturänderungen zum Stichtag (alte Zeilen schliessen, neue öffnen, nichts löschen), mit dry_run,
--                                          Prüfung gegen festgeschriebene Abrechnungen (IMMO_LOCKED) und Protokoll in structure_changes_immo.
--
-- Grundsätze: keine Rechtswerte im Code (alles aus immo_legal_param bzw. den Katalogen), fehlende Angaben werden Klärungspunkte (A20) statt
-- Annahmen; ausdrücklich übergebene "assumptions" werden als Klärungspunkt MIT getroffener Annahme geführt. Alle Funktionen sind plpgsql
-- und binden spät (Dateireihenfolge: diese Datei steht vor p9-merge.sql).
-- ============================================================================

-- ---------------------------------------------------------------------------
-- A  Hilfen: Eingabe lesen, Ergebnis-Sammler (acc), Klärungspunkte
-- ---------------------------------------------------------------------------

-- Text aus zwei möglichen Schlüsseln (Alias), leer gilt als nicht angegeben
CREATE OR REPLACE FUNCTION immo_s3_txt(p jsonb, k1 text, k2 text DEFAULT NULL) RETURNS text LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN RETURN NULL; END IF;
    RETURN NULLIF(btrim(COALESCE(CASE WHEN jsonb_typeof(p -> k1) IN ('string', 'number', 'boolean') THEN p ->> k1 END,
                                 CASE WHEN k2 IS NOT NULL AND jsonb_typeof(p -> k2) IN ('string', 'number', 'boolean') THEN p ->> k2 END)), '');
END
$$;

-- Objekt aus zwei möglichen Schlüsseln; kein Objekt ergibt NULL
CREATE OR REPLACE FUNCTION immo_s3_obj(p jsonb, k1 text, k2 text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN RETURN NULL; END IF;
    IF jsonb_typeof(p -> k1) = 'object' THEN RETURN p -> k1; END IF;
    IF k2 IS NOT NULL AND jsonb_typeof(p -> k2) = 'object' THEN RETURN p -> k2; END IF;
    RETURN NULL;
END
$$;

-- Liste aus einem Schlüssel; kein Array ergibt eine leere Liste (ein Objekt wird zur Liste mit einem Eintrag)
CREATE OR REPLACE FUNCTION immo_s3_arr(p jsonb, k1 text, k2 text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v jsonb;
BEGIN
    IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN RETURN '[]'::jsonb; END IF;
    v := COALESCE(p -> k1, CASE WHEN k2 IS NOT NULL THEN p -> k2 END);
    IF v IS NULL OR jsonb_typeof(v) = 'null' THEN RETURN '[]'::jsonb; END IF;
    IF jsonb_typeof(v) = 'array' THEN RETURN v; END IF;
    RETURN jsonb_build_array(v);
END
$$;

-- Zahl aus der Nutzlast (fehlerhafter Typ ergibt IMMO_PARAM)
CREATE OR REPLACE FUNCTION immo_s3_num(p jsonb, k1 text, k2 text DEFAULT NULL) RETURNS numeric LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v numeric;
BEGIN
    IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN RETURN NULL; END IF;
    v := immo_p1_num(p, k1);
    IF v IS NULL AND k2 IS NOT NULL THEN v := immo_p1_num(p, k2); END IF;
    RETURN v;
END
$$;

-- Datum aus der Nutzlast, mit Rückfall
CREATE OR REPLACE FUNCTION immo_s3_date(p jsonb, k text, p_default date DEFAULT NULL) RETURNS date LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN RETURN p_default; END IF;
    RETURN COALESCE(immo_pj_date(p, k), p_default);
END
$$;

-- Ganze Zahl aus der Nutzlast
CREATE OR REPLACE FUNCTION immo_s3_int(p jsonb, k1 text, k2 text DEFAULT NULL) RETURNS integer LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v integer;
BEGIN
    IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN RETURN NULL; END IF;
    v := immo_pj_int(p, k1);
    IF v IS NULL AND k2 IS NOT NULL THEN v := immo_pj_int(p, k2); END IF;
    RETURN v;
END
$$;

-- Ergebnis-Sammler (Zähler, Kennungen, Befunde, Klärungspunkte, Hinweise, Aufgaben)
CREATE OR REPLACE FUNCTION immo_s3_acc_new() RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    RETURN jsonb_build_object('created', '{}'::jsonb, 'existing', '{}'::jsonb, 'ids', '{}'::jsonb, 'findings', '[]'::jsonb, 'clarifications', '[]'::jsonb,
                              'warnings', '[]'::jsonb, 'steps', '{}'::jsonb, 'derived', '[]'::jsonb, 'tasks', '[]'::jsonb);
END
$$;

-- Zähler erhöhen: neu angelegt oder schon vorhanden (Wiederholung)
CREATE OR REPLACE FUNCTION immo_s3_cnt(p_acc jsonb, p_kind text, p_new boolean, p_n integer DEFAULT 1) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v_grp text := CASE WHEN p_new THEN 'created' ELSE 'existing' END;
BEGIN
    RETURN jsonb_set(p_acc, ARRAY[v_grp, p_kind], to_jsonb(COALESCE((p_acc #>> ARRAY[v_grp, p_kind])::integer, 0) + p_n), true);
END
$$;

-- Kennung merken: ids.<gruppe>.<schlüssel> = id
CREATE OR REPLACE FUNCTION immo_s3_setid(p_acc jsonb, p_grp text, p_key text, p_id bigint) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF p_key IS NULL THEN RETURN p_acc; END IF;
    RETURN jsonb_set(p_acc, ARRAY['ids', p_grp], COALESCE(p_acc #> ARRAY['ids', p_grp], '{}'::jsonb) || jsonb_build_object(p_key, p_id), true);
END
$$;

CREATE OR REPLACE FUNCTION immo_s3_getid(p_acc jsonb, p_grp text, p_key text) RETURNS bigint LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF p_key IS NULL THEN RETURN NULL; END IF;
    RETURN (p_acc #>> ARRAY['ids', p_grp, p_key])::bigint;
END
$$;

-- Eintrag an eine Liste des Sammlers hängen
CREATE OR REPLACE FUNCTION immo_s3_push(p_acc jsonb, p_list text, p_item jsonb) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    RETURN jsonb_set(p_acc, ARRAY[p_list], COALESCE(p_acc -> p_list, '[]'::jsonb) || jsonb_build_array(p_item), true);
END
$$;

-- Hinweis (Warnung ohne Rechtsbezug)
CREATE OR REPLACE FUNCTION immo_s3_warn(p_acc jsonb, p_code text, p_text text, p_params jsonb DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    RETURN immo_s3_push(p_acc, 'warnings', jsonb_strip_nulls(jsonb_build_object('code', p_code, 'text', p_text, 'params', p_params)));
END
$$;

-- Befund mit Schwere (blocking, warning, info), Rechtsgrundlage und Folge
CREATE OR REPLACE FUNCTION immo_s3_find(p_acc jsonb, p_sev text, p_code text, p_text text, p_legal text DEFAULT NULL, p_consequence text DEFAULT NULL, p_params jsonb DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    RETURN immo_s3_push(p_acc, 'findings', jsonb_strip_nulls(jsonb_build_object('severity', p_sev, 'code', p_code, 'text', p_text, 'legal_ref', p_legal,
                                                                                 'consequence', p_consequence, 'params', p_params)));
END
$$;

-- Aufgabe (Stichtagsablesung, Vertrag prüfen ...)
CREATE OR REPLACE FUNCTION immo_s3_task(p_acc jsonb, p_type text, p_text text, p_params jsonb DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    RETURN immo_s3_push(p_acc, 'tasks', jsonb_strip_nulls(jsonb_build_object('type', p_type, 'text', p_text) || COALESCE(p_params, '{}'::jsonb)));
END
$$;

-- Schritt als umgesetzt zählen (für steps_not_applied der Entwurfsübernahme)
CREATE OR REPLACE FUNCTION immo_s3_step(p_acc jsonb, p_step text, p_n integer DEFAULT 1) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    RETURN jsonb_set(p_acc, ARRAY['steps', p_step], to_jsonb(COALESCE((p_acc #>> ARRAY['steps', p_step])::integer, 0) + p_n), true);
END
$$;

-- Ausdrücklich übergebene Annahme zu einem Thema (und optional einem Gegenstand) aus ctx.assumptions; NULL, wenn keine übergeben wurde.
-- Eintrag: "topic" (Text) oder {"topic_code": ..., "about": ..., "text": ..., "value": ...}
CREATE OR REPLACE FUNCTION immo_s3_assumption(p_ctx jsonb, p_topic text, p_about text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE e jsonb;
BEGIN
    IF jsonb_typeof(p_ctx -> 'assumptions') <> 'array' THEN RETURN NULL; END IF;
    FOR e IN SELECT value FROM jsonb_array_elements(p_ctx -> 'assumptions') LOOP
        IF jsonb_typeof(e) = 'string' THEN
            IF (e #>> '{}') = p_topic THEN RETURN '{}'::jsonb; END IF;
        ELSIF jsonb_typeof(e) = 'object' AND COALESCE(e ->> 'topic_code', e ->> 'topic') = p_topic
              AND (e ->> 'about' IS NULL OR e ->> 'about' = p_about) THEN
            RETURN e;
        END IF;
    END LOOP;
    RETURN NULL;
END
$$;

-- Klärungspunkt (A20) für eine fehlende Angabe. Mit ausdrücklicher Annahme: Punkt mit getroffener Annahme und ohne Sperre; sonst Frage
-- mit der Sperre des Themas. Liefert den Sammler zurück; die Annahme steht unter acc.last_assumption (oder NULL).
CREATE OR REPLACE FUNCTION immo_s3_clar(p_acc jsonb, p_ctx jsonb, p_topic text, p_entity_type text, p_entity_id bigint, p_about text, p_question text,
                                        p_choices jsonb DEFAULT NULL, p_blocks boolean DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_as   jsonb := immo_s3_assumption(p_ctx, p_topic, p_about);
    v_id   bigint;
    t      clarification_topics_immo%ROWTYPE;
    v_pl   jsonb;
    v_type text;
BEGIN
    SELECT * INTO t FROM clarification_topics_immo WHERE code = p_topic;
    IF NOT FOUND THEN p_topic := 'other'; SELECT * INTO t FROM clarification_topics_immo WHERE code = 'other'; END IF;
    v_type := COALESCE(t.default_answer_type_code, 'text');
    IF v_type IN ('choice', 'multi_choice') AND (p_choices IS NULL OR jsonb_typeof(p_choices) <> 'array' OR jsonb_array_length(p_choices) = 0) THEN v_type := 'text'; END IF;
    v_pl := jsonb_build_object('topic_code', p_topic, 'question', p_question, 'origin_code', 'setup',
                               'dedupe_key', 'setup:' || COALESCE(p_ctx ->> 'tag', '') || ':' || p_topic || ':' || COALESCE(p_about, ''),
                               'answer_type_code', v_type, 'owner_id', NULLIF(p_ctx ->> 'owner_id', '')::integer);
    IF p_entity_type IS NOT NULL AND p_entity_id IS NOT NULL THEN v_pl := v_pl || jsonb_build_object('entity_type', p_entity_type, 'entity_id', p_entity_id); END IF;
    IF v_type IN ('choice', 'multi_choice') THEN v_pl := v_pl || jsonb_build_object('choices', p_choices); END IF;
    IF v_as IS NOT NULL THEN
        v_pl := v_pl || jsonb_build_object('blocks_finalize', false, 'assumption_text', COALESCE(v_as ->> 'text', 'Annahme laut Vorgabe: ' || COALESCE(v_as ->> 'value', 'Vorschlag des Systems')));
    ELSIF p_blocks IS NOT NULL THEN
        v_pl := v_pl || jsonb_build_object('blocks_finalize', p_blocks);
    END IF;
    v_id := immo_clarification_create(v_pl);
    RETURN jsonb_set(immo_s3_push(p_acc, 'clarifications', jsonb_build_object('id', v_id, 'topic_code', p_topic, 'about', p_about, 'question', p_question,
                                                                              'assumed', v_as IS NOT NULL, 'blocks_finalize', v_as IS NULL AND COALESCE(p_blocks, t.blocks_finalize, false))),
                     '{last_assumption}', COALESCE(v_as, 'null'::jsonb), true);
END
$$;

-- Liest die zuletzt getroffene Annahme aus dem Sammler (nach immo_s3_clar)
CREATE OR REPLACE FUNCTION immo_s3_last_assumption(p_acc jsonb) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF p_acc -> 'last_assumption' IS NULL OR jsonb_typeof(p_acc -> 'last_assumption') = 'null' THEN RETURN NULL; END IF;
    RETURN p_acc -> 'last_assumption';
END
$$;

-- Einheit über Bezeichner auflösen: in diesem Aufruf angelegt (ref, Nummer, Name) oder vorhandene Nummer (Zahl)
CREATE OR REPLACE FUNCTION immo_s3_unit_id(p_acc jsonb, p_ref jsonb) RETURNS integer LANGUAGE plpgsql STABLE AS $$
DECLARE v_t text;
BEGIN
    IF p_ref IS NULL OR jsonb_typeof(p_ref) = 'null' THEN RETURN NULL; END IF;
    v_t := btrim(p_ref #>> '{}');
    IF v_t IS NULL OR v_t = '' THEN RETURN NULL; END IF;
    IF p_acc #>> ARRAY['ids', 'units', v_t] IS NOT NULL THEN RETURN (p_acc #>> ARRAY['ids', 'units', v_t])::integer; END IF;
    IF v_t ~ '^[0-9]{1,9}$' AND EXISTS (SELECT 1 FROM units_immo WHERE id = v_t::integer) THEN RETURN v_t::integer; END IF;
    RETURN NULL;
END
$$;

COMMENT ON FUNCTION immo_s3_txt(jsonb, text, text) IS 'Haus anlegen: liest einen Text aus der Nutzlast (zwei mögliche Schlüssel), leer gilt als nicht angegeben';
COMMENT ON FUNCTION immo_s3_obj(jsonb, text, text) IS 'Haus anlegen: liest ein Objekt aus der Nutzlast (zwei mögliche Schlüssel)';
COMMENT ON FUNCTION immo_s3_arr(jsonb, text, text) IS 'Haus anlegen: liest eine Liste aus der Nutzlast; ein einzelnes Objekt wird zur Liste mit einem Eintrag';
COMMENT ON FUNCTION immo_s3_num(jsonb, text, text) IS 'Haus anlegen: liest eine Zahl aus der Nutzlast; falscher Typ ergibt IMMO_PARAM';
COMMENT ON FUNCTION immo_s3_date(jsonb, text, date) IS 'Haus anlegen: liest ein Datum aus der Nutzlast mit Rückfall';
COMMENT ON FUNCTION immo_s3_int(jsonb, text, text) IS 'Haus anlegen: liest eine ganze Zahl aus der Nutzlast';
COMMENT ON FUNCTION immo_s3_acc_new() IS 'Haus anlegen: leerer Ergebnis-Sammler (Zähler neu und vorhanden, Kennungen, Befunde, Klärungspunkte, Hinweise, Aufgaben)';
COMMENT ON FUNCTION immo_s3_cnt(jsonb, text, boolean, integer) IS 'Haus anlegen: zählt eine angelegte oder bereits vorhandene Zeile einer Art im Sammler';
COMMENT ON FUNCTION immo_s3_setid(jsonb, text, text, bigint) IS 'Haus anlegen: merkt die Kennung einer Zeile unter Gruppe und Schlüssel im Sammler';
COMMENT ON FUNCTION immo_s3_getid(jsonb, text, text) IS 'Haus anlegen: liest eine gemerkte Kennung aus dem Sammler';
COMMENT ON FUNCTION immo_s3_push(jsonb, text, jsonb) IS 'Haus anlegen: hängt einen Eintrag an eine Liste des Sammlers';
COMMENT ON FUNCTION immo_s3_warn(jsonb, text, text, jsonb) IS 'Haus anlegen: fügt dem Sammler einen Hinweis hinzu';
COMMENT ON FUNCTION immo_s3_find(jsonb, text, text, text, text, text, jsonb) IS 'Haus anlegen: fügt dem Sammler einen Befund mit Schwere, Rechtsgrundlage und Folge hinzu';
COMMENT ON FUNCTION immo_s3_task(jsonb, text, text, jsonb) IS 'Haus anlegen: fügt dem Sammler eine Aufgabe hinzu (z. B. Stichtagsablesung)';
COMMENT ON FUNCTION immo_s3_step(jsonb, text, integer) IS 'Haus anlegen: zählt einen umgesetzten Assistentenschritt';
COMMENT ON FUNCTION immo_s3_assumption(jsonb, text, text) IS 'Haus anlegen: liefert die ausdrücklich übergebene Annahme zu einem Klärungsthema oder NULL';
COMMENT ON FUNCTION immo_s3_clar(jsonb, jsonb, text, text, bigint, text, text, jsonb, boolean) IS 'Haus anlegen: legt einen Klärungspunkt für eine fehlende Angabe an (bei ausdrücklicher Annahme ohne Sperre und mit Annahmetext), dublettenfrei';
COMMENT ON FUNCTION immo_s3_last_assumption(jsonb) IS 'Haus anlegen: die beim letzten Klärungspunkt getroffene Annahme oder NULL';
COMMENT ON FUNCTION immo_s3_unit_id(jsonb, jsonb) IS 'Haus anlegen: löst einen Einheitenbezeichner (Verweis dieses Aufrufs, Nummer oder Name, oder vorhandene Nummer) auf';

-- ---------------------------------------------------------------------------
-- B  Personen, Eigentümer, Bankverbindungen, Kennzahlen
-- ---------------------------------------------------------------------------

-- Person über party_id verwenden oder (Name) neu anlegen; p_lookup sucht vorher eine gleichnamige gültige Person. Ergebnis in acc.last_id (NULL ohne Angaben)
CREATE OR REPLACE FUNCTION immo_s3_party(p_acc jsonb, p_ctx jsonb, p_spec jsonb, p_default_type text DEFAULT 'natural_person', p_lookup boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_id    integer := immo_s3_int(p_spec, 'party_id');
    v_last  text := immo_s3_txt(p_spec, 'last_name');
    v_first text := immo_s3_txt(p_spec, 'first_name');
    v_name  text;
    v_type  text;
    v_from  date := COALESCE((p_ctx ->> 'effective_from')::date, CURRENT_DATE);
BEGIN
    IF v_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM parties_immo WHERE id = v_id) THEN PERFORM immo_raise('not_found', 'Person nicht gefunden', jsonb_build_object('party_id', v_id)); END IF;
        RETURN jsonb_set(immo_s3_cnt(p_acc, 'parties', false), '{last_id}', to_jsonb(v_id), true);
    END IF;
    v_name := COALESCE(immo_s3_txt(p_spec, 'name'), NULLIF(btrim(COALESCE(v_first, '') || ' ' || COALESCE(v_last, '')), ''));
    IF v_name IS NULL THEN RETURN jsonb_set(p_acc, '{last_id}', 'null'::jsonb, true); END IF;
    v_type := COALESCE(immo_s3_txt(p_spec, 'party_type_code'), CASE WHEN v_last IS NOT NULL THEN 'natural_person' ELSE p_default_type END);
    IF NOT EXISTS (SELECT 1 FROM party_types_immo WHERE code = v_type) THEN PERFORM immo_raise('param', 'Unbekannte Personenart', jsonb_build_object('party_type_code', v_type)); END IF;
    IF p_lookup THEN
        SELECT n.party_id INTO v_id FROM party_names_immo n JOIN parties_immo pt ON pt.id = n.party_id
         WHERE n.name = v_name AND n.valid_to IS NULL AND pt.party_type_code = v_type AND pt.anonymized_on IS NULL ORDER BY n.id LIMIT 1;
        IF v_id IS NOT NULL THEN RETURN jsonb_set(immo_s3_cnt(p_acc, 'parties', false), '{last_id}', to_jsonb(v_id), true); END IF;
    END IF;
    INSERT INTO parties_immo (party_type_code) VALUES (v_type) RETURNING id INTO v_id;
    INSERT INTO party_names_immo (party_id, name, last_name, first_name, valid_from) VALUES (v_id, v_name, v_last, v_first, v_from);
    RETURN jsonb_set(immo_s3_cnt(p_acc, 'parties', true), '{last_id}', to_jsonb(v_id), true);
END
$$;

-- Eigentümer: vorhanden (owner_id, code, Person) oder neu; Sichtbarkeit wie im Assistenten. Ergebnis in acc.last_id (NULL ohne Angabe)
CREATE OR REPLACE FUNCTION immo_s3_owner(p_acc jsonb, p_ctx jsonb, p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    o       jsonb := immo_s3_obj(p, 'owner');
    v_id    integer := COALESCE(immo_s3_int(p, 'owner_id'), immo_s3_int(o, 'owner_id', 'id'));
    v_code  text := immo_s3_txt(o, 'code');
    v_party integer;
    v_acc   jsonb := p_acc;
    v_from  date := COALESCE((p_ctx ->> 'effective_from')::date, CURRENT_DATE);
    v_short text;
    v_new   boolean := false;
BEGIN
    IF v_id IS NULL AND o IS NOT NULL THEN
        IF v_code IS NOT NULL THEN SELECT id INTO v_id FROM owners_immo WHERE code = v_code ORDER BY id LIMIT 1; END IF;
        IF v_id IS NULL AND immo_s3_int(o, 'party_id') IS NOT NULL THEN SELECT id INTO v_id FROM owners_immo WHERE party_id = immo_s3_int(o, 'party_id') ORDER BY id LIMIT 1; END IF;
        IF v_id IS NULL AND immo_s3_txt(o, 'short_name', 'name') IS NOT NULL THEN
            SELECT id INTO v_id FROM owners_immo WHERE short_name = immo_s3_txt(o, 'short_name', 'name') AND (v_code IS NULL OR code IS NOT DISTINCT FROM v_code) ORDER BY id LIMIT 1;
        END IF;
        IF v_id IS NULL THEN
            v_acc := immo_s3_party(v_acc, p_ctx, o, 'company', false);
            v_party := (v_acc ->> 'last_id')::integer;
            IF v_party IS NULL THEN PERFORM immo_raise('param', 'Der Eigentümer braucht eine Person (party_id) oder einen Namen', jsonb_build_object('field', 'owner')); END IF;
            v_short := COALESCE(immo_s3_txt(o, 'short_name'), immo_s3_txt(o, 'name'), (SELECT n.name FROM party_names_immo n WHERE n.party_id = v_party ORDER BY n.id LIMIT 1));
            INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from)
            VALUES (v_party, v_code, v_short, COALESCE(immo_s3_txt(o, 'management_type_code'), 'own'), v_from) RETURNING id INTO v_id;
            v_new := true;
        END IF;
    END IF;
    IF v_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM owners_immo WHERE id = v_id) THEN PERFORM immo_raise('not_found', 'Eigentümer nicht gefunden', jsonb_build_object('owner_id', v_id)); END IF;
        IF NOT immo_owner_visible(v_id, immo_current_employee()) THEN PERFORM immo_raise('forbidden', 'Keine Berechtigung für diesen Eigentümer', jsonb_build_object('owner_id', v_id)); END IF;
        v_acc := immo_s3_cnt(v_acc, 'owners', v_new);
        v_acc := immo_s3_setid(v_acc, 'owner', 'id', v_id);
    END IF;
    RETURN jsonb_set(v_acc, '{last_id}', COALESCE(to_jsonb(v_id), 'null'::jsonb), true);
END
$$;

-- IBAN formal prüfen: Länge 15 bis 34, Länderkennung, Ziffern und Buchstaben, Prüfziffer nach ISO 7064 (Rest 1 bei Division durch 97)
CREATE OR REPLACE FUNCTION immo_s3_iban_ok(p_iban text) RETURNS boolean LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_i text := upper(regexp_replace(COALESCE(p_iban, ''), '\s', '', 'g'));
    v_r text; v_num text := ''; v_c text; v_mod integer := 0; n integer;
BEGIN
    IF v_i !~ '^[A-Z]{2}[0-9]{2}[A-Z0-9]{11,30}$' THEN RETURN false; END IF;
    v_r := substr(v_i, 5) || substr(v_i, 1, 4);
    FOR n IN 1..length(v_r) LOOP
        v_c := substr(v_r, n, 1);
        v_num := CASE WHEN v_c ~ '[0-9]' THEN v_c ELSE (ascii(v_c) - 55)::text END;
        v_mod := (v_mod::bigint * (CASE WHEN length(v_num) = 2 THEN 100 ELSE 10 END) + v_num::integer) % 97;
    END LOOP;
    RETURN v_mod = 1;
END
$$;
COMMENT ON FUNCTION immo_s3_iban_ok(text) IS 'Haus anlegen: formale IBAN-Prüfung (Länge, Form, Prüfziffer nach ISO 7064); eine ungültige IBAN wird nicht abgelehnt, sondern als Hinweis iban_invalid gemeldet';

-- Bankverbindungen des Eigentümers je Zweck: {purpose_code, bank_account_id (Konto des ERP) und/oder iban (Verwaltung der Person)}
CREATE OR REPLACE FUNCTION immo_s3_bank(p_acc jsonb, p_ctx jsonb, p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc   jsonb := p_acc;
    v_owner integer := (p_ctx ->> 'owner_id')::integer;
    v_party integer;
    e       jsonb;
    v_pur   text;
    v_ba    integer;
    v_pba   integer;
    v_iban  text;
    v_from  date := COALESCE((p_ctx ->> 'effective_from')::date, CURRENT_DATE);
    v_id    integer;
BEGIN
    IF jsonb_typeof(p -> 'bank_accounts') IS DISTINCT FROM 'array' THEN RETURN v_acc; END IF;
    IF v_owner IS NULL THEN RETURN immo_s3_warn(v_acc, 'bank_without_owner', 'Bankverbindungen ohne Eigentümer werden nicht angelegt'); END IF;
    SELECT party_id INTO v_party FROM owners_immo WHERE id = v_owner;
    FOR e IN SELECT value FROM jsonb_array_elements(p -> 'bank_accounts') LOOP
        IF jsonb_typeof(e) <> 'object' THEN CONTINUE; END IF;
        v_pur := COALESCE(immo_s3_txt(e, 'purpose_code'), 'general');
        IF NOT EXISTS (SELECT 1 FROM bank_account_purposes_immo WHERE code = v_pur) THEN PERFORM immo_raise('param', 'Unbekannter Zweck der Bankverbindung', jsonb_build_object('purpose_code', v_pur)); END IF;
        v_ba := immo_s3_int(e, 'bank_account_id');
        v_iban := replace(immo_s3_txt(e, 'iban'), ' ', '');
        v_pba := immo_s3_int(e, 'party_bank_account_id');
        IF v_iban IS NOT NULL AND NOT immo_s3_iban_ok(v_iban) THEN
            v_acc := immo_s3_warn(v_acc, 'iban_invalid', 'Die IBAN der Bankverbindung hat keine gültige Länge, Form oder Prüfziffer; bitte prüfen (sie erscheint auf Rechnungen und Überweisungsträgern)', jsonb_build_object('purpose_code', v_pur));
        END IF;
        IF v_pba IS NULL AND v_iban IS NOT NULL THEN
            SELECT id INTO v_pba FROM party_bank_accounts_immo WHERE party_id = v_party AND iban = v_iban AND purpose_code = v_pur ORDER BY id LIMIT 1;
            IF v_pba IS NULL THEN
                INSERT INTO party_bank_accounts_immo (party_id, iban, bic, bank_name, account_holder, purpose_code, erp_bank_account_id, valid_from)
                VALUES (v_party, v_iban, immo_s3_txt(e, 'bic'), immo_s3_txt(e, 'bank_name'), immo_s3_txt(e, 'account_holder'), v_pur, v_ba, v_from) RETURNING id INTO v_pba;
                v_acc := immo_s3_cnt(v_acc, 'party_bank_accounts', true);
            ELSE
                v_acc := immo_s3_cnt(v_acc, 'party_bank_accounts', false);
            END IF;
        END IF;
        IF v_ba IS NOT NULL THEN
            SELECT id INTO v_id FROM ledger_bank_accounts_immo WHERE owner_id = v_owner AND purpose_code = v_pur AND bank_account_id = v_ba AND valid_to IS NULL ORDER BY id LIMIT 1;
            IF v_id IS NULL THEN
                INSERT INTO ledger_bank_accounts_immo (owner_id, purpose_code, bank_account_id, party_bank_account_id, is_default, use_for_matching, valid_from)
                VALUES (v_owner, v_pur, v_ba, v_pba, COALESCE(immo_pj_bool(e, 'is_default', false), false), immo_pj_bool(e, 'use_for_matching', true), v_from) RETURNING id INTO v_id;
                v_acc := immo_s3_cnt(v_acc, 'ledger_bank_accounts', true);
            ELSE
                v_acc := immo_s3_cnt(v_acc, 'ledger_bank_accounts', false);
            END IF;
        ELSIF v_pba IS NOT NULL THEN
            v_acc := immo_s3_warn(v_acc, 'bank_no_ledger_account', 'Die Bankverbindung ist erfasst, aber nicht mit einem Konto des Hauptbuchs verknüpft (bank_account_id fehlt)', jsonb_build_object('purpose_code', v_pur));
        END IF;
    END LOOP;
    RETURN immo_s3_step(v_acc, 'bank_accounts');
END
$$;

-- Kennzahlen einer Ebene (unit_id, building_id oder plot_id) aus {kennzahlart: Wert}; vorhandene, am Stichtag gültige Werte bleiben (abweichende werden gemeldet)
CREATE OR REPLACE FUNCTION immo_s3_metrics(p_acc jsonb, p_scope text, p_scope_id integer, p_metrics jsonb, p_from date, p_ref text, p_count_key text DEFAULT 'unit_metrics') RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc jsonb := p_acc;
    mt    record;
    v_val numeric;
    v_old numeric;
    v_ok  boolean;
BEGIN
    IF p_metrics IS NULL OR jsonb_typeof(p_metrics) <> 'object' THEN RETURN v_acc; END IF;
    FOR mt IN SELECT code, measure_unit_code, allowed_on_plot, allowed_on_building, allowed_on_unit FROM metric_types_immo ORDER BY sort, code LOOP
        IF jsonb_typeof(p_metrics -> mt.code) IS DISTINCT FROM 'number' THEN CONTINUE; END IF;
        v_val := (p_metrics ->> mt.code)::numeric;
        v_ok := CASE p_scope WHEN 'unit_id' THEN mt.allowed_on_unit WHEN 'building_id' THEN mt.allowed_on_building ELSE mt.allowed_on_plot END;
        IF NOT COALESCE(v_ok, false) THEN
            v_acc := immo_s3_warn(v_acc, 'metric_not_allowed', 'Diese Kennzahl ist auf dieser Ebene nicht vorgesehen und wurde nicht angelegt', jsonb_build_object('metric_type_code', mt.code, 'scope', p_scope));
            CONTINUE;
        END IF;
        EXECUTE format('SELECT value FROM unit_metrics_immo WHERE %I = $1 AND metric_type_code = $2 AND valid_from <= $3 AND (valid_to IS NULL OR valid_to >= $3) ORDER BY valid_from DESC, id DESC LIMIT 1', p_scope)
           INTO v_old USING p_scope_id, mt.code, p_from;
        IF v_old IS NULL THEN
            EXECUTE format('INSERT INTO unit_metrics_immo (metric_type_code, %I, value, measure_unit_code, source_code, source_ref, valid_from) VALUES ($1, $2, $3, $4, ''manual'', $5, $6)', p_scope)
               USING mt.code, p_scope_id, v_val, mt.measure_unit_code, p_ref, p_from;
            v_acc := immo_s3_cnt(v_acc, p_count_key, true);
        ELSE
            v_acc := immo_s3_cnt(v_acc, p_count_key, false);
            IF v_old <> v_val THEN
                v_acc := immo_s3_warn(v_acc, 'metric_differs', 'Die Kennzahl ist bereits mit anderem Wert erfasst und wurde nicht überschrieben (Änderung zum Stichtag über die Strukturänderung)',
                                      jsonb_build_object('metric_type_code', mt.code, 'scope', p_scope, 'scope_id', p_scope_id, 'old', v_old, 'new', v_val));
            END IF;
        END IF;
    END LOOP;
    RETURN v_acc;
END
$$;

COMMENT ON FUNCTION immo_s3_party(jsonb, jsonb, jsonb, text, boolean) IS 'Haus anlegen: verwendet eine Person (party_id) oder legt sie mit Namen an; Kennung in acc.last_id';
COMMENT ON FUNCTION immo_s3_owner(jsonb, jsonb, jsonb) IS 'Haus anlegen: Eigentümer über owner_id, Code, Person oder Name suchen oder neu anlegen; prüft die Sichtbarkeit; Kennung in acc.last_id';
COMMENT ON FUNCTION immo_s3_bank(jsonb, jsonb, jsonb) IS 'Haus anlegen: Bankverbindungen des Eigentümers je Zweck (Konto des Hauptbuchs und/oder IBAN der Person), wiederholbar';
COMMENT ON FUNCTION immo_s3_metrics(jsonb, text, integer, jsonb, date, text, text) IS 'Haus anlegen: legt Kennzahlen einer Ebene an; vorhandene Werte bleiben, Abweichungen werden gemeldet';

-- ---------------------------------------------------------------------------
-- C  Grundstück (Eigentum oder gepachtet), Haus, Abrechnungskreis, Einheiten, Mietverträge
-- ---------------------------------------------------------------------------

-- Pachtvertrag eingehend (Grundstück gehört einem Dritten): Vertrag mit Verpächter, Gegenstand Grundstück und Pachtzins; fehlende Angaben werden Klärungspunkte
CREATE OR REPLACE FUNCTION immo_s3_land_lease(p_acc jsonb, p_ctx jsonb, p_plot_id integer, pl jsonb, p_leasehold boolean) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc    jsonb := p_acc;
    ll       jsonb := COALESCE(immo_s3_obj(pl, 'land_lease', 'lease'), '{}'::jsonb);
    v_owner  integer := (p_ctx ->> 'owner_id')::integer;
    v_oparty integer;
    v_type   text := COALESCE(immo_s3_txt(ll, 'contract_type_code'), CASE WHEN p_leasehold THEN 'ground_lease_in' ELSE 'land_lease_in' END);
    v_no     text;
    v_cid    integer;
    v_from   date := COALESCE(immo_s3_date(ll, 'valid_from'), (p_ctx ->> 'effective_from')::date, CURRENT_DATE);
    v_lessor integer;
    v_amount numeric := immo_s3_num(ll, 'rent', 'amount');
    v_parties jsonb;
    v_items  jsonb := '[]'::jsonb;
    v_res    jsonb;
    v_new    boolean;
BEGIN
    IF v_owner IS NULL THEN
        RETURN immo_s3_warn(v_acc, 'land_lease_without_owner', 'Ein gepachtetes Grundstück braucht den Eigentümer des Hauses als Pächter; der Pachtvertrag wurde nicht angelegt');
    END IF;
    SELECT party_id INTO v_oparty FROM owners_immo WHERE id = v_owner;
    v_no := COALESCE(immo_s3_txt(ll, 'contract_no'), 'PACHT-' || COALESCE((SELECT code FROM plots_immo WHERE id = p_plot_id), p_plot_id::text));
    SELECT id INTO v_cid FROM contracts_immo WHERE contract_no = v_no AND contract_type_code IN ('land_lease_in', 'ground_lease_in') ORDER BY id LIMIT 1;
    v_new := v_cid IS NULL;
    v_acc := immo_s3_party(v_acc, p_ctx, COALESCE(immo_s3_obj(ll, 'lessor'), '{}'::jsonb), 'company', true);
    v_lessor := (v_acc ->> 'last_id')::integer;
    v_parties := jsonb_build_array(jsonb_build_object('party_id', v_oparty, 'role_type_code', 'lessee', 'is_primary', true, 'valid_from', v_from));
    IF v_lessor IS NOT NULL THEN
        v_parties := v_parties || jsonb_build_array(jsonb_build_object('party_id', v_lessor, 'role_type_code', 'lessor', 'valid_from', v_from));
    ELSE
        v_acc := immo_s3_clar(v_acc, p_ctx, 'contract_missing', 'plot', p_plot_id, 'plot:' || p_plot_id || ':lessor', 'Verpächter des Grundstücks fehlt (Pachtvertrag eingehend)');
    END IF;
    IF v_amount IS NOT NULL THEN
        v_items := jsonb_build_array(jsonb_build_object('item_type_code', 'land_lease_rent', 'position_no', 1, 'amount', v_amount, 'interval_code', COALESCE(immo_s3_txt(ll, 'interval_code', 'interval'), 'monthly'), 'valid_from', v_from));
    ELSE
        v_acc := immo_s3_clar(v_acc, p_ctx, 'contract_missing', 'plot', p_plot_id, 'plot:' || p_plot_id || ':rent', 'Pachtzins des Grundstücks fehlt (Pachtvertrag eingehend)');
    END IF;
    v_res := immo_lease_save(jsonb_build_object(
        'contract_id', v_cid,
        'contract', COALESCE(immo_s3_obj(ll, 'contract'), '{}'::jsonb) || jsonb_build_object('contract_type_code', v_type, 'owner_id', v_owner, 'valid_from', v_from, 'valid_to', immo_s3_date(ll, 'valid_to'),
                        'status_code', COALESCE(immo_s3_txt(ll, 'status_code'), 'active'), 'contract_no', v_no),
        'parties', v_parties,
        'objects', jsonb_build_array(jsonb_build_object('plot_id', p_plot_id, 'object_role_code', 'main', 'valid_from', v_from)),
        'items', v_items));
    v_cid := (v_res ->> 'contract_id')::integer;
    INSERT INTO land_leases_immo (contract_id, purpose_code, purpose_text, adjustment_clause_code, restoration_obligation, buildings_pass_to_lessor, erbbau_term_years, erbbau_register_ref)
    VALUES (v_cid, immo_s3_txt(ll, 'purpose_code'), immo_s3_txt(ll, 'purpose_text'), COALESCE(immo_s3_txt(ll, 'adjustment_clause_code'), 'none'),
            immo_pj_bool(ll, 'restoration_obligation', false), immo_pj_bool(ll, 'buildings_pass_to_lessor', false), immo_s3_int(ll, 'erbbau_term_years'), immo_s3_txt(ll, 'erbbau_register_ref'))
    ON CONFLICT (contract_id) DO NOTHING;
    v_acc := immo_s3_cnt(v_acc, 'land_lease_contracts', v_new);
    v_acc := immo_s3_setid(v_acc, 'contracts', 'land_lease', v_cid);
    IF jsonb_typeof(v_res -> 'findings') = 'array' AND jsonb_array_length(v_res -> 'findings') > 0 THEN
        v_acc := immo_s3_find(v_acc, 'info', 'LAND-LEASE-CHECK', 'Die Rechtsprüfung des Pachtvertrags hat Befunde ergeben', NULL, NULL, jsonb_build_object('contract_id', v_cid, 'findings', v_res -> 'findings'));
    END IF;
    RETURN v_acc;
END
$$;

-- Grundstück: vorhanden (plot_id, Code, Name) oder neu; Flurstücke, Kennzahlen, Eigentum oder Pachtvertrag. Kennung in acc.last_id
CREATE OR REPLACE FUNCTION immo_s3_plot(p_acc jsonb, p_ctx jsonb, p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    pl      jsonb := immo_s3_obj(p, 'plot');
    v_acc   jsonb := p_acc;
    v_id    integer := COALESCE(immo_s3_int(p, 'plot_id'), immo_s3_int(pl, 'plot_id', 'id'));
    v_new   boolean := false;
    v_from  date := COALESCE((p_ctx ->> 'effective_from')::date, CURRENT_DATE);
    v_owner integer := (p_ctx ->> 'owner_id')::integer;
    v_tenure text;
    v_par   jsonb;
    v_pid   integer;
    v_form  text;
BEGIN
    IF v_id IS NULL AND pl IS NULL THEN RETURN jsonb_set(v_acc, '{last_id}', 'null'::jsonb, true); END IF;
    IF v_id IS NULL THEN
        IF immo_s3_txt(pl, 'code') IS NOT NULL THEN SELECT id INTO v_id FROM plots_immo WHERE code = immo_s3_txt(pl, 'code') ORDER BY id LIMIT 1; END IF;
        IF v_id IS NULL AND immo_s3_txt(pl, 'name') IS NOT NULL THEN
            SELECT id INTO v_id FROM plots_immo WHERE name = immo_s3_txt(pl, 'name') AND city IS NOT DISTINCT FROM immo_s3_txt(pl, 'city') AND street IS NOT DISTINCT FROM immo_s3_txt(pl, 'street') ORDER BY id LIMIT 1;
        END IF;
    END IF;
    IF v_id IS NULL THEN
        IF immo_s3_txt(pl, 'name') IS NULL THEN PERFORM immo_raise('param', 'Das Grundstück braucht einen Namen', jsonb_build_object('field', 'plot.name')); END IF;
        INSERT INTO plots_immo (code, name, street, zipcode, city, locality, municipality_code, country, land_register_ref, valid_from, extra)
        VALUES (immo_s3_txt(pl, 'code'), immo_s3_txt(pl, 'name'), immo_s3_txt(pl, 'street'), immo_s3_txt(pl, 'zipcode'), immo_s3_txt(pl, 'city'), immo_s3_txt(pl, 'locality'),
                immo_s3_txt(pl, 'municipality_code'), COALESCE(immo_s3_txt(pl, 'country'), 'DE'), immo_s3_txt(pl, 'land_register_ref'), COALESCE(immo_s3_date(pl, 'valid_from'), v_from),
                jsonb_build_object('setup_tag', p_ctx ->> 'tag'))
        RETURNING id INTO v_id;
        v_new := true;
    ELSIF NOT EXISTS (SELECT 1 FROM plots_immo WHERE id = v_id) THEN
        PERFORM immo_raise('not_found', 'Grundstück nicht gefunden', jsonb_build_object('plot_id', v_id));
    END IF;
    v_acc := immo_s3_cnt(v_acc, 'plots', v_new);
    v_acc := immo_s3_setid(v_acc, 'plot', 'id', v_id);
    -- Flurstücke
    FOR v_par IN SELECT value FROM jsonb_array_elements(immo_s3_arr(pl, 'parcels')) LOOP
        IF jsonb_typeof(v_par) <> 'object' OR immo_s3_txt(v_par, 'parcel_no') IS NULL THEN CONTINUE; END IF;
        SELECT id INTO v_pid FROM parcels_immo WHERE plot_id = v_id AND parcel_no = immo_s3_txt(v_par, 'parcel_no') AND flur IS NOT DISTINCT FROM immo_s3_txt(v_par, 'flur') ORDER BY id LIMIT 1;
        IF v_pid IS NULL THEN
            INSERT INTO parcels_immo (plot_id, cadastral_district, flur, parcel_no, area_m2, land_register_ref, valid_from)
            VALUES (v_id, immo_s3_txt(v_par, 'cadastral_district'), immo_s3_txt(v_par, 'flur'), immo_s3_txt(v_par, 'parcel_no'), immo_s3_num(v_par, 'area_m2'), immo_s3_txt(v_par, 'land_register_ref'), v_from);
            v_acc := immo_s3_cnt(v_acc, 'parcels', true);
        ELSE
            v_acc := immo_s3_cnt(v_acc, 'parcels', false);
        END IF;
    END LOOP;
    -- Kennzahlen (Grundstücksfläche aus area_m2 oder metrics)
    v_acc := immo_s3_metrics(v_acc, 'plot_id', v_id, COALESCE(immo_s3_obj(pl, 'metrics'), '{}'::jsonb) || CASE WHEN immo_s3_num(pl, 'area_m2') IS NOT NULL THEN jsonb_build_object('plot_area', immo_s3_num(pl, 'area_m2')) ELSE '{}'::jsonb END,
                             v_from, 'setup:' || (p_ctx ->> 'tag'), 'plot_metrics');
    -- Besitzart
    v_tenure := COALESCE(immo_s3_txt(pl, 'tenure', 'tenure_type_code'), 'owned');
    IF v_tenure IN ('leased', 'leased_in', 'leasehold', 'leasehold_holder', 'lease', 'rented', 'rented_in') THEN
        v_acc := immo_s3_land_lease(v_acc, p_ctx, v_id, pl, v_tenure IN ('leasehold', 'leasehold_holder'));
    ELSIF v_owner IS NOT NULL THEN
        v_form := COALESCE(immo_s3_txt(pl, 'ownership_form_code'), 'sole');
        IF NOT EXISTS (SELECT 1 FROM ownership_forms_immo WHERE code = v_form) THEN PERFORM immo_raise('param', 'Unbekannte Eigentumsform', jsonb_build_object('ownership_form_code', v_form)); END IF;
        IF NOT EXISTS (SELECT 1 FROM ownerships_immo WHERE plot_id = v_id AND holder_owner_id = v_owner AND valid_to IS NULL) THEN
            INSERT INTO ownerships_immo (plot_id, holder_owner_id, ownership_form_code, land_register_entry, valid_from) VALUES (v_id, v_owner, v_form, immo_s3_txt(pl, 'land_register_ref'), v_from);
            v_acc := immo_s3_cnt(v_acc, 'ownerships', true);
        ELSE
            v_acc := immo_s3_cnt(v_acc, 'ownerships', false);
        END IF;
    END IF;
    RETURN jsonb_set(v_acc, '{last_id}', to_jsonb(v_id), true);
END
$$;

-- Abrechnungskreis des Hauses: vorhanden (id, Code) oder neu; das Haus wird Mitglied. Kennung in acc.last_id
CREATE OR REPLACE FUNCTION immo_s3_group(p_acc jsonb, p_ctx jsonb, b jsonb, p_building_id integer, p_building_name text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    bg      jsonb := COALESCE(immo_s3_obj(b, 'billing_group'), immo_s3_obj(p_ctx, 'billing_group'));
    v_acc   jsonb := p_acc;
    v_id    integer := immo_s3_int(bg, 'billing_group_id', 'id');
    v_code  text := immo_s3_txt(bg, 'code');
    v_type  text := COALESCE(immo_s3_txt(bg, 'type_code', 'billing_group_type_code'), 'building');
    v_from  date := COALESCE((p_ctx ->> 'effective_from')::date, CURRENT_DATE);
    v_owner integer := (p_ctx ->> 'owner_id')::integer;
    v_new   boolean := false;
BEGIN
    IF v_id IS NULL AND v_code IS NOT NULL THEN SELECT id INTO v_id FROM billing_groups_immo WHERE code = v_code AND owner_id IS NOT DISTINCT FROM v_owner ORDER BY id LIMIT 1; END IF;
    IF v_id IS NULL AND immo_s3_txt(bg, 'name') IS NOT NULL THEN SELECT id INTO v_id FROM billing_groups_immo WHERE name = immo_s3_txt(bg, 'name') AND owner_id IS NOT DISTINCT FROM v_owner ORDER BY id LIMIT 1; END IF;
    IF v_id IS NULL AND bg IS NULL THEN
        -- Standard: ein Abrechnungskreis je Haus; über die Mitgliedschaft wiederfinden
        SELECT g.id INTO v_id FROM billing_groups_immo g JOIN billing_group_members_immo m ON m.billing_group_id = g.id
         WHERE m.building_id = p_building_id AND g.billing_group_type_code = 'building' AND g.valid_to IS NULL ORDER BY g.id LIMIT 1;
    END IF;
    IF v_id IS NULL THEN
        IF NOT EXISTS (SELECT 1 FROM billing_group_types_immo WHERE code = v_type) THEN PERFORM immo_raise('param', 'Unbekannte Art des Abrechnungskreises', jsonb_build_object('billing_group_type_code', v_type)); END IF;
        INSERT INTO billing_groups_immo (code, name, billing_group_type_code, owner_id, valid_from)
        VALUES (COALESCE(v_code, (SELECT code FROM buildings_immo WHERE id = p_building_id)), COALESCE(immo_s3_txt(bg, 'name'), p_building_name), v_type, v_owner, v_from) RETURNING id INTO v_id;
        v_new := true;
    ELSIF NOT EXISTS (SELECT 1 FROM billing_groups_immo WHERE id = v_id) THEN
        PERFORM immo_raise('not_found', 'Abrechnungskreis nicht gefunden', jsonb_build_object('billing_group_id', v_id));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM billing_group_members_immo WHERE billing_group_id = v_id AND building_id = p_building_id AND valid_to IS NULL) THEN
        INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from) VALUES (v_id, p_building_id, v_from);
    END IF;
    v_acc := immo_s3_cnt(v_acc, 'billing_groups', v_new);
    v_acc := immo_s3_setid(v_acc, 'billing_groups', COALESCE(v_code, p_building_id::text), v_id);
    RETURN jsonb_set(v_acc, '{last_id}', to_jsonb(v_id), true);
END
$$;

-- Einheit: vorhanden (unit_id, Nummer, Name im Haus) oder neu; Nutzung, Kennzahlen, Belegung ohne Vertrag, Klärungspunkte für fehlende Fläche und Mieterstand
CREATE OR REPLACE FUNCTION immo_s3_unit(p_acc jsonb, p_ctx jsonb, p_building_id integer, p_plot_id integer, p_bkey text, u jsonb, p_idx integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc   jsonb := p_acc;
    v_id    integer := immo_s3_int(u, 'unit_id', 'id');
    v_new   boolean := false;
    v_no    text := COALESCE(immo_s3_txt(u, 'unit_no'), p_idx::text);
    v_name  text := COALESCE(immo_s3_txt(u, 'name'), 'Einheit ' || p_idx);
    v_ref   text := COALESCE(immo_s3_txt(u, 'ref'), immo_s3_txt(u, 'unit_no'), immo_s3_txt(u, 'name'));
    v_type  text := COALESCE(immo_s3_txt(u, 'unit_type_code'), 'apartment');
    v_from  date := COALESCE(immo_s3_date(u, 'valid_from'), (p_ctx ->> 'effective_from')::date, CURRENT_DATE);
    ut      unit_types_immo%ROWTYPE;
    v_metrics jsonb;
    v_parent integer;
    v_tag   text := 'setup:' || (p_ctx ->> 'tag');
    v_occ   text;
    v_has_area boolean;
BEGIN
    SELECT * INTO ut FROM unit_types_immo WHERE code = v_type;
    IF NOT FOUND THEN PERFORM immo_raise('param', 'Unbekannte Nutzungsart der Einheit', jsonb_build_object('unit_type_code', v_type, 'unit', v_name)); END IF;
    IF v_id IS NULL THEN
        SELECT id INTO v_id FROM units_immo WHERE building_id = p_building_id AND unit_no = v_no AND valid_to IS NULL ORDER BY id LIMIT 1;
        IF v_id IS NULL THEN SELECT id INTO v_id FROM units_immo WHERE building_id = p_building_id AND name = v_name AND valid_to IS NULL ORDER BY id LIMIT 1; END IF;
    ELSIF NOT EXISTS (SELECT 1 FROM units_immo WHERE id = v_id) THEN
        PERFORM immo_raise('not_found', 'Einheit nicht gefunden', jsonb_build_object('unit_id', v_id));
    END IF;
    IF v_id IS NULL THEN
        v_parent := immo_s3_unit_id(v_acc, u -> 'parent');
        INSERT INTO units_immo (building_id, plot_id, parent_unit_id, unit_no, name, unit_type_code, floor_label, floor_number, position_label, sort, valid_from, extra)
        VALUES (p_building_id, p_plot_id, v_parent, v_no, v_name, v_type, immo_s3_txt(u, 'floor_label'), immo_s3_int(u, 'floor_number'), immo_s3_txt(u, 'position_label'),
                COALESCE(immo_s3_int(u, 'sort'), p_idx * 10), v_from, jsonb_build_object('setup_tag', p_ctx ->> 'tag')) RETURNING id INTO v_id;
        v_new := true;
    END IF;
    v_acc := immo_s3_cnt(v_acc, 'units', v_new);
    v_acc := immo_s3_setid(v_acc, 'units', COALESCE(v_ref, v_no), v_id);
    v_acc := immo_s3_setid(v_acc, 'units', v_no, v_id);
    v_acc := immo_s3_setid(v_acc, 'units', v_name, v_id);
    v_acc := immo_s3_setid(v_acc, 'units', p_bkey || '/' || v_no, v_id);
    v_acc := immo_s3_setid(v_acc, 'unit_list', p_bkey || '#' || p_idx, v_id);
    IF NOT EXISTS (SELECT 1 FROM unit_usages_immo WHERE unit_id = v_id AND valid_to IS NULL) THEN
        INSERT INTO unit_usages_immo (unit_id, unit_type_code, usage_class_code, valid_from) VALUES (v_id, v_type, ut.usage_class_code, v_from);
        v_acc := immo_s3_cnt(v_acc, 'unit_usages', true);
    END IF;
    -- Kennzahlen: alle Schlüssel, die eine Kennzahlart sind (direkt an der Einheit oder unter "metrics")
    v_metrics := COALESCE(immo_s3_obj(u, 'metrics'), '{}'::jsonb) || u;
    v_acc := immo_s3_metrics(v_acc, 'unit_id', v_id, v_metrics, v_from, v_tag);
    -- Fläche vorhanden?
    SELECT EXISTS (SELECT 1 FROM unit_metrics_immo m WHERE m.unit_id = v_id AND m.metric_type_code IN (SELECT code FROM metric_types_immo WHERE quantity_kind_code = 'area') AND m.valid_to IS NULL) INTO v_has_area;
    IF ut.participates_in_settlement AND NOT v_has_area THEN
        v_acc := immo_s3_clar(v_acc, p_ctx, 'area_basis', 'unit', v_id, 'unit:' || v_id, 'Für ' || COALESCE(immo_short_unit(v_id), v_name) || ' fehlt die Fläche (Wohn-, Nutz- oder Abrechnungsfläche)',
                              jsonb_build_array('living_area', 'usable_area', 'billing_area'));
    END IF;
    IF ut.usage_class_code = 'commercial' AND jsonb_typeof(u -> 'vat_option') IS DISTINCT FROM 'boolean' AND jsonb_typeof(u #> '{lease,vat_option}') IS DISTINCT FROM 'boolean' THEN
        v_acc := immo_s3_clar(v_acc, p_ctx, 'vat_option', 'unit', v_id, 'unit:' || v_id, 'Wird ' || COALESCE(immo_short_unit(v_id), v_name) || ' mit Umsatzsteuer vermietet?', NULL, false);
    END IF;
    -- Belegung ohne Vertrag (leer, Eigennutzung ...)
    v_occ := immo_s3_txt(u, 'occupancy_status_code', 'occupancy');
    IF v_occ IS NOT NULL AND jsonb_typeof(u -> 'lease') IS DISTINCT FROM 'object' THEN
        IF NOT EXISTS (SELECT 1 FROM occupancy_statuses_immo WHERE code = v_occ) THEN PERFORM immo_raise('param', 'Unbekannter Belegungsstatus', jsonb_build_object('occupancy_status_code', v_occ)); END IF;
        IF NOT EXISTS (SELECT 1 FROM occupancies_immo WHERE unit_id = v_id AND occupancy_status_code = v_occ AND valid_to IS NULL) THEN
            INSERT INTO occupancies_immo (unit_id, occupancy_status_code, vacancy_reason_code, valid_from) VALUES (v_id, v_occ, immo_s3_txt(u, 'vacancy_reason_code'), v_from);
            v_acc := immo_s3_cnt(v_acc, 'occupancies', true);
        END IF;
    ELSIF v_occ IS NULL AND jsonb_typeof(u -> 'lease') IS DISTINCT FROM 'object' AND ut.is_rentable AND NOT EXISTS (SELECT 1 FROM occupancies_immo WHERE unit_id = v_id) THEN
        v_acc := immo_s3_clar(v_acc, p_ctx, 'tenancy_status', 'unit', v_id, 'unit:' || v_id, 'Ist ' || COALESCE(immo_short_unit(v_id), v_name) || ' vermietet, leer oder selbst genutzt?',
                              jsonb_build_array('let', 'vacant', 'owner_use', 'free_use', 'renovation', 'reserved', 'not_rentable'));
    END IF;
    RETURN jsonb_set(v_acc, '{last_id}', to_jsonb(v_id), true);
END
$$;

-- Vertragsposition der Vorauszahlung zu einer Abrechnungsart (aus dem Katalog der Positionsarten)
CREATE OR REPLACE FUNCTION immo_s3_prepay_type(p_kind text) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE v text;
BEGIN
    SELECT code INTO v FROM contract_item_types_immo WHERE settlement_kind_code = p_kind AND code LIKE 'prepayment%' AND active ORDER BY sort LIMIT 1;
    RETURN v;
END
$$;

-- Mietvertrag einer Einheit (über immo_lease_save): Mieter, Gegenstand, Nettomiete, Vorauszahlungen, Belegung. Wiederholbar über die Vertragsnummer.
-- l: {contract_no, valid_from, valid_to, tenant|tenants, rent_net, interval_code, prepayments:[{settlement_kind, amount, interval_code}], items:[...], contract:{}, lease:{}, terms:{}, deposit:{}}
CREATE OR REPLACE FUNCTION immo_s3_lease(p_acc jsonb, p_ctx jsonb, p_unit_id integer, p_ref text, l jsonb, p_extra_objects jsonb DEFAULT '[]'::jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc    jsonb := p_acc;
    v_owner  integer := (p_ctx ->> 'owner_id')::integer;
    v_oparty integer;
    ut       unit_types_immo%ROWTYPE;
    v_type   text;
    v_no     text;
    v_cid    integer;
    v_new    boolean;
    v_from   date := COALESCE(immo_s3_date(l, 'valid_from'), (p_ctx ->> 'effective_from')::date, CURRENT_DATE);
    t        jsonb;
    v_tenants jsonb := '[]'::jsonb;
    v_ten1   integer;
    v_parties jsonb := '[]'::jsonb;
    v_items  jsonb := '[]'::jsonb;
    v_pos    integer := 1;
    pp       jsonb;
    v_it     text;
    v_rent   numeric := immo_s3_num(l, 'rent_net', 'rent');
    v_res    jsonb;
    v_pl     jsonb;
    v_lease  jsonb;
    v_class  text;
BEGIN
    IF v_owner IS NULL THEN RETURN immo_s3_warn(v_acc, 'lease_without_owner', 'Ein Mietvertrag braucht den Eigentümer als Vermieter; der Vertrag wurde nicht angelegt', jsonb_build_object('unit', p_ref)); END IF;
    SELECT party_id INTO v_oparty FROM owners_immo WHERE id = v_owner;
    SELECT t0.* INTO ut FROM units_immo un JOIN unit_types_immo t0 ON t0.code = un.unit_type_code WHERE un.id = p_unit_id;
    v_type := COALESCE(immo_s3_txt(l, 'contract_type_code'), immo_s3_txt(immo_s3_obj(l, 'contract'), 'contract_type_code'), ut.default_contract_type_code);
    IF v_type IS NULL THEN RETURN immo_s3_warn(v_acc, 'lease_no_type', 'Für diese Nutzungsart gibt es keine Vertragsart; bitte contract_type_code angeben', jsonb_build_object('unit', p_ref)); END IF;
    v_no := COALESCE(immo_s3_txt(l, 'contract_no'), 'MV-' || (p_ctx ->> 'tag') || '-' || p_ref);
    SELECT id INTO v_cid FROM contracts_immo WHERE contract_no = v_no AND contract_type_code = v_type ORDER BY id LIMIT 1;
    v_new := v_cid IS NULL;
    -- Mieter (nur bei neuem Vertrag anlegen; bei einem vorhandenen Vertrag bleiben die Beteiligten)
    FOR t IN SELECT value FROM jsonb_array_elements(COALESCE(CASE WHEN jsonb_typeof(l -> 'tenants') = 'array' THEN l -> 'tenants' END, immo_s3_arr(l, 'tenant'))) LOOP
        IF v_new OR immo_s3_int(t, 'party_id') IS NOT NULL THEN
            v_acc := immo_s3_party(v_acc, p_ctx, t, 'natural_person', false);
            IF (v_acc ->> 'last_id') IS NOT NULL THEN
                v_tenants := v_tenants || jsonb_build_array((v_acc ->> 'last_id')::integer);
                v_parties := v_parties || jsonb_build_array(jsonb_build_object('party_id', (v_acc ->> 'last_id')::integer, 'role_type_code', CASE WHEN jsonb_array_length(v_tenants) = 1 THEN 'tenant' ELSE 'co_tenant' END,
                                                                              'is_primary', jsonb_array_length(v_tenants) = 1, 'valid_from', v_from));
            END IF;
        END IF;
    END LOOP;
    v_ten1 := (v_tenants ->> 0)::integer;
    IF v_new AND v_ten1 IS NULL THEN
        v_acc := immo_s3_clar(v_acc, p_ctx, 'tenancy_status', 'unit', p_unit_id, 'unit:' || p_unit_id, 'Für den Vertrag der Einheit "' || p_ref || '" ist kein Mieter angegeben', NULL, false);
    END IF;
    v_parties := v_parties || jsonb_build_array(jsonb_build_object('party_id', v_oparty, 'role_type_code', 'landlord', 'valid_from', v_from));
    -- Positionen
    IF v_rent IS NOT NULL THEN
        v_items := v_items || jsonb_build_array(jsonb_build_object('item_type_code', COALESCE(immo_s3_txt(l, 'rent_item_type_code'), 'net_cold_rent'), 'position_no', v_pos, 'amount', v_rent,
                           'interval_code', COALESCE(immo_s3_txt(l, 'interval_code'), 'monthly'), 'valid_from', v_from, 'counts_as_net_cold_rent', true));
    END IF;
    FOR pp IN SELECT value FROM jsonb_array_elements(immo_s3_arr(l, 'prepayments')) LOOP
        IF jsonb_typeof(pp) <> 'object' OR immo_s3_num(pp, 'amount') IS NULL THEN CONTINUE; END IF;
        v_it := COALESCE(immo_s3_txt(pp, 'item_type_code'), immo_s3_prepay_type(immo_s3_txt(pp, 'settlement_kind', 'settlement_kind_code')));
        IF v_it IS NULL THEN
            v_acc := immo_s3_warn(v_acc, 'prepayment_type_unknown', 'Für diese Abrechnungsart gibt es keine Vorauszahlungsposition', jsonb_build_object('unit', p_ref, 'settlement_kind', immo_s3_txt(pp, 'settlement_kind', 'settlement_kind_code')));
            CONTINUE;
        END IF;
        v_pos := v_pos + 1;
        v_items := v_items || jsonb_build_array(jsonb_build_object('item_type_code', v_it, 'position_no', COALESCE(immo_s3_int(pp, 'position_no'), v_pos), 'amount', immo_s3_num(pp, 'amount'),
                           'interval_code', COALESCE(immo_s3_txt(pp, 'interval_code'), 'monthly'), 'valid_from', COALESCE(immo_s3_date(pp, 'valid_from'), v_from),
                           'settlement_kind_code', COALESCE(immo_s3_txt(pp, 'settlement_kind', 'settlement_kind_code'), (SELECT settlement_kind_code FROM contract_item_types_immo WHERE code = v_it))));
        v_acc := immo_s3_step(v_acc, 'prepayments');
    END LOOP;
    v_items := v_items || immo_s3_arr(l, 'items');
    v_class := COALESCE(immo_s3_txt(immo_s3_obj(l, 'lease'), 'usage_class_code'), ut.usage_class_code);
    v_lease := jsonb_build_object('usage_class_code', CASE WHEN v_class IN (SELECT code FROM usage_classes_immo) THEN v_class ELSE 'residential' END) || COALESCE(immo_s3_obj(l, 'lease'), '{}'::jsonb);
    v_pl := jsonb_build_object(
        'contract_id', v_cid,
        'contract', jsonb_build_object('contract_type_code', v_type, 'owner_id', v_owner, 'valid_from', v_from, 'valid_to', immo_s3_date(l, 'valid_to'), 'status_code', COALESCE(immo_s3_txt(l, 'status_code'), 'active'),
                                       'contract_no', v_no, 'vat_option', immo_pj_bool(l, 'vat_option', false)) || COALESCE(immo_s3_obj(l, 'contract'), '{}'::jsonb),
        'lease', v_lease,
        'parties', v_parties,
        'objects', jsonb_build_array(jsonb_build_object('unit_id', p_unit_id, 'object_role_code', 'main', 'valid_from', v_from)) || COALESCE(p_extra_objects, '[]'::jsonb),
        'items', v_items);
    IF jsonb_typeof(l -> 'terms') = 'object' THEN v_pl := v_pl || jsonb_build_object('terms', l -> 'terms'); END IF;
    IF jsonb_typeof(l -> 'deposit') = 'object' THEN v_pl := v_pl || jsonb_build_object('deposit', l -> 'deposit'); END IF;
    v_res := immo_lease_save(v_pl);
    v_cid := (v_res ->> 'contract_id')::integer;
    v_acc := immo_s3_cnt(v_acc, 'contracts', v_new);
    v_acc := immo_s3_setid(v_acc, 'contracts', p_ref, v_cid);
    v_acc := immo_s3_setid(v_acc, 'contract_unit', v_cid::text, p_unit_id);
    IF jsonb_typeof(v_res -> 'findings') = 'array' AND jsonb_array_length(v_res -> 'findings') > 0 THEN
        v_acc := immo_s3_find(v_acc, 'info', 'LEASE-CHECK', 'Die Rechtsprüfung des Mietvertrags hat Befunde ergeben', NULL, NULL, jsonb_build_object('contract_id', v_cid, 'unit', p_ref, 'findings', v_res -> 'findings'));
    END IF;
    -- Belegung zum Vertrag
    IF NOT EXISTS (SELECT 1 FROM occupancies_immo WHERE unit_id = p_unit_id AND contract_id = v_cid) THEN
        INSERT INTO occupancies_immo (unit_id, occupancy_status_code, contract_id, party_id, valid_from) VALUES (p_unit_id, 'let', v_cid, v_ten1, v_from);
        v_acc := immo_s3_cnt(v_acc, 'occupancies', true);
    END IF;
    RETURN jsonb_set(v_acc, '{last_id}', to_jsonb(v_cid), true);
END
$$;

COMMENT ON FUNCTION immo_s3_land_lease(jsonb, jsonb, integer, jsonb, boolean) IS 'Haus anlegen: Pachtvertrag eingehend (oder Erbbaurecht) für ein gepachtetes Grundstück mit Verpächter, Gegenstand und Pachtzins; fehlendes wird Klärungspunkt';
COMMENT ON FUNCTION immo_s3_plot(jsonb, jsonb, jsonb) IS 'Haus anlegen: Grundstück suchen oder anlegen, Flurstücke, Kennzahlen, Eigentum oder Pachtvertrag; Kennung in acc.last_id';
COMMENT ON FUNCTION immo_s3_group(jsonb, jsonb, jsonb, integer, text) IS 'Haus anlegen: Abrechnungskreis des Hauses suchen oder anlegen und das Haus als Mitglied eintragen; mehrere Häuser können sich einen Kreis teilen';
COMMENT ON FUNCTION immo_s3_unit(jsonb, jsonb, integer, integer, text, jsonb, integer) IS 'Haus anlegen: Einheit suchen oder anlegen mit Nutzung, Kennzahlen und Belegung; fehlende Fläche oder ungeklärter Mieterstand werden Klärungspunkte';
COMMENT ON FUNCTION immo_s3_prepay_type(text) IS 'Haus anlegen: Vertragsposition der Vorauszahlung zu einer Abrechnungsart aus dem Katalog der Positionsarten';
COMMENT ON FUNCTION immo_s3_lease(jsonb, jsonb, integer, text, jsonb, jsonb) IS 'Haus anlegen: Mietvertrag einer Einheit über immo_lease_save (Mieter, Gegenstand, Nettomiete, Vorauszahlungen, mitvermietete Nebenobjekte) mit Belegung; wiederholbar über die Vertragsnummer';

-- ---------------------------------------------------------------------------
-- D  Zählerbaum: Messstellen, Geräte, Register, Anfangsstände, Zuordnungen, Terme, Medien-Muster
-- ---------------------------------------------------------------------------

-- Verbrauchsklasse eines Mediums aus dem Katalog: Rolle main (Hauptzähler), unit (Einheitenzähler), common (Allgemein); sonst die erste Klasse des Mediums
CREATE OR REPLACE FUNCTION immo_s3_class(p_medium text, p_role text) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE v text;
BEGIN
    SELECT code INTO v FROM meter_classes_immo WHERE medium_code = p_medium AND active
     ORDER BY (code LIKE '%' || p_role) DESC, (CASE WHEN p_role = 'unit' THEN code LIKE '%main' WHEN p_role = 'main' THEN code LIKE '%unit' OR code LIKE '%common' ELSE false END) ASC, sort, code LIMIT 1;
    RETURN v;
END
$$;

-- Messstelle über Schlüssel dieses Aufrufs (zuerst Haus/Schlüssel, dann Schlüssel) auflösen
CREATE OR REPLACE FUNCTION immo_s3_pid(p_acc jsonb, p_ctx jsonb, p_key text) RETURNS integer LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v bigint;
BEGIN
    IF p_key IS NULL THEN RETURN NULL; END IF;
    v := COALESCE(immo_s3_getid(p_acc, 'points', COALESCE(p_ctx ->> 'bkey', '') || '/' || p_key), immo_s3_getid(p_acc, 'points', p_key));
    RETURN v::integer;
END
$$;

-- Zuordnung des Verbrauchs einer Messstelle: assign = 'common' | 'building' | 'plot' | 'owner' | 'excluded' | 'unit:<ref>' oder Objekt {target, unit, ...}; wiederholbar
CREATE OR REPLACE FUNCTION immo_s3_assign(p_acc jsonb, p_ctx jsonb, p_point_id integer, a jsonb, p_from date) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc   jsonb := p_acc;
    v_t     text;
    v_obj   jsonb;
    v_unit  integer;
    v_bld   integer := NULLIF(p_ctx ->> 'building_id', '')::integer;
    v_plot  integer := NULLIF(p_ctx ->> 'plot_id', '')::integer;
    v_ct    text;
    v_id    integer;
    v_from  date;
BEGIN
    IF a IS NULL OR jsonb_typeof(a) = 'null' THEN RETURN v_acc; END IF;
    IF jsonb_typeof(a) = 'string' THEN
        v_t := a #>> '{}';
        IF v_t LIKE 'unit:%' THEN v_obj := jsonb_build_object('target', 'unit', 'unit', substr(v_t, 6)); ELSE v_obj := jsonb_build_object('target', v_t); END IF;
    ELSIF jsonb_typeof(a) = 'object' THEN
        v_obj := a;
        IF immo_s3_txt(v_obj, 'target', 'target_code') IS NULL AND v_obj -> 'unit' IS NOT NULL THEN v_obj := v_obj || jsonb_build_object('target', 'unit'); END IF;
    ELSE
        RETURN v_acc;
    END IF;
    v_t := COALESCE(immo_s3_txt(v_obj, 'target', 'target_code'), 'unit');
    IF NOT EXISTS (SELECT 1 FROM assignment_targets_immo WHERE code = v_t) THEN PERFORM immo_raise('param', 'Unbekanntes Ziel der Zuordnung', jsonb_build_object('target', v_t)); END IF;
    v_from := COALESCE(immo_s3_date(v_obj, 'valid_from'), p_from);
    IF v_t = 'unit' OR (v_obj -> 'unit') IS NOT NULL THEN
        v_unit := immo_s3_unit_id(v_acc, v_obj -> 'unit');
        IF v_unit IS NULL THEN v_unit := immo_s3_int(v_obj, 'unit_id'); END IF;
        IF v_unit IS NULL THEN PERFORM immo_raise('not_found', 'Einheit der Zuordnung nicht gefunden', jsonb_build_object('unit', v_obj -> 'unit')); END IF;
    END IF;
    v_ct := immo_s3_txt(v_obj, 'cost_type_code');
    SELECT id INTO v_id FROM meter_assignments_immo
     WHERE meter_point_id = p_point_id AND target_code = v_t AND unit_id IS NOT DISTINCT FROM v_unit AND cost_type_code IS NOT DISTINCT FROM v_ct
       AND (valid_from = v_from OR (valid_from <= v_from AND (valid_to IS NULL OR valid_to >= v_from))) ORDER BY id LIMIT 1;
    IF v_id IS NULL THEN
        INSERT INTO meter_assignments_immo (meter_point_id, target_code, unit_id, building_id, plot_id, weight, weight_metric_type_code, cost_type_code, price_mode_code, fixed_tariff,
                                            tariff_is_gross, base_fee_charged, fixed_split_code, valid_from)
        VALUES (p_point_id, v_t, v_unit, CASE WHEN v_t IN ('common', 'building') THEN COALESCE(immo_s3_int(v_obj, 'building_id'), v_bld) END,
                CASE WHEN v_t = 'plot' THEN COALESCE(immo_s3_int(v_obj, 'plot_id'), v_plot) END,
                immo_s3_num(v_obj, 'weight'), immo_s3_txt(v_obj, 'weight_metric_type_code'), v_ct, COALESCE(immo_s3_txt(v_obj, 'price_mode_code'), 'invoice_average'),
                immo_s3_num(v_obj, 'fixed_tariff'), COALESCE(immo_pj_bool(v_obj, 'tariff_is_gross', true), true), COALESCE(immo_pj_bool(v_obj, 'base_fee_charged', true), true),
                immo_s3_txt(v_obj, 'fixed_split_code'), v_from) RETURNING id INTO v_id;
        v_acc := immo_s3_cnt(v_acc, 'meter_assignments', true);
    ELSE
        v_acc := immo_s3_cnt(v_acc, 'meter_assignments', false);
    END IF;
    RETURN v_acc;
END
$$;

-- Gerät mit Registern und Anfangsstand einer physischen Messstelle (Seriennummer im Haus nur einmal aktiv)
CREATE OR REPLACE FUNCTION immo_s3_device(p_acc jsonb, p_ctx jsonb, p_point_id integer, p_point_key text, d jsonb, p_unit_code text, p_from date) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc   jsonb := p_acc;
    v_dev   integer;
    v_new   boolean := false;
    v_serial text := immo_s3_txt(d, 'serial_no');
    v_from  date := COALESCE(immo_s3_date(d, 'installed_on'), immo_s3_date(d, 'valid_from'), p_from);
    v_bld   integer := NULLIF(p_ctx ->> 'building_id', '')::integer;
    r       jsonb;
    v_regs  jsonb;
    v_reg   integer;
    v_rt    text;
    v_ir    jsonb := immo_s3_obj(d, 'initial_reading', 'start_reading');
    v_irid  integer;
    v_rd    date;
    v_res   jsonb;
    v_first integer;
BEGIN
    IF v_serial IS NOT NULL THEN
        SELECT id INTO v_dev FROM meter_devices_immo WHERE meter_point_id = p_point_id AND serial_no = v_serial ORDER BY id LIMIT 1;
        IF v_dev IS NULL AND EXISTS (SELECT 1 FROM meter_devices_immo dv JOIN meter_points_immo mp ON mp.id = dv.meter_point_id
                                      WHERE dv.serial_no = v_serial AND dv.meter_point_id <> p_point_id AND dv.valid_to IS NULL
                                        AND (mp.building_id = v_bld OR mp.unit_id IN (SELECT id FROM units_immo WHERE building_id = v_bld))) THEN
            PERFORM immo_raise('duplicate', 'Die Seriennummer ist im Haus bereits an einem anderen Zähler aktiv', jsonb_build_object('serial_no', v_serial, 'meter_point', p_point_key));
        END IF;
    ELSE
        SELECT id INTO v_dev FROM meter_devices_immo WHERE meter_point_id = p_point_id AND valid_from = v_from AND serial_no IS NULL ORDER BY id LIMIT 1;
    END IF;
    IF v_dev IS NULL THEN
        IF immo_s3_txt(d, 'meter_type_code') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM meter_types_immo WHERE code = immo_s3_txt(d, 'meter_type_code')) THEN
            PERFORM immo_raise('param', 'Unbekannte Zählerart', jsonb_build_object('meter_type_code', immo_s3_txt(d, 'meter_type_code')));
        END IF;
        INSERT INTO meter_devices_immo (meter_point_id, meter_type_code, serial_no, manufacturer, model, factor, digits, decimal_digits, calibration_year, calibration_years, remote_readable, valid_from, valid_to)
        VALUES (p_point_id, immo_s3_txt(d, 'meter_type_code'), v_serial, immo_s3_txt(d, 'manufacturer'), immo_s3_txt(d, 'model'), COALESCE(immo_s3_num(d, 'factor'), 1), immo_s3_int(d, 'digits'),
                immo_s3_int(d, 'decimal_digits'), immo_s3_int(d, 'calibration_year'), immo_s3_int(d, 'calibration_years'), immo_pj_bool(d, 'remote_readable', false), v_from, immo_s3_date(d, 'valid_to'))
        RETURNING id INTO v_dev;
        v_new := true;
    END IF;
    v_acc := immo_s3_cnt(v_acc, 'meter_devices', v_new);
    -- Register (Standard: ein Gesamtstand)
    v_regs := CASE WHEN jsonb_typeof(d -> 'registers') = 'array' AND jsonb_array_length(d -> 'registers') > 0 THEN d -> 'registers'
                   ELSE jsonb_build_array(jsonb_build_object('register_type_code', COALESCE(immo_s3_txt(d, 'register_type_code'), 'total'), 'is_primary', true)) END;
    FOR r IN SELECT value FROM jsonb_array_elements(v_regs) LOOP
        v_rt := COALESCE(immo_s3_txt(r, 'register_type_code'), 'total');
        IF NOT EXISTS (SELECT 1 FROM register_types_immo WHERE code = v_rt) THEN PERFORM immo_raise('param', 'Unbekannte Registerart', jsonb_build_object('register_type_code', v_rt)); END IF;
        SELECT id INTO v_reg FROM meter_registers_immo WHERE device_id = v_dev AND register_type_code = v_rt AND label IS NOT DISTINCT FROM immo_s3_txt(r, 'label') ORDER BY id LIMIT 1;
        IF v_reg IS NULL THEN
            INSERT INTO meter_registers_immo (device_id, register_type_code, label, unit_code, digits, decimal_digits, factor, obis_code, is_primary, sort, valid_from)
            VALUES (v_dev, v_rt, immo_s3_txt(r, 'label'), COALESCE(immo_s3_txt(r, 'unit_code'), p_unit_code), immo_s3_int(r, 'digits'), immo_s3_int(r, 'decimal_digits'), COALESCE(immo_s3_num(r, 'factor'), 1),
                    immo_s3_txt(r, 'obis_code'), COALESCE(immo_pj_bool(r, 'is_primary', false), false), COALESCE(immo_s3_int(r, 'sort'), 0), v_from) RETURNING id INTO v_reg;
            v_acc := immo_s3_cnt(v_acc, 'meter_registers', true);
        ELSE
            v_acc := immo_s3_cnt(v_acc, 'meter_registers', false);
        END IF;
        v_first := COALESCE(v_first, v_reg);
        -- Anfangsstand je Register (initial_reading am Gerät gilt für das erste Register)
        v_irid := NULL;
        IF jsonb_typeof(r -> 'initial_reading') = 'object' THEN v_ir := r -> 'initial_reading'; ELSIF v_reg <> v_first THEN v_ir := NULL; END IF;
        IF v_ir IS NOT NULL AND immo_s3_num(v_ir, 'value') IS NOT NULL THEN
            v_rd := COALESCE(COALESCE(immo_s3_date(v_ir, 'date'), immo_s3_date(v_ir, 'reading_date')), p_from);
            IF NOT EXISTS (SELECT 1 FROM meter_readings_immo WHERE register_id = v_reg AND reading_date = v_rd AND reading_kind_code = COALESCE(immo_s3_txt(v_ir, 'kind', 'reading_kind_code'), 'period_start')) THEN
                v_res := immo_save_reading(jsonb_build_object('register_id', v_reg, 'reading_date', v_rd, 'value', immo_s3_num(v_ir, 'value'),
                              'reading_kind_code', COALESCE(immo_s3_txt(v_ir, 'kind', 'reading_kind_code'), 'period_start'), 'note', 'Anfangsstand (Haus anlegen)'));
                v_acc := immo_s3_cnt(v_acc, 'meter_readings', true);
                v_acc := immo_s3_step(v_acc, 'start_readings');
            ELSE
                v_acc := immo_s3_cnt(v_acc, 'meter_readings', false);
                v_acc := immo_s3_step(v_acc, 'start_readings');
            END IF;
        END IF;
        v_ir := CASE WHEN v_reg = v_first THEN NULL ELSE v_ir END;
    END LOOP;
    v_acc := immo_s3_setid(v_acc, 'devices', COALESCE(v_serial, p_point_key || '#' || v_dev), v_dev);
    IF NOT EXISTS (SELECT 1 FROM meter_readings_immo WHERE meter_point_id = p_point_id) THEN
        v_acc := immo_s3_task(v_acc, 'start_reading', 'Anfangsstand für den Zähler erfassen', jsonb_build_object('meter_point', p_point_key, 'meter_point_id', p_point_id, 'device_id', v_dev, 'date', p_from));
    END IF;
    RETURN v_acc;
END
$$;

-- Messstelle (physisch oder virtuell) mit Geräten, Umrechnung und Zuordnungen. scope: 'building' (Standard), 'plot' oder 'unit:<ref>' (spec.scope / spec.unit).
-- Kennung in acc.last_id und unter ids.points (Schlüssel und Haus/Schlüssel).
CREATE OR REPLACE FUNCTION immo_s3_point(p_acc jsonb, p_ctx jsonb, spec jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc    jsonb := p_acc;
    v_key    text := immo_s3_txt(spec, 'key', 'code');
    v_code   text := COALESCE(immo_s3_txt(spec, 'code'), immo_s3_txt(spec, 'key'));
    v_med    text := immo_s3_txt(spec, 'medium', 'medium_code');
    v_kind   text := COALESCE(immo_s3_txt(spec, 'kind', 'point_kind_code'), 'physical');
    v_class  text := immo_s3_txt(spec, 'class', 'meter_class_code');
    v_unit   text;
    v_bld    integer := NULLIF(p_ctx ->> 'building_id', '')::integer;
    v_plot   integer := NULLIF(p_ctx ->> 'plot_id', '')::integer;
    v_group  integer := NULLIF(p_ctx ->> 'group_id', '')::integer;
    v_sc     text := COALESCE(immo_s3_txt(spec, 'scope'), CASE WHEN spec -> 'unit' IS NOT NULL THEN 'unit:' || (spec ->> 'unit') END,
                              CASE WHEN p_ctx ->> 'scope_kind' = 'plot' THEN 'plot' ELSE 'building' END);
    v_unit_id integer;
    v_id     integer;
    v_new    boolean := false;
    v_from   date := COALESCE(immo_s3_date(spec, 'valid_from'), (p_ctx ->> 'effective_from')::date, CURRENT_DATE);
    v_sp     text := COALESCE(immo_s3_txt(spec, 'supply_party', 'supply_party_code'), 'landlord');
    v_holder integer;
    d        jsonb;
    v_devs   jsonb;
    a        jsonb;
    c        jsonb := immo_s3_obj(spec, 'conversion');
BEGIN
    -- Vorlagen nennen die Verbrauchsklasse unter kind (z. B. electricity_common): ist kind keine Art der Messstelle, aber eine Verbrauchsklasse, gilt es als Klasse
    IF v_class IS NULL AND v_kind NOT IN (SELECT code FROM meter_point_kinds_immo) AND EXISTS (SELECT 1 FROM meter_classes_immo WHERE code = v_kind) THEN
        v_class := v_kind; v_kind := 'physical';
    END IF;
    IF v_key IS NULL AND v_class IS NOT NULL THEN v_key := upper(replace(v_class, '_', '-')); v_code := COALESCE(v_code, v_key); END IF;
    IF v_key IS NULL OR v_med IS NULL THEN PERFORM immo_raise('param', 'Eine Messstelle braucht key und medium', jsonb_build_object('field', 'key,medium', 'spec', left(spec::text, 120))); END IF;
    IF NOT EXISTS (SELECT 1 FROM media_immo WHERE code = v_med) THEN PERFORM immo_raise('param', 'Unbekanntes Medium', jsonb_build_object('medium', v_med)); END IF;
    IF v_kind NOT IN (SELECT code FROM meter_point_kinds_immo) THEN PERFORM immo_raise('param', 'Unbekannte Art der Messstelle', jsonb_build_object('kind', v_kind)); END IF;
    IF v_sp NOT IN (SELECT code FROM supply_parties_immo) THEN PERFORM immo_raise('param', 'Unbekannte Vertragspartei der Versorgung', jsonb_build_object('supply_party', v_sp)); END IF;
    v_class := COALESCE(v_class, immo_s3_class(v_med, CASE WHEN v_sc LIKE 'unit:%' THEN 'unit' ELSE 'main' END));
    IF v_class IS NOT NULL AND NOT EXISTS (SELECT 1 FROM meter_classes_immo WHERE code = v_class) THEN PERFORM immo_raise('param', 'Unbekannte Verbrauchsklasse', jsonb_build_object('class', v_class)); END IF;
    v_unit := COALESCE(immo_s3_txt(spec, 'unit_code'), (SELECT default_unit_code FROM media_immo WHERE code = v_med));
    IF v_unit IS NULL OR NOT EXISTS (SELECT 1 FROM measure_units_immo WHERE code = v_unit) THEN PERFORM immo_raise('param', 'Die Einheit der Messstelle fehlt oder ist unbekannt', jsonb_build_object('unit_code', v_unit, 'meter_point', v_key)); END IF;
    IF v_sc LIKE 'unit:%' THEN
        v_unit_id := immo_s3_unit_id(v_acc, to_jsonb(substr(v_sc, 6)));
        IF v_unit_id IS NULL AND substr(v_sc, 6) ~ '^[0-9]+$' THEN
            SELECT id INTO v_unit_id FROM units_immo WHERE id = substr(v_sc, 6)::integer;
        END IF;
        IF v_unit_id IS NULL THEN PERFORM immo_raise('not_found', 'Einheit der Messstelle nicht gefunden', jsonb_build_object('unit', substr(v_sc, 6), 'meter_point', v_key)); END IF;
    END IF;
    -- vorhandene Messstelle (Wiederholung): gleicher Code im Haus, Grundstück oder in einer Einheit des Hauses
    SELECT mp.id INTO v_id FROM meter_points_immo mp
     WHERE mp.code = v_code AND (mp.building_id = v_bld OR (v_plot IS NOT NULL AND mp.plot_id = v_plot) OR mp.unit_id IN (SELECT id FROM units_immo WHERE building_id = v_bld))
     ORDER BY mp.id LIMIT 1;
    IF v_id IS NULL THEN
        v_holder := NULL;
        IF jsonb_typeof(spec -> 'holder') = 'object' THEN v_acc := immo_s3_party(v_acc, p_ctx, spec -> 'holder', 'natural_person', false); v_holder := (v_acc ->> 'last_id')::integer; END IF;
        INSERT INTO meter_points_immo (code, name, medium_code, meter_class_code, point_kind_code, measure_mode_code, register_type_code, unit_code, plot_id, building_id, unit_id,
                                       supply_party_code, holder_party_id, cost_type_code, negative_policy_code, warn_residual_pct, estimate_method_code, estimate_params, malo_id, melo_id, location_text, sort, valid_from, extra)
        VALUES (v_code, COALESCE(immo_s3_txt(spec, 'name', 'label'), v_key), v_med, v_class, v_kind, COALESCE(immo_s3_txt(spec, 'measure_mode_code'), 'cumulative'), immo_s3_txt(spec, 'register_type_code'), v_unit,
                CASE WHEN v_sc = 'plot' THEN COALESCE(immo_s3_int(spec, 'plot_id'), v_plot) END,
                CASE WHEN v_sc = 'building' THEN v_bld END, v_unit_id,
                v_sp, v_holder, immo_s3_txt(spec, 'cost_type_code'), COALESCE(immo_s3_txt(spec, 'negative_policy_code', 'negative_policy'), 'warn'), immo_s3_num(spec, 'warn_residual_pct'),
                COALESCE(immo_s3_txt(spec, 'estimate_method_code'), 'linear'), spec -> 'estimate_params', immo_s3_txt(spec, 'malo_id'), immo_s3_txt(spec, 'melo_id'), immo_s3_txt(spec, 'location_text'),
                COALESCE(immo_s3_int(spec, 'sort'), 0), v_from, jsonb_build_object('setup_tag', p_ctx ->> 'tag')) RETURNING id INTO v_id;
        v_new := true;
    END IF;
    v_acc := immo_s3_cnt(v_acc, 'meter_points', v_new);
    v_acc := immo_s3_setid(v_acc, 'points', v_key, v_id);
    v_acc := immo_s3_setid(v_acc, 'points', COALESCE(p_ctx ->> 'bkey', '') || '/' || v_key, v_id);
    -- Geräte (nur physisch): devices[], device oder die Gerätefelder an der Messstelle selbst
    IF v_kind = 'physical' THEN
        v_devs := CASE WHEN jsonb_typeof(spec -> 'devices') = 'array' THEN spec -> 'devices'
                       WHEN jsonb_typeof(spec -> 'device') = 'object' THEN jsonb_build_array(spec -> 'device')
                       WHEN jsonb_exists(spec, 'serial_no') OR jsonb_exists(spec, 'initial_reading') OR jsonb_exists(spec, 'start_reading') OR jsonb_exists(spec, 'meter_type_code') THEN jsonb_build_array(spec)
                       ELSE '[]'::jsonb END;
        FOR d IN SELECT value FROM jsonb_array_elements(v_devs) LOOP
            v_acc := immo_s3_device(v_acc, p_ctx, v_id, v_key, d, v_unit, v_from);
        END LOOP;
        IF jsonb_array_length(v_devs) = 0 THEN
            v_acc := immo_s3_task(v_acc, 'device_missing', 'Für die Messstelle ist noch kein Zählergerät erfasst', jsonb_build_object('meter_point', v_key, 'meter_point_id', v_id));
        END IF;
    END IF;
    -- Umrechnung auf Energie (Gas: Heizwert und Zustandszahl; Öl: Heizwert)
    IF c IS NOT NULL AND NOT EXISTS (SELECT 1 FROM meter_conversions_immo WHERE meter_point_id = v_id AND valid_from = COALESCE(immo_s3_date(c, 'valid_from'), v_from)) THEN
        INSERT INTO meter_conversions_immo (meter_point_id, target_unit_code, factor, calorific_value, state_factor, source_code, valid_from)
        VALUES (v_id, COALESCE(immo_s3_txt(c, 'target_unit_code'), (SELECT energy_unit_code FROM media_immo WHERE code = v_med)), immo_s3_num(c, 'factor'), immo_s3_num(c, 'calorific_value'), immo_s3_num(c, 'state_factor'),
                COALESCE(immo_s3_txt(c, 'source_code'), 'manual'), COALESCE(immo_s3_date(c, 'valid_from'), v_from));
        v_acc := immo_s3_cnt(v_acc, 'meter_conversions', true);
    END IF;
    -- Zuordnungen
    IF jsonb_typeof(spec -> 'assignments') = 'array' THEN
        FOR a IN SELECT value FROM jsonb_array_elements(spec -> 'assignments') LOOP v_acc := immo_s3_assign(v_acc, p_ctx, v_id, a, v_from); END LOOP;
    ELSIF spec -> 'assign' IS NOT NULL THEN
        v_acc := immo_s3_assign(v_acc, p_ctx, v_id, spec -> 'assign', v_from);
    END IF;
    RETURN jsonb_set(v_acc, '{last_id}', to_jsonb(v_id), true);
END
$$;

-- Term einer virtuellen Messstelle: Rest = Summe aus Koeffizient mal Kind (zeitlich gültig, wiederholbar)
CREATE OR REPLACE FUNCTION immo_s3_term(p_acc jsonb, p_parent integer, p_child integer, p_coef numeric, p_from date) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_id integer;
BEGIN
    IF p_parent IS NULL OR p_child IS NULL THEN RETURN p_acc; END IF;
    SELECT id INTO v_id FROM meter_terms_immo WHERE parent_point_id = p_parent AND child_point_id = p_child AND valid_from = p_from ORDER BY id LIMIT 1;
    IF v_id IS NOT NULL THEN RETURN immo_s3_cnt(p_acc, 'meter_terms', false); END IF;
    INSERT INTO meter_terms_immo (parent_point_id, child_point_id, coefficient, sort, valid_from)
    VALUES (p_parent, p_child, p_coef, COALESCE((SELECT max(sort) + 10 FROM meter_terms_immo WHERE parent_point_id = p_parent), 10), p_from);
    RETURN immo_s3_cnt(p_acc, 'meter_terms', true);
END
$$;

-- Medium eines Hauses (oder Grundstücks) als Muster: Hauptzähler, Einheitenzähler, Rest-Messstelle ("Gaststätte trägt den Rest"), Allgemein- und Abzugszähler.
-- m: {medium, template?, main, unit_meters|submeters, common_meter, deduction_meters, rest_to|residual_bearer, rest_key, rest_name, negative_policy, warn_residual_pct,
--     supply_party, points[] (frei), ...}; Alias-Namen der Vorlagen (medium_code, main_meter, submeters, residual_bearer, supplier_contract_party) gelten gleichwertig.
CREATE OR REPLACE FUNCTION immo_s3_medium(p_acc jsonb, p_ctx jsonb, m jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc    jsonb := p_acc;
    v_med    text := immo_s3_txt(m, 'medium', 'medium_code');
    v_main   jsonb := immo_s3_obj(m, 'main', 'main_meter');
    v_subs   jsonb := immo_s3_arr(m, 'unit_meters', 'submeters');
    v_ded    jsonb := immo_s3_arr(m, 'deduction_meters');
    v_com    jsonb := immo_s3_obj(m, 'common_meter');
    v_free   jsonb := immo_s3_arr(m, 'points');
    v_from   date := COALESCE(immo_s3_date(m, 'valid_from'), (p_ctx ->> 'effective_from')::date, CURRENT_DATE);
    v_sp     text := COALESCE(immo_s3_txt(m, 'supply_party', 'supplier_contract_party'), immo_s3_txt(v_main, 'supply_party'), 'landlord');
    v_pre    text;
    v_bld    integer := NULLIF(p_ctx ->> 'building_id', '')::integer;
    v_main_id integer;
    v_rest_id integer;
    v_rest_to text := COALESCE(immo_s3_txt(m, 'rest_to', 'rest_to_unit'), immo_s3_txt(m, 'residual_bearer'));
    s        jsonb;
    e        jsonb;
    v_spec   jsonb;
    v_ids    integer[] := ARRAY[]::integer[];
    v_metered integer[] := ARRAY[]::integer[];
    v_pid    integer;
    v_i      integer := 0;
    v_u      record;
    v_usp    text;
    v_as     jsonb;
    v_tmpl   text;
    v_scope  text := CASE WHEN p_ctx ->> 'scope_kind' = 'plot' THEN 'plot' ELSE 'building' END;
    v_bk     text := COALESCE(p_ctx ->> 'bkey', 'H');
    v_unit_id integer;
    v_rest_ref text;
    v_choices jsonb;
BEGIN
    IF v_med IS NULL THEN PERFORM immo_raise('param', 'Ein Medium braucht die Angabe medium', jsonb_build_object('field', 'media.medium')); END IF;
    IF NOT EXISTS (SELECT 1 FROM media_immo WHERE code = v_med) THEN PERFORM immo_raise('param', 'Unbekanntes Medium', jsonb_build_object('medium', v_med)); END IF;
    v_pre := upper(replace(v_med, '_', ''));
    -- Freie Messstellen (Vorlage "free"): Punkte in Reihenfolge anlegen, danach die Terme
    IF jsonb_array_length(v_free) > 0 THEN
        FOR s IN SELECT value FROM jsonb_array_elements(v_free) LOOP
            v_acc := immo_s3_point(v_acc, p_ctx, jsonb_build_object('medium', v_med) || s);
            v_acc := immo_s3_step(v_acc, 'media');
        END LOOP;
        FOR s IN SELECT value FROM jsonb_array_elements(v_free) LOOP
            v_pid := immo_s3_pid(v_acc, p_ctx, immo_s3_txt(s, 'key', 'code'));
            FOR e IN SELECT value FROM jsonb_array_elements(immo_s3_arr(s, 'terms')) LOOP
                v_acc := immo_s3_term(v_acc, v_pid, immo_s3_pid(v_acc, p_ctx, immo_s3_txt(e, 'child')), COALESCE(immo_s3_num(e, 'coefficient'), 1), COALESCE(immo_s3_date(e, 'valid_from'), v_from));
            END LOOP;
        END LOOP;
    END IF;
    -- Einheitenzähler aus "per_unit"-Vorlagen auf die Einheiten des Hauses abbilden
    v_spec := '[]'::jsonb;
    FOR s IN SELECT value FROM jsonb_array_elements(v_subs) LOOP
        IF jsonb_typeof(s) = 'object' AND immo_pj_bool(s, 'per_unit', false) THEN
            FOR v_u IN SELECT un.id, un.unit_no, un.name FROM units_immo un JOIN unit_types_immo ut ON ut.code = un.unit_type_code
                        WHERE un.building_id = v_bld AND un.valid_to IS NULL
                          AND (CASE WHEN jsonb_typeof(s -> 'unit_types') = 'array' THEN un.unit_type_code IN (SELECT jsonb_array_elements_text(s -> 'unit_types')) ELSE ut.is_rentable AND NOT ut.is_ancillary END)
                        ORDER BY un.sort, un.id LOOP
                v_spec := v_spec || jsonb_build_array((s - 'per_unit' - 'unit_types') || jsonb_build_object('unit', v_u.id::text, 'key', v_pre || '-' || v_u.unit_no, 'name', COALESCE(immo_s3_txt(s, 'label', 'name'), v_med) || ' ' || v_u.name));
            END LOOP;
        ELSIF jsonb_typeof(s) = 'object' THEN
            v_spec := v_spec || jsonb_build_array(s);
        END IF;
    END LOOP;
    v_subs := v_spec;
    IF jsonb_array_length(v_free) > 0 AND v_main IS NULL AND jsonb_array_length(v_subs) = 0 THEN RETURN v_acc; END IF;
    v_tmpl := COALESCE(immo_s3_txt(m, 'template'), CASE WHEN v_main IS NOT NULL AND jsonb_array_length(v_subs) > 0 THEN 'main_with_rest'
                                                         WHEN v_main IS NOT NULL THEN 'main_only' WHEN jsonb_array_length(v_subs) > 0 THEN 'unit_meters_only' ELSE 'none' END);
    IF v_tmpl NOT IN ('main_with_rest', 'main_only', 'unit_meters_only', 'none', 'free') THEN PERFORM immo_raise('param', 'Unbekanntes Zählermuster', jsonb_build_object('template', v_tmpl, 'allowed', jsonb_build_array('main_with_rest', 'main_only', 'unit_meters_only', 'free'))); END IF;
    -- Hauptzähler
    IF v_main IS NOT NULL AND v_tmpl <> 'unit_meters_only' THEN
        v_spec := jsonb_build_object('key', COALESCE(immo_s3_txt(v_main, 'key', 'code'), v_pre || '-HAUPT'), 'medium', v_med, 'class', COALESCE(immo_s3_txt(v_main, 'class'), immo_s3_class(v_med, 'main')), 'scope', v_scope,
                                     'supply_party', COALESCE(immo_s3_txt(v_main, 'supply_party'), v_sp), 'name', COALESCE(immo_s3_txt(v_main, 'name', 'label'), v_med || ' Hauptzähler')) || v_main;
        IF v_tmpl = 'main_only' THEN
            v_spec := v_spec || jsonb_build_object('assign', COALESCE(v_main -> 'assign', to_jsonb(CASE WHEN v_spec ->> 'supply_party' <> 'landlord' THEN 'excluded'
                                                                                                         WHEN COALESCE(v_spec ->> 'class', '') LIKE '%common' THEN 'common' ELSE v_scope END)));
        END IF;
        v_acc := immo_s3_point(v_acc, p_ctx, v_spec);
        v_main_id := (v_acc ->> 'last_id')::integer;
        v_acc := immo_s3_step(v_acc, 'media');
    END IF;
    -- Einheitenzähler
    FOR s IN SELECT value FROM jsonb_array_elements(v_subs) LOOP
        v_i := v_i + 1;
        v_unit_id := immo_s3_unit_id(v_acc, COALESCE(s -> 'unit', to_jsonb(immo_s3_txt(s, 'unit_ref'))));
        IF v_unit_id IS NULL THEN
            v_acc := immo_s3_warn(v_acc, 'unit_meter_without_unit', 'Ein Einheitenzähler ohne gültige Einheit wurde übersprungen', jsonb_build_object('medium', v_med, 'index', v_i));
            CONTINUE;
        END IF;
        v_usp := COALESCE(immo_s3_txt(s, 'supply_party'), immo_s3_txt(m, 'unit_supply_party'), 'landlord');
        v_spec := jsonb_build_object('key', COALESCE(immo_s3_txt(s, 'key', 'code'), v_pre || '-E' || v_i), 'medium', v_med, 'class', COALESCE(immo_s3_txt(s, 'class'), immo_s3_class(v_med, 'unit')),
                                     'scope', 'unit:' || v_unit_id, 'supply_party', v_usp,
                                     'assign', COALESCE(s -> 'assign', to_jsonb(CASE WHEN v_usp = 'landlord' THEN 'unit:' || v_unit_id ELSE 'excluded' END)),
                                     'name', COALESCE(immo_s3_txt(s, 'name', 'label'), v_med || ' ' || (SELECT name FROM units_immo WHERE id = v_unit_id))) || (s - 'unit');
        v_spec := v_spec || jsonb_build_object('scope', 'unit:' || v_unit_id, 'unit', v_unit_id::text) ;
        v_acc := immo_s3_point(v_acc, p_ctx, v_spec);
        v_pid := (v_acc ->> 'last_id')::integer;
        v_acc := immo_s3_step(v_acc, 'media');
        v_metered := v_metered || v_unit_id;
        IF v_usp = 'landlord' THEN v_ids := v_ids || v_pid; END IF;
        IF v_usp = 'unknown' THEN
            v_acc := immo_s3_clar(v_acc, p_ctx, 'meter_assignment', 'meter_point', v_pid, 'point:' || v_pid, 'Wer hält den Versorgungsvertrag für den Zähler "' || (v_spec ->> 'name') || '" (Vermieter, Mieter, Dritter)?',
                                  jsonb_build_array('landlord', 'tenant', 'third'));
        END IF;
    END LOOP;
    -- Allgemein-Zähler (z. B. Treppenhaus, hinter dem Hauptzähler)
    IF v_com IS NOT NULL AND v_tmpl <> 'unit_meters_only' THEN
        v_spec := jsonb_build_object('key', COALESCE(immo_s3_txt(v_com, 'key', 'code'), v_pre || '-ALLG'), 'medium', v_med, 'class', COALESCE(immo_s3_txt(v_com, 'class'), immo_s3_class(v_med, 'common')), 'scope', v_scope,
                                     'supply_party', 'landlord', 'assign', COALESCE(v_com -> 'assign', to_jsonb('common'::text)), 'name', COALESCE(immo_s3_txt(v_com, 'name', 'label'), v_med || ' Allgemein')) || v_com;
        v_acc := immo_s3_point(v_acc, p_ctx, v_spec);
        v_ids := v_ids || (v_acc ->> 'last_id')::integer;
    END IF;
    -- Abzugszähler (Garten, Pool ...): vom Rest abgezogen, selbst einem Ziel zugeordnet
    FOR s IN SELECT value FROM jsonb_array_elements(v_ded) LOOP
        v_i := v_i + 1;
        v_spec := jsonb_build_object('key', COALESCE(immo_s3_txt(s, 'key', 'code'), v_pre || '-ABZ' || v_i), 'medium', v_med, 'class', COALESCE(immo_s3_txt(s, 'class'), immo_s3_class(v_med, 'unit')),
                                     'scope', v_scope, 'supply_party', 'landlord', 'name', COALESCE(immo_s3_txt(s, 'name', 'label'), v_med || ' Abzugszähler'),
                                     'assign', COALESCE(s -> 'assign', s -> 'assign_to')) || s;
        v_acc := immo_s3_point(v_acc, p_ctx, v_spec);
        v_pid := (v_acc ->> 'last_id')::integer;
        v_ids := v_ids || v_pid;
        IF v_spec -> 'assign' IS NULL OR jsonb_typeof(v_spec -> 'assign') = 'null' THEN
            v_acc := immo_s3_clar(v_acc, p_ctx, 'meter_assignment', 'meter_point', v_pid, 'point:' || v_pid, 'Wem wird der Abzugszähler "' || (v_spec ->> 'name') || '" zugeordnet (Einheit, Eigentümer, Allgemein)?');
        END IF;
    END LOOP;
    -- Rest-Messstelle: Hauptzähler minus alle Zähler dahinter; der Rest geht an die benannte Einheit (oder Eigentümer, Allgemein, ungemessene Einheiten)
    IF v_tmpl = 'main_with_rest' AND v_main_id IS NOT NULL AND (SELECT supply_party_code FROM meter_points_immo WHERE id = v_main_id) = 'landlord' THEN
        IF v_rest_to IS NULL THEN
            v_as := immo_s3_assumption(p_ctx, 'residual_electricity', v_med);
            IF v_as IS NOT NULL THEN v_rest_to := COALESCE(v_as ->> 'value', 'owner'); END IF;
        END IF;
        v_spec := jsonb_build_object('key', COALESCE(immo_s3_txt(m, 'rest_key'), v_pre || '-REST'), 'medium', v_med, 'kind', 'virtual', 'class', COALESCE(immo_s3_txt(m, 'rest_class'), immo_s3_class(v_med, 'unit')), 'scope', v_scope,
                                     'name', COALESCE(immo_s3_txt(m, 'rest_name'), v_med || ' Rest (Hauptzähler minus Zähler dahinter)'), 'supply_party', 'landlord',
                                     'negative_policy_code', COALESCE(immo_s3_txt(m, 'negative_policy_code', 'negative_policy'), 'warn'), 'warn_residual_pct', immo_s3_num(m, 'warn_residual_pct'));
        v_acc := immo_s3_point(v_acc, p_ctx, v_spec);
        v_rest_id := (v_acc ->> 'last_id')::integer;
        v_acc := immo_s3_step(v_acc, 'media');
        v_acc := immo_s3_term(v_acc, v_rest_id, v_main_id, 1, v_from);
        FOREACH v_pid IN ARRAY v_ids LOOP v_acc := immo_s3_term(v_acc, v_rest_id, v_pid, -1, v_from); END LOOP;
        IF v_rest_to IS NULL THEN
            v_choices := jsonb_build_array('owner', 'common', 'unmetered_units') ||
                         COALESCE((SELECT jsonb_agg('unit:' || u2.id ORDER BY u2.sort, u2.id) FROM units_immo u2 WHERE u2.building_id = v_bld AND u2.valid_to IS NULL AND u2.id <> ALL (v_metered)), '[]'::jsonb);
            v_acc := immo_s3_clar(v_acc, p_ctx, 'residual_electricity', 'meter_point', v_rest_id, v_med, 'Wer trägt den Rest bei ' || v_med || ' (Hauptzähler minus Zähler dahinter)?', v_choices);
        ELSE
            IF v_rest_to = 'owner' OR v_rest_to = 'common' OR v_rest_to = 'building' OR v_rest_to = 'excluded' THEN
                v_acc := immo_s3_assign(v_acc, p_ctx, v_rest_id, to_jsonb(v_rest_to), v_from);
            ELSIF v_rest_to = 'unmetered_units' THEN
                FOR v_u IN SELECT un.id FROM units_immo un JOIN unit_types_immo ut ON ut.code = un.unit_type_code
                            WHERE un.building_id = v_bld AND un.valid_to IS NULL AND ut.is_rentable AND NOT ut.is_ancillary AND un.id <> ALL (v_metered) ORDER BY un.sort, un.id LOOP
                    v_acc := immo_s3_assign(v_acc, p_ctx, v_rest_id, jsonb_build_object('target', 'spread', 'unit', v_u.id::text, 'weight', 1), v_from);
                END LOOP;
            ELSE
                v_rest_ref := CASE WHEN v_rest_to LIKE 'unit:%' THEN substr(v_rest_to, 6) ELSE v_rest_to END;
                v_unit_id := immo_s3_unit_id(v_acc, to_jsonb(v_rest_ref));
                IF v_unit_id IS NULL THEN PERFORM immo_raise('not_found', 'Die Einheit, die den Rest trägt, wurde nicht gefunden', jsonb_build_object('rest_to', v_rest_to, 'medium', v_med)); END IF;
                v_acc := immo_s3_assign(v_acc, p_ctx, v_rest_id, jsonb_build_object('target', 'unit', 'unit', v_unit_id::text), v_from);
            END IF;
            IF v_as IS NOT NULL THEN
                v_acc := immo_s3_clar(v_acc, p_ctx, 'residual_electricity', 'meter_point', v_rest_id, v_med, 'Rest bei ' || v_med || ' wird laut Vorgabe zugeordnet: ' || v_rest_to);
            END IF;
        END IF;
    END IF;
    RETURN v_acc;
END
$$;

COMMENT ON FUNCTION immo_s3_class(text, text) IS 'Haus anlegen: Verbrauchsklasse eines Mediums aus dem Katalog (Rolle main, unit oder common)';
COMMENT ON FUNCTION immo_s3_pid(jsonb, jsonb, text) IS 'Haus anlegen: löst den Schlüssel einer Messstelle dieses Aufrufs auf (zuerst mit Haus, dann ohne)';
COMMENT ON FUNCTION immo_s3_assign(jsonb, jsonb, integer, jsonb, date) IS 'Haus anlegen: Zuordnung des Verbrauchs einer Messstelle (Einheit, Allgemein, Haus, Grundstück, Eigentümer, ausgeschlossen, Verteilung), wiederholbar';
COMMENT ON FUNCTION immo_s3_device(jsonb, jsonb, integer, text, jsonb, text, date) IS 'Haus anlegen: Zählergerät mit Registern und Anfangsstand; Seriennummer im Haus nur einmal aktiv (IMMO_DUPLICATE)';
COMMENT ON FUNCTION immo_s3_point(jsonb, jsonb, jsonb) IS 'Haus anlegen: Messstelle (physisch oder virtuell) mit Geräten, Umrechnung und Zuordnungen, wiederholbar über den Code im Haus';
COMMENT ON FUNCTION immo_s3_term(jsonb, integer, integer, numeric, date) IS 'Haus anlegen: Term einer virtuellen Messstelle (Koeffizient mal Kind), wiederholbar';
COMMENT ON FUNCTION immo_s3_medium(jsonb, jsonb, jsonb) IS 'Haus anlegen: ein Medium als Zählermuster (Hauptzähler mit Rest, nur Hauptzähler, nur Einheitenzähler, frei) mit Allgemein-, Abzugs- und mietereigenen Zählern';

-- ---------------------------------------------------------------------------
-- E  Heizung, Warmwasser, Anlagen und Pflichten
-- ---------------------------------------------------------------------------

-- Anlagentyp zu einer Heizungsart: gleicher Code, sonst die Zuordnung der Katalogwerte (Pellet und Holz, Fernwärme, Direktstrom)
CREATE OR REPLACE FUNCTION immo_s3_asset_type(p_heating_type text) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE v text;
BEGIN
    SELECT code INTO v FROM asset_types_immo WHERE code = p_heating_type;
    IF v IS NOT NULL THEN RETURN v; END IF;
    RETURN CASE p_heating_type WHEN 'pellet_boiler' THEN 'wood_boiler' WHEN 'district_heat' THEN 'district_heat_station' WHEN 'electric_direct' THEN 'electric_storage_heater'
                               WHEN 'floor_unit' THEN 'gas_boiler' ELSE 'other' END;
END
$$;

-- Pflichten aus einer Anlage ableiten (immo_asset_obligations_propose): fehlende, zutreffende Pflichten anlegen; liefert die Zahl in acc
CREATE OR REPLACE FUNCTION immo_s3_obligations(p_acc jsonb, p_ctx jsonb, p_asset_id integer, p_building_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc  jsonb := p_acc;
    v_prop jsonb;
    e      jsonb;
    v_from date := COALESCE((p_ctx ->> 'effective_from')::date, CURRENT_DATE);
    v_int  integer;
    v_unknown boolean;
BEGIN
    IF to_regprocedure('immo_asset_obligations_propose(integer)') IS NULL THEN RETURN immo_s3_warn(v_acc, 'obligations_unavailable', 'Der Pflichtenkalender ist nicht verfügbar'); END IF;
    v_prop := immo_asset_obligations_propose(p_asset_id);
    FOR e IN SELECT value FROM jsonb_array_elements(COALESCE(v_prop -> 'proposals', '[]'::jsonb)) LOOP
        IF NOT COALESCE((e ->> 'applies')::boolean, false) THEN CONTINUE; END IF;
        IF COALESCE((e ->> 'already_exists')::boolean, false) THEN v_acc := immo_s3_cnt(v_acc, 'obligations', false); CONTINUE; END IF;
        v_int := NULLIF(e ->> 'interval_months', '')::integer;
        v_unknown := v_int IS NOT NULL AND (v_from + make_interval(months => v_int))::date < CURRENT_DATE
                     AND COALESCE((SELECT t.schedule_kind_code FROM obligation_types_immo t WHERE t.code = e ->> 'type_code'), '') = 'from_last_done';
        -- liegt der errechnete Termin schon in der Vergangenheit (Bestand mit altem Anfangsdatum), ist der letzte Termin unbekannt: kein erfundenes Datum, due_basis = unknown
        INSERT INTO obligations_immo (obligation_type_code, building_id, asset_id, status_code, interval_months, next_due_on, due_basis, is_auto_created, valid_from)
        VALUES (e ->> 'type_code', p_building_id, p_asset_id, 'active', v_int,
                CASE WHEN v_int IS NOT NULL AND NOT (v_unknown) THEN (v_from + make_interval(months => v_int))::date END,
                CASE WHEN v_int IS NOT NULL AND v_unknown THEN 'unknown' END, true, v_from);
        v_acc := immo_s3_cnt(v_acc, 'obligations', true);
    END LOOP;
    RETURN v_acc;
END
$$;

-- Heizung und Warmwasser eines Hauses: Anlage, Konfiguration (HeizkostenV, Verbrauchsanteil, CO2-Modell, Wärmepumpe), Stromzähler der Wärmepumpe,
-- Kostenübertrag Warmwasser; Rechtsprüfung der Anteile gegen die Rechtsparameter; fehlende Angaben werden Klärungspunkte.
-- h: {type|heating_type_code, fuel_medium, central, heizkostenv_applies, exemption_code, consumption_share_pct, is_monovalent_heat_pump, heat_pump_since, heat_measurement,
--     co2_model_code, asset:{...}, power_meter:{...}, meters:[Medienblöcke]}; hw: {connected|hot_water_kind_code, method_code, fixed_pct, consumption_share_pct, volume_meter, heat_meter, total_heat_meter}
CREATE OR REPLACE FUNCTION immo_s3_heating(p_acc jsonb, p_ctx jsonb, h jsonb, hw jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc    jsonb := p_acc;
    v_bld    integer := (p_ctx ->> 'building_id')::integer;
    v_from   date := COALESCE(immo_s3_date(h, 'valid_from'), (p_ctx ->> 'effective_from')::date, CURRENT_DATE);
    v_type   text := immo_s3_txt(h, 'type', 'heating_type_code');
    ht       heating_types_immo%ROWTYPE;
    v_central boolean;
    v_exempt text;
    v_hkv    boolean;
    v_share  numeric := immo_s3_num(h, 'consumption_share_pct');
    v_hwshare numeric := immo_s3_num(hw, 'consumption_share_pct');
    v_min    numeric;
    v_max    numeric;
    v_lref   text;
    v_as     jsonb;
    v_conn   boolean;
    v_meth   text := immo_s3_txt(hw, 'method_code', 'hw_method_code');
    v_cfg    integer;
    v_asset  integer;
    v_new    boolean;
    a        jsonb := immo_s3_obj(h, 'asset');
    v_atype  text;
    v_fuel   text;
    v_region text := COALESCE(p_ctx ->> 'region_code', 'DE');
    v_pm     jsonb := immo_s3_obj(h, 'power_meter');
    v_pmid   integer;
    v_deadline date;
    v_corr   numeric;
    mm       jsonb;
    v_num    integer;
    v_den    integer;
    v_vol    integer;
    v_tid    integer;
BEGIN
    IF h IS NULL AND hw IS NULL THEN RETURN v_acc; END IF;
    IF v_type IS NULL THEN
        RETURN immo_s3_clar(v_acc, p_ctx, 'heating_key', 'building', v_bld::bigint, 'heating_type', 'Die Art der Heizung des Hauses ist nicht angegeben', (SELECT jsonb_agg(code ORDER BY sort) FROM heating_types_immo WHERE active));
    END IF;
    SELECT * INTO ht FROM heating_types_immo WHERE code = v_type;
    IF NOT FOUND THEN PERFORM immo_raise('param', 'Unbekannte Heizungsart', jsonb_build_object('heating_type_code', v_type)); END IF;
    v_central := COALESCE(CASE WHEN jsonb_typeof(h -> 'central') = 'boolean' THEN (h ->> 'central')::boolean END, NOT COALESCE(ht.is_decentral, false));
    v_exempt := COALESCE(immo_s3_txt(h, 'exemption_code'), 'none');
    IF NOT EXISTS (SELECT 1 FROM heating_exemptions_immo WHERE code = v_exempt) THEN PERFORM immo_raise('param', 'Unbekannte Ausnahme der Heizkostenverordnung', jsonb_build_object('exemption_code', v_exempt)); END IF;
    v_hkv := COALESCE(CASE WHEN jsonb_typeof(h -> 'heizkostenv_applies') = 'boolean' THEN (h ->> 'heizkostenv_applies')::boolean END, v_exempt = 'none');
    v_fuel := COALESCE(immo_s3_txt(h, 'fuel_medium', 'fuel_medium_code'), ht.medium_code);
    v_conn := COALESCE(CASE WHEN jsonb_typeof(hw -> 'connected') = 'boolean' THEN (hw ->> 'connected')::boolean END, immo_s3_txt(hw, 'hot_water_kind_code') = 'central_with_heating', false);
    IF v_conn AND v_meth IS NOT NULL AND NOT EXISTS (SELECT 1 FROM cost_transfer_methods_immo WHERE code = v_meth) THEN PERFORM immo_raise('param', 'Unbekanntes Verfahren der Warmwassertrennung', jsonb_build_object('method_code', v_meth)); END IF;
    -- Verbrauchsanteil: fehlt er, wird er Klärungspunkt (mit Annahme: untere Grenze der Spanne aus den Rechtsparametern)
    IF v_hkv AND v_central AND v_share IS NULL THEN
        v_acc := immo_s3_clar(v_acc, p_ctx, 'heating_key', 'building', v_bld::bigint, 'heating_share', 'Verbrauchsanteil der Heizkosten (§ 7 HeizkostenV) ist nicht angegeben', jsonb_build_array('50', '60', '70'));
        v_as := immo_s3_last_assumption(v_acc);
        IF v_as IS NOT NULL THEN v_share := COALESCE(NULLIF(v_as ->> 'value', '')::numeric, immo_legal_num('heating.heating_consumption_share_min', v_region, v_from)); END IF;
    END IF;
    IF v_hkv AND v_central AND v_share IS NOT NULL THEN
        v_min := immo_legal_num('heating.heating_consumption_share_min', v_region, v_from);
        v_max := immo_legal_num('heating.heating_consumption_share_max', v_region, v_from);
        v_lref := immo_legal_text('heating.heating_consumption_share_min', v_region, v_from) ;
        IF (v_min IS NOT NULL AND v_share < v_min) OR (v_max IS NOT NULL AND v_share > v_max) THEN
            v_acc := immo_s3_find(v_acc, 'blocking', 'HEATING-SHARE-OUT-OF-RANGE', 'Der Verbrauchsanteil der Heizkosten liegt außerhalb der zulässigen Spanne',
                                  (immo_legal_param('heating.heating_consumption_share_min', v_region, v_from)) ->> 'legal_ref', 'Verteilung nur mit bestätigter Abweichung festschreibbar (Kürzungsrecht des Mieters)',
                                  jsonb_build_object('share', v_share, 'min', v_min, 'max', v_max));
        END IF;
    END IF;
    IF v_conn AND v_hwshare IS NOT NULL THEN
        v_min := immo_legal_num('heating.hotwater_consumption_share_min', v_region, v_from);
        v_max := immo_legal_num('heating.hotwater_consumption_share_max', v_region, v_from);
        IF (v_min IS NOT NULL AND v_hwshare < v_min) OR (v_max IS NOT NULL AND v_hwshare > v_max) THEN
            v_acc := immo_s3_find(v_acc, 'blocking', 'HOTWATER-SHARE-OUT-OF-RANGE', 'Der Verbrauchsanteil der Warmwasserkosten liegt außerhalb der zulässigen Spanne',
                                  (immo_legal_param('heating.hotwater_consumption_share_min', v_region, v_from)) ->> 'legal_ref', 'Verteilung nur mit bestätigter Abweichung festschreibbar', jsonb_build_object('share', v_hwshare, 'min', v_min, 'max', v_max));
        END IF;
    END IF;
    -- Anlage
    v_atype := immo_s3_asset_type(v_type);
    IF a IS NOT NULL OR jsonb_typeof(h -> 'asset') = 'boolean' OR immo_pj_bool(h, 'create_asset', true) THEN
        SELECT id INTO v_asset FROM assets_immo WHERE building_id = v_bld AND asset_type_code = v_atype AND valid_to IS NULL
           AND (serial_no IS NOT DISTINCT FROM immo_s3_txt(a, 'serial_no') OR immo_s3_txt(a, 'serial_no') IS NULL) ORDER BY id LIMIT 1;
        v_new := v_asset IS NULL;
        IF v_new THEN
            INSERT INTO assets_immo (building_id, asset_type_code, name, manufacturer, model, serial_no, year_built, installed_on, commissioned_on, power_value, is_remote_readable, valid_from)
            VALUES (v_bld, v_atype, COALESCE(immo_s3_txt(a, 'name'), ht.name), immo_s3_txt(a, 'manufacturer'), immo_s3_txt(a, 'model'), immo_s3_txt(a, 'serial_no'), immo_s3_int(a, 'year_built'),
                    immo_s3_date(a, 'installed_on'), immo_s3_date(a, 'commissioned_on'), immo_s3_num(a, 'power_value'), CASE WHEN jsonb_typeof(h -> 'remote_readable_complete') = 'boolean' THEN (h ->> 'remote_readable_complete')::boolean END,
                    COALESCE(immo_s3_date(a, 'valid_from'), v_from)) RETURNING id INTO v_asset;
        END IF;
        v_acc := immo_s3_cnt(v_acc, 'assets', v_new);
        v_acc := immo_s3_setid(v_acc, 'assets', 'heating', v_asset);
        IF immo_pj_bool(p_ctx, 'obligations', true) THEN v_acc := immo_s3_obligations(v_acc, p_ctx, v_asset, v_bld); END IF;
    END IF;
    -- Zusätzliche Zähler der Heizung (Brennstoff, Wärmemenge, Heizkostenverteiler je Einheit): Medienblöcke
    FOR mm IN SELECT value FROM jsonb_array_elements(immo_s3_arr(h, 'meters')) LOOP v_acc := immo_s3_medium(v_acc, p_ctx, mm); END LOOP;
    -- Stromzähler der Wärmepumpe
    IF v_pm IS NOT NULL THEN
        v_acc := immo_s3_point(v_acc, p_ctx, jsonb_build_object('key', COALESCE(immo_s3_txt(v_pm, 'key', 'code'), 'HEAT-PUMP-POWER'), 'medium', 'electricity', 'class', 'heat_pump_power', 'name', 'Strom Wärmepumpe',
                                                                'assign', jsonb_build_object('target', 'building', 'cost_type_code', 'heating_power')) || v_pm);
        v_pmid := (v_acc ->> 'last_id')::integer;
        v_acc := immo_s3_step(v_acc, 'media');
    END IF;
    IF ht.is_heat_pump AND NOT immo_pj_bool(h, 'heat_measurement', v_pmid IS NOT NULL) THEN
        v_deadline := immo_legal_date('heating.heat_pump_measurement_deadline', v_region, v_from);
        v_acc := immo_s3_find(v_acc, 'warning', 'HEAT-PUMP-NO-MEASUREMENT', 'Bei der Wärmepumpe ist keine Wärme- oder Strommessung erfasst',
                              (immo_legal_param('heating.heat_pump_measurement_deadline', v_region, v_from)) ->> 'legal_ref', 'Erfassung bis zur Frist nachrüsten, sonst entfällt die verbrauchsabhängige Verteilung', jsonb_build_object('deadline', v_deadline));
    END IF;
    IF COALESCE(immo_pj_bool(h, 'is_monovalent_heat_pump', false), false) THEN v_corr := immo_legal_num('heating.hw_factor_heat_pump_mono', v_region, v_from); END IF;
    -- Konfiguration (eine je Haus und Beginn)
    SELECT id INTO v_cfg FROM heating_configs_immo WHERE building_id = v_bld AND valid_from = v_from AND heating_type_code = v_type ORDER BY id LIMIT 1;
    IF v_cfg IS NULL THEN
        IF v_conn AND v_meth IS NOT NULL AND NOT EXISTS (SELECT 1 FROM cost_transfer_methods_immo WHERE code = v_meth) THEN PERFORM immo_raise('param', 'Unbekanntes Verfahren der Warmwassertrennung', jsonb_build_object('method_code', v_meth)); END IF;
        INSERT INTO heating_configs_immo (building_id, name, heating_type_code, fuel_medium_code, is_central, heizkostenv_applies, exemption_code, consumption_share_pct, hw_connected, hw_consumption_share_pct,
                                          hw_method_code, hw_fixed_pct, hw_temp_c, hw_correction_factor, is_monovalent_heat_pump, heat_pump_since, remote_readable_complete, co2_model_code,
                                          co2_tenant_self_supplied, user_groups_separate, valid_from, extra)
        VALUES (v_bld, COALESCE(immo_s3_txt(h, 'name'), ht.name), v_type, v_fuel, v_central, v_hkv, v_exempt, v_share, v_conn, v_hwshare,
                CASE WHEN v_conn THEN v_meth END, immo_s3_num(hw, 'fixed_pct', 'hw_fixed_pct'), immo_s3_num(hw, 'temp_c'), COALESCE(immo_s3_num(hw, 'correction_factor'), v_corr),
                COALESCE(immo_pj_bool(h, 'is_monovalent_heat_pump', false), false), immo_s3_date(h, 'heat_pump_since'),
                CASE WHEN jsonb_typeof(h -> 'remote_readable_complete') = 'boolean' THEN (h ->> 'remote_readable_complete')::boolean END, immo_s3_txt(h, 'co2_model_code'),
                COALESCE(immo_pj_bool(h, 'co2_tenant_self_supplied', false), false), COALESCE(immo_pj_bool(h, 'user_groups_separate', false), false), v_from,
                jsonb_build_object('consumption_capture', immo_s3_txt(h, 'consumption_capture'), 'setup_tag', p_ctx ->> 'tag')) RETURNING id INTO v_cfg;
        v_acc := immo_s3_cnt(v_acc, 'heating_configs', true);
    ELSE
        v_acc := immo_s3_cnt(v_acc, 'heating_configs', false);
    END IF;
    v_acc := immo_s3_setid(v_acc, 'heating', COALESCE(p_ctx ->> 'bkey', 'H'), v_cfg);
    v_acc := immo_s3_step(v_acc, 'heating');
    IF v_conn THEN v_acc := immo_s3_step(v_acc, 'hot_water'); END IF;
    IF immo_s3_txt(h, 'co2_model_code') IS NULL AND COALESCE((SELECT is_fossil_fuel FROM media_immo WHERE code = v_fuel), false) THEN
        v_acc := immo_s3_clar(v_acc, p_ctx, 'heating_key', 'building', v_bld::bigint, 'co2_model', 'Das CO2-Modell der Kostenaufteilung (CO2KostAufG) ist für die fossile Heizung nicht angegeben', NULL, false);
    END IF;
    -- Warmwasser: Kostenübertrag aus der Heizung, nur mit festgelegtem Verfahren und den dafür nötigen Zählern
    IF v_conn THEN
        v_num := immo_s3_pid(v_acc, p_ctx, immo_s3_txt(hw, 'heat_meter'));
        v_den := immo_s3_pid(v_acc, p_ctx, immo_s3_txt(hw, 'total_heat_meter'));
        v_vol := immo_s3_pid(v_acc, p_ctx, immo_s3_txt(hw, 'volume_meter'));
        IF v_meth IS NULL THEN
            v_acc := immo_s3_clar(v_acc, p_ctx, 'heating_key', 'building', v_bld::bigint, 'hot_water_method', 'Das Verfahren zur Trennung der Warmwasserkosten von den Heizkosten (§ 9 HeizkostenV) ist nicht angegeben',
                                  (SELECT jsonb_agg(code ORDER BY sort) FROM cost_transfer_methods_immo WHERE active));
        ELSIF v_meth = 'meter_ratio' AND (v_num IS NULL OR v_den IS NULL) THEN
            v_acc := immo_s3_clar(v_acc, p_ctx, 'meter_assignment', 'building', v_bld::bigint, 'hot_water_meters', 'Für die Warmwassertrennung nach Zählerverhältnis fehlen der Wärmemengenzähler Warmwasser und/oder der Gesamtwärmezähler');
        ELSIF v_meth = 'formula_volume' AND v_vol IS NULL THEN
            v_acc := immo_s3_clar(v_acc, p_ctx, 'meter_assignment', 'building', v_bld::bigint, 'hot_water_volume', 'Für die Warmwassertrennung nach Volumen fehlt der Warmwasserzähler (volume_meter)');
        ELSIF EXISTS (SELECT 1 FROM cost_types_immo WHERE code = 'heating_common') AND EXISTS (SELECT 1 FROM cost_types_immo WHERE code = 'hot_water') THEN
            SELECT id INTO v_tid FROM cost_transfers_immo WHERE building_id = v_bld AND from_cost_type_code = COALESCE(immo_s3_txt(hw, 'from_cost_type_code'), 'heating_common') AND to_cost_type_code = COALESCE(immo_s3_txt(hw, 'to_cost_type_code'), 'hot_water') AND valid_from = v_from ORDER BY id LIMIT 1;
            IF v_tid IS NULL THEN
                INSERT INTO cost_transfers_immo (building_id, from_cost_type_code, to_cost_type_code, remainder_cost_type_code, method_code, pct, point_num_id, point_den_id, params, legal_ref, valid_from)
                VALUES (v_bld, COALESCE(immo_s3_txt(hw, 'from_cost_type_code'), 'heating_common'), COALESCE(immo_s3_txt(hw, 'to_cost_type_code'), 'hot_water'), immo_s3_txt(hw, 'remainder_cost_type_code'), v_meth,
                        immo_s3_num(hw, 'fixed_pct', 'hw_fixed_pct'), v_num, v_den, jsonb_strip_nulls(jsonb_build_object('volume_point_id', v_vol)), (SELECT legal_ref FROM cost_transfer_methods_immo WHERE code = v_meth), v_from);
                v_acc := immo_s3_cnt(v_acc, 'cost_transfers', true);
            ELSE
                v_acc := immo_s3_cnt(v_acc, 'cost_transfers', false);
            END IF;
        END IF;
        IF v_vol IS NOT NULL THEN UPDATE heating_configs_immo SET hw_volume_point_id = v_vol WHERE id = v_cfg AND hw_volume_point_id IS DISTINCT FROM v_vol; END IF;
        IF v_num IS NOT NULL THEN UPDATE heating_configs_immo SET hw_heat_point_id = v_num WHERE id = v_cfg AND hw_heat_point_id IS DISTINCT FROM v_num; END IF;
        IF v_den IS NOT NULL THEN UPDATE heating_configs_immo SET heat_total_point_id = v_den WHERE id = v_cfg AND heat_total_point_id IS DISTINCT FROM v_den; END IF;
    END IF;
    RETURN v_acc;
END
$$;

COMMENT ON FUNCTION immo_s3_asset_type(text) IS 'Haus anlegen: Anlagentyp zu einer Heizungsart (gleicher Code, sonst Zuordnung der Katalogwerte)';
COMMENT ON FUNCTION immo_s3_obligations(jsonb, jsonb, integer, integer) IS 'Haus anlegen: leitet die Pflichten einer Anlage ab (Pflichtenkalender) und legt die fehlenden, zutreffenden an';
COMMENT ON FUNCTION immo_s3_heating(jsonb, jsonb, jsonb, jsonb) IS 'Haus anlegen: Heizung und Warmwasser (Anlage, Konfiguration, Wärmepumpenzähler, Kostenübertrag); Anteile werden gegen die Rechtsparameter geprüft, Fehlendes wird Klärungspunkt';

-- ---------------------------------------------------------------------------
-- F  Kostenarten mit Verteilregeln je Abrechnungskreis, Lieferverträge (Kopfdaten)
-- ---------------------------------------------------------------------------

-- Kennzahl für eine Verteilung sicherstellen: gibt es sie an den Einheiten des Hauses, gilt sie; sonst wird die Abrechnungs- oder beheizte Fläche aus der
-- Wohnfläche (Wohnen) bzw. Nutzfläche (sonst) abgeleitet und im Sammler unter derived vermerkt. Liefert den tatsächlich verwendbaren Kennzahlcode oder NULL.
CREATE OR REPLACE FUNCTION immo_s3_ensure_metric(p_acc jsonb, p_ctx jsonb, p_metric text, OUT o_acc jsonb, OUT o_metric text) LANGUAGE plpgsql AS $$
DECLARE
    v_bld  integer := (p_ctx ->> 'building_id')::integer;
    v_from date := COALESCE((p_ctx ->> 'effective_from')::date, CURRENT_DATE);
    r      record;
    v_n    integer := 0;
    v_cand text;
BEGIN
    o_acc := p_acc;
    o_metric := NULL;
    IF p_metric IS NULL THEN RETURN; END IF;
    IF EXISTS (SELECT 1 FROM unit_metrics_immo m JOIN units_immo u ON u.id = m.unit_id WHERE u.building_id = v_bld AND m.metric_type_code = p_metric AND m.valid_to IS NULL) THEN
        o_metric := p_metric; RETURN;
    END IF;
    IF p_metric IN ('billing_area', 'heated_area') THEN
        FOR r IN SELECT u.id, u.name, COALESCE(lm.value, um.value) AS v, CASE WHEN lm.value IS NOT NULL THEN 'living_area' ELSE 'usable_area' END AS src
                   FROM units_immo u
                   LEFT JOIN unit_metrics_immo lm ON lm.unit_id = u.id AND lm.metric_type_code = 'living_area' AND lm.valid_to IS NULL
                   LEFT JOIN unit_metrics_immo um ON um.unit_id = u.id AND um.metric_type_code = 'usable_area' AND um.valid_to IS NULL
                  WHERE u.building_id = v_bld AND u.valid_to IS NULL AND COALESCE(lm.value, um.value) IS NOT NULL LOOP
            INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, measure_unit_code, source_code, source_ref, valid_from)
            VALUES (p_metric, r.id, r.v, (SELECT measure_unit_code FROM metric_types_immo WHERE code = p_metric), 'manual', 'setup:derived:' || r.src, v_from);
            v_n := v_n + 1;
        END LOOP;
        IF v_n > 0 THEN
            o_acc := immo_s3_push(o_acc, 'derived', jsonb_build_object('metric_type_code', p_metric, 'units', v_n, 'text', 'Kennzahl aus Wohnfläche (Wohnen) bzw. Nutzfläche (sonst) abgeleitet; je Einheit überschreibbar'));
            o_metric := p_metric; RETURN;
        END IF;
    END IF;
    RETURN;
END
$$;

-- Wurzel der Kostenartenhierarchie (heating, hot_water, ...)
CREATE OR REPLACE FUNCTION immo_s3_cost_root(p_code text) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE v text := p_code; v_p text; v_n integer := 0;
BEGIN
    LOOP
        SELECT parent_code INTO v_p FROM cost_types_immo WHERE code = v;
        EXIT WHEN v_p IS NULL OR v_n > 8;
        v := v_p; v_n := v_n + 1;
    END LOOP;
    RETURN v;
END
$$;

-- Verteilregel für eine Kostenart im Abrechnungskreis: Teile aus Angabe oder Katalogvorschlag, abhängig von den Daten (Zähler vorhanden, Heizungskonfiguration,
-- Flächen). Nie eine stille Annahme: ohne Zähler fällt die Regel auf eine Kennzahl zurück UND erzeugt einen Klärungspunkt.
-- c: {cost_type_code, key_type_code?, metric_type_code?, meter_class_code?, calc_profile_code?, time_basis_code?, vacancy_mode_code?, parts?[], exclude?[], factors?{}, weights?{},
--     direct_unit?, flat_amount?, missing_meter_policy_code?}
CREATE OR REPLACE FUNCTION immo_s3_rule(p_acc jsonb, p_ctx jsonb, c jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc    jsonb := p_acc;
    v_code   text := immo_s3_txt(c, 'cost_type_code', 'code');
    v_bld    integer := (p_ctx ->> 'building_id')::integer;
    v_grp    integer := (p_ctx ->> 'group_id')::integer;
    v_from   date := COALESCE(immo_s3_date(c, 'valid_from'), (p_ctx ->> 'effective_from')::date, CURRENT_DATE);
    ct       cost_types_immo%ROWTYPE;
    v_prof   text := COALESCE(immo_s3_txt(c, 'calc_profile_code'), 'legal');
    v_rule   integer;
    v_root   text;
    v_cfg    heating_configs_immo%ROWTYPE;
    v_key    text;
    v_metric text;
    v_class  text;
    v_parts  jsonb := '[]'::jsonb;
    pt       jsonb;
    v_part   integer;
    v_i      integer := 0;
    v_share  numeric;
    v_have   boolean;
    v_res    boolean;
    v_com    boolean;
    e        jsonb;
    k        text;
    v_unit   integer;
    v_keyname text;
    v_txt    text;
    v_ok     boolean;
BEGIN
    SELECT * INTO ct FROM cost_types_immo WHERE code = v_code AND active;
    IF NOT FOUND THEN PERFORM immo_raise('param', 'Unbekannte oder abgeschaltete Kostenart', jsonb_build_object('cost_type_code', v_code)); END IF;
    IF v_grp IS NULL THEN RETURN immo_s3_warn(v_acc, 'rule_without_group', 'Ohne Abrechnungskreis wird keine Verteilregel angelegt', jsonb_build_object('cost_type_code', v_code)); END IF;
    IF ct.billing_mode_code = 'info_only' OR (NOT ct.allocable_residential AND NOT ct.allocable_commercial AND ct.billing_mode_code <> 'direct') THEN
        RETURN immo_s3_find(v_acc, 'info', 'COST-NOT-ALLOCABLE', 'Die Kostenart "' || ct.name || '" ist nicht umlagefähig oder nur zur Information; es wird keine Verteilregel angelegt',
                            COALESCE(ct.legal_ref, '§ 556 BGB, BetrKV'), 'Kosten trägt der Vermieter', jsonb_build_object('cost_type_code', v_code));
    END IF;
    SELECT id INTO v_rule FROM alloc_rules_immo WHERE billing_group_id = v_grp AND cost_type_code = v_code AND calc_profile_code = v_prof AND valid_from = v_from ORDER BY id LIMIT 1;
    IF v_rule IS NOT NULL THEN
        v_acc := immo_s3_cnt(v_acc, 'alloc_rules', false);
        v_acc := immo_s3_setid(v_acc, 'rules', COALESCE(p_ctx ->> 'bkey', '') || '/' || v_code, v_rule);
        RETURN immo_s3_step(v_acc, 'cost_types');
    END IF;
    v_root := immo_s3_cost_root(v_code);
    SELECT * INTO v_cfg FROM heating_configs_immo WHERE building_id = v_bld AND valid_from <= v_from AND (valid_to IS NULL OR valid_to >= v_from) ORDER BY valid_from DESC, id DESC LIMIT 1;
    v_key := immo_s3_txt(c, 'key_type_code');
    v_metric := immo_s3_txt(c, 'metric_type_code');
    v_class := COALESCE(immo_s3_txt(c, 'meter_class_code'), ct.default_meter_class_code);

    IF jsonb_typeof(c -> 'parts') = 'array' THEN
        v_parts := c -> 'parts';
    ELSIF v_root IN ('heating', 'hot_water') AND ct.default_key_type_code = 'consumption' AND v_key IS NULL AND v_cfg.id IS NOT NULL AND v_cfg.heizkostenv_applies AND COALESCE(v_cfg.is_central, true) THEN
        -- Heiz- und Warmwasserkosten nach HeizkostenV: Grundkosten nach Fläche, Rest nach Verbrauch; der Anteil kommt aus der Konfiguration
        v_share := CASE WHEN v_root = 'hot_water' THEN COALESCE(v_cfg.hw_consumption_share_pct, v_cfg.consumption_share_pct) ELSE v_cfg.consumption_share_pct END;
        IF v_share IS NULL THEN
            RETURN immo_s3_find(v_acc, 'warning', 'HEATING-RULE-SKIPPED', 'Für die Kostenart "' || ct.name || '" wurde keine Verteilregel angelegt, weil der Verbrauchsanteil ungeklärt ist (siehe Klärungspunkt)',
                                '§ 7 und § 8 HeizkostenV', 'Regel nach Beantwortung des Klärungspunkts anlegen', jsonb_build_object('cost_type_code', v_code));
        END IF;
        SELECT o_acc, o_metric INTO v_acc, v_metric FROM immo_s3_ensure_metric(v_acc, p_ctx, COALESCE(v_metric, ct.default_metric_type_code, 'heated_area'));
        IF v_metric IS NULL THEN
            RETURN immo_s3_find(v_acc, 'warning', 'RULE-NO-AREA', 'Für die Kostenart "' || ct.name || '" fehlen die Flächen der Einheiten; keine Verteilregel angelegt', '§ 7 HeizkostenV', NULL, jsonb_build_object('cost_type_code', v_code));
        END IF;
        v_parts := jsonb_build_array(
            jsonb_build_object('part_role_code', CASE WHEN v_root = 'hot_water' THEN 'hot_water_base' ELSE 'heating_base' END, 'share_kind_code', 'pct_of_original', 'share_value', 100 - v_share,
                               'key_type_code', 'metric', 'metric_type_code', v_metric),
            jsonb_build_object('part_role_code', CASE WHEN v_root = 'hot_water' THEN 'hot_water_consumption' ELSE 'heating_consumption' END, 'share_kind_code', 'pct_of_original', 'share_value', v_share,
                               'key_type_code', 'consumption', 'meter_class_code', v_class));
        IF v_root = 'hot_water' AND v_cfg.hw_consumption_share_pct IS NULL THEN
            v_acc := immo_s3_warn(v_acc, 'hotwater_share_from_heating', 'Der Verbrauchsanteil der Warmwasserkosten wurde dem der Heizung gleichgesetzt (§ 8 HeizkostenV: gleiche Spanne); bitte prüfen',
                                  jsonb_build_object('cost_type_code', v_code, 'share', v_share));
        END IF;
    ELSE
        v_key := COALESCE(v_key, ct.default_key_type_code, 'metric');
        IF v_key = 'consumption' AND immo_s3_txt(c, 'key_type_code') IS NULL THEN
            v_have := EXISTS (SELECT 1 FROM meter_points_immo mp WHERE mp.meter_class_code = v_class AND mp.valid_to IS NULL
                                 AND (mp.building_id = v_bld OR mp.unit_id IN (SELECT id FROM units_immo WHERE building_id = v_bld) OR mp.plot_id IN (SELECT plot_id FROM plot_buildings_immo WHERE building_id = v_bld)))
                      OR (v_root IN ('heating', 'hot_water') AND v_cfg.id IS NOT NULL);
            IF NOT v_have THEN
                v_acc := immo_s3_clar(v_acc, p_ctx, 'cost_allocation_key', 'building', v_bld::bigint, 'ct:' || v_code, 'Für "' || ct.name || '" gibt es keinen Zähler im Haus; nach welchem Schlüssel soll verteilt werden? (vorläufig: Fläche)',
                                      jsonb_build_array('living_area', 'billing_area', 'persons', 'equal'));
                v_key := 'metric';
                v_metric := NULL;
            END IF;
        END IF;
        IF v_key = 'metric' THEN
            SELECT o_acc, o_metric INTO v_acc, v_metric FROM immo_s3_ensure_metric(v_acc, p_ctx, COALESCE(v_metric, ct.default_metric_type_code, 'billing_area'));
            IF v_metric IS NULL AND COALESCE(immo_s3_txt(c, 'metric_type_code'), ct.default_metric_type_code, 'billing_area') <> 'living_area' THEN
                SELECT o_acc, o_metric INTO v_acc, v_metric FROM immo_s3_ensure_metric(v_acc, p_ctx, 'living_area');
            END IF;
            IF v_metric IS NULL THEN
                RETURN immo_s3_find(v_acc, 'warning', 'RULE-NO-AREA', 'Für die Kostenart "' || ct.name || '" fehlen die Kennzahlen der Einheiten (Fläche, Personen); keine Verteilregel angelegt',
                                    '§ 556a Abs. 1 BGB', 'Flächen erfassen und die Einrichtung wiederholen', jsonb_build_object('cost_type_code', v_code));
            END IF;
        END IF;
        v_unit := NULL;
        IF v_key = 'direct' THEN
            v_unit := immo_s3_unit_id(v_acc, c -> 'direct_unit');
            IF v_unit IS NULL THEN
                RETURN immo_s3_warn(v_acc, 'rule_needs_unit', 'Die Kostenart wird direkt einer Einheit zugerechnet; direct_unit fehlt, deshalb keine Verteilregel', jsonb_build_object('cost_type_code', v_code));
            END IF;
        END IF;
        IF v_key = 'flat_per_unit' AND immo_s3_num(c, 'flat_amount') IS NULL THEN
            RETURN immo_s3_warn(v_acc, 'rule_needs_amount', 'Für den Festbetrag je Einheit fehlt flat_amount; keine Verteilregel', jsonb_build_object('cost_type_code', v_code));
        END IF;
        v_parts := jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('part_role_code', 'general', 'share_kind_code', 'remainder', 'key_type_code', v_key, 'metric_type_code', v_metric,
                       'meter_class_code', CASE WHEN v_key = 'consumption' THEN v_class END, 'direct_unit_id', v_unit, 'flat_amount', immo_s3_num(c, 'flat_amount'),
                       'missing_meter_policy_code', CASE WHEN v_key = 'consumption' THEN immo_s3_txt(c, 'missing_meter_policy_code') END)));
    END IF;

    -- Regel und Teile anlegen
    INSERT INTO alloc_rules_immo (billing_group_id, cost_type_code, name, calc_profile_code, time_basis_code, vacancy_mode_code, key_text, valid_from, extra)
    VALUES (v_grp, v_code, COALESCE(immo_s3_txt(c, 'name'), ct.name), v_prof, COALESCE(immo_s3_txt(c, 'time_basis_code'), ct.default_time_basis_code, 'days'),
            COALESCE(immo_s3_txt(c, 'vacancy_mode_code'), 'landlord_bears'),
            (SELECT string_agg(COALESCE((SELECT name FROM alloc_key_types_immo WHERE code = x ->> 'key_type_code'), x ->> 'key_type_code') ||
                                COALESCE(' (' || (SELECT name FROM metric_types_immo WHERE code = x ->> 'metric_type_code') || ')', ''), ' + ' ORDER BY ord) FROM jsonb_array_elements(v_parts) WITH ORDINALITY y(x, ord)),
            v_from, jsonb_build_object('setup_tag', p_ctx ->> 'tag')) RETURNING id INTO v_rule;
    v_acc := immo_s3_cnt(v_acc, 'alloc_rules', true);
    v_acc := immo_s3_setid(v_acc, 'rules', COALESCE(p_ctx ->> 'bkey', '') || '/' || v_code, v_rule);
    FOR pt IN SELECT value FROM jsonb_array_elements(v_parts) LOOP
        v_i := v_i + 1;
        INSERT INTO alloc_rule_parts_immo (rule_id, sort, part_role_code, share_kind_code, share_value, key_type_code, metric_type_code, meter_class_code, direct_unit_id, flat_amount, missing_meter_policy_code,
                                           tenancy_split_code, time_weighted)
        VALUES (v_rule, v_i * 10, COALESCE(immo_s3_txt(pt, 'part_role_code'), 'general'), COALESCE(immo_s3_txt(pt, 'share_kind_code'), 'remainder'), immo_s3_num(pt, 'share_value'),
                COALESCE(immo_s3_txt(pt, 'key_type_code'), 'metric'), immo_s3_txt(pt, 'metric_type_code'), immo_s3_txt(pt, 'meter_class_code'), immo_s3_int(pt, 'direct_unit_id'), immo_s3_num(pt, 'flat_amount'),
                immo_s3_txt(pt, 'missing_meter_policy_code'), COALESCE(immo_s3_txt(pt, 'tenancy_split_code'), 'by_days'), COALESCE(immo_pj_bool(pt, 'time_weighted', false), false))
        RETURNING id INTO v_part;
        v_acc := immo_s3_cnt(v_acc, 'alloc_rule_parts', true);
        -- Nicht umlagefähig für eine Nutzungsklasse (BetrKV): Ausschluss mit Begründung, nur wenn solche Einheiten im Haus vorhanden sind
        v_res := EXISTS (SELECT 1 FROM units_immo u JOIN unit_types_immo t ON t.code = u.unit_type_code WHERE u.building_id = v_bld AND u.valid_to IS NULL AND t.usage_class_code = 'residential');
        v_com := EXISTS (SELECT 1 FROM units_immo u JOIN unit_types_immo t ON t.code = u.unit_type_code WHERE u.building_id = v_bld AND u.valid_to IS NULL AND t.usage_class_code = 'commercial');
        IF NOT ct.allocable_residential AND v_res THEN
            INSERT INTO alloc_rule_part_scopes_immo (part_id, usage_class_code, is_included, factor, reason, valid_from) VALUES (v_part, 'residential', false, 0, 'Nicht umlagefähig auf Wohnraum laut Kostenartenkatalog (' || COALESCE(ct.legal_ref, 'BetrKV') || ')', v_from);
            v_acc := immo_s3_cnt(v_acc, 'alloc_rule_part_scopes', true);
        END IF;
        IF NOT ct.allocable_commercial AND v_com THEN
            INSERT INTO alloc_rule_part_scopes_immo (part_id, usage_class_code, is_included, factor, reason, valid_from) VALUES (v_part, 'commercial', false, 0, 'Nicht umlagefähig auf Gewerbe laut Kostenartenkatalog (' || COALESCE(ct.legal_ref, 'BetrKV') || ')', v_from);
            v_acc := immo_s3_cnt(v_acc, 'alloc_rule_part_scopes', true);
        END IF;
        -- Ausschlüsse und Faktoren je Einheit
        FOR e IN SELECT value FROM jsonb_array_elements(immo_s3_arr(c, 'exclude')) LOOP
            v_unit := immo_s3_unit_id(v_acc, CASE WHEN jsonb_typeof(e) = 'object' THEN e -> 'unit' ELSE e END);
            IF v_unit IS NULL THEN PERFORM immo_raise('not_found', 'Einheit des Ausschlusses nicht gefunden', jsonb_build_object('cost_type_code', v_code, 'unit', e)); END IF;
            v_txt := CASE WHEN jsonb_typeof(e) = 'object' THEN immo_s3_txt(e, 'reason') END;
            IF v_txt IS NULL THEN v_acc := immo_s3_warn(v_acc, 'exclusion_without_reason', 'Der Ausschluss einer Einheit braucht eine Begründung', jsonb_build_object('cost_type_code', v_code, 'unit_id', v_unit)); END IF;
            INSERT INTO alloc_rule_part_scopes_immo (part_id, unit_id, is_included, factor, reason, valid_from) VALUES (v_part, v_unit, false, 0, v_txt, v_from);
            v_acc := immo_s3_cnt(v_acc, 'alloc_rule_part_scopes', true);
        END LOOP;
        IF jsonb_typeof(c -> 'factors') = 'object' THEN
            FOR k IN SELECT jsonb_object_keys(c -> 'factors') LOOP
                v_unit := immo_s3_unit_id(v_acc, to_jsonb(k));
                IF v_unit IS NULL THEN PERFORM immo_raise('not_found', 'Einheit des Faktors nicht gefunden', jsonb_build_object('cost_type_code', v_code, 'unit', k)); END IF;
                INSERT INTO alloc_rule_part_scopes_immo (part_id, unit_id, is_included, factor, reason, valid_from) VALUES (v_part, v_unit, true, (c -> 'factors' ->> k)::numeric, 'Gewichtung laut Vorgabe', v_from);
                v_acc := immo_s3_cnt(v_acc, 'alloc_rule_part_scopes', true);
            END LOOP;
        END IF;
        IF COALESCE(immo_s3_txt(pt, 'key_type_code'), '') = 'fixed_weights' AND jsonb_typeof(c -> 'weights') = 'object' THEN
            FOR k IN SELECT jsonb_object_keys(c -> 'weights') LOOP
                v_unit := immo_s3_unit_id(v_acc, to_jsonb(k));
                IF v_unit IS NULL THEN PERFORM immo_raise('not_found', 'Einheit des Gewichts nicht gefunden', jsonb_build_object('cost_type_code', v_code, 'unit', k)); END IF;
                INSERT INTO alloc_rule_part_weights_immo (part_id, unit_id, weight, valid_from) VALUES (v_part, v_unit, (c -> 'weights' ->> k)::numeric, v_from);
                v_acc := immo_s3_cnt(v_acc, 'alloc_rule_part_weights', true);
            END LOOP;
        END IF;
    END LOOP;
    IF ct.needs_contract_clause THEN
        v_acc := immo_s3_find(v_acc, 'info', 'COST-NEEDS-CLAUSE', 'Die Kostenart "' || ct.name || '" ist nur umlagefähig, wenn der Mietvertrag es ausdrücklich vorsieht',
                              COALESCE(ct.legal_ref, '§ 556 Abs. 1 BGB'), 'Vertragsklausel je Mietvertrag prüfen', jsonb_build_object('cost_type_code', v_code));
    END IF;
    RETURN immo_s3_step(v_acc, 'cost_types');
END
$$;

-- Lieferverträge (nur Kopfdaten): Vertrag mit Versorger, Versorgungsdetail und Zuordnung zu Messstellen. Tarife und Preisstände pflegt die Tarifverwaltung.
-- c: {key, medium, contract_no, supplier:{party_id|name}, supplier_party_id, tariff_name, tariff_type_code, customer_no, valid_from, valid_to, malo_id, melo_id, prepayment_amount,
--     prepayment_interval_code, expected_quantity, points:[Schlüssel]}; ohne points: alle Messstellen des Mediums im Haus, die der Vermieter hält und noch keinen Vertrag haben
CREATE OR REPLACE FUNCTION immo_s3_supply(p_acc jsonb, p_ctx jsonb, c jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc    jsonb := p_acc;
    v_med    text := immo_s3_txt(c, 'medium', 'medium_code');
    v_owner  integer := (p_ctx ->> 'owner_id')::integer;
    v_oparty integer;
    v_bld    integer := (p_ctx ->> 'building_id')::integer;
    v_from   date := COALESCE(immo_s3_date(c, 'valid_from'), (p_ctx ->> 'effective_from')::date, CURRENT_DATE);
    v_no     text;
    v_cid    integer;
    v_new    boolean;
    v_sup    integer;
    v_res    jsonb;
    v_parties jsonb;
    k        text;
    v_pid    integer;
    r        record;
    v_pts    integer[] := ARRAY[]::integer[];
BEGIN
    IF v_med IS NULL OR NOT EXISTS (SELECT 1 FROM media_immo WHERE code = v_med) THEN PERFORM immo_raise('param', 'Der Liefervertrag braucht ein bekanntes Medium', jsonb_build_object('medium', v_med)); END IF;
    IF v_owner IS NULL THEN RETURN immo_s3_warn(v_acc, 'supply_without_owner', 'Ein Liefervertrag braucht den Eigentümer; der Vertrag wurde nicht angelegt', jsonb_build_object('medium', v_med)); END IF;
    SELECT party_id INTO v_oparty FROM owners_immo WHERE id = v_owner;
    v_no := COALESCE(immo_s3_txt(c, 'contract_no'), 'VS-' || (p_ctx ->> 'tag') || '-' || v_med);
    SELECT id INTO v_cid FROM contracts_immo WHERE contract_no = v_no AND contract_type_code = 'utility_supply' ORDER BY id LIMIT 1;
    v_new := v_cid IS NULL;
    v_acc := immo_s3_party(v_acc, p_ctx, COALESCE(immo_s3_obj(c, 'supplier'), jsonb_build_object('party_id', immo_s3_int(c, 'supplier_party_id'))), 'company', true);
    v_sup := (v_acc ->> 'last_id')::integer;
    v_parties := CASE WHEN v_sup IS NOT NULL THEN jsonb_build_array(jsonb_build_object('party_id', v_sup, 'role_type_code', 'supplier', 'valid_from', v_from)) ELSE '[]'::jsonb END ||
                 jsonb_build_array(jsonb_build_object('party_id', v_oparty, 'role_type_code', 'client', 'is_primary', true, 'valid_from', v_from));
    IF v_sup IS NULL THEN v_acc := immo_s3_clar(v_acc, p_ctx, 'contract_missing', 'building', v_bld::bigint, 'supply:' || v_med, 'Der Versorger für ' || v_med || ' ist nicht angegeben', NULL, false); END IF;
    v_res := immo_lease_save(jsonb_build_object('contract_id', v_cid,
              'contract', jsonb_build_object('contract_type_code', 'utility_supply', 'owner_id', v_owner, 'valid_from', v_from, 'valid_to', immo_s3_date(c, 'valid_to'),
                                             'status_code', COALESCE(immo_s3_txt(c, 'status_code'), 'active'), 'contract_no', v_no),
              'parties', v_parties));
    v_cid := (v_res ->> 'contract_id')::integer;
    INSERT INTO supply_contracts_immo (contract_id, medium_code, supplier_party_id, tariff_name, tariff_type_code, customer_no, malo_id, melo_id, prepayment_amount, prepayment_interval_code, expected_quantity, price_guarantee_until)
    VALUES (v_cid, v_med, v_sup, immo_s3_txt(c, 'tariff_name'), immo_s3_txt(c, 'tariff_type_code'), immo_s3_txt(c, 'customer_no'), immo_s3_txt(c, 'malo_id'), immo_s3_txt(c, 'melo_id'),
            immo_s3_num(c, 'prepayment_amount'), immo_s3_txt(c, 'prepayment_interval_code'), immo_s3_num(c, 'expected_quantity'), immo_s3_date(c, 'price_guarantee_until'))
    ON CONFLICT (contract_id) DO NOTHING;
    v_acc := immo_s3_cnt(v_acc, 'supply_contracts', v_new);
    v_acc := immo_s3_setid(v_acc, 'supply_contracts', COALESCE(immo_s3_txt(c, 'key'), v_med), v_cid);
    IF jsonb_typeof(c -> 'points') = 'array' THEN
        FOR k IN SELECT jsonb_array_elements_text(c -> 'points') LOOP
            v_pid := immo_s3_pid(v_acc, p_ctx, k);
            IF v_pid IS NULL THEN PERFORM immo_raise('not_found', 'Messstelle des Liefervertrags nicht gefunden', jsonb_build_object('point', k)); END IF;
            v_pts := v_pts || v_pid;
        END LOOP;
    ELSE
        FOR r IN SELECT mp.id FROM meter_points_immo mp WHERE mp.medium_code = v_med AND mp.supply_party_code = 'landlord' AND mp.point_kind_code = 'physical' AND mp.valid_to IS NULL
                    AND (mp.building_id = v_bld OR mp.unit_id IN (SELECT id FROM units_immo WHERE building_id = v_bld))
                    AND NOT EXISTS (SELECT 1 FROM supply_contract_points_immo sp WHERE sp.meter_point_id = mp.id AND sp.valid_to IS NULL) ORDER BY mp.id LOOP
            v_pts := v_pts || r.id;
        END LOOP;
    END IF;
    FOREACH v_pid IN ARRAY v_pts LOOP
        IF NOT EXISTS (SELECT 1 FROM supply_contract_points_immo WHERE contract_id = v_cid AND meter_point_id = v_pid AND valid_from = v_from) THEN
            INSERT INTO supply_contract_points_immo (contract_id, meter_point_id, valid_from) VALUES (v_cid, v_pid, v_from);
            v_acc := immo_s3_cnt(v_acc, 'supply_contract_points', true);
        ELSE
            v_acc := immo_s3_cnt(v_acc, 'supply_contract_points', false);
        END IF;
    END LOOP;
    RETURN v_acc;
END
$$;

COMMENT ON FUNCTION immo_s3_ensure_metric(jsonb, jsonb, text) IS 'Haus anlegen: stellt eine Kennzahl für die Verteilung sicher (vorhanden oder aus Wohn- bzw. Nutzfläche abgeleitet und vermerkt); liefert o_acc und o_metric (NULL, wenn nicht möglich)';
COMMENT ON FUNCTION immo_s3_cost_root(text) IS 'Haus anlegen: Wurzel der Kostenartenhierarchie (heating, hot_water, ...)';
COMMENT ON FUNCTION immo_s3_rule(jsonb, jsonb, jsonb) IS 'Haus anlegen: Verteilregel einer Kostenart im Abrechnungskreis (Teile aus Angabe oder Katalogvorschlag je nach Daten; ohne Zähler Rückfall auf Kennzahl mit Klärungspunkt; Heizung nach HeizkostenV)';
COMMENT ON FUNCTION immo_s3_supply(jsonb, jsonb, jsonb) IS 'Haus anlegen: Liefervertrag (nur Kopfdaten) mit Versorger und Zuordnung zu Messstellen; Tarife und Preisstände pflegt die Tarifverwaltung';

-- ---------------------------------------------------------------------------
-- G  Haus als Ganzes, Lauf, Vorschau, Entwurfsübernahme
-- ---------------------------------------------------------------------------

-- Kostenarten eines Hauses: Auswahl (Liste von Codes oder Objekten) oder Vorschlag aus den Daten (Medien, Heizung, Warmwasser); übrige umlagefähige Arten
-- erscheinen als Vorschlag im Ergebnis, ohne angelegt zu werden
CREATE OR REPLACE FUNCTION immo_s3_costs(p_acc jsonb, p_ctx jsonb, b jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc  jsonb := p_acc;
    v_bld  integer := (p_ctx ->> 'building_id')::integer;
    v_list jsonb := '[]'::jsonb;
    e      jsonb;
    v_cfg  heating_configs_immo%ROWTYPE;
    r      record;
    v_rest jsonb;
BEGIN
    IF jsonb_typeof(b -> 'cost_types') = 'array' THEN
        FOR e IN SELECT value FROM jsonb_array_elements(b -> 'cost_types') LOOP
            IF jsonb_typeof(e) = 'string' THEN v_list := v_list || jsonb_build_array(jsonb_build_object('cost_type_code', e #>> '{}'));
            ELSIF jsonb_typeof(e) = 'object' THEN
                IF COALESCE(immo_pj_bool(e, 'active', true), true) THEN v_list := v_list || jsonb_build_array(e || jsonb_build_object('cost_type_code', COALESCE(immo_s3_txt(e, 'cost_type_code', 'code'), ''))); END IF;
            END IF;
        END LOOP;
    ELSE
        SELECT * INTO v_cfg FROM heating_configs_immo WHERE building_id = v_bld ORDER BY valid_from DESC, id DESC LIMIT 1;
        FOR r IN SELECT ct.code FROM cost_types_immo ct
                  WHERE ct.active AND ct.billing_mode_code = 'allocate' AND (ct.allocable_residential OR ct.allocable_commercial)
                    AND ((ct.medium_code IS NOT NULL AND ct.heating_role_code IS NULL AND EXISTS (SELECT 1 FROM meter_points_immo mp WHERE mp.medium_code = ct.medium_code AND mp.valid_to IS NULL
                              AND (mp.building_id = v_bld OR mp.unit_id IN (SELECT id FROM units_immo WHERE building_id = v_bld))))
                         OR (ct.heating_role_code IS NOT NULL AND v_cfg.id IS NOT NULL AND (immo_s3_cost_root(ct.code) = 'heating' OR (immo_s3_cost_root(ct.code) = 'hot_water' AND v_cfg.hw_connected))))
                  ORDER BY ct.sort LOOP
            v_list := v_list || jsonb_build_array(jsonb_build_object('cost_type_code', r.code));
        END LOOP;
        SELECT COALESCE(jsonb_agg(ct.code ORDER BY ct.sort), '[]'::jsonb) INTO v_rest FROM cost_types_immo ct
         WHERE ct.active AND ct.billing_mode_code = 'allocate' AND (ct.allocable_residential OR ct.allocable_commercial)
           AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_list) x WHERE x ->> 'cost_type_code' = ct.code) AND ct.parent_code IS NULL;
        v_acc := immo_s3_push(v_acc, 'proposals', jsonb_build_object('building_id', v_bld, 'text', 'Weitere umlagefähige Kostenarten zur Auswahl (cost_types)', 'cost_type_codes', v_rest));
    END IF;
    FOR e IN SELECT value FROM jsonb_array_elements(v_list) LOOP
        IF e ->> 'cost_type_code' = '' THEN PERFORM immo_raise('param', 'Eine Kostenart braucht cost_type_code', jsonb_build_object('field', 'cost_types')); END IF;
        v_acc := immo_s3_rule(v_acc, p_ctx, e);
    END LOOP;
    RETURN v_acc;
END
$$;

-- Vorauszahlungen und mitvermietete Nebenobjekte nach den Verträgen: prepayments [{unit|contract_no, settlement_kind, amount, interval_code, valid_from}]
CREATE OR REPLACE FUNCTION immo_s3_prepayments(p_acc jsonb, p_ctx jsonb, b jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc  jsonb := p_acc;
    pp     jsonb;
    v_cid  integer;
    v_it   text;
    v_pos  integer;
    v_from date;
    v_def  date := COALESCE((p_ctx ->> 'effective_from')::date, CURRENT_DATE);
BEGIN
    FOR pp IN SELECT value FROM jsonb_array_elements(immo_s3_arr(b, 'prepayments')) LOOP
        IF jsonb_typeof(pp) <> 'object' THEN CONTINUE; END IF;
        v_cid := NULL;
        IF immo_s3_txt(pp, 'contract_no') IS NOT NULL THEN SELECT id INTO v_cid FROM contracts_immo WHERE contract_no = immo_s3_txt(pp, 'contract_no') ORDER BY id LIMIT 1; END IF;
        IF v_cid IS NULL AND immo_s3_txt(pp, 'unit') IS NOT NULL THEN v_cid := immo_s3_getid(v_acc, 'contracts', immo_s3_txt(pp, 'unit')); END IF;
        IF v_cid IS NULL AND immo_s3_int(pp, 'contract_id') IS NOT NULL THEN v_cid := immo_s3_int(pp, 'contract_id'); END IF;
        IF v_cid IS NULL THEN
            v_acc := immo_s3_warn(v_acc, 'prepayment_no_contract', 'Die Vorauszahlung konnte keinem Vertrag zugeordnet werden (Vertrag oder Einheit mit Vertrag angeben)', jsonb_build_object('prepayment', left(pp::text, 120)));
            CONTINUE;
        END IF;
        IF immo_s3_num(pp, 'amount') IS NULL THEN
            v_acc := immo_s3_clar(v_acc, p_ctx, 'prepayment_basis', 'contract', v_cid, 'contract:' || v_cid || ':' || COALESCE(immo_s3_txt(pp, 'settlement_kind'), ''), 'Die Höhe der Vorauszahlung ist nicht angegeben', NULL, false);
            CONTINUE;
        END IF;
        v_from := COALESCE(immo_s3_date(pp, 'valid_from'), v_def);
        v_it := COALESCE(immo_s3_txt(pp, 'item_type_code'), immo_s3_prepay_type(immo_s3_txt(pp, 'settlement_kind', 'settlement_kind_code')));
        IF v_it IS NULL THEN PERFORM immo_raise('param', 'Für diese Abrechnungsart gibt es keine Vorauszahlungsposition', jsonb_build_object('settlement_kind', immo_s3_txt(pp, 'settlement_kind', 'settlement_kind_code'))); END IF;
        SELECT position_no INTO v_pos FROM contract_items_immo WHERE contract_id = v_cid AND item_type_code = v_it AND valid_from = v_from ORDER BY id LIMIT 1;
        IF v_pos IS NULL THEN SELECT COALESCE(max(position_no), 0) + 1 INTO v_pos FROM contract_items_immo WHERE contract_id = v_cid; END IF;
        PERFORM immo_lease_save(jsonb_build_object('contract_id', v_cid, 'items', jsonb_build_array(jsonb_build_object('item_type_code', v_it, 'position_no', v_pos, 'amount', immo_s3_num(pp, 'amount'),
                    'interval_code', COALESCE(immo_s3_txt(pp, 'interval_code'), 'monthly'), 'valid_from', v_from, 'settlement_kind_code', COALESCE(immo_s3_txt(pp, 'settlement_kind', 'settlement_kind_code'), (SELECT settlement_kind_code FROM contract_item_types_immo WHERE code = v_it))))));
        v_acc := immo_s3_cnt(v_acc, 'contract_items', true);
        v_acc := immo_s3_step(v_acc, 'prepayments');
    END LOOP;
    RETURN v_acc;
END
$$;

-- Nebenobjekt (Schuppen, Stellplatz ...) als Position des Vertrags einer anderen Einheit: l.attach_to = Bezeichner der Haupteinheit
CREATE OR REPLACE FUNCTION immo_s3_attach(p_acc jsonb, p_ctx jsonb, p_unit_id integer, p_ref text, l jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc  jsonb := p_acc;
    v_main text := immo_s3_txt(l, 'attach_to');
    v_cid  integer := immo_s3_getid(p_acc, 'contracts', v_main);
    v_from date := COALESCE(immo_s3_date(l, 'valid_from'), (p_ctx ->> 'effective_from')::date, CURRENT_DATE);
    v_it   text := COALESCE(immo_s3_txt(l, 'item_type_code'), 'net_cold_rent');
    v_pos  integer;
    v_items jsonb := '[]'::jsonb;
    v_before integer;
BEGIN
    IF v_cid IS NULL THEN
        RETURN immo_s3_warn(v_acc, 'attach_no_contract', 'Das Nebenobjekt kann keinem Vertrag zugeordnet werden, weil die Haupteinheit keinen Vertrag hat', jsonb_build_object('unit', p_ref, 'attach_to', v_main));
    END IF;
    IF immo_s3_num(l, 'rent_net', 'rent') IS NOT NULL THEN
        SELECT position_no INTO v_pos FROM contract_items_immo WHERE contract_id = v_cid AND item_type_code = v_it AND valid_from = v_from AND label = 'Nebenobjekt ' || p_ref ORDER BY id LIMIT 1;
        IF v_pos IS NULL THEN SELECT COALESCE(max(position_no), 0) + 1 INTO v_pos FROM contract_items_immo WHERE contract_id = v_cid; END IF;
        v_items := jsonb_build_array(jsonb_build_object('item_type_code', v_it, 'position_no', v_pos, 'label', 'Nebenobjekt ' || p_ref, 'amount', immo_s3_num(l, 'rent_net', 'rent'),
                                                        'interval_code', COALESCE(immo_s3_txt(l, 'interval_code'), 'monthly'), 'valid_from', v_from));
    END IF;
    v_before := (SELECT count(*) FROM contract_objects_immo WHERE contract_id = v_cid AND unit_id = p_unit_id);
    PERFORM immo_lease_save(jsonb_build_object('contract_id', v_cid, 'objects', jsonb_build_array(jsonb_build_object('unit_id', p_unit_id, 'object_role_code', 'included_ancillary', 'valid_from', v_from)), 'items', v_items));
    v_acc := immo_s3_cnt(v_acc, 'contract_objects', v_before = 0);
    RETURN v_acc;
END
$$;

-- Ein Haus mit allem Zubehör
CREATE OR REPLACE FUNCTION immo_s3_building(p_acc jsonb, p_ctx jsonb, b jsonb, p_plot_id integer, p_idx integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc    jsonb := p_acc;
    v_id     integer := immo_s3_int(b, 'building_id', 'id');
    v_new    boolean := false;
    v_from   date := COALESCE(immo_s3_date(b, 'valid_from'), (p_ctx ->> 'effective_from')::date, CURRENT_DATE);
    v_owner  integer := (p_ctx ->> 'owner_id')::integer;
    v_bkey   text := COALESCE(immo_s3_txt(b, 'key'), immo_s3_txt(b, 'code'), immo_s3_txt(b, 'name'), 'H' || p_idx);
    v_ctx    jsonb;
    v_name   text := immo_s3_txt(b, 'name');
    v_type   text := immo_s3_txt(b, 'building_type_code');
    v_i      integer := 0;
    u        jsonb;
    m        jsonb;
    v_uid    integer;
    v_ref    text;
    v_run    jsonb;
    v_sc     jsonb;
    v_plot_for_unit integer := p_plot_id;
BEGIN
    IF v_id IS NULL THEN
        IF immo_s3_txt(b, 'code') IS NOT NULL THEN SELECT id INTO v_id FROM buildings_immo WHERE code = immo_s3_txt(b, 'code') ORDER BY id LIMIT 1; END IF;
        IF v_id IS NULL AND v_name IS NOT NULL THEN
            SELECT bd.id INTO v_id FROM buildings_immo bd WHERE bd.name = v_name AND bd.street IS NOT DISTINCT FROM immo_s3_txt(b, 'street') AND bd.city IS NOT DISTINCT FROM immo_s3_txt(b, 'city')
               AND (p_plot_id IS NULL OR EXISTS (SELECT 1 FROM plot_buildings_immo pb WHERE pb.building_id = bd.id AND pb.plot_id = p_plot_id) OR NOT EXISTS (SELECT 1 FROM plot_buildings_immo pb WHERE pb.building_id = bd.id)) ORDER BY bd.id LIMIT 1;
        END IF;
    ELSIF NOT EXISTS (SELECT 1 FROM buildings_immo WHERE id = v_id) THEN
        PERFORM immo_raise('not_found', 'Haus nicht gefunden', jsonb_build_object('building_id', v_id));
    END IF;
    IF v_id IS NULL THEN
        IF v_name IS NULL OR v_type IS NULL THEN PERFORM immo_raise('param', 'Das Haus braucht Name und Gebäudeart', jsonb_build_object('fields', jsonb_build_array('name', 'building_type_code'), 'building', p_idx)); END IF;
        IF NOT EXISTS (SELECT 1 FROM building_types_immo WHERE code = v_type) THEN PERFORM immo_raise('param', 'Unbekannte Gebäudeart', jsonb_build_object('building_type_code', v_type)); END IF;
        INSERT INTO buildings_immo (code, name, building_type_code, street, zipcode, city, locality, municipality_code, country, year_built, storeys, has_basement, valid_from, extra)
        VALUES (immo_s3_txt(b, 'code'), v_name, v_type, immo_s3_txt(b, 'street'), immo_s3_txt(b, 'zipcode'), immo_s3_txt(b, 'city'), immo_s3_txt(b, 'locality'), immo_s3_txt(b, 'municipality_code'),
                COALESCE(immo_s3_txt(b, 'country'), 'DE'), immo_s3_int(b, 'year_built'), immo_s3_int(b, 'storeys'), CASE WHEN jsonb_typeof(b -> 'has_basement') = 'boolean' THEN (b ->> 'has_basement')::boolean END,
                v_from, jsonb_build_object('setup_tag', p_ctx ->> 'tag')) RETURNING id INTO v_id;
        v_new := true;
    END IF;
    v_acc := immo_s3_cnt(v_acc, 'buildings', v_new);
    v_acc := immo_s3_setid(v_acc, 'buildings', v_bkey, v_id);
    v_acc := immo_s3_push(v_acc, 'building_list', to_jsonb(v_id));
    v_acc := immo_s3_step(v_acc, 'master');
    IF p_plot_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM plot_buildings_immo WHERE plot_id = p_plot_id AND building_id = v_id AND valid_to IS NULL) THEN
        INSERT INTO plot_buildings_immo (plot_id, building_id, is_main, valid_from) VALUES (p_plot_id, v_id, p_idx = 1, v_from);
        v_acc := immo_s3_cnt(v_acc, 'plot_buildings', true);
    END IF;
    IF v_owner IS NOT NULL AND NOT EXISTS (SELECT 1 FROM ownerships_immo WHERE building_id = v_id AND holder_owner_id = v_owner AND valid_to IS NULL) THEN
        INSERT INTO ownerships_immo (building_id, holder_owner_id, valid_from) VALUES (v_id, v_owner, v_from);
        v_acc := immo_s3_cnt(v_acc, 'ownerships', true);
    END IF;
    v_ctx := p_ctx || jsonb_build_object('building_id', v_id, 'plot_id', p_plot_id, 'bkey', v_bkey, 'scope_kind', 'building');
    v_acc := immo_s3_metrics(v_acc, 'building_id', v_id, immo_s3_obj(b, 'metrics'), v_from, 'setup:' || (p_ctx ->> 'tag'), 'building_metrics');
    -- Abrechnungskreis
    v_acc := immo_s3_group(v_acc, v_ctx, b, v_id, v_name);
    v_ctx := v_ctx || jsonb_build_object('group_id', (v_acc ->> 'last_id')::integer);
    -- Einheiten
    FOR u IN SELECT value FROM jsonb_array_elements(immo_s3_arr(b, 'units')) LOOP
        v_i := v_i + 1;
        IF jsonb_typeof(u) <> 'object' THEN PERFORM immo_raise('param', 'Eine Einheit muss ein Objekt sein', jsonb_build_object('index', v_i)); END IF;
        v_acc := immo_s3_unit(v_acc, v_ctx, v_id, p_plot_id, v_bkey, u, v_i);
        v_acc := immo_s3_step(v_acc, 'units');
    END LOOP;
    -- Medien und Zählerbaum, Heizung, weitere Zähler
    FOR m IN SELECT value FROM jsonb_array_elements(immo_s3_arr(b, 'media')) LOOP
        IF jsonb_typeof(m) <> 'object' THEN CONTINUE; END IF;
        v_acc := immo_s3_medium(v_acc, v_ctx, m);
    END LOOP;
    v_acc := immo_s3_heating(v_acc, v_ctx, immo_s3_obj(b, 'heating'), immo_s3_obj(b, 'hot_water'));
    FOR m IN SELECT value FROM jsonb_array_elements(immo_s3_arr(b, 'more_meters')) LOOP
        IF jsonb_typeof(m) <> 'object' THEN CONTINUE; END IF;
        IF jsonb_exists(m, 'points') THEN
            v_acc := immo_s3_medium(v_acc, v_ctx, m);
        ELSE
            v_acc := immo_s3_point(v_acc, v_ctx, m);
            IF immo_s3_txt(m, 'deduct_from') IS NOT NULL THEN
                v_acc := immo_s3_term(v_acc, immo_s3_pid(v_acc, v_ctx, immo_s3_txt(m, 'deduct_from')), (v_acc ->> 'last_id')::integer, -1, COALESCE(immo_s3_date(m, 'valid_from'), v_from));
            END IF;
        END IF;
        v_acc := immo_s3_step(v_acc, 'more_meters');
    END LOOP;
    -- Lieferverträge (Kopfdaten)
    FOR m IN SELECT value FROM jsonb_array_elements(immo_s3_arr(b, 'supply_contracts')) LOOP v_acc := immo_s3_supply(v_acc, v_ctx, m); END LOOP;
    FOR m IN SELECT value FROM jsonb_array_elements(immo_s3_arr(b, 'media')) LOOP
        IF jsonb_typeof(m -> 'contract') = 'object' THEN
            v_acc := immo_s3_supply(v_acc, v_ctx, jsonb_build_object('medium', COALESCE(immo_s3_txt(m, 'medium', 'medium_code'), '')) || (m -> 'contract'));
        END IF;
    END LOOP;
    -- Kostenarten und Regeln
    v_acc := immo_s3_costs(v_acc, v_ctx, b);
    -- Mietverträge: zuerst eigenständige, danach Nebenobjekte als Position
    v_i := 0;
    FOR u IN SELECT value FROM jsonb_array_elements(immo_s3_arr(b, 'units')) LOOP
        v_i := v_i + 1;
        IF jsonb_typeof(u -> 'lease') = 'object' AND immo_s3_txt(u -> 'lease', 'attach_to') IS NULL THEN
            v_uid := immo_s3_getid(v_acc, 'unit_list', v_bkey || '#' || v_i)::integer;
            v_ref := COALESCE(immo_s3_txt(u, 'ref'), immo_s3_txt(u, 'unit_no'), immo_s3_txt(u, 'name'));
            v_acc := immo_s3_lease(v_acc, v_ctx, v_uid, v_ref, (u -> 'lease') || CASE WHEN jsonb_typeof(u -> 'vat_option') = 'boolean' THEN jsonb_build_object('vat_option', u -> 'vat_option') ELSE '{}'::jsonb END);
        END IF;
    END LOOP;
    v_i := 0;
    FOR u IN SELECT value FROM jsonb_array_elements(immo_s3_arr(b, 'units')) LOOP
        v_i := v_i + 1;
        IF jsonb_typeof(u -> 'lease') = 'object' AND immo_s3_txt(u -> 'lease', 'attach_to') IS NOT NULL THEN
            v_uid := immo_s3_getid(v_acc, 'unit_list', v_bkey || '#' || v_i)::integer;
            v_acc := immo_s3_attach(v_acc, v_ctx, v_uid, COALESCE(immo_s3_txt(u, 'ref'), immo_s3_txt(u, 'unit_no'), immo_s3_txt(u, 'name')), u -> 'lease');
        END IF;
    END LOOP;
    v_acc := immo_s3_prepayments(v_acc, v_ctx, b);
    -- Startablesungen als eigene Liste: {point|serial_no, date, value, register_type_code, kind}
    FOR m IN SELECT value FROM jsonb_array_elements(immo_s3_arr(b, 'start_readings')) LOOP
        IF jsonb_typeof(m) <> 'object' THEN CONTINUE; END IF;
        v_acc := immo_s3_start_reading(v_acc, v_ctx, m);
    END LOOP;
    -- Rechtsprüfung des Hauses
    BEGIN
        v_run := immo_compliance_run('building', v_id, 'save', NULL);
        v_acc := immo_s3_push(v_acc, 'compliance', jsonb_build_object('building_id', v_id, 'counts', v_run -> 'counts', 'can_finalize', v_run -> 'can_finalize', 'findings', COALESCE(v_run -> 'findings', '[]'::jsonb)));
    EXCEPTION WHEN OTHERS THEN
        v_acc := immo_s3_warn(v_acc, 'compliance_failed', 'Die Rechtsprüfung des Hauses konnte nicht ausgeführt werden', jsonb_build_object('error', left(SQLERRM, 200)));
    END;
    RETURN v_acc;
END
$$;

-- Startablesung aus einer Liste: Messstelle über Schlüssel oder Seriennummer
CREATE OR REPLACE FUNCTION immo_s3_start_reading(p_acc jsonb, p_ctx jsonb, r jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc  jsonb := p_acc;
    v_pid  integer := immo_s3_pid(p_acc, p_ctx, immo_s3_txt(r, 'point', 'meter_point'));
    v_bld  integer := (p_ctx ->> 'building_id')::integer;
    v_serial text := immo_s3_txt(r, 'serial_no');
    v_reg  integer;
    v_date date := COALESCE(immo_s3_date(r, 'date'), immo_s3_date(r, 'reading_date'), (p_ctx ->> 'effective_from')::date, CURRENT_DATE);
    v_kind text := COALESCE(immo_s3_txt(r, 'kind', 'reading_kind_code'), 'period_start');
BEGIN
    IF immo_s3_num(r, 'value') IS NULL THEN RETURN immo_s3_warn(v_acc, 'start_reading_without_value', 'Eine Startablesung ohne Stand wurde übersprungen', jsonb_build_object('reading', left(r::text, 120))); END IF;
    IF v_serial IS NOT NULL THEN
        SELECT g.id, dv.meter_point_id INTO v_reg, v_pid FROM meter_devices_immo dv JOIN meter_registers_immo g ON g.device_id = dv.id JOIN meter_points_immo mp ON mp.id = dv.meter_point_id
         WHERE dv.serial_no = v_serial AND (mp.building_id = v_bld OR mp.unit_id IN (SELECT id FROM units_immo WHERE building_id = v_bld))
           AND (immo_s3_txt(r, 'register_type_code') IS NULL OR g.register_type_code = immo_s3_txt(r, 'register_type_code')) ORDER BY g.is_primary DESC, g.id LIMIT 1;
    ELSIF v_pid IS NOT NULL THEN
        SELECT g.id INTO v_reg FROM meter_devices_immo dv JOIN meter_registers_immo g ON g.device_id = dv.id WHERE dv.meter_point_id = v_pid AND dv.valid_to IS NULL
           AND (immo_s3_txt(r, 'register_type_code') IS NULL OR g.register_type_code = immo_s3_txt(r, 'register_type_code')) ORDER BY g.is_primary DESC, g.id LIMIT 1;
    END IF;
    IF v_reg IS NULL THEN
        RETURN immo_s3_warn(v_acc, 'start_reading_no_register', 'Für die Startablesung wurde kein Zähler gefunden (point oder serial_no angeben)', jsonb_build_object('reading', left(r::text, 120)));
    END IF;
    IF EXISTS (SELECT 1 FROM meter_readings_immo WHERE register_id = v_reg AND reading_date = v_date AND reading_kind_code = v_kind) THEN
        v_acc := immo_s3_cnt(v_acc, 'meter_readings', false);
    ELSE
        PERFORM immo_save_reading(jsonb_build_object('register_id', v_reg, 'reading_date', v_date, 'value', immo_s3_num(r, 'value'), 'reading_kind_code', v_kind, 'note', 'Startablesung (Haus anlegen)'));
        v_acc := immo_s3_cnt(v_acc, 'meter_readings', true);
    END IF;
    RETURN immo_s3_step(v_acc, 'start_readings');
END
$$;

-- Der Lauf: Eigentümer, Bank, Grundstück, Häuser (mit allem Zubehör), Messstellen auf Grundstücksebene; liefert Sammler und Kennungen
CREATE OR REPLACE FUNCTION immo_s3_run(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc   jsonb := immo_s3_acc_new();
    v_bl    jsonb := immo_s3_arr(p, 'buildings');
    v_eff   date := COALESCE(immo_pj_date(p, 'effective_from'), CURRENT_DATE);
    v_tag   text;
    v_ctx   jsonb;
    v_plot  integer;
    b       jsonb;
    m       jsonb;
    v_i     integer := 0;
    v_first integer;
    v_blocks integer;
BEGIN
    IF jsonb_array_length(v_bl) = 0 THEN PERFORM immo_raise('param', 'Mindestens ein Haus (buildings oder building) wird gebraucht', jsonb_build_object('field', 'buildings')); END IF;
    v_tag := COALESCE(immo_s3_txt(p, 'tag'), (SELECT COALESCE(immo_s3_txt(x, 'code'), immo_s3_txt(x, 'name')) FROM jsonb_array_elements(v_bl) x LIMIT 1), 'setup');
    v_ctx := jsonb_build_object('tag', v_tag, 'effective_from', v_eff, 'assumptions', COALESCE(p -> 'assumptions', '[]'::jsonb), 'region_code', immo_s3_txt(p, 'region_code'),
                                'obligations', immo_pj_bool(p, 'obligations', true), 'billing_group', immo_s3_obj(p, 'billing_group'));
    v_acc := immo_s3_owner(v_acc, v_ctx, p);
    v_ctx := v_ctx || jsonb_build_object('owner_id', v_acc -> 'last_id');
    IF (v_ctx -> 'owner_id') IS NULL OR jsonb_typeof(v_ctx -> 'owner_id') = 'null' THEN
        v_acc := immo_s3_find(v_acc, 'warning', 'OWNER-MISSING', 'Es ist kein Eigentümer angegeben; Eigentum, Verträge und Bankverbindungen können nicht angelegt werden', NULL, 'Eigentümer nachtragen (owner)');
    END IF;
    v_acc := immo_s3_bank(v_acc, v_ctx, p);
    v_acc := immo_s3_plot(v_acc, v_ctx, p);
    v_plot := NULLIF(v_acc ->> 'last_id', '')::integer;
    FOR b IN SELECT value FROM jsonb_array_elements(v_bl) LOOP
        v_i := v_i + 1;
        IF jsonb_typeof(b) <> 'object' THEN PERFORM immo_raise('param', 'Ein Haus muss ein Objekt sein', jsonb_build_object('index', v_i)); END IF;
        v_acc := immo_s3_building(v_acc, v_ctx, b, v_plot, v_i);
    END LOOP;
    -- Zähler auf Grundstücksebene (mehrere Häuser hinter einem Hauptzähler): Einheiten stehen jetzt zur Verfügung
    IF jsonb_typeof(p -> 'media') = 'array' AND v_plot IS NOT NULL THEN
        FOR m IN SELECT value FROM jsonb_array_elements(p -> 'media') LOOP
            IF jsonb_typeof(m) = 'object' THEN v_acc := immo_s3_medium(v_acc, v_ctx || jsonb_build_object('plot_id', v_plot, 'scope_kind', 'plot', 'bkey', 'PLOT', 'building_id', NULL), m); END IF;
        END LOOP;
    END IF;
    v_first := (v_acc #>> '{building_list,0}')::integer;
    PERFORM immo_audit_event('setup_building', 'building', v_first, NULL, jsonb_build_object('table', 'buildings_immo', 'tag', v_tag, 'created', v_acc -> 'created'));
    RETURN v_acc;
END
$$;

-- Ergebnis aus dem Sammler: Kennungen, Zähler, Befunde (eigene und der Rechtsprüfung), offene Punkte
CREATE OR REPLACE FUNCTION immo_s3_result(p_acc jsonb, p_dry boolean) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_blocks integer;
    v_next   text;
    v_cl     jsonb := COALESCE(p_acc -> 'clarifications', '[]'::jsonb);
    v_tasks  jsonb := COALESCE(p_acc -> 'tasks', '[]'::jsonb);
BEGIN
    SELECT count(*) INTO v_blocks FROM jsonb_array_elements(v_cl) x WHERE COALESCE((x ->> 'blocks_finalize')::boolean, false);
    v_next := CASE WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_tasks) x WHERE x ->> 'type' = 'start_reading') THEN 'start_readings'
                   WHEN v_blocks > 0 THEN 'clarifications' ELSE 'done' END;
    RETURN jsonb_build_object('dry_run', p_dry, 'created', p_acc -> 'created', 'existing', p_acc -> 'existing',
        'ids', CASE WHEN p_dry THEN NULL ELSE jsonb_build_object('owner_id', (p_acc #>> '{ids,owner,id}')::integer, 'plot_id', (p_acc #>> '{ids,plot,id}')::integer, 'building_ids', COALESCE(p_acc -> 'building_list', '[]'::jsonb),
                'buildings', p_acc #> '{ids,buildings}', 'billing_groups', p_acc #> '{ids,billing_groups}', 'units', p_acc #> '{ids,units}', 'meter_points', p_acc #> '{ids,points}', 'devices', p_acc #> '{ids,devices}',
                'rules', p_acc #> '{ids,rules}', 'contracts', p_acc #> '{ids,contracts}', 'supply_contracts', p_acc #> '{ids,supply_contracts}', 'assets', p_acc #> '{ids,assets}', 'heating_configs', p_acc #> '{ids,heating}') END,
        'findings', COALESCE(p_acc -> 'findings', '[]'::jsonb), 'compliance', COALESCE(p_acc -> 'compliance', '[]'::jsonb),
        'clarifications', v_cl, 'open_points', jsonb_build_object('clarifications', v_cl, 'tasks', v_tasks, 'proposals', COALESCE(p_acc -> 'proposals', '[]'::jsonb)),
        'warnings', COALESCE(p_acc -> 'warnings', '[]'::jsonb), 'derived', COALESCE(p_acc -> 'derived', '[]'::jsonb), 'steps_applied', COALESCE(p_acc -> 'steps', '{}'::jsonb),
        'blocking_clarifications', v_blocks, 'next_step', v_next);
END
$$;

-- Haus anlegen vollständig (siehe Kopf der Datei). Vorschau mit dry_run (alles wird ausgeführt und zurückgerollt, das Ergebnis zeigt, was angelegt würde);
-- Wiederholung legt nichts doppelt an (Schlüssel: Codes, Nummern, Vertragsnummern, Seriennummern)
CREATE OR REPLACE FUNCTION immo_setup_building(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    p       jsonb := p_payload;
    v_dry   boolean;
    v_acc   jsonb;
    v_det   text;
BEGIN
    IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN PERFORM immo_raise('param', 'Die Nutzlast muss ein Objekt sein'); END IF;
    IF NOT jsonb_exists(p, 'buildings') AND jsonb_typeof(p -> 'building') = 'object' THEN p := p || jsonb_build_object('buildings', jsonb_build_array(p -> 'building')); END IF;
    IF jsonb_exists(p, 'buildings') AND jsonb_typeof(p -> 'buildings') <> 'array' THEN PERFORM immo_raise('param', 'buildings muss eine Liste sein', jsonb_build_object('field', 'buildings')); END IF;
    v_dry := immo_pj_bool(p, 'dry_run', false) OR immo_pj_bool(immo_s3_obj(p, 'opts'), 'dry_run', false);
    IF v_dry THEN
        BEGIN
            v_acc := immo_s3_run(p);
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'IMMO_S3_DRYRUN', DETAIL = immo_s3_result(v_acc, true)::text;
        EXCEPTION WHEN OTHERS THEN
            IF SQLERRM <> 'IMMO_S3_DRYRUN' THEN PERFORM immo_s3_map_error(SQLSTATE, SQLERRM); RAISE; END IF;
            GET STACKED DIAGNOSTICS v_det = PG_EXCEPTION_DETAIL;
            RETURN immo_ok(v_det::jsonb);
        END;
    END IF;
    BEGIN
        RETURN immo_ok(immo_s3_result(immo_s3_run(p), false));
    EXCEPTION WHEN OTHERS THEN
        PERFORM immo_s3_map_error(SQLSTATE, SQLERRM);
        RAISE;
    END;
END
$$;

-- Entwurf des Assistenten (steps: plot, master, units, heating, hot_water, media, more_meters, cost_types, prepayments, start_readings) in die Nutzlast umsetzen
CREATE OR REPLACE FUNCTION immo_s3_from_draft(p_draft_id integer) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_d    setup_drafts_immo%ROWTYPE;
    v_x    setup_draft_details_immo%ROWTYPE;
    v_st   jsonb;
    v_m    jsonb;
    v_pl   jsonb;
    v_b    jsonb;
    v_media jsonb := '[]'::jsonb;
    k      text;
BEGIN
    SELECT * INTO v_d FROM setup_drafts_immo WHERE id = p_draft_id;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Entwurf nicht gefunden', jsonb_build_object('draft_id', p_draft_id)); END IF;
    SELECT * INTO v_x FROM setup_draft_details_immo WHERE draft_id = p_draft_id;
    v_st := COALESCE(v_d.payload -> 'steps', '{}'::jsonb);
    v_m := COALESCE(v_st -> 'master', '{}'::jsonb);
    v_pl := v_st -> 'plot';
    IF jsonb_typeof(v_st -> 'media') = 'array' THEN v_media := v_st -> 'media';
    ELSIF jsonb_typeof(v_st -> 'media') = 'object' THEN
        FOR k IN SELECT jsonb_object_keys(v_st -> 'media') LOOP
            v_media := v_media || jsonb_build_array(jsonb_build_object('medium', k) || CASE WHEN jsonb_typeof(v_st -> 'media' -> k) = 'object' THEN v_st -> 'media' -> k ELSE '{}'::jsonb END);
        END LOOP;
    END IF;
    v_b := v_m || jsonb_build_object('units', COALESCE(v_st -> 'units', '[]'::jsonb), 'media', v_media);
    FOREACH k IN ARRAY ARRAY['heating', 'hot_water', 'more_meters', 'cost_types', 'prepayments', 'start_readings', 'supply_contracts', 'billing_group'] LOOP
        IF v_st -> k IS NOT NULL THEN v_b := v_b || jsonb_build_object(k, v_st -> k); END IF;
    END LOOP;
    RETURN jsonb_strip_nulls(jsonb_build_object('tag', 'wizard:' || p_draft_id, 'owner_id', v_x.owner_id, 'effective_from', COALESCE(v_x.effective_from, CURRENT_DATE),
            'plot', CASE WHEN jsonb_typeof(v_pl) = 'object' AND NOT immo_blank(v_pl ->> 'name') THEN v_pl || jsonb_build_object('street', COALESCE(v_pl ->> 'street', v_m ->> 'street'), 'zipcode', COALESCE(v_pl ->> 'zipcode', v_m ->> 'zipcode'),
                                                                                                                                        'city', COALESCE(v_pl ->> 'city', v_m ->> 'city')) END,
            'bank_accounts', v_st -> 'bank_accounts', 'assumptions', v_st -> 'assumptions', 'buildings', jsonb_build_array(v_b)));
END
$$;

-- Übernahme eines Assistentenentwurfs (Betriebsart create_building): ruft die vollständige Fassung; Ergebnis behält die Schlüssel der früheren Fassung
CREATE OR REPLACE FUNCTION immo_setup_building(p_draft_id integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_x     setup_draft_details_immo%ROWTYPE;
    v_d     setup_drafts_immo%ROWTYPE;
    v_acc   jsonb;
    v_res   jsonb;
    v_skip  jsonb;
    v_units jsonb;
    v_st    jsonb;
    k       text;
BEGIN
    SELECT * INTO v_d FROM setup_drafts_immo WHERE id = p_draft_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM immo_raise('not_found', 'Entwurf nicht gefunden', jsonb_build_object('draft_id', p_draft_id)); END IF;
    SELECT * INTO v_x FROM setup_draft_details_immo WHERE draft_id = p_draft_id;
    IF v_x.mode_code <> 'create_building' THEN
        PERFORM immo_raise('not_implemented', 'Die Übernahme von Änderungen am Haus läuft über die Strukturänderungen (immo_change_*)', jsonb_build_object('mode_code', v_x.mode_code, 'change_type_code', v_x.change_type_code));
    END IF;
    v_acc := immo_s3_run(immo_s3_from_draft(p_draft_id));
    v_res := immo_s3_result(v_acc, false);
    v_st := COALESCE(v_d.payload -> 'steps', '{}'::jsonb);
    SELECT COALESCE(jsonb_agg(k2 ORDER BY k2), '[]'::jsonb) INTO v_skip FROM jsonb_object_keys(v_st) k2
     WHERE k2 IN ('heating', 'hot_water', 'media', 'more_meters', 'cost_types', 'prepayments', 'start_readings') AND COALESCE((v_acc #>> ARRAY['steps', k2])::integer, 0) = 0;
    SELECT COALESCE(jsonb_agg(value ORDER BY ord), '[]'::jsonb) INTO v_units FROM jsonb_each(COALESCE(v_acc #> '{ids,unit_list}', '{}'::jsonb)) WITH ORDINALITY x(key, value, ord);
    RETURN immo_ok(v_res || jsonb_build_object('draft_id', p_draft_id, 'plot_id', (v_acc #>> '{ids,plot,id}')::integer, 'building_id', (v_acc #>> '{building_list,0}')::integer,
                   'owner_id', v_x.owner_id, 'unit_ids', v_units, 'metrics_created', COALESCE((v_acc #>> '{created,unit_metrics}')::integer, 0), 'steps_not_applied', v_skip));
END
$$;

COMMENT ON FUNCTION immo_s3_costs(jsonb, jsonb, jsonb) IS 'Haus anlegen: Kostenarten eines Hauses (Auswahl oder Vorschlag aus den Daten) mit Verteilregeln; weitere Arten stehen als Vorschlag im Ergebnis';
COMMENT ON FUNCTION immo_s3_prepayments(jsonb, jsonb, jsonb) IS 'Haus anlegen: Vorauszahlungen als Vertragspositionen je Abrechnungsart (über immo_lease_save, wiederholbar)';
COMMENT ON FUNCTION immo_s3_attach(jsonb, jsonb, integer, text, jsonb) IS 'Haus anlegen: Nebenobjekt (Schuppen, Stellplatz) als mitvermietetes Objekt und Position im Vertrag der Haupteinheit';
COMMENT ON FUNCTION immo_s3_building(jsonb, jsonb, jsonb, integer, integer) IS 'Haus anlegen: ein Haus mit Abrechnungskreis, Einheiten, Zählerbaum, Heizung, Lieferverträgen, Kostenarten, Mietverträgen, Vorauszahlungen, Startablesungen und Rechtsprüfung';
COMMENT ON FUNCTION immo_s3_start_reading(jsonb, jsonb, jsonb) IS 'Haus anlegen: Startablesung aus einer Liste (Messstelle über Schlüssel oder Seriennummer)';
COMMENT ON FUNCTION immo_s3_run(jsonb) IS 'Haus anlegen: der Lauf über Eigentümer, Bank, Grundstück, Häuser und Zähler auf Grundstücksebene; liefert den Sammler';
COMMENT ON FUNCTION immo_s3_result(jsonb, boolean) IS 'Haus anlegen: Ergebnis aus dem Sammler (Kennungen, Zähler, Befunde, offene Punkte, nächster Schritt)';
COMMENT ON FUNCTION immo_setup_building(jsonb) IS 'Haus anlegen vollständig in einem Aufruf: Eigentümer, Grundstück (Eigentum oder Pacht), Häuser, Einheiten, Heizung, Zählerbaum, Kostenarten mit Verteilregeln, Lieferverträge, Mietverträge, Vorauszahlungen, Startablesungen; dry_run zeigt die Vorschau, Wiederholung legt nichts doppelt an, Fehlendes wird Klärungspunkt';
COMMENT ON FUNCTION immo_s3_from_draft(integer) IS 'Haus anlegen: setzt einen Assistentenentwurf (Schritte) in die Nutzlast von immo_setup_building um';
COMMENT ON FUNCTION immo_setup_building(integer) IS 'Übernimmt einen Assistentenentwurf (Betriebsart create_building) über die vollständige Fassung; nicht umgesetzte Schritte stehen unter steps_not_applied';


-- Rohfehler der Datenbank (Wertebereich, Verweis, Pflichtfeld, Überlappung) in einen IMMO_*-Fachfehler umsetzen; andere Fehler laufen unverändert weiter
CREATE OR REPLACE FUNCTION immo_s3_map_error(p_state text, p_msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF p_msg LIKE 'IMMO\_%' THEN RETURN; END IF;
    IF p_state = '23P01' THEN PERFORM immo_raise('overlap', 'Der Zeitraum überschneidet sich mit einem vorhandenen Eintrag', jsonb_build_object('detail', left(p_msg, 200))); END IF;
    IF p_state = '23505' THEN PERFORM immo_raise('duplicate', 'Der Eintrag existiert bereits', jsonb_build_object('detail', left(p_msg, 200))); END IF;
    IF p_state = '23503' THEN PERFORM immo_raise('reference', 'Eine Angabe verweist auf etwas, das es nicht gibt', jsonb_build_object('detail', left(p_msg, 200))); END IF;
    IF p_state LIKE '22%' OR p_state IN ('23502', '23514') THEN PERFORM immo_raise('param', 'Eine Angabe hat einen unzulässigen Wert oder fehlt', jsonb_build_object('detail', left(p_msg, 200))); END IF;
END
$$;
COMMENT ON FUNCTION immo_s3_map_error(text, text) IS 'Haus anlegen und Strukturänderung: setzt Rohfehler der Datenbank (Wertebereich, Verweis, Pflichtfeld, Überlappung) in IMMO_*-Fachfehler um';

-- ---------------------------------------------------------------------------
-- H  Strukturänderungen: gemeinsamer Ablauf (Stichtag, Sperrprüfung, Protokoll, dry_run)
-- ---------------------------------------------------------------------------

-- Ergebnisfeld der Änderung setzen
CREATE OR REPLACE FUNCTION immo_s3_chg_res(p_acc jsonb, p_key text, p_val jsonb) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    RETURN p_acc || jsonb_build_object('result', COALESCE(p_acc -> 'result', '{}'::jsonb) || jsonb_build_object(p_key, p_val));
END
$$;

-- Haus einer Änderung aus der Nutzlast: building_id, sonst über Messstelle, Einheit oder Abrechnungskreis; NULL wenn nicht bestimmbar
CREATE OR REPLACE FUNCTION immo_s3_chg_building(p jsonb) RETURNS integer LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_b   integer;
    v_t   text;
    v_pt  integer;
BEGIN
    IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN RETURN NULL; END IF;
    v_b := immo_s3_int(p, 'building_id');
    IF v_b IS NOT NULL THEN RETURN v_b; END IF;
    v_pt := immo_s3_int(p, 'meter_point_id', 'residual_point_id');
    IF v_pt IS NOT NULL THEN
        SELECT COALESCE(mp.building_id, (SELECT u.building_id FROM units_immo u WHERE u.id = mp.unit_id),
                        (SELECT pb.building_id FROM plot_buildings_immo pb WHERE pb.plot_id = mp.plot_id ORDER BY pb.id LIMIT 1)) INTO v_b FROM meter_points_immo mp WHERE mp.id = v_pt;
        IF v_b IS NOT NULL THEN RETURN v_b; END IF;
    END IF;
    IF immo_s3_int(p, 'unit_id') IS NOT NULL THEN
        SELECT building_id INTO v_b FROM units_immo WHERE id = immo_s3_int(p, 'unit_id');
        IF v_b IS NOT NULL THEN RETURN v_b; END IF;
    END IF;
    IF jsonb_typeof(p -> 'unit_ids') = 'array' AND jsonb_array_length(p -> 'unit_ids') > 0 AND (p -> 'unit_ids' -> 0) #>> '{}' ~ '^[0-9]{1,9}$' THEN
        SELECT building_id INTO v_b FROM units_immo WHERE id = ((p -> 'unit_ids' -> 0) #>> '{}')::integer;
        IF v_b IS NOT NULL THEN RETURN v_b; END IF;
    END IF;
    IF immo_s3_int(p, 'billing_group_id') IS NOT NULL THEN
        SELECT building_id INTO v_b FROM billing_group_members_immo WHERE billing_group_id = immo_s3_int(p, 'billing_group_id') AND building_id IS NOT NULL ORDER BY id LIMIT 1;
    END IF;
    RETURN v_b;
END
$$;

-- Festgeschriebene Abrechnungen eines Hauses, die den Stichtag oder später betreffen (Liste, leer = frei)
CREATE OR REPLACE FUNCTION immo_s3_chg_locked(p_building integer, p_date date) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN COALESCE((SELECT jsonb_agg(jsonb_build_object('settlement_id', s.id, 'billing_group_id', s.billing_group_id, 'period_from', s.period_from, 'period_to', s.period_to,
                                                         'version_no', s.version_no, 'kind', s.settlement_kind_code) ORDER BY s.period_from, s.id)
                       FROM settlements_immo s
                      WHERE s.is_locked AND s.period_to >= p_date
                        AND s.billing_group_id IN (SELECT m.billing_group_id FROM billing_group_members_immo m WHERE m.building_id = p_building)), '[]'::jsonb);
END
$$;

-- Messstelle einer Änderung: meter_point_id oder Schlüssel (meter_point / key) innerhalb des Hauses
CREATE OR REPLACE FUNCTION immo_s3_chg_point(p jsonb, p_building integer, p_keys text[] DEFAULT ARRAY['meter_point_id']) RETURNS integer LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_id  integer;
    v_k   text;
    v_txt text;
BEGIN
    FOREACH v_k IN ARRAY p_keys LOOP
        IF jsonb_typeof(p -> v_k) = 'number' THEN
            v_id := immo_pj_int(p, v_k);
        ELSIF jsonb_typeof(p -> v_k) = 'string' THEN
            v_txt := immo_s3_txt(p, v_k);
            IF v_txt ~ '^[0-9]{1,9}$' THEN
                v_id := v_txt::integer;
            ELSE
                SELECT mp.id INTO v_id FROM meter_points_immo mp
                 WHERE mp.code = v_txt AND (mp.building_id = p_building OR mp.unit_id IN (SELECT id FROM units_immo WHERE building_id = p_building)
                                            OR mp.plot_id IN (SELECT plot_id FROM plot_buildings_immo WHERE building_id = p_building)) ORDER BY mp.id LIMIT 1;
            END IF;
        END IF;
        IF v_id IS NOT NULL THEN
            IF NOT EXISTS (SELECT 1 FROM meter_points_immo mp WHERE mp.id = v_id AND (mp.building_id = p_building OR mp.unit_id IN (SELECT id FROM units_immo WHERE building_id = p_building)
                                                                                    OR mp.plot_id IN (SELECT plot_id FROM plot_buildings_immo WHERE building_id = p_building))) THEN
                PERFORM immo_raise('not_found', 'Die Messstelle gehört nicht zu diesem Haus', jsonb_build_object('meter_point_id', v_id, 'building_id', p_building));
            END IF;
            RETURN v_id;
        END IF;
    END LOOP;
    RETURN NULL;
END
$$;

-- Kontext einer Änderung (Haus, Grundstück, Abrechnungskreis, Stichtag, Kürzel)
CREATE OR REPLACE FUNCTION immo_s3_chg_ctx(p jsonb, p_building integer, p_date date) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
    b buildings_immo%ROWTYPE;
BEGIN
    SELECT * INTO b FROM buildings_immo WHERE id = p_building;
    RETURN jsonb_strip_nulls(jsonb_build_object('building_id', p_building, 'effective_from', p_date, 'tag', COALESCE(immo_s3_txt(p, 'tag'), 'change'), 'bkey', b.code,
                'plot_id', (SELECT plot_id FROM plot_buildings_immo WHERE building_id = p_building ORDER BY id LIMIT 1),
                'group_id', (SELECT billing_group_id FROM billing_group_members_immo WHERE building_id = p_building AND valid_from <= p_date AND (valid_to IS NULL OR valid_to >= p_date) ORDER BY id LIMIT 1),
                'assumptions', p -> 'assumptions', 'region_code', immo_s3_txt(p, 'region_code')));
END
$$;

-- Ablauf jeder Strukturänderung: Stichtag, Haus, Sperrprüfung, Ausführung, Protokoll in structure_changes_immo, dry_run per Rücknahme
CREATE OR REPLACE FUNCTION immo_s3_chg_run(p_type text, p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    p        jsonb := p_payload;
    v_opts   jsonb;
    v_dry    boolean;
    v_date   date;
    v_bld    integer;
    v_lock   jsonb;
    v_ctx    jsonb;
    v_acc    jsonb;
    v_id     bigint;
    v_out    jsonb;
    v_det    text;
    v_keys   jsonb;
    v_prev   text;
BEGIN
    IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN PERFORM immo_raise('param', 'Die Nutzlast muss ein Objekt sein'); END IF;
    IF NOT EXISTS (SELECT 1 FROM structure_change_types_immo WHERE code = p_type AND active) THEN PERFORM immo_raise('param', 'Unbekannte Art der Strukturänderung', jsonb_build_object('change_type_code', p_type)); END IF;
    v_opts := COALESCE(immo_s3_obj(p, 'opts'), '{}'::jsonb);
    v_dry := immo_pj_bool(p, 'dry_run', false) OR immo_pj_bool(v_opts, 'dry_run', false);
    v_date := immo_pj_date(p, 'effective_date');
    IF v_date IS NULL THEN PERFORM immo_raise('param', 'Der Stichtag (effective_date) fehlt', jsonb_build_object('field', 'effective_date')); END IF;
    v_bld := immo_s3_chg_building(p);
    IF v_bld IS NULL OR NOT EXISTS (SELECT 1 FROM buildings_immo WHERE id = v_bld) THEN PERFORM immo_raise('not_found', 'Das Haus der Änderung ist nicht bestimmbar oder nicht vorhanden', jsonb_build_object('building_id', v_bld)); END IF;
    v_lock := immo_s3_chg_locked(v_bld, v_date);
    IF jsonb_array_length(v_lock) > 0 AND NOT v_dry AND NOT (immo_pj_bool(p, 'acknowledge_locked', false) OR immo_pj_bool(v_opts, 'acknowledge_locked', false)) THEN
        PERFORM immo_raise('locked', 'Der Stichtag liegt in einer festgeschriebenen Abrechnung: sie bleibt unverändert, für die Änderung ist eine neue Fassung der Abrechnung nötig (Änderung mit acknowledge_locked bestätigen)',
                           jsonb_build_object('settlements', v_lock, 'effective_date', v_date, 'hint', 'neue Fassung nötig'));
    END IF;
    v_ctx := immo_s3_chg_ctx(p, v_bld, v_date);
    v_acc := immo_s3_acc_new();
    IF jsonb_array_length(v_lock) > 0 THEN
        v_acc := immo_s3_warn(v_acc, 'locked_settlement', 'Festgeschriebene Abrechnungen bleiben unverändert; für den Zeitraum ab dem Stichtag ist eine neue Fassung nötig', jsonb_build_object('settlements', v_lock));
        v_acc := immo_s3_task(v_acc, 'new_settlement_version', 'Neue Fassung der festgeschriebenen Abrechnung anlegen', jsonb_build_object('settlements', v_lock));
    END IF;
    IF v_dry THEN
        BEGIN
            v_prev := COALESCE(current_setting('oserp.allow_locked_write', true), '');
            IF jsonb_array_length(v_lock) > 0 THEN PERFORM set_config('oserp.allow_locked_write', 'on', true); END IF;
            v_acc := immo_s3_chg_apply(p_type, v_acc, v_ctx, p);
            PERFORM set_config('oserp.allow_locked_write', v_prev, true);
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'IMMO_S3_DRYRUN', DETAIL = immo_s3_chg_out(v_acc, p_type, v_date, NULL, true)::text;
        EXCEPTION WHEN OTHERS THEN
            IF SQLERRM <> 'IMMO_S3_DRYRUN' THEN PERFORM immo_s3_map_error(SQLSTATE, SQLERRM); RAISE; END IF;
            GET STACKED DIAGNOSTICS v_det = PG_EXCEPTION_DETAIL;
            RETURN immo_ok(v_det::jsonb);
        END;
    END IF;
    BEGIN
        -- bewusst bestätigte Änderung im gesperrten Zeitraum: Ablesungen (Zählerwechsel) dürfen nur während der Ausführung schreiben, danach wird der Schalter zurückgesetzt
        v_prev := COALESCE(current_setting('oserp.allow_locked_write', true), '');
        IF jsonb_array_length(v_lock) > 0 THEN PERFORM set_config('oserp.allow_locked_write', 'on', true); END IF;
        v_acc := immo_s3_chg_apply(p_type, v_acc, v_ctx, p);
        PERFORM set_config('oserp.allow_locked_write', v_prev, true);
        v_keys := COALESCE(v_acc -> 'key_readings', '[]'::jsonb);
        INSERT INTO structure_changes_immo (change_type_code, effective_date, building_id, billing_group_id, payload, key_readings, warnings, result, is_applied, applied_at)
        VALUES (p_type, v_date, v_bld, NULLIF(v_ctx ->> 'group_id', '')::integer, p, v_keys, v_acc -> 'warnings', immo_s3_chg_out(v_acc, p_type, v_date, NULL, false), true, now())
        RETURNING id INTO v_id;
        -- Änderungsprotokoll: wer hat welche Strukturänderung zu welchem Stichtag ausgelöst (mit Hinweis, wenn der Stichtag in einer festgeschriebenen Abrechnung lag)
        PERFORM immo_audit_event('structure_change', 'building', v_bld, NULLIF(btrim(immo_pj_text(p, 'reason')), ''),
            jsonb_build_object('table', 'structure_changes_immo', 'structure_change_id', v_id, 'change_type_code', p_type, 'effective_date', v_date, 'building_id', v_bld,
                               'billing_group_id', NULLIF(v_ctx ->> 'group_id', '')::integer, 'locked_settlements', CASE WHEN jsonb_array_length(v_lock) > 0 THEN v_lock END));
        RETURN immo_ok(immo_s3_chg_out(v_acc, p_type, v_date, v_id, false));
    EXCEPTION WHEN OTHERS THEN
        PERFORM immo_s3_map_error(SQLSTATE, SQLERRM);
        RAISE;
    END;
END
$$;

-- Ergebnis einer Änderung aus dem Sammler
CREATE OR REPLACE FUNCTION immo_s3_chg_out(p_acc jsonb, p_type text, p_date date, p_change_id bigint, p_dry boolean) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    RETURN jsonb_build_object('change_id', p_change_id, 'change_type_code', p_type, 'effective_date', p_date, 'applied', NOT p_dry, 'dry_run', p_dry,
                              'result', COALESCE(p_acc -> 'result', '{}'::jsonb), 'created', p_acc -> 'created', 'existing', p_acc -> 'existing',
                              'warnings', p_acc -> 'warnings', 'findings', p_acc -> 'findings', 'tasks', p_acc -> 'tasks', 'key_readings', COALESCE(p_acc -> 'key_readings', '[]'::jsonb),
                              'open_points', jsonb_build_object('clarifications', p_acc -> 'clarifications'));
END
$$;

-- Verteiler: die Fachfunktion der Art ausführen
CREATE OR REPLACE FUNCTION immo_s3_chg_apply(p_type text, p_acc jsonb, p_ctx jsonb, p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_out jsonb;
BEGIN
    v_out := CASE p_type
        WHEN 'meter_swap'            THEN immo_s3_chg_meter_swap(p_acc, p_ctx, p)
        WHEN 'submeter_added'        THEN immo_s3_chg_submeter(p_acc, p_ctx, p)
        WHEN 'tenant_own_connection' THEN immo_s3_chg_tenant_connection(p_acc, p_ctx, p)
        WHEN 'heat_pump_added'       THEN immo_s3_chg_heating(p_acc, p_ctx, p, true)
        WHEN 'heating_replaced'      THEN immo_s3_chg_heating(p_acc, p_ctx, p, false)
        WHEN 'key_change'            THEN immo_s3_chg_alloc_key(p_acc, p_ctx, p)
        WHEN 'occupancy_change'      THEN immo_s3_chg_occupancy(p_acc, p_ctx, p)
        WHEN 'unit_use_changed'      THEN immo_s3_chg_unit_use(p_acc, p_ctx, p)
        WHEN 'unit_split'            THEN immo_s3_chg_unit_split(p_acc, p_ctx, p)
        WHEN 'unit_merge'            THEN immo_s3_chg_unit_merge(p_acc, p_ctx, p)
        WHEN 'group_changed'         THEN immo_s3_chg_group(p_acc, p_ctx, p)
        WHEN 'owner_changed'         THEN immo_s3_chg_owner(p_acc, p_ctx, p)
        ELSE NULL
    END;
    IF v_out IS NULL THEN PERFORM immo_raise('param', 'Diese Art der Strukturänderung ist nicht umgesetzt', jsonb_build_object('change_type_code', p_type)); END IF;
    RETURN v_out;
END
$$;

-- ---------------------------------------------------------------------------
-- I  Strukturänderungen im Einzelnen
-- ---------------------------------------------------------------------------

-- Stichtagsablesung vermerken (key_readings des Vorgangs) und, wenn ein Wert vorliegt, als Ablesung speichern; ohne Wert Aufgabe
CREATE OR REPLACE FUNCTION immo_s3_chg_key_reading(p_acc jsonb, p_register integer, p_point integer, p_date date, p_kind text, p_value numeric, p_text text, p_save boolean DEFAULT true) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc jsonb := p_acc;
BEGIN
    IF p_value IS NULL THEN
        v_acc := immo_s3_task(v_acc, 'key_reading', p_text, jsonb_build_object('meter_point_id', p_point, 'register_id', p_register, 'date', p_date, 'reading_kind_code', p_kind));
        RETURN v_acc || jsonb_build_object('key_readings', COALESCE(v_acc -> 'key_readings', '[]'::jsonb) || jsonb_build_array(jsonb_build_object('meter_point_id', p_point, 'date', p_date, 'reading_kind_code', p_kind, 'value', NULL, 'status', 'missing')));
    END IF;
    IF p_save THEN
        IF EXISTS (SELECT 1 FROM meter_readings_immo WHERE register_id = p_register AND reading_date = p_date AND reading_kind_code = p_kind) THEN
            v_acc := immo_s3_cnt(v_acc, 'meter_readings', false);
        ELSE
            PERFORM immo_save_reading(jsonb_build_object('register_id', p_register, 'reading_date', p_date, 'value', p_value, 'reading_kind_code', p_kind, 'note', p_text));
            v_acc := immo_s3_cnt(v_acc, 'meter_readings', true);
        END IF;
    END IF;
    RETURN v_acc || jsonb_build_object('key_readings', COALESCE(v_acc -> 'key_readings', '[]'::jsonb) || jsonb_build_array(jsonb_build_object('meter_point_id', p_point, 'date', p_date, 'reading_kind_code', p_kind, 'value', p_value, 'status', 'recorded')));
END
$$;

-- Zählerwechsel: altes Gerät bis zum Vortag des Stichtags (valid_to = Endstandtag), neues ab dem Stichtag; Endstand removal_end und Anfangsstand install_start sind nötig
CREATE OR REPLACE FUNCTION immo_s3_chg_meter_swap(p_acc jsonb, p_ctx jsonb, p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc   jsonb := p_acc;
    v_bld   integer := (p_ctx ->> 'building_id')::integer;
    v_x     date := (p_ctx ->> 'effective_from')::date;
    v_pt    integer := immo_s3_chg_point(p, v_bld);
    mp      meter_points_immo%ROWTYPE;
    v_old   meter_devices_immo%ROWTYPE;
    nd      jsonb := immo_s3_obj(p, 'new_device');
    v_ne    jsonb;
    v_end   numeric;
    v_start numeric;
    v_serial text;
    v_oreg  integer;
    v_xe    date;
    v_regs  jsonb;
    v_new   integer;
    v_allow boolean := immo_pj_bool(p, 'allow_missing_readings', false);
    v_dry   boolean := immo_pj_bool(p, 'dry_run', false) OR immo_pj_bool(immo_s3_obj(p, 'opts'), 'dry_run', false);
BEGIN
    IF v_pt IS NULL THEN PERFORM immo_raise('param', 'Die Messstelle (meter_point_id oder meter_point) fehlt', jsonb_build_object('field', 'meter_point_id')); END IF;
    IF nd IS NULL THEN PERFORM immo_raise('param', 'Das neue Gerät (new_device) fehlt', jsonb_build_object('field', 'new_device')); END IF;
    SELECT * INTO mp FROM meter_points_immo WHERE id = v_pt;
    IF mp.point_kind_code <> 'physical' THEN PERFORM immo_raise('param', 'Nur an einer physischen Messstelle gibt es einen Zählerwechsel', jsonb_build_object('meter_point_id', v_pt)); END IF;
    v_serial := immo_s3_txt(nd, 'serial_no');
    IF v_serial IS NOT NULL AND EXISTS (SELECT 1 FROM meter_devices_immo WHERE meter_point_id = v_pt AND serial_no = v_serial AND valid_from = v_x) THEN
        v_acc := immo_s3_warn(v_acc, 'already_applied', 'Der Zählerwechsel ist zu diesem Stichtag bereits erfasst; es wurde nichts doppelt angelegt', jsonb_build_object('meter_point_id', v_pt, 'serial_no', v_serial));
        RETURN immo_s3_chg_res(v_acc, 'meter_point_id', to_jsonb(v_pt));
    END IF;
    SELECT * INTO v_old FROM meter_devices_immo WHERE meter_point_id = v_pt AND valid_to IS NULL AND valid_from < v_x ORDER BY valid_from DESC, id DESC LIMIT 1;
    IF v_old.id IS NULL THEN PERFORM immo_raise('not_found', 'Kein offenes Gerät vor dem Stichtag an dieser Messstelle', jsonb_build_object('meter_point_id', v_pt, 'effective_date', v_x)); END IF;
    SELECT id INTO v_oreg FROM meter_registers_immo WHERE device_id = v_old.id AND valid_to IS NULL ORDER BY is_primary DESC, sort, id LIMIT 1;
    v_end := COALESCE(immo_s3_num(immo_s3_obj(p, 'old_end_reading', 'end_reading'), 'value'), immo_s3_num(p, 'end_value'));
    v_ne  := COALESCE(immo_s3_obj(nd, 'initial_reading', 'start_reading'), immo_s3_obj(p, 'new_start_reading', 'start_reading'));
    v_start := COALESCE(immo_s3_num(v_ne, 'value'), immo_s3_num(p, 'start_value'));
    IF (v_end IS NULL OR v_start IS NULL) AND NOT v_dry AND NOT v_allow THEN
        PERFORM immo_raise('param', 'Beide Zählerstände zum Tauschtag sind nötig: Endstand des alten (old_end_reading.value) und Anfangsstand des neuen Geräts (new_device.initial_reading.value)',
                           jsonb_build_object('end_missing', v_end IS NULL, 'start_missing', v_start IS NULL));
    END IF;
    -- Endstand am letzten Tag des alten Geräts (Standard: Vortag des Stichtags; die Verbrauchsreihe ordnet Einbau vor Ausbau, deshalb nie am selben Tag)
    v_xe := COALESCE(immo_s3_date(immo_s3_obj(p, 'old_end_reading', 'end_reading'), 'date'), v_x - 1);
    IF v_xe >= v_x OR v_xe < v_old.valid_from THEN PERFORM immo_raise('param', 'Das Datum des Endstands muss vor dem Stichtag und nach dem Einbau des alten Geräts liegen', jsonb_build_object('end_date', v_xe, 'effective_date', v_x)); END IF;
    v_acc := immo_s3_chg_key_reading(v_acc, v_oreg, v_pt, v_xe, 'removal_end', v_end, 'Endstand des ausgebauten Zählers erfassen');
    UPDATE meter_registers_immo SET valid_to = v_xe WHERE device_id = v_old.id AND valid_to IS NULL;
    UPDATE meter_devices_immo SET valid_to = v_xe WHERE id = v_old.id;
    -- neues Gerät: Register des alten übernehmen, wenn nicht angegeben
    v_regs := CASE WHEN jsonb_typeof(nd -> 'registers') = 'array' AND jsonb_array_length(nd -> 'registers') > 0 THEN nd -> 'registers'
                   ELSE COALESCE((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('register_type_code', r.register_type_code, 'label', r.label, 'unit_code', r.unit_code, 'is_primary', r.is_primary,
                                                    'obis_code', r.obis_code, 'sort', r.sort)) ORDER BY r.is_primary DESC, r.sort, r.id) FROM meter_registers_immo r WHERE r.device_id = v_old.id), '[]'::jsonb) END;
    nd := nd || jsonb_build_object('valid_from', v_x, 'registers', v_regs)
             || CASE WHEN v_start IS NOT NULL THEN jsonb_build_object('initial_reading', jsonb_build_object('date', v_x, 'value', v_start, 'kind', 'install_start')) ELSE '{}'::jsonb END;
    v_acc := immo_s3_device(v_acc, p_ctx, v_pt, mp.code, nd, mp.unit_code, v_x);
    SELECT id INTO v_new FROM meter_devices_immo WHERE meter_point_id = v_pt AND valid_from = v_x AND id <> v_old.id ORDER BY id DESC LIMIT 1;
    IF v_start IS NULL THEN
        v_acc := immo_s3_task(v_acc, 'key_reading', 'Anfangsstand des neuen Zählers am Tauschtag erfassen', jsonb_build_object('meter_point_id', v_pt, 'device_id', v_new, 'date', v_x, 'reading_kind_code', 'install_start'));
        v_acc := v_acc || jsonb_build_object('key_readings', COALESCE(v_acc -> 'key_readings', '[]'::jsonb) || jsonb_build_array(jsonb_build_object('meter_point_id', v_pt, 'date', v_x, 'reading_kind_code', 'install_start', 'value', NULL, 'status', 'missing')));
    ELSE
        v_acc := v_acc || jsonb_build_object('key_readings', COALESCE(v_acc -> 'key_readings', '[]'::jsonb) || jsonb_build_array(jsonb_build_object('meter_point_id', v_pt, 'date', v_x, 'reading_kind_code', 'install_start', 'value', v_start, 'status', 'recorded')));
    END IF;
    IF (SELECT count(*) FROM meter_registers_immo WHERE device_id = v_old.id) > 1 THEN
        v_acc := immo_s3_task(v_acc, 'key_reading', 'Das alte Gerät hat mehrere Register: Endstände der übrigen Register am Tauschtag erfassen', jsonb_build_object('meter_point_id', v_pt, 'device_id', v_old.id, 'date', v_x));
    END IF;
    v_acc := immo_s3_step(v_acc, 'meter_swap');
    RETURN immo_s3_chg_res(immo_s3_chg_res(immo_s3_chg_res(v_acc, 'meter_point_id', to_jsonb(v_pt)), 'old_device_id', to_jsonb(v_old.id)), 'new_device_id', to_jsonb(v_new));
END
$$;

-- Unterzähler nachträglich: neue Messstelle in der Einheit, Term -1 am Rest, Zuordnung zur Einheit; der Rest sinkt ab dem Stichtag
CREATE OR REPLACE FUNCTION immo_s3_chg_submeter(p_acc jsonb, p_ctx jsonb, p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc   jsonb := p_acc;
    v_bld   integer := (p_ctx ->> 'building_id')::integer;
    v_x     date := (p_ctx ->> 'effective_from')::date;
    v_par   integer := immo_s3_chg_point(p, v_bld, ARRAY['parent_point_id', 'residual_point_id', 'parent_point', 'residual_point', 'meter_point_id']);
    v_par_r meter_points_immo%ROWTYPE;
    v_unit  integer := immo_s3_unit_id('{}'::jsonb, COALESCE(p -> 'unit_id', p -> 'unit'));
    v_key   text := immo_s3_txt(p, 'key', 'code');
    v_med   text;
    v_spec  jsonb;
    v_pid   integer;
    v_rep   integer := immo_s3_chg_point(p, v_bld, ARRAY['replaces_point_id']);
    v_ir    jsonb := immo_s3_obj(p, 'initial_reading', 'start_reading');
    v_sp    text := COALESCE(immo_s3_txt(p, 'supply_party'), 'landlord');
BEGIN
    IF v_par IS NULL THEN PERFORM immo_raise('param', 'Die Rest-Messstelle (parent_point_id oder residual_point) fehlt', jsonb_build_object('field', 'parent_point_id')); END IF;
    IF v_unit IS NULL OR NOT EXISTS (SELECT 1 FROM units_immo WHERE id = v_unit AND building_id = v_bld) THEN PERFORM immo_raise('not_found', 'Die Einheit des Unterzählers fehlt oder gehört nicht zum Haus', jsonb_build_object('unit_id', COALESCE(p -> 'unit_id', p -> 'unit'))); END IF;
    IF v_key IS NULL THEN PERFORM immo_raise('param', 'Der Schlüssel des Unterzählers (key) fehlt', jsonb_build_object('field', 'key')); END IF;
    SELECT * INTO v_par_r FROM meter_points_immo WHERE id = v_par;
    v_med := COALESCE(immo_s3_txt(p, 'medium'), v_par_r.medium_code);
    IF NOT EXISTS (SELECT 1 FROM meter_terms_immo WHERE parent_point_id = v_par AND valid_from <= v_x AND (valid_to IS NULL OR valid_to >= v_x)) THEN
        v_acc := immo_s3_warn(v_acc, 'parent_without_terms', 'Die Messstelle hat zum Stichtag keine Terme: sie ist keine Rest-Messstelle, der Unterzähler mindert nichts', jsonb_build_object('meter_point_id', v_par));
    END IF;
    v_spec := jsonb_build_object('key', v_key, 'medium', v_med, 'scope', 'unit:' || v_unit, 'valid_from', v_x, 'supply_party', v_sp,
                                 'assign', COALESCE(p -> 'assign', to_jsonb(CASE WHEN v_sp = 'landlord' THEN 'unit:' || v_unit ELSE 'excluded' END)));
    IF jsonb_typeof(p -> 'device') = 'object' THEN v_spec := v_spec || jsonb_build_object('device', p -> 'device'); END IF;
    v_spec := v_spec || jsonb_strip_nulls(jsonb_build_object('serial_no', immo_s3_txt(p, 'serial_no'), 'name', immo_s3_txt(p, 'name'), 'unit_code', immo_s3_txt(p, 'unit_code'),
                          'class', immo_s3_txt(p, 'class'), 'meter_type_code', immo_s3_txt(p, 'meter_type_code'), 'factor', immo_s3_num(p, 'factor'),
                          'initial_reading', CASE WHEN immo_s3_num(v_ir, 'value') IS NOT NULL THEN jsonb_build_object('date', COALESCE(immo_s3_date(v_ir, 'date'), v_x - 1), 'value', immo_s3_num(v_ir, 'value'), 'kind', 'install_start') END));
    v_acc := immo_s3_point(v_acc, p_ctx, v_spec);
    v_pid := (v_acc ->> 'last_id')::integer;
    v_acc := immo_s3_term(v_acc, v_par, v_pid, -1, v_x);
    IF v_rep IS NOT NULL THEN
        UPDATE meter_terms_immo SET valid_to = v_x - 1 WHERE child_point_id = v_rep AND parent_point_id = v_par AND valid_to IS NULL AND valid_from < v_x;
        UPDATE meter_assignments_immo SET valid_to = v_x - 1 WHERE meter_point_id = v_rep AND valid_to IS NULL AND valid_from < v_x;
        v_acc := immo_s3_warn(v_acc, 'replaces_point', 'Die ersetzte Messstelle ist ab dem Stichtag nicht mehr Teil der Rest-Rechnung', jsonb_build_object('replaced_point_id', v_rep));
    END IF;
    IF immo_s3_num(v_ir, 'value') IS NULL THEN
        v_acc := immo_s3_task(v_acc, 'key_reading', 'Anfangsablesung des Unterzählers zum Einbau erfassen (Stand am Vortag des Stichtags)', jsonb_build_object('meter_point_id', v_pid, 'date', v_x - 1, 'reading_kind_code', 'install_start'));
        v_acc := v_acc || jsonb_build_object('key_readings', COALESCE(v_acc -> 'key_readings', '[]'::jsonb) || jsonb_build_array(jsonb_build_object('meter_point_id', v_pid, 'date', v_x, 'reading_kind_code', 'install_start', 'value', NULL, 'status', 'missing')));
    ELSE
        v_acc := v_acc || jsonb_build_object('key_readings', COALESCE(v_acc -> 'key_readings', '[]'::jsonb) || jsonb_build_array(jsonb_build_object('meter_point_id', v_pid, 'date', COALESCE(immo_s3_date(v_ir, 'date'), v_x - 1), 'reading_kind_code', 'install_start', 'value', immo_s3_num(v_ir, 'value'), 'status', 'recorded')));
    END IF;
    v_acc := immo_s3_warn(v_acc, 'rest_until_install', 'Bis zum Stichtag bleibt der Verbrauch der Einheit im Rest; ab dem Stichtag wird er gemessen und vom Rest abgezogen', jsonb_build_object('effective_date', v_x));
    v_acc := immo_s3_step(v_acc, 'submeter');
    RETURN immo_s3_chg_res(immo_s3_chg_res(v_acc, 'meter_point_id', to_jsonb(v_pid)), 'parent_point_id', to_jsonb(v_par));
END
$$;

-- Mietereigener Anschluss: Messstelle beim Mieter, Zuordnung ausgeschlossen, Terme und Verträge des Vermieters enden, Lieferantenwechsel wird vermerkt
CREATE OR REPLACE FUNCTION immo_s3_chg_tenant_connection(p_acc jsonb, p_ctx jsonb, p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc   jsonb := p_acc;
    v_bld   integer := (p_ctx ->> 'building_id')::integer;
    v_x     date := (p_ctx ->> 'effective_from')::date;
    v_pt    integer := immo_s3_chg_point(p, v_bld);
    mp      meter_points_immo%ROWTYPE;
    v_reg   integer;
    v_end   numeric := COALESCE(immo_s3_num(immo_s3_obj(p, 'final_reading', 'end_reading'), 'value'), immo_s3_num(p, 'end_value'));
    v_sw    integer;
    v_n     integer;
    v_to    integer := immo_s3_int(p, 'to_contract_id');
BEGIN
    IF v_pt IS NULL THEN PERFORM immo_raise('param', 'Die Messstelle (meter_point_id oder meter_point) fehlt', jsonb_build_object('field', 'meter_point_id')); END IF;
    SELECT * INTO mp FROM meter_points_immo WHERE id = v_pt;
    IF mp.supply_party_code = 'tenant' AND EXISTS (SELECT 1 FROM meter_assignments_immo WHERE meter_point_id = v_pt AND target_code = 'excluded' AND valid_from = v_x) THEN
        v_acc := immo_s3_warn(v_acc, 'already_applied', 'Der mietereigene Anschluss ist zu diesem Stichtag bereits erfasst; es wurde nichts doppelt angelegt', jsonb_build_object('meter_point_id', v_pt));
        RETURN immo_s3_chg_res(v_acc, 'meter_point_id', to_jsonb(v_pt));
    END IF;
    IF v_to IS NOT NULL AND NOT EXISTS (SELECT 1 FROM contracts_immo WHERE id = v_to) THEN PERFORM immo_raise('not_found', 'Der neue Liefervertrag existiert nicht', jsonb_build_object('to_contract_id', v_to)); END IF;
    -- Schlussablesung für den Vermieter am Stichtag
    IF mp.point_kind_code = 'physical' THEN
        SELECT r.id INTO v_reg FROM meter_registers_immo r JOIN meter_devices_immo d ON d.id = r.device_id
         WHERE d.meter_point_id = v_pt AND d.valid_from <= v_x AND (d.valid_to IS NULL OR d.valid_to >= v_x) ORDER BY r.is_primary DESC, r.sort, r.id LIMIT 1;
        IF v_reg IS NOT NULL THEN
            v_acc := immo_s3_chg_key_reading(v_acc, v_reg, v_pt, v_x, 'key_date', v_end, 'Schlussablesung zum Übergang auf den mietereigenen Anschluss erfassen');
        END IF;
    END IF;
    -- Zuordnungen und Terme des Vermieters enden am Vortag; ab dem Stichtag ist der Zähler ausgeschlossen
    UPDATE meter_assignments_immo SET valid_to = v_x - 1 WHERE meter_point_id = v_pt AND valid_to IS NULL AND valid_from < v_x;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_acc := immo_s3_chg_res(v_acc, 'assignments_closed', to_jsonb(v_n));
    UPDATE meter_terms_immo SET valid_to = v_x - 1 WHERE child_point_id = v_pt AND valid_to IS NULL AND valid_from < v_x;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_acc := immo_s3_chg_res(v_acc, 'terms_closed', to_jsonb(v_n));
    v_acc := immo_s3_assign(v_acc, p_ctx, v_pt, jsonb_build_object('target', 'excluded', 'valid_from', v_x), v_x);
    UPDATE supply_contract_points_immo SET valid_to = v_x - 1 WHERE meter_point_id = v_pt AND valid_to IS NULL AND valid_from < v_x;
    v_acc := immo_s3_chg_res(v_acc, 'old_supply_party', to_jsonb(mp.supply_party_code));
    UPDATE meter_points_immo SET supply_party_code = 'tenant' WHERE id = v_pt;
    IF NOT EXISTS (SELECT 1 FROM supplier_switches_immo WHERE meter_point_id = v_pt AND switch_date = v_x) THEN
        INSERT INTO supplier_switches_immo (meter_point_id, from_contract_id, to_contract_id, switch_date, reason)
        VALUES (v_pt, (SELECT contract_id FROM supply_contract_points_immo WHERE meter_point_id = v_pt AND valid_to = v_x - 1 ORDER BY id DESC LIMIT 1), v_to, v_x, COALESCE(immo_s3_txt(p, 'reason'), 'tenant_own_connection'))
        RETURNING id INTO v_sw;
        v_acc := immo_s3_cnt(v_acc, 'supplier_switches', true);
    END IF;
    v_acc := immo_s3_task(v_acc, 'prepayment_remove', 'Vorauszahlung des Mieters für dieses Medium prüfen und streichen; die Kosten des Mediums werden nicht mehr umgelegt', jsonb_build_object('meter_point_id', v_pt, 'medium_code', mp.medium_code, 'date', v_x));
    v_acc := immo_s3_find(v_acc, 'info', 'TENANT-CONNECTION', 'Der Anschluss läuft ab dem Stichtag auf den Mieter; die Kosten des Mediums gehören nicht mehr in die Abrechnung des Vermieters', NULL, 'Mietvertrag und Vorauszahlung anpassen', jsonb_build_object('meter_point_id', v_pt));
    v_acc := immo_s3_step(v_acc, 'tenant_connection');
    RETURN immo_s3_chg_res(immo_s3_chg_res(v_acc, 'meter_point_id', to_jsonb(v_pt)), 'switch_id', to_jsonb(v_sw));
END
$$;

-- Heizungswechsel bzw. Wärmepumpe nachträglich: alte Konfiguration endet am Vortag, die neue beginnt am Stichtag; Stichtagsablesungen werden Aufgaben
CREATE OR REPLACE FUNCTION immo_s3_chg_heating(p_acc jsonb, p_ctx jsonb, p jsonb, p_heat_pump boolean) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc   jsonb := p_acc;
    v_bld   integer := (p_ctx ->> 'building_id')::integer;
    v_x     date := (p_ctx ->> 'effective_from')::date;
    h       jsonb;
    hw      jsonb := immo_s3_obj(p, 'hot_water');
    v_type  text;
    v_old   record;
    v_pt    integer;
    v_reg   integer;
    v_cfg   integer;
    v_n     integer;
BEGIN
    h := COALESCE(immo_s3_obj(p, 'heating'), '{}'::jsonb) || (p - 'effective_date' - 'building_id' - 'opts' - 'dry_run' - 'hot_water' - 'heating' - 'final_reading' - 'assumptions' - 'acknowledge_locked' - 'tag')
         || jsonb_build_object('valid_from', v_x);
    v_type := COALESCE(immo_s3_txt(h, 'type', 'heating_type_code'), CASE WHEN p_heat_pump THEN 'heat_pump' END);
    IF v_type IS NULL THEN PERFORM immo_raise('param', 'Die neue Heizungsart (heating_type_code) fehlt', jsonb_build_object('field', 'heating_type_code')); END IF;
    h := h || jsonb_build_object('heating_type_code', v_type);
    IF p_heat_pump AND immo_s3_date(h, 'heat_pump_since') IS NULL THEN h := h || jsonb_build_object('heat_pump_since', v_x); END IF;
    -- alte Konfiguration schließen (nichts löschen)
    FOR v_old IN SELECT id, heating_type_code FROM heating_configs_immo WHERE building_id = v_bld AND valid_to IS NULL AND valid_from < v_x ORDER BY valid_from DESC LOOP
        UPDATE heating_configs_immo SET valid_to = v_x - 1 WHERE id = v_old.id;
        v_acc := immo_s3_chg_res(v_acc, 'closed_heating_config_id', to_jsonb(v_old.id));
        v_acc := immo_s3_chg_res(v_acc, 'old_heating_type_code', to_jsonb(v_old.heating_type_code));
    END LOOP;
    UPDATE cost_transfers_immo SET valid_to = v_x - 1 WHERE building_id = v_bld AND valid_to IS NULL AND valid_from < v_x;
    -- Endstand des bisherigen Brennstoffzählers
    v_pt := immo_s3_chg_point(COALESCE(immo_s3_obj(p, 'final_reading'), '{}'::jsonb), v_bld);
    IF v_pt IS NOT NULL THEN
        SELECT r.id INTO v_reg FROM meter_registers_immo r JOIN meter_devices_immo d ON d.id = r.device_id
         WHERE d.meter_point_id = v_pt AND d.valid_from <= v_x AND (d.valid_to IS NULL OR d.valid_to >= v_x) ORDER BY r.is_primary DESC, r.sort, r.id LIMIT 1;
        v_acc := immo_s3_chg_key_reading(v_acc, v_reg, v_pt, v_x, 'key_date', immo_s3_num(immo_s3_obj(p, 'final_reading'), 'value'), 'Endstand des bisherigen Brennstoffzählers zum Stichtag erfassen');
    ELSE
        v_acc := immo_s3_task(v_acc, 'key_reading', 'Stichtagsablesung des bisherigen Brennstoff- oder Wärmezählers erfassen', jsonb_build_object('building_id', v_bld, 'date', v_x, 'reading_kind_code', 'key_date'));
    END IF;
    v_acc := immo_s3_heating(v_acc, p_ctx, h, hw);
    IF p_heat_pump AND immo_s3_obj(h, 'power_meter') IS NOT NULL AND immo_s3_num(immo_s3_obj(immo_s3_obj(h, 'power_meter'), 'initial_reading'), 'value') IS NULL THEN
        v_acc := immo_s3_task(v_acc, 'key_reading', 'Anfangsstand des Wärmepumpen-Stromzählers zum Stichtag erfassen', jsonb_build_object('building_id', v_bld, 'date', v_x, 'reading_kind_code', 'install_start'));
    END IF;
    SELECT id INTO v_cfg FROM heating_configs_immo WHERE building_id = v_bld AND valid_from = v_x AND heating_type_code = v_type ORDER BY id LIMIT 1;
    v_acc := immo_s3_task(v_acc, 'review_alloc_rules', 'Verteilregeln der Heizkosten und des Warmwassers prüfen (neue Heizungsart)', jsonb_build_object('building_id', v_bld, 'date', v_x));
    v_acc := immo_s3_step(v_acc, 'heating');
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN immo_s3_chg_res(v_acc, 'heating_config_id', to_jsonb(v_cfg));
END
$$;

-- Abrechnungskreis des Hauses am Stichtag
CREATE OR REPLACE FUNCTION immo_s3_chg_group_of(p_building integer, p_date date) RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT billing_group_id FROM billing_group_members_immo WHERE building_id = p_building AND valid_from <= p_date AND (valid_to IS NULL OR valid_to >= p_date) ORDER BY valid_from DESC, id DESC LIMIT 1
$$;

-- Schlüsselwechsel: Regel zum Stichtag schließen, mit Teilen, Ausschlüssen und Gewichten kopieren und die angegebenen Felder ändern. Nur zum Beginn eines Abrechnungszeitraums ohne Bestätigung.
CREATE OR REPLACE FUNCTION immo_s3_chg_alloc_key(p_acc jsonb, p_ctx jsonb, p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc   jsonb := p_acc;
    v_bld   integer := (p_ctx ->> 'building_id')::integer;
    v_x     date := (p_ctx ->> 'effective_from')::date;
    v_grp   integer := COALESCE(immo_s3_int(p, 'billing_group_id'), immo_s3_chg_group_of(v_bld, v_x));
    v_ct    text := immo_s3_txt(p, 'cost_type_code');
    v_old   alloc_rules_immo%ROWTYPE;
    v_new   integer;
    v_op    record;
    v_np    integer;
    pa      jsonb;
    ov      jsonb;
    v_parts jsonb := immo_s3_arr(p, 'parts');
    v_role  text := immo_s3_txt(p, 'part_role_code');
    v_mid   record;
    v_dry   boolean := immo_pj_bool(p, 'dry_run', false) OR immo_pj_bool(immo_s3_obj(p, 'opts'), 'dry_run', false);
    v_min   integer;
    v_k     text;
    v_m     text;
BEGIN
    IF v_ct IS NULL THEN PERFORM immo_raise('param', 'Die Kostenart (cost_type_code) fehlt', jsonb_build_object('field', 'cost_type_code')); END IF;
    IF v_grp IS NULL THEN PERFORM immo_raise('not_found', 'Das Haus gehört zu diesem Stichtag keinem Abrechnungskreis an', jsonb_build_object('building_id', v_bld)); END IF;
    SELECT * INTO v_old FROM alloc_rules_immo WHERE billing_group_id = v_grp AND cost_type_code = v_ct AND valid_from <= v_x AND (valid_to IS NULL OR valid_to >= v_x) ORDER BY valid_from DESC, id DESC LIMIT 1;
    IF v_old.id IS NULL THEN PERFORM immo_raise('not_found', 'Es gibt keine Verteilregel dieser Kostenart zum Stichtag', jsonb_build_object('cost_type_code', v_ct, 'billing_group_id', v_grp)); END IF;
    IF v_old.valid_from = v_x THEN
        v_acc := immo_s3_warn(v_acc, 'already_applied', 'Zum Stichtag beginnt bereits eine Regel dieser Kostenart; es wurde nichts doppelt angelegt', jsonb_build_object('rule_id', v_old.id));
        RETURN immo_s3_chg_res(v_acc, 'rule_id', to_jsonb(v_old.id));
    END IF;
    -- Wechsel mitten im Abrechnungszeitraum: nur mit Bestätigung (Schlüssel gelten einheitlich für den Zeitraum)
    SELECT s.id, s.period_from, s.period_to INTO v_mid FROM settlements_immo s WHERE s.billing_group_id = v_grp AND s.period_from < v_x AND s.period_to >= v_x ORDER BY s.period_from LIMIT 1;
    IF v_mid.id IS NOT NULL THEN
        v_acc := immo_s3_find(v_acc, 'blocking', 'KEY-CHANGED-MID-PERIOD', 'Der Verteilschlüssel wechselt mitten im Abrechnungszeitraum', '§ 556a Abs. 2 BGB',
                              'Nur mit bestätigter Abweichung; sonst den Schlüssel zum Beginn des nächsten Zeitraums wechseln', jsonb_build_object('period_from', v_mid.period_from, 'period_to', v_mid.period_to));
        IF NOT v_dry AND NOT immo_pj_bool(p, 'confirm_mid_period', false) THEN
            PERFORM immo_raise('needs_confirmation', 'Der Wechsel liegt mitten im Abrechnungszeitraum; bitte mit confirm_mid_period bestätigen oder zum Beginn des nächsten Zeitraums wechseln',
                               jsonb_build_object('period_from', v_mid.period_from, 'period_to', v_mid.period_to));
        END IF;
    END IF;
    v_acc := immo_s3_find(v_acc, 'info', 'KEY-DEVIATES-FROM-CONTRACT', 'Der neue Schlüssel kann von der Klausel im Mietvertrag abweichen', '§ 556a BGB', 'Mietverträge auf eine abweichende Umlageklausel prüfen', NULL);
    -- Regel schließen und kopieren
    UPDATE alloc_rules_immo SET valid_to = v_x - 1 WHERE id = v_old.id;
    INSERT INTO alloc_rules_immo (plot_id, billing_group_id, building_id, cost_type_code, name, calc_profile_code, time_basis_code, vacancy_mode_code, cost_principle_code, parent_rule_id, rounding_scale, key_text, valid_from, note)
    VALUES (v_old.plot_id, v_old.billing_group_id, v_old.building_id, v_old.cost_type_code, v_old.name, v_old.calc_profile_code, v_old.time_basis_code, v_old.vacancy_mode_code, v_old.cost_principle_code,
            v_old.parent_rule_id, v_old.rounding_scale, COALESCE(immo_s3_txt(p, 'key_text'), v_old.key_text), v_x, 'Schlüsselwechsel ab ' || v_x) RETURNING id INTO v_new;
    v_acc := immo_s3_cnt(v_acc, 'alloc_rules', true);
    SELECT min(sort) INTO v_min FROM alloc_rule_parts_immo WHERE rule_id = v_old.id;
    FOR v_op IN SELECT * FROM alloc_rule_parts_immo WHERE rule_id = v_old.id ORDER BY sort, id LOOP
        -- Änderungen für diesen Teil: aus parts (Rolle oder Reihenfolge) oder aus den Feldern der Nutzlast (Teil der Rolle, sonst der erste)
        ov := NULL;
        FOR pa IN SELECT value FROM jsonb_array_elements(v_parts) LOOP
            IF jsonb_typeof(pa) = 'object' AND ((immo_s3_txt(pa, 'part_role_code') IS NOT NULL AND immo_s3_txt(pa, 'part_role_code') = v_op.part_role_code)
                                                OR (immo_s3_txt(pa, 'part_role_code') IS NULL AND immo_s3_int(pa, 'sort') IS NOT DISTINCT FROM v_op.sort)) THEN ov := pa; END IF;
        END LOOP;
        IF ov IS NULL AND jsonb_array_length(v_parts) = 0 AND (immo_s3_txt(p, 'key_type_code') IS NOT NULL OR immo_s3_txt(p, 'metric_type_code') IS NOT NULL OR immo_s3_num(p, 'share_value') IS NOT NULL)
           AND ((v_role IS NOT NULL AND v_op.part_role_code = v_role) OR (v_role IS NULL AND v_op.sort = v_min)) THEN ov := p; END IF;
        v_k := COALESCE(immo_s3_txt(ov, 'key_type_code'), v_op.key_type_code);
        v_m := COALESCE(immo_s3_txt(ov, 'metric_type_code'), v_op.metric_type_code);
        IF NOT EXISTS (SELECT 1 FROM alloc_key_types_immo WHERE code = v_k) THEN PERFORM immo_raise('param', 'Unbekannte Schlüsselart', jsonb_build_object('key_type_code', v_k)); END IF;
        IF v_m IS NOT NULL AND NOT EXISTS (SELECT 1 FROM metric_types_immo WHERE code = v_m) THEN PERFORM immo_raise('param', 'Unbekannte Kennzahlart', jsonb_build_object('metric_type_code', v_m)); END IF;
        IF immo_s3_txt(ov, 'meter_class_code') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM meter_classes_immo WHERE code = immo_s3_txt(ov, 'meter_class_code')) THEN PERFORM immo_raise('param', 'Unbekannte Verbrauchsklasse', jsonb_build_object('meter_class_code', immo_s3_txt(ov, 'meter_class_code'))); END IF;
        IF immo_s3_txt(ov, 'share_kind_code') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM alloc_share_kinds_immo WHERE code = immo_s3_txt(ov, 'share_kind_code')) THEN PERFORM immo_raise('param', 'Unbekannte Anteilsart', jsonb_build_object('share_kind_code', immo_s3_txt(ov, 'share_kind_code'))); END IF;
        INSERT INTO alloc_rule_parts_immo (rule_id, sort, part_role_code, share_kind_code, share_value, key_type_code, metric_type_code, meter_class_code, include_common, direct_unit_id, direct_recipient_kind_code,
                                           flat_amount, missing_meter_policy_code, fallback_metric_type_code, area_fallback_threshold_pct, tenancy_split_code, time_weighted, time_basis_code, vacancy_mode_code, key_text, note)
        VALUES (v_new, v_op.sort, v_op.part_role_code, COALESCE(immo_s3_txt(ov, 'share_kind_code'), v_op.share_kind_code), COALESCE(immo_s3_num(ov, 'share_value'), v_op.share_value), v_k, v_m,
                COALESCE(immo_s3_txt(ov, 'meter_class_code'), v_op.meter_class_code), COALESCE(immo_pj_bool(ov, 'include_common', v_op.include_common), v_op.include_common), v_op.direct_unit_id, v_op.direct_recipient_kind_code,
                COALESCE(immo_s3_num(ov, 'flat_amount'), v_op.flat_amount), COALESCE(immo_s3_txt(ov, 'missing_meter_policy_code'), v_op.missing_meter_policy_code),
                COALESCE(immo_s3_txt(ov, 'fallback_metric_type_code'), v_op.fallback_metric_type_code), v_op.area_fallback_threshold_pct, v_op.tenancy_split_code, v_op.time_weighted, v_op.time_basis_code,
                v_op.vacancy_mode_code, v_op.key_text, v_op.note) RETURNING id INTO v_np;
        v_acc := immo_s3_cnt(v_acc, 'alloc_rule_parts', true);
        -- Ausschlüsse/Faktoren und Gewichte laufen weiter (offene Zeilen neu ab Stichtag)
        UPDATE alloc_rule_part_scopes_immo SET valid_to = v_x - 1 WHERE part_id = v_op.id AND valid_to IS NULL AND valid_from < v_x;
        INSERT INTO alloc_rule_part_scopes_immo (part_id, unit_id, unit_type_code, usage_class_code, contract_id, is_included, factor, reason, valid_from)
        SELECT v_np, unit_id, unit_type_code, usage_class_code, contract_id, is_included, factor, reason, v_x FROM alloc_rule_part_scopes_immo WHERE part_id = v_op.id AND valid_to = v_x - 1;
        UPDATE alloc_rule_part_weights_immo SET valid_to = v_x - 1 WHERE part_id = v_op.id AND valid_to IS NULL AND valid_from < v_x;
        INSERT INTO alloc_rule_part_weights_immo (part_id, unit_id, contract_id, weight, valid_from)
        SELECT v_np, unit_id, contract_id, weight, v_x FROM alloc_rule_part_weights_immo WHERE part_id = v_op.id AND valid_to = v_x - 1;
        -- neue Gewichte aus der Nutzlast (je Einheit)
        IF ov IS NOT NULL AND jsonb_typeof(ov -> 'weights') = 'array' THEN
            DELETE FROM alloc_rule_part_weights_immo WHERE part_id = v_np;
            INSERT INTO alloc_rule_part_weights_immo (part_id, unit_id, weight, valid_from)
            SELECT v_np, (SELECT id FROM units_immo WHERE id = immo_s3_unit_id('{}'::jsonb, w -> 'unit')), immo_s3_num(w, 'weight'), v_x FROM jsonb_array_elements(ov -> 'weights') w WHERE immo_s3_num(w, 'weight') IS NOT NULL;
        END IF;
    END LOOP;
    v_acc := immo_s3_step(v_acc, 'alloc_key');
    RETURN immo_s3_chg_res(immo_s3_chg_res(v_acc, 'old_rule_id', to_jsonb(v_old.id)), 'rule_id', to_jsonb(v_new));
END
$$;

-- Belegung und Personen: Belegungszeile und Kennzahl Personen zum Stichtag wechseln; Zwischenablesung der Verbrauchszähler der Einheit
CREATE OR REPLACE FUNCTION immo_s3_chg_occupancy(p_acc jsonb, p_ctx jsonb, p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc   jsonb := p_acc;
    v_bld   integer := (p_ctx ->> 'building_id')::integer;
    v_x     date := (p_ctx ->> 'effective_from')::date;
    v_unit  integer := immo_s3_unit_id('{}'::jsonb, COALESCE(p -> 'unit_id', p -> 'unit'));
    v_st    text := immo_s3_txt(p, 'occupancy_status_code', 'status');
    v_old   occupancies_immo%ROWTYPE;
    v_pers  numeric := immo_s3_num(p, 'persons');
    v_party integer := immo_s3_int(p, 'party_id');
    v_ctr   integer := immo_s3_int(p, 'contract_id');
    v_id    integer;
    v_oldp  numeric;
    pt      record;
    v_reg   integer;
    v_rd    jsonb;
    v_val   numeric;
    v_changed boolean;
    v_need  boolean := false;
BEGIN
    IF v_unit IS NULL OR NOT EXISTS (SELECT 1 FROM units_immo WHERE id = v_unit AND building_id = v_bld) THEN PERFORM immo_raise('not_found', 'Die Einheit fehlt oder gehört nicht zum Haus', jsonb_build_object('unit_id', COALESCE(p -> 'unit_id', p -> 'unit'))); END IF;
    IF v_st IS NOT NULL AND NOT EXISTS (SELECT 1 FROM occupancy_statuses_immo WHERE code = v_st) THEN PERFORM immo_raise('param', 'Unbekannter Belegungsstatus', jsonb_build_object('occupancy_status_code', v_st)); END IF;
    IF v_ctr IS NOT NULL AND NOT EXISTS (SELECT 1 FROM contracts_immo WHERE id = v_ctr) THEN PERFORM immo_raise('not_found', 'Der Vertrag existiert nicht', jsonb_build_object('contract_id', v_ctr)); END IF;
    IF v_party IS NOT NULL AND NOT EXISTS (SELECT 1 FROM parties_immo WHERE id = v_party) THEN PERFORM immo_raise('not_found', 'Die Person existiert nicht', jsonb_build_object('party_id', v_party)); END IF;
    SELECT * INTO v_old FROM occupancies_immo WHERE unit_id = v_unit AND valid_from <= v_x AND (valid_to IS NULL OR valid_to >= v_x) ORDER BY valid_from DESC, id DESC LIMIT 1;
    v_st := COALESCE(v_st, v_old.occupancy_status_code);
    IF v_st IS NULL THEN PERFORM immo_raise('param', 'Der Belegungsstatus (occupancy_status_code) fehlt', jsonb_build_object('field', 'occupancy_status_code')); END IF;
    v_changed := v_old.id IS NULL OR v_old.occupancy_status_code <> v_st OR v_old.party_id IS DISTINCT FROM COALESCE(v_party, v_old.party_id) OR v_old.contract_id IS DISTINCT FROM COALESCE(v_ctr, v_old.contract_id);
    IF v_old.id IS NOT NULL AND v_old.valid_from = v_x AND NOT v_changed THEN
        v_acc := immo_s3_warn(v_acc, 'already_applied', 'Zum Stichtag besteht bereits diese Belegung; es wurde nichts doppelt angelegt', jsonb_build_object('occupancy_id', v_old.id));
    ELSIF v_changed OR v_pers IS NOT NULL THEN
        IF v_changed THEN
            IF v_old.id IS NOT NULL AND v_old.valid_from = v_x THEN
                -- am selben Stichtag bereits erfasst: Zeile berichtigen statt eine überlappende anzulegen
                UPDATE occupancies_immo SET occupancy_status_code = v_st, contract_id = COALESCE(v_ctr, v_old.contract_id), party_id = COALESCE(v_party, v_old.party_id),
                       vacancy_reason_code = COALESCE(immo_s3_txt(p, 'vacancy_reason_code'), vacancy_reason_code) WHERE id = v_old.id;
                v_id := v_old.id;
                v_acc := immo_s3_cnt(v_acc, 'occupancies', false);
            ELSE
                IF v_old.id IS NOT NULL THEN UPDATE occupancies_immo SET valid_to = v_x - 1 WHERE id = v_old.id AND valid_from < v_x; END IF;
                INSERT INTO occupancies_immo (unit_id, occupancy_status_code, contract_id, party_id, vacancy_reason_code, valid_from, note)
                VALUES (v_unit, v_st, COALESCE(v_ctr, v_old.contract_id), COALESCE(v_party, v_old.party_id), immo_s3_txt(p, 'vacancy_reason_code'), v_x, immo_s3_txt(p, 'note')) RETURNING id INTO v_id;
                v_acc := immo_s3_cnt(v_acc, 'occupancies', true);
            END IF;
            v_need := true;
        END IF;
    END IF;
    -- Personen
    IF v_pers IS NOT NULL THEN
        SELECT value INTO v_oldp FROM unit_metrics_immo WHERE unit_id = v_unit AND metric_type_code = 'persons' AND valid_from <= v_x AND (valid_to IS NULL OR valid_to >= v_x) ORDER BY valid_from DESC, id DESC LIMIT 1;
        IF v_oldp IS DISTINCT FROM v_pers THEN
            IF EXISTS (SELECT 1 FROM unit_metrics_immo WHERE unit_id = v_unit AND metric_type_code = 'persons' AND valid_from = v_x) THEN
                UPDATE unit_metrics_immo SET value = v_pers WHERE unit_id = v_unit AND metric_type_code = 'persons' AND valid_from = v_x;
            ELSE
                UPDATE unit_metrics_immo SET valid_to = v_x - 1 WHERE unit_id = v_unit AND metric_type_code = 'persons' AND valid_to IS NULL AND valid_from < v_x;
                INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, measure_unit_code, source_code, source_ref, valid_from)
                VALUES ('persons', v_unit, v_pers, (SELECT measure_unit_code FROM metric_types_immo WHERE code = 'persons'), 'manual', 'Belegung ab ' || v_x, v_x);
                v_acc := immo_s3_cnt(v_acc, 'unit_metrics', true);
            END IF;
        END IF;
    END IF;
    -- Zwischenablesung bei Nutzerwechsel (Verbrauchszähler in der Einheit)
    IF v_need THEN
        FOR pt IN SELECT mp.id, mp.code FROM meter_points_immo mp WHERE mp.unit_id = v_unit AND mp.point_kind_code = 'physical' AND (mp.valid_to IS NULL OR mp.valid_to >= v_x) ORDER BY mp.id LOOP
            SELECT r.id INTO v_reg FROM meter_registers_immo r JOIN meter_devices_immo d ON d.id = r.device_id
             WHERE d.meter_point_id = pt.id AND d.valid_from <= v_x AND (d.valid_to IS NULL OR d.valid_to >= v_x) ORDER BY r.is_primary DESC, r.sort, r.id LIMIT 1;
            IF v_reg IS NULL THEN CONTINUE; END IF;
            v_val := NULL;
            FOR v_rd IN SELECT value FROM jsonb_array_elements(immo_s3_arr(p, 'readings')) LOOP
                IF immo_s3_chg_point(v_rd, v_bld, ARRAY['meter_point_id', 'meter_point']) = pt.id THEN v_val := immo_s3_num(v_rd, 'value'); END IF;
            END LOOP;
            v_acc := immo_s3_chg_key_reading(v_acc, v_reg, pt.id, v_x, 'interim_tenant', v_val, 'Zwischenablesung am Tag des Nutzerwechsels erfassen (' || pt.code || ')');
        END LOOP;
        IF EXISTS (SELECT 1 FROM jsonb_array_elements(COALESCE(v_acc -> 'tasks', '[]'::jsonb)) t WHERE t ->> 'type' = 'key_reading' AND t ->> 'reading_kind_code' = 'interim_tenant') THEN
            v_acc := immo_s3_find(v_acc, 'warning', 'INTERIM-READING-MISSING', 'Zum Nutzerwechsel fehlt die Zwischenablesung der Verbrauchszähler', '§ 9b HeizkostenV', 'Ohne Zwischenablesung ist die Kostenaufteilung zwischen den Nutzern nur nach Zeitanteilen möglich', NULL);
        END IF;
    END IF;
    v_acc := immo_s3_step(v_acc, 'occupancy');
    RETURN immo_s3_chg_res(immo_s3_chg_res(v_acc, 'unit_id', to_jsonb(v_unit)), 'occupancy_id', to_jsonb(v_id));
END
$$;

-- Nutzungsänderung einer Einheit (Wohnen, Gewerbe ...): Nutzungszeile wechselt zum Stichtag
CREATE OR REPLACE FUNCTION immo_s3_chg_unit_use(p_acc jsonb, p_ctx jsonb, p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc   jsonb := p_acc;
    v_bld   integer := (p_ctx ->> 'building_id')::integer;
    v_x     date := (p_ctx ->> 'effective_from')::date;
    v_unit  integer := immo_s3_unit_id('{}'::jsonb, COALESCE(p -> 'unit_id', p -> 'unit'));
    v_type  text := immo_s3_txt(p, 'unit_type_code');
    v_old   unit_usages_immo%ROWTYPE;
    ut      unit_types_immo%ROWTYPE;
    v_id    integer;
BEGIN
    IF v_unit IS NULL OR NOT EXISTS (SELECT 1 FROM units_immo WHERE id = v_unit AND building_id = v_bld) THEN PERFORM immo_raise('not_found', 'Die Einheit fehlt oder gehört nicht zum Haus', jsonb_build_object('unit_id', COALESCE(p -> 'unit_id', p -> 'unit'))); END IF;
    IF v_type IS NULL THEN PERFORM immo_raise('param', 'Die neue Nutzungsart (unit_type_code) fehlt', jsonb_build_object('field', 'unit_type_code')); END IF;
    SELECT * INTO ut FROM unit_types_immo WHERE code = v_type;
    IF NOT FOUND THEN PERFORM immo_raise('param', 'Unbekannte Nutzungsart', jsonb_build_object('unit_type_code', v_type)); END IF;
    SELECT * INTO v_old FROM unit_usages_immo WHERE unit_id = v_unit AND valid_from <= v_x AND (valid_to IS NULL OR valid_to >= v_x) ORDER BY valid_from DESC, id DESC LIMIT 1;
    IF v_old.id IS NOT NULL AND v_old.unit_type_code = v_type AND v_old.valid_from <= v_x THEN
        v_acc := immo_s3_warn(v_acc, 'already_applied', 'Die Einheit hat diese Nutzung bereits; es wurde nichts angelegt', jsonb_build_object('unit_id', v_unit));
        RETURN immo_s3_chg_res(v_acc, 'unit_id', to_jsonb(v_unit));
    END IF;
    IF v_old.id IS NOT NULL THEN UPDATE unit_usages_immo SET valid_to = v_x - 1 WHERE id = v_old.id AND valid_from < v_x; END IF;
    INSERT INTO unit_usages_immo (unit_id, unit_type_code, usage_class_code, valid_from, note) VALUES (v_unit, v_type, COALESCE(immo_s3_txt(p, 'usage_class_code'), ut.usage_class_code), v_x, immo_s3_txt(p, 'note')) RETURNING id INTO v_id;
    v_acc := immo_s3_cnt(v_acc, 'unit_usages', true);
    UPDATE units_immo SET unit_type_code = v_type WHERE id = v_unit AND valid_from <= v_x AND NOT EXISTS (SELECT 1 FROM unit_usages_immo uu WHERE uu.unit_id = v_unit AND uu.valid_from > v_x);
    IF v_old.usage_class_code IS DISTINCT FROM COALESCE(immo_s3_txt(p, 'usage_class_code'), ut.usage_class_code) THEN
        v_acc := immo_s3_find(v_acc, 'warning', 'USAGE-CLASS-CHANGED', 'Die Nutzungsklasse der Einheit ändert sich; Mietvertrag, Umsatzsteuer-Option und Umlageschlüssel prüfen', NULL, 'Verträge und Verteilregeln ab dem Stichtag anpassen', jsonb_build_object('unit_id', v_unit));
        v_acc := immo_s3_task(v_acc, 'review_contracts', 'Verträge und Umsatzsteuer-Option der Einheit nach Nutzungsänderung prüfen', jsonb_build_object('unit_id', v_unit, 'date', v_x));
    END IF;
    v_acc := immo_s3_step(v_acc, 'unit_use');
    RETURN immo_s3_chg_res(immo_s3_chg_res(v_acc, 'unit_id', to_jsonb(v_unit)), 'usage_id', to_jsonb(v_id));
END
$$;

-- Abgeschlossene Einheit: Nutzung, Belegung, Kennzahlen und Zuordnungen enden am Vortag, die Einheit selbst gilt bis zum Vortag
CREATE OR REPLACE FUNCTION immo_s3_chg_unit_close(p_acc jsonb, p_unit integer, p_x date, p_reason text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_acc jsonb := p_acc;
BEGIN
    UPDATE unit_usages_immo SET valid_to = p_x - 1 WHERE unit_id = p_unit AND valid_to IS NULL AND valid_from < p_x;
    UPDATE occupancies_immo SET valid_to = p_x - 1 WHERE unit_id = p_unit AND valid_to IS NULL AND valid_from < p_x;
    UPDATE unit_metrics_immo SET valid_to = p_x - 1 WHERE unit_id = p_unit AND valid_to IS NULL AND valid_from < p_x;
    UPDATE meter_assignments_immo SET valid_to = p_x - 1 WHERE unit_id = p_unit AND valid_to IS NULL AND valid_from < p_x;
    UPDATE units_immo SET valid_to = p_x - 1, note = COALESCE(note || ' ', '') || p_reason WHERE id = p_unit AND valid_to IS NULL AND valid_from < p_x;
    IF EXISTS (SELECT 1 FROM contract_objects_immo WHERE unit_id = p_unit AND (valid_to IS NULL OR valid_to >= p_x)) THEN
        v_acc := immo_s3_task(v_acc, 'review_contracts', 'Mietverträge der geschlossenen Einheit auf die neue(n) Einheit(en) umstellen', jsonb_build_object('unit_id', p_unit, 'date', p_x));
    END IF;
    IF EXISTS (SELECT 1 FROM meter_points_immo WHERE unit_id = p_unit AND (valid_to IS NULL OR valid_to >= p_x)) THEN
        v_acc := immo_s3_task(v_acc, 'review_meters', 'Zähler der geschlossenen Einheit einer neuen Einheit zuordnen', jsonb_build_object('unit_id', p_unit, 'date', p_x));
    END IF;
    RETURN v_acc;
END
$$;

-- Einheit teilen: die alte Einheit endet am Vortag, die Teile beginnen am Stichtag (mit Kennzahlen)
CREATE OR REPLACE FUNCTION immo_s3_chg_unit_split(p_acc jsonb, p_ctx jsonb, p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc   jsonb := p_acc;
    v_bld   integer := (p_ctx ->> 'building_id')::integer;
    v_x     date := (p_ctx ->> 'effective_from')::date;
    v_unit  integer := immo_s3_unit_id('{}'::jsonb, COALESCE(p -> 'unit_id', p -> 'unit'));
    v_parts jsonb := immo_s3_arr(p, 'parts');
    u       jsonb;
    v_i     integer := 0;
    v_ids   jsonb := '[]'::jsonb;
    v_plot  integer;
BEGIN
    IF v_unit IS NULL OR NOT EXISTS (SELECT 1 FROM units_immo WHERE id = v_unit AND building_id = v_bld) THEN PERFORM immo_raise('not_found', 'Die Einheit fehlt oder gehört nicht zum Haus', jsonb_build_object('unit_id', COALESCE(p -> 'unit_id', p -> 'unit'))); END IF;
    IF jsonb_array_length(v_parts) < 2 THEN PERFORM immo_raise('param', 'Zum Teilen sind mindestens zwei neue Einheiten (parts) nötig', jsonb_build_object('field', 'parts')); END IF;
    v_plot := NULLIF(p_ctx ->> 'plot_id', '')::integer;
    v_acc := immo_s3_chg_unit_close(v_acc, v_unit, v_x, 'geteilt zum ' || v_x);
    FOR u IN SELECT value FROM jsonb_array_elements(v_parts) LOOP
        v_i := v_i + 1;
        IF jsonb_typeof(u) <> 'object' THEN PERFORM immo_raise('param', 'Ein Teil muss ein Objekt sein', jsonb_build_object('index', v_i)); END IF;
        v_acc := immo_s3_unit(v_acc, p_ctx, v_bld, v_plot, COALESCE(p_ctx ->> 'bkey', 'H'), u || jsonb_build_object('valid_from', v_x), v_i);
        v_ids := v_ids || jsonb_build_array((v_acc ->> 'last_id')::integer);
    END LOOP;
    v_acc := immo_s3_step(v_acc, 'unit_split');
    RETURN immo_s3_chg_res(immo_s3_chg_res(v_acc, 'closed_unit_id', to_jsonb(v_unit)), 'new_unit_ids', v_ids);
END
$$;

-- Einheiten zusammenlegen: die alten Einheiten enden am Vortag, die neue beginnt am Stichtag
CREATE OR REPLACE FUNCTION immo_s3_chg_unit_merge(p_acc jsonb, p_ctx jsonb, p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc   jsonb := p_acc;
    v_bld   integer := (p_ctx ->> 'building_id')::integer;
    v_x     date := (p_ctx ->> 'effective_from')::date;
    v_refs  jsonb := immo_s3_arr(p, 'unit_ids', 'units');
    r       jsonb;
    v_id    integer;
    v_ids   integer[] := ARRAY[]::integer[];
    nu      jsonb := immo_s3_obj(p, 'unit', 'new_unit');
BEGIN
    IF jsonb_array_length(v_refs) < 2 THEN PERFORM immo_raise('param', 'Zum Zusammenlegen sind mindestens zwei Einheiten (unit_ids) nötig', jsonb_build_object('field', 'unit_ids')); END IF;
    IF nu IS NULL THEN PERFORM immo_raise('param', 'Die neue Einheit (unit) fehlt', jsonb_build_object('field', 'unit')); END IF;
    FOR r IN SELECT value FROM jsonb_array_elements(v_refs) LOOP
        v_id := immo_s3_unit_id('{}'::jsonb, r);
        IF v_id IS NULL OR NOT EXISTS (SELECT 1 FROM units_immo WHERE id = v_id AND building_id = v_bld) THEN PERFORM immo_raise('not_found', 'Eine Einheit fehlt oder gehört nicht zum Haus', jsonb_build_object('unit', r)); END IF;
        v_ids := v_ids || v_id;
    END LOOP;
    FOREACH v_id IN ARRAY v_ids LOOP v_acc := immo_s3_chg_unit_close(v_acc, v_id, v_x, 'zusammengelegt zum ' || v_x); END LOOP;
    v_acc := immo_s3_unit(v_acc, p_ctx, v_bld, NULLIF(p_ctx ->> 'plot_id', '')::integer, COALESCE(p_ctx ->> 'bkey', 'H'), nu || jsonb_build_object('valid_from', v_x), 1);
    v_acc := immo_s3_step(v_acc, 'unit_merge');
    RETURN immo_s3_chg_res(immo_s3_chg_res(v_acc, 'closed_unit_ids', to_jsonb(v_ids)), 'new_unit_id', to_jsonb((v_acc ->> 'last_id')::integer));
END
$$;

-- Haus in anderen Abrechnungskreis: Mitgliedschaft wechselt zum Stichtag
CREATE OR REPLACE FUNCTION immo_s3_chg_group(p_acc jsonb, p_ctx jsonb, p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc   jsonb := p_acc;
    v_bld   integer := (p_ctx ->> 'building_id')::integer;
    v_x     date := (p_ctx ->> 'effective_from')::date;
    v_to    integer := immo_s3_int(p, 'to_billing_group_id', 'billing_group_id');
    v_old   integer := immo_s3_chg_group_of(v_bld, v_x);
    v_id    integer;
BEGIN
    IF v_to IS NULL OR NOT EXISTS (SELECT 1 FROM billing_groups_immo WHERE id = v_to) THEN PERFORM immo_raise('not_found', 'Der Ziel-Abrechnungskreis (to_billing_group_id) fehlt oder existiert nicht', jsonb_build_object('to_billing_group_id', v_to)); END IF;
    IF v_old IS NOT DISTINCT FROM v_to THEN
        v_acc := immo_s3_warn(v_acc, 'already_applied', 'Das Haus gehört zum Stichtag bereits zu diesem Abrechnungskreis', jsonb_build_object('billing_group_id', v_to));
        RETURN immo_s3_chg_res(v_acc, 'billing_group_id', to_jsonb(v_to));
    END IF;
    IF jsonb_array_length(immo_s3_chg_locked(v_bld, v_x)) = 0 AND EXISTS (SELECT 1 FROM settlements_immo s WHERE s.billing_group_id = v_to AND s.is_locked AND s.period_to >= v_x) THEN
        v_acc := immo_s3_warn(v_acc, 'target_group_locked', 'Der Ziel-Abrechnungskreis hat festgeschriebene Abrechnungen ab dem Stichtag', jsonb_build_object('billing_group_id', v_to));
    END IF;
    UPDATE billing_group_members_immo SET valid_to = v_x - 1 WHERE building_id = v_bld AND valid_to IS NULL AND valid_from < v_x;
    INSERT INTO billing_group_members_immo (billing_group_id, building_id, valid_from, note) VALUES (v_to, v_bld, v_x, 'Wechsel ab ' || v_x) RETURNING id INTO v_id;
    v_acc := immo_s3_cnt(v_acc, 'billing_group_members', true);
    v_acc := immo_s3_task(v_acc, 'review_alloc_rules', 'Verteilregeln, Vorauszahlungen und Kostenarten im neuen Abrechnungskreis prüfen', jsonb_build_object('building_id', v_bld, 'billing_group_id', v_to, 'date', v_x));
    v_acc := immo_s3_step(v_acc, 'group');
    RETURN immo_s3_chg_res(immo_s3_chg_res(v_acc, 'old_billing_group_id', to_jsonb(v_old)), 'billing_group_id', to_jsonb(v_to));
END
$$;

-- ---------------------------------------------------------------------------
-- J  Öffentliche Änderungsfunktionen (immo_change_*) und API-Hüllen (immo_api_*)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION immo_change_meter_swap(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_chg_run('meter_swap', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_change_submeter(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_chg_run('submeter_added', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_change_tenant_connection(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_chg_run('tenant_own_connection', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_change_heat_pump(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_chg_run('heat_pump_added', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_change_heating(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_chg_run('heating_replaced', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_change_alloc_key(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_chg_run('key_change', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_change_occupancy(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_chg_run('occupancy_change', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_change_unit_use(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_chg_run('unit_use_changed', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_change_unit_split(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_chg_run('unit_split', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_change_unit_merge(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_chg_run('unit_merge', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_change_group(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_chg_run('group_changed', p_payload) $$;

-- Rechteprüfung für jeden Verweis einer Änderungs-Nutzlast einzeln: Haus, Eigentümer, Grundstück, Abrechnungskreis, Einheiten und Messstellen müssen
-- jeweils im Geltungsbereich des Benutzers liegen (ein erlaubter Verweis macht einen fremden nicht erlaubt)
CREATE OR REPLACE FUNCTION immo_s3_api_refs_check(p_action text, p jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v integer; e jsonb; k text; v_b integer; v_o integer;
BEGIN
    IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN RETURN; END IF;
    FOREACH k IN ARRAY ARRAY['building_id', 'owner_id', 'new_owner_id', 'plot_id', 'billing_group_id', 'unit_id', 'meter_point_id', 'residual_point_id'] LOOP
        IF NOT jsonb_exists(p, k) OR jsonb_typeof(p -> k) = 'null' THEN CONTINUE; END IF;
        v := immo_pj_int(p, k);
        IF v IS NULL THEN CONTINUE; END IF;
        CASE k
            WHEN 'building_id' THEN PERFORM immo_api_check(p_action, jsonb_build_object('building_id', v));
            WHEN 'owner_id', 'new_owner_id' THEN PERFORM immo_api_check(p_action, jsonb_build_object('owner_id', v));
            WHEN 'plot_id' THEN PERFORM immo_api_check(p_action, jsonb_build_object('plot_id', v));
            WHEN 'billing_group_id' THEN
                SELECT g.owner_id INTO v_o FROM billing_groups_immo g WHERE g.id = v;
                -- Recht am Eigentümer des Kreises oder (bei Zuordnung nur auf Häuser) an allen Häusern des Kreises
                IF v_o IS NOT NULL AND NOT immo_user_can(immo_current_employee(), p_action, v_o, NULL, NULL) THEN
                    IF NOT EXISTS (SELECT 1 FROM billing_group_members_immo m WHERE m.billing_group_id = v AND m.building_id IS NOT NULL)
                       OR EXISTS (SELECT 1 FROM billing_group_members_immo m WHERE m.billing_group_id = v AND m.building_id IS NOT NULL
                                     AND NOT immo_user_can(immo_current_employee(), p_action, NULL, m.building_id, NULL)) THEN
                        PERFORM immo_api_check(p_action, jsonb_build_object('owner_id', v_o));
                    END IF;
                END IF;
            WHEN 'unit_id' THEN
                SELECT u.building_id INTO v_b FROM units_immo u WHERE u.id = v;
                IF v_b IS NOT NULL THEN PERFORM immo_api_check(p_action, jsonb_build_object('building_id', v_b)); END IF;
            ELSE
                v_b := immo_s3_chg_building(jsonb_build_object('meter_point_id', v));
                IF v_b IS NOT NULL THEN PERFORM immo_api_check(p_action, jsonb_build_object('building_id', v_b)); END IF;
        END CASE;
    END LOOP;
    FOREACH k IN ARRAY ARRAY['unit_ids', 'units'] LOOP
        IF jsonb_typeof(p -> k) <> 'array' THEN CONTINUE; END IF;
        FOR e IN SELECT x FROM jsonb_array_elements(p -> k) x LOOP
            v := NULL;
            IF jsonb_typeof(e) IN ('number', 'string') AND (e #>> '{}') ~ '^[0-9]{1,9}$' THEN v := (e #>> '{}')::integer;
            ELSIF jsonb_typeof(e) = 'object' THEN v := immo_s3_int(e, 'unit_id', 'id'); END IF;
            IF v IS NULL THEN CONTINUE; END IF;
            SELECT u.building_id INTO v_b FROM units_immo u WHERE u.id = v;
            IF v_b IS NOT NULL THEN PERFORM immo_api_check(p_action, jsonb_build_object('building_id', v_b)); END IF;
        END LOOP;
    END LOOP;
END
$$;
COMMENT ON FUNCTION immo_s3_api_refs_check(text, jsonb) IS 'Strukturänderung über die API: prüft Recht und Geltungsbereich für jeden Verweis der Nutzlast einzeln (Haus, Eigentümer, Grundstück, Abrechnungskreis, Einheiten, Messstellen), damit ein erlaubter Verweis keinen fremden freischaltet';

-- API-Hülle einer Änderung: Recht und Geltungsbereich über das Haus der Änderung, dann die Fachfunktion
CREATE OR REPLACE FUNCTION immo_s3_api_change(p_action text, p_fn text, p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_bld integer;
    v_res jsonb;
BEGIN
    IF p_payload IS NULL OR jsonb_typeof(p_payload) <> 'object' THEN
        PERFORM immo_require_user();
        PERFORM immo_raise('param', 'Die Nutzlast muss ein Objekt sein');
    END IF;
    v_bld := immo_s3_chg_building(p_payload);
    -- der Geltungsbereich kommt nur aus dem Haus, das die Datenbank zur Änderung ermittelt hat; eine mitgeschickte owner_id/plot_id darf ihn nicht erweitern
    PERFORM immo_api_check(p_action, CASE WHEN v_bld IS NOT NULL THEN jsonb_build_object('building_id', v_bld) ELSE '{}'::jsonb END);
    PERFORM immo_s3_api_refs_check(p_action, p_payload);
    EXECUTE format('SELECT %I($1)', p_fn) INTO v_res USING p_payload;
    RETURN v_res;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_setup_building(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    IF p_payload IS NULL OR jsonb_typeof(p_payload) <> 'object' THEN
        PERFORM immo_require_user();
        PERFORM immo_raise('param', 'Die Nutzlast muss ein Objekt sein');
    END IF;
    PERFORM immo_api_check('wizard.use', p_payload);
    RETURN immo_setup_building(p_payload);
END
$$;

CREATE OR REPLACE FUNCTION immo_api_change_meter_swap(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_api_change('meter.write', 'immo_change_meter_swap', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_api_change_submeter(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_api_change('meter.write', 'immo_change_submeter', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_api_change_tenant_connection(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_api_change('meter.write', 'immo_change_tenant_connection', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_api_change_heat_pump(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_api_change('meter.write', 'immo_change_heat_pump', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_api_change_heating(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_api_change('meter.write', 'immo_change_heating', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_api_change_alloc_key(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_api_change('meter.write', 'immo_change_alloc_key', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_api_change_occupancy(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_api_change('meter.write', 'immo_change_occupancy', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_api_change_unit_use(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_api_change('masterdata.write', 'immo_change_unit_use', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_api_change_unit_split(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_api_change('masterdata.write', 'immo_change_unit_split', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_api_change_unit_merge(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_api_change('masterdata.write', 'immo_change_unit_merge', p_payload) $$;
CREATE OR REPLACE FUNCTION immo_api_change_group(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_api_change('masterdata.write', 'immo_change_group', p_payload) $$;

COMMENT ON FUNCTION immo_s3_chg_res(jsonb, text, jsonb) IS 'Strukturänderung: setzt ein Feld im Ergebnis des Sammlers';
COMMENT ON FUNCTION immo_s3_chg_building(jsonb) IS 'Strukturänderung: bestimmt das Haus aus building_id, Messstelle, Einheit oder Abrechnungskreis der Nutzlast';
COMMENT ON FUNCTION immo_s3_chg_locked(integer, date) IS 'Strukturänderung: festgeschriebene Abrechnungen eines Hauses, deren Zeitraum den Stichtag oder später betrifft';
COMMENT ON FUNCTION immo_s3_chg_point(jsonb, integer, text[]) IS 'Strukturänderung: Messstelle aus Kennung oder Code, nur innerhalb des Hauses';
COMMENT ON FUNCTION immo_s3_chg_ctx(jsonb, integer, date) IS 'Strukturänderung: Kontext (Haus, Grundstück, Abrechnungskreis, Stichtag) für die Hilfsfunktionen des Hausanlegens';
COMMENT ON FUNCTION immo_s3_chg_run(text, jsonb) IS 'Strukturänderung: gemeinsamer Ablauf (Stichtag, Haus, Sperrprüfung IMMO_LOCKED, Ausführung, Protokoll in structure_changes_immo; dry_run nimmt alles zurück)';
COMMENT ON FUNCTION immo_s3_chg_out(jsonb, text, date, bigint, boolean) IS 'Strukturänderung: Ergebnisobjekt aus dem Sammler';
COMMENT ON FUNCTION immo_s3_chg_apply(text, jsonb, jsonb, jsonb) IS 'Strukturänderung: ruft die Fachfunktion der Änderungsart';
COMMENT ON FUNCTION immo_s3_chg_key_reading(jsonb, integer, integer, date, text, numeric, text, boolean) IS 'Strukturänderung: Stichtagsablesung speichern oder, ohne Wert, als Aufgabe und offene key_readings vermerken';
COMMENT ON FUNCTION immo_s3_chg_meter_swap(jsonb, jsonb, jsonb) IS 'Zählerwechsel: altes Gerät bis Tag X, neues ab Tag X, Endstand removal_end und Anfangsstand install_start, Register übernommen';
COMMENT ON FUNCTION immo_s3_chg_submeter(jsonb, jsonb, jsonb) IS 'Unterzähler nachträglich: neue Messstelle in der Einheit, Term -1 am Rest ab Stichtag, Zuordnung, Anfangsablesung';
COMMENT ON FUNCTION immo_s3_chg_tenant_connection(jsonb, jsonb, jsonb) IS 'Mietereigener Anschluss: Zuordnung ausgeschlossen, Terme und Vertragsbezug enden, Schlussablesung, Lieferantenwechsel';
COMMENT ON FUNCTION immo_s3_chg_heating(jsonb, jsonb, jsonb, boolean) IS 'Heizungswechsel oder Wärmepumpe: alte Konfiguration endet am Vortag, neue ab Stichtag mit Prüfung gegen die Rechtsparameter';
COMMENT ON FUNCTION immo_s3_chg_group_of(integer, date) IS 'Strukturänderung: Abrechnungskreis des Hauses am Stichtag';
COMMENT ON FUNCTION immo_s3_chg_alloc_key(jsonb, jsonb, jsonb) IS 'Schlüsselwechsel: Regel zum Stichtag schließen und kopieren (Teile, Ausschlüsse, Gewichte), mitten im Zeitraum nur mit Bestätigung';
COMMENT ON FUNCTION immo_s3_chg_occupancy(jsonb, jsonb, jsonb) IS 'Belegungswechsel: Belegung und Personenzahl zum Stichtag, Zwischenablesung der Verbrauchszähler';
COMMENT ON FUNCTION immo_s3_chg_unit_use(jsonb, jsonb, jsonb) IS 'Nutzungsänderung einer Einheit zum Stichtag';
COMMENT ON FUNCTION immo_s3_chg_unit_close(jsonb, integer, date, text) IS 'Strukturänderung: schließt Nutzung, Belegung, Kennzahlen und Zuordnungen einer Einheit am Vortag des Stichtags';
COMMENT ON FUNCTION immo_s3_chg_unit_split(jsonb, jsonb, jsonb) IS 'Einheit teilen: alte Einheit endet am Vortag, neue Teile beginnen am Stichtag';
COMMENT ON FUNCTION immo_s3_chg_unit_merge(jsonb, jsonb, jsonb) IS 'Einheiten zusammenlegen: alte Einheiten enden am Vortag, die neue beginnt am Stichtag';
COMMENT ON FUNCTION immo_s3_chg_group(jsonb, jsonb, jsonb) IS 'Haus in anderen Abrechnungskreis: Mitgliedschaft wechselt zum Stichtag';
COMMENT ON FUNCTION immo_change_meter_swap(jsonb) IS 'Zählerwechsel zum Stichtag; Nutzlast: effective_date, meter_point_id, old_end_reading{value}, new_device{serial_no, initial_reading{value}}; dry_run möglich';
COMMENT ON FUNCTION immo_change_submeter(jsonb) IS 'Unterzähler nachträglich zum Stichtag; Nutzlast: effective_date, residual_point_id, unit_id, key, initial_reading{value}; dry_run möglich';
COMMENT ON FUNCTION immo_change_tenant_connection(jsonb) IS 'Mietereigener Anschluss zum Stichtag; Nutzlast: effective_date, meter_point_id, final_reading{value}; dry_run möglich';
COMMENT ON FUNCTION immo_change_heat_pump(jsonb) IS 'Wärmepumpe nachträglich zum Stichtag; Nutzlast: effective_date, building_id, is_monovalent_heat_pump, power_meter, final_reading; dry_run möglich';
COMMENT ON FUNCTION immo_change_heating(jsonb) IS 'Heizungswechsel zum Stichtag; Nutzlast: effective_date, building_id, heating_type_code, consumption_share_pct, hot_water; dry_run möglich';
COMMENT ON FUNCTION immo_change_alloc_key(jsonb) IS 'Schlüsselwechsel einer Kostenart zum Stichtag; Nutzlast: effective_date, building_id, cost_type_code, key_type_code, metric_type_code oder parts[]; dry_run möglich';
COMMENT ON FUNCTION immo_change_occupancy(jsonb) IS 'Belegungswechsel zum Stichtag; Nutzlast: effective_date, unit_id, occupancy_status_code, persons, contract_id, readings[]; dry_run möglich';
COMMENT ON FUNCTION immo_change_unit_use(jsonb) IS 'Nutzungsänderung einer Einheit zum Stichtag; Nutzlast: effective_date, unit_id, unit_type_code; dry_run möglich';
COMMENT ON FUNCTION immo_change_unit_split(jsonb) IS 'Einheit teilen zum Stichtag; Nutzlast: effective_date, unit_id, parts[] (Einheiten wie beim Hausanlegen); dry_run möglich';
COMMENT ON FUNCTION immo_change_unit_merge(jsonb) IS 'Einheiten zusammenlegen zum Stichtag; Nutzlast: effective_date, unit_ids[], unit{...}; dry_run möglich';
COMMENT ON FUNCTION immo_change_group(jsonb) IS 'Haus in anderen Abrechnungskreis zum Stichtag; Nutzlast: effective_date, building_id, to_billing_group_id; dry_run möglich';
COMMENT ON FUNCTION immo_s3_api_change(text, text, jsonb) IS 'API-Hülle der Strukturänderungen: Recht und Geltungsbereich über das Haus, dann die Fachfunktion';
COMMENT ON FUNCTION immo_api_setup_building(jsonb) IS 'API: Haus vollständig anlegen (Recht wizard.use); Nutzlast siehe immo_setup_building';
COMMENT ON FUNCTION immo_api_change_meter_swap(jsonb) IS 'API: Zählerwechsel zum Stichtag (Recht meter.write)';
COMMENT ON FUNCTION immo_api_change_submeter(jsonb) IS 'API: Unterzähler nachträglich (Recht meter.write)';
COMMENT ON FUNCTION immo_api_change_tenant_connection(jsonb) IS 'API: mietereigener Anschluss (Recht meter.write)';
COMMENT ON FUNCTION immo_api_change_heat_pump(jsonb) IS 'API: Wärmepumpe nachträglich (Recht meter.write)';
COMMENT ON FUNCTION immo_api_change_heating(jsonb) IS 'API: Heizungswechsel (Recht meter.write)';
COMMENT ON FUNCTION immo_api_change_alloc_key(jsonb) IS 'API: Schlüsselwechsel (Recht meter.write)';
COMMENT ON FUNCTION immo_api_change_occupancy(jsonb) IS 'API: Belegungswechsel (Recht meter.write)';
COMMENT ON FUNCTION immo_api_change_unit_use(jsonb) IS 'API: Nutzungsänderung einer Einheit (Recht masterdata.write)';
COMMENT ON FUNCTION immo_api_change_unit_split(jsonb) IS 'API: Einheit teilen (Recht masterdata.write)';
COMMENT ON FUNCTION immo_api_change_unit_merge(jsonb) IS 'API: Einheiten zusammenlegen (Recht masterdata.write)';
COMMENT ON FUNCTION immo_api_change_group(jsonb) IS 'API: Haus in anderen Abrechnungskreis (Recht masterdata.write)';

-- Eigentümerwechsel eines Hauses: Eigentumsanteile enden am Vortag, der neue Eigentümer erhält dieselben Anteile ab dem Stichtag
CREATE OR REPLACE FUNCTION immo_s3_chg_owner(p_acc jsonb, p_ctx jsonb, p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v_acc   jsonb := p_acc;
    v_bld   integer := (p_ctx ->> 'building_id')::integer;
    v_x     date := (p_ctx ->> 'effective_from')::date;
    v_new   integer := immo_s3_int(p, 'new_owner_id');
    o       record;
    v_n     integer := 0;
BEGIN
    IF v_new IS NULL OR NOT EXISTS (SELECT 1 FROM owners_immo WHERE id = v_new) THEN PERFORM immo_raise('not_found', 'Der neue Eigentümer (new_owner_id) fehlt oder existiert nicht', jsonb_build_object('new_owner_id', v_new)); END IF;
    IF EXISTS (SELECT 1 FROM ownerships_immo WHERE building_id = v_bld AND holder_owner_id = v_new AND valid_from = v_x) THEN
        v_acc := immo_s3_warn(v_acc, 'already_applied', 'Der Eigentümerwechsel ist zu diesem Stichtag bereits erfasst', jsonb_build_object('building_id', v_bld));
        RETURN immo_s3_chg_res(v_acc, 'new_owner_id', to_jsonb(v_new));
    END IF;
    FOR o IN SELECT * FROM ownerships_immo WHERE building_id = v_bld AND valid_from < v_x AND (valid_to IS NULL OR valid_to >= v_x) AND holder_owner_id IS DISTINCT FROM v_new ORDER BY id LOOP
        UPDATE ownerships_immo SET valid_to = v_x - 1 WHERE id = o.id;
        INSERT INTO ownerships_immo (building_id, holder_owner_id, ownership_form_code, share_numerator, share_denominator, acquired_by, land_register_entry, valid_from, note)
        VALUES (v_bld, v_new, o.ownership_form_code, o.share_numerator, o.share_denominator, COALESCE(immo_s3_txt(p, 'acquired_by'), 'transfer'), o.land_register_entry, v_x, 'Eigentümerwechsel ab ' || v_x);
        v_n := v_n + 1;
    END LOOP;
    IF v_n = 0 THEN
        INSERT INTO ownerships_immo (building_id, holder_owner_id, ownership_form_code, valid_from, note) VALUES (v_bld, v_new, 'sole', v_x, 'Eigentümerwechsel ab ' || v_x);
        v_n := 1;
        v_acc := immo_s3_warn(v_acc, 'no_previous_owner', 'Es war kein bisheriger Eigentümer erfasst; der neue Eigentümer wurde als Alleineigentümer angelegt', NULL);
    END IF;
    v_acc := immo_s3_cnt(v_acc, 'ownerships', true, v_n);
    v_acc := immo_s3_find(v_acc, 'warning', 'OWNER-CHANGED', 'Mit dem Eigentümerwechsel wechselt der Vermieter; laufende Mietverträge, Kautionen und Vorauszahlungen gehen auf den Erwerber über', '§ 566 BGB', 'Verträge, Kautionskonten und Abrechnungskreis prüfen', jsonb_build_object('building_id', v_bld));
    v_acc := immo_s3_task(v_acc, 'review_contracts', 'Mietverträge, Kautionen, Bankverbindungen und den Abrechnungskreis nach dem Eigentümerwechsel prüfen', jsonb_build_object('building_id', v_bld, 'date', v_x));
    v_acc := immo_s3_step(v_acc, 'owner');
    RETURN immo_s3_chg_res(v_acc, 'new_owner_id', to_jsonb(v_new));
END
$$;
COMMENT ON FUNCTION immo_s3_chg_owner(jsonb, jsonb, jsonb) IS 'Eigentümerwechsel eines Hauses: Eigentumsanteile enden am Vortag, der neue Eigentümer erhält sie ab dem Stichtag';
CREATE OR REPLACE FUNCTION immo_change_owner(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT immo_s3_chg_run('owner_changed', p_payload) $$;
COMMENT ON FUNCTION immo_change_owner(jsonb) IS 'Eigentümerwechsel eines Hauses zum Stichtag; Nutzlast: effective_date, building_id, new_owner_id; dry_run möglich';
CREATE OR REPLACE FUNCTION immo_api_change_owner(p_payload jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    IF p_payload IS NULL OR jsonb_typeof(p_payload) <> 'object' THEN
        PERFORM immo_require_user();
        PERFORM immo_raise('param', 'Die Nutzlast muss ein Objekt sein');
    END IF;
    -- Recht am Haus und am neuen Eigentümer
    PERFORM immo_api_check('masterdata.write', jsonb_strip_nulls(jsonb_build_object('building_id', immo_s3_chg_building(p_payload))));
    PERFORM immo_s3_api_refs_check('masterdata.write', p_payload);
    RETURN immo_change_owner(p_payload);
END
$$;
COMMENT ON FUNCTION immo_api_change_owner(jsonb) IS 'API: Eigentümerwechsel eines Hauses (Recht masterdata.write am Haus und am neuen Eigentümer)';
