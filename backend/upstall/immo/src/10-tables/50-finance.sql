-- Bereich 50-finance: Erwerb, Finanzierung, Steuer (35 Tabellen)

CREATE TABLE IF NOT EXISTS acquisition_cost_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_acquisition_cost boolean DEFAULT true,
    is_financing_cost boolean DEFAULT false,
    is_disposal_cost boolean DEFAULT false,
    split_by_price_share boolean DEFAULT true,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS land_register_sections_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    roman text,
    description text
);

CREATE TABLE IF NOT EXISTS land_register_entry_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    section_code text REFERENCES land_register_sections_immo (code) ON DELETE RESTRICT,
    is_lien boolean DEFAULT false,
    is_encumbrance boolean DEFAULT false,
    needs_amount boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS land_register_entry_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_in_force boolean DEFAULT true
);

CREATE TABLE IF NOT EXISTS encumbrance_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    register_name text,
    is_burden boolean DEFAULT true,
    value_relevant boolean DEFAULT true,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS repayment_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    needs_initial_repayment boolean DEFAULT false,
    needs_instalment_amount boolean DEFAULT false,
    needs_principal_amount boolean DEFAULT false,
    formula_key text,
    description text
);

CREATE TABLE IF NOT EXISTS interest_methods_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    year_basis integer,
    uses_30_day_months boolean DEFAULT false,
    formula_key text
);

CREATE TABLE IF NOT EXISTS loan_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    default_repayment_type_code text REFERENCES repayment_types_immo (code) ON DELETE RESTRICT,
    is_promotional boolean DEFAULT false,
    is_revolving boolean DEFAULT false,
    has_savings_phase boolean DEFAULT false,
    legal_basis text,
    description text
);

CREATE TABLE IF NOT EXISTS loan_purposes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_income_related boolean DEFAULT true,
    description text
);

CREATE TABLE IF NOT EXISTS collateral_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    needs_land_register_entry boolean DEFAULT false,
    needs_counterparty boolean DEFAULT false,
    refers_to_contract boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS loan_event_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    changes_balance boolean DEFAULT false,
    starts_new_term boolean DEFAULT false,
    resets_489_clock boolean DEFAULT false,
    is_termination boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS loan_fee_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_income_related_expense boolean DEFAULT true,
    is_acquisition_cost boolean DEFAULT false,
    distribute_years_default integer,
    legal_ref text,
    note text
);

CREATE TABLE IF NOT EXISTS market_rate_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    term_years numeric(5,1),
    measure_unit_code text DEFAULT 'percent' REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    source_hint text,
    description text
);

CREATE TABLE IF NOT EXISTS property_tax_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS property_tax_models_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    description text,
    note text
);

CREATE TABLE IF NOT EXISTS reserve_norm_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text,
    description text
);

CREATE TABLE IF NOT EXISTS acquisition_objects_immo (
    id serial PRIMARY KEY,
    acquisition_id integer NOT NULL REFERENCES acquisitions_immo (id) ON DELETE CASCADE,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    parcel_id integer REFERENCES parcels_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    share_numerator integer NOT NULL DEFAULT 1,
    share_denominator integer NOT NULL DEFAULT 1,
    area_m2 numeric(12,2),
    price_share numeric(14,2),
    price_land numeric(14,2),
    price_building numeric(14,2),
    price_outdoor numeric(14,2),
    price_inventory numeric(14,2),
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_acquisition_objects_immo_anchor CHECK (num_nonnulls(plot_id, parcel_id, building_id, unit_id) >= 1),
    CONSTRAINT chk_acquisition_objects_immo_share CHECK (share_denominator > 0 AND share_numerator > 0)
);

CREATE TABLE IF NOT EXISTS acquisition_costs_immo (
    id serial PRIMARY KEY,
    acquisition_id integer NOT NULL REFERENCES acquisitions_immo (id) ON DELETE CASCADE,
    cost_type_code text NOT NULL REFERENCES acquisition_cost_types_immo (code) ON DELETE RESTRICT,
    amount numeric(14,2) NOT NULL,
    vat_amount numeric(14,2),
    base_amount numeric(14,2),
    rate_pct numeric(7,4),
    building_share_pct numeric(7,4),
    paid_on date,
    payee_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    ap_id integer REFERENCES ap (id) ON DELETE SET NULL,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    is_estimated boolean DEFAULT false,
    source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    currency text DEFAULT 'EUR',
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_acquisition_costs_immo_amount CHECK (amount >= 0)
);

