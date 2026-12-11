CREATE TABLE IF NOT EXISTS users (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    email text,
    phone_e164 text,
    display_name varchar(80) NOT NULL DEFAULT '',
    locale text NOT NULL DEFAULT 'en-AU' CHECK (locale IN ('zh-CN', 'en-AU')),
    active_ranch_id uuid,
    password_hash text,
    auth_sessions jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(auth_sessions) = 'object'),
    deleted_at timestamptz,
    CHECK (email IS NOT NULL OR phone_e164 IS NOT NULL),
    CHECK (email IS NULL OR (email = lower(email) AND length(email) BETWEEN 1 AND 254)),
    CHECK (phone_e164 IS NULL OR phone_e164 ~ '^\+[1-9][0-9]{1,14}$')
);

CREATE UNIQUE INDEX IF NOT EXISTS users_email_lower_unique ON users (lower(email)) WHERE email IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS users_phone_e164_unique ON users (phone_e164) WHERE phone_e164 IS NOT NULL;

CREATE TABLE IF NOT EXISTS ranches (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name varchar(120) NOT NULL CHECK (length(name) BETWEEN 1 AND 120),
    state_code text NOT NULL CHECK (state_code IN ('ACT', 'NSW', 'NT', 'QLD', 'SA', 'TAS', 'VIC', 'WA')),
    locality varchar(120) NOT NULL CHECK (length(locality) BETWEEN 1 AND 120),
    address varchar(300),
    longitude double precision CHECK (longitude BETWEEN -180 AND 180),
    latitude double precision CHECK (latitude BETWEEN -90 AND 90),
    time_zone varchar(80) NOT NULL CHECK (length(time_zone) BETWEEN 1 AND 80),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE users DROP CONSTRAINT IF EXISTS users_active_ranch_id_fkey;
ALTER TABLE users ADD CONSTRAINT users_active_ranch_id_fkey FOREIGN KEY (active_ranch_id) REFERENCES ranches (id) ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED;

CREATE TABLE IF NOT EXISTS ranch_members (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches (id) ON DELETE RESTRICT,
    user_id uuid NOT NULL REFERENCES users (id) ON DELETE RESTRICT,
    role text NOT NULL CHECK (role IN ('owner', 'admin', 'operator', 'viewer')),
    status text NOT NULL CHECK (status IN ('invited', 'active')),
    invitation_digest text,
    invitation_expires_at timestamptz,
    invited_by uuid,
    CHECK (role <> 'owner' OR status = 'active'),
    CHECK (status <> 'invited' OR (invitation_digest IS NOT NULL AND invitation_expires_at IS NOT NULL)),
    UNIQUE (ranch_id, id),
    UNIQUE (ranch_id, user_id),
    FOREIGN KEY (ranch_id, invited_by) REFERENCES ranch_members (ranch_id, user_id) ON DELETE SET NULL (invited_by)
);

CREATE UNIQUE INDEX IF NOT EXISTS ranch_members_one_active_owner ON ranch_members (ranch_id) WHERE role = 'owner' AND status = 'active';

CREATE OR REPLACE FUNCTION enforce_ranch_has_active_owner() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    affected_ranch uuid;
BEGIN
    IF TG_TABLE_NAME = 'ranches' THEN
        affected_ranch := NEW.id;
    ELSE
        affected_ranch := CASE WHEN TG_OP = 'DELETE' THEN OLD.ranch_id ELSE NEW.ranch_id END;
    END IF;
    IF EXISTS (
        SELECT 1 FROM ranches r WHERE r.id = affected_ranch
        AND NOT EXISTS (
            SELECT 1 FROM ranch_members m WHERE m.ranch_id = r.id AND m.role = 'owner' AND m.status = 'active'
        )
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'ranch requires one active owner';
    END IF;
    IF TG_TABLE_NAME = 'ranch_members' AND TG_OP = 'UPDATE' THEN
        IF OLD.ranch_id IS DISTINCT FROM NEW.ranch_id AND NOT EXISTS (
            SELECT 1 FROM ranch_members m WHERE m.ranch_id = OLD.ranch_id AND m.role = 'owner' AND m.status = 'active'
        ) THEN
            RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'ranch requires one active owner';
        END IF;
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS ranches_require_active_owner ON ranches;
CREATE CONSTRAINT TRIGGER ranches_require_active_owner
AFTER INSERT ON ranches DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION enforce_ranch_has_active_owner();

DROP TRIGGER IF EXISTS ranch_members_require_active_owner ON ranch_members;
CREATE CONSTRAINT TRIGGER ranch_members_require_active_owner
AFTER INSERT OR UPDATE OR DELETE ON ranch_members DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION enforce_ranch_has_active_owner();

CREATE OR REPLACE FUNCTION ranch_boundary_geojson_valid(boundary jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE STRICT AS $$
DECLARE
    coordinates jsonb;
    ring jsonb;
    point jsonb;
    longitude numeric;
    latitude numeric;
BEGIN
    IF jsonb_typeof(boundary) <> 'object' OR boundary ->> 'type' <> 'Polygon' OR (boundary - 'type' - 'coordinates') <> '{}'::jsonb THEN RETURN false; END IF;
    coordinates := boundary -> 'coordinates';
    IF jsonb_typeof(coordinates) <> 'array' OR jsonb_array_length(coordinates) <> 1 THEN RETURN false; END IF;
    ring := coordinates -> 0;
    IF jsonb_typeof(ring) <> 'array' OR jsonb_array_length(ring) NOT BETWEEN 4 AND 1000 THEN RETURN false; END IF;
    IF ring -> 0 IS DISTINCT FROM ring -> (jsonb_array_length(ring) - 1) THEN RETURN false; END IF;
    FOR point IN SELECT points.element FROM jsonb_array_elements(ring) AS points(element) LOOP
        IF jsonb_typeof(point) <> 'array' OR jsonb_array_length(point) <> 2 THEN RETURN false; END IF;
        IF jsonb_typeof(point -> 0) <> 'number' OR jsonb_typeof(point -> 1) <> 'number' THEN RETURN false; END IF;
        longitude := (point ->> 0)::numeric;
        latitude := (point ->> 1)::numeric;
        IF longitude NOT BETWEEN -180 AND 180 OR latitude NOT BETWEEN -90 AND 90 THEN RETURN false; END IF;
    END LOOP;
    IF ranch_ring_self_intersects(ring) THEN RETURN false; END IF;
    RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION ranch_ring_self_intersects(ring jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE STRICT AS $$
DECLARE
    edge_count integer := jsonb_array_length(ring) - 1;
    first_edge integer;
    second_edge integer;
    a jsonb;
    b jsonb;
    c jsonb;
    d jsonb;
    a_x numeric;
    a_y numeric;
    b_x numeric;
    b_y numeric;
    cx numeric;
    cy numeric;
    dx numeric;
    dy numeric;
    orientation_one numeric;
    orientation_two numeric;
    orientation_three numeric;
    orientation_four numeric;
    area numeric := 0;
BEGIN
    IF edge_count < 3 THEN RETURN true; END IF;
    FOR first_edge IN 0..edge_count - 1 LOOP
        a := ring -> first_edge;
        b := ring -> (first_edge + 1);
        IF a = b THEN RETURN true; END IF;
        a_x := (a ->> 0)::numeric;
        a_y := (a ->> 1)::numeric;
        b_x := (b ->> 0)::numeric;
        b_y := (b ->> 1)::numeric;
        area := area + (a_x * b_y - b_x * a_y);

        FOR second_edge IN first_edge + 1..edge_count - 1 LOOP
            IF second_edge = first_edge + 1 OR (first_edge = 0 AND second_edge = edge_count - 1) THEN CONTINUE; END IF;
            c := ring -> second_edge;
            d := ring -> (second_edge + 1);
            cx := (c ->> 0)::numeric;
            cy := (c ->> 1)::numeric;
            dx := (d ->> 0)::numeric;
            dy := (d ->> 1)::numeric;
            orientation_one := (b_x - a_x) * (cy - a_y) - (b_y - a_y) * (cx - a_x);
            orientation_two := (b_x - a_x) * (dy - a_y) - (b_y - a_y) * (dx - a_x);
            orientation_three := (dx - cx) * (a_y - cy) - (dy - cy) * (a_x - cx);
            orientation_four := (dx - cx) * (b_y - cy) - (dy - cy) * (b_x - cx);
            IF (orientation_one = 0 AND cx BETWEEN LEAST(a_x, b_x) AND GREATEST(a_x, b_x) AND cy BETWEEN LEAST(a_y, b_y) AND GREATEST(a_y, b_y))
                OR (orientation_two = 0 AND dx BETWEEN LEAST(a_x, b_x) AND GREATEST(a_x, b_x) AND dy BETWEEN LEAST(a_y, b_y) AND GREATEST(a_y, b_y))
                OR (orientation_three = 0 AND a_x BETWEEN LEAST(cx, dx) AND GREATEST(cx, dx) AND a_y BETWEEN LEAST(cy, dy) AND GREATEST(cy, dy))
                OR (orientation_four = 0 AND b_x BETWEEN LEAST(cx, dx) AND GREATEST(cx, dx) AND b_y BETWEEN LEAST(cy, dy) AND GREATEST(cy, dy))
                OR ((orientation_one > 0 AND orientation_two < 0 OR orientation_one < 0 AND orientation_two > 0)
                    AND (orientation_three > 0 AND orientation_four < 0 OR orientation_three < 0 AND orientation_four > 0)) THEN
                RETURN true;
            END IF;
        END LOOP;
    END LOOP;
    RETURN area = 0;
END;
$$;

CREATE TABLE IF NOT EXISTS zones (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches (id) ON DELETE RESTRICT,
    name varchar(100) NOT NULL CHECK (length(name) BETWEEN 1 AND 100),
    boundary_geojson jsonb CHECK (boundary_geojson IS NULL OR ranch_boundary_geojson_valid(boundary_geojson)),
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (ranch_id, id)
);

CREATE TABLE IF NOT EXISTS flocks (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches (id) ON DELETE RESTRICT,
    number varchar(64) NOT NULL CHECK (length(number) BETWEEN 1 AND 64),
    name varchar(120) NOT NULL CHECK (length(name) BETWEEN 1 AND 120),
    flock_type varchar(64) NOT NULL CHECK (length(flock_type) BETWEEN 1 AND 64),
    breed varchar(80) NOT NULL CHECK (length(breed) BETWEEN 1 AND 80),
    zone_id uuid,
    quantity bigint NOT NULL CHECK (quantity >= 0),
    health_status text NOT NULL CHECK (health_status IN ('unknown', 'healthy', 'attention', 'quarantine')),
    status text NOT NULL CHECK (status IN ('active', 'inactive')),
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    UNIQUE (ranch_id, id),
    UNIQUE (ranch_id, number),
    FOREIGN KEY (ranch_id, zone_id) REFERENCES zones (ranch_id, id) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS devices (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches (id) ON DELETE RESTRICT,
    device_sn varchar(128) NOT NULL UNIQUE CHECK (length(device_sn) BETWEEN 1 AND 128),
    product_type text NOT NULL CHECK (product_type IN ('wool_analyzer', 'ai_camera', 'rfid_printer')),
    name varchar(100) NOT NULL,
    zone_id uuid,
    status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'inactive')),
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (ranch_id, id),
    FOREIGN KEY (ranch_id, zone_id) REFERENCES zones (ranch_id, id) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS sheep (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches (id) ON DELETE RESTRICT,
    animal_id varchar(64) NOT NULL CHECK (length(animal_id) BETWEEN 1 AND 64 AND animal_id !~ '[[:space:][:cntrl:]]'),
    flock_id uuid,
    first_seen_at timestamptz NOT NULL,
    last_seen_at timestamptz NOT NULL,
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    CHECK (last_seen_at >= first_seen_at),
    UNIQUE (ranch_id, id),
    UNIQUE (ranch_id, animal_id),
    UNIQUE (ranch_id, id, animal_id),
    FOREIGN KEY (ranch_id, flock_id) REFERENCES flocks (ranch_id, id) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS wool_batches (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches (id) ON DELETE RESTRICT,
    device_id uuid NOT NULL,
    source_batch_id bigint NOT NULL CHECK (source_batch_id >= 1),
    name varchar(120) NOT NULL CHECK (length(name) BETWEEN 1 AND 120),
    zone_id uuid,
    flock_id uuid,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (ranch_id, id),
    UNIQUE (ranch_id, device_id, source_batch_id),
    UNIQUE (ranch_id, device_id, id, source_batch_id),
    FOREIGN KEY (ranch_id, device_id) REFERENCES devices (ranch_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (ranch_id, zone_id) REFERENCES zones (ranch_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (ranch_id, flock_id) REFERENCES flocks (ranch_id, id) ON DELETE RESTRICT
);

CREATE OR REPLACE FUNCTION enforce_wool_batch_context() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    flock_zone uuid;
BEGIN
    IF NEW.flock_id IS NOT NULL THEN
        SELECT f.zone_id INTO flock_zone FROM flocks f WHERE f.ranch_id = NEW.ranch_id AND f.id = NEW.flock_id;
        IF flock_zone IS NOT NULL AND NEW.zone_id IS DISTINCT FROM flock_zone THEN
            RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'batch zone must match flock zone';
        END IF;
    END IF;
    IF TG_OP = 'UPDATE' THEN
        IF OLD.ranch_id IS DISTINCT FROM NEW.ranch_id OR OLD.device_id IS DISTINCT FROM NEW.device_id OR OLD.source_batch_id IS DISTINCT FROM NEW.source_batch_id THEN
            RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'batch source identity is immutable';
        END IF;
        IF (OLD.zone_id IS DISTINCT FROM NEW.zone_id OR OLD.flock_id IS DISTINCT FROM NEW.flock_id)
        AND EXISTS (SELECT 1 FROM wool_records wr WHERE wr.ranch_id = OLD.ranch_id AND wr.batch_id = OLD.id) THEN
            RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'batch context is immutable after ingest';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS wool_batches_validate_context ON wool_batches;
CREATE TRIGGER wool_batches_validate_context
BEFORE INSERT OR UPDATE ON wool_batches
FOR EACH ROW EXECUTE FUNCTION enforce_wool_batch_context();

CREATE OR REPLACE FUNCTION ranch_board_histograms_valid(payload jsonb, expected_record_id uuid, expected_batch_id bigint, expected_animal_id text) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE STRICT AS $$
DECLARE
    points numeric;
    histogram record;
    bins jsonb;
    bin_value jsonb;
    total numeric;
    width numeric;
BEGIN
    IF jsonb_typeof(payload) <> 'object'
        OR NOT payload ?& ARRAY['record_id', 'batch_id', 'animal_id', 'time', 'measured_at', 'mode', 'source', 'unit', 'stats', 'distribution', 'complete', 'requested', 'captured', 'analyzed', 'light', 'comparison_id', 'comparison_round', 'retest_group', 'retest_number']
        OR payload ->> 'record_id' <> expected_record_id::text
        OR jsonb_typeof(payload -> 'batch_id') <> 'number' OR (payload ->> 'batch_id')::numeric <> expected_batch_id
        OR payload ->> 'animal_id' <> expected_animal_id
        OR payload ->> 'complete' <> 'true' OR payload ->> 'unit' <> 'μm'
        OR payload ->> 'mode' NOT IN ('0', '1', '2') OR payload ->> 'source' NOT IN ('0', '1', '2')
        OR jsonb_typeof(payload #> '{stats,points}') <> 'number' THEN
        RETURN false;
    END IF;
    points := (payload #>> '{stats,points}')::numeric;
    IF points <> trunc(points) OR points NOT BETWEEN 0 AND 4294967295 THEN RETURN false; END IF;

    FOR histogram IN
        SELECT ARRAY['stats', 'bins']::text[] AS path, 31 AS bin_count
        UNION ALL
        SELECT ARRAY['distribution', 'bins']::text[], 256
    LOOP
        bins := payload #> histogram.path;
        IF jsonb_typeof(bins) <> 'array' OR jsonb_array_length(bins) <> histogram.bin_count THEN RETURN false; END IF;
        total := 0;
        FOR bin_value IN SELECT elements.value FROM jsonb_array_elements(bins) AS elements(value) LOOP
            IF jsonb_typeof(bin_value) <> 'number' THEN RETURN false; END IF;
            total := total + bin_value::text::numeric;
            IF total > 4294967295 THEN RETURN false; END IF;
        END LOOP;
        IF total <> points THEN RETURN false; END IF;
    END LOOP;

    IF jsonb_typeof(payload #> '{distribution,bin_width_um}') <> 'number' THEN RETURN false; END IF;
    width := (payload #>> '{distribution,bin_width_um}')::numeric;
    IF width < 1 THEN RETURN false; END IF;
    WHILE width >= 2 AND mod(width, 2) = 0 LOOP width := width / 2; END LOOP;
    RETURN width = 1;
END;
$$;

CREATE TABLE IF NOT EXISTS wool_records (
    record_id uuid PRIMARY KEY,
    ranch_id uuid NOT NULL REFERENCES ranches (id) ON DELETE CASCADE,
    device_id uuid NOT NULL,
    batch_id uuid NOT NULL,
    source_batch_id bigint NOT NULL CHECK (source_batch_id >= 1),
    sheep_id uuid NOT NULL,
    animal_id varchar(64) NOT NULL CHECK (length(animal_id) BETWEEN 1 AND 64 AND animal_id !~ '[[:space:][:cntrl:]]'),
    board_record jsonb NOT NULL CHECK (ranch_board_histograms_valid(board_record, record_id, source_batch_id, animal_id)),
    availability jsonb NOT NULL CHECK (jsonb_typeof(availability) = 'object'),
    photos jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(photos) = 'array'),
    received_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (ranch_id, record_id),
    FOREIGN KEY (ranch_id, device_id, batch_id, source_batch_id) REFERENCES wool_batches (ranch_id, device_id, id, source_batch_id) ON DELETE RESTRICT,
    FOREIGN KEY (ranch_id, sheep_id, animal_id) REFERENCES sheep (ranch_id, id, animal_id) ON DELETE RESTRICT
);

CREATE OR REPLACE FUNCTION enforce_wool_record_immutable() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.record_id IS DISTINCT FROM NEW.record_id
        OR OLD.ranch_id IS DISTINCT FROM NEW.ranch_id
        OR OLD.device_id IS DISTINCT FROM NEW.device_id
        OR OLD.batch_id IS DISTINCT FROM NEW.batch_id
        OR OLD.source_batch_id IS DISTINCT FROM NEW.source_batch_id
        OR OLD.sheep_id IS DISTINCT FROM NEW.sheep_id
        OR OLD.animal_id IS DISTINCT FROM NEW.animal_id
        OR OLD.board_record IS DISTINCT FROM NEW.board_record
        OR OLD.received_at IS DISTINCT FROM NEW.received_at THEN
        RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'wool record is immutable';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS wool_records_immutable ON wool_records;
CREATE TRIGGER wool_records_immutable
BEFORE UPDATE ON wool_records
FOR EACH ROW EXECUTE FUNCTION enforce_wool_record_immutable();
