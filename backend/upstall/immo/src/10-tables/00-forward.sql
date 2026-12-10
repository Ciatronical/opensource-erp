-- Bereich 00-forward: Vorgezogene Tabellen (von früheren Bereichen per Fremdschlüssel gebraucht) (244 Tabellen)

CREATE TABLE IF NOT EXISTS entity_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    table_name text,
    pk_column text DEFAULT 'id',
    label_column text,
    parent_entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    allow_documents boolean DEFAULT true,
    allow_notes boolean DEFAULT true,
    allow_deadlines boolean DEFAULT true,
    allow_communications boolean DEFAULT true,
    allow_ai boolean DEFAULT true
);

CREATE TABLE IF NOT EXISTS quantity_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS measure_units_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    quantity_kind_code text REFERENCES quantity_kinds_immo (code) ON DELETE RESTRICT,
    symbol text,
    base_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    to_base numeric(18,9) DEFAULT 1,
    decimals integer DEFAULT 2,
    is_dimensionless boolean DEFAULT false,
    erp_unit_name text
);

CREATE TABLE IF NOT EXISTS region_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    level integer
);

CREATE TABLE IF NOT EXISTS regions_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    region_type_code text NOT NULL REFERENCES region_types_immo (code) ON DELETE RESTRICT,
    parent_code text REFERENCES regions_immo (code) ON DELETE RESTRICT,
    country text DEFAULT 'DE',
    iso_code text,
    ags text,
    valid_from date NOT NULL DEFAULT '1990-10-03',
    valid_to date,
    CONSTRAINT chk_regions_immo_period CHECK (valid_to IS NULL OR valid_from IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS party_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_natural boolean DEFAULT false,
    is_group boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS address_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS contact_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_electronic boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS bank_account_purposes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS data_sources_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS management_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    charges_management_fee boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS usage_classes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS land_uses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS building_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    usage_class_code text REFERENCES usage_classes_immo (code) ON DELETE RESTRICT,
    is_main_building boolean DEFAULT true
);

CREATE TABLE IF NOT EXISTS room_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS metric_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    quantity_kind_code text REFERENCES quantity_kinds_immo (code) ON DELETE RESTRICT,
    measure_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    allowed_on_plot boolean DEFAULT false,
    allowed_on_building boolean DEFAULT false,
    allowed_on_unit boolean DEFAULT false,
    allowed_on_room boolean DEFAULT false,
    is_key_value boolean DEFAULT false,
    legal_basis text,
    decimals integer DEFAULT 2
);

CREATE TABLE IF NOT EXISTS billing_group_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS contract_families_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS contract_directions_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS contract_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS contract_relations_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS term_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS notice_terms_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    period_months integer,
    legal_basis text
);

CREATE TABLE IF NOT EXISTS object_roles_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS billing_intervals_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    months integer
);

CREATE TABLE IF NOT EXISTS payment_methods_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS due_rules_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    in_advance boolean DEFAULT true,
    uses_working_days boolean DEFAULT false,
    uses_day_number boolean DEFAULT false,
    saturday_counts boolean
);

CREATE TABLE IF NOT EXISTS calc_modes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS settlement_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS occupancy_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_let boolean DEFAULT false,
    counts_as_vacancy boolean DEFAULT false,
    landlord_bears_costs boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS vacancy_reasons_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS contract_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    family_code text NOT NULL REFERENCES contract_families_immo (code) ON DELETE RESTRICT,
    direction_code text REFERENCES contract_directions_immo (code) ON DELETE RESTRICT,
    detail_table text,
    occupies_object boolean DEFAULT false,
    uses_tenant_settlement boolean DEFAULT false,
    default_term_type_code text REFERENCES term_types_immo (code) ON DELETE RESTRICT,
    default_notice_months integer,
    default_notice_term_code text REFERENCES notice_terms_immo (code) ON DELETE RESTRICT,
    legal_basis text
);

CREATE TABLE IF NOT EXISTS unit_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    usage_class_code text REFERENCES usage_classes_immo (code) ON DELETE RESTRICT,
    counts_as_dwelling boolean DEFAULT false,
    is_rentable boolean DEFAULT true,
    is_ancillary boolean DEFAULT false,
    participates_in_settlement boolean DEFAULT true,
    default_contract_type_code text REFERENCES contract_types_immo (code) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS recoverability_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS tax_form_groups_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    form_code text,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS pl_categories_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    parent_code text REFERENCES pl_categories_immo (code) ON DELETE RESTRICT,
    direction_code text REFERENCES contract_directions_immo (code) ON DELETE RESTRICT,
    recoverable_code text REFERENCES recoverability_types_immo (code) ON DELETE RESTRICT,
    tax_group_code text REFERENCES tax_form_groups_immo (code) ON DELETE RESTRICT,
    shows_in_profit boolean DEFAULT true,
    shows_in_cashflow boolean DEFAULT true,
    is_balance_only boolean DEFAULT false,
    is_kpi_only boolean DEFAULT false,
    is_pass_through boolean DEFAULT false,
    skr03_hint text,
    skr04_hint text
);

CREATE TABLE IF NOT EXISTS contract_item_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_rent_component boolean DEFAULT true,
    is_net_cold_rent boolean DEFAULT false,
    is_inclusive_rent boolean DEFAULT false,
    is_prepayment boolean DEFAULT false,
    is_flat_rate boolean DEFAULT false,
    is_settlement_relevant boolean DEFAULT false,
    is_discount boolean DEFAULT false,
    is_pl_relevant boolean DEFAULT true,
    pl_category_code text REFERENCES pl_categories_immo (code) ON DELETE RESTRICT,
    settlement_kind_code text REFERENCES settlement_kinds_immo (code) ON DELETE RESTRICT,
    default_interval_code text REFERENCES billing_intervals_immo (code) ON DELETE RESTRICT,
    default_calc_mode_code text REFERENCES calc_modes_immo (code) ON DELETE RESTRICT,
    default_tax_rate numeric(5,2)
);

CREATE TABLE IF NOT EXISTS change_reasons_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text,
    is_rent_change boolean DEFAULT true,
    counts_for_558_waiting boolean DEFAULT false,
    counts_for_558_cap boolean DEFAULT false,
    needs_notification boolean DEFAULT false,
    needs_consent boolean DEFAULT false,
    counts_for_558_lock boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS languages_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    iso_code text
);

