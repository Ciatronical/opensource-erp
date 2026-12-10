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
