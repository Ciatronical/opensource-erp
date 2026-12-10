\set VERBOSITY terse
-- Gegenprüfung (vgap): Stimmigkeit der ausgelieferten Vorgangsvorlagen als Daten
-- (Verweise innerhalb der Vorlage, Verzweigungsziele, Anker, Unter-Vorlagen, Zyklen, Auslöser)
BEGIN;
DO $$
DECLARE v_bad text;
BEGIN
    SELECT string_agg(s.template_code || ' v' || s.template_version || ' ' || s.code || ' -> ' || d, '; ') INTO v_bad
      FROM process_template_steps_immo s CROSS JOIN LATERAL unnest(s.depends_on) d
     WHERE NOT EXISTS (SELECT 1 FROM process_template_steps_immo x WHERE x.template_code = s.template_code AND x.template_version = s.template_version AND x.code = d);
    IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'Voraussetzung ohne Schritt: %', v_bad; END IF;

    SELECT string_agg(s.template_code || ' v' || s.template_version || ' ' || s.code || ' -> ' || e.value, '; ') INTO v_bad
      FROM process_template_steps_immo s CROSS JOIN LATERAL jsonb_each_text(s.next_rules) e
     WHERE e.value <> '' AND e.value NOT LIKE '@%'
       AND NOT EXISTS (SELECT 1 FROM process_template_steps_immo x WHERE x.template_code = s.template_code AND x.template_version = s.template_version AND x.code = e.value);
    IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'Verzweigungsziel ohne Schritt: %', v_bad; END IF;

    SELECT string_agg(s.template_code || ' ' || s.code || ' -> ' || e.value, '; ') INTO v_bad
      FROM process_template_steps_immo s CROSS JOIN LATERAL jsonb_each_text(COALESCE(s.next_rules, '{}'::jsonb) || COALESCE(s.on_child_result, '{}'::jsonb)) e
     WHERE e.value ~ '^@(end|cancel):'
       AND NOT EXISTS (SELECT 1 FROM process_results_immo r WHERE r.code = split_part(e.value, ':', 2));
    IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'Ergebnis der Verzweigung unbekannt: %', v_bad; END IF;

    SELECT string_agg(s.template_code || ' ' || s.code || ' -> ' || e.value, '; ') INTO v_bad
      FROM process_template_steps_immo s CROSS JOIN LATERAL jsonb_each_text(COALESCE(s.next_rules, '{}'::jsonb)) e
     WHERE e.value ~ '^@repeat:'
       AND NOT EXISTS (SELECT 1 FROM process_template_steps_immo x WHERE x.template_code = s.template_code AND x.template_version = s.template_version AND x.code = split_part(e.value, ':', 2));
    IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'Wiederholungsziel ohne Schritt: %', v_bad; END IF;

    -- Anker: process.started, context.<...> oder <schritt>.<...>
    SELECT string_agg(s.template_code || ' v' || s.template_version || ' ' || s.code || ' anchor ' || s.deadline_anchor, '; ') INTO v_bad
      FROM process_template_steps_immo s
     WHERE s.deadline_anchor IS NOT NULL AND split_part(s.deadline_anchor, '.', 1) NOT IN ('process', 'context')
       AND NOT EXISTS (SELECT 1 FROM process_template_steps_immo x WHERE x.template_code = s.template_code AND x.template_version = s.template_version AND x.code = split_part(s.deadline_anchor, '.', 1));
    IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'Anker ohne Schritt: %', v_bad; END IF;

    -- Fristschritte brauchen Anker und Regel oder Tage
    SELECT string_agg(s.template_code || ' v' || s.template_version || ' ' || s.code, '; ') INTO v_bad
      FROM process_template_steps_immo s
     WHERE s.step_kind_code = 'deadline' AND (s.deadline_anchor IS NULL OR (s.deadline_rule_code IS NULL AND s.deadline_offset_days IS NULL));
    IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'Fristschritt ohne Anker oder Regel: %', v_bad; END IF;

    -- Bedingungen und Schleifenlisten verweisen auf Schritte (oder auf den Startkontext: process, region, contract)
    SELECT string_agg(DISTINCT s.template_code || ' v' || s.template_version || ' ' || s.code || ' path ' || m[1], '; ') INTO v_bad
      FROM process_template_steps_immo s CROSS JOIN LATERAL regexp_matches(s.applies_when::text, '"path": "([A-Za-z_0-9]+)\.', 'g') m
     WHERE m[1] NOT IN ('region', 'contract', 'context', 'process')
       AND NOT EXISTS (SELECT 1 FROM process_template_steps_immo x WHERE x.template_code = s.template_code AND x.template_version = s.template_version AND x.code = m[1]);
    IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'Bedingung verweist auf unbekannten Schritt: %', v_bad; END IF;

    -- Unter-Vorgänge
    SELECT string_agg(s.template_code || ' ' || s.code, '; ') INTO v_bad
      FROM process_template_steps_immo s
     WHERE s.step_kind_code = 'sub_process' AND (s.sub_template_code IS NULL OR NOT EXISTS (SELECT 1 FROM process_templates_immo t WHERE t.code = s.sub_template_code));
    IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'Unter-Vorgang ohne Vorlage: %', v_bad; END IF;
    SELECT string_agg(s.template_code || ' ' || s.code, '; ') INTO v_bad
      FROM process_template_steps_immo s WHERE s.step_kind_code <> 'sub_process' AND s.sub_template_code IS NOT NULL;
    IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'Unter-Vorlage an Schritt anderer Art: %', v_bad; END IF;

    -- Zyklen in den Voraussetzungen (der Vorgang käme nie voran)
    WITH RECURSIVE g AS (SELECT s.template_code, s.template_version, s.code, d FROM process_template_steps_immo s CROSS JOIN LATERAL unnest(s.depends_on) d),
         w(t, v, start, cur, path) AS (
            SELECT template_code, template_version, code, d, ARRAY[code] FROM g
            UNION ALL
            SELECT g.template_code, g.template_version, w.start, g.d, w.path || g.code
              FROM w JOIN g ON g.template_code = w.t AND g.template_version = w.v AND g.code = w.cur WHERE NOT g.code = ANY (w.path))
    SELECT string_agg(DISTINCT t || ' v' || v || ' ' || start, '; ') INTO v_bad FROM w WHERE cur = start;
    IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'Zyklus in den Voraussetzungen: %', v_bad; END IF;

    -- Auslöser und Geltungsbereiche gehören zu vorhandenen Vorlagen
    SELECT string_agg(t.template_code, '; ') INTO v_bad FROM process_template_triggers_immo t WHERE NOT EXISTS (SELECT 1 FROM process_templates_immo x WHERE x.code = t.template_code);
    IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'Auslöser ohne Vorlage: %', v_bad; END IF;
    SELECT string_agg(t.code || ' v' || t.version, '; ') INTO v_bad FROM process_templates_immo t WHERE NOT EXISTS (SELECT 1 FROM process_template_steps_immo s WHERE s.template_code = t.code AND s.template_version = t.version);
    IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'Vorlage ohne Schritte: %', v_bad; END IF;

    -- mehrere freigegebene Fassungen sind erlaubt (die neueste gewinnt); es muss aber mindestens eine startbare geben
    SELECT string_agg(DISTINCT code, '; ') INTO v_bad FROM process_templates_immo t
     WHERE owner_id IS NULL AND NOT EXISTS (SELECT 1 FROM process_templates_immo x WHERE x.code = t.code AND x.is_published AND x.active AND x.valid_from <= CURRENT_DATE AND (x.valid_to IS NULL OR x.valid_to >= CURRENT_DATE));
    IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'Vorlage ohne startbare Fassung: %', v_bad; END IF;

    RAISE NOTICE 'OK 881 Vorlagen als Daten: Verweise, Verzweigungen, Anker, Unter-Vorlagen, Zyklen, Auslöser';
