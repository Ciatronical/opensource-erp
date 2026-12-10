-- 010-spine.sql: Funktionstests des Rückgrats (Namenshistorie, Überlappungssperren, Mietverlauf, Metriken,
-- Belegung, Konfliktsicht, Gebietskette, Trigger, Katalog-Fremdschlüssel, polymorphe Verweise).
-- Eigene, frei erfundene Testdaten (keine realen Personen oder Objekte); alles läuft in ROLLBACK.
BEGIN;
DO $$
DECLARE
    v_p integer; v_owner integer; v_tenant integer; v_tenant2 integer; v_new_tenant integer;
    v_plot integer; v_bld integer; v_gast integer; v_we1 integer; v_ws integer; v_shed integer;
    v_c integer; v_c_gast integer; v_c_berger integer; v_c2 integer; v_n integer; v_obj integer;
    v_cust integer; v_vend integer;
BEGIN
    -- Fixture ---------------------------------------------------------------
    INSERT INTO parties_immo (party_type_code, note) VALUES ('natural_person', 'Auftraggeber') RETURNING id INTO v_p;
    INSERT INTO party_names_immo (party_id, name_kind_code, name, last_name, first_name, valid_from, valid_to)
        VALUES (v_p, 'legal', 'Max Altmann', 'Altmann', 'Max', DATE '1990-01-01', DATE '2019-12-31');
    INSERT INTO party_names_immo (party_id, name_kind_code, name, last_name, first_name, valid_from)
        VALUES (v_p, 'legal', 'Max Mustermann', 'Mustermann', 'Max', DATE '2020-01-01');
    INSERT INTO owners_immo (party_id, code, short_name, management_type_code, valid_from)
        VALUES (v_p, 'TST', 'Mustermann (Testverwaltung)', 'own', DATE '2015-01-01') RETURNING id INTO v_owner;
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_tenant;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_tenant, 'Kramer/Nolte (Testmieter)', DATE '2023-01-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('natural_person') RETURNING id INTO v_tenant2;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_tenant2, 'Berger (Testmieter)', DATE '2016-07-01');
    INSERT INTO parties_immo (party_type_code) VALUES ('company') RETURNING id INTO v_new_tenant;
    INSERT INTO party_names_immo (party_id, name, valid_from) VALUES (v_new_tenant, 'Gaststätte Neu (Testbetreiber)', DATE '2027-01-01');

    INSERT INTO plots_immo (code, name, street, city, valid_from) VALUES ('TST-1', 'Musterstr. 1', 'Musterstr. 1', 'Musterstadt', DATE '2015-01-01') RETURNING id INTO v_plot;
    INSERT INTO buildings_immo (code, name, building_type_code, street, city, valid_from)
        VALUES ('TST-1-H1', 'Haus Musterstr. 1', 'mixed_use', 'Musterstr. 1', 'Musterstadt', DATE '2015-01-01') RETURNING id INTO v_bld;
    INSERT INTO plot_buildings_immo (plot_id, building_id, valid_from) VALUES (v_plot, v_bld, DATE '2015-01-01');
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'EG', 'Gaststätte', 'restaurant', DATE '2015-01-01') RETURNING id INTO v_gast;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'WE 1', 'Wohnung 1', 'apartment', DATE '2015-01-01') RETURNING id INTO v_we1;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'WS', 'Werkstatt (Eigennutzung)', 'workshop', DATE '2015-01-01') RETURNING id INTO v_ws;
    INSERT INTO units_immo (building_id, unit_no, name, unit_type_code, valid_from) VALUES (v_bld, 'SCH', 'Schuppenbereich', 'shed', DATE '2015-01-01') RETURNING id INTO v_shed;
    INSERT INTO occupancies_immo (unit_id, occupancy_status_code, party_id, valid_from) VALUES (v_ws, 'owner_use', v_p, DATE '2015-01-01');
    INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, source_code, valid_from, valid_to) VALUES ('persons', v_we1, 2, 'manual', DATE '2023-01-01', DATE '2024-05-31');
    INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, source_code, valid_from) VALUES ('persons', v_we1, 3, 'manual', DATE '2024-06-01');

    -- Gewerbemietvertrag bis Ende 2026, Folgevertrag (Angebot) ab 2027
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, valid_to, term_type_code, notice_months, notice_term_code)
        VALUES ('lease_commercial', 'Gewerbemietvertrag Gaststätte (Alt)', v_owner, DATE '2018-01-01', DATE '2026-12-31', 'fixed_term', 6, 'quarter_end') RETURNING id INTO v_c_gast;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c_gast, v_p, 'landlord', false, DATE '2018-01-01');
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c_gast, v_tenant, 'tenant', true, DATE '2018-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c_gast, v_gast, 'main', DATE '2018-01-01');
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, status_code, valid_from, term_type_code)
        VALUES ('lease_commercial', 'Gewerbemietvertrag Gaststätte (Neu)', v_owner, 'offered', DATE '2027-01-01', 'fixed_term') RETURNING id INTO v_c2;
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c2, v_gast, 'main', DATE '2027-01-01');

    -- Wohnraummietvertrag mit Mietverlauf
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from, notice_months, notice_term_code)
        VALUES ('lease_residential', 'Wohnraummietvertrag Wohnung 1', v_owner, DATE '2023-01-01', 3, 'month_end') RETURNING id INTO v_c;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c, v_tenant, 'tenant', true, DATE '2023-01-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c, v_we1, 'main', DATE '2023-01-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, change_reason_code, valid_from, valid_to) VALUES (v_c, 'net_cold_rent', 397.86, 'contract', DATE '2023-01-01', DATE '2024-02-29');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, change_reason_code, valid_from) VALUES (v_c, 'net_cold_rent', 430.00, 'sec_558', DATE '2024-03-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, amount, change_reason_code, is_planned, valid_from) VALUES (v_c, 'net_cold_rent', 455.00, 'sec_558', true, DATE '2027-06-01');

    -- Mietvertrag Berger (für Nachtrag-Test, Schuppen als Zusatzobjekt)
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from)
        VALUES ('lease_residential', 'Wohnraummietvertrag Berger', v_owner, DATE '2016-07-01') RETURNING id INTO v_c_berger;
    INSERT INTO contract_parties_immo (contract_id, party_id, role_type_code, is_primary, valid_from) VALUES (v_c_berger, v_tenant2, 'tenant', true, DATE '2016-07-01');
    INSERT INTO contract_objects_immo (contract_id, unit_id, object_role_code, valid_from) VALUES (v_c_berger, v_shed, 'included_ancillary', DATE '2024-02-23');

    -- 1. Namenshistorie
    IF immo_party_name(v_p, DATE '2018-05-01') <> 'Max Altmann' THEN RAISE EXCEPTION 'Name 2018 falsch: %', immo_party_name(v_p, DATE '2018-05-01'); END IF;
    IF immo_party_name(v_p, DATE '2026-12-08') <> 'Max Mustermann' THEN RAISE EXCEPTION 'Name heute falsch'; END IF;
    -- 2. Überlappung Namen verboten
    BEGIN
        INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (v_p, 'legal', 'Doppelt', DATE '2019-06-01');
        RAISE EXCEPTION 'Überlappung nicht erkannt';
    EXCEPTION WHEN exclusion_violation THEN NULL; END;
    -- 3. Randüberlappung am Stichtag
    BEGIN
        INSERT INTO party_names_immo (party_id, name_kind_code, name, valid_from) VALUES (v_p, 'legal', 'Randfall', DATE '2019-12-31');
        RAISE EXCEPTION 'Randüberlappung (gleicher Tag) nicht erkannt';
    EXCEPTION WHEN exclusion_violation THEN NULL; END;
    -- 4. Miethistorie: Überlappung derselben Positionsreihe verboten, andere Reihe erlaubt
    BEGIN
        INSERT INTO contract_items_immo (contract_id, item_type_code, amount, valid_from) VALUES (v_c, 'net_cold_rent', 1, DATE '2024-06-01');
        RAISE EXCEPTION 'Miet-Überlappung nicht erkannt';
    EXCEPTION WHEN exclusion_violation THEN NULL; END;
    INSERT INTO contract_items_immo (contract_id, item_type_code, position_no, amount, valid_from) VALUES (v_c, 'parking_rent', 1, 20, DATE '2024-06-01');
    INSERT INTO contract_items_immo (contract_id, item_type_code, position_no, amount, valid_from) VALUES (v_c, 'parking_rent', 2, 20, DATE '2024-06-01');
    IF immo_item_amount_on(v_c, 'net_cold_rent', DATE '2025-01-01') <> 430.00 THEN RAISE EXCEPTION 'Kaltmiete 2025 falsch'; END IF;
    IF immo_item_amount_on(v_c, 'net_cold_rent', DATE '2023-05-01') <> 397.86 THEN RAISE EXCEPTION 'Kaltmiete 2023 falsch'; END IF;
    IF immo_item_amount_on(v_c, 'net_cold_rent', DATE '2028-01-01') <> 430.00 THEN RAISE EXCEPTION 'geplante Zeile darf nicht zählen'; END IF;
    IF immo_item_amount_on(v_c, 'parking_rent', DATE '2025-01-01') <> 40.00 THEN RAISE EXCEPTION 'zwei Stellplatzreihen'; END IF;
    -- 5. Metrik zum Stichtag
    IF immo_metric_value('persons', DATE '2023-06-01', v_we1) <> 2 THEN RAISE EXCEPTION 'Personen 2023'; END IF;
    IF immo_metric_value('persons', DATE '2025-06-01', v_we1) <> 3 THEN RAISE EXCEPTION 'Personen 2025'; END IF;
    -- 6. Metrik: genau ein Bezug
    BEGIN
        INSERT INTO unit_metrics_immo (metric_type_code, value, valid_from) VALUES ('persons', 1, DATE '2025-01-01');
        RAISE EXCEPTION 'Metrik ohne Bezug zugelassen';
    EXCEPTION WHEN check_violation THEN NULL; END;
    -- 7. Zeitraum-Check
    BEGIN
        INSERT INTO unit_metrics_immo (metric_type_code, unit_id, value, valid_from, valid_to) VALUES ('persons', v_we1, 1, DATE '2025-01-01', DATE '2024-01-01');
        RAISE EXCEPTION 'valid_to < valid_from zugelassen';
    EXCEPTION WHEN check_violation THEN NULL; END;
    -- 8. Eine Person darf zugleich Kunde und Lieferant sein (Mieter, der auch Lieferant ist); derselbe Kunde nur in einer Person
    INSERT INTO customer (name, taxzone_id, currency_id) VALUES ('K', (SELECT min(id) FROM tax_zones), (SELECT min(id) FROM currencies)) RETURNING id INTO v_cust;
    INSERT INTO vendor (name, taxzone_id, currency_id) VALUES ('V', (SELECT min(id) FROM tax_zones), (SELECT min(id) FROM currencies)) RETURNING id INTO v_vend;
    INSERT INTO parties_immo (party_type_code, customer_id, vendor_id) VALUES ('company', v_cust, v_vend);
    BEGIN
        INSERT INTO parties_immo (party_type_code, customer_id) VALUES ('company', v_cust);
        RAISE EXCEPTION 'derselbe Kunde in zwei Personen zugelassen';
    EXCEPTION WHEN unique_violation THEN NULL; END;
    -- 9. Belegung: Gaststätte vermietet bis Ende 2026; das Angebot ab 2027 belegt nicht
    IF immo_unit_status(v_gast, DATE '2025-05-01') <> 'let' THEN RAISE EXCEPTION 'Gaststätte 2025 nicht let: %', immo_unit_status(v_gast, DATE '2025-05-01'); END IF;
    IF immo_unit_status(v_gast, DATE '2027-05-01') <> 'vacant' THEN RAISE EXCEPTION 'Angebot (offered) darf nicht belegen: %', immo_unit_status(v_gast, DATE '2027-05-01'); END IF;
    UPDATE contracts_immo SET status_code = 'active' WHERE id = v_c2;
    IF immo_unit_status(v_gast, DATE '2027-05-01') <> 'let' THEN RAISE EXCEPTION 'Folgevertrag 2027 nicht let'; END IF;
    IF immo_unit_status(v_ws, DATE '2025-05-01') <> 'owner_use' THEN RAISE EXCEPTION 'Werkstatt Eigennutzung'; END IF;
    -- 10. Schuppen zusätzlich als eigener Pachtvertrag: Konfliktsicht zeigt die Doppelbelegung
    INSERT INTO contracts_immo (contract_type_code, title, owner_id, valid_from) VALUES ('land_lease_out', 'Pachtvertrag Schuppen (Alternative)', v_owner, DATE '2024-03-01') RETURNING id INTO v_obj;
    INSERT INTO contract_objects_immo (contract_id, unit_id, valid_from) VALUES (v_obj, v_shed, DATE '2024-03-01');
    SELECT count(*) INTO v_n FROM contract_object_conflicts_immo WHERE target_id = v_shed;
    IF v_n <> 1 THEN RAISE EXCEPTION 'Konfliktsicht soll 1 Konflikt zeigen, zeigt %', v_n; END IF;
    UPDATE contracts_immo SET parent_contract_id = v_c_berger, relation_code = 'addendum' WHERE id = v_obj;
    SELECT count(*) INTO v_n FROM contract_object_conflicts_immo WHERE target_id = v_shed;
    IF v_n <> 0 THEN RAISE EXCEPTION 'Nachtrag darf nicht als Konflikt gelten'; END IF;
    -- 11. Gebietskette (eigene Testgebiete unter dem Land Brandenburg aus dem Basis-Seed)
    INSERT INTO regions_immo (code, name, region_type_code, parent_code, country, valid_from) VALUES ('DE-TST-A', 'Testkreis', 'district', 'DE', 'DE', DATE '2000-01-01');
    INSERT INTO regions_immo (code, name, region_type_code, parent_code, country, valid_from) VALUES ('DE-TST-A-B', 'Testgemeinde', 'municipality', 'DE-TST-A', 'DE', DATE '2000-01-01');
    IF immo_region_chain('DE-TST-A-B') <> ARRAY['DE-TST-A-B', 'DE-TST-A', 'DE'] THEN RAISE EXCEPTION 'Gebietskette: %', immo_region_chain('DE-TST-A-B'); END IF;
    -- 12. Zeitstempel-Trigger
    SELECT count(*) INTO v_n FROM parties_immo WHERE created_at IS NOT NULL AND updated_at IS NULL;
    IF v_n = 0 THEN RAISE EXCEPTION 'created_at nicht gesetzt'; END IF;
    UPDATE parties_immo SET note = 'Auftraggeber (geändert)' WHERE id = v_p;
    IF (SELECT updated_at FROM parties_immo WHERE id = v_p) IS NULL THEN RAISE EXCEPTION 'updated_at nicht gesetzt'; END IF;
    -- 13. Fremdschlüssel auf Katalog schützt
    BEGIN
        INSERT INTO units_immo (building_id, name, unit_type_code, valid_from) VALUES (v_bld, 'x', 'gibt_es_nicht', DATE '2025-01-01');
        RAISE EXCEPTION 'Unbekannte Einheitenart zugelassen';
    EXCEPTION WHEN foreign_key_violation THEN NULL; END;
    -- 14. Einheit ohne Haus und ohne Grundstück verboten
    BEGIN
        INSERT INTO units_immo (name, unit_type_code, valid_from) VALUES ('x', 'parking', DATE '2025-01-01');
        RAISE EXCEPTION 'Einheit ohne Anker zugelassen';
    EXCEPTION WHEN check_violation THEN NULL; END;
    -- 15. Polymorphe Prüfung
    CREATE TEMP TABLE t_doc (id serial PRIMARY KEY, entity_type text, entity_id bigint);
    CREATE TRIGGER t_doc_ref BEFORE INSERT OR UPDATE ON t_doc FOR EACH ROW EXECUTE FUNCTION immo_check_entity_ref();
    INSERT INTO t_doc (entity_type, entity_id) VALUES ('unit', v_gast);
    BEGIN
        INSERT INTO t_doc (entity_type, entity_id) VALUES ('unit', 999999);
        RAISE EXCEPTION 'Polymorpher Verweis auf fehlende Zeile zugelassen';
    EXCEPTION WHEN foreign_key_violation THEN NULL; END;
    BEGIN
        INSERT INTO t_doc (entity_type, entity_id) VALUES ('gibt_es_nicht', 1);
        RAISE EXCEPTION 'Unbekannter Typ zugelassen';
    EXCEPTION WHEN foreign_key_violation THEN NULL; END;
    RAISE NOTICE 'OK 010-spine';
END
$$;
ROLLBACK;
