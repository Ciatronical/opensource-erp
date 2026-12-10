-- Bereich 86-tax-authorities: Steuer, Behörden, Datenschutz (Umsatzsteuer-Option, E-Rechnung, Einwilligungen, Rechtsstand) (17 Tabellen)

CREATE TABLE IF NOT EXISTS vat_options_immo (
    id serial PRIMARY KEY,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    option_declared_on date,
    tenant_is_entrepreneur_proof_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    notarial_form_ok boolean DEFAULT false,
    revoked_on date,
    bound_until date,
    legal_basis text DEFAULT '§ 9 UStG',
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_vat_options_immo_anchor CHECK (num_nonnulls(unit_id, contract_id) >= 1),
    CONSTRAINT chk_vat_options_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS input_tax_adjustment_objects_immo (
    id serial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    capex_id integer REFERENCES capital_expenditures_immo (id) ON DELETE RESTRICT,
    first_use_on date NOT NULL,
    correction_period_years integer NOT NULL DEFAULT 10,
    input_tax_total numeric(14,2) NOT NULL,
    use_ratio_at_start_pct numeric(7,4),
    bagatelle_applies boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS input_tax_adjustment_years_immo (
    id serial PRIMARY KEY,
    object_id integer NOT NULL REFERENCES input_tax_adjustment_objects_immo (id) ON DELETE CASCADE,
    year integer NOT NULL,
    use_ratio_pct numeric(7,4) NOT NULL,
    correction_amount numeric(14,2),
    booked_on date,
    note_reason text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT uq_input_tax_adjustment_years_immo UNIQUE (object_id, year)
);

CREATE TABLE IF NOT EXISTS input_tax_allocations_immo (
    id serial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    tax_year integer NOT NULL,
    cost_item_id integer REFERENCES cost_items_immo (id) ON DELETE RESTRICT,
    ap_id integer,
    method_code text NOT NULL,
    taxable_share_pct numeric(7,4),
    deductible_amount numeric(14,2),
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS authority_case_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS authority_cases_immo (
    id serial PRIMARY KEY,
    kind_code text NOT NULL REFERENCES authority_case_kinds_immo (code) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    authority_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    file_ref text,
    received_on date,
    due_on date,
    status_code text NOT NULL DEFAULT 'open',
    decision_on date,
    amount numeric(14,2),
    remedy_until date,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    ai_extraction_id bigint REFERENCES ai_extractions_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS einvoice_profiles_immo (
    id serial PRIMARY KEY,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    format_code text NOT NULL,
    version text,
    leitweg_id text,
    issue_from date,
    active boolean DEFAULT true,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_einvoice_profiles_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS einvoices_immo (
    id bigserial PRIMARY KEY,
    direction_code text NOT NULL,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    profile_id integer REFERENCES einvoice_profiles_immo (id) ON DELETE RESTRICT,
    charge_id bigint REFERENCES charges_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    ap_id integer,
    invoice_no text,
    issued_on date,
    format_code text,
    hash text,
    sent_on date,
    received_on date,
    dispatch_id bigint REFERENCES dispatches_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    validation_result jsonb,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS withholding_certificates_immo (
    id serial PRIMARY KEY,
    vendor_id integer,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    kind_code text NOT NULL,
    valid_from date NOT NULL,
    valid_to date,
    certificate_no text,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    verified_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS construction_tax_deductions_immo (
    id serial PRIMARY KEY,
    work_order_id integer REFERENCES work_orders_immo (id) ON DELETE RESTRICT,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    service_amount numeric(14,2) NOT NULL,
    deduction_pct numeric(7,4) DEFAULT 15,
    deducted_amount numeric(14,2),
    certificate_id integer REFERENCES withholding_certificates_immo (id) ON DELETE RESTRICT,
    reported_on date,
    paid_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS consent_purposes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS party_consents_immo (
    id serial PRIMARY KEY,
    party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE RESTRICT,
    purpose_code text NOT NULL REFERENCES consent_purposes_immo (code) ON DELETE RESTRICT,
    given_on date NOT NULL,
    revoked_on date,
    evidence_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    text_version text,
    channel_code text REFERENCES dispatch_channels_immo (code) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS processing_activities_immo (
    id serial PRIMARY KEY,
    name text NOT NULL,
    purpose text NOT NULL,
    legal_basis text NOT NULL,
    data_categories text,
    data_subjects text,
    recipients text,
    third_country boolean DEFAULT false,
    retention_text text,
    tom_text text,
    is_system boolean DEFAULT false,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_processing_activities_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS processors_immo (
    id serial PRIMARY KEY,
    name text NOT NULL,
    service text,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    avv_signed_on date,
    avv_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    third_country boolean DEFAULT false,
    safeguards text,
    valid_until date,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_processors_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS data_breaches_immo (
    id serial PRIMARY KEY,
    detected_at timestamptz NOT NULL,
    description text NOT NULL,
    data_categories text,
    persons_affected integer,
    risk_level_code text,
    authority_notified_at timestamptz,
    subjects_informed_on date,
    measures text,
    closed_on date,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS legal_update_batches_immo (
    id serial PRIMARY KEY,
    code text NOT NULL,
    version text NOT NULL,
    stand_on date NOT NULL,
    signature text,
    received_on date DEFAULT CURRENT_DATE,
    applied_at timestamptz,
    applied_by integer,
    status_code text NOT NULL DEFAULT 'received',
    changelog jsonb,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT uq_legal_update_batches_immo UNIQUE (code, version)
);

CREATE TABLE IF NOT EXISTS legal_update_changes_immo (
    id bigserial PRIMARY KEY,
    batch_id integer NOT NULL REFERENCES legal_update_batches_immo (id) ON DELETE CASCADE,
    table_name text NOT NULL,
    row_key text NOT NULL,
    change_kind text NOT NULL,
    old_value jsonb,
    new_value jsonb,
    decision_code text,
    decided_by integer,
    decided_at timestamptz,
    affected_count integer
);
