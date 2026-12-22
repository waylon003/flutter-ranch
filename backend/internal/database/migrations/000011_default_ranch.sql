-- 自动创建的牧场尚未确认位置。手动创建和资料更新仍要求完整的州与城镇。
ALTER TABLE ranches ALTER COLUMN state_code DROP NOT NULL,
    ALTER COLUMN locality DROP NOT NULL,
    ADD CONSTRAINT ranch_location_pair CHECK ((state_code IS NULL) = (locality IS NULL));

-- 仅待领取的邀请可以暂时没有账号。保存目标摘要和脱敏提示，不保存完整邮箱。
ALTER TABLE ranch_members ALTER COLUMN user_id DROP NOT NULL,
    ADD COLUMN invitation_hint text,
    ADD CONSTRAINT ranch_invitation_target CHECK (
        (user_id IS NOT NULL AND invitation_hint IS NULL) OR
        (user_id IS NULL AND status = 'invited' AND invitation_hint IS NOT NULL)
    );
CREATE UNIQUE INDEX ranch_pending_target ON ranch_members (invitation_digest, ranch_id)
    WHERE user_id IS NULL;
