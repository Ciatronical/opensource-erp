-- Bereich 10-contracts: Verträge und Miete (47 Tabellen)

CREATE TABLE IF NOT EXISTS lease_sides_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS permission_policies_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS lease_cost_bearers_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS agreement_bases_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS service_charge_modes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text,
    is_settled boolean DEFAULT false,
    is_prepaid boolean DEFAULT false,
    is_flat boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS term_reasons_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text,
    needs_written_notice boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS option_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS restriction_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    side_code text REFERENCES lease_sides_immo (code) ON DELETE RESTRICT,
    legal_basis text,
    blocks_termination boolean DEFAULT false,
    blocks_rent_increase boolean DEFAULT false,
    max_years numeric(4,1)
);

CREATE TABLE IF NOT EXISTS clause_categories_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS clause_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS clause_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    category_code text REFERENCES clause_categories_immo (code) ON DELETE RESTRICT,
    usage_class_code text REFERENCES usage_classes_immo (code) ON DELETE RESTRICT,
    params_schema jsonb,
    legal_note text,
    is_agb_sensitive boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS lease_cost_categories_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    betrkv_no text,
    is_allocable_residential boolean DEFAULT false,
    legal_ref text,
    cost_type_code text REFERENCES cost_types_immo (code) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS land_lease_purposes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS land_lease_adjustments_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text,
    is_automatic boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS billing_deadline_rules_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text,
    is_statutory boolean DEFAULT false,
    default_months integer
);

CREATE TABLE IF NOT EXISTS rent_cap_exemptions_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text,
    needs_proof boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS consent_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS cap_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text,
    legal_param_prefix text
);

CREATE TABLE IF NOT EXISTS notice_period_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text,
    algorithm text
);

CREATE TABLE IF NOT EXISTS notice_forms_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text
);

CREATE TABLE IF NOT EXISTS termination_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text,
    is_unilateral boolean DEFAULT true,
    is_immediate boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS termination_reasons_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_basis text,
    side_code text REFERENCES lease_sides_immo (code) ON DELETE RESTRICT,
    requires_reason_text boolean DEFAULT false,
    requires_warning boolean DEFAULT false,
    is_immediate boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS termination_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_final boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS deposit_transaction_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    sign integer
);

CREATE TABLE IF NOT EXISTS public_holidays_immo (
    id serial PRIMARY KEY,
    region_code text NOT NULL REFERENCES regions_immo (code) ON DELETE RESTRICT,
    holiday_date date NOT NULL,
    name text NOT NULL,
    source text,
    verified_on date
);

CREATE TABLE IF NOT EXISTS index_values_immo (
    id serial PRIMARY KEY,
    series_code text NOT NULL REFERENCES index_series_immo (code) ON DELETE RESTRICT,
    ref_month date NOT NULL,
    value numeric(12,3) NOT NULL,
    is_provisional boolean DEFAULT false,
    published_on date,
    source text,
    verified_on date,
    note text,
    CONSTRAINT chk_index_values_immo_month CHECK (EXTRACT(DAY FROM ref_month) = 1)
);

CREATE TABLE IF NOT EXISTS leases_immo (
    contract_id integer PRIMARY KEY REFERENCES contracts_immo (id) ON DELETE CASCADE,
    usage_class_code text NOT NULL DEFAULT 'residential' REFERENCES usage_classes_immo (code) ON DELETE RESTRICT,
    use_purpose text,
    is_free_of_charge boolean DEFAULT false,
    usage_right_text text,
    is_furnished boolean DEFAULT false,
    is_price_bound boolean DEFAULT false,
    price_bound_until date,
    handed_over_on date,
    rent_payment_start date,
    value_date_decisive boolean DEFAULT true,
    term_reason_code text REFERENCES term_reasons_immo (code) ON DELETE RESTRICT,
    term_reason_text text,
    term_reason_declared_on date,
    landlord_notice_months integer,
    notice_remark text,
    tacit_renewal_excluded boolean DEFAULT true,
    rent_cap_applicable boolean,
    rent_cap_exemption_code text REFERENCES rent_cap_exemptions_immo (code) ON DELETE RESTRICT,
    rent_cap_reference_per_m2 numeric(12,4),
    previous_rent_net numeric(14,2),
    previous_rent_disclosed_on date,
    rent_cap_reviewed_on date,
    energy_certificate_handed_on date,
    energy_certificate_id integer REFERENCES energy_certificates_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS lease_terms_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE CASCADE,
    rent_model_code text NOT NULL DEFAULT 'free' REFERENCES rent_models_immo (code) ON DELETE RESTRICT,
    service_charge_mode_code text REFERENCES service_charge_modes_immo (code) ON DELETE RESTRICT,
    vat_status_code text REFERENCES vat_statuses_immo (code) ON DELETE RESTRICT,
    vat_basis_text text,
    vat_option_declared_on date,
    vat_rate numeric(5,2),
    vat_on_prepayments boolean DEFAULT true,
    vat_on_settlement boolean DEFAULT true,
    costs_allocated_net boolean DEFAULT false,
    billing_deadline_rule_code text REFERENCES billing_deadline_rules_immo (code) ON DELETE RESTRICT,
    billing_deadline_months integer,
    billing_year_start_month integer DEFAULT 1,
    payment_due_days integer,
    heating_consumption_pct numeric(7,4),
    turnover_rate_pct numeric(7,4),
    turnover_min_rent numeric(14,2),
    turnover_report_months integer,
    adjustment_text text,
    valid_from date NOT NULL,
    valid_to date,
    default_key_type_code text REFERENCES alloc_key_types_immo (code) ON DELETE RESTRICT,
    default_metric_type_code text REFERENCES metric_types_immo (code) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_lease_terms_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_lease_terms_immo_year_start CHECK (billing_year_start_month IS NULL OR (billing_year_start_month >= 1 AND billing_year_start_month <= 12))
);