CREATE TABLE IF NOT EXISTS land_register_sheets_immo (
    id serial PRIMARY KEY,
    court_name text,
    cadastral_district text,
    sheet_no text NOT NULL,
    volume_no text,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    as_of_date date,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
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
    CONSTRAINT chk_land_register_sheets_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS land_register_parcels_immo (
    id serial PRIMARY KEY,
    sheet_id integer NOT NULL REFERENCES land_register_sheets_immo (id) ON DELETE CASCADE,
    parcel_id integer NOT NULL REFERENCES parcels_immo (id) ON DELETE RESTRICT,
    bv_no text,
    share_numerator integer NOT NULL DEFAULT 1,
    share_denominator integer NOT NULL DEFAULT 1,
    area_m2 numeric(12,2),
    land_use_text text,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_land_register_parcels_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_land_register_parcels_immo_share CHECK (share_denominator > 0 AND share_numerator > 0)
);

CREATE TABLE IF NOT EXISTS land_register_entries_immo (
    id serial PRIMARY KEY,
    sheet_id integer NOT NULL REFERENCES land_register_sheets_immo (id) ON DELETE CASCADE,
    section_code text NOT NULL REFERENCES land_register_sections_immo (code) ON DELETE RESTRICT,
    entry_no text NOT NULL,
    entry_type_code text NOT NULL REFERENCES land_register_entry_types_immo (code) ON DELETE RESTRICT,
    status_code text DEFAULT 'active' REFERENCES land_register_entry_statuses_immo (code) ON DELETE RESTRICT,
    parcel_id integer REFERENCES parcels_immo (id) ON DELETE RESTRICT,
    holder_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    holder_text text,
    share_numerator integer,
    share_denominator integer,
    amount numeric(14,2),
    currency text DEFAULT 'EUR',
    interest_rate numeric(7,4),
    ancillary_rate numeric(7,4),
    annual_amount numeric(14,2),
    capital_value numeric(14,2),
    rank_no integer,
    rank_text text,
    ranks_after_entry_id integer REFERENCES land_register_entries_immo (id) ON DELETE RESTRICT,
    is_certificated boolean,
    description text,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    deletion_note text,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_land_register_entries_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_land_register_entries_immo_share CHECK (share_denominator IS NULL OR share_denominator > 0),
    CONSTRAINT chk_land_register_entries_immo_amount CHECK (amount IS NULL OR amount >= 0)
);

CREATE TABLE IF NOT EXISTS encumbrances_immo (
    id serial PRIMARY KEY,
    encumbrance_type_code text NOT NULL REFERENCES encumbrance_types_immo (code) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    parcel_id integer REFERENCES parcels_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    land_register_entry_id integer REFERENCES land_register_entries_immo (id) ON DELETE RESTRICT,
    beneficiary_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    file_ref text,
    title text,
    description text,
    annual_amount numeric(14,2),
    one_time_amount numeric(14,2),
    due_on date,
    value_effect_amount numeric(14,2),
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_encumbrances_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_encumbrances_immo_anchor CHECK (num_nonnulls(plot_id, parcel_id, building_id, land_register_entry_id) >= 1)
);

CREATE TABLE IF NOT EXISTS loans_immo (
    contract_id integer PRIMARY KEY REFERENCES contracts_immo (id) ON DELETE CASCADE,
    loan_type_code text NOT NULL REFERENCES loan_types_immo (code) ON DELETE RESTRICT,
    purpose_code text REFERENCES loan_purposes_immo (code) ON DELETE RESTRICT,
    purpose_text text,
    loan_account_no text,
    nominal_amount numeric(14,2),
    currency text DEFAULT 'EUR',
    disbursement_discount_pct numeric(7,4),
    first_instalment_on date,
    final_due_on date,
    is_forward boolean DEFAULT false,
    forward_start_on date,
    is_consumer_loan boolean,
    is_real_estate_consumer_loan boolean,
    has_incomplete_disclosure boolean DEFAULT false,
    promotional_body text,
    promotional_programme_no text,
    promotional_conditions text,
    erp_bank_account_id integer REFERENCES bank_accounts (id) ON DELETE RESTRICT,
    pl_category_code text DEFAULT 'interest_expense' REFERENCES pl_categories_immo (code) ON DELETE RESTRICT,
    project_id integer REFERENCES project (id) ON DELETE RESTRICT,
    is_demo boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_loans_immo_nominal CHECK (nominal_amount IS NULL OR nominal_amount >= 0)
);

CREATE TABLE IF NOT EXISTS loan_disbursements_immo (
    id serial PRIMARY KEY,
    loan_id integer NOT NULL REFERENCES loans_immo (contract_id) ON DELETE CASCADE,
    disbursed_on date NOT NULL,
    amount numeric(14,2) NOT NULL,
    net_amount numeric(14,2),
    purpose_text text,
    replaced_loan_id integer REFERENCES loans_immo (contract_id) ON DELETE RESTRICT,
    is_planned boolean DEFAULT false,
    bank_transaction_id integer,
    source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_loan_disbursements_immo_amount CHECK (amount >= 0)
);

CREATE TABLE IF NOT EXISTS loan_terms_immo (
    id serial PRIMARY KEY,
    loan_id integer NOT NULL REFERENCES loans_immo (contract_id) ON DELETE CASCADE,
    phase_no integer,
    agreed_on date,
    is_new_agreement boolean DEFAULT false,
    rate_nominal numeric(7,4),
    rate_effective numeric(7,4),
    fixed_rate_until date,
    is_variable_rate boolean DEFAULT false,
    reference_rate_code text REFERENCES market_rate_types_immo (code) ON DELETE RESTRICT,
    margin_pct numeric(7,4),
    interest_method_code text DEFAULT 'thirty_360' REFERENCES interest_methods_immo (code) ON DELETE RESTRICT,
    repayment_type_code text DEFAULT 'annuity' REFERENCES repayment_types_immo (code) ON DELETE RESTRICT,
    initial_repayment_pct numeric(7,4),
    instalment_amount numeric(14,2),
    principal_instalment_amount numeric(14,2),
    instalment_interval_code text DEFAULT 'monthly' REFERENCES billing_intervals_immo (code) ON DELETE RESTRICT,
    due_rule_code text REFERENCES due_rules_immo (code) ON DELETE RESTRICT,
    due_day integer,
    opening_balance numeric(14,2),
    grace_months integer,
    special_repay_pct_pa numeric(7,4),
    special_repay_amount_pa numeric(14,2),
    special_repay_per_loan_year boolean DEFAULT false,
    special_repay_cumulative boolean DEFAULT false,
    special_repay_fee_pct numeric(7,4),
    special_repay_notice_days integer,
    special_repay_rule_text text,
    commitment_fee_pct_pm numeric(7,4),
    commitment_free_months integer,
    forward_premium_pct numeric(7,4),
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_loan_terms_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS loan_events_immo (
    id bigserial PRIMARY KEY,
    loan_id integer NOT NULL REFERENCES loans_immo (contract_id) ON DELETE CASCADE,
    event_type_code text NOT NULL REFERENCES loan_event_types_immo (code) ON DELETE RESTRICT,
    event_date date NOT NULL,
    effective_date date,
    amount numeric(14,2),
    fee_type_code text REFERENCES loan_fee_types_immo (code) ON DELETE RESTRICT,
    term_id integer REFERENCES loan_terms_immo (id) ON DELETE RESTRICT,
    related_loan_id integer REFERENCES loans_immo (contract_id) ON DELETE RESTRICT,
    notice_given_on date,
    notice_period_months integer,
    is_planned boolean DEFAULT false,
    bank_transaction_id integer,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_loan_events_immo_amount CHECK (amount IS NULL OR amount >= 0)
);

CREATE TABLE IF NOT EXISTS loan_installments_immo (
    id bigserial PRIMARY KEY,
    loan_id integer NOT NULL REFERENCES loans_immo (contract_id) ON DELETE CASCADE,
    due_on date NOT NULL,
    paid_on date,
    interest_amount numeric(14,2),
    principal_amount numeric(14,2),
    special_repay_amount numeric(14,2),
    fee_amount numeric(14,2),
    total_amount numeric(14,2),
    balance_after numeric(14,2),
    period_from date,
    period_to date,
    is_planned boolean DEFAULT false,
    bank_transaction_id integer,
    gl_id integer REFERENCES gl (id) ON DELETE SET NULL,
    source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_loan_installments_immo_period_to CHECK (period_to IS NULL OR period_from IS NULL OR period_to >= period_from)
);

CREATE TABLE IF NOT EXISTS loan_balances_immo (
    id bigserial PRIMARY KEY,
    loan_id integer NOT NULL REFERENCES loans_immo (contract_id) ON DELETE CASCADE,
    balance_date date NOT NULL,
    balance numeric(14,2) NOT NULL,
    statement_year integer,
    interest_year numeric(14,2),
    principal_year numeric(14,2),
    special_repay_year numeric(14,2),
    fees_year numeric(14,2),
    special_repay_remaining numeric(14,2),
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS depreciation_entries_immo (
    id bigserial PRIMARY KEY,
    base_id integer NOT NULL REFERENCES depreciation_bases_immo (id) ON DELETE CASCADE,
    tax_year integer NOT NULL,
    amount numeric(14,2) NOT NULL,
    months integer,
    residual_value_end numeric(14,2),
    is_override boolean DEFAULT false,
    is_final boolean DEFAULT false,
    source_code text DEFAULT 'calculation' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS loan_object_shares_immo (
    id serial PRIMARY KEY,
    loan_id integer NOT NULL REFERENCES loans_immo (contract_id) ON DELETE CASCADE,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    purpose_code text REFERENCES loan_purposes_immo (code) ON DELETE RESTRICT,
    acquisition_id integer REFERENCES acquisitions_immo (id) ON DELETE RESTRICT,
    capital_expenditure_id integer REFERENCES capital_expenditures_immo (id) ON DELETE RESTRICT,
    share_pct numeric(7,4),
    share_amount numeric(14,2),
    deductible_pct numeric(7,4) DEFAULT 100,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_loan_object_shares_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_loan_object_shares_immo_anchor CHECK (num_nonnulls(plot_id, building_id, unit_id) = 1),
    CONSTRAINT chk_loan_object_shares_immo_share CHECK (share_pct IS NULL OR (share_pct >= 0 AND share_pct <= 100)),
    CONSTRAINT chk_loan_object_shares_immo_deductible CHECK (deductible_pct IS NULL OR (deductible_pct >= 0 AND deductible_pct <= 100))
);

CREATE TABLE IF NOT EXISTS loan_collaterals_immo (
    id serial PRIMARY KEY,
    loan_id integer NOT NULL REFERENCES loans_immo (contract_id) ON DELETE CASCADE,
    collateral_type_code text NOT NULL REFERENCES collateral_types_immo (code) ON DELETE RESTRICT,
    land_register_entry_id integer REFERENCES land_register_entries_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    counterparty_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    secured_amount numeric(14,2),
    description text,
    covers_other_loans boolean DEFAULT false,
    release_condition text,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_loan_collaterals_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS market_rates_immo (
    id serial PRIMARY KEY,
    rate_type_code text NOT NULL REFERENCES market_rate_types_immo (code) ON DELETE RESTRICT,
    rate_date date NOT NULL,
    value numeric(9,5) NOT NULL,
    source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    source_ref text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS property_tax_assessments_immo (
    id serial PRIMARY KEY,
    plot_id integer NOT NULL REFERENCES plots_immo (id) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    tax_kind_code text DEFAULT 'grundsteuer_b' REFERENCES property_tax_kinds_immo (code) ON DELETE RESTRICT,
    model_code text DEFAULT 'federal' REFERENCES property_tax_models_immo (code) ON DELETE RESTRICT,
    municipality_code text REFERENCES regions_immo (code) ON DELETE RESTRICT,
    file_ref text,
    tax_ref text,
    main_valuation_date date,
    value_notice_date date,
    tax_value numeric(14,2),
    measure_rate_permille numeric(9,5),
    reduction_pct numeric(7,4),
    measure_amount numeric(14,2),
    measure_notice_date date,
    hebesatz_pct numeric(7,2),
    annual_amount numeric(14,2),
    notice_date date,
    is_tax_exempt boolean DEFAULT false,
    pays_yearly boolean DEFAULT false,
    objection_deadline date,
    objection_filed_on date,
    objection_note text,
    cost_type_code text REFERENCES cost_types_immo (code) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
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
    CONSTRAINT chk_property_tax_assessments_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS property_tax_installments_immo (
    id bigserial PRIMARY KEY,
    assessment_id integer NOT NULL REFERENCES property_tax_assessments_immo (id) ON DELETE CASCADE,
    due_on date NOT NULL,
    amount numeric(14,2) NOT NULL,
    paid_on date,
    paid_amount numeric(14,2),
    cost_item_id integer REFERENCES cost_items_immo (id) ON DELETE RESTRICT,
    bank_transaction_id integer,
    note text
);

CREATE TABLE IF NOT EXISTS reserve_norms_immo (
    id serial PRIMARY KEY,
    norm_type_code text NOT NULL REFERENCES reserve_norm_types_immo (code) ON DELETE RESTRICT,
    age_from_years integer,
    age_to_years integer,
    amount_per_m2_year numeric(12,6),
    factor numeric(9,4),
    period_years integer,
    index_note text,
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
    CONSTRAINT chk_reserve_norms_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);