CREATE TABLE IF NOT EXISTS parties_immo (
    id serial PRIMARY KEY,
    party_type_code text NOT NULL DEFAULT 'natural_person' REFERENCES party_types_immo (code) ON DELETE RESTRICT,
    customer_id integer REFERENCES customer (id) ON DELETE RESTRICT,
    vendor_id integer REFERENCES vendor (id) ON DELETE RESTRICT,
    birth_date date,
    death_date date,
    tax_id text,
    vat_id text,
    trade_register text,
    language text REFERENCES languages_immo (code) ON DELETE RESTRICT DEFAULT 'de',
    country text DEFAULT 'DE',
    active boolean DEFAULT true,
    is_demo boolean DEFAULT false,
    restricted_on date,
    anonymized_on date,
    erasure_request_id integer,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS party_addresses_immo (
    id serial PRIMARY KEY,
    party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE CASCADE,
    address_type_code text NOT NULL DEFAULT 'main' REFERENCES address_types_immo (code) ON DELETE RESTRICT,
    care_of text,
    street text,
    address_line2 text,
    zipcode text,
    city text,
    municipality_code text REFERENCES regions_immo (code) ON DELETE RESTRICT,
    country text DEFAULT 'DE',
    valid_from date NOT NULL,
    valid_to date,
    anonymized_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_party_addresses_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS party_bank_accounts_immo (
    id serial PRIMARY KEY,
    party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE CASCADE,
    iban text NOT NULL,
    bic text,
    bank_name text,
    account_holder text,
    purpose_code text NOT NULL DEFAULT 'general' REFERENCES bank_account_purposes_immo (code) ON DELETE RESTRICT,
    erp_bank_account_id integer REFERENCES bank_accounts (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    anonymized_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_party_bank_accounts_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS owners_immo (
    id serial PRIMARY KEY,
    party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE RESTRICT,
    code text,
    short_name text NOT NULL,
    management_type_code text NOT NULL DEFAULT 'own' REFERENCES management_types_immo (code) ON DELETE RESTRICT,
    letterhead_ref text,
    project_id integer REFERENCES project (id) ON DELETE RESTRICT,
    department_id integer REFERENCES department (id) ON DELETE RESTRICT,
    country text DEFAULT 'DE',
    is_demo boolean DEFAULT false,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_owners_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS plots_immo (
    id serial PRIMARY KEY,
    code text,
    name text NOT NULL,
    street text,
    zipcode text,
    city text,
    locality text,
    municipality_code text REFERENCES regions_immo (code) ON DELETE RESTRICT,
    country text DEFAULT 'DE',
    latitude numeric(9,6),
    longitude numeric(9,6),
    land_register_ref text,
    project_id integer REFERENCES project (id) ON DELETE RESTRICT,
    is_demo boolean DEFAULT false,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_plots_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS parcels_immo (
    id serial PRIMARY KEY,
    plot_id integer NOT NULL REFERENCES plots_immo (id) ON DELETE RESTRICT,
    cadastral_district text,
    flur text,
    parcel_no text NOT NULL,
    area_m2 numeric(12,2),
    land_use_code text REFERENCES land_uses_immo (code) ON DELETE RESTRICT,
    location_text text,
    land_register_ref text,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_parcels_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS buildings_immo (
    id serial PRIMARY KEY,
    code text,
    name text NOT NULL,
    building_type_code text NOT NULL REFERENCES building_types_immo (code) ON DELETE RESTRICT,
    street text,
    zipcode text,
    city text,
    locality text,
    municipality_code text REFERENCES regions_immo (code) ON DELETE RESTRICT,
    country text DEFAULT 'DE',
    latitude numeric(9,6),
    longitude numeric(9,6),
    year_built integer,
    year_built_estimated boolean DEFAULT false,
    storeys integer,
    has_basement boolean,
    project_id integer REFERENCES project (id) ON DELETE RESTRICT,
    department_id integer REFERENCES department (id) ON DELETE RESTRICT,
    is_demo boolean DEFAULT false,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_buildings_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS units_immo (
    id serial PRIMARY KEY,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    parent_unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    unit_no text,
    name text NOT NULL,
    unit_type_code text NOT NULL REFERENCES unit_types_immo (code) ON DELETE RESTRICT,
    floor_label text,
    floor_number integer,
    position_label text,
    sort integer DEFAULT 0,
    is_demo boolean DEFAULT false,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_units_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_units_immo_anchor CHECK (num_nonnulls(building_id, plot_id) >= 1)
);

CREATE TABLE IF NOT EXISTS rooms_immo (
    id serial PRIMARY KEY,
    unit_id integer NOT NULL REFERENCES units_immo (id) ON DELETE CASCADE,
    room_type_code text NOT NULL DEFAULT 'other' REFERENCES room_types_immo (code) ON DELETE RESTRICT,
    name text,
    floor_label text,
    is_heated boolean DEFAULT true,
    sort integer DEFAULT 0,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_rooms_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS billing_groups_immo (
    id serial PRIMARY KEY,
    code text,
    name text NOT NULL,
    billing_group_type_code text NOT NULL DEFAULT 'building' REFERENCES billing_group_types_immo (code) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    parent_group_id integer REFERENCES billing_groups_immo (id) ON DELETE RESTRICT,
    is_demo boolean DEFAULT false,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_billing_groups_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS posting_modes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    requires_ar boolean DEFAULT false,
    requires_gl boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS document_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS document_sources_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_inbound boolean DEFAULT true
);

CREATE TABLE IF NOT EXISTS document_formats_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_structured boolean DEFAULT false,
    ai_readable boolean DEFAULT true,
    mime_hint text
);

CREATE TABLE IF NOT EXISTS visibility_levels_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS text_sources_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS document_categories_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS retention_anchors_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    needs_years boolean DEFAULT true
);

CREATE TABLE IF NOT EXISTS document_link_roles_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS priority_levels_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    weight integer DEFAULT 50
);

CREATE TABLE IF NOT EXISTS deadline_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text,
    is_legal_deadline boolean DEFAULT false,
    default_lead_days integer,
    default_entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    default_priority_code text REFERENCES priority_levels_immo (code) ON DELETE RESTRICT,
    creates_followup boolean DEFAULT false,
    source text,
    verified_on date,
    note text
);

CREATE TABLE IF NOT EXISTS document_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    category_code text REFERENCES document_categories_immo (code) ON DELETE RESTRICT,
    ai_allowed boolean DEFAULT true,
    contains_personal_data boolean DEFAULT false,
    retention_years integer,
    retention_anchor_code text REFERENCES retention_anchors_immo (code) ON DELETE RESTRICT,
    retention_basis text,
    extraction_assistant text,
    classification_hint text,
    can_be_structured boolean DEFAULT false,
    creates_entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    default_deadline_type_code text REFERENCES deadline_types_immo (code) ON DELETE RESTRICT,
    default_link_role_code text REFERENCES document_link_roles_immo (code) ON DELETE RESTRICT,
    default_visibility_code text REFERENCES visibility_levels_immo (code) ON DELETE RESTRICT,
    apply_function text,
    source text,
    verified_on date,
    needs_extra_confirmation boolean DEFAULT false,
    note text
);

CREATE TABLE IF NOT EXISTS documents_immo (
    id serial PRIMARY KEY,
    document_type_code text NOT NULL DEFAULT 'other' REFERENCES document_types_immo (code) ON DELETE RESTRICT,
    title text,
    original_name text,
    stored_path text,
    mime_type text,
    format_code text REFERENCES document_formats_immo (code) ON DELETE RESTRICT,
    file_size bigint,
    file_hash text,
    page_count integer,
    text_content text,
    text_source_code text REFERENCES text_sources_immo (code) ON DELETE RESTRICT,
    text_tsv tsvector,
    language text REFERENCES languages_immo (code) ON DELETE RESTRICT,
    doc_date date,
    content_from date,
    content_to date,
    status_code text NOT NULL DEFAULT 'uploaded' REFERENCES document_statuses_immo (code) ON DELETE RESTRICT,
    source_code text REFERENCES document_sources_immo (code) ON DELETE RESTRICT,
    version_no integer DEFAULT 1,
    supersedes_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    is_current boolean DEFAULT true,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    main_entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    main_entity_id bigint,
    ai_allowed boolean,
    ai_blocked_reason text,
    contains_personal_data boolean,
    visibility_code text NOT NULL DEFAULT 'internal' REFERENCES visibility_levels_immo (code) ON DELETE RESTRICT,
    retention_until date,
    legal_hold boolean DEFAULT false,
    accounting_document_id integer,
    email_message_id text,
    received_at timestamptz,
    captured_at timestamptz,
    meta jsonb,
    structured_data jsonb,
    structured_valid boolean,
    structured_error text,
    classification_confidence numeric(5,4),
    classified_by_ai boolean DEFAULT false,
    deleted_at timestamptz,
    deleted_by integer,
    is_demo boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_documents_immo_entity CHECK (num_nonnulls(main_entity_type, main_entity_id) IN (0, 2)),
    CONSTRAINT chk_documents_immo_content CHECK (content_to IS NULL OR content_from IS NULL OR content_to >= content_from)
);

CREATE TABLE IF NOT EXISTS contracts_immo (
    id serial PRIMARY KEY,
    contract_type_code text NOT NULL REFERENCES contract_types_immo (code) ON DELETE RESTRICT,
    contract_no text,
    external_ref text,
    title text,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'active' REFERENCES contract_statuses_immo (code) ON DELETE RESTRICT,
    parent_contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    relation_code text REFERENCES contract_relations_immo (code) ON DELETE RESTRICT,
    payment_account_id integer REFERENCES party_bank_accounts_immo (id) ON DELETE RESTRICT,
    payment_reference text,
    payment_method_code text REFERENCES payment_methods_immo (code) ON DELETE RESTRICT,
    due_rule_code text REFERENCES due_rules_immo (code) ON DELETE RESTRICT,
    due_day integer,
    grace_days integer,
    default_payer_iban text,
    sepa_mandate_id integer,
    posting_mode_code text REFERENCES posting_modes_immo (code) ON DELETE RESTRICT,
    vat_option boolean DEFAULT false,
    signed_on date,
    term_type_code text REFERENCES term_types_immo (code) ON DELETE RESTRICT,
    min_term_until date,
    notice_months integer,
    notice_term_code text REFERENCES notice_terms_immo (code) ON DELETE RESTRICT,
    notice_ref_month integer,
    notice_ref_day integer,
    renewal_months integer,
    currency text DEFAULT 'EUR',
    country text DEFAULT 'DE',
    project_id integer REFERENCES project (id) ON DELETE RESTRICT,
    main_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    is_demo boolean DEFAULT false,
    valid_from date NOT NULL,
    valid_to date,
    valid_from_unsure boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_contracts_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_contracts_immo_parent CHECK (parent_contract_id IS NULL OR parent_contract_id <> id)
);

CREATE TABLE IF NOT EXISTS media_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    quantity_kind_code text REFERENCES quantity_kinds_immo (code) ON DELETE RESTRICT,
    default_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    energy_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    is_energy boolean DEFAULT false,
    is_heating_fuel boolean DEFAULT false,
    is_fossil_fuel boolean DEFAULT false,
    supports_tariff_check boolean DEFAULT false,
    needs_conversion boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS measure_modes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    uses_differences boolean DEFAULT false,
    needs_device boolean DEFAULT true,
    description text
);

CREATE TABLE IF NOT EXISTS meter_classes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    medium_code text REFERENCES media_immo (code) ON DELETE RESTRICT,
    is_heating_related boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS register_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    quantity_kind_code text REFERENCES quantity_kinds_immo (code) ON DELETE RESTRICT,
    default_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    obis_code text,
    is_consumption_basis boolean DEFAULT false,
    is_key_date_value boolean DEFAULT false,
    is_diagnostic boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS estimate_methods_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    needs_params boolean DEFAULT false,
    legal_ref text,
    description text
);

CREATE TABLE IF NOT EXISTS negative_policies_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    blocks_finalize boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS supply_parties_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    creates_cost_flow boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS meter_point_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    has_devices boolean DEFAULT false,
    has_terms boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS degree_day_stations_immo (
    id serial PRIMARY KEY,
    code text,
    name text NOT NULL,
    region_code text REFERENCES regions_immo (code) ON DELETE RESTRICT,
    source text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS billing_modes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS heating_roles_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_pooled boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS tax35a_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS alloc_key_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    needs_metric boolean DEFAULT false,
    needs_meter_class boolean DEFAULT false,
    needs_weights boolean DEFAULT false,
    is_consumption_based boolean DEFAULT false,
    legal_ref text,
    description text
);

CREATE TABLE IF NOT EXISTS time_bases_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS cost_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    betrkv_no integer,
    betrkv_sub text,
    parent_code text REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    settlement_kind_code text REFERENCES settlement_kinds_immo (code) ON DELETE RESTRICT,
    medium_code text REFERENCES media_immo (code) ON DELETE RESTRICT,
    heating_role_code text REFERENCES heating_roles_immo (code) ON DELETE RESTRICT,
    pool_cost_type_code text REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    billing_mode_code text NOT NULL DEFAULT 'allocate' REFERENCES billing_modes_immo (code) ON DELETE RESTRICT,
    allocable_residential boolean DEFAULT true,
    allocable_commercial boolean DEFAULT true,
    needs_contract_clause boolean DEFAULT false,
    default_key_type_code text REFERENCES alloc_key_types_immo (code) ON DELETE RESTRICT,
    default_metric_type_code text REFERENCES metric_types_immo (code) ON DELETE RESTRICT,
    default_meter_class_code text REFERENCES meter_classes_immo (code) ON DELETE RESTRICT,
    default_time_basis_code text REFERENCES time_bases_immo (code) ON DELETE RESTRICT,
    tax35a_type_code text REFERENCES tax35a_types_immo (code) ON DELETE RESTRICT,
    is_landlord_cost boolean DEFAULT false,
    pl_category_code text REFERENCES pl_categories_immo (code) ON DELETE RESTRICT,
    print_group text,
    legal_ref text,
    hint text,
    typical_agreed_key_type_code text REFERENCES alloc_key_types_immo (code) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS meter_points_immo (
    id serial PRIMARY KEY,
    code text,
    name text NOT NULL,
    medium_code text NOT NULL REFERENCES media_immo (code) ON DELETE RESTRICT,
    meter_class_code text REFERENCES meter_classes_immo (code) ON DELETE RESTRICT,
    point_kind_code text NOT NULL DEFAULT 'physical' REFERENCES meter_point_kinds_immo (code) ON DELETE RESTRICT,
    measure_mode_code text NOT NULL DEFAULT 'cumulative' REFERENCES measure_modes_immo (code) ON DELETE RESTRICT,
    register_type_code text REFERENCES register_types_immo (code) ON DELETE RESTRICT,
    unit_code text NOT NULL REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    billing_group_id integer REFERENCES billing_groups_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    supply_party_code text NOT NULL DEFAULT 'landlord' REFERENCES supply_parties_immo (code) ON DELETE RESTRICT,
    holder_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    cost_type_code text REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    negative_policy_code text DEFAULT 'warn' REFERENCES negative_policies_immo (code) ON DELETE RESTRICT,
    warn_residual_pct numeric(7,4),
    estimate_method_code text DEFAULT 'linear' REFERENCES estimate_methods_immo (code) ON DELETE RESTRICT,
    estimate_params jsonb,
    degree_day_station_id integer REFERENCES degree_day_stations_immo (id) ON DELETE RESTRICT,
    malo_id text,
    melo_id text,
    location_text text,
    sort integer DEFAULT 0,
    is_demo boolean DEFAULT false,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_meter_points_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_meter_points_immo_scope CHECK (num_nonnulls(plot_id, billing_group_id, building_id, unit_id) = 1)
);

CREATE TABLE IF NOT EXISTS asset_groups_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS asset_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    group_code text REFERENCES asset_groups_immo (code) ON DELETE RESTRICT,
    default_lifetime_years integer,
    power_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    capacity_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    is_energy_producer boolean DEFAULT false,
    is_energy_consumer boolean DEFAULT false,
    hint text
);

CREATE TABLE IF NOT EXISTS assets_immo (
    id serial PRIMARY KEY,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    parent_asset_id integer REFERENCES assets_immo (id) ON DELETE RESTRICT,
    asset_type_code text NOT NULL REFERENCES asset_types_immo (code) ON DELETE RESTRICT,
    name text NOT NULL,
    manufacturer text,
    model text,
    serial_no text,
    registry_no text,
    year_built integer,
    installed_on date,
    commissioned_on date,
    power_value numeric(12,3),
    capacity_value numeric(14,3),
    quantity numeric(10,2) DEFAULT 1,
    is_remote_readable boolean,
    location_text text,
    room_id integer REFERENCES rooms_immo (id) ON DELETE RESTRICT,
    vendor_id integer REFERENCES vendor (id) ON DELETE RESTRICT,
    service_contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    lifetime_years integer,
    purchase_amount numeric(14,2),
    meter_point_id integer REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    specs jsonb,
    is_demo boolean DEFAULT false,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_assets_immo_anchor CHECK (num_nonnulls(plot_id, building_id) >= 1),
    CONSTRAINT chk_assets_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS contract_objects_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    parcel_id integer REFERENCES parcels_immo (id) ON DELETE RESTRICT,
    room_id integer REFERENCES rooms_immo (id) ON DELETE RESTRICT,
    asset_id integer REFERENCES assets_immo (id) ON DELETE RESTRICT,
    object_role_code text NOT NULL DEFAULT 'main' REFERENCES object_roles_immo (code) ON DELETE RESTRICT,
    is_exclusive boolean DEFAULT true,
    area_m2 numeric(12,2),
    quantity numeric(10,2) DEFAULT 1,
    label text,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_contract_objects_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_contract_objects_immo_target CHECK (num_nonnulls(unit_id, plot_id, building_id, parcel_id, room_id, asset_id) = 1)
);

CREATE TABLE IF NOT EXISTS contract_items_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    item_type_code text NOT NULL REFERENCES contract_item_types_immo (code) ON DELETE RESTRICT,
    position_no integer NOT NULL DEFAULT 1,
    contract_object_id integer REFERENCES contract_objects_immo (id) ON DELETE RESTRICT,
    label text,
    calc_mode_code text NOT NULL DEFAULT 'fixed' REFERENCES calc_modes_immo (code) ON DELETE RESTRICT,
    quantity numeric(14,4),
    unit_price numeric(12,6),
    metric_type_code text REFERENCES metric_types_immo (code) ON DELETE RESTRICT,
    percent_rate numeric(7,4),
    percent_base_item_type_code text REFERENCES contract_item_types_immo (code) ON DELETE RESTRICT,
    amount numeric(14,2) NOT NULL,
    amount_is_gross boolean DEFAULT false,
    tax_rate numeric(5,2) DEFAULT 0,
    tax_id integer REFERENCES tax (id) ON DELETE RESTRICT,
    currency text DEFAULT 'EUR',
    interval_code text REFERENCES billing_intervals_immo (code) ON DELETE RESTRICT,
    due_rule_code text REFERENCES due_rules_immo (code) ON DELETE RESTRICT,
    due_day integer,
    first_due_month integer,
    settlement_kind_code text REFERENCES settlement_kinds_immo (code) ON DELETE RESTRICT,
    counts_as_net_cold_rent boolean,
    pl_category_code text REFERENCES pl_categories_immo (code) ON DELETE RESTRICT,
    change_reason_code text NOT NULL DEFAULT 'contract' REFERENCES change_reasons_immo (code) ON DELETE RESTRICT,
    agreed_on date,
    notified_on date,
    predecessor_item_id integer REFERENCES contract_items_immo (id) ON DELETE RESTRICT,
    is_planned boolean NOT NULL DEFAULT false,
    source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_contract_items_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_contract_items_immo_due_month CHECK (first_due_month IS NULL OR (first_due_month >= 1 AND first_due_month <= 12))
);

