-- Bereich 20-meters-settlement: Zähler, Kosten, Abrechnung (63 Tabellen)

CREATE TABLE IF NOT EXISTS reading_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_start_stand boolean DEFAULT false,
    is_end_stand boolean DEFAULT false,
    is_estimate boolean DEFAULT false,
    is_interim boolean DEFAULT false,
    is_reset boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS reading_sources_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_automatic boolean DEFAULT false,
    needs_confirmation boolean DEFAULT false,
    trust_level integer DEFAULT 0
);

CREATE TABLE IF NOT EXISTS reading_qualities_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_usable boolean DEFAULT true
);

CREATE TABLE IF NOT EXISTS assignment_targets_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    needs_unit boolean DEFAULT false,
    needs_building boolean DEFAULT false,
    is_cost_neutral boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS price_modes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS alloc_share_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS part_roles_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_consumption_share boolean DEFAULT false,
    is_base_share boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS missing_meter_policies_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS tenancy_splits_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text,
    applies_to_base_costs boolean DEFAULT true,
    applies_to_consumption_costs boolean DEFAULT true
);

CREATE TABLE IF NOT EXISTS vacancy_modes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_legal_default boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS cost_transfer_methods_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text,
    needs_params boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS heating_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    medium_code text REFERENCES media_immo (code) ON DELETE RESTRICT,
    is_heat_pump boolean DEFAULT false,
    is_decentral boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS heating_exemptions_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS co2_models_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text,
    uses_stages boolean DEFAULT false,
    fixed_tenant_pct numeric(7,4)
);

CREATE TABLE IF NOT EXISTS line_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS adjustment_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_zero_sum boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS check_severities_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    blocks_finalize boolean DEFAULT false,
    needs_confirmation boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS check_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_open boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS rule_areas_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS price_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_per_quantity boolean DEFAULT false,
    is_per_period boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS reference_segments_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS tariff_verdicts_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_warning boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS proposal_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS structure_change_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    function_name text,
    requires_key_readings boolean DEFAULT true,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS setup_steps_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    repeat_per_medium boolean DEFAULT false,
    change_dialog boolean DEFAULT false,
    payload_key text,
    description text
);

