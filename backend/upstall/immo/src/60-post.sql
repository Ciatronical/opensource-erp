-- ============================================================================
-- TEIL 6: NACHLAUF (Trigger, die Stammdaten voraussetzen; Sequenz-Abgleich)
-- ============================================================================

-- Aufräumen polymorpher Verweise beim Löschen einer Entität (benötigt die Entitätstypen aus Teil 5)
DO $$
DECLARE r record;
BEGIN
    FOR r IN
        SELECT e.table_name FROM entity_types_immo e
         WHERE e.table_name LIKE '%\_immo' AND COALESCE(e.pk_column, 'id') = 'id' AND to_regclass(e.table_name) IS NOT NULL
           AND e.table_name NOT IN ('document_links_immo', 'notes_immo', 'deadlines_immo', 'clarifications_immo', 'communication_links_immo')
    LOOP
        EXECUTE format('DROP TRIGGER IF EXISTS %I ON %I', 'trg_' || r.table_name || '_cleanup', r.table_name);
        EXECUTE format('CREATE TRIGGER %I AFTER DELETE ON %I FOR EACH ROW EXECUTE FUNCTION immo_cleanup_entity_refs()', 'trg_' || r.table_name || '_cleanup', r.table_name);
    END LOOP;
END
$$;

-- Sequenzen aller Tabellen mit serial-Schlüssel id auf max(id) angleichen
-- (Seeds mit ON CONFLICT und Importe mit fester id lassen die Sequenz sonst zurück: stille duplicate-key-Fehler)
DO $$
DECLARE r record; v_max bigint;
BEGIN
    FOR r IN
        SELECT c.table_name::text AS t
          FROM information_schema.columns c
         WHERE c.table_schema = 'public' AND c.table_name LIKE '%\_immo' AND c.column_name = 'id'
           AND c.column_default LIKE 'nextval(%'
         ORDER BY c.table_name
    LOOP
        EXECUTE format('SELECT COALESCE(max(id), 0) FROM %I', r.t) INTO v_max;
        IF v_max > 0 THEN PERFORM setval(pg_get_serial_sequence(quote_ident(r.t), 'id'), v_max); END IF;
    END LOOP;
END
$$;

-- Protokoll-Trigger erst jetzt anhängen: die Konfiguration (audit_tables_immo) kommt aus den Stammdaten von Teil 5 und ist beim
-- Aufruf am Ende von p5 bei einer Neuinstallation noch leer; ohne diesen Aufruf wäre erst das zweite Update protokolliert
DO $$
BEGIN
    IF to_regprocedure('immo_attach_audit_all()') IS NOT NULL THEN PERFORM immo_attach_audit_all(); END IF;
END
$$;

-- Klärungspunkte aus der Einrichtung trugen den alten Einheitennamen in Anführungszeichen ("1. OG Links").
-- Einmalig auf den sprechenden Kurznamen umschreiben; danach passt kein Muster mehr, der Block ändert dann nichts.
DO $$
BEGIN
    IF to_regprocedure('immo_short_unit(integer)') IS NULL THEN RETURN; END IF;
    UPDATE clarifications_immo c
       SET question = CASE
               WHEN c.question = 'Mieterstand der Einheit "' || u.name || '" ungeklärt (vermietet, leer, Eigennutzung?)'
                   THEN 'Ist ' || immo_short_unit(u.id) || ' vermietet, leer oder selbst genutzt?'
               WHEN c.question = 'Für die Einheit "' || u.name || '" fehlt jede Flächenangabe (Wohn-, Nutz- oder Abrechnungsfläche)'
                   THEN 'Für ' || immo_short_unit(u.id) || ' fehlt die Fläche (Wohn-, Nutz- oder Abrechnungsfläche)'
               WHEN c.question = 'Umsatzsteuer-Option für die Gewerbeeinheit "' || u.name || '" ungeklärt'
                   THEN 'Wird ' || immo_short_unit(u.id) || ' mit Umsatzsteuer vermietet?'
               ELSE replace(c.question, '"' || u.name || '"', immo_short_unit(u.id)) END
      FROM units_immo u
     WHERE c.entity_type = 'unit' AND c.entity_id = u.id AND NULLIF(u.name, '') IS NOT NULL
       AND c.question LIKE '%"' || replace(replace(u.name, '%', '\%'), '_', '\_') || '"%' AND immo_short_unit(u.id) IS NOT NULL;
END
$$;

-- Offene (noch nicht festgeschriebene) Abrechnungen zeigen die Wohnung mit dem sprechenden Kurznamen; festgeschriebene bleiben unverändert.
DO $$
BEGIN
    IF to_regprocedure('immo_short_unit(integer)') IS NULL THEN RETURN; END IF;
    UPDATE settlement_tenants_immo t SET unit_label = immo_short_unit(t.unit_id)
      FROM settlements_immo s
     WHERE s.id = t.settlement_id AND s.status_code IN ('draft', 'calculated') AND t.unit_id IS NOT NULL
       AND immo_short_unit(t.unit_id) IS NOT NULL AND t.unit_label IS DISTINCT FROM immo_short_unit(t.unit_id);
END
$$;

-- Katalognamen in Alltagssprache: nur Zeilen, die noch den alten Standardtext tragen (eigene Umbenennungen der Firma bleiben).
UPDATE settlement_statuses_immo SET name = 'Fertiggestellt' WHERE code = 'final' AND name = 'Finalisiert';
UPDATE cost_principles_immo SET name = 'Nach Leistung: zählt anteilig in dem Jahr, für das geliefert oder gearbeitet wurde' WHERE code = 'accrual_by_period' AND name = 'Leistungsprinzip: Rechnung zeitanteilig dem Zeitraum zugeordnet';
UPDATE cost_principles_immo SET name = 'Nach Zahlung: zählt in dem Jahr, in dem bezahlt wurde' WHERE code = 'cash_basis' AND name = 'Abflussprinzip: nach Zahlung im Zeitraum';
UPDATE cost_principles_immo SET name = 'Nach Verbrauch: Anfangsbestand plus Zukäufe minus Endbestand' WHERE code = 'consumption' AND name = 'Verbrauch: Anfangsbestand plus Zukäufe minus Endbestand';
UPDATE measure_modes_immo SET name = 'Zählerstand (Verbrauch = neuer Stand minus alter Stand)' WHERE code = 'cumulative' AND name = 'Zählwerk (Verbrauch als Differenz der Stände)';
UPDATE measure_modes_immo SET name = 'Verbrauch direkt (die Ablesung ist der Verbrauch)' WHERE code = 'increment' AND name = 'Ereigniszähler (Ablesung ist der Verbrauch)';
UPDATE measure_modes_immo SET name = 'Füllstand (Tank, Lager)' WHERE code = 'stock' AND name = 'Bestandsmessung (Tank, Lager)';
UPDATE measure_modes_immo SET name = 'Summe je Zeitraum (fremde Abrechnung, Messdienst)' WHERE code = 'manual_total' AND name = 'Summenwert je Zeitraum (Fremdabrechnung, Messdienst)';
UPDATE entity_types_immo SET name = 'Offene Frage' WHERE code = 'clarification' AND name = 'Klärungspunkt';
