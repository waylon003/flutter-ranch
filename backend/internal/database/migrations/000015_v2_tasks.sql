CREATE TABLE farm_tasks (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT,
    client_uuid uuid,
    enterprise_id uuid,
    task_category text NOT NULL DEFAULT 'GENERAL' CHECK (task_category IN ('LIVESTOCK','PADDOCK','MAINTENANCE','GENERAL')),
    activity_code varchar(40) NOT NULL DEFAULT '',
    title varchar(120) NOT NULL CHECK (length(btrim(title)) > 0),
    target_type text NOT NULL DEFAULT 'NONE' CHECK (target_type IN ('ZONE','FLOCK','FIXED_ASSET','DEVICE','NONE')),
    target_id uuid,
    assignee_user_id uuid REFERENCES users(id) ON DELETE SET NULL,
    planned_date date,
    completed_at timestamptz,
    status text NOT NULL DEFAULT 'TODO' CHECK (status IN ('TODO','IN_PROGRESS','DONE','CANCELLED')),
    planned_qty numeric(12,2) CHECK (planned_qty >= 0),
    actual_qty numeric(12,2) CHECK (actual_qty >= 0),
    qty_unit varchar(16) NOT NULL DEFAULT '',
    weather_sensitive boolean NOT NULL DEFAULT false,
    photos jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(photos) = 'array'),
    notes text NOT NULL DEFAULT '',
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    deleted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (ranch_id,id),
    FOREIGN KEY (ranch_id,enterprise_id) REFERENCES enterprises(ranch_id,id) ON DELETE RESTRICT,
    CHECK ((target_type='NONE' AND target_id IS NULL) OR (target_type<>'NONE' AND target_id IS NOT NULL))
);
CREATE UNIQUE INDEX farm_tasks_client_uuid ON farm_tasks(ranch_id,client_uuid) WHERE client_uuid IS NOT NULL;
CREATE INDEX idx_farm_tasks_status_date ON farm_tasks(ranch_id,status,planned_date) WHERE deleted_at IS NULL;
CREATE INDEX idx_farm_tasks_assignee ON farm_tasks(ranch_id,assignee_user_id,status) WHERE deleted_at IS NULL;
CREATE INDEX idx_farm_tasks_target ON farm_tasks(ranch_id,target_type,target_id) WHERE deleted_at IS NULL;

CREATE TABLE task_cost_items (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT,
    task_id uuid NOT NULL,
    account_id uuid,
    item_name varchar(100) NOT NULL CHECK (length(btrim(item_name)) > 0),
    quantity numeric(12,4) NOT NULL CHECK (quantity >= 0),
    unit varchar(16) NOT NULL DEFAULT '',
    unit_cost numeric(12,4) NOT NULL CHECK (unit_cost >= 0),
    total_cost numeric(14,2) NOT NULL CHECK (total_cost >= 0),
    synced_tx_id uuid,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    FOREIGN KEY (ranch_id,task_id) REFERENCES farm_tasks(ranch_id,id) ON DELETE RESTRICT
);
CREATE INDEX idx_task_cost_items_task ON task_cost_items(ranch_id,task_id);
