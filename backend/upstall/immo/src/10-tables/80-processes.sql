-- Bereich 80-processes: Vorgangsmaschine (Vorlagen, Schritte, Auslöser, Vorgänge, Fristregeln) (18 Tabellen)

CREATE TABLE IF NOT EXISTS process_areas_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS process_trigger_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS process_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_active boolean DEFAULT true,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS process_step_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    needs_target boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS process_step_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_done boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS process_results_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS process_link_roles_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS process_scope_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    table_name text
);

CREATE TABLE IF NOT EXISTS process_templates_immo (
    id serial PRIMARY KEY,
    code text NOT NULL,
    version integer NOT NULL DEFAULT 1,
    name text NOT NULL,
    description text,
    area_code text NOT NULL REFERENCES process_areas_immo (code) ON DELETE RESTRICT,
    anchor_entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    source_ref text,
    legal_basis text,
    help_key text,
    default_due_days integer,
    default_priority_code text REFERENCES priority_levels_immo (code) ON DELETE RESTRICT,
    allows_parallel boolean DEFAULT false,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    copied_from_id integer REFERENCES process_templates_immo (id) ON DELETE RESTRICT,
    is_system boolean DEFAULT false,
    is_published boolean DEFAULT true,
    seed_revision integer DEFAULT 0,
    active boolean DEFAULT true,
    sort integer DEFAULT 0,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT uq_process_templates_immo_code_version UNIQUE (code, version),
    CONSTRAINT chk_process_templates_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS process_template_scopes_immo (
    id serial PRIMARY KEY,
    template_code text NOT NULL,
    template_version integer NOT NULL,
    scope_kind_code text NOT NULL REFERENCES process_scope_kinds_immo (code) ON DELETE RESTRICT,
    scope_code text NOT NULL,
    FOREIGN KEY (template_code, template_version) REFERENCES process_templates_immo (code, version) ON DELETE CASCADE,
    CONSTRAINT uq_process_template_scopes_immo UNIQUE (template_code, template_version, scope_kind_code, scope_code)
);

CREATE TABLE IF NOT EXISTS process_template_triggers_immo (
    id serial PRIMARY KEY,
    template_code text NOT NULL,
    template_version integer NOT NULL,
    trigger_kind_code text NOT NULL REFERENCES process_trigger_kinds_immo (code) ON DELETE RESTRICT,
    deadline_type_code text REFERENCES deadline_types_immo (code) ON DELETE RESTRICT,
    recommendation_rule_code text,
    event_code text,
    condition jsonb,
    lead_days integer,
    auto_start boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    FOREIGN KEY (template_code, template_version) REFERENCES process_templates_immo (code, version) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS deadline_units_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS deadline_end_modes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS deadline_rules_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    unit_code text NOT NULL REFERENCES deadline_units_immo (code) ON DELETE RESTRICT,
    amount integer NOT NULL,
    end_mode_code text NOT NULL DEFAULT 'exact' REFERENCES deadline_end_modes_immo (code) ON DELETE RESTRICT,
    anchor_offset_days integer NOT NULL DEFAULT 0,
    shift_to_workday boolean NOT NULL DEFAULT true,
    legal_basis text,
    anchor_note text,
    source text,
    verified_on date,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    CONSTRAINT chk_deadline_rules_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS process_template_steps_immo (
    id serial PRIMARY KEY,
    template_code text NOT NULL,
    template_version integer NOT NULL,
    step_no integer NOT NULL,
    code text NOT NULL,
    name text NOT NULL,
    description text,
    step_kind_code text NOT NULL REFERENCES process_step_kinds_immo (code) ON DELETE RESTRICT,
    is_mandatory boolean NOT NULL DEFAULT true,
    depends_on text[],
    applies_when jsonb,
    next_rules jsonb,
    form_code text,
    letter_type_code text REFERENCES letter_types_immo (code) ON DELETE RESTRICT,
    letter_template_code text,
    document_type_code text REFERENCES document_types_immo (code) ON DELETE RESTRICT,
    rule_code text,
    deadline_type_code text REFERENCES deadline_types_immo (code) ON DELETE RESTRICT,
    deadline_offset_days integer,
    deadline_anchor text,
    target_function text,
    target_fields jsonb,
    assignee_role_code text REFERENCES role_types_immo (code) ON DELETE RESTRICT,
    sub_template_code text,
    legal_ref text,
    help_key text,
    needs_ai_consent boolean DEFAULT false,
    deadline_rule_code text REFERENCES deadline_rules_immo (code) ON DELETE RESTRICT,
    is_gate boolean NOT NULL DEFAULT false,
    result_map jsonb,
    on_child_result jsonb,
    auto_start_sub boolean NOT NULL DEFAULT false,
    target_entity jsonb,
    depends_any boolean NOT NULL DEFAULT false,
    wait_event_code text,
    emits_event_code text,
    sets_result_code text REFERENCES process_results_immo (code) ON DELETE RESTRICT,
    for_each_path text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    FOREIGN KEY (template_code, template_version) REFERENCES process_templates_immo (code, version) ON DELETE CASCADE,
    CONSTRAINT uq_process_template_steps_immo_no UNIQUE (template_code, template_version, step_no),
    CONSTRAINT uq_process_template_steps_immo_code UNIQUE (template_code, template_version, code)
);

CREATE TABLE IF NOT EXISTS processes_immo (
    id bigserial PRIMARY KEY,
    template_code text NOT NULL,
    template_version integer NOT NULL,
    name text,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    entity_type text NOT NULL REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    entity_id bigint NOT NULL,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    acquisition_id integer REFERENCES acquisitions_immo (id) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'open' REFERENCES process_statuses_immo (code) ON DELETE RESTRICT,
    trigger_kind_code text REFERENCES process_trigger_kinds_immo (code) ON DELETE RESTRICT,
    trigger_entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    trigger_entity_id bigint,
    parent_process_id bigint REFERENCES processes_immo (id) ON DELETE RESTRICT,
    parent_step_instance_id bigint,
    assigned_employee_id integer,
    responsible_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    priority_code text REFERENCES priority_levels_immo (code) ON DELETE RESTRICT,
    started_on date NOT NULL DEFAULT CURRENT_DATE,
    due_on date,
    finished_on date,
    result_code text REFERENCES process_results_immo (code) ON DELETE RESTRICT,
    result_text text,
    context jsonb NOT NULL DEFAULT '{}'::jsonb,
    cancelled_reason text,
    dedupe_key text,
    is_demo boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    FOREIGN KEY (template_code, template_version) REFERENCES process_templates_immo (code, version) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS process_step_instances_immo (
    id bigserial PRIMARY KEY,
    process_id bigint NOT NULL REFERENCES processes_immo (id) ON DELETE CASCADE,
    template_step_id integer NOT NULL REFERENCES process_template_steps_immo (id) ON DELETE RESTRICT,
    step_no integer NOT NULL,
    code text NOT NULL,
    status_code text NOT NULL DEFAULT 'open' REFERENCES process_step_statuses_immo (code) ON DELETE RESTRICT,
    due_on date,
    started_on date,
    done_on date,
    done_by integer,
    done_at timestamptz,
    assigned_employee_id integer,
    input jsonb,
    result jsonb,
    decision_code text,
    skipped_reason text,
    skipped_by integer,
    skipped_at timestamptz,
    compliance_run_id bigint REFERENCES compliance_runs_immo (id) ON DELETE RESTRICT,
    ai_job_id bigint REFERENCES ai_jobs_immo (id) ON DELETE RESTRICT,
    clarification_id integer REFERENCES clarifications_immo (id) ON DELETE RESTRICT,
    sub_process_id bigint REFERENCES processes_immo (id) ON DELETE RESTRICT,
    iteration integer NOT NULL DEFAULT 1,
    is_current boolean NOT NULL DEFAULT true,
    superseded_reason text,
    wait_until date,
    wait_event_code text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT uq_process_step_instances_immo UNIQUE (process_id, template_step_id, iteration),
    CONSTRAINT chk_process_step_instances_immo_skip CHECK (status_code <> 'skipped' OR skipped_reason IS NOT NULL)
);

CREATE TABLE IF NOT EXISTS process_links_immo (
    id bigserial PRIMARY KEY,
    process_id bigint NOT NULL REFERENCES processes_immo (id) ON DELETE CASCADE,
    step_instance_id bigint REFERENCES process_step_instances_immo (id) ON DELETE CASCADE,
    entity_type text NOT NULL REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    entity_id bigint NOT NULL,
    role_code text NOT NULL DEFAULT 'reference' REFERENCES process_link_roles_immo (code) ON DELETE RESTRICT,
    linked_at timestamptz DEFAULT now(),
    linked_by integer
);