END $$;

-- Anker mit Präfix context. liefert das Datum aus dem Kontext (Vorlage commercial_lease, Schritt deadlines)
INSERT INTO parties_immo (id,party_type_code) VALUES (99001,'natural_person');
INSERT INTO owners_immo (id,party_id,short_name,valid_from) VALUES (99001,99001,'Verwaltung Mustermann','2000-01-01');
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (99021,'lease_commercial',99001,'active','2020-01-01');
DO $$
DECLARE p bigint;
BEGIN
    p := immo_process_start('commercial_lease', 'contract', 99021, 99001, '{"terms": {"input": {"term_end": "2030-06-30"}}}'::jsonb);
    IF immo_process_anchor(p, 'context.terms.input.term_end') IS DISTINCT FROM DATE '2030-06-30' THEN RAISE EXCEPTION 'Anker mit context.'; END IF;
    IF immo_process_anchor(p, 'terms.input.term_end') IS DISTINCT FROM DATE '2030-06-30' THEN RAISE EXCEPTION 'Anker ohne Präfix'; END IF;
    IF immo_process_anchor(p, 'terms.input.gibt_es_nicht') IS NOT NULL THEN RAISE EXCEPTION 'fehlender Anker muss NULL sein'; END IF;
    IF immo_process_anchor(p, 'process.started') <> CURRENT_DATE THEN RAISE EXCEPTION 'process.started'; END IF;
    RAISE NOTICE 'OK 881b Anker mit und ohne context.';
END $$;
ROLLBACK;
