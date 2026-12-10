-- Bereich 87-disposal-platform: Verkauf, Verwaltung, Plattform (Verkaufsprojekt, Datenraum, Vollmacht, Export, Inventar) (40 Tabellen)

CREATE TABLE IF NOT EXISTS disposal_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS disposal_reasons_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS disposal_projects_immo (
    id serial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    title text NOT NULL,
    status_code text NOT NULL DEFAULT 'considering' REFERENCES disposal_statuses_immo (code) ON DELETE RESTRICT,
    reason_code text REFERENCES disposal_reasons_immo (code) ON DELETE RESTRICT,
    target_price numeric(14,2),
    minimum_price numeric(14,2),
    broker_agreement_id integer,
    acquisition_id integer REFERENCES acquisitions_immo (id) ON DELETE RESTRICT,
    planned_handover_on date,
    decision_on date,
    decision_snapshot jsonb,
    mgmt_handover_planned boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS disposal_objects_immo (
    disposal_id integer NOT NULL REFERENCES disposal_projects_immo (id) ON DELETE CASCADE,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    CONSTRAINT chk_disposal_objects_immo_anchor CHECK (num_nonnulls(plot_id, building_id, unit_id) = 1)
);

CREATE TABLE IF NOT EXISTS disposal_prospects_immo (
    id serial PRIMARY KEY,
    disposal_id integer NOT NULL REFERENCES disposal_projects_immo (id) ON DELETE CASCADE,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    source_text text,
    status_code text NOT NULL DEFAULT 'inquiry',
    nda_signed_on date,
    financing_proof_on date,
    viewing_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS disposal_offers_immo (
    id serial PRIMARY KEY,
    disposal_id integer NOT NULL REFERENCES disposal_projects_immo (id) ON DELETE CASCADE,
    prospect_id integer REFERENCES disposal_prospects_immo (id) ON DELETE RESTRICT,
    offered_on date NOT NULL,
    amount numeric(14,2) NOT NULL,
    conditions text,
    valid_until date,
    status_code text NOT NULL DEFAULT 'open',
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS broker_agreements_immo (
    id serial PRIMARY KEY,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    disposal_id integer REFERENCES disposal_projects_immo (id) ON DELETE RESTRICT,
    prospect_id integer REFERENCES prospects_immo (id) ON DELETE RESTRICT,
    broker_party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE RESTRICT,
    form_text text,
    commission_pct numeric(7,4),
    commission_borne_by_code text,
    exclusive boolean DEFAULT false,
    signed_on date,
    term_until date,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_broker_agreements_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS preemption_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS preemption_cases_immo (
    id serial PRIMARY KEY,
    acquisition_id integer NOT NULL REFERENCES acquisitions_immo (id) ON DELETE CASCADE,
    kind_code text NOT NULL REFERENCES preemption_kinds_immo (code) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    holder_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    notified_on date,
    notice_dispatch_id bigint REFERENCES dispatches_immo (id) ON DELETE RESTRICT,
    exercise_until date,
    exercised_on date,
    waived_on date,
    status_code text NOT NULL DEFAULT 'open',
    deadline_id integer REFERENCES deadlines_immo (id) ON DELETE SET NULL,
    protection_period_until date,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS division_declarations_immo (
    id serial PRIMARY KEY,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    declared_on date,
    notary_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    certificate_of_separation_on date,
    units_count integer,
    mea_total integer,
    land_register_sheet_id integer REFERENCES land_register_sheets_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    community_order_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_division_declarations_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS reinvestment_reserves_immo (
    id serial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    disposal_id integer REFERENCES disposal_projects_immo (id) ON DELETE RESTRICT,
    acquisition_id integer REFERENCES acquisitions_immo (id) ON DELETE RESTRICT,
    amount numeric(14,2) NOT NULL,
    formed_on date NOT NULL,
    reinvest_until date,
    dissolved_on date,
    reinvested_in_acquisition_id integer REFERENCES acquisitions_immo (id) ON DELETE RESTRICT,
    profit_increase numeric(14,2),
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS data_room_item_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS data_rooms_immo (
    id serial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    title text NOT NULL,
    purpose_code text NOT NULL,
    prospect_id integer REFERENCES prospects_immo (id) ON DELETE RESTRICT,
    disposal_id integer REFERENCES disposal_projects_immo (id) ON DELETE RESTRICT,
    valid_until date NOT NULL,
    watermark boolean DEFAULT true,
    nda_required boolean DEFAULT true,
    pseudonymize_tenants boolean DEFAULT true,
    token_hash text,
    revoked_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS data_room_items_immo (
    id serial PRIMARY KEY,
    data_room_id integer NOT NULL REFERENCES data_rooms_immo (id) ON DELETE CASCADE,
    document_id integer NOT NULL REFERENCES documents_immo (id) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'draft' REFERENCES data_room_item_statuses_immo (code) ON DELETE RESTRICT,
    sort integer DEFAULT 0,
    released_on date,
    redaction_note text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS loan_condition_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS loan_conditions_immo (
    id serial PRIMARY KEY,
    loan_id integer NOT NULL REFERENCES loans_immo (contract_id) ON DELETE RESTRICT,
    kind_code text NOT NULL REFERENCES loan_condition_kinds_immo (code) ON DELETE RESTRICT,
    description text,
    due_on date,
    interval_months integer,
    covenant_metric text,
    covenant_threshold numeric(14,4),
    status_code text NOT NULL DEFAULT 'open',
    fulfilled_on date,
    deadline_id integer REFERENCES deadlines_immo (id) ON DELETE SET NULL,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_loan_conditions_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS loan_prepayment_estimates_immo (
    id serial PRIMARY KEY,
    loan_id integer NOT NULL REFERENCES loans_immo (contract_id) ON DELETE RESTRICT,
    estimated_on date NOT NULL,
    repay_on date NOT NULL,
    method_code text,
    amount numeric(14,2),
    interest_used_pct numeric(7,4),
    interest_source text,
    is_binding boolean DEFAULT false,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS authorization_scopes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS authorizations_immo (
    id serial PRIMARY KEY,
    grantor_party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE RESTRICT,
    holder_party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE RESTRICT,
    scope_code text NOT NULL REFERENCES authorization_scopes_immo (code) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    amount_limit numeric(14,2),
    survives_death boolean DEFAULT false,
    revoked_on date,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_authorizations_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS qualification_proof_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS qualification_proofs_immo (
    id serial PRIMARY KEY,
    party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE RESTRICT,
    proof_kind_code text NOT NULL REFERENCES qualification_proof_kinds_immo (code) ON DELETE RESTRICT,
    issuer text,
    file_ref text,
    coverage_amount numeric(14,2),
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_qualification_proofs_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS management_transfer_directions_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS management_transfers_immo (
    id serial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    direction_code text NOT NULL REFERENCES management_transfer_directions_immo (code) ON DELETE RESTRICT,
    effective_on date NOT NULL,
    counterparty_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'planned',
    process_id bigint REFERENCES processes_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS transfer_item_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS management_transfer_items_immo (
    id serial PRIMARY KEY,
    transfer_id integer NOT NULL REFERENCES management_transfers_immo (id) ON DELETE CASCADE,
    item_kind_code text NOT NULL REFERENCES transfer_item_kinds_immo (code) ON DELETE RESTRICT,
    received_on date,
    missing boolean DEFAULT false,
    clarification_id integer REFERENCES clarifications_immo (id) ON DELETE RESTRICT,
    export_package_id integer,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS export_purposes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS export_packages_immo (
    id serial PRIMARY KEY,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    purpose_code text NOT NULL REFERENCES export_purposes_immo (code) ON DELETE RESTRICT,
    scope_text text,
    period_from date,
    period_to date,
    format_code text,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    sha256 text,
    recipient_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    requested_by integer,
    expires_on date,
    status_code text NOT NULL DEFAULT 'requested',
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS offboarding_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS tenant_offboardings_immo (
    id serial PRIMARY KEY,
    status_code text NOT NULL DEFAULT 'announced' REFERENCES offboarding_statuses_immo (code) ON DELETE RESTRICT,
    announced_on date NOT NULL,
    export_package_id integer REFERENCES export_packages_immo (id) ON DELETE RESTRICT,
    frozen_on date,
    retention_until date,
    deletion_planned_on date,
    deletion_protocol_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    reason_text text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS external_statement_bases_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS external_statements_immo (
    id serial PRIMARY KEY,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    provider_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    period_from date NOT NULL,
    period_to date NOT NULL,
    basis_code text REFERENCES external_statement_bases_immo (code) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    ai_extraction_id bigint REFERENCES ai_extractions_immo (id) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'received',
    confirmed_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS external_statement_lines_immo (
    id bigserial PRIMARY KEY,
    statement_id integer NOT NULL REFERENCES external_statements_immo (id) ON DELETE CASCADE,
    line_text text NOT NULL,
    amount numeric(14,2) NOT NULL,
    cost_type_code text REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    recoverable boolean,
    allocation_key_text text,
    cost_item_id integer REFERENCES cost_items_immo (id) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS statement_mapping_rules_immo (
    id serial PRIMARY KEY,
    provider_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    pattern text NOT NULL,
    cost_type_code text NOT NULL REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    recoverable boolean,
    learned boolean DEFAULT false,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_statement_mapping_rules_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS inventory_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS inventories_immo (
    id serial PRIMARY KEY,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    as_of date NOT NULL,
    kind_code text NOT NULL REFERENCES inventory_kinds_immo (code) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS inventory_items_immo (
    id serial PRIMARY KEY,
    inventory_id integer NOT NULL REFERENCES inventories_immo (id) ON DELETE CASCADE,
    designation text NOT NULL,
    quantity numeric(10,2) DEFAULT 1,
    condition_code text REFERENCES element_conditions_immo (code) ON DELETE RESTRICT,
    book_value numeric(14,2),
    replacement_value numeric(14,2),
    photo_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    asset_id integer REFERENCES assets_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS import_reconciliations_immo (
    id serial PRIMARY KEY,
    batch_id integer NOT NULL REFERENCES import_batches_immo (id) ON DELETE CASCADE,
    metric_code text NOT NULL,
    source_value numeric(18,4),
    system_value numeric(18,4),
    difference numeric(18,4),
    confirmed_by integer,
    confirmed_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS owner_result_basis_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS owner_result_shares_immo (
    id serial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE RESTRICT,
    share_pct numeric(9,6) NOT NULL,
    basis_code text NOT NULL REFERENCES owner_result_basis_immo (code) ON DELETE RESTRICT,
    note_special text,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_owner_result_shares_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS owner_special_items_immo (
    id serial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE RESTRICT,
    tax_year integer NOT NULL,
    kind_code text NOT NULL,
    amount numeric(14,2) NOT NULL,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);
