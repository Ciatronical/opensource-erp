-- 102-praxis-f02.sql: Praxis-Regressionstest F02 (frei erfundene Beispieldaten, angelehnt an typische Verwaltungsfälle)
\set VERBOSITY terse
BEGIN;
INSERT INTO parties_immo (id,party_type_code) VALUES (91001,'natural_person'),(91002,'natural_person'),(91003,'authority'),(91004,'company');
INSERT INTO party_names_immo (party_id,name_kind_code,name,valid_from) VALUES (91001,'legal','Max Mustermann','2020-01-01'),(91002,'legal','Uwe Meier','2000-01-01'),(91003,'legal','Gemeinde Musterdorf','2000-01-01'),(91004,'legal','Bank X','2000-01-01');
INSERT INTO owners_immo (id,party_id,short_name,valid_from) VALUES (91001,91001,'Musterverwaltung Max Mustermann','2000-01-01');
-- Kunden und Bankkonto des Tests (nur innerhalb der Transaktion)
INSERT INTO customer (id,name,taxzone_id,currency_id) SELECT x,'Testkunde '||x,(SELECT min(id) FROM tax_zones),(SELECT min(id) FROM currencies) FROM unnest(ARRAY[940001,940002,940003,940004]) x;
INSERT INTO bank_accounts (id,chart_id,sortkey) VALUES (940010,(SELECT min(id) FROM chart),940010);
\echo '#F02 Ortsteil: 2 Pachtgrundstuecke, 3 Haeuser, eingehende Pacht'
INSERT INTO plots_immo (id,code,name,city,locality,valid_from) VALUES (91011,'WDS30A','Landstr. 30 (Flst 361/363)','Musterstadt','Ortsteil','2022-06-01'),(91012,'WDS30B','Landstr. 30 (Flst 331)','Musterstadt','Ortsteil','2022-06-01');
INSERT INTO parcels_immo (plot_id,flur,parcel_no,valid_from) VALUES (91011,'1','361','2022-06-01'),(91011,'1','363','2022-06-01'),(91012,'1','331','2022-06-01');
INSERT INTO buildings_immo (id,code,name,building_type_code,valid_from) VALUES (91021,'WDS-PENS','Pension','guesthouse','2022-06-01'),(91022,'WDS-KITA','Kita-Haus','day_care','2022-06-01'),(91023,'WDS-HAUS','Haupthaus','single_family','2022-06-01');
INSERT INTO plot_buildings_immo (plot_id,building_id,valid_from) VALUES (91011,91021,'2022-06-01'),(91011,91022,'2022-06-01'),(91012,91023,'2022-06-01');
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,term_type_code,min_term_until,notice_months,notice_term_code,notice_ref_month,valid_from) VALUES
 (91031,'land_lease_in',91001,'active','min_term_then_open','2024-05-31',2,'year_end',12,'2022-06-01'),
 (91032,'land_lease_in',91001,'active','min_term_then_open','2024-05-31',12,'year_end',12,'2022-06-01');
