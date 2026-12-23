ALTER TABLE ranches
    ADD COLUMN default_currency varchar(8) NOT NULL DEFAULT 'AUD'
        CHECK (default_currency IN ('AUD', 'NZD')),
    ADD COLUMN fiscal_year_start_month smallint NOT NULL DEFAULT 7
        CHECK (fiscal_year_start_month BETWEEN 1 AND 12);

CREATE OR REPLACE FUNCTION ranch_module_perms_valid(payload jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE STRICT AS $$
DECLARE
    module_name text;
    module_value jsonb;
    permission_level text;
    allowed_level boolean;
    field_name text;
BEGIN
    IF jsonb_typeof(payload) <> 'object' THEN RETURN false; END IF;

    FOR module_name, module_value IN SELECT key, value FROM jsonb_each(payload) LOOP
        IF module_name NOT IN ('iot', 'asset', 'task', 'finance')
            OR jsonb_typeof(module_value) <> 'object'
            OR NOT module_value ? 'level'
            OR jsonb_typeof(module_value -> 'level') <> 'string' THEN
            RETURN false;
        END IF;

        permission_level := module_value ->> 'level';
        allowed_level := permission_level IN ('none', 'read', 'operate', 'admin');
        IF NOT allowed_level THEN RETURN false; END IF;

        FOR field_name IN SELECT jsonb_object_keys(module_value) LOOP
            IF field_name <> 'level'
                AND NOT (module_name = 'task' AND field_name = 'scope')
                AND NOT (module_name = 'finance' AND field_name = 'sensitive') THEN
                RETURN false;
            END IF;
        END LOOP;

        IF module_name = 'task' THEN
            IF NOT module_value ? 'scope'
                OR jsonb_typeof(module_value -> 'scope') <> 'string'
                OR module_value ->> 'scope' NOT IN ('all', 'assigned_only') THEN
                RETURN false;
            END IF;
        ELSIF module_name = 'finance' THEN
            IF NOT module_value ? 'sensitive'
                OR jsonb_typeof(module_value -> 'sensitive') <> 'boolean' THEN
                RETURN false;
            END IF;
        ELSIF module_value ? 'scope' OR module_value ? 'sensitive' THEN
            RETURN false;
        END IF;
    END LOOP;

    RETURN true;
END;
$$;

ALTER TABLE ranch_members
    ADD COLUMN module_perms jsonb NULL,
    ADD CONSTRAINT ranch_members_module_perms_valid
        CHECK (module_perms IS NULL OR ranch_module_perms_valid(module_perms));

CREATE TABLE enterprises (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ranch_id uuid NOT NULL REFERENCES ranches(id) ON DELETE RESTRICT,
    name varchar(80) NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 80),
    category text NOT NULL CHECK (category IN ('SHEEP', 'CATTLE', 'CROP', 'FODDER', 'PASTURE', 'OVERHEAD')),
    unit_basis text NOT NULL CHECK (unit_basis IN ('HEAD', 'DSE', 'HA', 'NONE')),
    is_active boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (ranch_id, id),
    UNIQUE (ranch_id, name)
);

CREATE INDEX enterprises_ranch_category_active
    ON enterprises (ranch_id, category, is_active);
