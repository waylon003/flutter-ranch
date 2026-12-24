ALTER TABLE ranches
    ADD COLUMN pic varchar(16) NOT NULL DEFAULT '';

ALTER TABLE zones ADD COLUMN deleted_at timestamptz;

ALTER TABLE farm_tasks
    ADD COLUMN camera_source_ref_id uuid,
    ADD COLUMN camera_source_ref_key varchar(128),
    ADD FOREIGN KEY (ranch_id, camera_source_ref_id) REFERENCES devices(ranch_id, id) ON DELETE RESTRICT,
    ADD CHECK ((camera_source_ref_id IS NULL) = (camera_source_ref_key IS NULL));

ALTER TABLE livestock_movements
    ADD COLUMN from_zone_id uuid,
    ADD COLUMN to_zone_id uuid,
    ADD COLUMN target_task_id uuid;

ALTER TABLE livestock_movements
    ADD CONSTRAINT livestock_movements_from_zone_fk
        FOREIGN KEY (ranch_id, from_zone_id) REFERENCES zones(ranch_id, id) ON DELETE RESTRICT,
    ADD CONSTRAINT livestock_movements_to_zone_fk
        FOREIGN KEY (ranch_id, to_zone_id) REFERENCES zones(ranch_id, id) ON DELETE RESTRICT,
    ADD CONSTRAINT livestock_movements_target_task_fk
        FOREIGN KEY (ranch_id, target_task_id) REFERENCES farm_tasks(ranch_id, id) ON DELETE SET NULL (target_task_id);

CREATE INDEX idx_livestock_movements_zones_date
    ON livestock_movements(ranch_id, event_date DESC, to_zone_id);
CREATE INDEX idx_livestock_movements_recent_transfers
    ON livestock_movements(ranch_id, created_at DESC) WHERE to_zone_id IS NOT NULL;

-- 仅允许外键在任务删除时清空关联。其余异动字段仍为只读，生成列在 BEFORE 触发器后重算。
CREATE OR REPLACE FUNCTION reject_movement_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'UPDATE' AND pg_trigger_depth() > 1
       AND OLD.target_task_id IS NOT NULL AND NEW.target_task_id IS NULL
       AND (to_jsonb(NEW) - 'target_task_id' - 'camera_device_id') =
           (to_jsonb(OLD) - 'target_task_id' - 'camera_device_id')
       AND NOT EXISTS (SELECT 1 FROM farm_tasks WHERE id = OLD.target_task_id) THEN
        RETURN NEW;
    END IF;
    RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'livestock movements are immutable';
END;
$$;

ALTER TABLE livestock_movements DROP CONSTRAINT livestock_movements_event_type_check;
ALTER TABLE livestock_movements ADD CONSTRAINT livestock_movements_event_type_check
    CHECK (event_type IN ('BIRTH', 'PURCHASE', 'SALE', 'DEATH', 'RECLASS', 'COUNT_ADJUST', 'TRANSFER'));
ALTER TABLE livestock_movements DROP CONSTRAINT livestock_movements_check;
ALTER TABLE livestock_movements ADD CONSTRAINT livestock_movements_headcount_check
    CHECK ((event_type IN ('BIRTH', 'PURCHASE') AND headcount_delta > 0)
        OR (event_type IN ('SALE', 'DEATH') AND headcount_delta < 0)
        OR (event_type = 'RECLASS' AND headcount_delta <> 0)
        OR event_type = 'COUNT_ADJUST'
        OR (event_type = 'TRANSFER' AND to_zone_id IS NOT NULL));
ALTER TABLE livestock_movements DROP CONSTRAINT livestock_movements_check1;
ALTER TABLE livestock_movements ADD CONSTRAINT livestock_movements_source_ref_check
    CHECK ((source_ref_type = 'MANUAL' AND source_ref_id IS NULL AND source_ref_key IS NULL)
        OR (source_ref_type = 'CAMERA_SESSION' AND event_type IN ('COUNT_ADJUST','TRANSFER','SALE','PURCHASE')
            AND source_ref_id IS NOT NULL AND source_ref_key IS NOT NULL AND length(btrim(source_ref_key)) > 0)
        OR (source_ref_type = 'FARM_TASK' AND source_ref_id IS NOT NULL AND source_ref_key IS NULL));

CREATE TABLE farm_notes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT,
    note_date date NOT NULL,
    note_type text NOT NULL CHECK (note_type IN ('NOTE','LEAVE','RAINFALL')),
    title varchar(120) NOT NULL DEFAULT '',
    content varchar(500) NOT NULL DEFAULT '',
    rainfall_mm numeric(6,1) CHECK (rainfall_mm >= 0),
    related_user_id uuid REFERENCES users(id) ON DELETE RESTRICT,
    created_by uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    deleted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (ranch_id, id)
);
