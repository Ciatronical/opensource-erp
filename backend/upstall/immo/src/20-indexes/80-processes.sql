-- Indizes 80-processes: Vorgangsmaschine (Vorlagen, Schritte, Auslöser, Vorgänge, Fristregeln)

CREATE INDEX IF NOT EXISTS idx_process_templates_immo_code_version_desc ON process_templates_immo (code, version DESC);
CREATE INDEX IF NOT EXISTS idx_process_templates_immo_area_code ON process_templates_immo (area_code) WHERE active;
CREATE INDEX IF NOT EXISTS idx_process_templates_immo_owner_id ON process_templates_immo (owner_id);
CREATE INDEX IF NOT EXISTS idx_process_template_steps_immo_template_code_templa_ef85deb3 ON process_template_steps_immo (template_code, template_version, step_no);
CREATE INDEX IF NOT EXISTS idx_processes_immo_entity_type_entity_id ON processes_immo (entity_type, entity_id);
CREATE INDEX IF NOT EXISTS idx_processes_immo_status_code ON processes_immo (status_code) WHERE status_code IN ('planned','open','waiting','blocked','paused');
CREATE INDEX IF NOT EXISTS idx_processes_immo_owner_id ON processes_immo (owner_id);
CREATE INDEX IF NOT EXISTS idx_processes_immo_parent_process_id ON processes_immo (parent_process_id);
CREATE INDEX IF NOT EXISTS idx_processes_immo_assigned_employee_id ON processes_immo (assigned_employee_id) WHERE finished_on IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uidx_processes_immo_dedupe_key ON processes_immo (dedupe_key) WHERE dedupe_key IS NOT NULL AND finished_on IS NULL;
CREATE INDEX IF NOT EXISTS idx_process_step_instances_immo_process_id_step_no ON process_step_instances_immo (process_id, step_no);
CREATE INDEX IF NOT EXISTS idx_process_step_instances_immo_status_code ON process_step_instances_immo (status_code) WHERE status_code IN ('open','in_progress','waiting','blocked');
CREATE INDEX IF NOT EXISTS idx_process_step_instances_immo_assigned_employee_id ON process_step_instances_immo (assigned_employee_id) WHERE status_code IN ('open','in_progress');
CREATE UNIQUE INDEX IF NOT EXISTS uidx_process_step_instances_immo_current ON process_step_instances_immo (process_id, template_step_id) WHERE is_current;
CREATE INDEX IF NOT EXISTS idx_process_step_instances_immo_wait_until ON process_step_instances_immo (wait_until) WHERE status_code = 'waiting';
CREATE INDEX IF NOT EXISTS idx_process_links_immo_process_id ON process_links_immo (process_id);
CREATE INDEX IF NOT EXISTS idx_process_links_immo_entity_type_entity_id ON process_links_immo (entity_type, entity_id);
CREATE UNIQUE INDEX IF NOT EXISTS uidx_process_links_immo_process_id_coalesce_step_ins_1036d2b9 ON process_links_immo (process_id, COALESCE(step_instance_id, 0), entity_type, entity_id, role_code);
-- Fremdschlüssel auf große Tabellen (Gegenprüfung): Index für Löschprüfung und Verknüpfungssuche
CREATE INDEX IF NOT EXISTS idx_process_templates_immo_copied_from_id ON process_templates_immo (copied_from_id);
CREATE INDEX IF NOT EXISTS idx_processes_immo_plot_id ON processes_immo (plot_id);
CREATE INDEX IF NOT EXISTS idx_processes_immo_building_id ON processes_immo (building_id);
CREATE INDEX IF NOT EXISTS idx_processes_immo_unit_id ON processes_immo (unit_id);
CREATE INDEX IF NOT EXISTS idx_processes_immo_contract_id ON processes_immo (contract_id);
CREATE INDEX IF NOT EXISTS idx_processes_immo_party_id ON processes_immo (party_id);
CREATE INDEX IF NOT EXISTS idx_processes_immo_acquisition_id ON processes_immo (acquisition_id);
CREATE INDEX IF NOT EXISTS idx_processes_immo_responsible_party_id ON processes_immo (responsible_party_id);
CREATE INDEX IF NOT EXISTS idx_process_step_instances_immo_template_step_id ON process_step_instances_immo (template_step_id);
CREATE INDEX IF NOT EXISTS idx_process_step_instances_immo_compliance_run_id ON process_step_instances_immo (compliance_run_id);
CREATE INDEX IF NOT EXISTS idx_process_step_instances_immo_ai_job_id ON process_step_instances_immo (ai_job_id);
CREATE INDEX IF NOT EXISTS idx_process_step_instances_immo_clarification_id ON process_step_instances_immo (clarification_id);
CREATE INDEX IF NOT EXISTS idx_process_step_instances_immo_sub_process_id ON process_step_instances_immo (sub_process_id);
CREATE INDEX IF NOT EXISTS idx_process_links_immo_step_instance_id ON process_links_immo (step_instance_id);