CREATE TABLE IF NOT EXISTS occupancies_immo (
    id serial PRIMARY KEY,
    unit_id integer NOT NULL REFERENCES units_immo (id) ON DELETE RESTRICT,
    occupancy_status_code text NOT NULL REFERENCES occupancy_statuses_immo (code) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    vacancy_reason_code text REFERENCES vacancy_reasons_immo (code) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    valid_from_unsure boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_occupancies_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS rent_models_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    usage_class_code text REFERENCES usage_classes_immo (code) ON DELETE RESTRICT,
    legal_basis text,
    allows_sec_558 boolean DEFAULT false,
    is_automatic boolean DEFAULT false,
    needs_declaration boolean DEFAULT false,
    has_schedule boolean DEFAULT false,
    has_index_clause boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS index_threshold_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS index_effective_rules_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text,
    month_offset integer,
    counts_from_receipt boolean DEFAULT true,
    is_retroactive boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS declaration_forms_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text
);

CREATE TABLE IF NOT EXISTS increase_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text,
    usage_class_code text REFERENCES usage_classes_immo (code) ON DELETE RESTRICT,
    change_reason_code text REFERENCES change_reasons_immo (code) ON DELETE RESTRICT,
    needs_consent boolean DEFAULT false,
    needs_justification boolean DEFAULT false,
    needs_declaration boolean DEFAULT false,
    declaration_form_code text REFERENCES declaration_forms_immo (code) ON DELETE RESTRICT,
    effective_month_offset integer,
    consent_period_months integer,
    suit_period_months integer,
    has_special_termination boolean DEFAULT false,
    counts_for_waiting boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS increase_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false,
    is_sent boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS justification_means_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text,
    min_items integer,
    usage_class_code text REFERENCES usage_classes_immo (code) ON DELETE RESTRICT,
    is_comparison_based boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS limit_reasons_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS comparative_rent_sources_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text,
    is_legal_means boolean DEFAULT false,
    is_orientation_only boolean DEFAULT false,
    justification_means_code text REFERENCES justification_means_immo (code) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS rent_bases_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS modernization_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text
);

CREATE TABLE IF NOT EXISTS modernization_procedures_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text,
    legal_param_prefix text,
    requires_legal_review boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS hardship_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS deposit_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text,
    is_cash_like boolean DEFAULT false,
    needs_separate_account boolean DEFAULT false,
    bears_interest boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS deposit_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS index_series_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    base_year integer,
    country text DEFAULT 'DE',
    publisher text,
    publisher_ref text,
    source_url text,
    frequency_code text DEFAULT 'monthly' REFERENCES billing_intervals_immo (code) ON DELETE RESTRICT,
    successor_code text REFERENCES index_series_immo (code) ON DELETE RESTRICT,
    link_factor numeric(14,8),
    valid_from date NOT NULL DEFAULT '1990-10-03',
    valid_to date,
    note text,
    CONSTRAINT chk_index_series_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS comparative_rents_immo (
    id serial PRIMARY KEY,
    region_code text NOT NULL REFERENCES regions_immo (code) ON DELETE RESTRICT,
    source_kind_code text NOT NULL REFERENCES comparative_rent_sources_immo (code) ON DELETE RESTRICT,
    usage_class_code text DEFAULT 'residential' REFERENCES usage_classes_immo (code) ON DELETE RESTRICT,
    unit_type_code text REFERENCES unit_types_immo (code) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    rent_basis_code text DEFAULT 'net_cold' REFERENCES rent_bases_immo (code) ON DELETE RESTRICT,
    label text,
    size_from_m2 numeric(12,2),
    size_to_m2 numeric(12,2),
    year_built_from integer,
    year_built_to integer,
    equipment_class text,
    location_class text,
    rent_per_m2_low numeric(12,4),
    rent_per_m2_mid numeric(12,4),
    rent_per_m2_high numeric(12,4),
    is_qualified boolean DEFAULT false,
    source_name text,
    source_ref text,
    source_url text,
    published_on date,
    verified_on date,
    service_charges_per_m2 numeric(12,6),
    reference_date date,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_comparative_rents_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_comparative_rents_immo_scope CHECK (num_nonnulls(building_id, unit_id) <= 1)
);

CREATE TABLE IF NOT EXISTS ai_job_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    default_assistant text,
    uses_document boolean DEFAULT true,
    is_background boolean DEFAULT true,
    consent_scope_code text
);

