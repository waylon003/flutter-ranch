-- 已有 SN 若仅大小写不同，创建索引会让本次迁移整体回滚，避免自动改变设备归属。
ALTER TABLE devices
    ADD COLUMN unbound_at timestamptz,
    ADD CONSTRAINT devices_unbound_inactive CHECK (unbound_at IS NULL OR status = 'inactive'),
    DROP CONSTRAINT devices_device_sn_key;
CREATE UNIQUE INDEX devices_active_sn_unique ON devices (upper(device_sn)) WHERE unbound_at IS NULL;

CREATE TABLE admin_users (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    email text NOT NULL UNIQUE CHECK (email = lower(email)),
    display_name varchar(80) NOT NULL CHECK (btrim(display_name) <> ''),
    password_hash text NOT NULL,
    role text NOT NULL CHECK (role IN ('super_admin','ops_admin','factory_operator','support_viewer')),
    status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','disabled')),
    auth_sessions jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(auth_sessions) = 'object'),
    last_login_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE admin_audit_logs (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    admin_id uuid NOT NULL REFERENCES admin_users(id),
    action varchar(80) NOT NULL,
    target_type varchar(40) NOT NULL,
    target_id varchar(128),
    request_id varchar(64),
    ip varchar(64),
    payload jsonb NOT NULL DEFAULT '{}',
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX admin_audit_order ON admin_audit_logs (created_at DESC, id DESC);
CREATE INDEX admin_audit_actor ON admin_audit_logs (admin_id, created_at DESC);
CREATE FUNCTION prevent_audit_mutation() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'admin audit logs are append-only' USING ERRCODE = '23514';
END;
$$;
CREATE TRIGGER immutable_audit BEFORE UPDATE OR DELETE OR TRUNCATE ON admin_audit_logs
    FOR EACH STATEMENT EXECUTE FUNCTION prevent_audit_mutation();

CREATE TABLE device_registry (
    device_sn varchar(128) PRIMARY KEY CHECK (device_sn <> '' AND device_sn !~ '[[:space:][:cntrl:]]'),
    product_type text NOT NULL CHECK (product_type IN ('wool_analyzer','ai_camera','rfid_printer')),
    public_key_b64 text NOT NULL CHECK (octet_length(decode(public_key_b64, 'base64')) = 32),
    hardware_model varchar(64),
    batch_code varchar(64),
    lifecycle_status text NOT NULL DEFAULT 'factory' CHECK (lifecycle_status IN ('factory','active','revoked')),
    notes varchar(500),
    created_by uuid REFERENCES admin_users(id),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX device_registry_sn_unique ON device_registry (upper(device_sn));

CREATE TABLE feedback_tickets (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES users(id),
    ranch_id uuid REFERENCES ranches(id) ON DELETE SET NULL,
    category text NOT NULL DEFAULT 'other' CHECK (category IN ('bug','hardware','feature','ux','other')),
    message text NOT NULL,
    locale text NOT NULL CHECK (locale IN ('zh-CN','en-AU')),
    attachments jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(attachments) = 'array'),
    status text NOT NULL DEFAULT 'received' CHECK (status IN ('received','triaging','in_progress','resolved','wont_fix')),
    platform_response text,
    resolved_version varchar(64),
    handled_by uuid REFERENCES admin_users(id),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX feedback_by_status ON feedback_tickets(status, created_at DESC);
CREATE INDEX feedback_by_ranch ON feedback_tickets(ranch_id, created_at DESC);
CREATE INDEX feedback_by_user ON feedback_tickets(user_id, created_at DESC);

CREATE TABLE app_releases (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    version varchar(64) NOT NULL UNIQUE CHECK (btrim(version) <> ''),
    force_update boolean NOT NULL DEFAULT false,
    android_object_key text CHECK (android_object_key LIKE 'verified/releases/%'),
    android_download_url text NOT NULL DEFAULT '' CHECK (android_download_url = '' OR android_download_url LIKE 'https://%'),
    android_sha256 char(64) NOT NULL CHECK (android_sha256 ~ '^[0-9a-f]{64}$'),
    ios_store_url text NOT NULL CHECK (ios_store_url LIKE 'https://%'),
    release_notes_zh text NOT NULL DEFAULT '',
    release_notes_en text NOT NULL DEFAULT '',
    is_active boolean NOT NULL DEFAULT false,
    published_by uuid REFERENCES admin_users(id),
    published_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    CHECK ((android_object_key IS NOT NULL) <> (android_download_url <> ''))
);
CREATE UNIQUE INDEX app_releases_one_active ON app_releases (is_active) WHERE is_active;

CREATE TABLE legal_documents (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    version varchar(64) NOT NULL CHECK (version <> ''),
    locale text NOT NULL CHECK (locale IN ('zh-CN','en-AU')),
    terms_markdown text NOT NULL CHECK (length(terms_markdown) >= 1),
    privacy_markdown text NOT NULL CHECK (length(privacy_markdown) >= 1),
    is_active boolean NOT NULL DEFAULT false,
    published_by uuid REFERENCES admin_users(id),
    published_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (version, locale)
);
CREATE UNIQUE INDEX legal_documents_one_active_per_locale ON legal_documents (locale) WHERE is_active;
