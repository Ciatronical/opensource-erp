-- Bereich 81-acquisition: Ankauf: Kaufkandidaten, Kalkulation, Objektprüfung, Finanzierungsangebote, Vollzug nach dem Kaufvertrag (50 Tabellen)

CREATE TABLE IF NOT EXISTS prospect_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS prospect_sources_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS prospect_rejection_reasons_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS calc_scenarios_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS dd_groups_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS dd_item_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS risk_categories_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS risk_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS financing_inquiry_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS financing_offer_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS funding_programs_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    provider text,
    program_no text,
    purpose_text text,
    legal_ref text,
    valid_from date,
    valid_to date,
    source_url text,
    verified_on date
);

CREATE TABLE IF NOT EXISTS search_profiles_immo (
    id serial PRIMARY KEY,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    name text NOT NULL,
    region_codes text[],
    zipcodes text[],
    building_type_codes text[],
    price_max numeric(14,2),
    price_per_m2_max numeric(12,2),
    area_min_m2 numeric(12,2),
    units_min integer,
    yield_gross_min_pct numeric(7,4),
    yield_net_min_pct numeric(7,4),
    factor_max numeric(7,3),
    equity_available numeric(14,2),
    exclusions text,
    notify_employee_id integer,
    active boolean DEFAULT true,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_search_profiles_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS prospects_immo (
    id serial PRIMARY KEY,
    code text,
    title text NOT NULL,
    search_profile_id integer REFERENCES search_profiles_immo (id) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'idea' REFERENCES prospect_statuses_immo (code) ON DELETE RESTRICT,
    source_code text REFERENCES prospect_sources_immo (code) ON DELETE RESTRICT,
    acquisition_kind_code text REFERENCES acquisition_kinds_immo (code) ON DELETE RESTRICT,
    broker_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    seller_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    listing_url text,
    listing_ref text,
    street text,
    zipcode text,
    city text,
    locality text,
    municipality_code text REFERENCES regions_immo (code) ON DELETE RESTRICT,
    latitude numeric(9,6),
    longitude numeric(9,6),
    building_type_code text REFERENCES building_types_immo (code) ON DELETE RESTRICT,
    year_built integer,
    plot_area_m2 numeric(12,2),
    living_area_m2 numeric(12,2),
    commercial_area_m2 numeric(12,2),
    units_count integer,
    units_vacant integer,
    asking_price numeric(14,2),
    currency text DEFAULT 'EUR',
    rent_net_cold_yearly numeric(14,2),
    energy_class_id integer REFERENCES energy_classes_immo (id) ON DELETE RESTRICT,
    commission_text text,
    commission_pct numeric(7,4),
    commission_borne_by_code text,
    first_seen_on date,
    deadline_for_offer_on date,
    decision_on date,
    rejection_reason_code text REFERENCES prospect_rejection_reasons_immo (code) ON DELETE RESTRICT,
    rejection_text text,
    reconsider_on date,
    reconsider_if_price_below numeric(14,2),
    expose_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    score numeric(7,2),
    acquisition_id integer REFERENCES acquisitions_immo (id) ON DELETE RESTRICT,
    ai_extraction_id bigint REFERENCES ai_extractions_immo (id) ON DELETE RESTRICT,
    is_demo boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS prospect_units_immo (
    id serial PRIMARY KEY,
    prospect_id integer NOT NULL REFERENCES prospects_immo (id) ON DELETE CASCADE,
    label text NOT NULL,
    unit_type_code text REFERENCES unit_types_immo (code) ON DELETE RESTRICT,
    area_m2 numeric(12,2),
    rooms numeric(5,1),
    floor_label text,
    is_vacant boolean,
    is_owner_occupied boolean,
    tenant_label text,
    rent_net_cold numeric(14,2),
    service_charge_prepayment numeric(14,2),
    heating_prepayment numeric(14,2),
    lease_start date,
    lease_end date,
    indexed_or_stepped boolean,
    deposit_amount numeric(14,2),
    last_rent_change_on date,
    notice_text text,
    source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS prospect_price_history_immo (
    id bigserial PRIMARY KEY,
    prospect_id integer NOT NULL REFERENCES prospects_immo (id) ON DELETE CASCADE,
    seen_on date NOT NULL,
    asking_price numeric(14,2),
    status_text text,
    source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS prospect_conversion_map_immo (
    id bigserial PRIMARY KEY,
    prospect_id integer NOT NULL REFERENCES prospects_immo (id) ON DELETE RESTRICT,
    acquisition_id integer REFERENCES acquisitions_immo (id) ON DELETE RESTRICT,
    source_table text NOT NULL,
    source_id bigint NOT NULL,
    target_table text NOT NULL,
    target_id bigint NOT NULL,
    converted_at timestamptz DEFAULT now(),
    converted_by integer
);

CREATE TABLE IF NOT EXISTS prospect_calcs_immo (
    id serial PRIMARY KEY,
    prospect_id integer NOT NULL REFERENCES prospects_immo (id) ON DELETE CASCADE,
    scenario_code text NOT NULL REFERENCES calc_scenarios_immo (code) ON DELETE RESTRICT,
    name text NOT NULL,
    is_baseline boolean DEFAULT false,
    calc_date date NOT NULL,
    purchase_price numeric(14,2) NOT NULL,
    grest_region_code text REFERENCES regions_immo (code) ON DELETE RESTRICT,
    grest_rate_pct numeric(7,4),
    notary_pct numeric(7,4),
    register_pct numeric(7,4),
    broker_pct numeric(7,4),
    other_closing_costs numeric(14,2),
    price_land_share_pct numeric(7,4),
    split_method_code text REFERENCES acquisition_split_methods_immo (code) ON DELETE RESTRICT,
    renovation_budget numeric(14,2),
    renovation_backlog_amount numeric(14,2),
    vacancy_pct numeric(7,4),
    management_cost_pct numeric(7,4),
    maintenance_per_m2 numeric(12,2),
    non_allocable_costs numeric(14,2),
    rent_increase_potential_yearly numeric(14,2),
    rent_cap_pct numeric(7,4),
    equity numeric(14,2),
    loan_amount numeric(14,2),
    interest_pct numeric(7,4),
    repayment_pct numeric(7,4),
    fixed_years integer,
    marginal_tax_pct numeric(7,4),
    depreciation_rate_pct numeric(7,4),
    exit_years integer,
    exit_factor numeric(7,3),
    value_growth_pct numeric(7,4),
    rent_growth_pct numeric(7,4),
    inputs jsonb NOT NULL DEFAULT '{}'::jsonb,
    result jsonb,
    result_gross_yield_pct numeric(7,4),
    result_net_yield_pct numeric(7,4),
    result_factor numeric(7,3),
    result_cashflow_before_tax numeric(14,2),
    result_cashflow_after_tax numeric(14,2),
    result_dscr numeric(7,3),
    result_ltv_pct numeric(7,4),
    result_irr_pct numeric(7,4),
    max_price_for_target numeric(14,2),
    legal_param_snapshot jsonb,
    source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS prospect_calc_measures_immo (
    id serial PRIMARY KEY,
    calc_id integer NOT NULL REFERENCES prospect_calcs_immo (id) ON DELETE CASCADE,
    title text NOT NULL,
    trade_code text REFERENCES trades_immo (code) ON DELETE RESTRICT,
    cost_estimate numeric(14,2),
    year_offset integer,
    expenditure_class_code text REFERENCES expenditure_classes_immo (code) ON DELETE RESTRICT,
    is_modernization_559 boolean DEFAULT false,
    is_urgent boolean DEFAULT false,
    rent_effect_yearly numeric(14,2),
    energy_effect text,
    inspection_finding_id integer,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS prospect_comparisons_immo (
    id serial PRIMARY KEY,
    name text NOT NULL,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    equity_available numeric(14,2),
    decided_prospect_id integer REFERENCES prospects_immo (id) ON DELETE RESTRICT,
    decided_on date,
    decision_text text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS prospect_comparison_members_immo (
    comparison_id integer NOT NULL REFERENCES prospect_comparisons_immo (id) ON DELETE CASCADE,
    prospect_id integer NOT NULL REFERENCES prospects_immo (id) ON DELETE CASCADE,
    calc_id integer REFERENCES prospect_calcs_immo (id) ON DELETE RESTRICT,
    rank_no integer,
    PRIMARY KEY (comparison_id, prospect_id)
);

CREATE TABLE IF NOT EXISTS prospect_score_criteria_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    weight numeric(7,3) DEFAULT 1,
    source_metric text
);

CREATE TABLE IF NOT EXISTS prospect_scores_immo (
    prospect_id integer NOT NULL REFERENCES prospects_immo (id) ON DELETE CASCADE,
    criterion_code text NOT NULL REFERENCES prospect_score_criteria_immo (code) ON DELETE RESTRICT,
    score numeric(5,2) NOT NULL,
    reason text,
    scored_by integer,
    scored_on date DEFAULT CURRENT_DATE,
    PRIMARY KEY (prospect_id, criterion_code)
);

CREATE TABLE IF NOT EXISTS dd_item_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    group_code text REFERENCES dd_groups_immo (code) ON DELETE RESTRICT,
    applies_to_building_types text[],
    applies_to_acquisition_kinds text[],
    is_core boolean DEFAULT true,
    document_type_code text REFERENCES document_types_immo (code) ON DELETE RESTRICT,
    legal_ref text,
    requested_from_role_code text REFERENCES role_types_immo (code) ON DELETE RESTRICT,
    can_be_requested_from_authority boolean DEFAULT false,
    authority_hint text,
    risk_if_missing text,
    ai_check_hint text
);

CREATE TABLE IF NOT EXISTS prospect_dd_items_immo (
    id serial PRIMARY KEY,
    prospect_id integer NOT NULL REFERENCES prospects_immo (id) ON DELETE CASCADE,
    item_type_code text NOT NULL REFERENCES dd_item_types_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'open' REFERENCES dd_item_statuses_immo (code) ON DELETE RESTRICT,
    requested_on date,
    requested_from_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    reminder_on date,
    received_on date,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    reviewed_by integer,
    reviewed_on date,
    finding_severity_code text REFERENCES compliance_severities_immo (code) ON DELETE RESTRICT,
    finding_text text,
    estimated_cost numeric(14,2),
    price_effect numeric(14,2),
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT uq_prospect_dd_items_immo UNIQUE (prospect_id, item_type_code)
);

CREATE TABLE IF NOT EXISTS prospect_risks_immo (
    id serial PRIMARY KEY,
    prospect_id integer NOT NULL REFERENCES prospects_immo (id) ON DELETE CASCADE,
    dd_item_id integer REFERENCES prospect_dd_items_immo (id) ON DELETE SET NULL,
    risk_category_code text NOT NULL REFERENCES risk_categories_immo (code) ON DELETE RESTRICT,
    severity_code text NOT NULL REFERENCES compliance_severities_immo (code) ON DELETE RESTRICT,
    title text NOT NULL,
    description text,
    evidence jsonb,
    source_code text NOT NULL DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'open' REFERENCES risk_statuses_immo (code) ON DELETE RESTRICT,
    cost_estimate numeric(14,2),
    negotiation_ask text,
    contract_clause_hint text,
    ai_extraction_id bigint REFERENCES ai_extractions_immo (id) ON DELETE SET NULL,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS prospect_risk_reports_immo (
    id serial PRIMARY KEY,
    prospect_id integer NOT NULL REFERENCES prospects_immo (id) ON DELETE CASCADE,
    report_date date NOT NULL,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    snapshot jsonb NOT NULL,
    traffic_light_code text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS prospect_weg_data_immo (
    prospect_id integer PRIMARY KEY REFERENCES prospects_immo (id) ON DELETE CASCADE,
    co_ownership_share text,
    hausgeld_monthly numeric(14,2),
    reserve_balance numeric(14,2),
    reserve_target_note text,
    special_levy_open numeric(14,2),
    special_levy_decided numeric(14,2),
    arrears_unit numeric(14,2),
    manager_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    manager_consent_required boolean,
    lawsuits_pending boolean,
    loan_of_community numeric(14,2),
    heating_age_years integer,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS prospect_inspections_immo (
    id serial PRIMARY KEY,
    prospect_id integer NOT NULL REFERENCES prospects_immo (id) ON DELETE CASCADE,
    inspected_on date NOT NULL,
    inspector_employee_id integer,
    expert_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    attendees text,
    overall_condition_code text REFERENCES element_conditions_immo (code) ON DELETE RESTRICT,
    impression text,
    protocol_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS prospect_inspection_findings_immo (
    id serial PRIMARY KEY,
    inspection_id integer NOT NULL REFERENCES prospect_inspections_immo (id) ON DELETE CASCADE,
    element_code text REFERENCES handover_elements_immo (code) ON DELETE RESTRICT,
    defect_category_code text REFERENCES defect_categories_immo (code) ON DELETE RESTRICT,
    condition_code text REFERENCES element_conditions_immo (code) ON DELETE RESTRICT,
    description text NOT NULL,
    cost_estimate numeric(14,2),
    is_urgent boolean DEFAULT false,
    photo_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    unit_label text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS financing_inquiries_immo (
    id serial PRIMARY KEY,
    prospect_id integer REFERENCES prospects_immo (id) ON DELETE RESTRICT,
    acquisition_id integer REFERENCES acquisitions_immo (id) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'draft' REFERENCES financing_inquiry_statuses_immo (code) ON DELETE RESTRICT,
    purchase_price numeric(14,2),
    total_cost numeric(14,2),
    equity_amount numeric(14,2),
    loan_wanted numeric(14,2),
    collateral_value_estimate numeric(14,2),
    wanted_fixed_years integer,
    wanted_repayment_pct numeric(7,4),
    wanted_special_repayment_pct numeric(7,4),
    wanted_disbursement_by date,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS financing_offers_immo (
    id serial PRIMARY KEY,
    inquiry_id integer NOT NULL REFERENCES financing_inquiries_immo (id) ON DELETE CASCADE,
    lender_party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE RESTRICT,
    loan_type_code text REFERENCES loan_types_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'requested' REFERENCES financing_offer_statuses_immo (code) ON DELETE RESTRICT,
    offered_on date,
    valid_until date,
    loan_amount numeric(14,2),
    nominal_rate_pct numeric(7,4),
    effective_rate_pct numeric(7,4),
    fixed_years integer,
    fixed_until date,
    repayment_pct numeric(7,4),
    instalment_amount numeric(14,2),
    special_repayment_pct numeric(7,4),
    special_repayment_note text,
    repayment_free_years integer,
    fee_amount numeric(14,2),
    disagio_pct numeric(7,4),
    commitment_interest_pct numeric(7,4),
    commitment_free_months integer,
    ltv_pct numeric(7,4),
    collateral_note text,
    conditions text,
    conditions_json jsonb,
    remaining_debt_at_fixed_end numeric(14,2),
    total_cost_over_fixed numeric(14,2),
    is_promotional boolean DEFAULT false,
    funding_program_code text REFERENCES funding_programs_immo (code) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    loan_id integer REFERENCES loans_immo (contract_id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS funding_applications_immo (
    id serial PRIMARY KEY,
    program_code text REFERENCES funding_programs_immo (code) ON DELETE RESTRICT,
    prospect_id integer REFERENCES prospects_immo (id) ON DELETE RESTRICT,
    acquisition_id integer REFERENCES acquisitions_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    work_order_id integer REFERENCES work_orders_immo (id) ON DELETE RESTRICT,
    modernization_id integer REFERENCES modernizations_immo (id) ON DELETE RESTRICT,
    applicant_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'planned',
    must_apply_before_start boolean DEFAULT true,
    applied_on date,
    approved_on date,
    amount_applied numeric(14,2),
    amount_approved numeric(14,2),
    amount_paid numeric(14,2),
    proof_due_on date,
    reference_no text,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS condition_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS transaction_condition_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    group_code text,
    legal_ref text,
    blocks_payment boolean DEFAULT false,
    blocks_ownership boolean DEFAULT false,
    deadline_type_code text REFERENCES deadline_types_immo (code) ON DELETE RESTRICT,
    default_days integer,
    day_basis text,
    applies_to_acquisition_kinds text[]
);

CREATE TABLE IF NOT EXISTS transaction_conditions_immo (
    id serial PRIMARY KEY,
    acquisition_id integer NOT NULL REFERENCES acquisitions_immo (id) ON DELETE CASCADE,
    condition_type_code text NOT NULL REFERENCES transaction_condition_types_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'open' REFERENCES condition_statuses_immo (code) ON DELETE RESTRICT,
    responsible_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    requested_on date,
    due_on date,
    fulfilled_on date,
    authority_ref text,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    deadline_id integer REFERENCES deadlines_immo (id) ON DELETE RESTRICT,
    clarification_id integer REFERENCES clarifications_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT uq_transaction_conditions_immo UNIQUE (acquisition_id, condition_type_code, responsible_party_id, due_on)
);

CREATE TABLE IF NOT EXISTS acquisition_payment_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS acquisition_payments_immo (
    id serial PRIMARY KEY,
    acquisition_id integer NOT NULL REFERENCES acquisitions_immo (id) ON DELETE CASCADE,
    payment_kind_code text NOT NULL REFERENCES acquisition_payment_kinds_immo (code) ON DELETE RESTRICT,
    payee_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    payee_iban text,
    escrow_account_ref text,
    amount numeric(14,2) NOT NULL,
    due_on date,
    paid_on date,
    paid_amount numeric(14,2),
    interest_from date,
    default_interest_pct numeric(7,4),
    loan_id integer REFERENCES loans_immo (contract_id) ON DELETE RESTRICT,
    bank_transaction_id integer,
    gl_id integer,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    blocked_by_condition boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS acquisition_tax_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS acquisition_tax_assessments_immo (
    id serial PRIMARY KEY,
    acquisition_id integer NOT NULL REFERENCES acquisitions_immo (id) ON DELETE CASCADE,
    tax_kind_code text NOT NULL DEFAULT 'grest' REFERENCES acquisition_tax_kinds_immo (code) ON DELETE RESTRICT,
    file_ref text,
    assessed_on date,
    notified_on date,
    base_amount numeric(14,2),
    rate_pct numeric(7,4),
    tax_amount numeric(14,2),
    due_on date,
    paid_on date,
    objection_until date,
    objection_filed_on date,
    clearance_certificate_on date,
    clearance_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS proration_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS proration_methods_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS acquisition_prorations_immo (
    id bigserial PRIMARY KEY,
    acquisition_id integer NOT NULL REFERENCES acquisitions_immo (id) ON DELETE CASCADE,
    proration_kind_code text NOT NULL REFERENCES proration_kinds_immo (code) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    cost_item_id integer REFERENCES cost_items_immo (id) ON DELETE RESTRICT,
    charge_id bigint REFERENCES charges_immo (id) ON DELETE RESTRICT,
    period_from date,
    period_to date,
    cutoff_date date NOT NULL,
    total_amount numeric(14,2),
    seller_share numeric(14,2),
    buyer_share numeric(14,2),
    method_code text REFERENCES proration_methods_immo (code) ON DELETE RESTRICT,
    direction_code text,
    settled_on date,
    payment_id bigint REFERENCES payments_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS settlement_responsibles_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS acquisition_settlement_duties_immo (
    id serial PRIMARY KEY,
    acquisition_id integer NOT NULL REFERENCES acquisitions_immo (id) ON DELETE CASCADE,
    billing_group_id integer REFERENCES billing_groups_immo (id) ON DELETE RESTRICT,
    period_from date NOT NULL,
    period_to date NOT NULL,
    responsible_code text NOT NULL REFERENCES settlement_responsibles_immo (code) ON DELETE RESTRICT,
    data_handover_status_code text,
    settlement_id integer REFERENCES settlements_immo (id) ON DELETE RESTRICT,
    deadline_id integer REFERENCES deadlines_immo (id) ON DELETE SET NULL,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS takeover_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS takeover_decisions_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS acquisition_lease_takeovers_immo (
    id serial PRIMARY KEY,
    acquisition_id integer NOT NULL REFERENCES acquisitions_immo (id) ON DELETE CASCADE,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    prospect_unit_id integer REFERENCES prospect_units_immo (id) ON DELETE SET NULL,
    takeover_status_code text NOT NULL DEFAULT 'to_review' REFERENCES takeover_statuses_immo (code) ON DELETE RESTRICT,
    effective_date date,
    notice_sent_on date,
    notice_dispatch_id bigint REFERENCES dispatches_immo (id) ON DELETE RESTRICT,
    notice_received_on date,
    new_bank_account_id integer REFERENCES party_bank_accounts_immo (id) ON DELETE RESTRICT,
    sepa_mandate_action_code text,
    deposit_expected numeric(14,2),
    deposit_confirmed numeric(14,2),
    deposit_transferred_on date,
    deposit_account_id integer REFERENCES party_bank_accounts_immo (id) ON DELETE RESTRICT,
    arrears_amount numeric(14,2),
    prepayment_state_text text,
    estoppel_requested_on date,
    estoppel_received_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS acquisition_contract_decisions_immo (
    id serial PRIMARY KEY,
    acquisition_id integer NOT NULL REFERENCES acquisitions_immo (id) ON DELETE CASCADE,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    contract_family_code text REFERENCES contract_families_immo (code) ON DELETE RESTRICT,
    decision_code text NOT NULL DEFAULT 'open' REFERENCES takeover_decisions_immo (code) ON DELETE RESTRICT,
    legal_basis text,
    decision_deadline date,
    notified_on date,
    terminated_on date,
    replacement_contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS ank_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS ank_watches_immo (
    id serial PRIMARY KEY,
    acquisition_id integer NOT NULL REFERENCES acquisitions_immo (id) ON DELETE CASCADE,
    building_id integer NOT NULL REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    window_start date NOT NULL,
    window_end date NOT NULL,
    base_building_cost numeric(14,2) NOT NULL,
    threshold_pct numeric(7,4) NOT NULL DEFAULT 15,
    warn_at_pct numeric(7,4) DEFAULT 12,
    status_code text NOT NULL DEFAULT 'watching' REFERENCES ank_statuses_immo (code) ON DELETE RESTRICT,
    current_sum numeric(14,2),
    planned_sum numeric(14,2),
    headroom numeric(14,2),
    last_calculated_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);