CREATE TABLE IF NOT EXISTS extraction_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS form_definitions_immo (
    id serial PRIMARY KEY,
    code text NOT NULL,
    name text NOT NULL,
    description text,
    entity_type_code text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    assistant text,
    ai_allowed boolean DEFAULT true,
    save_function text,
    is_system boolean DEFAULT false,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_form_definitions_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS ai_job_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS ai_providers_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_external boolean DEFAULT true,
    supports_documents boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS ai_consent_scopes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS ai_consent_texts_immo (
    id serial PRIMARY KEY,
    version text NOT NULL,
    language text NOT NULL DEFAULT 'de',
    scope_code text REFERENCES ai_consent_scopes_immo (code) ON DELETE RESTRICT,
    title text,
    body text NOT NULL,
    needs_review boolean DEFAULT true,
    legal_ref text,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_ai_consent_texts_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS ai_consents_immo (
    id serial PRIMARY KEY,
    consent_text_id integer NOT NULL REFERENCES ai_consent_texts_immo (id) ON DELETE RESTRICT,
    scope_code text NOT NULL REFERENCES ai_consent_scopes_immo (code) ON DELETE RESTRICT,
    employee_id integer,
    is_tenant_wide boolean DEFAULT false,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    accepted_at timestamptz NOT NULL DEFAULT now(),
    revoked_at timestamptz,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_ai_consents_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS ai_jobs_immo (
    id bigserial PRIMARY KEY,
    kind_code text NOT NULL REFERENCES ai_job_kinds_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'queued' REFERENCES ai_job_statuses_immo (code) ON DELETE RESTRICT,
    assistant text,
    provider_code text REFERENCES ai_providers_immo (code) ON DELETE RESTRICT,
    model text,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    entity_id bigint,
    form_code text,
    document_type_code text REFERENCES document_types_immo (code) ON DELETE RESTRICT,
    batch_key text,
    parent_job_id bigint REFERENCES ai_jobs_immo (id) ON DELETE RESTRICT,
    priority integer DEFAULT 0,
    params jsonb,
    consent_id integer REFERENCES ai_consents_immo (id) ON DELETE RESTRICT,
    cancel_requested boolean DEFAULT false,
    attempt integer DEFAULT 0,
    message text,
    error_code text,
    pid integer,
    employee_id integer,
    queued_at timestamptz DEFAULT now(),
    started_at timestamptz,
    finished_at timestamptz,
    locked_at timestamptz,
    locked_by text,
    next_attempt_at timestamptz,
    form_id integer REFERENCES form_definitions_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS ai_extractions_immo (
    id bigserial PRIMARY KEY,
    job_id bigint NOT NULL REFERENCES ai_jobs_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    document_type_code text REFERENCES document_types_immo (code) ON DELETE RESTRICT,
    form_code text,
    kind_code text REFERENCES ai_job_kinds_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'proposed' REFERENCES extraction_statuses_immo (code) ON DELETE RESTRICT,
    schema_hash text,
    classification jsonb,
    overall_confidence numeric(5,4),
    raw_response jsonb,
    model text,
    reviewed_by integer,
    reviewed_at timestamptz,
    applied_at timestamptz,
    superseded_by_id bigint REFERENCES ai_extractions_immo (id) ON DELETE RESTRICT,
    form_id integer REFERENCES form_definitions_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS energy_certificate_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS energy_certificate_reasons_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS energy_certificate_scopes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS energy_sources_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    measure_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    is_fossil boolean DEFAULT false,
    is_renewable boolean DEFAULT false,
    is_grid_bound boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS hot_water_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    adds_flat_rate boolean DEFAULT false,
    flat_rate_energy_source_code text REFERENCES energy_sources_immo (code) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS legal_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS energy_scales_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    usage_class_code text REFERENCES usage_classes_immo (code) ON DELETE RESTRICT,
    legal_ref text,
    source_url text,
    status_code text REFERENCES legal_statuses_immo (code) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    verified_on date,
    note text,
    CONSTRAINT chk_energy_scales_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS ventilation_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS energy_certificates_immo (
    id serial PRIMARY KEY,
    building_id integer NOT NULL REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    scope_code text DEFAULT 'whole_building' REFERENCES energy_certificate_scopes_immo (code) ON DELETE RESTRICT,
    scale_code text REFERENCES energy_scales_immo (code) ON DELETE RESTRICT,
    kind_code text REFERENCES energy_certificate_kinds_immo (code) ON DELETE RESTRICT,
    reason_code text REFERENCES energy_certificate_reasons_immo (code) ON DELETE RESTRICT,
    registry_no text,
    issuer_name text,
    issuer_qualification text,
    issuer_company text,
    building_year integer,
    heater_year integer,
    net_floor_area_an numeric(12,2),
    living_area numeric(12,2),
    units_count integer,
    hot_water_kind_code text REFERENCES hot_water_kinds_immo (code) ON DELETE RESTRICT,
    ventilation_kind text REFERENCES ventilation_kinds_immo (code) ON DELETE RESTRICT,
    has_cooling boolean,
    final_energy_kwh_m2 numeric(10,2),
    final_energy_heat_kwh_m2 numeric(10,2),
    final_energy_electricity_kwh_m2 numeric(10,2),
    pe_kwh_m2 numeric(10,2),
    co2_kg_m2 numeric(10,2),
    efficiency_class_code text,
    ht_prime numeric(8,4),
    plant_expenditure_factor numeric(8,4),
    renewable_share_pct numeric(7,4),
    vacancy_surcharge_applied boolean,
    data_basis_text text,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    ai_extraction_id bigint REFERENCES ai_extractions_immo (id) ON DELETE SET NULL,
    verified_by integer,
    verified_at timestamptz,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_energy_certificates_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS lease_steps_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE CASCADE,
    item_type_code text NOT NULL DEFAULT 'net_cold_rent' REFERENCES contract_item_types_immo (code) ON DELETE RESTRICT,
    position_no integer NOT NULL DEFAULT 1,
    step_no integer NOT NULL,
    amount numeric(14,2) NOT NULL,
    raise_amount numeric(14,2),
    amount_is_gross boolean DEFAULT false,
    tax_rate numeric(5,2),
    is_euro_amount boolean DEFAULT true,
    source_text text,
    contract_item_id integer REFERENCES contract_items_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_lease_steps_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS lease_index_clauses_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE CASCADE,
    item_type_code text NOT NULL DEFAULT 'net_cold_rent' REFERENCES contract_item_types_immo (code) ON DELETE RESTRICT,
    position_no integer NOT NULL DEFAULT 1,
    rent_model_code text NOT NULL DEFAULT 'index' REFERENCES rent_models_immo (code) ON DELETE RESTRICT,
    series_code text NOT NULL REFERENCES index_series_immo (code) ON DELETE RESTRICT,
    base_month date,
    base_value numeric(12,3),
    base_year integer,
    threshold_kind_code text DEFAULT 'none' REFERENCES index_threshold_kinds_immo (code) ON DELETE RESTRICT,
    threshold_value numeric(12,4),
    pass_through_pct numeric(7,4) DEFAULT 100,
    upwards_only boolean DEFAULT false,
    is_automatic boolean DEFAULT false,
    effective_rule_code text DEFAULT 'second_month_after_receipt' REFERENCES index_effective_rules_immo (code) ON DELETE RESTRICT,
    effective_months integer,
    lock_months integer DEFAULT 12,
    declaration_form_code text DEFAULT 'text_form' REFERENCES declaration_forms_immo (code) ON DELETE RESTRICT,
    rebase_on_adjustment boolean DEFAULT true,
    min_term_months integer,
    legal_review_on date,
    legal_review_note text,
    source_text text,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_lease_index_clauses_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS modernizations_immo (
    id serial PRIMARY KEY,
    code text,
    title text NOT NULL,
    building_id integer NOT NULL REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    modernization_type_code text NOT NULL REFERENCES modernization_types_immo (code) ON DELETE RESTRICT,
    procedure_code text NOT NULL DEFAULT 'normal' REFERENCES modernization_procedures_immo (code) ON DELETE RESTRICT,
    description text,
    allocation_metric_code text DEFAULT 'living_area' REFERENCES metric_types_immo (code) ON DELETE RESTRICT,
    announced_on date,
    announced_start date,
    announced_duration_months integer,
    announcement_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    planned_start date,
    planned_end date,
    costs_are_net boolean DEFAULT true,
    total_cost numeric(14,2),
    maintenance_share_pct numeric(7,4),
    maintenance_share_amount numeric(14,2),
    maintenance_basis_text text,
    subsidy_amount numeric(14,2),
    third_party_amount numeric(14,2),
    is_statutory_duty boolean DEFAULT false,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_modernizations_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS fixed_split_modes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS cost_principles_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS segment_modes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS cost_item_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    counts_in_settlement boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS tariff_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_default_supply boolean DEFAULT false,
    is_dynamic boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS supply_contracts_immo (
    contract_id integer PRIMARY KEY REFERENCES contracts_immo (id) ON DELETE CASCADE,
    medium_code text NOT NULL REFERENCES media_immo (code) ON DELETE RESTRICT,
    supplier_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    tariff_name text,
    tariff_type_code text REFERENCES tariff_types_immo (code) ON DELETE RESTRICT,
    customer_no text,
    contract_account text,
    malo_id text,
    melo_id text,
    network_operator_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    metering_operator_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    supply_zipcode text,
    price_guarantee_until date,
    price_guarantee_note text,
    next_notice_on date,
    next_notice_calc_on date,
    expected_quantity numeric(14,4),
    expected_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    prepayment_amount numeric(14,2),
    prepayment_interval_code text REFERENCES billing_intervals_immo (code) ON DELETE RESTRICT,
    prepayment_day integer,
    bonus_amount numeric(14,2),
    bonus_note text,
    is_green boolean DEFAULT false,
    green_label text,
    has_ht_nt boolean DEFAULT false,
    is_dynamic boolean DEFAULT false,
    dynamic_index text,
    dynamic_markup numeric(12,6),
    billing_month integer,
    invoice_address_id integer REFERENCES party_addresses_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_supply_contracts_immo_month CHECK (billing_month IS NULL OR billing_month BETWEEN 1 AND 12)
);

CREATE TABLE IF NOT EXISTS cost_items_immo (
    id serial PRIMARY KEY,
    cost_type_code text NOT NULL REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    billing_group_id integer REFERENCES billing_groups_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    title text,
    vendor_id integer REFERENCES vendor (id) ON DELETE RESTRICT,
    supply_contract_id integer REFERENCES supply_contracts_immo (contract_id) ON DELETE RESTRICT,
    source_point_id integer REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    ap_id integer REFERENCES ap (id) ON DELETE SET NULL,
    invoice_no text,
    invoice_date date,
    paid_on date,
    period_from date NOT NULL,
    period_to date NOT NULL,
    cost_principle_code text DEFAULT 'accrual_by_period' REFERENCES cost_principles_immo (code) ON DELETE RESTRICT,
    segment_mode_code text DEFAULT 'by_days' REFERENCES segment_modes_immo (code) ON DELETE RESTRICT,
    amount_net numeric(14,2),
    tax_rate numeric(5,2),
    tax_amount numeric(14,2),
    amount_gross numeric(14,2),
    input_tax_deduct_pct numeric(7,4),
    non_allocable_pct numeric(7,4),
    non_allocable_amount numeric(14,2),
    fixed_amount numeric(14,2),
    variable_amount numeric(14,2),
    fixed_split_code text REFERENCES fixed_split_modes_immo (code) ON DELETE RESTRICT,
    quantity numeric(14,4),
    quantity_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    labor_amount numeric(14,2),
    tax35a_type_code text REFERENCES tax35a_types_immo (code) ON DELETE RESTRICT,
    fuel_kwh numeric(14,2),
    co2_emission_factor numeric(12,6),
    co2_kg numeric(14,3),
    co2_price_per_t numeric(12,2),
    co2_cost_net numeric(14,2),
    co2_cost_gross numeric(14,2),
    is_provisional boolean DEFAULT false,
    status_code text NOT NULL DEFAULT 'confirmed' REFERENCES cost_item_statuses_immo (code) ON DELETE RESTRICT,
    source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    ai_extraction_id bigint REFERENCES ai_extractions_immo (id) ON DELETE SET NULL,
    is_demo boolean DEFAULT false,
    currency text DEFAULT 'EUR',
    ap_line_no integer,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_cost_items_immo_period CHECK (period_to >= period_from),
    CONSTRAINT chk_cost_items_immo_scope CHECK (num_nonnulls(plot_id, billing_group_id, building_id, unit_id) = 1),
    CONSTRAINT chk_cost_items_immo_amount CHECK (num_nonnulls(amount_net, amount_gross) >= 1)
);

CREATE TABLE IF NOT EXISTS modernization_allocations_immo (
    id serial PRIMARY KEY,
    modernization_id integer NOT NULL REFERENCES modernizations_immo (id) ON DELETE CASCADE,
    unit_id integer NOT NULL REFERENCES units_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    calculated_on date NOT NULL,
    metric_value numeric(14,4),
    metric_total numeric(14,4),
    share_pct numeric(9,6),
    allocated_cost numeric(14,2),
    maintenance_deduction numeric(14,2),
    subsidy_deduction numeric(14,2),
    eligible_cost numeric(14,2),
    rate_pct numeric(7,4),
    annual_increase numeric(14,2),
    monthly_increase numeric(14,2),
    living_area_m2 numeric(12,2),
    increase_per_m2 numeric(12,6),
    base_rent_per_m2 numeric(12,6),
    cap_per_m2 numeric(12,6),
    cap_used_per_m2 numeric(12,6),
    capped_monthly_increase numeric(14,2),
    announced_monthly_increase numeric(14,2),
    overrun_pct numeric(7,4),
    delayed_months integer DEFAULT 0,
    hardship_status_code text DEFAULT 'not_checked' REFERENCES hardship_statuses_immo (code) ON DELETE RESTRICT,
    hardship_objection_on date,
    hardship_note text,
    calculation jsonb,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS calc_profiles_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_legal boolean DEFAULT false,
    requires_confirmation boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS settlement_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_locked boolean DEFAULT false,
    is_final boolean DEFAULT false,
    allows_recalc boolean DEFAULT false,
    is_active_version boolean DEFAULT true
);

CREATE TABLE IF NOT EXISTS settlements_immo (
    id serial PRIMARY KEY,
    billing_group_id integer NOT NULL REFERENCES billing_groups_immo (id) ON DELETE RESTRICT,
    settlement_kind_code text NOT NULL REFERENCES settlement_kinds_immo (code) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    period_from date NOT NULL,
    period_to date NOT NULL,
    version_no integer NOT NULL DEFAULT 1,
    supersedes_id integer REFERENCES settlements_immo (id) ON DELETE RESTRICT,
    version_reason text,
    scenario text,
    calc_profile_code text NOT NULL DEFAULT 'legal' REFERENCES calc_profiles_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'draft' REFERENCES settlement_statuses_immo (code) ON DELETE RESTRICT,
    time_basis_code text DEFAULT 'days' REFERENCES time_bases_immo (code) ON DELETE RESTRICT,
    cost_principle_code text DEFAULT 'accrual_by_period' REFERENCES cost_principles_immo (code) ON DELETE RESTRICT,
    costs_gross boolean DEFAULT true,
    deadline_on date,
    calculated_at timestamptz,
    calculated_by integer,
    finding_blocking_count integer DEFAULT 0,
    finding_warning_count integer DEFAULT 0,
    finalized_at timestamptz,
    finalized_by integer,
    is_locked boolean DEFAULT false,
    snapshot_hash text,
    params_snapshot jsonb,
    total_costs numeric(14,2),
    total_tenant_share numeric(14,2),
    total_landlord_share numeric(14,2),
    total_prepayments numeric(14,2),
    total_balance numeric(14,2),
    is_imported boolean DEFAULT false,
    import_source text,
    import_document_id integer REFERENCES documents_immo (id) ON DELETE SET NULL,
    is_demo boolean DEFAULT false,
    currency text DEFAULT 'EUR',
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_settlements_immo_period CHECK (period_to >= period_from)
);

CREATE TABLE IF NOT EXISTS repeat_rules_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    months integer
);

CREATE TABLE IF NOT EXISTS deadline_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_open boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS recommendation_categories_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS recommendation_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_open boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS recommendation_sources_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS rule_trigger_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS market_source_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS recommendation_rules_immo (
    id serial PRIMARY KEY,
    code text NOT NULL,
    name text NOT NULL,
    category_code text NOT NULL REFERENCES recommendation_categories_immo (code) ON DELETE RESTRICT,
    trigger_kind_code text REFERENCES rule_trigger_kinds_immo (code) ON DELETE RESTRICT,
    entity_type_code text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    trigger_function text,
    params jsonb,
    default_lead_days integer,
    lead_schedule_days jsonb,
    priority_code text REFERENCES priority_levels_immo (code) ON DELETE RESTRICT,
    text_key text,
    legal_basis text,
    needs_market_data boolean DEFAULT false,
    market_param_code text,
    deadline_type_code text REFERENCES deadline_types_immo (code) ON DELETE RESTRICT,
    recurrence_code text REFERENCES repeat_rules_immo (code) ON DELETE RESTRICT,
    applies_when jsonb,
    ai_explain boolean DEFAULT true,
    is_system boolean DEFAULT false,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    source text,
    verified_on date,
    valid_from date NOT NULL,
    valid_to date,
    market_source_kind_code text REFERENCES market_source_kinds_immo (code) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_recommendation_rules_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS recommendations_immo (
    id serial PRIMARY KEY,
    source_code text NOT NULL REFERENCES recommendation_sources_immo (code) ON DELETE RESTRICT,
    rule_id integer REFERENCES recommendation_rules_immo (id) ON DELETE RESTRICT,
    ai_job_id bigint REFERENCES ai_jobs_immo (id) ON DELETE RESTRICT,
    category_code text NOT NULL REFERENCES recommendation_categories_immo (code) ON DELETE RESTRICT,
    entity_type text NOT NULL REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    entity_id bigint NOT NULL,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    title text,
    text_key text,
    text_params jsonb,
    reasoning text,
    evidence jsonb,
    amount numeric(14,2),
    saving_per_year numeric(14,2),
    currency text DEFAULT 'EUR',
    amount_basis text,
    due_on date,
    earliest_on date,
    priority_code text REFERENCES priority_levels_immo (code) ON DELETE RESTRICT,
    confidence numeric(5,4),
    ai_model text,
    needs_professional_advice boolean DEFAULT false,
    status_code text NOT NULL DEFAULT 'open' REFERENCES recommendation_statuses_immo (code) ON DELETE RESTRICT,
    snoozed_until date,
    decided_by integer,
    decided_at timestamptz,
    decision_note text,
    dedupe_key text,
    superseded_by_id integer REFERENCES recommendations_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    process_id bigint,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_recommendations_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS deadlines_immo (
    id serial PRIMARY KEY,
    entity_type text NOT NULL REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    entity_id bigint NOT NULL,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    deadline_type_code text NOT NULL DEFAULT 'follow_up' REFERENCES deadline_types_immo (code) ON DELETE RESTRICT,
    title text NOT NULL,
    description text,
    due_on date NOT NULL,
    earliest_on date,
    latest_on date,
    lead_days integer,
    remind_on date,
    repeat_rule_code text REFERENCES repeat_rules_immo (code) ON DELETE RESTRICT,
    repeat_interval integer,
    repeat_until date,
    repeat_anchor_on date,
    status_code text NOT NULL DEFAULT 'open' REFERENCES deadline_statuses_immo (code) ON DELETE RESTRICT,
    done_on date,
    done_by integer,
    done_note text,
    priority_code text REFERENCES priority_levels_immo (code) ON DELETE RESTRICT,
    amount numeric(14,2),
    legal_basis text,
    is_legal_deadline boolean DEFAULT false,
    source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    recommendation_id integer REFERENCES recommendations_immo (id) ON DELETE RESTRICT,
    assigned_employee_id integer,
    followup_id integer,
    calendar_event_id integer,
    process_id bigint,
    process_step_instance_id bigint,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS recipient_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_landlord_side boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS prepayment_modes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS delivery_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS settlement_tenants_immo (
    id serial PRIMARY KEY,
    settlement_id integer NOT NULL REFERENCES settlements_immo (id) ON DELETE CASCADE,
    unit_id integer NOT NULL REFERENCES units_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    recipient_kind_code text NOT NULL DEFAULT 'tenant' REFERENCES recipient_kinds_immo (code) ON DELETE RESTRICT,
    use_from date NOT NULL,
    use_to date NOT NULL,
    use_days integer,
    period_days integer,
    total_costs numeric(14,2),
    total_tax numeric(14,2),
    prepay_mode_code text REFERENCES prepayment_modes_immo (code) ON DELETE RESTRICT,
    prepay_target numeric(14,2),
    prepay_manual_corr numeric(14,2),
    prepay_manual_reason text,
    prepay_actual numeric(14,2),
    prepay_used numeric(14,2),
    balance numeric(14,2),
    balance_payable numeric(14,2),
    deadline_on date,
    claim_capped boolean DEFAULT false,
    cut_pct numeric(7,4),
    cut_amount numeric(14,2),
    co2_tenant_amount numeric(14,2),
    co2_landlord_amount numeric(14,2),
    tax35a_labor_amount numeric(14,2),
    new_prepay_amount numeric(14,2),
    new_prepay_from date,
    new_prepay_basis text,
    due_on date,
    delivery_status_code text DEFAULT 'pending' REFERENCES delivery_statuses_immo (code) ON DELETE RESTRICT,
    sent_on date,
    delivered_on date,
    objection_until date,
    statement_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    recipient_name text,
    recipient_address text,
    unit_label text,
    contract_no text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_settlement_tenants_immo_use CHECK (use_to >= use_from),
    CONSTRAINT chk_settlement_tenants_immo_corr CHECK (prepay_manual_corr IS NULL OR prepay_manual_corr = 0 OR char_length(btrim(coalesce(prepay_manual_reason, ''))) > 0)
);

CREATE TABLE IF NOT EXISTS receipt_rules_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    note text
);

CREATE TABLE IF NOT EXISTS dispatch_channels_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_electronic boolean DEFAULT false,
    needs_address boolean DEFAULT false,
    needs_email boolean DEFAULT false,
    satisfies_text_form boolean DEFAULT true,
    satisfies_written_form boolean DEFAULT false,
    receipt_rule_code text REFERENCES receipt_rules_immo (code) ON DELETE RESTRICT,
    note text
);

CREATE TABLE IF NOT EXISTS dispatch_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS delivery_proof_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_strength integer DEFAULT 0,
    proves_receipt boolean DEFAULT false,
    receipt_rule_code text REFERENCES receipt_rules_immo (code) ON DELETE RESTRICT,
    note text
);

CREATE TABLE IF NOT EXISTS communication_directions_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS communication_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS communication_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_written boolean DEFAULT false,
    default_channel_code text REFERENCES dispatch_channels_immo (code) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS form_requirements_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text,
    note text
);

CREATE TABLE IF NOT EXISTS letter_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    document_type_code text REFERENCES document_types_immo (code) ON DELETE RESTRICT,
    entity_type_code text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    is_legally_relevant boolean DEFAULT false,
    form_requirement_code text REFERENCES form_requirements_immo (code) ON DELETE RESTRICT,
    default_channel_code text REFERENCES dispatch_channels_immo (code) ON DELETE RESTRICT,
    recommended_proof_code text REFERENCES delivery_proof_types_immo (code) ON DELETE RESTRICT,
    deadline_type_code text REFERENCES deadline_types_immo (code) ON DELETE RESTRICT,
    legal_basis text,
    is_bulk_capable boolean DEFAULT false,
    needs_review boolean DEFAULT true,
    source text,
    verified_on date,
    note text
);

CREATE TABLE IF NOT EXISTS template_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS letter_templates_immo (
    id serial PRIMARY KEY,
    code text NOT NULL,
    name text NOT NULL,
    letter_type_code text REFERENCES letter_types_immo (code) ON DELETE RESTRICT,
    template_kind_code text NOT NULL DEFAULT 'letter' REFERENCES template_kinds_immo (code) ON DELETE RESTRICT,
    language text NOT NULL DEFAULT 'de',
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    subject text,
    body text,
    latex_template text,
    attachments_spec jsonb,
    placeholders_used jsonb,
    requires_form_code text REFERENCES form_requirements_immo (code) ON DELETE RESTRICT,
    is_reviewed boolean DEFAULT false,
    reviewed_on date,
    reviewed_by text,
    legal_basis text,
    source text,
    is_system boolean DEFAULT false,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_letter_templates_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS communication_batches_immo (
    id serial PRIMARY KEY,
    title text NOT NULL,
    letter_type_code text REFERENCES letter_types_immo (code) ON DELETE RESTRICT,
    template_id integer REFERENCES letter_templates_immo (id) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    selection jsonb,
    recipient_count integer,
    status_code text NOT NULL DEFAULT 'draft' REFERENCES communication_statuses_immo (code) ON DELETE RESTRICT,
    planned_at timestamptz,
    executed_at timestamptz,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS communications_immo (
    id bigserial PRIMARY KEY,
    direction_code text NOT NULL REFERENCES communication_directions_immo (code) ON DELETE RESTRICT,
    type_code text NOT NULL REFERENCES communication_types_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'draft' REFERENCES communication_statuses_immo (code) ON DELETE RESTRICT,
    subject text,
    body_text text,
    body_html text,
    letter_type_code text REFERENCES letter_types_immo (code) ON DELETE RESTRICT,
    template_id integer REFERENCES letter_templates_immo (id) ON DELETE RESTRICT,
    batch_id integer REFERENCES communication_batches_immo (id) ON DELETE RESTRICT,
    thread_id bigint REFERENCES communications_immo (id) ON DELETE RESTRICT,
    in_reply_to_id bigint REFERENCES communications_immo (id) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    sender_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    sender_name text,
    recipient_summary text,
    occurred_at timestamptz NOT NULL DEFAULT now(),
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    email_message_id text,
    email_journal_id integer,
    ai_drafted boolean DEFAULT false,
    ai_job_id bigint REFERENCES ai_jobs_immo (id) ON DELETE RESTRICT,
    is_legally_relevant boolean DEFAULT false,
    answer_due_on date,
    deadline_id integer REFERENCES deadlines_immo (id) ON DELETE RESTRICT,
    language text REFERENCES languages_immo (code) ON DELETE RESTRICT,
    read_at timestamptz,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS dispatches_immo (
    id bigserial PRIMARY KEY,
    entity_type text NOT NULL REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    entity_id bigint NOT NULL,
    settlement_id integer REFERENCES settlements_immo (id) ON DELETE RESTRICT,
    settlement_revision integer,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    communication_id bigint REFERENCES communications_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    document_sha256 text,
    channel_code text NOT NULL REFERENCES dispatch_channels_immo (code) ON DELETE RESTRICT,
    provider text,
    status_code text NOT NULL DEFAULT 'draft' REFERENCES dispatch_statuses_immo (code) ON DELETE RESTRICT,
    recipient_name text,
    recipient_email text,
    recipient_address text,
    recipient_country text DEFAULT 'DE',
    recipient_address_id integer REFERENCES party_addresses_immo (id) ON DELETE RESTRICT,
    subject text,
    body_snapshot text,
    registered_service text,
    color boolean,
    duplex boolean,
    pages integer,
    provider_job_id text,
    provider_status text,
    tracking_code text,
    tracking_status text,
    cost_net numeric(14,2),
    cost_gross numeric(14,2),
    cost_chargeable boolean DEFAULT false,
    sent_at timestamptz,
    delivered_at timestamptz,
    legal_receipt_at timestamptz,
    legal_receipt_basis text,
    delivery_proof_code text REFERENCES delivery_proof_types_immo (code) ON DELETE RESTRICT,
    proof_reference text,
    proof_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    witness_name text,
    read_at timestamptz,
    deadline_date date,
    deadline_id integer REFERENCES deadlines_immo (id) ON DELETE RESTRICT,
    postal_dispatch_id integer,
    email_journal_id integer,
    error text,
    retry_of_id bigint REFERENCES dispatches_immo (id) ON DELETE RESTRICT,
    employee_id integer,
    is_demo boolean DEFAULT false,
    settlement_tenant_id integer REFERENCES settlement_tenants_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS rent_increases_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    increase_kind_code text NOT NULL REFERENCES increase_kinds_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'draft' REFERENCES increase_statuses_immo (code) ON DELETE RESTRICT,
    item_type_code text DEFAULT 'net_cold_rent' REFERENCES contract_item_types_immo (code) ON DELETE RESTRICT,
    position_no integer DEFAULT 1,
    settlement_kind_code text REFERENCES settlement_kinds_immo (code) ON DELETE RESTRICT,
    supersedes_id integer REFERENCES rent_increases_immo (id) ON DELETE RESTRICT,
    calculated_on date,
    old_amount numeric(14,2),
    requested_amount numeric(14,2),
    approved_amount numeric(14,2),
    increase_amount numeric(14,2),
    increase_pct numeric(7,4),
    area_m2 numeric(12,2),
    old_per_m2 numeric(12,4),
    requested_per_m2 numeric(12,4),
    anchor_on date,
    earliest_receipt_on date,
    earliest_effective_from date,
    drafted_on date,
    dispatched_on date,
    received_on date,
    delivery_note text,
    requested_effective_from date,
    effective_from date,
    consent_deadline date,
    consent_received_on date,
    suit_deadline date,
    special_termination_until date,
    special_termination_end date,
    withdrawn_on date,
    withdrawal_reason text,
    cap_pct numeric(7,4),
    cap_base_date date,
    cap_base_rent numeric(14,2),
    cap_max_rent numeric(14,2),
    comparative_rent_id integer REFERENCES comparative_rents_immo (id) ON DELETE RESTRICT,
    comparative_per_m2 numeric(12,4),
    comparative_max_rent numeric(14,2),
    limit_reason_code text REFERENCES limit_reasons_immo (code) ON DELETE RESTRICT,
    third_party_deduction_annual numeric(14,2),
    justification_means_code text REFERENCES justification_means_immo (code) ON DELETE RESTRICT,
    justification_text text,
    justification_ref text,
    qualified_data_provided boolean,
    lease_index_clause_id integer REFERENCES lease_index_clauses_immo (id) ON DELETE RESTRICT,
    index_base_month date,
    index_base_value numeric(12,3),
    index_new_month date,
    index_new_value numeric(12,3),
    index_change_pct numeric(9,4),
    index_change_points numeric(12,3),
    lease_step_id integer REFERENCES lease_steps_immo (id) ON DELETE RESTRICT,
    modernization_allocation_id integer REFERENCES modernization_allocations_immo (id) ON DELETE RESTRICT,
    settlement_id integer REFERENCES settlements_immo (id) ON DELETE RESTRICT,
    predecessor_item_id integer REFERENCES contract_items_immo (id) ON DELETE RESTRICT,
    resulting_item_id integer REFERENCES contract_items_immo (id) ON DELETE RESTRICT,
    applied_at timestamptz,
    applied_by integer,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    dispatch_id bigint REFERENCES dispatches_immo (id) ON DELETE RESTRICT,
    deadline_id integer REFERENCES deadlines_immo (id) ON DELETE SET NULL,
    calculation jsonb,
    legal_snapshot jsonb,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_rent_increases_immo_supersedes CHECK (supersedes_id IS NULL OR supersedes_id <> id)
);

CREATE TABLE IF NOT EXISTS deposits_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    deposit_kind_code text NOT NULL DEFAULT 'cash' REFERENCES deposit_kinds_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'agreed' REFERENCES deposit_statuses_immo (code) ON DELETE RESTRICT,
    amount_agreed numeric(14,2) NOT NULL DEFAULT 0,
    basis_months numeric(5,2),
    basis_rent_amount numeric(14,2),
    legal_max_amount numeric(14,2),
    installments_count integer DEFAULT 1,
    is_interest_bearing boolean DEFAULT true,
    interest_rate_pct numeric(7,4),
    deposit_account_id integer REFERENCES party_bank_accounts_immo (id) ON DELETE RESTRICT,
    erp_bank_account_id integer REFERENCES bank_accounts (id) ON DELETE RESTRICT,
    account_note text,
    guarantor_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    guarantee_ref text,
    guarantee_valid_until date,
    guarantee_limit numeric(14,2),
    agreed_on date,
    received_in_full_on date,
    final_statement_on date,
    final_statement_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    currency text DEFAULT 'EUR',
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_deposits_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS vat_treatments_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_taxable boolean DEFAULT false,
    default_rate numeric(5,2),
    legal_ref text
);

CREATE TABLE IF NOT EXISTS account_roles_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_income_account boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS charge_origins_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS charge_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    blocks_dunning boolean DEFAULT false,
    counts_as_receivable boolean DEFAULT true
);

CREATE TABLE IF NOT EXISTS charge_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    direction_code text REFERENCES contract_directions_immo (code) ON DELETE RESTRICT,
    is_revenue boolean DEFAULT true,
    is_credit boolean DEFAULT false,
    default_account_role_code text REFERENCES account_roles_immo (code) ON DELETE RESTRICT,
    pl_category_code text REFERENCES pl_categories_immo (code) ON DELETE RESTRICT,
    include_in_settlement boolean DEFAULT false,
    counts_for_arrears boolean DEFAULT true,
    interest_bearing boolean DEFAULT true,
    allocation_rank integer DEFAULT 100
);

CREATE TABLE IF NOT EXISTS chart_frameworks_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS posting_profiles_immo (
    id serial PRIMARY KEY,
    framework_code text REFERENCES chart_frameworks_immo (code) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    contract_type_code text REFERENCES contract_types_immo (code) ON DELETE RESTRICT,
    item_type_code text REFERENCES contract_item_types_immo (code) ON DELETE RESTRICT,
    charge_kind_code text REFERENCES charge_kinds_immo (code) ON DELETE RESTRICT,
    account_role_code text NOT NULL REFERENCES account_roles_immo (code) ON DELETE RESTRICT,
    vat_treatment_code text REFERENCES vat_treatments_immo (code) ON DELETE RESTRICT,
    vat_option_only boolean DEFAULT false,
    chart_accno text,
    chart_id integer REFERENCES chart (id) ON DELETE RESTRICT,
    tax_id integer REFERENCES tax (id) ON DELETE RESTRICT,
    tax_rate numeric(5,2),
    priority integer DEFAULT 100,
    source text,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_posting_profiles_immo_scope CHECK (num_nonnulls(owner_id, plot_id, building_id, unit_id, contract_id) <= 1),
    CONSTRAINT chk_posting_profiles_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS sepa_schemes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS sepa_mandates_immo (
    id serial PRIMARY KEY,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    mandate_ref text NOT NULL,
    creditor_id text,
    iban text NOT NULL,
    bic text,
    account_holder text,
    scheme_code text REFERENCES sepa_schemes_immo (code) ON DELETE RESTRICT,
    signed_on date,
    first_used_on date,
    last_used_on date,
    revoked_on date,
    erp_sepa_mandate_id integer,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_sepa_mandates_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS payment_plan_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS payment_plan_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS payment_plans_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    debtor_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    kind_code text NOT NULL REFERENCES payment_plan_kinds_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'active' REFERENCES payment_plan_statuses_immo (code) ON DELETE RESTRICT,
    principal_amount numeric(14,2),
    installment_amount numeric(14,2),
    interval_code text REFERENCES billing_intervals_immo (code) ON DELETE RESTRICT,
    first_due_date date,
    interest_rate_pct numeric(7,4),
    agreed_on date,
    signed_by_debtor boolean DEFAULT false,
    forfeits_on_default boolean DEFAULT false,
    default_after_missed integer,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_payment_plans_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS charge_run_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS charge_runs_immo (
    id serial PRIMARY KEY,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    period_from date NOT NULL,
    period_to date NOT NULL,
    horizon_until date,
    status_code text NOT NULL DEFAULT 'planned' REFERENCES charge_run_statuses_immo (code) ON DELETE RESTRICT,
    is_dry_run boolean DEFAULT false,
    charges_created integer DEFAULT 0,
    charges_skipped integer DEFAULT 0,
    total_gross numeric(14,2),
    started_at timestamptz,
    finished_at timestamptz,
    error_text text,
    params jsonb,
    employee_id integer,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_charge_runs_immo_period CHECK (period_to >= period_from)
);

CREATE TABLE IF NOT EXISTS dunning_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS dunning_levels_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    level_no integer,
    days_after_due integer,
    default_fee numeric(14,2) DEFAULT 0,
    sets_default boolean DEFAULT false,
    interest_applies boolean DEFAULT true,
    is_warning boolean DEFAULT false,
    needs_proof_of_delivery boolean DEFAULT false,
    template_code text,
    legal_ref text,
    template_id integer REFERENCES letter_templates_immo (id) ON DELETE SET NULL
);

CREATE TABLE IF NOT EXISTS late_interest_rules_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    spread_pct numeric(7,4),
    flat_fee numeric(14,2),
    debtor_is_consumer boolean,
    legal_ref text,
    source text,
    verified_on date,
    valid_from date NOT NULL,
    valid_to date,
    CONSTRAINT chk_late_interest_rules_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS dunnings_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    debtor_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    level_code text NOT NULL REFERENCES dunning_levels_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'draft' REFERENCES dunning_statuses_immo (code) ON DELETE RESTRICT,
    previous_dunning_id integer REFERENCES dunnings_immo (id) ON DELETE RESTRICT,
    dunning_date date,
    pay_by_date date,
    principal_amount numeric(14,2),
    interest_amount numeric(14,2),
    fee_amount numeric(14,2),
    total_amount numeric(14,2),
    interest_rule_code text REFERENCES late_interest_rules_immo (code) ON DELETE RESTRICT,
    base_rate_pct numeric(7,4),
    interest_rate_pct numeric(7,4),
    interest_to date,
    debtor_is_consumer boolean,
    arrears_months numeric(7,2),
    termination_threshold_reached boolean,
    payment_plan_id integer REFERENCES payment_plans_immo (id) ON DELETE RESTRICT,
    dispatch_id bigint REFERENCES dispatches_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    issued_by integer,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS charges_immo (
    id bigserial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    contract_item_id integer REFERENCES contract_items_immo (id) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    direction_code text NOT NULL REFERENCES contract_directions_immo (code) ON DELETE RESTRICT,
    charge_kind_code text NOT NULL REFERENCES charge_kinds_immo (code) ON DELETE RESTRICT,
    origin_code text NOT NULL DEFAULT 'run' REFERENCES charge_origins_immo (code) ON DELETE RESTRICT,
    run_id integer REFERENCES charge_runs_immo (id) ON DELETE RESTRICT,
    settlement_id integer REFERENCES settlements_immo (id) ON DELETE RESTRICT,
    dunning_id integer REFERENCES dunnings_immo (id) ON DELETE RESTRICT,
    deposit_id integer REFERENCES deposits_immo (id) ON DELETE RESTRICT,
    payment_plan_id integer REFERENCES payment_plans_immo (id) ON DELETE RESTRICT,
    period_from date NOT NULL,
    period_to date NOT NULL,
    due_date date NOT NULL,
    factor numeric(12,6) DEFAULT 1,
    net_amount numeric(14,2),
    tax_rate numeric(5,2),
    tax_amount numeric(14,2),
    gross_amount numeric(14,2) NOT NULL,
    currency text DEFAULT 'EUR',
    vat_treatment_code text REFERENCES vat_treatments_immo (code) ON DELETE RESTRICT,
    account_role_code text REFERENCES account_roles_immo (code) ON DELETE RESTRICT,
    posting_profile_id integer REFERENCES posting_profiles_immo (id) ON DELETE RESTRICT,
    chart_accno text,
    chart_id integer REFERENCES chart (id) ON DELETE RESTRICT,
    tax_id integer REFERENCES tax (id) ON DELETE RESTRICT,
    pl_category_code text REFERENCES pl_categories_immo (code) ON DELETE RESTRICT,
    tax_year integer,
    status_code text NOT NULL DEFAULT 'open' REFERENCES charge_statuses_immo (code) ON DELETE RESTRICT,
    status_reason text,
    reverses_charge_id bigint REFERENCES charges_immo (id) ON DELETE RESTRICT,
    cancelled_at timestamptz,
    cancelled_by integer,
    cancel_reason text,
    allocated_amount numeric(14,2) DEFAULT 0,
    settled_on date,
    allocation_rank integer,
    in_default_since date,
    reference_text text,
    end_to_end_id text,
    sepa_mandate_id integer REFERENCES sepa_mandates_immo (id) ON DELETE RESTRICT,
    sepa_export_id integer,
    ar_id integer REFERENCES ar (id) ON DELETE SET NULL,
    accrual_gl_id integer REFERENCES gl (id) ON DELETE SET NULL,
    source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_charges_immo_period CHECK (period_to >= period_from),
    CONSTRAINT chk_charges_immo_self CHECK (reverses_charge_id IS NULL OR reverses_charge_id <> id)
);

CREATE TABLE IF NOT EXISTS payment_sources_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_cash boolean DEFAULT true,
    needs_bank_transaction boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS payment_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS match_methods_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    base_confidence numeric(5,4)
);

CREATE TABLE IF NOT EXISTS payer_roles_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS payer_accounts_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    payer_role_code text NOT NULL REFERENCES payer_roles_immo (code) ON DELETE RESTRICT,
    iban text,
    bic text,
    holder_name text,
    name_pattern text,
    purpose_pattern text,
    reference_text text,
    mandate_ref text,
    expected_amount numeric(14,2),
    share_pct numeric(7,4),
    commitment_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    is_learned boolean DEFAULT false,
    hit_count integer DEFAULT 0,
    last_hit_at timestamptz,
    source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_payer_accounts_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS payments_immo (
    id bigserial PRIMARY KEY,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    payer_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    payer_role_code text REFERENCES payer_roles_immo (code) ON DELETE RESTRICT,
    payer_account_id integer REFERENCES payer_accounts_immo (id) ON DELETE RESTRICT,
    direction_code text NOT NULL REFERENCES contract_directions_immo (code) ON DELETE RESTRICT,
    source_code text NOT NULL DEFAULT 'bank' REFERENCES payment_sources_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'recorded' REFERENCES payment_statuses_immo (code) ON DELETE RESTRICT,
    bank_transaction_id integer,
    bank_account_id integer REFERENCES bank_accounts (id) ON DELETE RESTRICT,
    counterparty_iban text,
    counterparty_name text,
    purpose_text text,
    end_to_end_id text,
    transdate date NOT NULL,
    value_date date,
    amount numeric(14,2) NOT NULL,
    currency text DEFAULT 'EUR',
    unallocated_amount numeric(14,2) DEFAULT 0,
    match_method_code text REFERENCES match_methods_immo (code) ON DELETE RESTRICT,
    confidence numeric(5,4),
    suggestion_id bigint,
    posting_mode_code text REFERENCES posting_modes_immo (code) ON DELETE RESTRICT,
    gl_id integer REFERENCES gl (id) ON DELETE SET NULL,
    bank_booking_ref text,
    tax_year integer,
    payment_plan_id integer REFERENCES payment_plans_immo (id) ON DELETE RESTRICT,
    is_chargeback boolean DEFAULT false,
    reversal_of_payment_id bigint REFERENCES payments_immo (id) ON DELETE RESTRICT,
    booked_at timestamptz,
    booked_by integer,
    reversed_at timestamptz,
    reversed_by integer,
    reverse_reason text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_payments_immo_self CHECK (reversal_of_payment_id IS NULL OR reversal_of_payment_id <> id)
);

CREATE TABLE IF NOT EXISTS meter_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    medium_code text NOT NULL REFERENCES media_immo (code) ON DELETE RESTRICT,
    default_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    default_measure_mode_code text REFERENCES measure_modes_immo (code) ON DELETE RESTRICT,
    calibration_years integer,
    calibration_required boolean DEFAULT false,
    rule_ref text,
    default_digits integer,
    is_heat_cost_allocator boolean DEFAULT false,
    supports_remote_read boolean DEFAULT false,
    source text,
    verified_on date,
    note text
);

CREATE TABLE IF NOT EXISTS meter_devices_immo (
    id serial PRIMARY KEY,
    meter_point_id integer NOT NULL REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    meter_type_code text REFERENCES meter_types_immo (code) ON DELETE RESTRICT,
    serial_no text,
    manufacturer text,
    model text,
    factor numeric(14,6) NOT NULL DEFAULT 1,
    digits integer,
    decimal_digits integer,
    calibration_year integer,
    calibration_years integer,
    calibration_valid_until date,
    rental_cost numeric(14,2),
    rental_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    remote_readable boolean DEFAULT false,
    smgw_ready boolean,
    battery_until date,
    is_tank boolean DEFAULT false,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_meter_devices_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS compliance_severities_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    level integer DEFAULT 0,
    blocks_finalize boolean DEFAULT false,
    requires_confirmation boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS compliance_finding_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    counts_as_open boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS module_roles_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    description text,
    is_portal boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS legal_areas_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS source_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    usable boolean DEFAULT true,
    needs_review boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS param_data_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    value_column text,
    is_numeric boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS legal_param_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    area_code text NOT NULL REFERENCES legal_areas_immo (code) ON DELETE RESTRICT,
    data_type_code text NOT NULL REFERENCES param_data_types_immo (code) ON DELETE RESTRICT,
    unit text,
    legal_ref text,
    description text,
    region_level_code text REFERENCES region_types_immo (code) ON DELETE RESTRICT,
    key_label text,
    default_value text,
    min_value numeric(18,6),
    max_value numeric(18,6),
    review_months integer DEFAULT 12,
    seed_revision integer DEFAULT 1
);

CREATE TABLE IF NOT EXISTS compliance_rules_immo (
    id serial PRIMARY KEY,
    code text NOT NULL,
    name text NOT NULL,
    description text,
    area_code text NOT NULL REFERENCES legal_areas_immo (code) ON DELETE RESTRICT,
    legal_ref text,
    legal_ref_url text,
    severity_code text NOT NULL REFERENCES compliance_severities_immo (code) ON DELETE RESTRICT,
    applies_to_entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    rule_function text,
    params jsonb,
    consequence text,
    consequence_param_code text REFERENCES legal_param_types_immo (code) ON DELETE RESTRICT,
    is_deviation boolean DEFAULT false,
    requires_reason boolean DEFAULT true,
    can_be_disabled boolean DEFAULT false,
    run_on_save boolean DEFAULT false,
    run_on_finalize boolean DEFAULT true,
    run_on_send boolean DEFAULT false,
    valid_from date NOT NULL,
    valid_to date,
    source_name text,
    verified_on date,
    status_code text NOT NULL DEFAULT 'to_verify' REFERENCES source_statuses_immo (code) ON DELETE RESTRICT,
    is_system boolean DEFAULT false,
    seed_revision integer DEFAULT 0,
    active boolean DEFAULT true,
    sort integer DEFAULT 0,
    client_disabled boolean DEFAULT false,
    client_disabled_reason text,
    client_disabled_by integer,
    client_disabled_at timestamptz,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_compliance_rules_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS compliance_runs_immo (
    id bigserial PRIMARY KEY,
    entity_type text NOT NULL REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    entity_id bigint NOT NULL,
    trigger_code text DEFAULT 'manual',
    context jsonb,
    run_at timestamptz DEFAULT now(),
    run_by integer,
    rules_checked integer DEFAULT 0,
    blocking_count integer DEFAULT 0,
    warning_open_count integer DEFAULT 0,
    warning_confirmed_count integer DEFAULT 0,
    info_count integer DEFAULT 0,
    can_finalize boolean DEFAULT false,
    ruleset_revision integer,
    duration_ms integer,
    note text
);

CREATE TABLE IF NOT EXISTS compliance_findings_immo (
    id bigserial PRIMARY KEY,
    rule_id integer NOT NULL REFERENCES compliance_rules_immo (id) ON DELETE RESTRICT,
    rule_code text NOT NULL,
    entity_type text NOT NULL REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    entity_id bigint NOT NULL,
    subject_entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    subject_entity_id bigint,
    fingerprint text NOT NULL,
    severity_code text NOT NULL REFERENCES compliance_severities_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'open' REFERENCES compliance_finding_statuses_immo (code) ON DELETE RESTRICT,
    message text NOT NULL,
    details jsonb,
    legal_ref text,
    consequence text,
    is_deviation boolean DEFAULT false,
    first_run_id bigint REFERENCES compliance_runs_immo (id) ON DELETE SET NULL,
    last_run_id bigint REFERENCES compliance_runs_immo (id) ON DELETE SET NULL,
    detected_at timestamptz DEFAULT now(),
    last_seen_at timestamptz,
    resolved_at timestamptz,
    confirmed_by integer,
    confirmed_at timestamptz,
    confirmation_reason text,
    confirmation_role_code text REFERENCES module_roles_immo (code) ON DELETE RESTRICT,
    print_in_document boolean DEFAULT false,
    blocks_finalize boolean DEFAULT false,
    cost_type_code text REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    meter_point_id integer REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    period_from date,
    period_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_compliance_findings_immo_period CHECK (period_to IS NULL OR period_from IS NULL OR period_to >= period_from)
);

CREATE TABLE IF NOT EXISTS priorities_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS cost_bearers_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_internal boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS warranty_bases_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    months integer,
    legal_ref text,
    status_code text REFERENCES legal_statuses_immo (code) ON DELETE RESTRICT,
    verified_on date,
    note text
);

CREATE TABLE IF NOT EXISTS trades_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    default_warranty_basis_code text REFERENCES warranty_bases_immo (code) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS defect_categories_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    default_trade_code text REFERENCES trades_immo (code) ON DELETE RESTRICT,
    default_priority_code text REFERENCES priorities_immo (code) ON DELETE RESTRICT,
    is_emergency boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS defect_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS defect_causes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    default_cost_bearer_code text REFERENCES cost_bearers_immo (code) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS cost_treatments_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text,
    status_code text REFERENCES legal_statuses_immo (code) ON DELETE RESTRICT,
    verified_on date
);

CREATE TABLE IF NOT EXISTS work_order_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_maintenance boolean DEFAULT false,
    is_modernization boolean DEFAULT false,
    typically_recoverable boolean,
    default_cost_treatment_code text REFERENCES cost_treatments_immo (code) ON DELETE RESTRICT,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS work_order_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false,
    is_cost_relevant boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS obligation_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS obligation_categories_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS schedule_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS obligation_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    category_code text REFERENCES obligation_categories_immo (code) ON DELETE RESTRICT,
    target_entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    schedule_kind_code text REFERENCES schedule_kinds_immo (code) ON DELETE RESTRICT,
    interval_months integer,
    interval_months_alt integer,
    interval_alt_note text,
    fixed_due_on date,
    event_days integer,
    grace_months integer,
    cutoff_before_on date,
    cutoff_due_on date,
    lead_days integer DEFAULT 0,
    legal_ref text,
    is_mandatory boolean DEFAULT true,
    region_code text REFERENCES regions_immo (code) ON DELETE RESTRICT,
    scope_note text,
    applies_if jsonb,
    recoverable_default boolean,
    betrkv_no text,
    recoverable_note text,
    status_code text REFERENCES legal_statuses_immo (code) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    source_url text,
    verified_on date,
    note text,
    CONSTRAINT chk_obligation_types_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS obligations_immo (
    id serial PRIMARY KEY,
    obligation_type_code text NOT NULL REFERENCES obligation_types_immo (code) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    asset_id integer REFERENCES assets_immo (id) ON DELETE RESTRICT,
    meter_device_id integer REFERENCES meter_devices_immo (id) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'active' REFERENCES obligation_statuses_immo (code) ON DELETE RESTRICT,
    interval_months integer,
    lead_days integer,
    anchor_month integer,
    anchor_day integer,
    last_done_on date,
    next_due_on date,
    due_basis text,
    responsible_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    vendor_id integer REFERENCES vendor (id) ON DELETE RESTRICT,
    service_contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    source_contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    cost_type_code text REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    is_recoverable boolean,
    not_applicable_reason text,
    is_auto_created boolean DEFAULT false,
    valid_from date NOT NULL,
    valid_to date,
    process_template_code text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_obligations_immo_anchor CHECK (num_nonnulls(plot_id, building_id, unit_id, asset_id) >= 1),
    CONSTRAINT chk_obligations_immo_anchor_month CHECK (anchor_month IS NULL OR anchor_month BETWEEN 1 AND 12),
    CONSTRAINT chk_obligations_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS work_orders_immo (
    id serial PRIMARY KEY,
    order_no text,
    title text NOT NULL,
    description text,
    kind_code text NOT NULL REFERENCES work_order_kinds_immo (code) ON DELETE RESTRICT,
    trade_code text REFERENCES trades_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'draft' REFERENCES work_order_statuses_immo (code) ON DELETE RESTRICT,
    priority_code text REFERENCES priorities_immo (code) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    asset_id integer REFERENCES assets_immo (id) ON DELETE RESTRICT,
    obligation_id integer REFERENCES obligations_immo (id) ON DELETE RESTRICT,
    vendor_id integer REFERENCES vendor (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    requested_by_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    requested_on date,
    approved_on date,
    approved_by integer,
    planned_from date,
    planned_to date,
    executed_from date,
    executed_to date,
    accepted_on date,
    budget_amount numeric(14,2),
    final_amount numeric(14,2),
    labor_amount numeric(14,2),
    tax_rate numeric(5,2),
    currency text DEFAULT 'EUR',
    ap_id integer REFERENCES ap (id) ON DELETE SET NULL,
    cost_item_id integer REFERENCES cost_items_immo (id) ON DELETE RESTRICT,
    cost_bearer_code text REFERENCES cost_bearers_immo (code) ON DELETE RESTRICT,
    tenant_share_pct numeric(7,4),
    is_recoverable boolean,
    cost_type_code text REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    cost_treatment_code text REFERENCES cost_treatments_immo (code) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_work_orders_immo_anchor CHECK (num_nonnulls(plot_id, building_id, unit_id, asset_id) >= 1),
    CONSTRAINT chk_work_orders_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_work_orders_immo_planned_to CHECK (planned_to IS NULL OR planned_from IS NULL OR planned_to >= planned_from),
    CONSTRAINT chk_work_orders_immo_executed_to CHECK (executed_to IS NULL OR executed_from IS NULL OR executed_to >= executed_from)
);

CREATE TABLE IF NOT EXISTS warranty_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS warranties_immo (
    id serial PRIMARY KEY,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    asset_id integer REFERENCES assets_immo (id) ON DELETE RESTRICT,
    trade_code text REFERENCES trades_immo (code) ON DELETE RESTRICT,
    vendor_id integer REFERENCES vendor (id) ON DELETE RESTRICT,
    work_order_id integer REFERENCES work_orders_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    ap_id integer REFERENCES ap (id) ON DELETE SET NULL,
    description text,
    basis_code text REFERENCES warranty_bases_immo (code) ON DELETE RESTRICT,
    months integer,
    status_code text NOT NULL DEFAULT 'running' REFERENCES warranty_statuses_immo (code) ON DELETE RESTRICT,
    defect_notified_on date,
    extended_to date,
    retention_amount numeric(14,2),
    retention_released_on date,
    guarantee_until date,
    guarantee_kind text,
    reminded_at date,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_warranties_immo_anchor CHECK (num_nonnulls(plot_id, building_id, unit_id, asset_id) >= 1),
    CONSTRAINT chk_warranties_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS defects_immo (
    id serial PRIMARY KEY,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    room_id integer REFERENCES rooms_immo (id) ON DELETE RESTRICT,
    asset_id integer REFERENCES assets_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    reported_by_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    reported_on date NOT NULL,
    reported_via_code text REFERENCES contact_types_immo (code) ON DELETE RESTRICT,
    category_code text NOT NULL REFERENCES defect_categories_immo (code) ON DELETE RESTRICT,
    title text NOT NULL,
    description text,
    cause_code text REFERENCES defect_causes_immo (code) ON DELETE RESTRICT,
    priority_code text REFERENCES priorities_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'reported' REFERENCES defect_statuses_immo (code) ON DELETE RESTRICT,
    acknowledged_on date,
    response_due_on date,
    remedy_due_on date,
    remedied_on date,
    cost_bearer_code text REFERENCES cost_bearers_immo (code) ON DELETE RESTRICT,
    work_order_id integer REFERENCES work_orders_immo (id) ON DELETE RESTRICT,
    warranty_id integer REFERENCES warranties_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_defects_immo_anchor CHECK (num_nonnulls(building_id, unit_id, asset_id) >= 1)
);

CREATE TABLE IF NOT EXISTS depreciation_methods_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text,
    is_declining boolean DEFAULT false,
    is_additional boolean DEFAULT false,
    uses_rate boolean DEFAULT true,
    uses_useful_life boolean DEFAULT false,
    monthly_prorata boolean DEFAULT true,
    formula_key text,
    description text,
    note text
);

CREATE TABLE IF NOT EXISTS depreciation_asset_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_depreciable boolean DEFAULT true,
    is_real_estate boolean DEFAULT false,
    default_method_code text REFERENCES depreciation_methods_immo (code) ON DELETE RESTRICT,
    default_useful_life_years integer,
    legal_ref text,
    description text
);

CREATE TABLE IF NOT EXISTS acquisition_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_onerous boolean DEFAULT true,
    is_disposal boolean DEFAULT false,
    takes_over_predecessor_values boolean DEFAULT false,
    grest_applicable boolean DEFAULT true,
    legal_ref text,
    note text
);

CREATE TABLE IF NOT EXISTS acquisition_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS acquisition_split_methods_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    description text
);

CREATE TABLE IF NOT EXISTS grest_exemptions_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text,
    description text,
    note text
);

