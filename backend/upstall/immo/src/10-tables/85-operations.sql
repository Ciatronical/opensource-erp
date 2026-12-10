-- Bereich 85-operations: Betrieb und Technik (Verbrauchsinformation, Ablesung, Instandhaltungsplan, Notfall, Photovoltaik) (13 Tabellen)

CREATE TABLE IF NOT EXISTS consumption_info_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS consumption_infos_immo (
    id bigserial PRIMARY KEY,
    heating_config_id integer NOT NULL REFERENCES heating_configs_immo (id) ON DELETE RESTRICT,
    contract_id integer NOT NULL REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    unit_id integer NOT NULL REFERENCES units_immo (id) ON DELETE RESTRICT,
    period_month date NOT NULL,
    due_on date NOT NULL,
    heat_kwh numeric(14,4),
    hot_water_kwh numeric(14,4),
    hot_water_m3 numeric(14,4),
    prev_year_kwh numeric(14,4),
    prev_year_hot_water_kwh numeric(14,4),
    avg_kwh numeric(14,4),
    avg_basis_code text,
    co2_kg numeric(14,2),
    energy_source_code text REFERENCES energy_sources_immo (code) ON DELETE RESTRICT,
    price_per_kwh numeric(12,6),
    temperature_adjusted boolean DEFAULT false,
    degree_day_station_id integer REFERENCES degree_day_stations_immo (id) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'planned' REFERENCES consumption_info_statuses_immo (code) ON DELETE RESTRICT,
    channel_code text REFERENCES dispatch_channels_immo (code) ON DELETE RESTRICT,
    dispatch_id bigint REFERENCES dispatches_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    sent_on date,
    is_estimated boolean DEFAULT false,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT uq_consumption_infos_immo UNIQUE (heating_config_id, contract_id, period_month)
);

CREATE TABLE IF NOT EXISTS reading_request_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS reading_requests_immo (
    id bigserial PRIMARY KEY,
    round_id integer REFERENCES reading_rounds_immo (id) ON DELETE RESTRICT,
    meter_point_id integer NOT NULL REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    contract_id integer REFERENCES contracts_immo (id) ON DELETE RESTRICT,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    token_hash text NOT NULL,
    token_valid_until timestamptz NOT NULL,
    status_code text NOT NULL DEFAULT 'open' REFERENCES reading_request_statuses_immo (code) ON DELETE RESTRICT,
    requested_on date NOT NULL DEFAULT CURRENT_DATE,
    reminder_on date,
    received_on date,
    reading_proposal_id integer REFERENCES reading_proposals_immo (id) ON DELETE RESTRICT,
    channel_code text REFERENCES dispatch_channels_immo (code) ON DELETE RESTRICT,
    expected_by date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS registration_event_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS utility_registrations_immo (
    id serial PRIMARY KEY,
    supply_contract_id integer REFERENCES supply_contracts_immo (contract_id) ON DELETE RESTRICT,
    meter_point_id integer REFERENCES meter_points_immo (id) ON DELETE RESTRICT,
    event_kind_code text NOT NULL REFERENCES registration_event_kinds_immo (code) ON DELETE RESTRICT,
    event_on date NOT NULL,
    meter_reading_id integer REFERENCES meter_readings_immo (id) ON DELETE RESTRICT,
    party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'planned',
    sent_on date,
    confirmed_on date,
    dispatch_id bigint REFERENCES dispatches_immo (id) ON DELETE RESTRICT,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    process_id bigint REFERENCES processes_immo (id) ON DELETE RESTRICT,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS price_change_notices_immo (
    id serial PRIMARY KEY,
    supply_contract_id integer NOT NULL REFERENCES supply_contracts_immo (contract_id) ON DELETE RESTRICT,
    received_on date NOT NULL,
    effective_on date NOT NULL,
    old_price numeric(14,6),
    new_price numeric(14,6),
    price_unit text,
    special_termination_until date,
    document_id integer REFERENCES documents_immo (id) ON DELETE RESTRICT,
    ai_extraction_id bigint REFERENCES ai_extractions_immo (id) ON DELETE RESTRICT,
    tariff_check_id integer REFERENCES tariff_checks_immo (id) ON DELETE RESTRICT,
    decision_code text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS maintenance_plan_statuses_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS maintenance_plan_items_immo (
    id serial PRIMARY KEY,
    building_id integer NOT NULL REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    asset_id integer REFERENCES assets_immo (id) ON DELETE RESTRICT,
    title text NOT NULL,
    planned_year integer NOT NULL,
    cost_estimate numeric(14,2),
    priority_code text REFERENCES priority_levels_immo (code) ON DELETE RESTRICT,
    status_code text NOT NULL DEFAULT 'planned' REFERENCES maintenance_plan_statuses_immo (code) ON DELETE RESTRICT,
    expenditure_class_code text REFERENCES expenditure_classes_immo (code) ON DELETE RESTRICT,
    reserve_account_id integer REFERENCES reserve_accounts_immo (id) ON DELETE RESTRICT,
    work_order_id integer REFERENCES work_orders_immo (id) ON DELETE RESTRICT,
    basis_text text,
    variant_group text,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS emergency_event_kinds_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS emergency_incidents_immo (
    id serial PRIMARY KEY,
    building_id integer NOT NULL REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    unit_id integer REFERENCES units_immo (id) ON DELETE RESTRICT,
    event_kind_code text NOT NULL REFERENCES emergency_event_kinds_immo (code) ON DELETE RESTRICT,
    occurred_at timestamptz NOT NULL,
    reported_by_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    service_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    description text,
    damage_estimate numeric(14,2),
    insurance_claim_id integer REFERENCES insurance_claims_immo (id) ON DELETE RESTRICT,
    defect_id integer REFERENCES defects_immo (id) ON DELETE RESTRICT,
    closed_on date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);

CREATE TABLE IF NOT EXISTS pv_operation_models_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS pv_plants_immo (
    id serial PRIMARY KEY,
    asset_id integer REFERENCES assets_immo (id) ON DELETE RESTRICT,
    building_id integer NOT NULL REFERENCES buildings_immo (id) ON DELETE RESTRICT,
    operation_model_code text REFERENCES pv_operation_models_immo (code) ON DELETE RESTRICT,
    peak_kw numeric(10,3),
    commissioned_on date,
    mastr_no text,
    mastr_registered_on date,
    grid_operator_party_id integer REFERENCES parties_immo (id) ON DELETE RESTRICT,
    feed_in_tariff numeric(10,4),
    vat_treatment_code text REFERENCES vat_treatments_immo (code) ON DELETE RESTRICT,
    note_tax text,
    valid_from date NOT NULL DEFAULT CURRENT_DATE,
    valid_to date,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer,
    CONSTRAINT chk_pv_plants_immo_period CHECK (valid_to IS NULL OR valid_to >= valid_from)
);
