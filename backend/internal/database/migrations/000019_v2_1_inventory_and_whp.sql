CREATE TABLE farm_inventories (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT,
    category text NOT NULL CHECK (category IN ('LIVESTOCK_TREATMENT','FEED','PADDOCK_INPUT')),
    name varchar(120) NOT NULL CHECK (length(btrim(name)) > 0),
    batch_no varchar(64),
    expiry_date date,
    container_size numeric(12,4) CHECK(container_size >= 0),
    unit varchar(16) NOT NULL,
    remaining_qty numeric(12,4) NOT NULL DEFAULT 0 CHECK(remaining_qty >= 0),
    low_stock_threshold numeric(12,4) CHECK(low_stock_threshold >= 0),
    cost_per_unit numeric(14,4) CHECK(cost_per_unit >= 0),
    meat_whp_days integer NOT NULL DEFAULT 0 CHECK(meat_whp_days >= 0),
    esi_days integer NOT NULL DEFAULT 0 CHECK(esi_days >= 0),
    is_active boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE(ranch_id,id)
);
CREATE INDEX idx_farm_inventories_ranch_category ON farm_inventories(ranch_id,category,is_active,name,id);
CREATE TABLE inventory_applications (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT,
    inventory_id uuid NOT NULL,
    client_uuid uuid,
    target_type text NOT NULL CHECK(target_type IN ('FLOCK','ZONE')),
    target_id uuid NOT NULL,
    applied_date date NOT NULL,
    quantity_used numeric(12,4) NOT NULL CHECK(quantity_used > 0),
    total_cost numeric(14,2) CHECK(total_cost >= 0),
    whp_expires_at date,
    esi_expires_at date,
    synced_tx_id uuid,
    notes varchar(255),
    created_by uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    FOREIGN KEY(ranch_id,inventory_id) REFERENCES farm_inventories(ranch_id,id) ON DELETE RESTRICT,
    FOREIGN KEY(ranch_id,synced_tx_id) REFERENCES finance_transactions(ranch_id,id) ON DELETE RESTRICT
);
CREATE UNIQUE INDEX inventory_applications_client_uuid ON inventory_applications(ranch_id,client_uuid) WHERE client_uuid IS NOT NULL;
CREATE INDEX idx_inventory_applications_target ON inventory_applications(ranch_id,target_type,target_id,applied_date DESC);
CREATE INDEX idx_inventory_applications_inventory ON inventory_applications(ranch_id,inventory_id,applied_date DESC);
