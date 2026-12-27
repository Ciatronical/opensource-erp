CREATE UNIQUE INDEX IF NOT EXISTS idx_building_profiles_immo_building_id ON building_profiles_immo (building_id);
CREATE INDEX IF NOT EXISTS idx_building_profiles_immo_ai_job_id ON building_profiles_immo (ai_job_id) WHERE ai_job_id IS NOT NULL;
