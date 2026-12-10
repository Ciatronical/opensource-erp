-- Bereich 30-payments: Zahlungen, Bank, Ergebnis (34 Tabellen)

CREATE TABLE IF NOT EXISTS profit_methods_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS vat_reporting_methods_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS pl_bases_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS allocation_strategies_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    legal_ref text
);

CREATE TABLE IF NOT EXISTS allocation_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    touches_charge boolean DEFAULT true,
    is_cash boolean DEFAULT true
);

CREATE TABLE IF NOT EXISTS charge_kind_item_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    item_type_code text NOT NULL REFERENCES contract_item_types_immo (code) ON DELETE RESTRICT,
    charge_kind_code text NOT NULL REFERENCES charge_kinds_immo (code) ON DELETE RESTRICT,
    expense_charge_kind_code text REFERENCES charge_kinds_immo (code) ON DELETE RESTRICT,
    account_role_code text REFERENCES account_roles_immo (code) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS suggestion_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS suggestion_flags_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS remainder_handlings_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS dunning_item_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS reduction_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS reduction_bases_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS reduction_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS owner_statement_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS pl_entry_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS ledger_settings_immo (
    id serial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    posting_mode_code text REFERENCES posting_modes_immo (code) ON DELETE RESTRICT,
    profit_method_code text REFERENCES profit_methods_immo (code) ON DELETE RESTRICT,
    vat_method_code text REFERENCES vat_reporting_methods_immo (code) ON DELETE RESTRICT,
    pl_basis_code text REFERENCES pl_bases_immo (code) ON DELETE RESTRICT,
    allocation_strategy_code text REFERENCES allocation_strategies_immo (code) ON DELETE RESTRICT,
    default_remainder_code text REFERENCES remainder_handlings_immo (code) ON DELETE RESTRICT,
    auto_book_min_confidence numeric(5,4) DEFAULT 0.9000,
    amount_tolerance numeric(14,2) DEFAULT 0,
    charge_horizon_months integer DEFAULT 3,
    book_charges_in_advance boolean DEFAULT false,
    ar_invnumber_prefix text,
    apply_ten_day_rule boolean DEFAULT true,
    late_interest_enabled boolean DEFAULT true,
    dunning_fees_enabled boolean DEFAULT false,
    auto_run_charges boolean DEFAULT false,
    valid_from date NOT NULL,
    valid_to date,
    sepa_creditor_id text,
    enforce_period_lock boolean DEFAULT true,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_ledger_settings_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS ledger_bank_accounts_immo (
    id serial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    purpose_code text NOT NULL REFERENCES bank_account_purposes_immo (code) ON DELETE RESTRICT,
    bank_account_id integer NOT NULL REFERENCES bank_accounts (id) ON DELETE RESTRICT,
    party_bank_account_id integer REFERENCES party_bank_accounts_immo (id) ON DELETE RESTRICT,
    is_default boolean DEFAULT false,
    use_for_matching boolean DEFAULT true,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_ledger_bank_accounts_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS payer_account_charge_kinds_immo (
    id serial PRIMARY KEY,
    payer_account_id integer NOT NULL REFERENCES payer_accounts_immo (id) ON DELETE CASCADE,
    charge_kind_code text NOT NULL REFERENCES charge_kinds_immo (code) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS payment_match_rules_immo (
    id serial PRIMARY KEY,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    name text,
    direction_code text REFERENCES contract_directions_immo (code) ON DELETE RESTRICT,
    match_iban text,
    match_name_pattern text,
    match_purpose_pattern text,
    match_reference text,
    expected_amount numeric(14,2),
    amount_tolerance numeric(14,2),
    min_amount numeric(14,2),
    max_amount numeric(14,2),
    is_standing_order boolean DEFAULT false,
    interval_code text REFERENCES billing_intervals_immo (code) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    contract_item_id integer REFERENCES contract_items_immo (id) ON DELETE RESTRICT,
    charge_kind_code text REFERENCES charge_kinds_immo (code) ON DELETE RESTRICT,
    payer_account_id integer REFERENCES payer_accounts_immo (id) ON DELETE RESTRICT,
    priority integer DEFAULT 100,
    confidence_boost numeric(5,4),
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
    CONSTRAINT chk_payment_match_rules_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS payment_plan_installments_immo (
    id serial PRIMARY KEY,
    payment_plan_id integer NOT NULL REFERENCES payment_plans_immo (id) ON DELETE CASCADE,
    seq integer NOT NULL,
    due_date date NOT NULL,
    amount numeric(14,2) NOT NULL,
    paid_amount numeric(14,2) DEFAULT 0,
    paid_on date,
    note text
);

CREATE TABLE IF NOT EXISTS payment_allocations_immo (
    id bigserial PRIMARY KEY,
    payment_id bigint NOT NULL REFERENCES payments_immo (id) ON DELETE CASCADE,
    charge_id bigint REFERENCES charges_immo (id) ON DELETE RESTRICT,
    allocation_kind_code text NOT NULL DEFAULT 'charge' REFERENCES allocation_kinds_immo (code) ON DELETE RESTRICT,
    amount numeric(14,2) NOT NULL,
    chart_accno text,
    chart_id integer REFERENCES chart (id) ON DELETE RESTRICT,
    tax_id integer REFERENCES tax (id) ON DELETE RESTRICT,
    net_amount numeric(14,2),
    tax_amount numeric(14,2),
    pl_category_code text REFERENCES pl_categories_immo (code) ON DELETE RESTRICT,
    accrual_period_from date,
    accrual_period_to date,
    tax_year integer,
    ar_id integer REFERENCES ar (id) ON DELETE SET NULL,
    gl_id integer REFERENCES gl (id) ON DELETE SET NULL,
    acc_trans_id bigint,
    reversed_at timestamptz,
    reversed_by integer,
    note text,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    CONSTRAINT chk_payment_allocations_immo_accrual_period_to CHECK (accrual_period_to IS NULL OR accrual_period_from IS NULL OR accrual_period_to >= accrual_period_from)
);

CREATE TABLE IF NOT EXISTS payment_suggestions_immo (
    id bigserial PRIMARY KEY,
    bank_transaction_id integer NOT NULL,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE CASCADE,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    payer_account_id integer REFERENCES payer_accounts_immo (id) ON DELETE SET NULL,
    match_rule_id integer REFERENCES payment_match_rules_immo (id) ON DELETE SET NULL,
    confidence numeric(5,4),
    match_method_code text REFERENCES match_methods_immo (code) ON DELETE RESTRICT,
    plan jsonb,
    remainder_code text REFERENCES remainder_handlings_immo (code) ON DELETE RESTRICT,
    flags text[],
    score_details jsonb,
    status_code text NOT NULL DEFAULT 'open' REFERENCES suggestion_statuses_immo (code) ON DELETE RESTRICT,
    payment_id bigint REFERENCES payments_immo (id) ON DELETE SET NULL,
    rejected_by integer,
    rejected_at timestamptz,
    reject_reason text,
    computed_at timestamptz DEFAULT now(),
    note text,
    created_at timestamptz DEFAULT now()
);

CREATE TABLE IF NOT EXISTS payment_plan_charges_immo (
    id serial PRIMARY KEY,
    payment_plan_id integer NOT NULL REFERENCES payment_plans_immo (id) ON DELETE CASCADE,
    charge_id bigint NOT NULL REFERENCES charges_immo (id) ON DELETE RESTRICT,
    amount_covered numeric(14,2)
);

CREATE TABLE IF NOT EXISTS dunning_items_immo (
    id bigserial PRIMARY KEY,
    dunning_id integer NOT NULL REFERENCES dunnings_immo (id) ON DELETE CASCADE,
    charge_id bigint REFERENCES charges_immo (id) ON DELETE RESTRICT,
    item_kind_code text NOT NULL REFERENCES dunning_item_kinds_immo (code) ON DELETE RESTRICT,
    description text,
    base_amount numeric(14,2),
    interest_from date,
    interest_to date,
    interest_days integer,
    interest_rate_pct numeric(7,4),
    amount numeric(14,2) NOT NULL,
    created_at timestamptz DEFAULT now(),
    CONSTRAINT chk_dunning_items_immo_interest_to CHECK (interest_to IS NULL OR interest_from IS NULL OR interest_to >= interest_from)
);

CREATE TABLE IF NOT EXISTS rent_reductions_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    contract_object_id integer REFERENCES contract_objects_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    reduction_kind_code text NOT NULL REFERENCES reduction_kinds_immo (code) ON DELETE RESTRICT,
    base_code text REFERENCES reduction_bases_immo (code) ON DELETE RESTRICT,
    percent numeric(7,4),
    fixed_amount numeric(14,2),
    reason_text text,
    legal_basis text DEFAULT '§ 536 BGB',
    defect_id integer REFERENCES defects_immo (id) ON DELETE RESTRICT,
    defect_notified_on date,
    status_code text NOT NULL DEFAULT 'announced' REFERENCES reduction_statuses_immo (code) ON DELETE RESTRICT,
    credit_charge_id bigint REFERENCES charges_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_rent_reductions_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS tax_form_lines_immo (
    id serial PRIMARY KEY,
    form_code text NOT NULL,
    tax_year integer NOT NULL,
    line_no text NOT NULL,
    label text NOT NULL,
    group_code text REFERENCES tax_form_groups_immo (code) ON DELETE RESTRICT,
    source text,
    verified_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS pl_entries_immo (
    id bigserial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    category_code text NOT NULL REFERENCES pl_categories_immo (code) ON DELETE RESTRICT,
    entry_kind_code text REFERENCES pl_entry_kinds_immo (code) ON DELETE RESTRICT,
    label text,
    amount_net numeric(14,2),
    tax_amount numeric(14,2),
    amount_gross numeric(14,2) NOT NULL,
    currency text DEFAULT 'EUR',
    period_from date NOT NULL,
    period_to date NOT NULL,
    cash_date date,
    tax_year integer,
    owner_share_pct numeric(7,4) DEFAULT 100,
    chart_id integer REFERENCES chart (id) ON DELETE RESTRICT,
    depreciation_base_id integer REFERENCES depreciation_bases_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_pl_entries_immo_period CHECK (period_to >= period_from),
    CONSTRAINT chk_pl_entries_immo_scope CHECK (num_nonnulls(plot_id, building_id, unit_id) <= 1)
);

CREATE TABLE IF NOT EXISTS pl_bookings_immo (
    id bigserial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    category_code text NOT NULL REFERENCES pl_categories_immo (code) ON DELETE RESTRICT,
    ap_id integer REFERENCES ap (id) ON DELETE SET NULL,
    ar_id integer REFERENCES ar (id) ON DELETE SET NULL,
    gl_id integer REFERENCES gl (id) ON DELETE SET NULL,
    chart_id integer REFERENCES chart (id) ON DELETE RESTRICT,
    amount_gross numeric(14,2) NOT NULL,
    amount_net numeric(14,2),
    tax_amount numeric(14,2),
    share_pct numeric(7,4) DEFAULT 100,
    period_from date,
    period_to date,
    cash_date date,
    tax_year integer,
    cost_item_id integer REFERENCES cost_items_immo (id) ON DELETE RESTRICT,
    is_excluded boolean DEFAULT false,
    source_code text REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_pl_bookings_immo_src CHECK (num_nonnulls(ap_id, ar_id, gl_id) <= 1),
    CONSTRAINT chk_pl_bookings_immo_scope CHECK (num_nonnulls(plot_id, building_id, unit_id) <= 1),
    CONSTRAINT chk_pl_bookings_immo_period_to CHECK (period_to IS NULL OR period_from IS NULL OR period_to >= period_from)
);

CREATE TABLE IF NOT EXISTS pl_snapshots_immo (
    id bigserial PRIMARY KEY,
    owner_id integer REFERENCES owners_immo (id) ON DELETE CASCADE,
    plot_id integer REFERENCES plots_immo (id) ON DELETE CASCADE,
    building_id integer REFERENCES buildings_immo (id) ON DELETE CASCADE,
    unit_id integer REFERENCES units_immo (id) ON DELETE CASCADE,
    period_year integer NOT NULL,
    period_month integer,
    basis_code text NOT NULL REFERENCES pl_bases_immo (code) ON DELETE RESTRICT,
    metrics jsonb,
    is_stale boolean DEFAULT false,
    computed_at timestamptz DEFAULT now(),
    CONSTRAINT chk_pl_snapshots_immo_month CHECK (period_month IS NULL OR (period_month >= 1 AND period_month <= 12)),
    CONSTRAINT chk_pl_snapshots_immo_scope CHECK (num_nonnulls(plot_id, building_id, unit_id) <= 1)
);

CREATE TABLE IF NOT EXISTS owner_statements_immo (
    id serial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    period_from date NOT NULL,
    period_to date NOT NULL,
    status_code text NOT NULL DEFAULT 'draft' REFERENCES owner_statement_statuses_immo (code) ON DELETE RESTRICT,
    basis_code text REFERENCES pl_bases_immo (code) ON DELETE RESTRICT,
    opening_balance numeric(14,2),
    income_total numeric(14,2),
    cost_total numeric(14,2),
    fee_total numeric(14,2),
    payout_amount numeric(14,2),
    closing_balance numeric(14,2),
    payout_payment_id bigint REFERENCES payments_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    sent_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_owner_statements_immo_period CHECK (period_to >= period_from)
);

CREATE TABLE IF NOT EXISTS owner_statement_lines_immo (
    id bigserial PRIMARY KEY,
    statement_id integer NOT NULL REFERENCES owner_statements_immo (id) ON DELETE CASCADE,
    line_no integer NOT NULL,
    category_code text REFERENCES pl_categories_immo (code) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    charge_id bigint REFERENCES charges_immo (id) ON DELETE RESTRICT,
    payment_id bigint REFERENCES payments_immo (id) ON DELETE RESTRICT,
    pl_booking_id bigint REFERENCES pl_bookings_immo (id) ON DELETE RESTRICT,
    description text,
    amount numeric(14,2) NOT NULL,
    CONSTRAINT chk_owner_statement_lines_immo_src CHECK (num_nonnulls(charge_id, payment_id, pl_booking_id) <= 1)
);

CREATE TABLE IF NOT EXISTS reserve_movement_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    sign integer
);

CREATE TABLE IF NOT EXISTS reserve_accounts_immo (
    id serial PRIMARY KEY,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    ledger_bank_account_id integer REFERENCES ledger_bank_accounts_immo (id) ON DELETE RESTRICT,
    purpose text,
    opening_balance numeric(14,2) DEFAULT 0,
    currency text DEFAULT 'EUR',
    valid_from date NOT NULL,
    valid_to date,
    name text,
    target_amount numeric(14,2),
    reserve_norm_type_code text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_reserve_accounts_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_reserve_accounts_immo_scope CHECK (num_nonnulls(plot_id, building_id) >= 1)
);

CREATE TABLE IF NOT EXISTS reserve_movements_immo (
    id bigserial PRIMARY KEY,
    reserve_account_id integer NOT NULL REFERENCES reserve_accounts_immo (id) ON DELETE RESTRICT,
    movement_date date NOT NULL,
    amount numeric(14,2) NOT NULL,
    kind_code text NOT NULL REFERENCES reserve_movement_kinds_immo (code) ON DELETE RESTRICT,
    pl_booking_id bigint REFERENCES pl_bookings_immo (id) ON DELETE SET NULL,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_reserve_movements_immo_amount CHECK (amount >= 0)
);
