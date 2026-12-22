package auth_system

import (
	"errors"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"moxton-ranch/backend/internal/apierror"
	p "moxton-ranch/backend/internal/platform"
)

const identityJSON = `jsonb_build_object('id',i.id,'provider',i.provider,'provider_email',i.provider_email,
 'can_unlink',u.password_hash IS NOT NULL OR EXISTS(SELECT FROM user_identities other WHERE other.user_id=u.id AND other.id<>i.id))
 FROM user_identities i JOIN users u ON u.id=i.user_id WHERE u.id=$1 AND u.deleted_at IS NULL`

func (s *Service) identities(r *p.Request) (any, error) {
	return p.Many(r.Context(), r.DB, "SELECT "+identityJSON+" ORDER BY i.provider", r.Identity.UserID)
}
func (s *Service) attach(r *p.Request, uid string, b map[string]any) (any, error) {
	v, err := s.ticket(b, true)
	if err != nil {
		return nil, verificationFailed()
	}
	var id string
	err = r.DB.QueryRow(r.Context(), `INSERT INTO user_identities(provider,provider_subject,user_id,provider_email,email_verified,provider_name)
 VALUES($1,$2,$3,NULLIF($4,''),$5,NULLIF($6,'')) ON CONFLICT DO NOTHING RETURNING id`, v.Provider, v.Subject, uid, v.Email, v.Email != "", v.Name).Scan(&id)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, p.Conflict("IDENTITY_IN_USE")
	}
	if err != nil {
		return nil, err
	}
	return p.One(r.Context(), r.DB, "SELECT "+identityJSON+" AND i.id=$2", uid, id)
}
func (s *Service) socialLogin(r *p.Request) (any, error) {
	r.C.Header("Cache-Control", "no-store")
	b := r.Body["identity"].(map[string]any)
	v, err := s.ticket(b, false)
	if err != nil {
		return nil, err
	}
	// 同一第三方身份的并发首次请求按事务串行处理，避免出现孤立账号或误报邮箱冲突。
	digest := s.codeDigest("social-subject", v.Provider+":"+v.Subject)
	if _, err = r.DB.Exec(r.Context(), "SELECT pg_advisory_xact_lock(hashtextextended($1,0))", digest); err != nil {
		return nil, err
	}
	var uid string
	err = r.DB.QueryRow(r.Context(), `SELECT u.id FROM users u JOIN user_identities i ON i.user_id=u.id
 WHERE i.provider=$1 AND i.provider_subject=$2 AND u.deleted_at IS NULL FOR UPDATE OF u,i`, v.Provider, v.Subject).Scan(&uid)
	if errors.Is(err, pgx.ErrNoRows) {
		if v.Email == "" {
			return nil, p.Conflict("VERIFIED_EMAIL_REQUIRED")
		}
		if _, lookupErr := lookup(r, "email", v.Email); lookupErr == nil {
			return nil, p.Conflict("ACCOUNT_EXISTS")
		} else if !errors.Is(lookupErr, pgx.ErrNoRows) {
			return nil, lookupErr
		}
		err = r.DB.QueryRow(r.Context(), `INSERT INTO users(email,display_name,locale) VALUES($1,$2,$3) ON CONFLICT DO NOTHING RETURNING id`, v.Email, v.Name, r.Body["locale"]).Scan(&uid)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, p.Conflict("ACCOUNT_EXISTS")
		}
		if err != nil {
			return nil, err
		}
		if err = acceptLegal(r, uid); err != nil {
			return nil, err
		}
		if err = s.onboard(r, uid, "email", v.Email, p.S(r.Body, "locale")); err != nil {
			return nil, err
		}
		if _, err = s.attach(r, uid, b); err != nil {
			return nil, err
		}
	} else {
		if err != nil {
			return nil, err
		}
		if r.Body["action"] != "login" {
			return nil, p.Conflict("IDENTITY_IN_USE")
		}
		if err = acceptLegal(r, uid); err != nil {
			return nil, err
		}
		if _, err = s.ticket(b, true); err != nil {
			return nil, err
		}
	}
	return s.newSession(r, uid)
}
func verificationFailed() error {
	return apierror.New(422, "IDENTITY_VERIFICATION_FAILED", "验证码错误或授权已失效。")
}
func (s *Service) verifyOwner(r *p.Request, b map[string]any) error {
	u, err := loadUser(r, r.Identity.UserID, true)
	if err != nil {
		return err
	}
	if _, ok := u.Sessions[r.Identity.SessionID]; !ok {
		return p.Unauthorized()
	}
	ch, err := s.consume(p.S(b, "challenge_id"), p.S(b, "code"), "manage_identity", "")
	if err != nil || ch.Kind != "email" || u.Public["email"] != ch.Identifier || ch.SubjectID != r.Identity.UserID {
		return verificationFailed()
	}
	return nil
}
func (s *Service) link(r *p.Request) (any, error) {
	if err := s.verifyOwner(r, r.Body["verification"].(map[string]any)); err != nil {
		return nil, err
	}
	return s.attach(r, r.Identity.UserID, r.Body["identity"].(map[string]any))
}
func (s *Service) unlink(r *p.Request) (any, error) {
	if err := s.verifyOwner(r, r.Body); err != nil {
		return nil, err
	}
	uid, id := r.Identity.UserID, r.C.Param("identityId")
	row, err := p.One(r.Context(), r.DB, "SELECT "+identityJSON+" AND i.id=$2", uid, id)
	if err != nil {
		return nil, err
	}
	if row["can_unlink"] != true {
		return nil, p.Conflict("LAST_LOGIN_METHOD")
	}
	_, err = r.DB.Exec(r.Context(), "DELETE FROM user_identities WHERE user_id=$1 AND id=$2", uid, id)
	if err != nil {
		return nil, err
	}
	_, err = r.DB.Exec(r.Context(), "UPDATE users SET auth_sessions=jsonb_build_object($2::text,auth_sessions->$2::text) WHERE id=$1", uid, r.Identity.SessionID)
	return gin.H{"removed": true}, err
}
