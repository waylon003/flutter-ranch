-- 仅调整既有触发器函数，不增加或改动九张业务表的字段。
-- 羊群当前分区变更后，批次仍保留原分区，且必须继续允许修改显示名。
CREATE OR REPLACE FUNCTION enforce_wool_batch_context() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    flock_zone uuid;
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF OLD.ranch_id IS DISTINCT FROM NEW.ranch_id
            OR OLD.device_id IS DISTINCT FROM NEW.device_id
            OR OLD.source_batch_id IS DISTINCT FROM NEW.source_batch_id THEN
            RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'batch source identity is immutable';
        END IF;
        IF OLD.zone_id IS NOT DISTINCT FROM NEW.zone_id
            AND OLD.flock_id IS NOT DISTINCT FROM NEW.flock_id THEN
            RETURN NEW;
        END IF;
        IF EXISTS (SELECT 1 FROM wool_records wr WHERE wr.ranch_id = OLD.ranch_id AND wr.batch_id = OLD.id) THEN
            RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'batch context is immutable after ingest';
        END IF;
    END IF;
    IF NEW.flock_id IS NOT NULL THEN
        SELECT f.zone_id INTO flock_zone FROM flocks f WHERE f.ranch_id = NEW.ranch_id AND f.id = NEW.flock_id;
        IF flock_zone IS NOT NULL AND NEW.zone_id IS DISTINCT FROM flock_zone THEN
            RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'batch zone must match flock zone';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;
