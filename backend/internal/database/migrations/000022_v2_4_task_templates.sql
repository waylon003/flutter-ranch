CREATE TABLE farm_task_templates (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE CASCADE,
    name varchar(80) NOT NULL CHECK (length(btrim(name)) > 0),
    title varchar(160) NOT NULL CHECK (length(btrim(title)) > 0),
    task_category varchar(32) NOT NULL CHECK (task_category IN ('LIVESTOCK','PADDOCK','MAINTENANCE','GENERAL')),
    activity_code varchar(40),
    default_target_type varchar(24) NOT NULL DEFAULT 'NONE' CHECK (default_target_type IN ('ZONE','FLOCK','FIXED_ASSET','DEVICE','NONE')),
    default_qty_unit varchar(16),
    weather_sensitive boolean NOT NULL DEFAULT false,
    notes text NOT NULL DEFAULT '',
    created_by uuid REFERENCES users(id),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    deleted_at timestamptz
);

CREATE INDEX idx_farm_task_templates_active ON farm_task_templates(ranch_id, created_at DESC)
    WHERE deleted_at IS NULL;
