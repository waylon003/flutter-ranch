-- 让新账号自动创建的牧场暂时不填写位置。已有牧场位置仍保持原值。
ALTER TABLE ranches
    ALTER COLUMN state_code DROP NOT NULL,
    ALTER COLUMN locality DROP NOT NULL;