CREATE TABLE IF NOT EXISTS lease_cost_agreements_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE CASCADE,
    cost_type_code text NOT NULL REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    is_agreed boolean NOT NULL DEFAULT true,
    agreement_basis_code text DEFAULT 'contract_text' REFERENCES agreement_bases_immo (code) ON DELETE RESTRICT,
    is_billed_directly boolean DEFAULT false,
    time_basis_code text REFERENCES time_bases_immo (code) ON DELETE RESTRICT,
    share_pct numeric(7,4),
    fixed_amount numeric(14,2),
    fixed_interval_code text REFERENCES billing_intervals_immo (code) ON DELETE RESTRICT,
    cap_amount numeric(14,2),
    cap_pct numeric(7,4),
    text_ref text,
    valid_from date NOT NULL,
    valid_to date,
    key_type_code text REFERENCES alloc_key_types_immo (code) ON DELETE RESTRICT,
    metric_type_code text REFERENCES metric_types_immo (code) ON DELETE RESTRICT,
    use_agreed_key boolean DEFAULT false,
    is_lump_sum boolean DEFAULT false,
    settlement_kind_code text REFERENCES settlement_kinds_immo (code) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_lease_cost_agreements_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS lease_options_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE CASCADE,
    option_type_code text NOT NULL REFERENCES option_types_immo (code) ON DELETE RESTRICT,
    side_code text NOT NULL REFERENCES lease_sides_immo (code) ON DELETE RESTRICT,
    extension_months integer,
    notice_before_months integer,
    is_automatic boolean DEFAULT false,
    rent_effect_text text,
    exercised_on date,
    exercised_by_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    resulting_valid_to date,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_lease_options_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS lease_restrictions_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE CASCADE,
    restriction_type_code text NOT NULL REFERENCES restriction_types_immo (code) ON DELETE RESTRICT,
    agreed_on date,
    is_individual boolean DEFAULT false,
    basis_text text,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_lease_restrictions_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS contract_clauses_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE CASCADE,
    clause_type_code text NOT NULL REFERENCES clause_types_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'agreed' REFERENCES clause_statuses_immo (code) ON DELETE RESTRICT,
    contract_object_id integer REFERENCES contract_objects_immo (id) ON DELETE RESTRICT,
    numeric_value numeric(14,4),
    period_months integer,
    text_value text,
    params jsonb,
    source_ref text,
    legal_note text,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_contract_clauses_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS lease_turnover_reports_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE CASCADE,
    period_from date NOT NULL,
    period_to date NOT NULL,
    turnover_net numeric(14,2) NOT NULL,
    rent_due numeric(14,2),
    reported_on date,
    is_verified boolean DEFAULT false,
    contract_item_id integer REFERENCES contract_items_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_lease_turnover_reports_immo_period CHECK (period_to >= period_from)
);

