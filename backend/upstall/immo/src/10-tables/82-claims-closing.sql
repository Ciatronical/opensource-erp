-- Bereich 82-claims-closing: Forderungen und Verjährung, Verfahren, Periodenabschluss, Steuerjahr (26 Tabellen)

CREATE TABLE IF NOT EXISTS claim_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS claim_directions_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS receivable_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS limitation_rules_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    years integer,
    months integer,
    start_rule text,
    legal_ref text,
    source_status_code text REFERENCES source_statuses_immo (code) ON DELETE RESTRICT,
    verified_on date
);

CREATE TABLE IF NOT EXISTS claims_immo (
    id bigserial PRIMARY KEY,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    acquisition_id integer REFERENCES acquisitions_immo (id) ON DELETE RESTRICT,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    claim_type_code text NOT NULL REFERENCES claim_types_immo (code) ON DELETE RESTRICT,
    direction_code text NOT NULL DEFAULT 'receivable' REFERENCES claim_directions_immo (code) ON DELETE RESTRICT,
    amount numeric(14,2) NOT NULL,
    amount_paid numeric(14,2) NOT NULL DEFAULT 0,
    reason_text text,
    legal_basis text,
    arose_on date,
    asserted_on date,
    limitation_rule_code text REFERENCES limitation_rules_immo (code) ON DELETE RESTRICT,
    limitation_basis_on date,
    limitation_ends_on date,
    status_code text NOT NULL DEFAULT 'identified' REFERENCES receivable_statuses_immo (code) ON DELETE RESTRICT,
    handover_item_id integer REFERENCES handover_items_immo (id) ON DELETE RESTRICT,
    defect_id integer REFERENCES defects_immo (id) ON DELETE RESTRICT,
    proceeding_id integer,
    offset_deposit_transaction_id bigint REFERENCES deposit_transactions_immo (id) ON DELETE RESTRICT,
    charge_id bigint REFERENCES charges_immo (id) ON DELETE RESTRICT,
    evidence_document_ids integer[],
    dispute_text text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_claims_immo_anchor CHECK (num_nonnulls(contract_id, acquisition_id, party_id) >= 1)
);

