-- Bereich 91-s1-settlement-calc: Abrechnungsgerüst (Kosten, Verteilung, Mieterzeilen)
-- Ergänzung zu Bereich 20: die Rechenschritte legen ihre Befunde (Abweichungen, Schätzungen, fehlende Angaben) als Daten ab.
-- Die Regelfunktionen der Rechtsprüfung (compliance_rules_immo.rule_function) lesen diese Zeilen; die Rechnung selbst wird nie durch einen Befund verändert.

CREATE TABLE IF NOT EXISTS settlement_calc_findings_immo (
    id bigserial PRIMARY KEY,
    settlement_id integer NOT NULL REFERENCES settlements_immo (id) ON DELETE CASCADE,
    step_code text NOT NULL,
    rule_code text NOT NULL,
    severity_code text NOT NULL DEFAULT 'info' REFERENCES compliance_severities_immo (code) ON DELETE RESTRICT,
    message text NOT NULL,
    cost_type_code text REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    meter_point_id integer REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    settlement_tenant_id integer REFERENCES settlement_tenants_immo (id) ON DELETE CASCADE,
    amount numeric(14,2),
    params jsonb,
    legal_ref text,
    consequence text,
    fingerprint text,
    created_at timestamptz DEFAULT now()
);