CREATE TABLE IF NOT EXISTS acquisitions_immo (
    id serial PRIMARY KEY,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    acquisition_kind_code text NOT NULL REFERENCES acquisition_kinds_immo (code) ON DELETE RESTRICT,
    status_code text DEFAULT 'signed' REFERENCES acquisition_statuses_immo (code) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    title text,
    counterparty_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    counterparty_is_public_body boolean DEFAULT false,
    notary_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    deed_no text,
    deed_date date,
    acquisition_date date,
    transfer_date date,
    auflassung_date date,
    priority_notice_date date,
    ownership_registered_on date,
    share_numerator integer NOT NULL DEFAULT 1,
    share_denominator integer NOT NULL DEFAULT 1,
    purchase_price numeric(14,2),
    price_land numeric(14,2),
    price_building numeric(14,2),
    price_outdoor numeric(14,2),
    price_inventory numeric(14,2),
    split_method_code text REFERENCES acquisition_split_methods_immo (code) ON DELETE RESTRICT,
    split_source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    split_note text,
    other_consideration_value numeric(14,2),
    other_consideration_note text,
    price_due_on date,
    payment_terms text,
    uses_notary_escrow boolean DEFAULT false,
    has_financing_power_of_attorney boolean DEFAULT false,
    takes_over_leases boolean DEFAULT false,
    deposit_taken_over_amount numeric(14,2),
    arrears_taken_over_amount numeric(14,2),
    has_preemption_right boolean DEFAULT false,
    has_repurchase_right boolean DEFAULT false,
    special_agreements text,
    grest_region_code text REFERENCES regions_immo (code) ON DELETE RESTRICT,
    grest_exemption_code text REFERENCES grest_exemptions_immo (code) ON DELETE RESTRICT,
    predecessor_acquisition_id integer REFERENCES acquisitions_immo (id) ON DELETE RESTRICT,
    disposed_acquisition_id integer REFERENCES acquisitions_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    is_demo boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_acquisitions_immo_share CHECK (share_denominator > 0 AND share_numerator > 0),
    CONSTRAINT chk_acquisitions_immo_price CHECK (purchase_price IS NULL OR purchase_price >= 0)
);

