package auth_system

import (
	"strings"

	p "moxton-ranch/backend/internal/platform"
)

// 同一收件人的注册和邀请按顺序处理，避免邀请在账号创建期间落入无人领取的状态。
func (s *Service) lockInviteTarget(r *p.Request, kind, value string) (string, error) {
	digest := s.codeDigest("ranch-invite:"+kind, value)
	_, err := r.DB.Exec(r.Context(), "SELECT pg_advisory_xact_lock(hashtextextended($1,0))", digest)
	return digest, err
}

// 短码只用于在已验证邮箱的邀请中选择牧场，单独持有码不授予任何权限。
func invitationCode(id string) string {
	code, _, _ := strings.Cut(id, "-")
	return strings.ToUpper(code)
}

func initialTimeZone(zone string) string {
	switch zone {
	case "Australia/Perth", "Australia/Adelaide", "Australia/Brisbane", "Australia/Darwin",
		"Australia/Melbourne", "Australia/Hobart", "Australia/Eucla", "Australia/Broken_Hill", "Australia/Lord_Howe":
		return zone
	default:
		return "Australia/Sydney"
	}
}

// 仅在 INSERT 新账号成功的事务里执行。登录、切换设备或失去最后一份成员资格时不补建。
func (s *Service) onboard(r *p.Request, uid, kind, value, locale string) error {
	digest, err := s.lockInviteTarget(r, kind, value)
	if err != nil {
		return err
	}
	rows, err := r.DB.Query(r.Context(), `UPDATE ranch_members SET user_id=$1, invitation_hint=NULL
        WHERE user_id IS NULL AND status='invited' AND invitation_digest=$2 AND invitation_expires_at>$3
        RETURNING id, ranch_id`, uid, digest, s.App.Now())
	if err != nil {
		return err
	}
	defer rows.Close()
	code := strings.ToUpper(p.S(r.Body, "invitation_code"))
	var selected, ranch string
	pending := false
	for rows.Next() {
		var id, rid string
		if err := rows.Scan(&id, &rid); err != nil {
			return err
		}
		pending = true
		if code == invitationCode(id) {
			if selected != "" {
				return p.Conflict("INVITATION_INVALID")
			}
			selected, ranch = id, rid
		}
	}
	if err := rows.Err(); err != nil {
		return err
	}
	switch {
	case code != "":
		if selected == "" {
			return p.Conflict("INVITATION_INVALID")
		}
		if err := activateInvitation(r, selected); err != nil {
			return err
		}
	case pending:
		return nil // 等本人确认，不能默认接受，也不额外创建个人牧场。
	default:
		name := "My Ranch"
		if locale == "zh-CN" {
			name = "我的牧场"
		}
		if err := r.DB.QueryRow(r.Context(), "INSERT INTO ranches(name,time_zone) VALUES ($1,$2) RETURNING id", name, initialTimeZone(p.S(r.Body, "time_zone"))).Scan(&ranch); err != nil {
			return err
		}
		if _, err := r.DB.Exec(r.Context(), "INSERT INTO ranch_members(ranch_id,user_id,role,status) VALUES($1,$2,'owner','active')", ranch, uid); err != nil {
			return err
		}
	}
	return setActiveRanch(r, uid, ranch)
}

func activateInvitation(r *p.Request, id string) error {
	_, err := r.DB.Exec(r.Context(), "UPDATE ranch_members SET status='active',invitation_digest=NULL,invitation_expires_at=NULL WHERE id=$1", id)
	return err
}
func setActiveRanch(r *p.Request, uid, ranch string) error {
	_, err := r.DB.Exec(r.Context(), "UPDATE users SET active_ranch_id=$2 WHERE id=$1", uid, ranch)
	return err
}
