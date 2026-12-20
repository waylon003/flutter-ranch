ALTER TABLE wool_records
    ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now();

CREATE OR REPLACE FUNCTION touch_wool_record_updated_at() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    NEW.updated_at = clock_timestamp();
    RETURN NEW;
END;
$$;

CREATE TRIGGER wool_records_touch_updated_at
BEFORE UPDATE ON wool_records
FOR EACH ROW EXECUTE FUNCTION touch_wool_record_updated_at();

CREATE INDEX wool_records_incremental_sync
    ON wool_records (ranch_id, updated_at, received_at, record_id);
