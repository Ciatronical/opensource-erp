-- Bereich 00-spine: Rückgrat (Stammdaten, Personen, Objekte, Kataloge) (21 Tabellen)

CREATE TABLE IF NOT EXISTS name_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_legal boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS tax_regimes_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS vat_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS ownership_forms_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS tenure_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    is_own_title boolean DEFAULT false,
    pays_ground_rent boolean DEFAULT false,
    receives_ground_rent boolean DEFAULT false,
    is_managed_for_third boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS party_sides_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS role_types_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    default_scope_entity_type text REFERENCES entity_types_immo (code) ON DELETE RESTRICT,
    is_contract_role boolean DEFAULT true,
    prefers_customer boolean DEFAULT false,
    prefers_vendor boolean DEFAULT false,
    receives_mail boolean DEFAULT false,
    is_liable boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS party_names_immo (
    id serial PRIMARY KEY,
    party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE CASCADE,
    name_kind_code text NOT NULL DEFAULT 'legal' REFERENCES name_kinds_immo (code) ON DELETE RESTRICT,
    name text NOT NULL,
    last_name text,
    first_name text,
    title text,
    reason text,
    valid_from date NOT NULL,
    valid_to date,
    anonymized_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_party_names_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS party_contacts_immo (
    id serial PRIMARY KEY,
    party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE CASCADE,
    contact_type_code text NOT NULL REFERENCES contact_types_immo (code) ON DELETE RESTRICT,
    value text NOT NULL,
    label text,
    is_preferred boolean DEFAULT false,
    valid_from date NOT NULL,
    valid_to date,
    anonymized_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_party_contacts_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS party_members_immo (
    id serial PRIMARY KEY,
    party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE CASCADE,
    member_party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE RESTRICT,
    member_role text,
    share_pct numeric(7,4),
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_party_members_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_party_members_immo_self CHECK (party_id <> member_party_id)
);

CREATE TABLE IF NOT EXISTS owner_tax_profiles_immo (
    id serial PRIMARY KEY,
    owner_id integer NOT NULL REFERENCES owners_immo (id) ON DELETE CASCADE,
    tax_regime_code text REFERENCES tax_regimes_immo (code) ON DELETE RESTRICT,
    vat_status_code text REFERENCES vat_statuses_immo (code) ON DELETE RESTRICT,
    tax_number text,
    vat_id text,
    tax_office text,
    fiscal_year_start_month integer DEFAULT 1,
    default_tax_rate numeric(5,2),
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_owner_tax_profiles_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_owner_tax_profiles_immo_month CHECK (fiscal_year_start_month IS NULL OR (fiscal_year_start_month >= 1 AND fiscal_year_start_month <= 12))
);

CREATE TABLE IF NOT EXISTS plot_buildings_immo (
    id serial PRIMARY KEY,
    plot_id integer NOT NULL REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer NOT NULL REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    share_pct numeric(7,4),
    is_main boolean DEFAULT true,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_plot_buildings_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS unit_metrics_immo (
    id serial PRIMARY KEY,
    metric_type_code text NOT NULL REFERENCES metric_types_immo (code) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE CASCADE,
    building_id integer REFERENCES buildings_immo (id) ON DELETE CASCADE,
    unit_id integer REFERENCES units_immo (id) ON DELETE CASCADE,
    room_id integer REFERENCES rooms_immo (id) ON DELETE CASCADE,
    value numeric(14,4) NOT NULL,
    measure_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    source_code text DEFAULT 'manual' REFERENCES data_sources_immo (code) ON DELETE RESTRICT,
    source_ref text,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_unit_metrics_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_unit_metrics_immo_scope CHECK (num_nonnulls(plot_id, building_id, unit_id, room_id) = 1)
);

CREATE TABLE IF NOT EXISTS ownerships_immo (
    id serial PRIMARY KEY,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    holder_owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    holder_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    ownership_form_code text NOT NULL DEFAULT 'sole' REFERENCES ownership_forms_immo (code) ON DELETE RESTRICT,
    share_numerator integer NOT NULL DEFAULT 1,
    share_denominator integer NOT NULL DEFAULT 1,
    acquired_by text,
    land_register_entry text,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_ownerships_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_ownerships_immo_scope CHECK (num_nonnulls(plot_id, building_id, unit_id) = 1),
    CONSTRAINT chk_ownerships_immo_holder CHECK (num_nonnulls(holder_owner_id, holder_party_id) = 1),
    CONSTRAINT chk_ownerships_immo_share CHECK (share_denominator > 0 AND share_numerator >= 0 AND share_numerator <= share_denominator)
);

CREATE TABLE IF NOT EXISTS billing_group_members_immo (
    id serial PRIMARY KEY,
    billing_group_id integer NOT NULL REFERENCES billing_groups_immo (id) ON DELETE CASCADE,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_billing_group_members_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_billing_group_members_immo_scope CHECK (num_nonnulls(plot_id, building_id, unit_id) = 1)
);

CREATE TABLE IF NOT EXISTS contract_parties_immo (
    id serial PRIMARY KEY,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE RESTRICT,
    role_type_code text NOT NULL REFERENCES role_types_immo (code) ON DELETE RESTRICT,
    is_primary boolean DEFAULT false,
    is_joint_liable boolean DEFAULT true,
    receives_mail boolean DEFAULT true,
    payment_share_pct numeric(7,4),
    address_id integer REFERENCES party_addresses_immo (id) ON DELETE RESTRICT,
    signed_on date,
    valid_from date NOT NULL,
    valid_to date,
    valid_from_unsure boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_contract_parties_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS contract_type_roles_immo (
    id serial PRIMARY KEY,
    contract_type_code text NOT NULL REFERENCES contract_types_immo (code) ON DELETE CASCADE,
    role_type_code text NOT NULL REFERENCES role_types_immo (code) ON DELETE RESTRICT,
    side_code text NOT NULL REFERENCES party_sides_immo (code) ON DELETE RESTRICT,
    is_required boolean DEFAULT false,
    min_count integer DEFAULT 0,
    max_count integer,
    sort integer DEFAULT 0
);

CREATE TABLE IF NOT EXISTS contract_type_items_immo (
    id serial PRIMARY KEY,
    contract_type_code text NOT NULL REFERENCES contract_types_immo (code) ON DELETE CASCADE,
    item_type_code text NOT NULL REFERENCES contract_item_types_immo (code) ON DELETE RESTRICT,
    is_default boolean DEFAULT false,
    sort integer DEFAULT 0
);

CREATE TABLE IF NOT EXISTS unit_type_metrics_immo (
    id serial PRIMARY KEY,
    unit_type_code text NOT NULL REFERENCES unit_types_immo (code) ON DELETE RESTRICT,
    metric_type_code text NOT NULL REFERENCES metric_types_immo (code) ON DELETE RESTRICT,
    is_required boolean DEFAULT false,
    sort integer DEFAULT 0
);

CREATE TABLE IF NOT EXISTS plot_tenures_immo (
    id serial PRIMARY KEY,
    plot_id integer NOT NULL REFERENCES plots_immo (id) ON DELETE RESTRICT,
    tenure_type_code text NOT NULL REFERENCES tenure_types_immo (code) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    counterparty_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    area_m2 numeric(12,2),
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_plot_tenures_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE TABLE IF NOT EXISTS party_roles_immo (
    id serial PRIMARY KEY,
    party_id integer NOT NULL REFERENCES parties_immo (id) ON DELETE RESTRICT,
    role_type_code text NOT NULL REFERENCES role_types_immo (code) ON DELETE RESTRICT,
    owner_id integer REFERENCES owners_immo (id) ON DELETE RESTRICT,
    plot_id integer REFERENCES plots_immo (id) ON DELETE RESTRICT,
    building_id integer REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    valid_from date NOT NULL,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_party_roles_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from),
    CONSTRAINT chk_party_roles_immo_scope CHECK (num_nonnulls(owner_id, plot_id, building_id, unit_id, contract_id) <= 1)
);
