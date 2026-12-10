-- Bereich 40-documents-ai: Dokumente, KI, Fristen, Versand (44 Tabellen)

CREATE TABLE IF NOT EXISTS document_access_actions_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_ai_related boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS field_data_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    json_type text,
    sql_type text
);

CREATE TABLE IF NOT EXISTS write_modes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    creates_row boolean DEFAULT false,
    touches_history boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS field_decisions_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS apply_states_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS dismissal_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS reminder_horizons_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    days_from integer,
    days_to integer
);

CREATE TABLE IF NOT EXISTS clarification_origins_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS answer_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS clarification_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_open boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS follow_up_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS note_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS dispatch_event_codes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS clarification_topics_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    default_priority_code text REFERENCES priority_levels_immo (code) ON DELETE RESTRICT,
    blocks_finalize boolean DEFAULT false,
    default_answer_type_code text REFERENCES answer_types_immo (code) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS reminder_sources_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    provider_domain text,
    function_name text,
    entity_type_code text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    deadline_type_code text REFERENCES deadline_types_immo (code) ON DELETE RESTRICT,
    default_priority_code text REFERENCES priority_levels_immo (code) ON DELETE RESTRICT,
    enabled boolean DEFAULT true,
    params jsonb,
    note text
);

CREATE TABLE IF NOT EXISTS placeholder_catalog_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    group_name text,
    data_type_code text REFERENCES field_data_types_immo (code) ON DELETE RESTRICT,
    entity_type_code text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    source_path text,
    example text,
    is_required_default boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS document_type_levels_immo (
    id serial PRIMARY KEY,
    document_type_code text NOT NULL REFERENCES document_types_immo (code) ON DELETE CASCADE,
    entity_type_code text NOT NULL REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    is_required boolean DEFAULT false,
    required_when jsonb,
    sort integer DEFAULT 0,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS document_pages_immo (
    id bigserial PRIMARY KEY,
    document_id integer NOT NULL REFERENCES documents_immo (id) ON DELETE CASCADE,
    page_no integer NOT NULL,
    text_content text,
    text_source_code text REFERENCES text_sources_immo (code) ON DELETE RESTRICT,
    created_at timestamptz DEFAULT now()
);

CREATE TABLE IF NOT EXISTS document_links_immo (
    id bigserial PRIMARY KEY,
    document_id integer NOT NULL REFERENCES documents_immo (id) ON DELETE CASCADE,
    entity_type text NOT NULL REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    entity_id bigint NOT NULL,
    role_code text NOT NULL DEFAULT 'attachment' REFERENCES document_link_roles_immo (code) ON DELETE RESTRICT,
    page_from integer,
    page_to integer,
    sort integer DEFAULT 0,
    show_in_entity boolean DEFAULT true,
    source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_document_links_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_document_links_immo_pages CHECK (page_to IS NULL OR page_from IS NULL OR page_to >= page_from)
);

CREATE TABLE IF NOT EXISTS document_access_logs_immo (
    id bigserial PRIMARY KEY,
    document_id integer REFERENCES documents_immo (id) ON DELETE SET NULL,
    document_hash text,
    document_title text,
    action_code text NOT NULL REFERENCES document_access_actions_immo (code) ON DELETE RESTRICT,
    employee_id integer,
    result text,
    provider_code text REFERENCES ai_providers_immo (code) ON DELETE RESTRICT,
    ai_job_id bigint,
    consent_id integer,
    note text,
    created_at timestamptz DEFAULT now()
);

CREATE TABLE IF NOT EXISTS ai_model_prices_immo (
    id serial PRIMARY KEY,
    model text NOT NULL,
    input_per_mtok numeric(12,6),
    output_per_mtok numeric(12,6),
    cache_read_per_mtok numeric(12,6),
    cache_write_per_mtok numeric(12,6),
    currency text DEFAULT 'USD',
    source text,
    verified_on date,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_ai_model_prices_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS form_fields_immo (
    id serial PRIMARY KEY,
    form_id integer NOT NULL REFERENCES form_definitions_immo (id) ON DELETE CASCADE,
    field_key text NOT NULL,
    label text NOT NULL,
    label_key text,
    data_type_code text NOT NULL DEFAULT 'text' REFERENCES field_data_types_immo (code) ON DELETE RESTRICT,
    enum_catalog text,
    enum_values jsonb,
    measure_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    group_key text,
    is_repeating boolean DEFAULT false,
    ai_hint text,
    is_required boolean DEFAULT false,
    is_ai_fillable boolean DEFAULT true,
    is_legal_critical boolean DEFAULT false,
    target_table text,
    target_column text,
    target_filter jsonb,
    current_value_path text,
    validation jsonb,
    sort integer DEFAULT 0,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_form_fields_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS form_document_links_immo (
    id serial PRIMARY KEY,
    form_id integer NOT NULL REFERENCES form_definitions_immo (id) ON DELETE CASCADE,
    document_type_code text NOT NULL REFERENCES document_types_immo (code) ON DELETE RESTRICT,
    is_preferred boolean DEFAULT false,
    sort integer DEFAULT 0,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS document_type_fields_immo (
    id serial PRIMARY KEY,
    document_type_code text NOT NULL REFERENCES document_types_immo (code) ON DELETE CASCADE,
    field_key text NOT NULL,
    label text NOT NULL,
    label_key text,
    data_type_code text NOT NULL DEFAULT 'text' REFERENCES field_data_types_immo (code) ON DELETE RESTRICT,
    group_key text,
    is_repeating boolean DEFAULT false,
    enum_catalog text,
    enum_values jsonb,
    measure_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    ai_hint text,
    is_required boolean DEFAULT false,
    is_legal_critical boolean DEFAULT false,
    auto_accept_min_confidence numeric(5,4),
    target_table text,
    target_column text,
    target_filter jsonb,
    write_mode_code text NOT NULL DEFAULT 'suggest_only' REFERENCES write_modes_immo (code) ON DELETE RESTRICT,
    sort integer DEFAULT 0,
    source text,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_document_type_fields_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS ai_job_documents_immo (
    id bigserial PRIMARY KEY,
    job_id bigint NOT NULL REFERENCES ai_jobs_immo (id) ON DELETE CASCADE,
    document_id integer NOT NULL REFERENCES documents_immo (id) ON DELETE RESTRICT,
    sort integer DEFAULT 0,
    page_from integer,
    page_to integer
);

CREATE TABLE IF NOT EXISTS ai_extraction_proposals_immo (
    id bigserial PRIMARY KEY,
    extraction_id bigint NOT NULL REFERENCES ai_extractions_immo (id) ON DELETE CASCADE,
    proposal_key text NOT NULL,
    parent_proposal_id bigint REFERENCES ai_extraction_proposals_immo (id) ON DELETE CASCADE,
    entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    target_table text,
    write_mode_code text REFERENCES write_modes_immo (code) ON DELETE RESTRICT,
    existing_id bigint,
    match_confidence numeric(5,4),
    match_reason text,
    label text,
    decision_code text NOT NULL DEFAULT 'pending' REFERENCES field_decisions_immo (code) ON DELETE RESTRICT,
    resulting_id bigint,
    applied_at timestamptz,
    sort integer DEFAULT 0
);

CREATE TABLE IF NOT EXISTS ai_extraction_fields_immo (
    id bigserial PRIMARY KEY,
    extraction_id bigint NOT NULL REFERENCES ai_extractions_immo (id) ON DELETE CASCADE,
    proposal_id bigint REFERENCES ai_extraction_proposals_immo (id) ON DELETE CASCADE,
    type_field_id integer REFERENCES document_type_fields_immo (id) ON DELETE SET NULL,
    form_field_id integer REFERENCES form_fields_immo (id) ON DELETE SET NULL,
    field_key text NOT NULL,
    row_no integer NOT NULL DEFAULT 1,
    data_type_code text REFERENCES field_data_types_immo (code) ON DELETE RESTRICT,
    value_text text,
    value_json jsonb,
    raw_text text,
    raw_unit text,
    measure_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    confidence numeric(5,4),
    source_page integer,
    source_quote text,
    quote_verified boolean,
    current_value_text text,
    differs_from_current boolean,
    is_legal_critical boolean DEFAULT false,
    user_value text,
    decision_code text NOT NULL DEFAULT 'pending' REFERENCES field_decisions_immo (code) ON DELETE RESTRICT,
    decided_by integer,
    decided_at timestamptz,
    target_table text,
    target_column text,
    target_id bigint,
    apply_state_code text NOT NULL DEFAULT 'none' REFERENCES apply_states_immo (code) ON DELETE RESTRICT,
    apply_error text,
    applied_at timestamptz,
    flags jsonb,
    created_at timestamptz DEFAULT now()
);

CREATE TABLE IF NOT EXISTS value_sources_immo (
    id bigserial PRIMARY KEY,
    target_table text NOT NULL,
    target_id bigint NOT NULL,
    target_column text NOT NULL,
    source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    extraction_field_id bigint REFERENCES ai_extraction_fields_immo (id) ON DELETE SET NULL,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    page integer,
    quote text,
    value_text text,
    previous_value_text text,
    confidence numeric(5,4),
    accepted_by integer,
    accepted_at timestamptz DEFAULT now(),
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    CONSTRAINT chk_value_sources_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS ai_call_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS data_transfer_bases_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS ai_processing_agreements_immo (
    id serial PRIMARY KEY,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    provider_code text NOT NULL REFERENCES ai_providers_immo (code) ON DELETE RESTRICT,
    agreement_kind text,
    transfer_basis_code text REFERENCES data_transfer_bases_immo (code) ON DELETE RESTRICT,
    signed_on date,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    data_categories text,
    storage_region text,
    zero_retention boolean,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_ai_processing_agreements_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS ai_call_logs_immo (
    id bigserial PRIMARY KEY,
    created_at timestamptz NOT NULL DEFAULT now(),
    employee_id integer,
    assistant text,
    provider_code text REFERENCES ai_providers_immo (code) ON DELETE RESTRICT,
    model text,
    purpose_code text REFERENCES ai_job_kinds_immo (code) ON DELETE RESTRICT,
    job_id bigint REFERENCES ai_jobs_immo (id) ON DELETE SET NULL,
    document_id integer REFERENCES documents_immo (id) ON DELETE SET NULL,
    entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    entity_id bigint,
    request_hash text,
    pages_sent integer,
    bytes_sent bigint,
    input_tokens integer,
    output_tokens integer,
    cache_read_tokens integer,
    cache_write_tokens integer,
    price_id integer REFERENCES ai_model_prices_immo (id) ON DELETE RESTRICT,
    cost_estimate numeric(12,6),
    stop_reason text,
    status text REFERENCES ai_call_statuses_immo (code) ON DELETE RESTRICT,
    error_code text,
    request_id text,
    duration_ms integer,
    consent_id integer REFERENCES ai_consents_immo (id) ON DELETE RESTRICT,
    document_type_code text REFERENCES document_types_immo (code) ON DELETE SET NULL,
    contains_personal_data boolean,
    consent_scope_code text REFERENCES ai_consent_scopes_immo (code) ON DELETE SET NULL,
    agreement_id integer REFERENCES ai_processing_agreements_immo (id) ON DELETE SET NULL
);

CREATE TABLE IF NOT EXISTS reminder_dismissals_immo (
    id bigserial PRIMARY KEY,
    reminder_key text NOT NULL,
    kind_code text NOT NULL REFERENCES dismissal_kinds_immo (code) ON DELETE RESTRICT,
    reminder_type text,
    entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    entity_id bigint,
    due_on date,
    snoozed_until date,
    followup_id integer,
    calendar_event_id integer,
    employee_id integer,
    reason text,
    acted_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS notes_immo (
    id serial PRIMARY KEY,
    entity_type text NOT NULL REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    entity_id bigint NOT NULL,
    kind_code text NOT NULL DEFAULT 'info' REFERENCES note_kinds_immo (code) ON DELETE RESTRICT,
    title text,
    body text NOT NULL,
    body_tsv tsvector,
    noted_on date NOT NULL DEFAULT CURRENT_DATE,
    is_pinned boolean DEFAULT false,
    visibility_code text NOT NULL DEFAULT 'internal' REFERENCES visibility_levels_immo (code) ON DELETE RESTRICT,
    author_id integer,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS clarifications_immo (
    id serial PRIMARY KEY,
    entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    entity_id bigint,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    topic_code text REFERENCES clarification_topics_immo (code) ON DELETE RESTRICT,
    question text NOT NULL,
    question_key text,
    question_params jsonb,
    explanation text,
    assumption_text text,
    origin_code text NOT NULL DEFAULT 'manual' REFERENCES clarification_origins_immo (code) ON DELETE RESTRICT,
    origin_ref text,
    ai_job_id bigint REFERENCES ai_jobs_immo (id) ON DELETE RESTRICT,
    extraction_id bigint REFERENCES ai_extractions_immo (id) ON DELETE RESTRICT,
    answer_type_code text NOT NULL DEFAULT 'text' REFERENCES answer_types_immo (code) ON DELETE RESTRICT,
    choices jsonb,
    suggested_answer jsonb,
    priority_code text REFERENCES priority_levels_immo (code) ON DELETE RESTRICT,
    due_on date,
    blocks_finalize boolean DEFAULT false,
    status_code text NOT NULL DEFAULT 'open' REFERENCES clarification_statuses_immo (code) ON DELETE RESTRICT,
    snoozed_until date,
    answer_text text,
    answer_value jsonb,
    answered_by integer,
    answered_at timestamptz,
    follow_up_kind_code text REFERENCES follow_up_kinds_immo (code) ON DELETE RESTRICT,
    follow_up_target_table text,
    follow_up_target_column text,
    follow_up_target_id bigint,
    follow_up_payload jsonb,
    follow_up_state_code text NOT NULL DEFAULT 'none' REFERENCES apply_states_immo (code) ON DELETE RESTRICT,
    applied_at timestamptz,
    applied_by integer,
    dedupe_key text,
    is_demo boolean DEFAULT false,
    process_step_instance_id bigint,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS communication_links_immo (
    id bigserial PRIMARY KEY,
    communication_id bigint NOT NULL REFERENCES communications_immo (id) ON DELETE CASCADE,
    entity_type text NOT NULL REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    entity_id bigint NOT NULL,
    is_primary boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS communication_documents_immo (
    id bigserial PRIMARY KEY,
    communication_id bigint NOT NULL REFERENCES communications_immo (id) ON DELETE CASCADE,
    document_id integer NOT NULL REFERENCES documents_immo (id) ON DELETE RESTRICT,
    role_code text REFERENCES document_link_roles_immo (code) ON DELETE RESTRICT,
    sort integer DEFAULT 0
);

CREATE TABLE IF NOT EXISTS generated_documents_immo (
    id bigserial PRIMARY KEY,
    document_id integer NOT NULL REFERENCES documents_immo (id) ON DELETE RESTRICT,
    entity_type text NOT NULL REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    entity_id bigint NOT NULL,
    letter_type_code text REFERENCES letter_types_immo (code) ON DELETE RESTRICT,
    template_id integer REFERENCES letter_templates_immo (id) ON DELETE RESTRICT,
    communication_id bigint REFERENCES communications_immo (id) ON DELETE RESTRICT,
    revision integer NOT NULL DEFAULT 1,
    supersedes_id bigint REFERENCES generated_documents_immo (id) ON DELETE RESTRICT,
    is_preview boolean DEFAULT false,
    is_final boolean DEFAULT false,
    locked_at timestamptz,
    locked_by integer,
    content_hash text,
    render_engine text,
    template_file text,
    data_snapshot jsonb,
    page_count integer,
    rendered_at timestamptz DEFAULT now(),
    rendered_by integer,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS party_channels_immo (
    id serial PRIMARY KEY,
    party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE RESTRICT,
    channel_code text NOT NULL REFERENCES dispatch_channels_immo (code) ON DELETE RESTRICT,
    contact_id integer REFERENCES party_contacts_immo (id) ON DELETE RESTRICT,
    address_id integer REFERENCES party_addresses_immo (id) ON DELETE RESTRICT,
    is_preferred boolean DEFAULT false,
    only_letter boolean DEFAULT false,
    for_legal_notices boolean DEFAULT true,
    consent_status_code text NOT NULL DEFAULT 'unknown' REFERENCES consent_statuses_immo (code) ON DELETE RESTRICT,
    consented_on date,
    consent_source text,
    consent_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_party_channels_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS dispatch_events_immo (
    id bigserial PRIMARY KEY,
    dispatch_id bigint NOT NULL REFERENCES dispatches_immo (id) ON DELETE CASCADE,
    event_at timestamptz NOT NULL DEFAULT now(),
    event_code text NOT NULL REFERENCES dispatch_event_codes_immo (code) ON DELETE RESTRICT,
    source text,
    payload jsonb,
    employee_id integer
);

CREATE TABLE IF NOT EXISTS holiday_rule_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS extraction_write_modes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS holiday_rules_immo (
    id serial PRIMARY KEY,
    region_code text NOT NULL DEFAULT 'DE' REFERENCES regions_immo (code) ON DELETE RESTRICT,
    name text NOT NULL,
    rule_kind_code text NOT NULL REFERENCES holiday_rule_kinds_immo (code) ON DELETE RESTRICT,
    month integer,
    day integer,
    offset_days integer,
    weekday integer,
    nth integer,
    legal_ref text,
    status_code text NOT NULL DEFAULT 'to_verify' REFERENCES source_statuses_immo (code) ON DELETE RESTRICT,
    is_system boolean DEFAULT false,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_holiday_rules_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS extraction_targets_immo (
    table_name text NOT NULL,
    column_name text NOT NULL,
    write_mode_code text NOT NULL DEFAULT 'set' REFERENCES extraction_write_modes_immo (code) ON DELETE RESTRICT,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    note text,
    PRIMARY KEY (table_name, column_name)
);
