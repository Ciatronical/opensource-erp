CREATE TABLE IF NOT EXISTS building_profiles_immo (
    id serial PRIMARY KEY,
    building_id integer NOT NULL REFERENCES buildings_immo (id) ON DELETE CASCADE,
    description text,
    summary text,
    facts jsonb,
    alloc_proposal jsonb,
    open_questions jsonb,
    analysed_at timestamptz,
    analysed_hash text,
    ai_job_id bigint REFERENCES ai_jobs_immo (id) ON DELETE SET NULL,
    note text,
    extra jsonb,
    created_at timestamptz DEFAULT now(),
    created_by integer,
    updated_at timestamptz,
    updated_by integer
);
