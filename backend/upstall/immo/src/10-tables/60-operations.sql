-- Bereich 60-operations: Gebäude, Energie, Betrieb (50 Tabellen)

CREATE TABLE IF NOT EXISTS feature_categories_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS feature_value_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    value_column text
);

CREATE TABLE IF NOT EXISTS rent_index_dimensions_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS feature_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    category_code text REFERENCES feature_categories_immo (code) ON DELETE RESTRICT,
    value_kind_code text NOT NULL REFERENCES feature_value_kinds_immo (code) ON DELETE RESTRICT,
    measure_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    allowed_on_plot boolean DEFAULT false,
    allowed_on_building boolean DEFAULT false,
    allowed_on_unit boolean DEFAULT false,
    rent_index_dimension_code text REFERENCES rent_index_dimensions_immo (code) ON DELETE RESTRICT,
    affects_obligations boolean DEFAULT false,
    legal_ref text,
    hint text
);

CREATE TABLE IF NOT EXISTS feature_choices_immo (
    id serial PRIMARY KEY,
    feature_type_code text NOT NULL REFERENCES feature_types_immo (code) ON DELETE RESTRICT,
    choice_code text NOT NULL,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS energy_source_factors_immo (
    id serial PRIMARY KEY,
    energy_source_code text NOT NULL REFERENCES energy_sources_immo (code) ON DELETE RESTRICT,
    hs_to_hi_factor numeric(8,4),
    hi_per_unit_kwh numeric(12,6),
    pef_nren numeric(8,4),
    co2_g_per_kwh numeric(10,2),
    co2_kostaufg_kg_per_kwh numeric(10,6),
    legal_ref text,
    source text,
    status_code text REFERENCES legal_statuses_immo (code) ON DELETE RESTRICT,
    verified_on date,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    CONSTRAINT chk_energy_source_factors_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS energy_classes_immo (
    id serial PRIMARY KEY,
    scale_code text NOT NULL REFERENCES energy_scales_immo (code) ON DELETE RESTRICT,
    class_code text NOT NULL,
    sort integer DEFAULT 0,
    upper_limit_kwh_m2 numeric(10,2),
    note text
);

CREATE TABLE IF NOT EXISTS checklist_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS permit_checklist_items_immo (
    id serial PRIMARY KEY,
    permit_type_code text NOT NULL REFERENCES permit_types_immo (code) ON DELETE RESTRICT,
    code text NOT NULL,
    name text NOT NULL,
    area text,
    legal_ref text,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS obligation_results_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_ok boolean DEFAULT true,
    requires_follow_up boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS asset_type_obligations_immo (
    id serial PRIMARY KEY,
    asset_type_code text NOT NULL REFERENCES asset_types_immo (code) ON DELETE RESTRICT,
    obligation_type_code text NOT NULL REFERENCES obligation_types_immo (code) ON DELETE RESTRICT,
    is_default boolean DEFAULT true,
    sort integer DEFAULT 0
);

CREATE TABLE IF NOT EXISTS responsibility_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS smoke_detector_rules_immo (
    id serial PRIMARY KEY,
    region_code text NOT NULL REFERENCES regions_immo (code) ON DELETE RESTRICT,
    norm text,
    new_build_since date,
    existing_until_year integer,
    required_rooms text,
    responsible_code text REFERENCES responsibility_kinds_immo (code) ON DELETE RESTRICT,
    status_code text REFERENCES legal_statuses_immo (code) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    source_url text,
    verified_on date,
    note text,
    CONSTRAINT chk_smoke_detector_rules_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS insurance_branches_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    recoverable_default boolean,
    betrkv_no text,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS insurance_value_bases_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS damage_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS claim_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS handover_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    reading_source_code text REFERENCES reading_sources_immo (code) ON DELETE RESTRICT,
    registration_notice_required boolean DEFAULT false,
    registration_days integer
);

CREATE TABLE IF NOT EXISTS handover_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS handover_elements_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS element_conditions_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_defect boolean DEFAULT false,
    needs_follow_up boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS key_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS key_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_available boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS viewing_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS building_features_immo (
    id serial PRIMARY KEY,
    building_id integer NOT NULL REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    feature_type_code text NOT NULL REFERENCES feature_types_immo (code) ON DELETE RESTRICT,
    value_bool boolean,
    value_num numeric(18,4),
    value_text text,
    value_date date,
    choice_id integer REFERENCES feature_choices_immo (id) ON DELETE RESTRICT,
    measure_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    source_ref text,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_building_features_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS unit_features_immo (
    id serial PRIMARY KEY,
    unit_id integer NOT NULL REFERENCES units_immo (id) ON DELETE RESTRICT,
    feature_type_code text NOT NULL REFERENCES feature_types_immo (code) ON DELETE RESTRICT,
    value_bool boolean,
    value_num numeric(18,4),
    value_text text,
    value_date date,
    choice_id integer REFERENCES feature_choices_immo (id) ON DELETE RESTRICT,
    measure_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    source_ref text,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_unit_features_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS plot_features_immo (
    id serial PRIMARY KEY,
    plot_id integer NOT NULL REFERENCES plots_immo (id) ON DELETE RESTRICT,
    feature_type_code text NOT NULL REFERENCES feature_types_immo (code) ON DELETE RESTRICT,
    value_bool boolean,
    value_num numeric(18,4),
    value_text text,
    value_date date,
    choice_id integer REFERENCES feature_choices_immo (id) ON DELETE RESTRICT,
    measure_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    source_ref text,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_plot_features_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS climate_factors_immo (
    id bigserial PRIMARY KEY,
    zip text NOT NULL,
    month_start date NOT NULL,
    kf numeric(8,4) NOT NULL,
    period_months integer DEFAULT 12,
    source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    source_ref text,
    imported_at timestamptz DEFAULT now()
);

CREATE TABLE IF NOT EXISTS energy_certificate_carriers_immo (
    id serial PRIMARY KEY,
    energy_certificate_id integer NOT NULL REFERENCES energy_certificates_immo (id) ON DELETE CASCADE,
    energy_source_code text NOT NULL REFERENCES energy_sources_immo (code) ON DELETE RESTRICT,
    is_main boolean DEFAULT false,
    final_energy_kwh_m2 numeric(10,2)
);

CREATE TABLE IF NOT EXISTS energy_certificate_periods_immo (
    id serial PRIMARY KEY,
    energy_certificate_id integer NOT NULL REFERENCES energy_certificates_immo (id) ON DELETE CASCADE,
    energy_source_code text REFERENCES energy_sources_immo (code) ON DELETE RESTRICT,
    period_from date NOT NULL,
    period_to date NOT NULL,
    consumption_kwh numeric(14,2),
    climate_factor numeric(8,4),
    vacancy_share_pct numeric(7,4),
    CONSTRAINT chk_energy_certificate_periods_immo_period CHECK (period_to >= period_from)
);

CREATE TABLE IF NOT EXISTS energy_certificate_recommendations_immo (
    id serial PRIMARY KEY,
    energy_certificate_id integer NOT NULL REFERENCES energy_certificates_immo (id) ON DELETE CASCADE,
    sort integer DEFAULT 0,
    component text,
    measure text,
    cost_class text,
    in_modernization_context boolean,
    note text
);

CREATE TABLE IF NOT EXISTS energy_estimates_immo (
    id serial PRIMARY KEY,
    building_id integer NOT NULL REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    computed_at timestamptz DEFAULT now(),
    basis_from date,
    basis_to date,
    covered_months integer,
    hot_water_kind_code text REFERENCES hot_water_kinds_immo (code) ON DELETE RESTRICT,
    living_area_m2 numeric(12,2),
    an_factor numeric(8,4),
    an_m2 numeric(12,2),
    vacancy_area_m2 numeric(12,2),
    final_kwh_m2 numeric(10,2),
    pe_kwh_m2 numeric(10,2),
    co2_kg_m2 numeric(10,2),
    scale_code text REFERENCES energy_scales_immo (code) ON DELETE RESTRICT,
    efficiency_class_code text,
    is_unofficial boolean NOT NULL DEFAULT true,
    notice_text text,
    parameters_snapshot jsonb,
    result jsonb,
    computed_by integer,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_energy_estimates_immo_basis_to CHECK (basis_to IS NULL OR basis_from IS NULL OR basis_to >= basis_from)
);

CREATE TABLE IF NOT EXISTS energy_estimate_inputs_immo (
    id serial PRIMARY KEY,
    estimate_id integer NOT NULL REFERENCES energy_estimates_immo (id) ON DELETE CASCADE,
    energy_source_code text NOT NULL REFERENCES energy_sources_immo (code) ON DELETE RESTRICT,
    period_from date NOT NULL,
    period_to date NOT NULL,
    quantity numeric(14,4),
    measure_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    billed_on_hs boolean DEFAULT true,
    hi_kwh numeric(14,2),
    water_heating_kwh numeric(14,2),
    climate_zip text,
    climate_factor numeric(8,4),
    adjusted_kwh numeric(14,2),
    meter_point_id integer REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    cost_item_id integer REFERENCES cost_items_immo (id) ON DELETE RESTRICT,
    note text,
    CONSTRAINT chk_energy_estimate_inputs_immo_period CHECK (period_to >= period_from)
);

CREATE TABLE IF NOT EXISTS building_permit_checks_immo (
    id serial PRIMARY KEY,
    permit_id integer NOT NULL REFERENCES building_permits_immo (id) ON DELETE CASCADE,
    permit_item_id integer NOT NULL REFERENCES permit_checklist_items_immo (id) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'open' REFERENCES checklist_statuses_immo (code) ON DELETE RESTRICT,
    done_on date,
    confirmed_by integer,
    result_text text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS asset_energy_sources_immo (
    id serial PRIMARY KEY,
    asset_id integer NOT NULL REFERENCES assets_immo (id) ON DELETE CASCADE,
    energy_source_code text NOT NULL REFERENCES energy_sources_immo (code) ON DELETE RESTRICT,
    is_main boolean DEFAULT true,
    share_pct numeric(7,4),
    valid_from date NOT NULL,
    valid_to date,
    CONSTRAINT chk_asset_energy_sources_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS asset_units_immo (
    id serial PRIMARY KEY,
    asset_id integer NOT NULL REFERENCES assets_immo (id) ON DELETE CASCADE,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    share_pct numeric(7,4),
    valid_from date NOT NULL,
    valid_to date,
    CONSTRAINT chk_asset_units_immo_target CHECK (num_nonnulls(unit_id, building_id) = 1),
    CONSTRAINT chk_asset_units_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS quotes_immo (
    id serial PRIMARY KEY,
    work_order_id integer NOT NULL REFERENCES work_orders_immo (id) ON DELETE CASCADE,
    vendor_id integer REFERENCES vendor (id) ON DELETE RESTRICT,
    ap_id integer REFERENCES ap (id) ON DELETE SET NULL,
    quote_no text,
    quoted_on date,
    valid_until date,
    net_amount numeric(14,2),
    tax_rate numeric(5,2),
    gross_amount numeric(14,2),
    currency text DEFAULT 'EUR',
    scope_text text,
    duration_days integer,
    earliest_start_on date,
    warranty_months integer,
    payment_terms text,
    cost_bearer_code text REFERENCES cost_bearers_immo (code) ON DELETE RESTRICT,
    is_recoverable boolean,
    ranking integer,
    is_accepted boolean DEFAULT false,
    accepted_on date,
    rejected_reason text,
    positions jsonb,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS obligation_records_immo (
    id bigserial PRIMARY KEY,
    obligation_id integer NOT NULL REFERENCES obligations_immo (id) ON DELETE RESTRICT,
    due_on date,
    done_on date NOT NULL,
    result_code text REFERENCES obligation_results_immo (code) ON DELETE RESTRICT,
    result_text text,
    measured_values jsonb,
    next_due_on date,
    vendor_id integer REFERENCES vendor (id) ON DELETE RESTRICT,
    performed_by_text text,
    proof_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    work_order_id integer REFERENCES work_orders_immo (id) ON DELETE RESTRICT,
    ap_id integer REFERENCES ap (id) ON DELETE SET NULL,
    cost_item_id integer REFERENCES cost_items_immo (id) ON DELETE RESTRICT,
    cost_amount numeric(14,2),
    tax_rate numeric(5,2),
    is_recoverable boolean,
    source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    confirmed_by integer,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS insurance_policies_immo (
    contract_id integer PRIMARY KEY REFERENCES contracts_immo (id) ON DELETE CASCADE,
    branch_code text NOT NULL REFERENCES insurance_branches_immo (code) ON DELETE RESTRICT,
    policy_no text,
    payment_interval_code text REFERENCES billing_intervals_immo (code) ON DELETE RESTRICT,
    main_due_month integer,
    main_due_day integer,
    insurance_tax_included boolean,
    underinsurance_waiver boolean,
    usage_declared text,
    usage_notified_on date,
    claim_notice_text text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_insurance_policies_immo_month CHECK (main_due_month IS NULL OR main_due_month BETWEEN 1 AND 12)
);

CREATE TABLE IF NOT EXISTS insurance_coverages_immo (
    id serial PRIMARY KEY,
    policy_contract_id integer NOT NULL REFERENCES insurance_policies_immo (contract_id) ON DELETE CASCADE,
    branch_code text REFERENCES insurance_branches_immo (code) ON DELETE RESTRICT,
    contract_object_id integer REFERENCES contract_objects_immo (id) ON DELETE RESTRICT,
    value_basis_code text REFERENCES insurance_value_bases_immo (code) ON DELETE RESTRICT,
    sum_insured numeric(14,2),
    value_1914 numeric(14,2),
    deductible numeric(14,2),
    insured_living_area_m2 numeric(12,2),
    insured_year_built integer,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_insurance_coverages_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS insurance_claims_immo (
    id serial PRIMARY KEY,
    policy_contract_id integer NOT NULL REFERENCES insurance_policies_immo (contract_id) ON DELETE RESTRICT,
    claim_no text,
    damage_kind_code text REFERENCES damage_kinds_immo (code) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    asset_id integer REFERENCES assets_immo (id) ON DELETE RESTRICT,
    defect_id integer REFERENCES defects_immo (id) ON DELETE RESTRICT,
    work_order_id integer REFERENCES work_orders_immo (id) ON DELETE RESTRICT,
    damage_on date,
    reported_on date,
    description text,
    estimated_amount numeric(14,2),
    claimed_amount numeric(14,2),
    paid_amount numeric(14,2),
    deductible_applied numeric(14,2),
    status_code text NOT NULL DEFAULT 'draft' REFERENCES claim_statuses_immo (code) ON DELETE RESTRICT,
    settled_on date,
    payout_ref text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS handovers_immo (
    id serial PRIMARY KEY,
    unit_id integer NOT NULL REFERENCES units_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    kind_code text NOT NULL REFERENCES handover_kinds_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'draft' REFERENCES handover_statuses_immo (code) ON DELETE RESTRICT,
    handover_on date NOT NULL,
    handover_time time,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    overall_condition_code text REFERENCES element_conditions_immo (code) ON DELETE RESTRICT,
    next_address text,
    agreed_remedy_until date,
    registration_due_on date,
    registration_done_on date,
    registration_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    protocol_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    readings_created boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS handover_attendees_immo (
    id serial PRIMARY KEY,
    handover_id integer NOT NULL REFERENCES handovers_immo (id) ON DELETE CASCADE,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    name text,
    role_type_code text REFERENCES role_types_immo (code) ON DELETE RESTRICT,
    signed_at timestamptz,
    signature_ref text,
    refused_reason text
);

CREATE TABLE IF NOT EXISTS handover_items_immo (
    id serial PRIMARY KEY,
    handover_id integer NOT NULL REFERENCES handovers_immo (id) ON DELETE CASCADE,
    room_id integer REFERENCES rooms_immo (id) ON DELETE RESTRICT,
    area_label text,
    element_code text REFERENCES handover_elements_immo (code) ON DELETE RESTRICT,
    condition_code text REFERENCES element_conditions_immo (code) ON DELETE RESTRICT,
    description text,
    defect_id integer REFERENCES defects_immo (id) ON DELETE RESTRICT,
    claimed_from_tenant boolean,
    estimated_cost numeric(14,2),
    sort integer DEFAULT 0,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS handover_readings_immo (
    id bigserial PRIMARY KEY,
    handover_id integer NOT NULL REFERENCES handovers_immo (id) ON DELETE CASCADE,
    meter_point_id integer REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    meter_device_id integer REFERENCES meter_devices_immo (id) ON DELETE RESTRICT,
    meter_no text,
    reading_value numeric(14,4),
    measure_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    reading_on date,
    meter_reading_id bigint REFERENCES meter_readings_immo (id) ON DELETE RESTRICT,
    photo_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text
);

CREATE TABLE IF NOT EXISTS locking_systems_immo (
    id serial PRIMARY KEY,
    building_id integer NOT NULL REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    name text NOT NULL,
    manufacturer text,
    is_electronic boolean DEFAULT false,
    security_card_holder text,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_locking_systems_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS keys_immo (
    id serial PRIMARY KEY,
    locking_system_id integer REFERENCES locking_systems_immo (id) ON DELETE RESTRICT,
    key_type_code text NOT NULL REFERENCES key_types_immo (code) ON DELETE RESTRICT,
    key_no text,
    copy_no integer,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'in_stock' REFERENCES key_statuses_immo (code) ON DELETE RESTRICT,
    is_master boolean DEFAULT false,
    replacement_cost numeric(14,2),
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_keys_immo_anchor CHECK (num_nonnulls(building_id, unit_id, plot_id) >= 1),
    CONSTRAINT chk_keys_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS key_handouts_immo (
    id serial PRIMARY KEY,
    key_id integer NOT NULL REFERENCES keys_immo (id) ON DELETE RESTRICT,
    holder_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    holder_text text,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    handover_id integer REFERENCES handovers_immo (id) ON DELETE RESTRICT,
    deposit_amount numeric(14,2),
    lost_on date,
    receipt_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_key_handouts_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS listing_channels_immo (
    id serial PRIMARY KEY,
    listing_id integer NOT NULL REFERENCES listings_immo (id) ON DELETE CASCADE,
    channel_code text NOT NULL REFERENCES listing_channel_types_immo (code) ON DELETE RESTRICT,
    external_ref text,
    url text,
    published_on date,
    ended_on date,
    cost_amount numeric(14,2)
);

CREATE TABLE IF NOT EXISTS viewings_immo (
    id serial PRIMARY KEY,
    unit_id integer NOT NULL REFERENCES units_immo (id) ON DELETE RESTRICT,
    listing_id integer REFERENCES listings_immo (id) ON DELETE RESTRICT,
    applicant_id integer REFERENCES applicants_immo (id) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'planned' REFERENCES viewing_statuses_immo (code) ON DELETE RESTRICT,
    viewing_at timestamptz NOT NULL,
    duration_min integer,
    conducted_by integer,
    energy_certificate_presented boolean,
    feedback text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);
