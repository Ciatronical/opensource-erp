-- Indizes 96-s6-co2: CO2-Kostenaufteilung

CREATE INDEX IF NOT EXISTS idx_co2_emission_factors_immo_medium ON co2_emission_factors_immo (medium_code, valid_from);
CREATE INDEX IF NOT EXISTS idx_building_co2_settings_immo_building ON building_co2_settings_immo (building_id, valid_from);
CREATE INDEX IF NOT EXISTS idx_settlement_co2_immo_settlement ON settlement_co2_immo (settlement_id, group_no);
CREATE INDEX IF NOT EXISTS idx_co2_reimbursement_claims_immo_contract ON co2_reimbursement_claims_immo (contract_id, status_code);
CREATE INDEX IF NOT EXISTS idx_co2_reimbursement_claims_immo_unit ON co2_reimbursement_claims_immo (unit_id);
CREATE INDEX IF NOT EXISTS idx_co2_reimbursement_claims_immo_settlement ON co2_reimbursement_claims_immo (settlement_id);
