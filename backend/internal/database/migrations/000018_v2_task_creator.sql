ALTER TABLE farm_tasks
    ADD COLUMN created_by uuid REFERENCES users(id) ON DELETE SET NULL;

CREATE INDEX idx_farm_tasks_creator
    ON farm_tasks(ranch_id, created_by) WHERE deleted_at IS NULL;