INSERT INTO contract_parties_immo (contract_id,party_id,role_type_code,is_primary,valid_from) VALUES (91031,91002,'lessor',true,'2022-06-01'),(91031,91001,'lessee',true,'2022-06-01'),(91032,91002,'lessor',true,'2022-06-01'),(91032,91001,'lessee',true,'2022-06-01');
INSERT INTO contract_objects_immo (contract_id,plot_id,object_role_code,valid_from) VALUES (91031,91011,'main','2022-06-01'),(91032,91012,'main','2022-06-01');
INSERT INTO contract_objects_immo (contract_id,building_id,object_role_code,valid_from) VALUES (91031,91021,'included_ancillary','2022-06-01'),(91031,91022,'included_ancillary','2022-06-01'),(91032,91023,'included_ancillary','2022-06-01');
INSERT INTO contract_items_immo (contract_id,item_type_code,amount,pl_category_code,valid_from) VALUES (91031,'land_lease_rent',950,'ground_rent_expense','2022-06-01'),(91031,'land_lease_prepayment',100,NULL,'2022-06-01'),(91032,'land_lease_rent',350,'ground_rent_expense','2022-06-01'),(91032,'land_lease_prepayment',40,NULL,'2022-06-01');
INSERT INTO land_leases_immo (contract_id,min_term_months,notice_text,sublease_policy_code) VALUES (91031,24,'2 Monate zum Jahresende',NULL),(91032,24,'12 Monate zum Jahresende',NULL);
INSERT INTO plot_tenures_immo (plot_id,tenure_type_code,owner_id,counterparty_party_id,contract_id,valid_from) VALUES (91011,'leased_in',91001,91002,91031,'2022-06-01'),(91012,'leased_in',91001,91002,91032,'2022-06-01');
\echo '#F02-b P3 Teilflaeche Gemeinde 125 m2 von 794'
INSERT INTO plots_immo (id,code,name,valid_from) VALUES (91013,'P3','Parkfläche Gemeinde','2008-07-01');
INSERT INTO parcels_immo (plot_id,flur,parcel_no,area_m2,valid_from) VALUES (91013,'3','1017',794,'2008-07-01');
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (91033,'land_lease_in',91001,'active','2008-07-01');
INSERT INTO land_leases_immo (contract_id,is_partial_area) VALUES (91033,true);
INSERT INTO contract_items_immo (contract_id,item_type_code,amount,unit_price,metric_type_code,quantity,interval_code,valid_from) VALUES (91033,'land_lease_rent',87.50,0.70,NULL,125,'yearly','2008-07-01');
\echo '#F02-c Abrechnungskreis ueber 2 Grundstuecke: Pension + Haupthaus an einer Heizung, Kita eigener Kreis'
INSERT INTO billing_groups_immo (id,name,billing_group_type_code,owner_id,valid_from) VALUES (91041,'Ortsteil 30 Heizung','heating_union',91001,'2022-06-01');
INSERT INTO billing_group_members_immo (billing_group_id,building_id,valid_from) VALUES (91041,91021,'2022-06-01'),(91041,91023,'2022-06-01');
\echo '#F02-d Pension: 4 Wohnungen ohne Zaehler, Hauszaehler Wasser verteilt nach Personen x Zeit'
INSERT INTO units_immo (id,building_id,name,unit_type_code,valid_from) VALUES (91051,91021,'Pension W1','apartment','2022-06-01'),(91052,91021,'Pension W2','apartment','2022-06-01'),(91053,91021,'Pension W3','apartment','2022-06-01'),(91054,91021,'Pension W4','apartment','2022-06-01');
INSERT INTO meter_points_immo (id,name,medium_code,meter_class_code,point_kind_code,measure_mode_code,unit_code,building_id,valid_from) VALUES (91061,'Wasser kalt Pension','water_cold','water_cold','physical','cumulative','m3',91021,'2022-06-01');
INSERT INTO meter_assignments_immo (meter_point_id,target_code,unit_id,weight_metric_type_code,weight_time_weighted,cost_type_code,valid_from) VALUES
 (91061,'unit',91051,'persons',true,'water_supply','2022-06-01'),(91061,'unit',91052,'persons',true,'water_supply','2022-06-01'),(91061,'unit',91053,'persons',true,'water_supply','2022-06-01'),(91061,'unit',91054,'persons',true,'water_supply','2022-06-01');
\echo '#F02-e Hauptwasserzaehler = Summe Haus-Zaehler'
INSERT INTO meter_points_immo (id,name,medium_code,meter_class_code,point_kind_code,measure_mode_code,unit_code,plot_id,valid_from) VALUES (91062,'Wasser Haupt Ortsteil','water_cold','water_cold','physical','cumulative','m3',91011,'2022-06-01');
INSERT INTO meter_terms_immo (parent_point_id,child_point_id,coefficient,valid_from) VALUES (91062,91061,1,'2022-06-01');
\echo '#F02-f WMZ Haus, Interpolation 13 auf 12 Monate'
INSERT INTO meter_points_immo (id,name,medium_code,meter_class_code,point_kind_code,measure_mode_code,unit_code,building_id,estimate_method_code,estimate_params,valid_from) VALUES (91063,'WMZ Pension','heat','heat_energy','physical','cumulative','kwh',91021,'scale_to_period','{"measured_from":"2023-10-01","measured_to":"2024-11-05","target_months":12}','2022-06-01');
\echo '#F02-g Warmwasser Faktor 5,62 m3 Gas je m3 WW'
INSERT INTO cost_transfers_immo (billing_group_id,from_cost_type_code,to_cost_type_code,method_code,params,valid_from) VALUES (91041,'heating_fuel','hot_water','factor_per_m3','{"factor":5.62,"price_source":"average_invoice"}','2024-01-01');
\echo '#F02-h Kosten-Zuordnung Pacht an Grundstueck (nicht umlagefaehig)'
INSERT INTO cost_items_immo (cost_type_code,plot_id,title,period_from,period_to,amount_gross,status_code,source_code) VALUES ('ground_lease_rent',91011,'Pachtzins P1 2024','2024-01-01','2024-12-31',11400,'confirmed','manual');
\echo '#F02-i Vermieter-Leerstand eigene Zeile; Leerstand'
INSERT INTO occupancies_immo (unit_id,occupancy_status_code,vacancy_reason_code,valid_from) VALUES (91051,'vacant','no_tenant','2026-04-01');
\echo '#F02-j Kuendigung wegen Pachtende des Vermieters'
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (91034,'lease_residential',91001,'terminated','2022-01-01');
INSERT INTO terminations_immo (contract_id,side_code,reason_code,reason_text,declared_on,end_date) VALUES (91034,'lessor','landlord_other_interest','Pachtverhältnis des Vermieters endet','2026-01-10','2026-04-01');
\echo '#F02-k Stadt: Ersatz von 12-Monats-Kuendigung als Fristendaten'
INSERT INTO deadlines_immo (entity_type,entity_id,deadline_type_code,title,due_on) VALUES ('contract',91032,'ground_lease_notice','Kündigung P2 bis 31.12.','2026-12-31');
DO $$ BEGIN RAISE NOTICE 'OK 102-praxis-f02'; END $$;
ROLLBACK;
