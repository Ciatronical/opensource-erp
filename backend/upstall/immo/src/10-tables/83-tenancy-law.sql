-- Bereich 83-tenancy-law: Vermietung und Recht (Bewerber, Bewohner, Anträge, Abmahnung, Einwendungen, Fremdabrechnung) (23 Tabellen)

CREATE TABLE IF NOT EXISTS applicant_check_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_permitted_before_selection boolean DEFAULT false,
    keep_result_only boolean DEFAULT true,
    retention_days integer,
    legal_note text
);

CREATE TABLE IF NOT EXISTS decline_reasons_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS applicant_persons_immo (
    id serial PRIMARY KEY,
    applicant_id integer NOT NULL REFERENCES applicants_immo (id) ON DELETE CASCADE,
    role_type_code text NOT NULL REFERENCES role_types_immo (code) ON DELETE RESTRICT,
    name text,
    birth_year integer,
    relation_text text,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_applicant_persons_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS applicant_checks_immo (
    id serial PRIMARY KEY,
    applicant_id integer NOT NULL REFERENCES applicants_immo (id) ON DELETE CASCADE,
    applicant_person_id integer REFERENCES applicant_persons_immo (id) ON DELETE RESTRICT,
    applicant_check_type_code text NOT NULL REFERENCES applicant_check_types_immo (code) ON DELETE RESTRICT,
    requested_on date,
    received_on date,
    result_code text,
    consent_ref text,
    consent_given_on date,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    delete_after date,
    deleted_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS viewing_attendees_immo (
    id serial PRIMARY KEY,
    viewing_id integer NOT NULL REFERENCES viewings_immo (id) ON DELETE CASCADE,
    applicant_id integer NOT NULL REFERENCES applicants_immo (id) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'invited' REFERENCES viewing_statuses_immo (code) ON DELETE RESTRICT,
    attended boolean,
    feedback text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT uq_viewing_attendees_immo UNIQUE (viewing_id, applicant_id)
);

CREATE TABLE IF NOT EXISTS rent_price_findings_immo (
    id serial PRIMARY KEY,
    unit_id integer NOT NULL REFERENCES units_immo (id) ON DELETE RESTRICT,
    listing_id integer REFERENCES listings_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    reference_date date NOT NULL,
    comparative_rent_id integer REFERENCES comparative_rents_immo (id) ON DELETE RESTRICT,
    comparative_per_m2 numeric(12,4),
    span_from_per_m2 numeric(12,4),
    span_to_per_m2 numeric(12,4),
    adjustment_pct numeric(7,4),
    area_m2 numeric(12,2),
    rent_cap_applicable boolean,
    cap_pct numeric(7,4) DEFAULT 10,
    cap_max_per_m2 numeric(12,4),
    exemption_code text REFERENCES rent_cap_exemptions_immo (code) ON DELETE RESTRICT,
    previous_rent_net numeric(14,2),
    previous_rent_valid_from date,
    previous_rent_evidence_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    modernization_id integer REFERENCES modernizations_immo (id) ON DELETE RESTRICT,
    disclosure_text text,
    disclosure_sent_on date,
    disclosure_dispatch_id bigint REFERENCES dispatches_immo (id) ON DELETE RESTRICT,
    proposed_rent_net numeric(14,2),
    chosen_rent_net numeric(14,2),
    per_m2_chosen numeric(12,4),
    source_status_code text REFERENCES legal_statuses_immo (code) ON DELETE RESTRICT,
    compliance_run_id bigint REFERENCES compliance_runs_immo (id) ON DELETE RESTRICT,
    decided_by integer,
    decided_at timestamptz,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_rent_price_findings_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS occupant_relations_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS contract_occupants_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE RESTRICT,
    relation_code text REFERENCES occupant_relations_immo (code) ON DELETE RESTRICT,
    is_registration_required boolean DEFAULT true,
    moved_in_on date,
    moved_out_on date,
    counts_in_persons boolean DEFAULT true,
    registration_confirmed_on date,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_contract_occupants_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS registration_confirmations_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    occupant_id integer REFERENCES contract_occupants_immo (id) ON DELETE RESTRICT,
    issued_on date NOT NULL,
    delivered_on date,
    dispatch_id bigint REFERENCES dispatches_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    event_kind_code text,
    note_to_authority text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS request_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS request_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS tenant_requests_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    request_type_code text NOT NULL REFERENCES request_types_immo (code) ON DELETE RESTRICT,
    requested_by_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    subject_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    received_on date NOT NULL,
    description text,
    details jsonb,
    legal_basis text,
    decision_due_on date,
    status_code text NOT NULL DEFAULT 'received' REFERENCES request_statuses_immo (code) ON DELETE RESTRICT,
    decided_on date,
    decision_text text,
    conditions text,
    surcharge_item_id integer REFERENCES contract_items_immo (id) ON DELETE RESTRICT,
    security_deposit_id integer REFERENCES deposits_immo (id) ON DELETE RESTRICT,
    clause_id integer REFERENCES contract_clauses_immo (id) ON DELETE RESTRICT,
    related_contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    dispatch_id bigint REFERENCES dispatches_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_tenant_requests_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS entry_reasons_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    min_notice_hours integer
);

CREATE TABLE IF NOT EXISTS entry_visits_immo (
    id serial PRIMARY KEY,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    unit_id integer NOT NULL REFERENCES units_immo (id) ON DELETE RESTRICT,
    reason_code text NOT NULL REFERENCES entry_reasons_immo (code) ON DELETE RESTRICT,
    announced_on date,
    visit_at timestamptz,
    notice_hours integer,
    performed_by integer,
    access_granted boolean,
    result_text text,
    protocol_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    key_handout_id integer REFERENCES key_handouts_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS modernization_hardships_immo (
    id serial PRIMARY KEY,
    modernization_id integer NOT NULL REFERENCES modernizations_immo (id) ON DELETE RESTRICT,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    received_on date NOT NULL,
    reason_text text,
    status_code text NOT NULL REFERENCES hardship_statuses_immo (code) ON DELETE RESTRICT,
    decision_text text,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS incident_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS warning_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS incidents_immo (
    id serial PRIMARY KEY,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    incident_kind_code text NOT NULL REFERENCES incident_kinds_immo (code) ON DELETE RESTRICT,
    occurred_on date NOT NULL,
    occurred_from time,
    occurred_to time,
    description text,
    reporter_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    reporter_confidential boolean DEFAULT false,
    evidence_document_ids integer[],
    witness_text text,
    source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS warnings_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    warning_kind_code text NOT NULL REFERENCES warning_kinds_immo (code) ON DELETE RESTRICT,
    incident_ids integer[],
    facts_text text NOT NULL,
    demand_text text,
    cure_until date,
    termination_threatened boolean DEFAULT true,
    drafted_on date,
    dispatched_on date,
    received_on date,
    dispatch_id bigint REFERENCES dispatches_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    repeated_on date,
    followup_termination_id integer REFERENCES terminations_immo (id) ON DELETE RESTRICT,
    status_code text DEFAULT 'draft',
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS termination_needs_immo (
    id serial PRIMARY KEY,
    termination_id integer NOT NULL REFERENCES terminations_immo (id) ON DELETE CASCADE,
    need_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    relation_code text,
    need_reason text,
    alternative_checked_on date,
    alternative_unit_ids integer[],
    planned_use_from date,
    monitor_until date,
    actual_use_from date,
    actual_use_confirmed boolean,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS clause_effects_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS clause_templates_immo (
    id serial PRIMARY KEY,
    clause_type_code text NOT NULL REFERENCES clause_types_immo (code) ON DELETE RESTRICT,
    language text NOT NULL DEFAULT 'de',
    usage_class_code text REFERENCES usage_classes_immo (code) ON DELETE RESTRICT,
    title text NOT NULL,
    body text NOT NULL,
    is_individual_agreement boolean DEFAULT false,
    review_status_code text REFERENCES legal_statuses_immo (code) ON DELETE RESTRICT,
    reviewed_on date,
    source_ref text,
    region_code text REFERENCES regions_immo (code) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    is_system boolean DEFAULT false,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_clause_templates_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS clause_rules_immo (
    id serial PRIMARY KEY,
    code text NOT NULL,
    clause_type_code text NOT NULL REFERENCES clause_types_immo (code) ON DELETE RESTRICT,
    condition jsonb NOT NULL,
    effect_code text NOT NULL REFERENCES clause_effects_immo (code) ON DELETE RESTRICT,
    severity_code text REFERENCES compliance_severities_immo (code) ON DELETE RESTRICT,
    finding_text_key text NOT NULL,
    legal_basis text,
    case_ref text,
    source_status_code text REFERENCES legal_statuses_immo (code) ON DELETE RESTRICT,
    is_system boolean DEFAULT false,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_clause_rules_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);