CREATE TABLE IF NOT EXISTS expenditure_classes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_immediately_deductible boolean DEFAULT false,
    can_distribute boolean DEFAULT false,
    creates_depreciation_base boolean DEFAULT false,
    counts_for_ank_15pct boolean DEFAULT false,
    depreciation_asset_type_code text REFERENCES depreciation_asset_types_immo (code) ON DELETE RESTRICT,
    legal_ref text,
    description text
);

CREATE TABLE IF NOT EXISTS capital_expenditures_immo (
    id serial PRIMARY KEY,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    asset_id integer REFERENCES assets_immo (id) ON DELETE RESTRICT,
    title text NOT NULL,
    description text,
    performed_from date,
    performed_to date,
    invoice_date date,
    paid_on date,
    amount_net numeric(14,2),
    vat_amount numeric(14,2),
    vat_deductible boolean DEFAULT false,
    amount_gross numeric(14,2),
    subsidy_amount numeric(14,2),
    class_code text DEFAULT 'immediate_deduction' REFERENCES expenditure_classes_immo (code) ON DELETE RESTRICT,
    suggested_class_code text REFERENCES expenditure_classes_immo (code) ON DELETE RESTRICT,
    classification_source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    is_recurring_maintenance boolean DEFAULT false,
    is_extension boolean DEFAULT false,
    distribution_years integer,
    distribution_start_year integer,
    acquisition_id integer REFERENCES acquisitions_immo (id) ON DELETE RESTRICT,
    is_modernization_559 boolean DEFAULT false,
    rent_increase_id integer REFERENCES rent_increases_immo (id) ON DELETE RESTRICT,
    vendor_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    ap_id integer REFERENCES ap (id) ON DELETE SET NULL,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    is_planned boolean DEFAULT false,
    is_demo boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_capital_expenditures_immo_anchor CHECK (num_nonnulls(plot_id, building_id, unit_id, asset_id) >= 1),
    CONSTRAINT chk_capital_expenditures_immo_performed_to CHECK (performed_to IS NULL OR performed_from IS NULL OR performed_to >= performed_from)
);

