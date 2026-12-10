-- Bereich 84-money: Geld (SEPA-Einzug, Aufrechnung, Entnahmen, Budget, Versorgerabrechnung) (25 Tabellen)

CREATE TABLE IF NOT EXISTS objection_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS settlement_objections_immo (
    id bigserial PRIMARY KEY,
    settlement_tenant_id integer NOT NULL REFERENCES settlement_tenants_immo (id) ON DELETE RESTRICT,
    received_on date NOT NULL,
    channel_code text REFERENCES dispatch_channels_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'received' REFERENCES objection_statuses_immo (code) ON DELETE RESTRICT,
    summary text,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    due_answer_on date,
    closed_on date,
    correction_settlement_id integer REFERENCES settlements_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS settlement_objection_items_immo (
    id bigserial PRIMARY KEY,
    objection_id bigint NOT NULL REFERENCES settlement_objections_immo (id) ON DELETE CASCADE,
    cost_type_code text REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    settlement_line_id bigint REFERENCES settlement_lines_immo (id) ON DELETE RESTRICT,
    claim_text text,
    review_result_code text,
    review_note text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS inspection_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS document_inspections_immo (
    id bigserial PRIMARY KEY,
    settlement_tenant_id integer REFERENCES settlement_tenants_immo (id) ON DELETE RESTRICT,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    kind_code text NOT NULL REFERENCES inspection_kinds_immo (code) ON DELETE RESTRICT,
    requested_on date NOT NULL,
    offered_on date,
    performed_on date,
    document_ids integer[],
    redaction_note text,
    fee_amount numeric(14,2),
    protocol_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS adjustment_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS prepayment_adjustments_immo (
    id serial PRIMARY KEY,
    settlement_tenant_id integer REFERENCES settlement_tenants_immo (id) ON DELETE RESTRICT,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'proposed' REFERENCES adjustment_statuses_immo (code) ON DELETE RESTRICT,
    old_amount numeric(14,2),
    proposed_amount numeric(14,2),
    reason text,
    effective_from date,
    declared_on date,
    declaration_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    dispatch_id bigint REFERENCES dispatches_immo (id) ON DELETE RESTRICT,
    accepted_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS forecast_methods_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS settlement_forecasts_immo (
    id serial PRIMARY KEY,
    billing_group_id integer NOT NULL REFERENCES billing_groups_immo (id) ON DELETE RESTRICT,
    period_from date NOT NULL,
    period_to date NOT NULL,
    created_on date NOT NULL DEFAULT CURRENT_DATE,
    method_code text NOT NULL REFERENCES forecast_methods_immo (code) ON DELETE RESTRICT,
    assumptions jsonb,
    expected_costs numeric(14,2),
    expected_prepayments numeric(14,2),
    expected_balance numeric(14,2),
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS settlement_forecast_lines_immo (
    id bigserial PRIMARY KEY,
    forecast_id integer NOT NULL REFERENCES settlement_forecasts_immo (id) ON DELETE CASCADE,
    settlement_tenant_id integer REFERENCES settlement_tenants_immo (id) ON DELETE RESTRICT,
    cost_type_code text REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    expected_amount numeric(14,2),
    basis_text text
);

CREATE TABLE IF NOT EXISTS external_settlements_immo (
    id serial PRIMARY KEY,
    billing_group_id integer REFERENCES billing_groups_immo (id) ON DELETE RESTRICT,
    provider_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    period_from date NOT NULL,
    period_to date NOT NULL,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    total_heating numeric(14,2),
    total_hot_water numeric(14,2),
    total_other numeric(14,2),
    status_code text NOT NULL DEFAULT 'received',
    ai_extraction_id bigint REFERENCES ai_extractions_immo (id) ON DELETE RESTRICT,
    confirmed_on date,
    plausibility_result jsonb,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS external_settlement_lines_immo (
    id bigserial PRIMARY KEY,
    external_settlement_id integer NOT NULL REFERENCES external_settlements_immo (id) ON DELETE CASCADE,
    occupancy_id integer REFERENCES occupancies_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    tenant_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    heating_amount numeric(14,2),
    hot_water_amount numeric(14,2),
    consumption jsonb,
    matched_settlement_tenant_id integer REFERENCES settlement_tenants_immo (id) ON DELETE RESTRICT,
    own_meter_value numeric(14,4),
    difference numeric(14,4)
);

CREATE TABLE IF NOT EXISTS sepa_export_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS sepa_exports_immo (
    id serial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    ledger_bank_account_id integer REFERENCES ledger_bank_accounts_immo (id) ON DELETE RESTRICT,
    scheme_code text REFERENCES sepa_schemes_immo (code) ON DELETE RESTRICT,
    execution_date date NOT NULL,
    message_id text,
    file_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    items_count integer,
    total_amount numeric(14,2),
    status_code text NOT NULL DEFAULT 'draft' REFERENCES sepa_export_statuses_immo (code) ON DELETE RESTRICT,
    submitted_on date,
    pre_notification_dispatch_id bigint REFERENCES dispatches_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS sepa_export_items_immo (
    id bigserial PRIMARY KEY,
    export_id integer NOT NULL REFERENCES sepa_exports_immo (id) ON DELETE CASCADE,
    charge_id bigint NOT NULL REFERENCES charges_immo (id) ON DELETE RESTRICT,
    mandate_id integer REFERENCES sepa_mandates_immo (id) ON DELETE RESTRICT,
    end_to_end_id text,
    amount numeric(14,2) NOT NULL,
    sequence_type_code text,
    result_code text,
    return_reason_code text,
    returned_on date
);

CREATE TABLE IF NOT EXISTS deposit_tax_entries_immo (
    id serial PRIMARY KEY,
    deposit_id integer NOT NULL REFERENCES deposits_immo (id) ON DELETE RESTRICT,
    tax_year integer NOT NULL,
    interest_gross numeric(14,2),
    capital_gains_tax numeric(14,2),
    solidarity_tax numeric(14,2),
    church_tax numeric(14,2),
    certificate_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    forwarded_on date,
    taxpayer_role_code text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS setoff_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS setoff_declarations_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    declarant_role_code text REFERENCES role_types_immo (code) ON DELETE RESTRICT,
    declared_on date NOT NULL,
    claim_charge_id bigint REFERENCES charges_immo (id) ON DELETE RESTRICT,
    counterclaim_text text,
    amount numeric(14,2),
    status_code text NOT NULL DEFAULT 'declared' REFERENCES setoff_statuses_immo (code) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    payment_id bigint REFERENCES payments_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS payment_reservations_immo (
    id serial PRIMARY KEY,
    payment_id bigint NOT NULL REFERENCES payments_immo (id) ON DELETE RESTRICT,
    charge_id bigint REFERENCES charges_immo (id) ON DELETE RESTRICT,
    reservation_text text,
    reserved_on date NOT NULL,
    status_code text NOT NULL DEFAULT 'open',
    reclaim_deadline date,
    reclaimed_amount numeric(14,2),
    closed_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS equity_movement_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS owner_equity_movements_immo (
    id bigserial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    movement_kind_code text NOT NULL REFERENCES equity_movement_kinds_immo (code) ON DELETE RESTRICT,
    movement_on date NOT NULL,
    amount numeric(14,2) NOT NULL,
    payment_id bigint REFERENCES payments_immo (id) ON DELETE RESTRICT,
    bank_transaction_id integer,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS expected_cash_items_immo (
    id bigserial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    flow_code text NOT NULL,
    expected_on date NOT NULL,
    amount numeric(14,2) NOT NULL,
    certainty_code text NOT NULL DEFAULT 'probable',
    category_code text REFERENCES pl_categories_immo (code) ON DELETE RESTRICT,
    converted_payment_id bigint REFERENCES payments_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS supplier_statements_immo (
    id serial PRIMARY KEY,
    supply_contract_id integer NOT NULL REFERENCES supply_contracts_immo (contract_id) ON DELETE RESTRICT,
    period_from date NOT NULL,
    period_to date NOT NULL,
    invoice_date date,
    consumption numeric(14,4),
    amount_due numeric(14,2),
    prepayments_made numeric(14,2),
    balance numeric(14,2),
    cost_item_id integer REFERENCES cost_items_immo (id) ON DELETE RESTRICT,
    ap_id integer,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    new_prepayment_amount numeric(14,2),
    objection_until date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS budgets_immo (
    id serial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    year integer NOT NULL,
    status_code text NOT NULL DEFAULT 'draft',
    approved_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS budget_lines_immo (
    id bigserial PRIMARY KEY,
    budget_id integer NOT NULL REFERENCES budgets_immo (id) ON DELETE CASCADE,
    pl_category_code text NOT NULL REFERENCES pl_categories_immo (code) ON DELETE RESTRICT,
    month integer NOT NULL,
    amount numeric(14,2) NOT NULL,
    CONSTRAINT chk_budget_lines_immo_month CHECK (month BETWEEN 1 AND 12)
);