CREATE TABLE IF NOT EXISTS plausibility_rules_immo (
    id serial PRIMARY KEY,
    code text NOT NULL,
    rule_area_code text NOT NULL REFERENCES rule_areas_immo (code) ON DELETE RESTRICT,
    name text NOT NULL,
    description text,
    medium_code text REFERENCES media_immo (code) ON DELETE RESTRICT,
    severity_code text NOT NULL REFERENCES check_severities_immo (code) ON DELETE RESTRICT,
    threshold_value numeric(14,4),
    threshold_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    threshold2_value numeric(14,4),
    params jsonb,
    legal_ref text,
    consequence text,
    source text,
    verified_on date,
    is_system boolean DEFAULT false,
    is_active boolean DEFAULT true,
    compliance_rule_code text,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_plausibility_rules_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS co2_stages_immo (
    id serial PRIMARY KEY,
    model_code text NOT NULL REFERENCES co2_models_immo (code) ON DELETE RESTRICT,
    from_kg numeric(10,2) NOT NULL,
    to_kg numeric(10,2),
    tenant_pct numeric(7,4) NOT NULL,
    landlord_pct numeric(7,4) NOT NULL,
    legal_ref text,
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
    CONSTRAINT chk_co2_stages_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS co2_prices_immo (
    id serial PRIMARY KEY,
    price_year integer NOT NULL,
    price_per_t numeric(12,2) NOT NULL,
    corridor_min numeric(12,2),
    corridor_max numeric(12,2),
    legal_ref text,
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
    CONSTRAINT chk_co2_prices_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS fuel_heating_values_immo (
    id serial PRIMARY KEY,
    medium_code text NOT NULL REFERENCES media_immo (code) ON DELETE RESTRICT,
    variant text,
    heating_value numeric(12,6) NOT NULL,
    unit_code text NOT NULL REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    legal_ref text,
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
    CONSTRAINT chk_fuel_heating_values_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS degree_day_shares_immo (
    id serial PRIMARY KEY,
    month_from integer NOT NULL,
    month_to integer NOT NULL,
    permille numeric(8,2) NOT NULL,
    region_code text REFERENCES regions_immo (code) ON DELETE RESTRICT,
    legal_ref text,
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
    CONSTRAINT chk_degree_day_shares_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_degree_day_shares_immo_months CHECK (month_from BETWEEN 1 AND 12 AND month_to BETWEEN 1 AND 12)
);

CREATE TABLE IF NOT EXISTS degree_days_immo (
    id serial PRIMARY KEY,
    station_id integer NOT NULL REFERENCES degree_day_stations_immo (id) ON DELETE CASCADE,
    month_start date NOT NULL,
    value numeric(10,2) NOT NULL,
    basis text,
    source text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS comparison_portals_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    medium_code text REFERENCES media_immo (code) ON DELETE RESTRICT,
    url_template text,
    placeholders text,
    supports_commercial boolean DEFAULT false,
    supports_ht_nt boolean DEFAULT false,
    note text
);

CREATE TABLE IF NOT EXISTS reference_prices_immo (
    id serial PRIMARY KEY,
    medium_code text NOT NULL REFERENCES media_immo (code) ON DELETE RESTRICT,
    price_kind_code text NOT NULL REFERENCES price_kinds_immo (code) ON DELETE RESTRICT,
    segment_code text NOT NULL REFERENCES reference_segments_immo (code) ON DELETE RESTRICT,
    region_code text REFERENCES regions_immo (code) ON DELETE RESTRICT,
    value numeric(12,6) NOT NULL,
    unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    per_interval_code text REFERENCES billing_intervals_immo (code) ON DELETE RESTRICT,
    is_gross boolean DEFAULT true,
    consumption_from numeric(14,2),
    consumption_to numeric(14,2),
    is_manual boolean DEFAULT true,
    source text,
    source_url text,
    verified_on date,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_reference_prices_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS meter_registers_immo (
    id serial PRIMARY KEY,
    device_id integer NOT NULL REFERENCES meter_devices_immo (id) ON DELETE CASCADE,
    register_type_code text NOT NULL REFERENCES register_types_immo (code) ON DELETE RESTRICT,
    label text,
    unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    digits integer,
    decimal_digits integer,
    factor numeric(14,6) DEFAULT 1,
    obis_code text,
    is_primary boolean DEFAULT false,
    sort integer DEFAULT 0,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_meter_registers_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS meter_terms_immo (
    id serial PRIMARY KEY,
    parent_point_id integer NOT NULL REFERENCES meter_points_immo (id) ON DELETE CASCADE,
    child_point_id integer NOT NULL REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    coefficient numeric(14,6) NOT NULL DEFAULT 1,
    sort integer DEFAULT 0,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_meter_terms_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_meter_terms_immo_coef CHECK (coefficient <> 0),
    CONSTRAINT chk_meter_terms_immo_self CHECK (parent_point_id <> child_point_id)
);

CREATE TABLE IF NOT EXISTS meter_assignments_immo (
    id serial PRIMARY KEY,
    meter_point_id integer NOT NULL REFERENCES meter_points_immo (id) ON DELETE CASCADE,
    target_code text NOT NULL REFERENCES assignment_targets_immo (code) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    weight numeric(14,6),
    weight_metric_type_code text REFERENCES metric_types_immo (code) ON DELETE RESTRICT,
    weight_time_weighted boolean DEFAULT false,
    cost_type_code text REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    price_mode_code text DEFAULT 'invoice_average' REFERENCES price_modes_immo (code) ON DELETE RESTRICT,
    fixed_tariff numeric(12,6),
    tariff_is_gross boolean DEFAULT true,
    tariff_tax_rate numeric(5,2),
    base_fee_charged boolean DEFAULT true,
    fixed_split_code text REFERENCES fixed_split_modes_immo (code) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_meter_assignments_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS meter_conversions_immo (
    id serial PRIMARY KEY,
    meter_point_id integer NOT NULL REFERENCES meter_points_immo (id) ON DELETE CASCADE,
    target_unit_code text NOT NULL DEFAULT 'kwh' REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    factor numeric(14,6),
    calorific_value numeric(12,6),
    state_factor numeric(10,6),
    source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_meter_conversions_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS reading_rounds_immo (
    id serial PRIMARY KEY,
    name text NOT NULL,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    billing_group_id integer REFERENCES billing_groups_immo (id) ON DELETE RESTRICT,
    key_date date,
    planned_for date,
    is_closed boolean DEFAULT false,
    closed_at timestamptz,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS meter_readings_immo (
    id bigserial PRIMARY KEY,
    meter_point_id integer NOT NULL REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    device_id integer REFERENCES meter_devices_immo (id) ON DELETE RESTRICT,
    register_id integer REFERENCES meter_registers_immo (id) ON DELETE RESTRICT,
    reading_date date NOT NULL,
    period_from date,
    value numeric(18,4),
    unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    raw_text text,
    raw_value numeric(18,4),
    raw_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    conversion_factor numeric(18,9),
    reading_kind_code text NOT NULL DEFAULT 'read' REFERENCES reading_kinds_immo (code) ON DELETE RESTRICT,
    source_code text NOT NULL DEFAULT 'manual' REFERENCES reading_sources_immo (code) ON DELETE RESTRICT,
    quality_code text DEFAULT 'ok' REFERENCES reading_qualities_immo (code) ON DELETE RESTRICT,
    is_estimated boolean DEFAULT false,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    round_id integer REFERENCES reading_rounds_immo (id) ON DELETE RESTRICT,
    read_by text,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    ai_extraction_id bigint REFERENCES ai_extractions_immo (id) ON DELETE SET NULL,
    proposal_value_id bigint,
    confidence numeric(5,4),
    confirmed_by integer,
    confirmed_at timestamptz,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_meter_readings_immo_period CHECK (period_from IS NULL OR period_from <= reading_date),
    CONSTRAINT chk_meter_readings_immo_value CHECK (value IS NOT NULL OR raw_text IS NOT NULL)
);

CREATE TABLE IF NOT EXISTS reading_match_methods_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS reading_proposals_immo (
    id bigserial PRIMARY KEY,
    round_id integer REFERENCES reading_rounds_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    ai_extraction_id bigint REFERENCES ai_extractions_immo (id) ON DELETE SET NULL,
    source_code text NOT NULL DEFAULT 'photo_ai' REFERENCES reading_sources_immo (code) ON DELETE RESTRICT,
    recognized_meter_no text,
    recognized_type text,
    recognized_manufacturer text,
    recognized_calibration_year integer,
    photo_taken_at timestamptz,
    photo_taken_source text,
    context_meter_point_id integer REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    context_unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    context_building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    matched_device_id integer REFERENCES meter_devices_immo (id) ON DELETE RESTRICT,
    match_method text REFERENCES reading_match_methods_immo (code) ON DELETE RESTRICT,
    match_confidence numeric(5,4),
    candidates jsonb,
    proposal_status_code text NOT NULL DEFAULT 'proposed' REFERENCES proposal_statuses_immo (code) ON DELETE RESTRICT,
    suggest_new_device boolean DEFAULT false,
    suggest_exchange boolean DEFAULT false,
    display_error text,
    overall_confidence numeric(5,4),
    reviewed_by integer,
    reviewed_at timestamptz,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS reading_proposal_values_immo (
    id bigserial PRIMARY KEY,
    proposal_id bigint NOT NULL REFERENCES reading_proposals_immo (id) ON DELETE CASCADE,
    register_type_code text REFERENCES register_types_immo (code) ON DELETE RESTRICT,
    matched_register_id integer REFERENCES meter_registers_immo (id) ON DELETE RESTRICT,
    raw_text text,
    raw_value numeric(18,4),
    raw_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    value numeric(18,4),
    unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    decimals_hint integer,
    key_date date,
    reading_kind_code text DEFAULT 'read' REFERENCES reading_kinds_immo (code) ON DELETE RESTRICT,
    confidence numeric(5,4),
    proposal_status_code text NOT NULL DEFAULT 'proposed' REFERENCES proposal_statuses_immo (code) ON DELETE RESTRICT,
    reading_id bigint REFERENCES meter_readings_immo (id) ON DELETE SET NULL,
    finding_count integer DEFAULT 0,
    display_order integer DEFAULT 0,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS supply_contract_points_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES supply_contracts_immo (contract_id) ON DELETE CASCADE,
    meter_point_id integer NOT NULL REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    is_primary boolean DEFAULT true,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_supply_contract_points_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS supply_prices_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES supply_contracts_immo (contract_id) ON DELETE CASCADE,
    price_kind_code text NOT NULL REFERENCES price_kinds_immo (code) ON DELETE RESTRICT,
    register_type_code text REFERENCES register_types_immo (code) ON DELETE RESTRICT,
    amount numeric(14,6) NOT NULL,
    unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    per_interval_code text REFERENCES billing_intervals_immo (code) ON DELETE RESTRICT,
    is_gross boolean DEFAULT true,
    tax_rate numeric(5,2),
    currency text DEFAULT 'EUR',
    is_dynamic boolean DEFAULT false,
    announced_on date,
    source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_supply_prices_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS supplier_switches_immo (
    id serial PRIMARY KEY,
    meter_point_id integer NOT NULL REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    from_contract_id integer REFERENCES supply_contracts_immo (contract_id) ON DELETE RESTRICT,
    to_contract_id integer REFERENCES supply_contracts_immo (contract_id) ON DELETE RESTRICT,
    switch_date date NOT NULL,
    reason text,
    comparison_portal_code text REFERENCES comparison_portals_immo (code) ON DELETE RESTRICT,
    estimated_saving_year numeric(14,2),
    actual_saving_year numeric(14,2),
    notice_sent_on date,
    confirmed_on date,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS tariff_checks_immo (
    id bigserial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES supply_contracts_immo (contract_id) ON DELETE CASCADE,
    meter_point_id integer REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    verified_on date NOT NULL,
    period_from date,
    period_to date,
    annual_quantity numeric(14,4),
    quantity_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    effective_price numeric(12,6),
    reference_price_id integer REFERENCES reference_prices_immo (id) ON DELETE RESTRICT,
    reference_value numeric(12,6),
    deviation_pct numeric(9,4),
    estimated_saving_year numeric(14,2),
    verdict_code text NOT NULL REFERENCES tariff_verdicts_immo (code) ON DELETE RESTRICT,
    comparison_portal_code text REFERENCES comparison_portals_immo (code) ON DELETE RESTRICT,
    portal_url text,
    finding_id bigint REFERENCES compliance_findings_immo (id) ON DELETE SET NULL,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_tariff_checks_immo_period_to CHECK (period_to IS NULL OR period_from IS NULL OR period_to >= period_from)
);

CREATE TABLE IF NOT EXISTS cost_item_splits_immo (
    id serial PRIMARY KEY,
    cost_item_id integer NOT NULL REFERENCES cost_items_immo (id) ON DELETE CASCADE,
    cost_type_code text NOT NULL REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    billing_group_id integer REFERENCES billing_groups_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    share_pct numeric(9,6),
    amount numeric(14,2),
    quantity numeric(14,4),
    period_from date,
    period_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_cost_item_splits_immo_value CHECK (num_nonnulls(share_pct, amount) >= 1),
    CONSTRAINT chk_cost_item_splits_immo_scope CHECK (num_nonnulls(plot_id, billing_group_id, building_id, unit_id) <= 1),
    CONSTRAINT chk_cost_item_splits_immo_period_to CHECK (period_to IS NULL OR period_from IS NULL OR period_to >= period_from)
);

CREATE TABLE IF NOT EXISTS cost_transfers_immo (
    id serial PRIMARY KEY,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    billing_group_id integer REFERENCES billing_groups_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    from_cost_type_code text NOT NULL REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    to_cost_type_code text NOT NULL REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    remainder_cost_type_code text REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    method_code text NOT NULL REFERENCES cost_transfer_methods_immo (code) ON DELETE RESTRICT,
    pct numeric(9,4),
    point_num_id integer REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    point_den_id integer REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    params jsonb,
    sort integer DEFAULT 0,
    legal_ref text,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_cost_transfers_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_cost_transfers_immo_scope CHECK (num_nonnulls(plot_id, billing_group_id, building_id) = 1)
);

CREATE TABLE IF NOT EXISTS alloc_rules_immo (
    id serial PRIMARY KEY,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    billing_group_id integer REFERENCES billing_groups_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    cost_type_code text NOT NULL REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    name text,
    calc_profile_code text NOT NULL DEFAULT 'legal' REFERENCES calc_profiles_immo (code) ON DELETE RESTRICT,
    time_basis_code text REFERENCES time_bases_immo (code) ON DELETE RESTRICT,
    vacancy_mode_code text DEFAULT 'landlord_bears' REFERENCES vacancy_modes_immo (code) ON DELETE RESTRICT,
    cost_principle_code text REFERENCES cost_principles_immo (code) ON DELETE RESTRICT,
    parent_rule_id integer REFERENCES alloc_rules_immo (id) ON DELETE RESTRICT,
    rounding_scale integer DEFAULT 2,
    key_text text,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_alloc_rules_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_alloc_rules_immo_scope CHECK (num_nonnulls(plot_id, billing_group_id, building_id) = 1)
);

CREATE TABLE IF NOT EXISTS alloc_rule_parts_immo (
    id serial PRIMARY KEY,
    rule_id integer NOT NULL REFERENCES alloc_rules_immo (id) ON DELETE CASCADE,
    sort integer NOT NULL DEFAULT 0,
    part_role_code text NOT NULL DEFAULT 'general' REFERENCES part_roles_immo (code) ON DELETE RESTRICT,
    share_kind_code text NOT NULL DEFAULT 'remainder' REFERENCES alloc_share_kinds_immo (code) ON DELETE RESTRICT,
    share_value numeric(14,6),
    key_type_code text NOT NULL REFERENCES alloc_key_types_immo (code) ON DELETE RESTRICT,
    metric_type_code text REFERENCES metric_types_immo (code) ON DELETE RESTRICT,
    meter_class_code text REFERENCES meter_classes_immo (code) ON DELETE RESTRICT,
    include_common boolean DEFAULT false,
    direct_unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    direct_recipient_kind_code text REFERENCES recipient_kinds_immo (code) ON DELETE RESTRICT,
    flat_amount numeric(14,2),
    missing_meter_policy_code text REFERENCES missing_meter_policies_immo (code) ON DELETE RESTRICT,
    fallback_metric_type_code text REFERENCES metric_types_immo (code) ON DELETE RESTRICT,
    area_fallback_threshold_pct numeric(7,4),
    tenancy_split_code text DEFAULT 'by_days' REFERENCES tenancy_splits_immo (code) ON DELETE RESTRICT,
    time_weighted boolean DEFAULT false,
    time_basis_code text REFERENCES time_bases_immo (code) ON DELETE RESTRICT,
    vacancy_mode_code text REFERENCES vacancy_modes_immo (code) ON DELETE RESTRICT,
    key_text text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS alloc_rule_part_scopes_immo (
    id serial PRIMARY KEY,
    part_id integer NOT NULL REFERENCES alloc_rule_parts_immo (id) ON DELETE CASCADE,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    unit_type_code text REFERENCES unit_types_immo (code) ON DELETE RESTRICT,
    usage_class_code text REFERENCES usage_classes_immo (code) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    is_included boolean DEFAULT true,
    factor numeric(9,4) DEFAULT 1,
    reason text,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_alloc_rule_part_scopes_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_alloc_rule_part_scopes_immo_target CHECK (num_nonnulls(unit_id, unit_type_code, usage_class_code, contract_id) >= 1)
);

CREATE TABLE IF NOT EXISTS alloc_rule_part_weights_immo (
    id serial PRIMARY KEY,
    part_id integer NOT NULL REFERENCES alloc_rule_parts_immo (id) ON DELETE CASCADE,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    weight numeric(14,6) NOT NULL,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_alloc_rule_part_weights_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_alloc_rule_part_weights_immo_target CHECK (num_nonnulls(unit_id, contract_id) >= 1)
);

CREATE TABLE IF NOT EXISTS heating_configs_immo (
    id serial PRIMARY KEY,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    billing_group_id integer REFERENCES billing_groups_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    name text,
    heating_type_code text NOT NULL REFERENCES heating_types_immo (code) ON DELETE RESTRICT,
    fuel_medium_code text REFERENCES media_immo (code) ON DELETE RESTRICT,
    is_central boolean DEFAULT true,
    heizkostenv_applies boolean DEFAULT true,
    exemption_code text REFERENCES heating_exemptions_immo (code) ON DELETE RESTRICT,
    consumption_share_pct numeric(7,4),
    hw_connected boolean DEFAULT false,
    hw_consumption_share_pct numeric(7,4),
    hw_method_code text REFERENCES cost_transfer_methods_immo (code) ON DELETE RESTRICT,
    hw_fixed_pct numeric(7,4),
    hw_temp_c numeric(5,1),
    hw_correction_factor numeric(9,6),
    hw_volume_point_id integer REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    hw_heat_point_id integer REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    heat_total_point_id integer REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    pipes_mostly_insulated boolean,
    wsvo1994_not_met boolean,
    is_monovalent_heat_pump boolean DEFAULT false,
    heat_pump_since date,
    remote_readable_complete boolean,
    remote_retrofit_by date,
    consumption_info_required boolean DEFAULT false,
    user_groups_separate boolean DEFAULT false,
    co2_model_code text REFERENCES co2_models_immo (code) ON DELETE RESTRICT,
    co2_area_metric_code text REFERENCES metric_types_immo (code) ON DELETE RESTRICT,
    co2_tenant_self_supplied boolean DEFAULT false,
    gmg_obligation boolean DEFAULT false,
    gmg_share_pct numeric(7,4),
    cost_principle_code text REFERENCES cost_principles_immo (code) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_heating_configs_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_heating_configs_immo_scope CHECK (num_nonnulls(plot_id, billing_group_id, building_id) = 1)
);

CREATE TABLE IF NOT EXISTS settlement_segments_immo (
    id bigserial PRIMARY KEY,
    settlement_id integer NOT NULL REFERENCES settlements_immo (id) ON DELETE CASCADE,
    segment_no integer NOT NULL,
    segment_from date NOT NULL,
    segment_to date NOT NULL,
    days integer NOT NULL,
    reasons jsonb,
    CONSTRAINT chk_settlement_segments_immo_segment_to CHECK (segment_to IS NULL OR segment_from IS NULL OR segment_to >= segment_from)
);

CREATE TABLE IF NOT EXISTS settlement_cost_totals_immo (
    id bigserial PRIMARY KEY,
    settlement_id integer NOT NULL REFERENCES settlements_immo (id) ON DELETE CASCADE,
    cost_type_code text NOT NULL REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    gross_total numeric(14,2),
    net_total numeric(14,2),
    non_allocable_total numeric(14,2),
    allocable_total numeric(14,2),
    pre_deduction_total numeric(14,2),
    adjusted_total numeric(14,2),
    landlord_total numeric(14,2),
    tenant_total numeric(14,2),
    key_text text,
    key_total numeric(18,6),
    key_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    is_estimated boolean DEFAULT false,
    item_count integer,
    source_items jsonb,
    sort integer DEFAULT 0
);

CREATE TABLE IF NOT EXISTS settlement_meter_values_immo (
    id bigserial PRIMARY KEY,
    settlement_id integer NOT NULL REFERENCES settlements_immo (id) ON DELETE CASCADE,
    meter_point_id integer NOT NULL REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    segment_id bigint REFERENCES settlement_segments_immo (id) ON DELETE CASCADE,
    quantity numeric(18,4),
    quantity_kwh numeric(18,4),
    unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    start_reading_id bigint REFERENCES meter_readings_immo (id) ON DELETE SET NULL,
    end_reading_id bigint REFERENCES meter_readings_immo (id) ON DELETE SET NULL,
    basis_code text,
    is_estimated boolean DEFAULT false,
    detail jsonb
);

CREATE TABLE IF NOT EXISTS settlement_lines_immo (
    id bigserial PRIMARY KEY,
    settlement_id integer NOT NULL REFERENCES settlements_immo (id) ON DELETE CASCADE,
    settlement_tenant_id integer REFERENCES settlement_tenants_immo (id) ON DELETE CASCADE,
    cost_type_code text REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    rule_part_id integer REFERENCES alloc_rule_parts_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    segment_id bigint REFERENCES settlement_segments_immo (id) ON DELETE RESTRICT,
    recipient_kind_code text REFERENCES recipient_kinds_immo (code) ON DELETE RESTRICT,
    line_kind_code text NOT NULL DEFAULT 'cost_share' REFERENCES line_kinds_immo (code) ON DELETE RESTRICT,
    part_role_code text REFERENCES part_roles_immo (code) ON DELETE RESTRICT,
    key_type_code text REFERENCES alloc_key_types_immo (code) ON DELETE RESTRICT,
    key_value numeric(18,6),
    key_total numeric(18,6),
    key_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    time_share numeric(12,8),
    basis_amount numeric(14,2),
    amount numeric(14,2) NOT NULL DEFAULT 0,
    tax_rate numeric(5,2),
    tax_amount numeric(14,2),
    explanation text,
    is_estimated boolean DEFAULT false,
    estimate_note text,
    sort integer DEFAULT 0,
    time_basis_code text REFERENCES time_bases_immo (code) ON DELETE RESTRICT,
    time_numerator numeric(12,4),
    time_denominator numeric(12,4),
    key_label text,
    cost_type_label text
);

CREATE TABLE IF NOT EXISTS settlement_prepayments_immo (
    id bigserial PRIMARY KEY,
    settlement_tenant_id integer NOT NULL REFERENCES settlement_tenants_immo (id) ON DELETE CASCADE,
    period_from date NOT NULL,
    period_to date NOT NULL,
    contract_item_id integer REFERENCES contract_items_immo (id) ON DELETE RESTRICT,
    settlement_kind_code text REFERENCES settlement_kinds_immo (code) ON DELETE RESTRICT,
    amount_target numeric(14,2),
    amount_actual numeric(14,2),
    amount_used numeric(14,2),
    charge_id bigint REFERENCES charges_immo (id) ON DELETE RESTRICT,
    allocation_ids jsonb,
    CONSTRAINT chk_settlement_prepayments_immo_period_to CHECK (period_to IS NULL OR period_from IS NULL OR period_to >= period_from)
);

CREATE TABLE IF NOT EXISTS settlement_adjustments_immo (
    id serial PRIMARY KEY,
    settlement_id integer NOT NULL REFERENCES settlements_immo (id) ON DELETE CASCADE,
    adjustment_kind_code text NOT NULL REFERENCES adjustment_kinds_immo (code) ON DELETE RESTRICT,
    cost_type_code text REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    amount numeric(14,2) NOT NULL,
    pair_key text,
    reason text NOT NULL,
    contract_basis text,
    confirmed_by integer,
    confirmed_at timestamptz,
    compliance_finding_id bigint REFERENCES compliance_findings_immo (id) ON DELETE SET NULL,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_settlement_adjustments_immo_reason CHECK (char_length(btrim(reason)) > 0)
);

CREATE TABLE IF NOT EXISTS setup_drafts_immo (
    id serial PRIMARY KEY,
    name text,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    current_step_code text REFERENCES setup_steps_immo (code) ON DELETE RESTRICT,
    payload jsonb NOT NULL,
    warnings jsonb,
    is_completed boolean DEFAULT false,
    completed_at timestamptz,
    result jsonb,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS structure_changes_immo (
    id bigserial PRIMARY KEY,
    change_type_code text NOT NULL REFERENCES structure_change_types_immo (code) ON DELETE RESTRICT,
    effective_date date NOT NULL,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    billing_group_id integer REFERENCES billing_groups_immo (id) ON DELETE RESTRICT,
    payload jsonb NOT NULL,
    key_readings jsonb,
    warnings jsonb,
    result jsonb,
    is_applied boolean DEFAULT false,
    applied_at timestamptz,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS meter_holders_immo (
    id serial PRIMARY KEY,
    meter_point_id integer NOT NULL REFERENCES meter_points_immo (id) ON DELETE CASCADE,
    supply_party_code text NOT NULL REFERENCES supply_parties_immo (code) ON DELETE RESTRICT,
    holder_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    supply_contract_id integer REFERENCES supply_contracts_immo (contract_id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_meter_holders_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS cost_type_rules_immo (
    id serial PRIMARY KEY,
    cost_type_code text NOT NULL REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    usage_class_code text REFERENCES usage_classes_immo (code) ON DELETE RESTRICT,
    allocable boolean NOT NULL,
    legal_ref text,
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
    CONSTRAINT chk_cost_type_rules_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);
