-- Bereich 70-platform: Plattform (34 Tabellen)

CREATE TABLE IF NOT EXISTS permission_actions_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    area text,
    is_sensitive boolean DEFAULT false,
    description text
);

CREATE TABLE IF NOT EXISTS retention_events_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    uses_year_end boolean DEFAULT false,
    description text
);

CREATE TABLE IF NOT EXISTS retention_actions_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    irreversible boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS number_reset_modes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    period_code text,
    per_owner boolean DEFAULT false,
    per_building boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS notice_scopes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    requires_acknowledgement boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS import_target_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    target_function text,
    field_defs jsonb,
    key_fields text
);

CREATE TABLE IF NOT EXISTS import_formats_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_tabular boolean DEFAULT true,
    needs_ai boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS import_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    applies_to text,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS erasure_request_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS erasure_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS audit_actions_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS wizard_modes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS legal_params_immo (
    id serial PRIMARY KEY,
    param_type_code text NOT NULL REFERENCES legal_param_types_immo (code) ON DELETE RESTRICT,
    region_code text NOT NULL DEFAULT 'DE' REFERENCES regions_immo (code) ON DELETE RESTRICT,
    param_key text NOT NULL DEFAULT '',
    value_numeric numeric(18,6),
    value_text text,
    value_bool boolean,
    value_date date,
    value_json jsonb,
    valid_from date NOT NULL,
    valid_to date,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    override_reason text,
    legal_ref text,
    source_name text,
    source_url text,
    verified_on date,
    status_code text NOT NULL DEFAULT 'to_verify' REFERENCES source_statuses_immo (code) ON DELETE RESTRICT,
    is_system boolean DEFAULT false,
    seed_revision integer DEFAULT 0,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_legal_params_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_legal_params_immo_value CHECK (num_nonnulls(value_numeric, value_text, value_bool, value_date, value_json) >= 1)
);

CREATE TABLE IF NOT EXISTS setting_definitions_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    group_code text,
    data_type_code text NOT NULL REFERENCES param_data_types_immo (code) ON DELETE RESTRICT,
    default_value text,
    allowed_values jsonb,
    allowed_value_labels jsonb,
    allow_owner_scope boolean DEFAULT false,
    allow_building_scope boolean DEFAULT false,
    is_secret boolean DEFAULT false,
    is_legal_relevant boolean DEFAULT false,
    is_optional boolean NOT NULL DEFAULT false,
    description text,
    seed_revision integer DEFAULT 1
);

CREATE TABLE IF NOT EXISTS settings_immo (
    id serial PRIMARY KEY,
    setting_code text NOT NULL REFERENCES setting_definitions_immo (code) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    value_text text,
    value_json jsonb,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    reason text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_settings_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_settings_immo_scope CHECK (num_nonnulls(owner_id, building_id) <= 1)
);

