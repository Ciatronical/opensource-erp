-- Indizes 85-operations: Betrieb und Technik (Verbrauchsinformation, Ablesung, Instandhaltungsplan, Notfall, Photovoltaik)

CREATE INDEX IF NOT EXISTS idx_consumption_infos_immo_status_code_due_on ON consumption_infos_immo (status_code, due_on) WHERE status_code IN ('planned','generated');
CREATE UNIQUE INDEX IF NOT EXISTS uidx_reading_requests_immo_token_hash ON reading_requests_immo (token_hash);
CREATE INDEX IF NOT EXISTS idx_reading_requests_immo_round_id_status_code ON reading_requests_immo (round_id, status_code);
CREATE INDEX IF NOT EXISTS idx_utility_registrations_immo_meter_point_id_event_on ON utility_registrations_immo (meter_point_id, event_on);
CREATE INDEX IF NOT EXISTS idx_maintenance_plan_items_immo_building_id_planned_year ON maintenance_plan_items_immo (building_id, planned_year);
-- Fremdschlüssel auf große Tabellen (Gegenprüfung): Index für Löschprüfung und Verknüpfungssuche
CREATE INDEX IF NOT EXISTS idx_consumption_infos_immo_contract_id ON consumption_infos_immo (contract_id);
CREATE INDEX IF NOT EXISTS idx_consumption_infos_immo_unit_id ON consumption_infos_immo (unit_id);
CREATE INDEX IF NOT EXISTS idx_consumption_infos_immo_degree_day_station_id ON consumption_infos_immo (degree_day_station_id);
CREATE INDEX IF NOT EXISTS idx_consumption_infos_immo_dispatch_id ON consumption_infos_immo (dispatch_id);
CREATE INDEX IF NOT EXISTS idx_consumption_infos_immo_document_id ON consumption_infos_immo (document_id);
CREATE INDEX IF NOT EXISTS idx_reading_requests_immo_meter_point_id ON reading_requests_immo (meter_point_id);
CREATE INDEX IF NOT EXISTS idx_reading_requests_immo_contract_id ON reading_requests_immo (contract_id);
CREATE INDEX IF NOT EXISTS idx_reading_requests_immo_party_id ON reading_requests_immo (party_id);
CREATE INDEX IF NOT EXISTS idx_reading_requests_immo_reading_proposal_id ON reading_requests_immo (reading_proposal_id);
CREATE INDEX IF NOT EXISTS idx_utility_registrations_immo_supply_contract_id ON utility_registrations_immo (supply_contract_id);
CREATE INDEX IF NOT EXISTS idx_utility_registrations_immo_meter_reading_id ON utility_registrations_immo (meter_reading_id);
CREATE INDEX IF NOT EXISTS idx_utility_registrations_immo_party_id ON utility_registrations_immo (party_id);
CREATE INDEX IF NOT EXISTS idx_utility_registrations_immo_dispatch_id ON utility_registrations_immo (dispatch_id);
CREATE INDEX IF NOT EXISTS idx_utility_registrations_immo_document_id ON utility_registrations_immo (document_id);
CREATE INDEX IF NOT EXISTS idx_utility_registrations_immo_process_id ON utility_registrations_immo (process_id);
CREATE INDEX IF NOT EXISTS idx_price_change_notices_immo_supply_contract_id ON price_change_notices_immo (supply_contract_id);
CREATE INDEX IF NOT EXISTS idx_price_change_notices_immo_document_id ON price_change_notices_immo (document_id);
CREATE INDEX IF NOT EXISTS idx_price_change_notices_immo_ai_extraction_id ON price_change_notices_immo (ai_extraction_id);
CREATE INDEX IF NOT EXISTS idx_price_change_notices_immo_tariff_check_id ON price_change_notices_immo (tariff_check_id);
CREATE INDEX IF NOT EXISTS idx_maintenance_plan_items_immo_asset_id ON maintenance_plan_items_immo (asset_id);
CREATE INDEX IF NOT EXISTS idx_maintenance_plan_items_immo_reserve_account_id ON maintenance_plan_items_immo (reserve_account_id);
CREATE INDEX IF NOT EXISTS idx_maintenance_plan_items_immo_work_order_id ON maintenance_plan_items_immo (work_order_id);
CREATE INDEX IF NOT EXISTS idx_emergency_incidents_immo_building_id ON emergency_incidents_immo (building_id);
CREATE INDEX IF NOT EXISTS idx_emergency_incidents_immo_unit_id ON emergency_incidents_immo (unit_id);
CREATE INDEX IF NOT EXISTS idx_emergency_incidents_immo_reported_by_party_id ON emergency_incidents_immo (reported_by_party_id);
CREATE INDEX IF NOT EXISTS idx_emergency_incidents_immo_service_party_id ON emergency_incidents_immo (service_party_id);
CREATE INDEX IF NOT EXISTS idx_emergency_incidents_immo_insurance_claim_id ON emergency_incidents_immo (insurance_claim_id);
CREATE INDEX IF NOT EXISTS idx_emergency_incidents_immo_defect_id ON emergency_incidents_immo (defect_id);
CREATE INDEX IF NOT EXISTS idx_pv_plants_immo_asset_id ON pv_plants_immo (asset_id);
CREATE INDEX IF NOT EXISTS idx_pv_plants_immo_building_id ON pv_plants_immo (building_id);
CREATE INDEX IF NOT EXISTS idx_pv_plants_immo_grid_operator_party_id ON pv_plants_immo (grid_operator_party_id);
