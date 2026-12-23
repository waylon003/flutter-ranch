ALTER TABLE zones
    ADD COLUMN area_ha numeric(12,4) CHECK (area_ha >= 0),
    ADD COLUMN land_use varchar(24) NOT NULL DEFAULT 'PASTURE'
        CHECK (land_use IN ('PASTURE', 'CROP', 'FODDER', 'YARD', 'OTHER')),
    ADD COLUMN enterprise_id uuid,
    ADD COLUMN extra_json jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(extra_json) = 'object'),
    ADD FOREIGN KEY (ranch_id, enterprise_id) REFERENCES enterprises (ranch_id, id) ON DELETE RESTRICT;

ALTER TABLE flocks
    ADD COLUMN enterprise_id uuid,
    ADD COLUMN species varchar(16) NOT NULL DEFAULT 'SHEEP' CHECK (species IN ('SHEEP', 'CATTLE', 'OTHER')),
    ADD COLUMN livestock_class varchar(40) NOT NULL DEFAULT '',
    ADD COLUMN dse_per_head numeric(6,2) CHECK (dse_per_head >= 0),
    ADD COLUMN book_value_per_head numeric(12,2) CHECK (book_value_per_head >= 0),
    ADD FOREIGN KEY (ranch_id, enterprise_id) REFERENCES enterprises (ranch_id, id) ON DELETE RESTRICT;

CREATE TABLE fixed_assets (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches (id) ON DELETE RESTRICT,
    client_uuid uuid,
    asset_group text NOT NULL CHECK (asset_group IN ('BUILDING', 'VEHICLE', 'STRUCTURE', 'PLANT', 'EQUIPMENT')),
    sub_type varchar(40) NOT NULL DEFAULT '',
    name varchar(100) NOT NULL CHECK (length(btrim(name)) > 0),
    identifier varchar(64) NOT NULL DEFAULT '',
    zone_id uuid,
    status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'MAINTENANCE', 'BROKEN', 'DISPOSED')),
    purchase_date date,
    purchase_cost numeric(14,2) CHECK (purchase_cost >= 0),
    meter_type text NOT NULL DEFAULT 'NONE' CHECK (meter_type IN ('NONE', 'KM', 'HOURS')),
    meter_reading numeric(12,2) CHECK (meter_reading >= 0),
    photos jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(photos) = 'array'),
    extra_json jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(extra_json) = 'object'),
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    deleted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (ranch_id, id),
    FOREIGN KEY (ranch_id, zone_id) REFERENCES zones (ranch_id, id) ON DELETE RESTRICT
);

CREATE UNIQUE INDEX fixed_assets_client_uuid ON fixed_assets (ranch_id, client_uuid)
    WHERE client_uuid IS NOT NULL;
CREATE INDEX idx_fixed_assets_group ON fixed_assets (ranch_id, asset_group, status)
    WHERE deleted_at IS NULL;

CREATE TABLE livestock_movements (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches (id) ON DELETE RESTRICT,
    client_uuid uuid,
    flock_id uuid NOT NULL,
    event_type text NOT NULL CHECK (event_type IN ('BIRTH', 'PURCHASE', 'SALE', 'DEATH', 'RECLASS', 'COUNT_ADJUST')),
    event_date date NOT NULL,
    headcount_delta integer NOT NULL,
    unit_price numeric(12,2) CHECK (unit_price >= 0),
    total_amount numeric(14,2) CHECK (total_amount >= 0),
    source_ref_type text NOT NULL DEFAULT 'MANUAL',
    source_ref_id uuid,
    source_ref_key varchar(128),
    -- 来源可扩展为任务。仅观测关联设备，设备引用必须与畜群同牧场。
    camera_device_id uuid GENERATED ALWAYS AS
        (CASE WHEN source_ref_type = 'CAMERA_SESSION' THEN source_ref_id END) STORED,
    notes text NOT NULL DEFAULT '',
    created_by uuid NOT NULL REFERENCES users (id) ON DELETE RESTRICT,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (ranch_id, id),
    FOREIGN KEY (ranch_id, flock_id) REFERENCES flocks (ranch_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (ranch_id, camera_device_id) REFERENCES devices (ranch_id, id) ON DELETE RESTRICT,
    CHECK ((event_type IN ('BIRTH', 'PURCHASE') AND headcount_delta > 0)
        OR (event_type IN ('SALE', 'DEATH') AND headcount_delta < 0)
        OR (event_type = 'RECLASS' AND headcount_delta <> 0)
        OR event_type = 'COUNT_ADJUST'),
    CHECK ((source_ref_type = 'MANUAL' AND source_ref_id IS NULL AND source_ref_key IS NULL)
        OR (source_ref_type = 'CAMERA_SESSION' AND event_type = 'COUNT_ADJUST'
            AND source_ref_id IS NOT NULL AND source_ref_key IS NOT NULL AND length(btrim(source_ref_key)) > 0)
        OR (source_ref_type = 'FARM_TASK' AND source_ref_id IS NOT NULL AND source_ref_key IS NULL))
);

CREATE UNIQUE INDEX livestock_movements_client_uuid ON livestock_movements (ranch_id, client_uuid)
    WHERE client_uuid IS NOT NULL;
CREATE UNIQUE INDEX livestock_movements_camera_session
    ON livestock_movements (ranch_id, flock_id, source_ref_id, source_ref_key)
    WHERE source_ref_type = 'CAMERA_SESSION';
CREATE INDEX idx_movements_flock_date ON livestock_movements (ranch_id, flock_id, event_date);

-- 纠错只能追加反向异动，禁止直接改写历史或删除流水。
CREATE FUNCTION reject_movement_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'livestock movements are immutable';
END;
$$;

CREATE TRIGGER livestock_movements_immutable BEFORE UPDATE OR DELETE ON livestock_movements
FOR EACH ROW EXECUTE FUNCTION reject_movement_change();
