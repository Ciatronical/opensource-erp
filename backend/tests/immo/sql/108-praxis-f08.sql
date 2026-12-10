-- 108-praxis-f08.sql: Praxis-Regressionstest F08 (frei erfundene Beispieldaten, angelehnt an typische Verwaltungsfälle)
\set VERBOSITY terse
BEGIN;
-- Hilfsfunktion: die Anweisung MUSS abgelehnt werden (optional mit Textteil der Fehlermeldung)
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF p_fragment IS NOT NULL AND position(p_fragment IN SQLERRM) = 0 THEN
            RAISE EXCEPTION 'Falsche Ablehnung: % (erwartet: %)', SQLERRM, p_fragment;
        END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
INSERT INTO parties_immo (id,party_type_code) VALUES (91001,'natural_person'),(91002,'natural_person'),(91003,'authority'),(91004,'company');
INSERT INTO party_names_immo (party_id,name_kind_code,name,valid_from) VALUES (91001,'legal','Max Mustermann','2020-01-01'),(91002,'legal','Uwe Meier','2000-01-01'),(91003,'legal','Gemeinde Musterdorf','2000-01-01'),(91004,'legal','Bank X','2000-01-01');
INSERT INTO owners_immo (id,party_id,short_name,valid_from) VALUES (91001,91001,'Musterverwaltung Max Mustermann','2000-01-01');
-- Kunden und Bankkonto des Tests (nur innerhalb der Transaktion)
INSERT INTO customer (id,name,taxzone_id,currency_id) SELECT x,'Testkunde '||x,(SELECT min(id) FROM tax_zones),(SELECT min(id) FROM currencies) FROM unnest(ARRAY[940001,940002,940003,940004]) x;
INSERT INTO bank_accounts (id,chart_id,sortkey) VALUES (940010,(SELECT min(id) FROM chart),940010);
\echo '#F08 Versand Abrechnung per E-Brief mit Zugangsnachweis'
INSERT INTO parties_immo (id,party_type_code) VALUES (91701,'person_group');
INSERT INTO billing_groups_immo (id,name,billing_group_type_code,owner_id,valid_from) VALUES (91711,'BG','building',91001,'2000-01-01');
INSERT INTO buildings_immo (id,name,building_type_code,valid_from) VALUES (91712,'H','apartment_building','2000-01-01');
INSERT INTO units_immo (id,building_id,name,unit_type_code,valid_from) VALUES (91713,91712,'W','apartment','2000-01-01');
INSERT INTO settlements_immo (id,billing_group_id,settlement_kind_code,period_from,period_to,version_no,status_code) VALUES (91721,91711,'operating_costs','2024-01-01','2024-12-31',1,'final');
INSERT INTO settlement_tenants_immo (id,settlement_id,unit_id,party_id,use_from,use_to) VALUES (91731,91721,91713,91701,'2024-01-01','2024-12-31');
INSERT INTO documents_immo (id,document_type_code,title,stored_path,format_code,file_hash,owner_id) VALUES (91741,'operating_cost_statement','BK-Abrechnung 2024','a.pdf','pdf','h1',91001),(91742,'operating_cost_statement','Zugangsnachweis','b.pdf','pdf','h2',91001);
INSERT INTO dispatches_immo (id,entity_type,entity_id,settlement_id,settlement_revision,party_id,owner_id,document_id,document_sha256,channel_code,status_code,recipient_name,recipient_address,subject,registered_service,pages,sent_at,delivered_at,legal_receipt_at,legal_receipt_basis,delivery_proof_code,proof_reference,proof_document_id,deadline_date) VALUES
 (91751,'settlement_tenant',91731,91721,1,91701,91001,91741,'h1','eletter','delivered','Haas/Vogel','Straße 1, 12345 Musterstadt','Betriebskostenabrechnung 2024','einwurf_einschreiben',6,now(),now(),now(),'Einwurf laut Beleg','einwurf_einschreiben','RT123',91742,'2026-12-31');
INSERT INTO dispatch_events_immo (dispatch_id,event_code,source) VALUES (91751,'queued','system'),(91751,'sent','provider'),(91751,'delivered','provider'),(91751,'proof_added','user');
-- settlement_deliveries_immo ist eine Sicht auf dispatches_immo: der Versand von oben muss dort erscheinen
DO $$ BEGIN IF (SELECT count(*) FROM settlement_deliveries_immo WHERE dispatch_id=91751 AND proof_code='einwurf_einschreiben' AND proof_ref='RT123') <> 1 THEN RAISE EXCEPTION 'Versand fehlt in settlement_deliveries_immo'; END IF; END $$;
INSERT INTO communications_immo (id,direction_code,type_code,status_code,subject,letter_type_code,owner_id,document_id,is_legally_relevant) VALUES (91761,'out','eletter','sent','BK-Abrechnung','bk_settlement_cover',91001,91741,true);
INSERT INTO communication_links_immo (communication_id,entity_type,entity_id,is_primary) VALUES (91761,'settlement_tenant',91731,true),(91761,'unit',91713,false),(91761,'party',91701,false);
UPDATE dispatches_immo SET communication_id=91761 WHERE id=91751;
INSERT INTO deadlines_immo (entity_type,entity_id,deadline_type_code,title,due_on,legal_basis) VALUES ('settlement_tenant',91731,'settlement_objection','Einwendungsfrist 12 Monate','2027-01-10','§ 556 Abs. 3 BGB');
\echo '#F08-b Sperre nach Finalisierung: Zeile aendern nach is_locked'
UPDATE settlements_immo SET is_locked=true, finalized_at=now() WHERE id=91721;
SELECT pg_temp.expect_fail($q$UPDATE settlement_tenants_immo SET total_costs=1 WHERE id=91731;$q$, 'IMMO_LOCKED');
SELECT pg_temp.expect_fail($q$INSERT INTO settlement_lines_immo (settlement_id,cost_type_code,line_kind_code,amount) VALUES (91721,'waste','cost_share',1);$q$, 'IMMO_LOCKED');
\echo '#F08-c Eingehender Brief: Widerspruch des Mieters in der Akte'
INSERT INTO communications_immo (id,direction_code,type_code,status_code,subject,owner_id,thread_id,in_reply_to_id,answer_due_on) VALUES (91762,'in','letter','received','Widerspruch',91001,91761,91761,'2027-01-31');
INSERT INTO communication_links_immo (communication_id,entity_type,entity_id) VALUES (91762,'settlement_tenant',91731);
DO $$ BEGIN RAISE NOTICE 'OK 108-praxis-f08'; END $$;
ROLLBACK;
