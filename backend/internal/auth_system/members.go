package auth_system

import (
	"encoding/hex"
	"errors"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"moxton-ranch/backend/internal/apierror"
	p "moxton-ranch/backend/internal/platform"
)

const memberJSON = `jsonb_build_object('id',m.id,'user_id',m.user_id,'display_name',coalesce(u.display_name,''),'role',m.role,'status',m.status,'invitation_expires_at',m.invitation_expires_at,
'module_perms',m.module_perms,
'invitation_code',CASE WHEN m.status='invited' THEN upper(left(m.id::text,8)) END,
'identifier_hint',CASE
 WHEN m.user_id IS NULL THEN m.invitation_hint
 WHEN u.email IS NOT NULL THEN left(split_part(u.email,'@',1),least(2,greatest(length(split_part(u.email,'@',1))-1,0))) || '***@' || split_part(u.email,'@',2)
 WHEN length(u.phone_e164)>=9 THEN left(u.phone_e164,3) || '****' || right(u.phone_e164,4)
 ELSE '****' END)`

func ListMembers(r *p.Request) (any, error) {
	rows, err := p.Many(r.Context(), r.DB, "SELECT "+memberJSON+" FROM ranch_members m LEFT JOIN users u ON u.id=m.user_id WHERE m.ranch_id=$1 ORDER BY m.id", r.RanchID)
	if err != nil {
		return nil, err
	}
	for index, row := range rows {
		rows[index], err = withEffectivePermissions(row)
		if err != nil {
			return nil, err
		}
	}
	return rows, nil
}
func member(r *p.Request, id string) (map[string]any, error) {
	value, err := p.One(r.Context(), r.DB, "SELECT "+memberJSON+" FROM ranch_members m LEFT JOIN users u ON u.id=m.user_id WHERE m.ranch_id=$1 AND m.id=$2", r.RanchID, id)
	if err != nil {
		return nil, err
	}
	return withEffectivePermissions(value)
}
func withEffectivePermissions(value map[string]any) (map[string]any, error) {
	var raw []byte
	if value["module_perms"] != nil {
		raw = p.JSON(value["module_perms"])
	}
	resolved, err := p.ResolvePerms(p.S(value, "role"), raw)
	if err != nil {
		return nil, apierror.New(500, "PERMISSIONS_INVALID", "成员权限数据无效。")
	}
	value["effective_perms"] = resolved
	return value, nil
}
func canManageMember(r *p.Request, target, newRole string) error {
	if target == "owner" {
		return p.Forbidden()
	}
	if r.Role == "admin" && (target == "admin" || newRole == "admin") {
		return p.Forbidden()
	}
	return nil
}

// 只存原始覆盖项，但按合并角色预设后的完整权限检查授权上限。
func memberGrant(r *p.Request, role string, existing any) ([]byte, error) {
	raw, provided := r.Body["module_perms"]
	if !provided {
		raw = existing
	}
	var encoded []byte
	if raw != nil {
		encoded = p.JSON(raw)
	}
	effective, err := p.ResolvePerms(role, encoded)
	if err != nil {
		return nil, p.Validation()
	}
	if r.Role != "owner" && !r.Perms.CanGrant(effective) {
		return nil, p.Forbidden()
	}
	return encoded, nil
}