CREATE TABLE IF NOT EXISTS valuation_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text,
    description text
);

CREATE TABLE IF NOT EXISTS valuation_methods_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS valuations_immo (
    id serial PRIMARY KEY,
    valuation_type_code text NOT NULL REFERENCES valuation_types_immo (code) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    acquisition_id integer REFERENCES acquisitions_immo (id) ON DELETE RESTRICT,
    valuation_date date NOT NULL,
    value numeric(14,2),
    land_value numeric(14,2),
    building_value numeric(14,2),
    outdoor_value numeric(14,2),
    method_code text REFERENCES valuation_methods_immo (code) ON DELETE RESTRICT,
    standard_land_value_per_m2 numeric(12,2),
    standard_land_value_zone text,
    land_area_m2 numeric(12,2),
    building_area_m2 numeric(12,2),
    building_cost_per_m2 numeric(12,2),
    remaining_life_years numeric(5,1),
    total_life_years numeric(5,1),
    cap_rate_pct numeric(7,4),
    annual_net_income numeric(14,2),
    purpose_text text,
    appraiser_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    calc_input jsonb,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_valuations_immo_anchor CHECK (num_nonnulls(plot_id, building_id, unit_id) = 1)
);

CREATE TABLE IF NOT EXISTS depreciation_date_bases_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    description text
);