CREATE TABLE IF NOT EXISTS proceeding_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS proceeding_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS proceeding_event_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS legal_proceedings_immo (
    id serial PRIMARY KEY,
    proceeding_type_code text NOT NULL REFERENCES proceeding_types_immo (code) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    termination_id integer REFERENCES terminations_immo (id) ON DELETE RESTRICT,
    rent_increase_id integer REFERENCES rent_increases_immo (id) ON DELETE RESTRICT,
    claim_id bigint REFERENCES claims_immo (id) ON DELETE RESTRICT,
    court_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    lawyer_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    opponent_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    file_no text,
    filed_on date,
    amount_in_dispute numeric(14,2),
    status_code text NOT NULL DEFAULT 'planned' REFERENCES proceeding_statuses_immo (code) ON DELETE RESTRICT,
    eviction_grace_until date,
    bailiff_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    enforcement_ordered_on date,
    eviction_on date,
    berlin_style boolean,
    outcome_text text,
    cost_estimate numeric(14,2),
    costs_awarded numeric(14,2),
    title_valid_from date,
    needs_professional_advice boolean DEFAULT true,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS legal_proceeding_events_immo (
    id bigserial PRIMARY KEY,
    proceeding_id integer NOT NULL REFERENCES legal_proceedings_immo (id) ON DELETE CASCADE,
    event_type_code text NOT NULL REFERENCES proceeding_event_types_immo (code) ON DELETE RESTRICT,
    event_on date NOT NULL,
    event_time time,
    description text,
    deadline_id integer REFERENCES deadlines_immo (id) ON DELETE SET NULL,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS write_off_reasons_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS charge_write_offs_immo (
    id bigserial PRIMARY KEY,
    charge_id bigint REFERENCES charges_immo (id) ON DELETE RESTRICT,
    claim_id bigint REFERENCES claims_immo (id) ON DELETE RESTRICT,
    payment_id bigint REFERENCES payments_immo (id) ON DELETE RESTRICT,
    amount numeric(14,2) NOT NULL,
    reason_code text NOT NULL REFERENCES write_off_reasons_immo (code) ON DELETE RESTRICT,
    written_off_on date NOT NULL,
    evidence_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    vat_corrected boolean DEFAULT false,
    vat_correction_amount numeric(14,2),
    tax_period date,
    reversed_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS legal_event_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS party_legal_events_immo (
    id serial PRIMARY KEY,
    party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE RESTRICT,
    event_type_code text NOT NULL REFERENCES legal_event_types_immo (code) ON DELETE RESTRICT,
    event_on date NOT NULL,
    ends_on date,
    court_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    file_no text,
    representative_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    scope_text text,
    claims_deadline date,
    dunning_blocked boolean DEFAULT false,
    evidence_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_party_legal_events_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS period_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS period_closing_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS period_closings_immo (
    id serial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    period_kind_code text NOT NULL REFERENCES period_kinds_immo (code) ON DELETE RESTRICT,
    period_from date NOT NULL,
    period_to date NOT NULL,
    status_code text NOT NULL DEFAULT 'open' REFERENCES period_closing_statuses_immo (code) ON DELETE RESTRICT,
    closed_on date,
    closed_by integer,
    closing_checklist jsonb,
    reconciliation jsonb,
    state_hash text,
    reopened_on date,
    reopen_reason text,
    reopened_by integer,
    tax_year_id integer,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT uq_period_closings_immo UNIQUE (owner_id, period_kind_code, period_from),
    CONSTRAINT chk_period_closings_immo_range CHECK (period_to >= period_from)
);

CREATE TABLE IF NOT EXISTS integrity_checks_immo (
    id bigserial PRIMARY KEY,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    integrity_check_code text NOT NULL,
    run_at timestamptz NOT NULL DEFAULT now(),
    result_code text NOT NULL,
    details jsonb,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS retention_hold_reasons_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS retention_holds_immo (
    id serial PRIMARY KEY,
    entity_type text NOT NULL REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    entity_id bigint NOT NULL,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    reason_code text NOT NULL REFERENCES retention_hold_reasons_immo (code) ON DELETE RESTRICT,
    hold_from date NOT NULL DEFAULT CURRENT_DATE,
    hold_until date,
    released_on date,
    released_by integer,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS tax_year_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS tax_years_immo (
    id serial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    tax_year integer NOT NULL,
    form_group_code text NOT NULL REFERENCES tax_form_groups_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'open' REFERENCES tax_year_statuses_immo (code) ON DELETE RESTRICT,
    version_no integer NOT NULL DEFAULT 1,
    supersedes_id integer REFERENCES tax_years_immo (id) ON DELETE RESTRICT,
    state_hash text,
    due_on date,
    filed_on date,
    tax_advisor_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    process_id bigint REFERENCES processes_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT uq_tax_years_immo UNIQUE (owner_id, tax_year, form_group_code, version_no)
);

CREATE TABLE IF NOT EXISTS tax_form_runs_immo (
    id serial PRIMARY KEY,
    tax_year_id integer NOT NULL REFERENCES tax_years_immo (id) ON DELETE CASCADE,
    run_at timestamptz NOT NULL DEFAULT now(),
    form_year integer,
    state_hash text,
    status_code text NOT NULL DEFAULT 'draft',
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    legal_param_snapshot jsonb,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS tax_form_results_immo (
    id bigserial PRIMARY KEY,
    run_id integer NOT NULL REFERENCES tax_form_runs_immo (id) ON DELETE CASCADE,
    line_id integer NOT NULL REFERENCES tax_form_lines_immo (id) ON DELETE RESTRICT,
    amount numeric(14,2) NOT NULL,
    derived_from jsonb,
    CONSTRAINT uq_tax_form_results_immo UNIQUE (run_id, line_id)
);

CREATE TABLE IF NOT EXISTS tax_notice_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS tax_notices_immo (
    id serial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    tax_year_id integer REFERENCES tax_years_immo (id) ON DELETE RESTRICT,
    notice_kind_code text NOT NULL REFERENCES tax_notice_kinds_immo (code) ON DELETE RESTRICT,
    file_ref text,
    received_on date,
    assessed_on date,
    amount_assessed numeric(14,2),
    amount_expected numeric(14,2),
    deviation numeric(14,2),
    objection_until date,
    objection_filed_on date,
    status_code text NOT NULL DEFAULT 'received',
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    ai_extraction_id bigint REFERENCES ai_extractions_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);
