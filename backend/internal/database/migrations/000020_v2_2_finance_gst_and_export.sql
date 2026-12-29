ALTER TABLE finance_accounts ADD COLUMN default_tax_code varchar(20) NOT NULL DEFAULT 'GST_10'
    CHECK (default_tax_code IN ('GST_10','GST_FREE','BAS_EXCLUDED'));
UPDATE finance_accounts SET default_tax_code='BAS_EXCLUDED' WHERE section='LABOUR';

CREATE TABLE finance_export_batches (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE CASCADE,
    format varchar(32) NOT NULL CHECK (format IN ('XERO_CSV','GENERAL_CSV','BVA_CSV')),
    file_name varchar(255) NOT NULL,
    row_count integer NOT NULL DEFAULT 0,
    total_gross numeric(14,2) NOT NULL DEFAULT 0.00,
    total_gst numeric(14,2) NOT NULL DEFAULT 0.00,
    filters jsonb NOT NULL DEFAULT '{}'::jsonb,
    marked_exported boolean NOT NULL DEFAULT false,
    reverted_at timestamptz,
    created_by uuid,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(ranch_id,id)
);
CREATE INDEX idx_finance_batches_recent ON finance_export_batches(ranch_id,created_at DESC,id DESC);

ALTER TABLE finance_transactions
    ADD COLUMN tax_code varchar(20) NOT NULL DEFAULT 'BAS_EXCLUDED'
        CHECK (tax_code IN ('GST_10','GST_FREE','BAS_EXCLUDED')),
    ADD COLUMN tax_inclusive boolean NOT NULL DEFAULT true,
    ADD COLUMN gst_amount numeric(14,2) NOT NULL DEFAULT 0.00
        CHECK (gst_amount BETWEEN 0 AND amount AND (tax_code='GST_10' OR gst_amount=0)),
    ADD COLUMN exported_at timestamptz,
    ADD COLUMN export_batch_id uuid,
    ADD FOREIGN KEY (ranch_id,export_batch_id) REFERENCES finance_export_batches(ranch_id,id) ON DELETE SET NULL (export_batch_id),
    ADD COLUMN external_provider varchar(32),
    ADD COLUMN external_id varchar(128),
    ADD COLUMN external_synced_at timestamptz;
CREATE INDEX idx_finance_transactions_batch ON finance_transactions(export_batch_id);
CREATE INDEX idx_finance_transactions_exported ON finance_transactions(ranch_id,exported_at);