CREATE TABLE IF NOT EXISTS role_permissions_immo (
    id serial PRIMARY KEY,
    role_code text NOT NULL REFERENCES module_roles_immo (code) ON DELETE CASCADE,
    action_code text NOT NULL REFERENCES permission_actions_immo (code) ON DELETE RESTRICT,
    is_system boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS user_scopes_immo (
    id serial PRIMARY KEY,
    employee_id integer NOT NULL,
    role_code text NOT NULL REFERENCES module_roles_immo (code) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_user_scopes_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_user_scopes_immo_scope CHECK (num_nonnulls(owner_id, plot_id, building_id) <= 1)
);

CREATE TABLE IF NOT EXISTS retention_rules_immo (
    id serial PRIMARY KEY,
    code text NOT NULL,
    name text NOT NULL,
    description text,
    entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    document_type_code text REFERENCES document_types_immo (code) ON DELETE RESTRICT,
    retention_months integer,
    start_event_code text NOT NULL REFERENCES retention_events_immo (code) ON DELETE RESTRICT,
    action_code text NOT NULL DEFAULT 'review' REFERENCES retention_actions_immo (code) ON DELETE RESTRICT,
    contains_personal_data boolean DEFAULT true,
    legal_ref text,
    legal_ref_url text,
    priority integer DEFAULT 100,
    valid_from date NOT NULL,
    valid_to date,
    source_name text,
    verified_on date,
    status_code text NOT NULL DEFAULT 'to_verify' REFERENCES source_statuses_immo (code) ON DELETE RESTRICT,
    is_system boolean DEFAULT false,
    seed_revision integer DEFAULT 0,
    active boolean DEFAULT true,
    sort integer DEFAULT 0,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_retention_rules_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS erasure_requests_immo (
    id serial PRIMARY KEY,
    party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE RESTRICT,
    request_type_code text NOT NULL REFERENCES erasure_request_types_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'received' REFERENCES erasure_statuses_immo (code) ON DELETE RESTRICT,
    received_on date NOT NULL DEFAULT CURRENT_DATE,
    due_on date,
    requester_name text,
    channel text,
    identity_verified_on date,
    identity_verified_by integer,
    decided_on date,
    decided_by integer,
    decision_reason text,
    scope jsonb,
    result jsonb,
    export_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    executed_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS erasure_request_items_immo (
    id bigserial PRIMARY KEY,
    request_id integer NOT NULL REFERENCES erasure_requests_immo (id) ON DELETE CASCADE,
    table_name text NOT NULL,
    record_id bigint,
    record_key text,
    action_code text NOT NULL REFERENCES retention_actions_immo (code) ON DELETE RESTRICT,
    retention_rule_id integer REFERENCES retention_rules_immo (id) ON DELETE SET NULL,
    blocked_until date,
    performed_at timestamptz,
    performed_by integer,
    result_note text,
    created_at timestamptz DEFAULT now()
);

CREATE TABLE IF NOT EXISTS audit_tables_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    key_column text DEFAULT 'id',
    log_insert boolean DEFAULT true,
    log_update boolean DEFAULT true,
    log_delete boolean DEFAULT true,
    ignore_columns text[],
    store_full_row boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS audit_logs_immo (
    id bigserial PRIMARY KEY,
    occurred_at timestamptz NOT NULL DEFAULT now(),
    table_name text NOT NULL,
    entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    record_id bigint,
    record_key text,
    action_code text NOT NULL REFERENCES audit_actions_immo (code) ON DELETE RESTRICT,
    changed_columns text[],
    old_data jsonb,
    new_data jsonb,
    employee_id integer,
    origin text,
    reason text,
    transaction_id bigint,
    request_id text,
    client_ip text
);

CREATE TABLE IF NOT EXISTS number_ranges_immo (
    id serial PRIMARY KEY,
    code text NOT NULL,
    name text NOT NULL,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    pattern text NOT NULL,
    start_value bigint DEFAULT 1,
    step integer DEFAULT 1,
    reset_mode_code text NOT NULL DEFAULT 'yearly' REFERENCES number_reset_modes_immo (code) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    is_system boolean DEFAULT false,
    active boolean DEFAULT true,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_number_ranges_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS number_counters_immo (
    id serial PRIMARY KEY,
    range_id integer NOT NULL REFERENCES number_ranges_immo (id) ON DELETE RESTRICT,
    counter_key text NOT NULL DEFAULT '',
    last_value bigint NOT NULL DEFAULT 0,
    updated_at timestamptz DEFAULT now()
);

CREATE TABLE IF NOT EXISTS issued_numbers_immo (
    id bigserial PRIMARY KEY,
    range_id integer NOT NULL REFERENCES number_ranges_immo (id) ON DELETE RESTRICT,
    range_code text NOT NULL,
    counter_key text NOT NULL DEFAULT '',
    sequence_value bigint NOT NULL,
    formatted text NOT NULL,
    entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    entity_id bigint,
    issued_at timestamptz DEFAULT now(),
    issued_by integer,
    is_void boolean DEFAULT false,
    void_reason text,
    voided_at timestamptz
);

CREATE TABLE IF NOT EXISTS import_mappings_immo (
    id serial PRIMARY KEY,
    code text NOT NULL,
    name text NOT NULL,
    target_kind_code text NOT NULL REFERENCES import_target_kinds_immo (code) ON DELETE RESTRICT,
    format_code text NOT NULL REFERENCES import_formats_immo (code) ON DELETE RESTRICT,
    mapping jsonb NOT NULL,
    options jsonb,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    is_system boolean DEFAULT false,
    seed_revision integer DEFAULT 0,
    active boolean DEFAULT true,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS import_batches_immo (
    id serial PRIMARY KEY,
    target_kind_code text NOT NULL REFERENCES import_target_kinds_immo (code) ON DELETE RESTRICT,
    format_code text NOT NULL REFERENCES import_formats_immo (code) ON DELETE RESTRICT,
    mapping_id integer REFERENCES import_mappings_immo (id) ON DELETE SET NULL,
    status_code text NOT NULL DEFAULT 'uploaded' REFERENCES import_statuses_immo (code) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    source_filename text,
    file_hash text,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    ai_extraction_id bigint REFERENCES ai_extractions_immo (id) ON DELETE SET NULL,
    idempotency_key text,
    row_count integer DEFAULT 0,
    valid_count integer DEFAULT 0,
    warning_count integer DEFAULT 0,
    error_count integer DEFAULT 0,
    applied_count integer DEFAULT 0,
    skipped_count integer DEFAULT 0,
    options jsonb,
    summary jsonb,
    uploaded_at timestamptz DEFAULT now(),
    uploaded_by integer,
    validated_at timestamptz,
    applied_at timestamptz,
    applied_by integer,
    rolled_back_at timestamptz,
    rolled_back_by integer,
    is_demo boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS import_rows_immo (
    id bigserial PRIMARY KEY,
    batch_id integer NOT NULL REFERENCES import_batches_immo (id) ON DELETE CASCADE,
    row_no integer NOT NULL,
    status_code text NOT NULL DEFAULT 'row_pending' REFERENCES import_statuses_immo (code) ON DELETE RESTRICT,
    raw_data jsonb,
    mapped_data jsonb,
    messages jsonb,
    natural_key text,
    planned_action text,
    target_table text,
    target_id bigint,
    was_created boolean DEFAULT false,
    created_at timestamptz DEFAULT now()
);

CREATE TABLE IF NOT EXISTS setup_templates_immo (
    id serial PRIMARY KEY,
    code text NOT NULL,
    name text NOT NULL,
    description text,
    mode_code text NOT NULL DEFAULT 'create_building' REFERENCES wizard_modes_immo (code) ON DELETE RESTRICT,
    change_type_code text REFERENCES structure_change_types_immo (code) ON DELETE RESTRICT,
    building_type_code text REFERENCES building_types_immo (code) ON DELETE RESTRICT,
    country text DEFAULT 'DE',
    format_version integer NOT NULL DEFAULT 1,
    definition jsonb NOT NULL,
    tags text,
    version integer DEFAULT 1,
    is_system boolean DEFAULT false,
    seed_revision integer DEFAULT 0,
    active boolean DEFAULT true,
    sort integer DEFAULT 0,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS setup_draft_details_immo (
    draft_id integer PRIMARY KEY REFERENCES setup_drafts_immo (id) ON DELETE CASCADE,
    mode_code text NOT NULL DEFAULT 'create_building' REFERENCES wizard_modes_immo (code) ON DELETE RESTRICT,
    change_type_code text REFERENCES structure_change_types_immo (code) ON DELETE RESTRICT,
    template_id integer REFERENCES setup_templates_immo (id) ON DELETE SET NULL,
    template_code text,
    employee_id integer,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    effective_from date,
    revision integer NOT NULL DEFAULT 1,
    source_document_ids integer[],
    import_batch_id integer REFERENCES import_batches_immo (id) ON DELETE SET NULL,
    expires_at timestamptz,
    is_demo boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS legal_notices_immo (
    id serial PRIMARY KEY,
    code text NOT NULL,
    version integer NOT NULL DEFAULT 1,
    scope_code text NOT NULL REFERENCES notice_scopes_immo (code) ON DELETE RESTRICT,
    letter_type_code text,
    language text NOT NULL DEFAULT 'de',
    country text DEFAULT 'DE',
    title text,
    body_text text NOT NULL,
    requires_acknowledgement boolean DEFAULT false,
    valid_from date NOT NULL,
    valid_to date,
    source_name text,
    verified_on date,
    status_code text NOT NULL DEFAULT 'to_verify' REFERENCES source_statuses_immo (code) ON DELETE RESTRICT,
    is_system boolean DEFAULT false,
    seed_revision integer DEFAULT 0,
    active boolean DEFAULT true,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_legal_notices_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS notice_acknowledgements_immo (
    id bigserial PRIMARY KEY,
    notice_id integer NOT NULL REFERENCES legal_notices_immo (id) ON DELETE RESTRICT,
    employee_id integer,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    acknowledged_at timestamptz NOT NULL DEFAULT now(),
    client_ip text,
    note text
);

CREATE TABLE IF NOT EXISTS demo_runs_immo (
    id serial PRIMARY KEY,
    scenario_code text NOT NULL DEFAULT 'standard',
    owner_id integer REFERENCES owners_immo (id) ON DELETE SET NULL,
    counts jsonb,
    removed_at timestamptz,
    removed_by integer,
    remove_result jsonb,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS api_functions_immo (
    function_name text PRIMARY KEY,
    name text,
    min_role_code text REFERENCES module_roles_immo (code) ON DELETE RESTRICT,
    writes boolean DEFAULT false,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    note text
);
