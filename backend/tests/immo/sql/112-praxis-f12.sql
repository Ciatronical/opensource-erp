-- 112-praxis-f12.sql: Praxis-Regressionstest F12 (frei erfundene Beispieldaten, angelehnt an typische Verwaltungsfälle)
\set VERBOSITY terse
BEGIN;
INSERT INTO parties_immo (id,party_type_code) VALUES (91001,'natural_person'),(91002,'natural_person'),(91003,'authority'),(91004,'company');
INSERT INTO party_names_immo (party_id,name_kind_code,name,valid_from) VALUES (91001,'legal','Max Mustermann','2020-01-01'),(91002,'legal','Uwe Meier','2000-01-01'),(91003,'legal','Gemeinde Musterdorf','2000-01-01'),(91004,'legal','Bank X','2000-01-01');
INSERT INTO owners_immo (id,party_id,short_name,valid_from) VALUES (91001,91001,'Musterverwaltung Max Mustermann','2000-01-01');
-- Kunden und Bankkonto des Tests (nur innerhalb der Transaktion)
INSERT INTO customer (id,name,taxzone_id,currency_id) SELECT x,'Testkunde '||x,(SELECT min(id) FROM tax_zones),(SELECT min(id) FROM currencies) FROM unnest(ARRAY[940001,940002,940003,940004]) x;
INSERT INTO bank_accounts (id,chart_id,sortkey) VALUES (940010,(SELECT min(id) FROM chart),940010);
\echo '#F12-pre Basis'
INSERT INTO parties_immo (id,party_type_code) VALUES (92001,'person_group'),(92002,'company'),(92003,'natural_person');
INSERT INTO plots_immo (id,name,valid_from) VALUES (92011,'GZ',  '2000-01-01'),(92012,'RF46','2000-01-01');
INSERT INTO buildings_immo (id,name,building_type_code,valid_from) VALUES (92021,'GZ Haus','apartment_building','2000-01-01'),(92022,'B23','mixed_use','2000-01-01'),(92023,'RF46 Bungalow','bungalow','2000-01-01');
INSERT INTO units_immo (id,building_id,name,unit_type_code,valid_from) VALUES (92031,92021,'2.OG R','apartment','2000-01-01'),(92032,92022,'Saal','hall','2000-01-01'),(92033,92022,'Gaststätte','restaurant','2000-01-01'),(92034,92023,'Bungalow','bungalow','2000-01-01');
INSERT INTO billing_groups_immo (id,name,billing_group_type_code,owner_id,valid_from) VALUES (92041,'GZ','building',91001,'2000-01-01'),(92042,'B23','building',91001,'2000-01-01');
\echo '#F12-a Strom Kuhn: Zwischenzaehler, fester Tarif 0,31 brutto, Grundpreis nicht berechnet, Hochrechnung nach Tagen, eigene Vorauszahlung 70'
INSERT INTO meter_points_immo (id,name,medium_code,meter_class_code,point_kind_code,measure_mode_code,unit_code,unit_id,estimate_method_code,valid_from) VALUES (92051,'Strom 2.OG R','electricity','electricity_unit','physical','cumulative','kwh',92031,'linear','2025-06-25');
INSERT INTO meter_assignments_immo (meter_point_id,target_code,unit_id,cost_type_code,price_mode_code,fixed_tariff,tariff_is_gross,base_fee_charged,fixed_split_code,valid_from) VALUES (92051,'unit',92031,'electricity_resale','fixed_tariff',0.31,true,false,'landlord','2024-06-01');
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (92061,'lease_residential',91001,'active','2024-06-01');
INSERT INTO contract_items_immo (contract_id,item_type_code,amount,calc_mode_code,settlement_kind_code,valid_from) VALUES (92061,'prepayment_electricity',70,'fixed','electricity','2024-06-01');
INSERT INTO settlements_immo (id,billing_group_id,settlement_kind_code,period_from,period_to,version_no,scenario) VALUES (92071,92041,'electricity','2025-01-01','2025-12-31',1,NULL),(92072,92041,'operating_costs','2025-01-01','2025-12-31',1,'mit Strom'),(92073,92041,'operating_costs','2025-01-01','2025-12-31',1,'ohne Strom');
\echo '#F12-b Zeitraeume des Zaehlers ohne Messwert: 2024 vor Einbau 214 Tage auf 4,768 kWh/Tag'
INSERT INTO meter_readings_immo (meter_point_id,reading_date,value,reading_kind_code,source_code) VALUES (92051,'2025-06-25',0,'install_start','manual'),(92051,'2026-01-01',906,'read','manual');
\echo '#F12-c Foto-KI Waermemengenzaehler: mehrere Register'
INSERT INTO meter_points_immo (id,name,medium_code,meter_class_code,point_kind_code,measure_mode_code,unit_code,unit_id,valid_from) VALUES (92052,'WMZ 2.OG R','heat','heat_energy','physical','cumulative','kwh',92031,'2000-01-01');
INSERT INTO meter_devices_immo (id,meter_point_id,serial_no,calibration_year,valid_from) VALUES (92053,92052,'WMZ-749',2024,'2024-01-01');
INSERT INTO meter_registers_immo (id,device_id,register_type_code,unit_code,valid_from) VALUES (92054,92053,'heat_energy','mwh','2024-01-01'),(92055,92053,'volume','m3','2024-01-01'),(92056,92053,'key_date_energy','mwh','2024-01-01'),(92057,92053,'error_code',NULL,'2024-01-01');
INSERT INTO documents_immo (id,document_type_code,title,stored_path,format_code,file_hash) VALUES (92058,'meter_photo','Foto WMZ','w.jpg','image','h');
INSERT INTO reading_proposals_immo (id,document_id,source_code,recognized_meter_no,recognized_calibration_year,photo_taken_at,photo_taken_source,matched_device_id,match_method,match_confidence,proposal_status_code,overall_confidence) VALUES (92059,92058,'photo_ai','WMZ-749',2024,'2026-01-01 10:00+01','exif',92053,'serial_exact',0.99,'proposed',0.93);
INSERT INTO reading_proposal_values_immo (proposal_id,register_type_code,matched_register_id,raw_text,raw_value,raw_unit_code,value,unit_code,key_date,confidence,proposal_status_code) VALUES (92059,'heat_energy',92054,'10391',10391,'kwh',10.391,'mwh',NULL,0.95,'proposed'),(92059,'key_date_energy',92056,'9000',9000,'kwh',9.0,'mwh','2025-12-31',0.8,'proposed');
\echo '#F12-d Plausibilitaet'
INSERT INTO compliance_findings_immo (rule_id,rule_code,entity_type,entity_id,fingerprint,severity_code,status_code,message,meter_point_id) SELECT id,code,'meter_point',92052,'praxis-jump','warning','open','10.391 in 99 Tagen',92052 FROM compliance_rules_immo ORDER BY id LIMIT 1;
\echo '#F12-e Gewerbe Dorn: Staffel, Index ab 2033, Option, USt, Kaution in Raten'
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,vat_option,term_type_code,valid_from,valid_to) VALUES (92081,'lease_commercial',91001,'active',true,'fixed_term','2027-01-01','2031-12-31');
INSERT INTO lease_steps_immo (contract_id,item_type_code,step_no,amount,amount_is_gross,tax_rate,valid_from) VALUES (92081,'net_cold_rent',1,3000,false,19,'2027-01-01'),(92081,'net_cold_rent',2,3060,false,19,'2031-01-01'),(92081,'net_cold_rent',3,3120,false,19,'2032-01-01');
INSERT INTO lease_index_clauses_immo (contract_id,item_type_code,series_code,base_month,threshold_kind_code,threshold_value,is_automatic,valid_from) VALUES (92081,'net_cold_rent','vpi_de_2020','2032-12-01','percent',10,false,'2033-01-01');
INSERT INTO lease_options_immo (contract_id,option_type_code,side_code,extension_months,notice_before_months,valid_from) VALUES (92081,'renewal','lessee',60,6,'2027-01-01');
INSERT INTO deposits_immo (id,contract_id,deposit_kind_code,amount_agreed,installments_count,valid_from) VALUES (92091,92081,'cash',9000,3,'2027-01-01');
INSERT INTO deposit_installments_immo (deposit_id,installment_no,due_on,amount) VALUES (92091,1,'2027-01-01',3000);
INSERT INTO lease_terms_immo (contract_id,vat_status_code,vat_on_prepayments,vat_on_settlement,billing_deadline_months,valid_from) VALUES (92081,'option_9',true,true,12,'2027-01-01');
\echo '#F12-f Saal ab 2027 eigener Gasvertrag des Mieters: Zaehler bleibt, wird von Umlage ausgeschlossen'
INSERT INTO meter_points_immo (id,name,medium_code,meter_class_code,point_kind_code,measure_mode_code,unit_code,unit_id,supply_party_code,valid_from) VALUES (92101,'Gas Saal','gas','gas_main','physical','cumulative','m3',92032,'landlord','2000-01-01');
INSERT INTO meter_assignments_immo (meter_point_id,target_code,unit_id,valid_from,valid_to) VALUES (92101,'unit',92032,'2000-01-01','2026-12-31');
INSERT INTO meter_assignments_immo (meter_point_id,target_code,unit_id,valid_from) VALUES (92101,'excluded',NULL,'2027-01-01');
\echo '#F12-g Fester Prozentabzug 3 % Pumpe/Brenner vom Hauptzaehler'
INSERT INTO meter_points_immo (id,name,medium_code,meter_class_code,point_kind_code,measure_mode_code,unit_code,building_id,valid_from) VALUES (92111,'Strom Haupt','electricity','electricity_main','physical','cumulative','kwh',92022,'2000-01-01'),(92112,'Strom Pumpe/Brenner','electricity','electricity_common','virtual','manual_total','kwh',92022,'2000-01-01');
INSERT INTO meter_terms_immo (parent_point_id,child_point_id,coefficient,valid_from,valid_to) VALUES (92112,92111,0.03,'2015-01-01','2017-12-31');
\echo '#F12-h Pachtzahlung halbjaehrlich im Voraus 15.01./15.07., Strom traegt Paechter'
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,due_rule_code,notice_months,notice_term_code,valid_from) VALUES (92121,'land_lease_out',91001,'active','fixed_date',3,'year_end','2025-07-15');
INSERT INTO contract_items_immo (contract_id,item_type_code,amount,interval_code,due_rule_code,due_day,first_due_month,valid_from) VALUES (92121,'land_lease_rent',1320,'half_yearly','fixed_date',15,1,'2025-07-15');
INSERT INTO contract_objects_immo (contract_id,building_id,object_role_code,valid_from) VALUES (92121,92023,'main','2025-07-15');
\echo '#F12-i Wohnungsrecht Kern unentgeltlich + Selbstzahler'
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (92131,'right_of_use',91001,'active','2024-01-01');
INSERT INTO leases_immo (contract_id,is_free_of_charge,usage_right_text) VALUES (92131,true,'lebenslanges Wohnungsrecht');
INSERT INTO lease_terms_immo (contract_id,rent_model_code,service_charge_mode_code,valid_from) VALUES (92131,'free_of_charge','direct_billing','2024-01-01');
\echo '#F12-j Warmmiete pauschal ohne Abrechnung'
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (92141,'lease_commercial',91001,'active','2025-05-28');
INSERT INTO contract_items_immo (contract_id,item_type_code,amount,amount_is_gross,calc_mode_code,valid_from) VALUES (92141,'warm_rent_flat',800,true,'fixed','2025-05-28');
INSERT INTO lease_terms_immo (contract_id,service_charge_mode_code,vat_status_code,valid_from) VALUES (92141,'inclusive_rent',NULL,'2025-05-28');
\echo '#F12-k Bankverbindungen je Zweck mit Gueltigkeit'
INSERT INTO party_bank_accounts_immo (id,party_id,iban,purpose_code,valid_from) VALUES (92151,92003,'TESTKONTO-1','rent_collection','2020-01-01'),(92152,92003,'TESTKONTO-2','deposit','2020-01-01');
INSERT INTO ledger_bank_accounts_immo (owner_id,purpose_code,bank_account_id,party_bank_account_id,valid_from) VALUES (91001,'rent_collection',940010,92151,'2020-01-01');
\echo '#F12-l Zweistufige Verteilung: Grundstueck -> Haus -> Einheit (Hausuebergreifend: 2 Haeuser, eine Heizung)'
INSERT INTO cost_items_immo (id,cost_type_code,plot_id,title,period_from,period_to,amount_gross,status_code) VALUES (92161,'insurance_building',92011,'Versicherung Grundstück','2024-01-01','2024-12-31',1000,'confirmed');
INSERT INTO cost_item_splits_immo (cost_item_id,cost_type_code,building_id,share_pct,amount) VALUES (92161,'insurance_building',92021,60,600);
INSERT INTO alloc_rules_immo (id,building_id,cost_type_code,name,valid_from) VALUES (92162,92021,'insurance_building','Haus-Ebene','2024-01-01');
INSERT INTO alloc_rules_immo (id,plot_id,cost_type_code,name,parent_rule_id,valid_from) VALUES (92163,92011,'insurance_building','Grundstück-Ebene',92162,'2024-01-01');
\echo '#F12-m Tarifcheck + Anbieterwechsel'
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (92171,'utility_supply',91001,'active','2026-06-01');
INSERT INTO supply_contracts_immo (contract_id,medium_code,tariff_type_code,is_dynamic,malo_id) VALUES (92171,'electricity','dynamic',true,'50000000000');
INSERT INTO supply_contract_points_immo (contract_id,meter_point_id,valid_from) VALUES (92171,92111,'2026-06-01');
INSERT INTO supply_prices_immo (contract_id,price_kind_code,amount,unit_code,is_gross,valid_from) VALUES (92171,'work_price',0.4637,'kwh',true,'2026-11-01');
INSERT INTO tariff_checks_immo (contract_id,meter_point_id,verified_on,verdict_code,effective_price) VALUES (92171,92111,'2026-12-08','expensive',0.4637);
INSERT INTO supplier_switches_immo (meter_point_id,from_contract_id,to_contract_id,switch_date) VALUES (92111,92171,92171,'2026-06-01');
\echo '#F12-n Kuendigungsgrund Pachtende + Zeitmietvertrag Kuendigungsausschluss 5 Jahre fix'
INSERT INTO lease_restrictions_immo (contract_id,restriction_type_code,valid_from) VALUES (92081,'no_termination_both','2027-01-01');
DO $$ BEGIN RAISE NOTICE 'OK 112-praxis-f12'; END $$;
ROLLBACK;
