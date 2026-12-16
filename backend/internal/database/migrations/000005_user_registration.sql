-- 旧账号无可追溯的注册时间，保留 NULL，默认值仅适用于后续新增的账号。
ALTER TABLE users ADD COLUMN IF NOT EXISTS created_at timestamptz;
ALTER TABLE users ALTER COLUMN created_at SET DEFAULT now();
