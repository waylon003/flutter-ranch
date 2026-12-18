-- 旧值（含 0）原样保留，空值仅表示未登记。
ALTER TABLE flocks ALTER COLUMN quantity DROP NOT NULL;

CREATE INDEX sheep_current_flock ON sheep(ranch_id, flock_id);
CREATE INDEX wool_records_sheep ON wool_records(ranch_id, sheep_id);
CREATE INDEX wool_batches_flock ON wool_batches(ranch_id, flock_id);
CREATE INDEX wool_records_batch ON wool_records(ranch_id, batch_id);