func (s *Service) invite(r *p.Request) (any, error) {
	role := p.S(r.Body, "role")
	if err := canManageMember(r, "", role); err != nil {
		return nil, err
	}
	perms, err := memberGrant(r, role, nil)
	if err != nil {
		return nil, err
	}
	kind, value := identifier(r.Body)
	digest, err := s.lockInviteTarget(r, kind, value)
	if err != nil {
		return nil, err
	}
	uid, err := lookup(r, kind, value)
	var locale string
	var hint *string
	switch {
	case errors.Is(err, pgx.ErrNoRows) && kind == "email":
		local, domain, _ := strings.Cut(value, "@")
		prefix := []rune(local)
		masked := string(prefix[:min(2, max(0, len(prefix)-1))]) + "***@" + domain
		hint = &masked
		err = r.DB.QueryRow(r.Context(), "SELECT locale FROM users WHERE id=$1", r.Identity.UserID).Scan(&locale)
	case err == nil:
		// 与目标账号注销互斥；不邀请已去标识化用户。
		err = r.DB.QueryRow(r.Context(), "SELECT locale FROM users WHERE id=$1 AND deleted_at IS NULL FOR SHARE", uid).Scan(&locale)
	}
	if err != nil {
		return nil, err
	}
	// 同一牧场可重新邀请已过期的收件人，原码随旧成员记录一起失效。
	now := s.App.Now()
	const target = "ranch_id=$1 AND (user_id=NULLIF($2,'')::uuid OR (user_id IS NULL AND invitation_digest=$3))"
	if _, err = r.DB.Exec(r.Context(), "DELETE FROM ranch_members WHERE "+target+" AND status='invited' AND invitation_expires_at<=$4", r.RanchID, uid, digest, now); err != nil {
		return nil, err
	}
	var existing bool
	if err = r.DB.QueryRow(r.Context(), "SELECT EXISTS(SELECT 1 FROM ranch_members WHERE "+target+")", r.RanchID, uid, digest).Scan(&existing); err != nil {
		return nil, err
	}
	if existing {
		return nil, p.Conflict("MEMBER_EXISTS")
	}
	id := p.ID()
	expiry := now.Add(7 * 24 * time.Hour)
	_, err = r.DB.Exec(r.Context(), `INSERT INTO ranch_members(id,ranch_id,user_id,role,status,invitation_digest,invitation_expires_at,invited_by,invitation_hint,module_perms)
        VALUES ($1,$2,NULLIF($3,'')::uuid,$4,'invited',$5,$6,$7,$8,$9::jsonb)`, id, r.RanchID, uid, role, digest, expiry, r.Identity.UserID, hint, perms)
	if err != nil {
		return nil, err
	}
	if s.Sender == nil {
		return nil, apierror.New(503, "INVITATION_DELIVERY_UNAVAILABLE", "邀请通知发送器未配置。")
	}
	if err := s.Sender.SendInvitation(r.Context(), kind, value, id, locale); err != nil {
		return nil, apierror.New(503, "INVITATION_DELIVERY_UNAVAILABLE", "暂时无法发送邀请通知。")
	}
	return member(r, id)
}
func (s *Service) changeRole(r *p.Request) (any, error) {
	id := r.C.Param("memberId")
	m, err := member(r, id)
	if err != nil {
		return nil, err
	}
	targetRole := p.S(m, "role")
	role := targetRole
	if requested, ok := r.Body["role"]; ok {
		role = p.S(r.Body, "role")
		if requested == nil || role == "" {
			return nil, p.Validation()
		}
	}
	if err := canManageMember(r, targetRole, role); err != nil {
		return nil, err
	}
	perms, err := memberGrant(r, role, m["module_perms"])
	if err != nil {
		return nil, err
	}
	_, err = r.DB.Exec(r.Context(), "UPDATE ranch_members SET role=$3,module_perms=$4::jsonb WHERE ranch_id=$1 AND id=$2", r.RanchID, id, role, perms)
	if err != nil {
		return nil, err
	}
	return member(r, id)
}
func (s *Service) removeMember(r *p.Request) (any, error) {
	id := r.C.Param("memberId")
	m, err := member(r, id)
	if err != nil {
		return nil, err
	}
	if err := canManageMember(r, p.S(m, "role"), ""); err != nil {
		return nil, err
	}
	if _, err := r.DB.Exec(r.Context(), "DELETE FROM ranch_members WHERE ranch_id=$1 AND id=$2", r.RanchID, id); err != nil {
		return nil, err
	}
	if m["user_id"] == nil {
		return nil, nil
	}
	_, err = r.DB.Exec(r.Context(), "UPDATE users SET active_ranch_id=NULL WHERE id=$1 AND active_ranch_id=$2", p.S(m, "user_id"), r.RanchID)
	return nil, err
}
func (s *Service) invitations(r *p.Request) (any, error) {
	return p.Many(r.Context(), r.DB, `SELECT jsonb_build_object('id',m.id,'ranch_id',m.ranch_id,'ranch_name',r.name,'role',m.role,'expires_at',m.invitation_expires_at) FROM ranch_members m JOIN ranches r ON r.id=m.ranch_id WHERE m.user_id=$1 AND m.status='invited' AND m.invitation_expires_at>$2 ORDER BY m.id`, r.Identity.UserID, s.App.Now())
}
func (s *Service) accept(r *p.Request) (any, error) {
	id := r.C.Param("invitationId")
	var ranch string
	if err := r.DB.QueryRow(r.Context(), "SELECT ranch_id FROM ranch_members WHERE id=$1 AND user_id=$2", id, r.Identity.UserID).Scan(&ranch); err != nil {
		return nil, err
	}
	return s.acceptInvitation(r, id, ranch, "")
}

