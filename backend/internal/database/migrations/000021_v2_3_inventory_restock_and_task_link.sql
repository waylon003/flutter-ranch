ALTER TABLE finance_transactions
    DROP CONSTRAINT finance_transactions_source_type_check,
    ADD CONSTRAINT finance_transactions_source_type_check CHECK (
        source_type IN ('MANUAL','FARM_TASK','LIVESTOCK_MOVEMENT','CSV_IMPORT','INVENTORY_RESTOCK','INVENTORY_APPLICATION')
    ),
    ADD CHECK (source_type <> 'INVENTORY_RESTOCK' OR (direction='OUT' AND is_cash)),
    ADD CHECK (source_type <> 'INVENTORY_APPLICATION' OR (direction='OUT' AND NOT is_cash)),
    -- 单价精度与库存成本一致。
    ALTER COLUMN unit_price TYPE numeric(14,4);

CREATE TABLE inventory_restocks (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT,
    inventory_id uuid NOT NULL,
    client_uuid uuid,
    restock_date date NOT NULL,
    quantity_added numeric(12,4) NOT NULL CHECK(quantity_added > 0),
    unit_cost numeric(14,4) NOT NULL CHECK(unit_cost >= 0),
    total_cost numeric(14,2) NOT NULL CHECK(total_cost >= 0),
    batch_no varchar(64),
    expiry_date date,
    counterparty varchar(100) NOT NULL DEFAULT '',
    invoice_no varchar(64) NOT NULL DEFAULT '',
    synced_tx_id uuid,
    notes varchar(255),
    created_by uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    FOREIGN KEY(ranch_id,inventory_id) REFERENCES farm_inventories(ranch_id,id) ON DELETE RESTRICT,
    FOREIGN KEY(ranch_id,synced_tx_id) REFERENCES finance_transactions(ranch_id,id) ON DELETE RESTRICT
);
CREATE UNIQUE INDEX inventory_restocks_client_uuid ON inventory_restocks(ranch_id,client_uuid) WHERE client_uuid IS NOT NULL;
CREATE INDEX idx_inventory_restocks_inventory ON inventory_restocks(ranch_id,inventory_id,restock_date DESC);

ALTER TABLE inventory_applications
    ADD COLUMN task_id uuid,
    ADD FOREIGN KEY(ranch_id,task_id) REFERENCES farm_tasks(ranch_id,id) ON DELETE SET NULL (task_id);
CREATE INDEX idx_inventory_applications_task ON inventory_applications(ranch_id,task_id) WHERE task_id IS NOT NULL;
