-- Indizes 91-s1-settlement-calc: Abrechnungsgerüst

CREATE INDEX IF NOT EXISTS idx_settlement_calc_findings_immo_settlement_rule ON settlement_calc_findings_immo (settlement_id, rule_code);
CREATE INDEX IF NOT EXISTS idx_settlement_calc_findings_immo_tenant ON settlement_calc_findings_immo (settlement_tenant_id);
