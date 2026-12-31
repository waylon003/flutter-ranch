ALTER TABLE zones ADD COLUMN target_dse_per_ha numeric(8,2)
    CHECK (target_dse_per_ha IS NULL OR target_dse_per_ha > 0);
ALTER TABLE farm_tasks ADD COLUMN to_zone_id uuid REFERENCES zones(id);

CREATE TABLE farm_map_pins (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE CASCADE,
    zone_id uuid REFERENCES zones(id) ON DELETE SET NULL,
    pin_type varchar(24) NOT NULL CHECK (pin_type IN ('GATE','WATER','HAZARD','EXCLUSION')),
    name varchar(80) NOT NULL CHECK (length(btrim(name)) > 0),
    notes text NOT NULL DEFAULT '',
    lat double precision NOT NULL CHECK (lat BETWEEN -90 AND 90),
    lng double precision NOT NULL CHECK (lng BETWEEN -180 AND 180),
    status varchar(16) NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','RESOLVED')),
    created_by uuid REFERENCES users(id),
    resolved_by uuid REFERENCES users(id),
    resolved_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    deleted_at timestamptz
);
CREATE INDEX idx_farm_map_pins_active ON farm_map_pins(ranch_id, status, created_at DESC)
    WHERE deleted_at IS NULL;
CREATE INDEX idx_movements_transfer_task ON livestock_movements(ranch_id,target_task_id)
    WHERE event_type='TRANSFER' AND target_task_id IS NOT NULL;
CREATE INDEX idx_movements_last_grazed ON livestock_movements(ranch_id,from_zone_id,event_date DESC)
    WHERE from_zone_id IS NOT NULL;