CREATE TABLE IF NOT EXISTS land_leases_immo (
    contract_id integer PRIMARY KEY REFERENCES contracts_immo (id) ON DELETE CASCADE,
    purpose_code text REFERENCES land_lease_purposes_immo (code) ON DELETE RESTRICT,
    purpose_text text,
    is_partial_area boolean DEFAULT false,
    main_contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    follows_main_term boolean DEFAULT false,
    min_term_months integer,
    lease_year_start_month integer DEFAULT 1,
    notice_text text,
    notice_conflict boolean DEFAULT false,
    sublease_policy_code text DEFAULT 'unknown' REFERENCES permission_policies_immo (code) ON DELETE RESTRICT,
    sublease_note text,
    adjustment_clause_code text DEFAULT 'none' REFERENCES land_lease_adjustments_immo (code) ON DELETE RESTRICT,
    adjustment_note text,
    restoration_obligation boolean DEFAULT false,
    restoration_text text,
    buildings_pass_to_lessor boolean DEFAULT false,
    erbbau_term_years integer,
    erbbau_register_ref text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS land_lease_cost_bearers_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE CASCADE,
    cost_category_code text NOT NULL REFERENCES lease_cost_categories_immo (code) ON DELETE RESTRICT,
    bearer_code text NOT NULL REFERENCES lease_cost_bearers_immo (code) ON DELETE RESTRICT,
    share_pct numeric(7,4),
    pass_through_to_tenants boolean DEFAULT false,
    basis_text text,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_land_lease_cost_bearers_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS modernization_costs_immo (
    id serial PRIMARY KEY,
    modernization_id integer NOT NULL REFERENCES modernizations_immo (id) ON DELETE CASCADE,
    ap_id integer REFERENCES ap (id) ON DELETE SET NULL,
    cost_item_id integer REFERENCES cost_items_immo (id) ON DELETE RESTRICT,
    description text NOT NULL,
    vendor_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    invoice_date date,
    amount numeric(14,2) NOT NULL,
    maintenance_share_pct numeric(7,4),
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS rent_increase_recipients_immo (
    id serial PRIMARY KEY,
    rent_increase_id integer NOT NULL REFERENCES rent_increases_immo (id) ON DELETE CASCADE,
    contract_party_id integer REFERENCES contract_parties_immo (id) ON DELETE RESTRICT,
    party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE RESTRICT,
    address_id integer REFERENCES party_addresses_immo (id) ON DELETE RESTRICT,
    sent_on date,
    received_on date,
    delivery_note text,
    dispatch_id bigint REFERENCES dispatches_immo (id) ON DELETE RESTRICT,
    consent_status_code text NOT NULL DEFAULT 'requested' REFERENCES consent_statuses_immo (code) ON DELETE RESTRICT,
    consent_on date,
    consent_amount numeric(14,2),
    consent_document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS rent_increase_comparables_immo (
    id serial PRIMARY KEY,
    rent_increase_id integer NOT NULL REFERENCES rent_increases_immo (id) ON DELETE CASCADE,
    position_no integer NOT NULL,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    is_own_stock boolean DEFAULT false,
    street text,
    zipcode text,
    city text,
    location_text text,
    living_area_m2 numeric(12,2),
    year_built integer,
    equipment_note text,
    rent_net numeric(14,2),
    rent_per_m2 numeric(12,4),
    rent_since date,
    is_identifiable boolean DEFAULT true,
    comparability_note text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS modernization_cap_entries_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    cap_kind_code text NOT NULL DEFAULT 'sec_559_3a' REFERENCES cap_kinds_immo (code) ON DELETE RESTRICT,
    rent_increase_id integer REFERENCES rent_increases_immo (id) ON DELETE RESTRICT,
    area_m2 numeric(12,2),
    monthly_amount numeric(14,2) NOT NULL,
    per_m2_amount numeric(12,6) NOT NULL,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_modernization_cap_entries_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS notice_rules_immo (
    id serial PRIMARY KEY,
    code text NOT NULL,
    name text NOT NULL,
    sort integer DEFAULT 0,
    country text DEFAULT 'DE',
    region_code text REFERENCES regions_immo (code) ON DELETE RESTRICT,
    contract_family_code text REFERENCES contract_families_immo (code) ON DELETE RESTRICT,
    usage_class_code text REFERENCES usage_classes_immo (code) ON DELETE RESTRICT,
    termination_kind_code text DEFAULT 'ordinary' REFERENCES termination_kinds_immo (code) ON DELETE RESTRICT,
    side_code text NOT NULL DEFAULT 'both' REFERENCES lease_sides_immo (code) ON DELETE RESTRICT,
    tenancy_years_from numeric(6,2) DEFAULT 0,
    tenancy_years_until numeric(6,2),
    period_kind_code text NOT NULL REFERENCES notice_period_kinds_immo (code) ON DELETE RESTRICT,
    period_months integer,
    cutoff_working_day integer,
    counts_saturday boolean DEFAULT true,
    window_months integer,
    term_code text REFERENCES notice_terms_immo (code) ON DELETE RESTRICT,
    reason_required boolean DEFAULT false,
    form_code text REFERENCES notice_forms_immo (code) ON DELETE RESTRICT,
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
    CONSTRAINT chk_notice_rules_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS terminations_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    contract_party_id integer REFERENCES contract_parties_immo (id) ON DELETE RESTRICT,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    termination_kind_code text NOT NULL DEFAULT 'ordinary' REFERENCES termination_kinds_immo (code) ON DELETE RESTRICT,
    side_code text NOT NULL REFERENCES lease_sides_immo (code) ON DELETE RESTRICT,
    reason_code text REFERENCES termination_reasons_immo (code) ON DELETE RESTRICT,
    reason_text text,
    status_code text NOT NULL DEFAULT 'draft' REFERENCES termination_statuses_immo (code) ON DELETE RESTRICT,
    notice_rule_id integer REFERENCES notice_rules_immo (id) ON DELETE RESTRICT,
    lease_option_id integer REFERENCES lease_options_immo (id) ON DELETE RESTRICT,
    cause_rent_increase_id integer REFERENCES rent_increases_immo (id) ON DELETE RESTRICT,
    cause_modernization_id integer REFERENCES modernizations_immo (id) ON DELETE RESTRICT,
    form_code text REFERENCES notice_forms_immo (code) ON DELETE RESTRICT,
    declared_on date,
    dispatched_on date,
    received_on date,
    delivery_note text,
    requested_end date,
    notice_months integer,
    tenure_years numeric(6,2),
    latest_receipt_for_end date,
    earliest_end date,
    end_date date,
    warning_given_on date,
    arrears_amount numeric(14,2),
    arrears_cured_on date,
    objection_notice_given boolean,
    objection_deadline date,
    objection_received_on date,
    objection_outcome text,
    move_out_deadline date,
    moved_out_on date,
    final_billing_due_on date,
    deposit_return_due_on date,
    successor_contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    applied_at timestamptz,
    applied_by integer,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    dispatch_id bigint REFERENCES dispatches_immo (id) ON DELETE RESTRICT,
    deadline_id integer REFERENCES deadlines_immo (id) ON DELETE SET NULL,
    calculation jsonb,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS deposit_installments_immo (
    id serial PRIMARY KEY,
    deposit_id integer NOT NULL REFERENCES deposits_immo (id) ON DELETE CASCADE,
    installment_no integer NOT NULL,
    due_on date NOT NULL,
    amount numeric(14,2) NOT NULL,
    charge_id bigint REFERENCES charges_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS deposit_transactions_immo (
    id bigserial PRIMARY KEY,
    deposit_id integer NOT NULL REFERENCES deposits_immo (id) ON DELETE RESTRICT,
    transaction_kind_code text NOT NULL REFERENCES deposit_transaction_kinds_immo (code) ON DELETE RESTRICT,
    booked_on date NOT NULL,
    value_on date,
    amount numeric(14,2) NOT NULL,
    installment_id integer REFERENCES deposit_installments_immo (id) ON DELETE RESTRICT,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    payment_id bigint REFERENCES payments_immo (id) ON DELETE RESTRICT,
    bank_transaction_id integer,
    interest_from date,
    interest_to date,
    interest_rate_pct numeric(7,4),
    tax_withheld numeric(14,2),
    reverses_id bigint REFERENCES deposit_transactions_immo (id) ON DELETE RESTRICT,
    reason text,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_deposit_transactions_immo_amount CHECK (amount >= 0),
    CONSTRAINT chk_deposit_transactions_immo_interest_to CHECK (interest_to IS NULL OR interest_from IS NULL OR interest_to >= interest_from)
);

CREATE TABLE IF NOT EXISTS fee_bases_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS unit_usages_immo (
    id serial PRIMARY KEY,
    unit_id integer NOT NULL REFERENCES units_immo (id) ON DELETE CASCADE,
    unit_type_code text NOT NULL REFERENCES unit_types_immo (code) ON DELETE RESTRICT,
    usage_class_code text REFERENCES usage_classes_immo (code) ON DELETE RESTRICT,
    building_permit_id integer REFERENCES building_permits_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_unit_usages_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS management_fee_rules_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE CASCADE,
    fee_basis_code text NOT NULL REFERENCES fee_bases_immo (code) ON DELETE RESTRICT,
    rate numeric(12,6),
    min_amount numeric(14,2),
    max_amount numeric(14,2),
    tax_rate numeric(5,2),
    description text,
    valid_from date NOT NULL,
    valid_to date,
    per_unit_amount numeric(14,2),
    vat_treatment_code text REFERENCES vat_treatments_immo (code) ON DELETE RESTRICT,
    charge_kind_code text REFERENCES charge_kinds_immo (code) ON DELETE RESTRICT,
    retain_from_balance boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_management_fee_rules_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS applicant_disclosures_immo (
    id serial PRIMARY KEY,
    applicant_id integer NOT NULL REFERENCES applicants_immo (id) ON DELETE CASCADE,
    household_size integer,
    monthly_net_income numeric(14,2),
    employer text,
    provided_on date,
    consent_on date,
    delete_after date,
    anonymized_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);
