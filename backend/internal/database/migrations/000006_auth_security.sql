-- 无历史同意记录的账号在首次重新登录时确认当前条款。
ALTER TABLE users ADD COLUMN accepted_legal_version text;
ALTER TABLE admin_users
 ADD COLUMN totp_secret bytea,
 ADD COLUMN totp_step bigint NOT NULL DEFAULT -1,
 ADD COLUMN recovery_digests text[] NOT NULL DEFAULT '{}',
 ADD COLUMN mfa_version bigint NOT NULL DEFAULT 0;
-- 已签发的单因素管理员会话不能绕过首次绑定。
UPDATE admin_users SET auth_sessions='{}';