CREATE TABLE IF NOT EXISTS depreciation_rates_immo (
    id serial PRIMARY KEY,
    method_code text NOT NULL REFERENCES depreciation_methods_immo (code) ON DELETE RESTRICT,
    asset_type_code text NOT NULL REFERENCES depreciation_asset_types_immo (code) ON DELETE RESTRICT,
    usage_class_code text REFERENCES usage_classes_immo (code) ON DELETE RESTRICT,
    date_basis_code text REFERENCES depreciation_date_bases_immo (code) ON DELETE RESTRICT,
    basis_from date,
    basis_to date,
    rate_pct numeric(7,4),
    useful_life_years integer,
    duration_years integer,
    max_base_per_m2 numeric(14,2),
    condition_text text,
    legal_ref text,
    source text,
    verified_on date,
    valid_from date NOT NULL,
    valid_to date,
    is_business_asset boolean,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_depreciation_rates_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_depreciation_rates_immo_basis_to CHECK (basis_to IS NULL OR basis_from IS NULL OR basis_to >= basis_from)
);

CREATE TABLE IF NOT EXISTS depreciation_bases_immo (
    id serial PRIMARY KEY,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    acquisition_id integer REFERENCES acquisitions_immo (id) ON DELETE RESTRICT,
    capital_expenditure_id integer REFERENCES capital_expenditures_immo (id) ON DELETE RESTRICT,
    parent_base_id integer REFERENCES depreciation_bases_immo (id) ON DELETE RESTRICT,
    predecessor_base_id integer REFERENCES depreciation_bases_immo (id) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    asset_id integer REFERENCES assets_immo (id) ON DELETE RESTRICT,
    label text NOT NULL,
    asset_type_code text NOT NULL REFERENCES depreciation_asset_types_immo (code) ON DELETE RESTRICT,
    method_code text NOT NULL REFERENCES depreciation_methods_immo (code) ON DELETE RESTRICT,
    rate_rule_id integer REFERENCES depreciation_rates_immo (id) ON DELETE RESTRICT,
    base_amount numeric(14,2),
    rate_pct numeric(7,4),
    special_rate_pct numeric(7,4),
    special_years integer,
    useful_life_years numeric(5,1),
    completion_year integer,
    opening_residual_value numeric(14,2),
    start_date date,
    valuation_id integer REFERENCES valuations_immo (id) ON DELETE RESTRICT,
    legal_basis text,
    source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    is_demo boolean DEFAULT false,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_depreciation_bases_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_depreciation_bases_immo_anchor CHECK (num_nonnulls(plot_id, building_id, unit_id, asset_id) >= 1),
    CONSTRAINT chk_depreciation_bases_immo_base CHECK (base_amount IS NULL OR base_amount >= 0)
);

CREATE TABLE IF NOT EXISTS permit_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    document_type_code text REFERENCES document_types_immo (code) ON DELETE RESTRICT,
    is_decision boolean DEFAULT false,
    changes_usage boolean DEFAULT false,
    hint text
);

CREATE TABLE IF NOT EXISTS permit_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false,
    is_effective boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS listing_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS listing_channel_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_online boolean DEFAULT false,
    has_costs boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS applicant_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false,
    starts_retention boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS building_permits_immo (
    id serial PRIMARY KEY,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    permit_type_code text NOT NULL REFERENCES permit_types_immo (code) ON DELETE RESTRICT,
    status_code text DEFAULT 'planned' REFERENCES permit_statuses_immo (code) ON DELETE RESTRICT,
    file_no text,
    authority_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    authority_name text,
    applicant_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    designer_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    subject text,
    applied_on date,
    decided_on date,
    start_deadline_on date,
    from_usage_class_code text REFERENCES usage_classes_immo (code) ON DELETE RESTRICT,
    to_usage_class_code text REFERENCES usage_classes_immo (code) ON DELETE RESTRICT,
    from_usage_text text,
    to_usage_text text,
    parking_required integer,
    parking_provided integer,
    parking_ransom_amount numeric(14,2),
    dwellings_count integer,
    gross_floor_area_m2 numeric(12,2),
    built_volume_m3 numeric(12,2),
    conditions text,
    conditions_fulfilled_on date,
    fee_amount numeric(14,2),
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_building_permits_immo_anchor CHECK (num_nonnulls(plot_id, building_id, unit_id) >= 1),
    CONSTRAINT chk_building_permits_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS listings_immo (
    id serial PRIMARY KEY,
    unit_id integer NOT NULL REFERENCES units_immo (id) ON DELETE RESTRICT,
    occupancy_id integer REFERENCES occupancies_immo (id) ON DELETE RESTRICT,
    energy_certificate_id integer REFERENCES energy_certificates_immo (id) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'draft' REFERENCES listing_statuses_immo (code) ON DELETE RESTRICT,
    title text,
    description text,
    available_from date,
    rent_net_cold numeric(14,2),
    service_charge_prepayment numeric(14,2),
    heating_prepayment numeric(14,2),
    deposit_amount numeric(14,2),
    living_area_m2 numeric(12,2),
    rooms numeric(5,1),
    energy_disclosure jsonb,
    energy_disclosure_complete boolean,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_listings_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS applicants_immo (
    id serial PRIMARY KEY,
    listing_id integer REFERENCES listings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    contact_name text,
    contact_email text,
    contact_phone text,
    channel_code text REFERENCES listing_channel_types_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'inquiry' REFERENCES applicant_statuses_immo (code) ON DELETE RESTRICT,
    inquiry_on date,
    household_size integer,
    desired_move_in_on date,
    self_disclosure_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    consent_given_on date,
    consent_ref text,
    decision_on date,
    decision_note text,
    delete_after date,
    anonymized_on date,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);
