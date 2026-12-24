CREATE TABLE finance_accounts (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT,
    parent_id uuid,
    account_code varchar(24) NOT NULL,
    name varchar(100) NOT NULL CHECK (length(btrim(name)) > 0),
    section text NOT NULL CHECK (section IN ('INCOME','DIRECT_COST','LABOUR','OVERHEAD')),
    default_is_cash boolean NOT NULL DEFAULT true,
    sort_order integer NOT NULL DEFAULT 0,
    is_active boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (ranch_id,id), UNIQUE (ranch_id,account_code),
    FOREIGN KEY (ranch_id,parent_id) REFERENCES finance_accounts(ranch_id,id) ON DELETE RESTRICT
);
CREATE TABLE budget_plans (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT,
    name varchar(100) NOT NULL CHECK (length(btrim(name)) > 0),
    fiscal_year_start date NOT NULL,
    fiscal_year_end date NOT NULL,
    currency varchar(8) NOT NULL DEFAULT 'AUD',
    status text NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT','ACTIVE','ARCHIVED')),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (ranch_id,id), CHECK(fiscal_year_start <= fiscal_year_end)
);
CREATE INDEX idx_budget_plans_year ON budget_plans(ranch_id,fiscal_year_start,status);
CREATE TABLE budget_lines (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT,
    plan_id uuid NOT NULL,
    enterprise_id uuid NOT NULL,
    account_id uuid NOT NULL,
    month_date date NOT NULL,
    calc_mode text NOT NULL CHECK(calc_mode IN ('FIXED','DRIVER')),
    driver_type text CHECK(driver_type IN ('PER_HEAD_TREATMENT','PER_HA_INPUT','LABOUR_HOURS','PERCENT_OF_BASE')),
    driver_params jsonb NOT NULL DEFAULT '{}'::jsonb CHECK(jsonb_typeof(driver_params)='object'),
    budget_amount numeric(14,2) NOT NULL CHECK(budget_amount >= 0),
    is_cash boolean NOT NULL DEFAULT true,
    notes varchar(255) NOT NULL DEFAULT '',
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE(ranch_id,id), UNIQUE(ranch_id,plan_id,enterprise_id,account_id,month_date),
    FOREIGN KEY(ranch_id,plan_id) REFERENCES budget_plans(ranch_id,id) ON DELETE CASCADE,
    FOREIGN KEY(ranch_id,enterprise_id) REFERENCES enterprises(ranch_id,id) ON DELETE RESTRICT,
    FOREIGN KEY(ranch_id,account_id) REFERENCES finance_accounts(ranch_id,id) ON DELETE RESTRICT,
    CHECK(month_date=date_trunc('month',month_date)::date),
    CHECK((calc_mode='FIXED' AND driver_type IS NULL AND driver_params='{}'::jsonb) OR (calc_mode='DRIVER' AND driver_type IS NOT NULL))
);
CREATE INDEX idx_budget_lines_plan_month ON budget_lines(ranch_id,plan_id,month_date,enterprise_id,account_id);
CREATE TABLE finance_transactions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT,
    client_uuid uuid,
    tx_date date NOT NULL,
    enterprise_id uuid,
    account_id uuid,
    direction text NOT NULL CHECK(direction IN ('IN','OUT')),
    quantity numeric(12,4) CHECK(quantity >= 0),
    unit varchar(16) NOT NULL DEFAULT '',
    unit_price numeric(12,4) CHECK(unit_price >= 0),
    amount numeric(14,2) NOT NULL CHECK(amount >= 0),
    is_cash boolean NOT NULL DEFAULT true,
    status text NOT NULL DEFAULT 'PENDING_REVIEW' CHECK(status IN ('PENDING_REVIEW','CONFIRMED','VOID')),
    source_type text NOT NULL DEFAULT 'MANUAL' CHECK(source_type IN ('MANUAL','FARM_TASK','LIVESTOCK_MOVEMENT','CSV_IMPORT')),
    source_id uuid,
    asset_type text CHECK(asset_type IN ('ZONE','FLOCK','FIXED_ASSET','DEVICE')),
    asset_id uuid,
    counterparty varchar(100) NOT NULL DEFAULT '',
    invoice_no varchar(64) NOT NULL DEFAULT '',
    receipt_photos jsonb NOT NULL DEFAULT '[]'::jsonb CHECK(jsonb_typeof(receipt_photos)='array'),
    description varchar(255) NOT NULL DEFAULT '',
    created_by uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    reviewed_by uuid REFERENCES users(id) ON DELETE RESTRICT,
    reviewed_at timestamptz,
    deleted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE(ranch_id,id),
    FOREIGN KEY(ranch_id,enterprise_id) REFERENCES enterprises(ranch_id,id) ON DELETE RESTRICT,
    FOREIGN KEY(ranch_id,account_id) REFERENCES finance_accounts(ranch_id,id) ON DELETE RESTRICT,
    CHECK((asset_type IS NULL AND asset_id IS NULL) OR (asset_type IS NOT NULL AND asset_id IS NOT NULL))
);
CREATE UNIQUE INDEX finance_transactions_client_uuid ON finance_transactions(ranch_id,client_uuid) WHERE client_uuid IS NOT NULL;
CREATE UNIQUE INDEX finance_transactions_source ON finance_transactions(ranch_id,source_type,source_id) WHERE source_id IS NOT NULL AND deleted_at IS NULL;
CREATE INDEX idx_finance_transactions_status_date ON finance_transactions(ranch_id,status,tx_date,enterprise_id,account_id);
CREATE INDEX idx_finance_transactions_asset ON finance_transactions(ranch_id,asset_type,asset_id);
ALTER TABLE task_cost_items
    ADD CONSTRAINT fk_task_cost_account FOREIGN KEY(ranch_id,account_id) REFERENCES finance_accounts(ranch_id,id) ON DELETE RESTRICT,
    ADD CONSTRAINT fk_task_cost_synced_tx FOREIGN KEY(ranch_id,synced_tx_id) REFERENCES finance_transactions(ranch_id,id) ON DELETE RESTRICT;
CREATE INDEX idx_task_cost_synced_tx ON task_cost_items(ranch_id,synced_tx_id) WHERE synced_tx_id IS NOT NULL;