func (s *Service) acceptByCode(r *p.Request) (any, error) {
	code := strings.ToUpper(strings.TrimSpace(p.S(r.Body, "invitation_code")))
	if len(code) != 8 {
		return nil, p.Validation()
	}
	if _, err := hex.DecodeString(code); err != nil {
		return nil, p.Validation()
	}
	if err := s.State.Rate("invitation-code:"+r.Identity.UserID, 10, time.Minute); err != nil {
		r.C.Header("Retry-After", "60")
		return nil, err
	}
	var email string
	if err := r.DB.QueryRow(r.Context(), "SELECT coalesce(email,'') FROM users WHERE id=$1 AND deleted_at IS NULL", r.Identity.UserID).Scan(&email); err != nil {
		return nil, err
	}
	if email == "" {
		return nil, p.Conflict("INVITATION_INVALID")
	}
	email = strings.ToLower(email)
	digest := s.codeDigest("ranch-invite:email", email)
	rows, err := r.DB.Query(r.Context(), `SELECT id,ranch_id FROM ranch_members
		WHERE (user_id=$1 OR user_id IS NULL) AND status='invited' AND invitation_digest=$2 AND upper(left(id::text,8))=$3`,
		r.Identity.UserID, digest, code)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var id, ranch string
	matches := 0
	for rows.Next() {
		if err := rows.Scan(&id, &ranch); err != nil {
			return nil, err
		}
		matches++
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if matches != 1 {
		return nil, p.Conflict("INVITATION_INVALID")
	}
	return s.acceptInvitation(r, id, ranch, email)
}

func (s *Service) acceptInvitation(r *p.Request, id, ranch, email string) (any, error) {
	if err := p.LockRanch(r.Context(), r.DB, ranch); err != nil {
		return nil, err
	}
	var status string
	var expiry *time.Time
	if email != "" {
		// 与发邀保持相同锁顺序。按码认领时复核当前邮箱和邀请归属，过期则整笔回滚。
		digest, err := s.lockInviteTarget(r, "email", email)
		if err != nil {
			return nil, err
		}
		err = r.DB.QueryRow(r.Context(), `UPDATE ranch_members SET user_id=$2, invitation_hint=NULL
			WHERE id=$1 AND (user_id IS NULL OR user_id=$2) AND status='invited' AND invitation_digest=$3
			AND EXISTS (SELECT 1 FROM users WHERE id=$2 AND lower(email)=$4 AND deleted_at IS NULL FOR UPDATE)
			RETURNING status, invitation_expires_at`, id, r.Identity.UserID, digest, email).Scan(&status, &expiry)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, p.Conflict("INVITATION_INVALID")
		}
		if err != nil {
			return nil, err
		}
	} else if err := r.DB.QueryRow(r.Context(), "SELECT status,invitation_expires_at FROM ranch_members WHERE id=$1 AND user_id=$2 FOR UPDATE", id, r.Identity.UserID).Scan(&status, &expiry); err != nil {
		return nil, err
	}
	if status == "invited" {
		if expiry == nil || !expiry.After(s.App.Now()) {
			return nil, apierror.New(409, "INVITATION_EXPIRED", "邀请已过期。")
		}
		if err := activateInvitation(r, id); err != nil {
			return nil, err
		}
	}
	if err := setActiveRanch(r, r.Identity.UserID, ranch); err != nil {
		return nil, err
	}
	membership, err := p.One(r.Context(), r.DB, "SELECT jsonb_build_object('ranch',jsonb_strip_nulls(to_jsonb(r)) || jsonb_build_object('longitude',r.longitude,'latitude',r.latitude),'role',m.role,'module_perms',m.module_perms) FROM ranch_members m JOIN ranches r ON r.id=m.ranch_id WHERE m.id=$1 AND m.user_id=$2", id, r.Identity.UserID)
	if err != nil {
		return nil, err
	}
	var raw []byte
	if membership["module_perms"] != nil {
		raw = p.JSON(membership["module_perms"])
	}
	perms, err := p.ResolvePerms(p.S(membership, "role"), raw)
	if err != nil {
		return nil, apierror.New(500, "PERMISSIONS_INVALID", "成员权限数据无效。")
	}
	delete(membership, "module_perms")
	membership["effective_perms"] = perms
	return membership, nil
}

// RegisterFeedback 使用共享的对象签名和实际摘要校验管线。
func (s *Service) RegisterFeedback(g *gin.RouterGroup, u *p.UploadService) {
	g.POST("/me/feedback-uploads", s.App.Handle("signFeedbackAttachment", 201, nil, u.SignFeedback))
	g.POST("/me/feedback", s.App.Handle("submitFeedback", 201, nil, u.SubmitFeedback))
}
