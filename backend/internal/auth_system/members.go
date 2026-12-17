package auth_system

import (
	"errors"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"moxton-ranch/backend/internal/apierror"
	p "moxton-ranch/backend/internal/platform"
)

const memberJSON = `jsonb_build_object('id',m.id,'user_id',m.user_id,'display_name',u.display_name,'role',m.role,'status',m.status,'invitation_expires_at',m.invitation_expires_at,
'identifier_hint',CASE
 WHEN u.email IS NOT NULL THEN left(split_part(u.email,'@',1),least(2,greatest(length(split_part(u.email,'@',1))-1,0))) || '***@' || split_part(u.email,'@',2)
 WHEN length(u.phone_e164)>=9 THEN left(u.phone_e164,3) || '****' || right(u.phone_e164,4)
 ELSE '****' END)`

func ListMembers(r *p.Request) (any, error) {
	return p.Many(r.Context(), r.DB, "SELECT "+memberJSON+" FROM ranch_members m JOIN users u ON u.id=m.user_id WHERE m.ranch_id=$1 ORDER BY m.id", r.RanchID)
}
func member(r *p.Request, id string) (map[string]any, error) {
	return p.One(r.Context(), r.DB, "SELECT "+memberJSON+" FROM ranch_members m JOIN users u ON u.id=m.user_id WHERE m.ranch_id=$1 AND m.id=$2", r.RanchID, id)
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
func (s *Service) invite(r *p.Request) (any, error) {
	role := p.S(r.Body, "role")
	if err := canManageMember(r, "", role); err != nil {
		return nil, err
	}
	kind, value := identifier(r.Body)
	uid, err := lookup(r, kind, value)
	if err != nil {
		return nil, err
	}
	// 与目标账号注销互斥；不邀请已去标识化用户。
	var live, locale string
	if err := r.DB.QueryRow(r.Context(), "SELECT id,locale FROM users WHERE id=$1 AND deleted_at IS NULL FOR SHARE", uid).Scan(&live, &locale); err != nil {
		return nil, err
	}
	var existing string
	err = r.DB.QueryRow(r.Context(), "SELECT id FROM ranch_members WHERE ranch_id=$1 AND user_id=$2", r.RanchID, uid).Scan(&existing)
	if err == nil {
		return nil, p.Conflict("MEMBER_EXISTS")
	}
	if !errors.Is(err, pgx.ErrNoRows) {
		return nil, err
	}
	id := p.ID()
	expiry := s.App.Now().Add(7 * 24 * time.Hour)
	_, err = r.DB.Exec(r.Context(), "INSERT INTO ranch_members(id,ranch_id,user_id,role,status,invitation_digest,invitation_expires_at,invited_by) VALUES ($1,$2,$3,$4,'invited',$5,$6,$7)", id, r.RanchID, uid, role, p.Digest(p.Secret()), expiry, r.Identity.UserID)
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
	role := p.S(r.Body, "role")
	if err := canManageMember(r, p.S(m, "role"), role); err != nil {
		return nil, err
	}
	_, err = r.DB.Exec(r.Context(), "UPDATE ranch_members SET role=$3 WHERE ranch_id=$1 AND id=$2", r.RanchID, id, role)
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
	_, err = r.DB.Exec(r.Context(), "UPDATE users SET active_ranch_id=NULL WHERE id=$1 AND active_ranch_id=$2", p.S(m, "user_id"), r.RanchID)
	return nil, err
}
func (s *Service) invitations(r *p.Request) (any, error) {
	return p.Many(r.Context(), r.DB, `SELECT jsonb_build_object('id',m.id,'ranch_id',m.ranch_id,'ranch_name',r.name,'role',m.role,'expires_at',m.invitation_expires_at) FROM ranch_members m JOIN ranches r ON r.id=m.ranch_id WHERE m.user_id=$1 AND m.status='invited' AND m.invitation_expires_at>$2 ORDER BY m.id`, r.Identity.UserID, s.App.Now())
}
func (s *Service) accept(r *p.Request) (any, error) {
	var ranch string
	if err := r.DB.QueryRow(r.Context(), "SELECT ranch_id FROM ranch_members WHERE id=$1 AND user_id=$2", r.C.Param("invitationId"), r.Identity.UserID).Scan(&ranch); err != nil {
		return nil, err
	}
	if err := p.LockRanch(r.Context(), r.DB, ranch); err != nil {
		return nil, err
	}
	var status string
	var expiry *time.Time
	if err := r.DB.QueryRow(r.Context(), "SELECT status,invitation_expires_at FROM ranch_members WHERE id=$1 AND user_id=$2 FOR UPDATE", r.C.Param("invitationId"), r.Identity.UserID).Scan(&status, &expiry); err != nil {
		return nil, err
	}
	if status == "invited" {
		if expiry == nil || !expiry.After(s.App.Now()) {
			return nil, apierror.New(409, "INVITATION_EXPIRED", "邀请已过期。")
		}
		if _, err := r.DB.Exec(r.Context(), "UPDATE ranch_members SET status='active',invitation_digest=NULL,invitation_expires_at=NULL WHERE id=$1", r.C.Param("invitationId")); err != nil {
			return nil, err
		}
	}
	return p.One(r.Context(), r.DB, "SELECT jsonb_build_object('ranch',jsonb_strip_nulls(to_jsonb(r)) || jsonb_build_object('longitude',r.longitude,'latitude',r.latitude),'role',m.role) FROM ranch_members m JOIN ranches r ON r.id=m.ranch_id WHERE m.id=$1 AND m.user_id=$2", r.C.Param("invitationId"), r.Identity.UserID)
}

// RegisterFeedback 使用共享的对象签名和实际摘要校验管线。
func (s *Service) RegisterFeedback(g *gin.RouterGroup, u *p.UploadService) {
	g.POST("/me/feedback-uploads", s.App.Handle("signFeedbackAttachment", 201, nil, u.SignFeedback))
	g.POST("/me/feedback", s.App.Handle("submitFeedback", 201, nil, u.SubmitFeedback))
}
