package admin

import (
	"context"
	"errors"
	"net/mail"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	"golang.org/x/crypto/bcrypt"
	p "moxton-ranch/backend/internal/platform"
)

func hashPassword(password string) (string, error) {
	n := utf8.RuneCountInString(password)
	if n < 10 || n > 128 || strings.TrimSpace(password) == "" {
		return "", p.Validation()
	}
	hash, err := bcrypt.GenerateFromPassword([]byte(p.Digest(password)), 12)
	return string(hash), err
}

// Bootstrap 仅在空表初始化一次，后续启动不重置密码或重新启用账号。
func Bootstrap(ctx context.Context, db *pgxpool.Pool, email, password string) error {
	if email == "" && password == "" {
		return nil
	}
	email = strings.ToLower(strings.TrimSpace(email))
	addr, err := mail.ParseAddress(email)
	if err != nil || addr.Address != email || len(email) > 254 || password == "" {
		return errors.New("invalid ADMIN_BOOTSTRAP_EMAIL / ADMIN_BOOTSTRAP_PASSWORD")
	}
	tx, err := db.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)
	if _, err := tx.Exec(ctx, "SELECT pg_advisory_xact_lock(1297043028, 2)"); err != nil {
		return err
	}
	var exists bool
	if err := tx.QueryRow(ctx, "SELECT EXISTS(SELECT 1 FROM admin_users)").Scan(&exists); err != nil {
		return err
	}
	if exists {
		return nil
	}
	hash, err := hashPassword(password)
	if err != nil {
		return errors.New("ADMIN_BOOTSTRAP_PASSWORD 必须为 10 到 128 个字符")
	}
	_, err = tx.Exec(ctx, `WITH first_admin AS (
 INSERT INTO admin_users(email,display_name,password_hash,role) VALUES ($1,'Moxton',$2,'super_admin') RETURNING id)
 INSERT INTO admin_audit_logs(admin_id,action,target_type,target_id,request_id,ip)
 SELECT id,'bootstrap','admin',id::text,'bootstrap','' FROM first_admin`, email, hash)
	if err != nil {
		return err
	}
	return tx.Commit(ctx)
}

const scope = "platform_admin"

type claims struct {
	Scope     string `json:"scope"`
	Kind      string `json:"kind"`
	AdminID   string `json:"admin_id"`
	SessionID string `json:"session_id"`
	Expires   int64  `json:"expires"`
	Nonce     string `json:"nonce"`
}

func authenticate(r *p.Request, token, kind string) error {
	var c claims
	if r.App.Verify(token, &c) != nil || c.Scope != scope || c.Kind != kind || !p.ValidUUID(c.AdminID) || !p.ValidUUID(c.SessionID) || c.Expires <= r.App.Now().Unix() {
		return p.Unauthorized()
	}
	// 刷新行锁使同一旧令牌只能成功使用一次。
	lock := ""
	if kind == "refresh" {
		lock = " FOR UPDATE"
	}
	err := r.DB.QueryRow(r.Context(), `SELECT role FROM admin_users WHERE id=$1 AND status='active'
 AND auth_sessions->$2::text->>$3::text=$4`+lock, c.AdminID, c.SessionID, kind, p.Digest(token)).Scan(&r.Role)
	if errors.Is(err, pgx.ErrNoRows) {
		return p.Unauthorized()
	}
	if err != nil {
		return err
	}
	r.Identity = p.Identity{UserID: c.AdminID, SessionID: c.SessionID}
	return nil
}

func (s *service) login(r *p.Request) (any, error) {
	if err := s.state.Rate("admin.login:"+r.C.ClientIP(), 30, time.Minute); err != nil {
		return nil, err
	}
	var hash string
	err := r.DB.QueryRow(r.Context(), `SELECT id,password_hash FROM admin_users WHERE email=$1 AND status='active' FOR UPDATE`, strings.ToLower(p.S(r.Body, "email"))).Scan(&r.Identity.UserID, &hash)
	if errors.Is(err, pgx.ErrNoRows) {
		hash = "$2a$12$RbP2Ld0AM9V5IGU16RnGsOUPRQ3N5z2qkbjsaM1fv38uJQqPQZgsK"
	} else if err != nil {
		return nil, err
	}
	if bcrypt.CompareHashAndPassword([]byte(hash), []byte(p.Digest(p.S(r.Body, "password")))) != nil || err != nil {
		return nil, p.Unauthorized()
	}
	return s.beginMFA(r, false)
}

func refresh(r *p.Request) (any, error) {
	if err := authenticate(r, p.S(r.Body, "refresh_token"), "refresh"); err != nil {
		return nil, err
	}
	return rotate(r, false)
}

func rotate(r *p.Request, login bool) (any, error) {
	now := r.App.Now()
	id, sid := r.Identity.UserID, r.Identity.SessionID
	issue := func(kind string, ttl time.Duration) string {
		return r.App.Sign(claims{scope, kind, id, sid, now.Add(ttl).Unix(), p.Secret()})
	}
	access, refresh := issue("access", 15*time.Minute), issue("refresh", 7*24*time.Hour)
	state := gin.H{"access": p.Digest(access), "refresh": p.Digest(refresh), "expires": now.Add(7 * 24 * time.Hour).Unix()}
	_, err := r.DB.Exec(r.Context(), `UPDATE admin_users a SET auth_sessions=COALESCE((
 SELECT jsonb_object_agg(key,value) FROM (SELECT key,value FROM jsonb_each(a.auth_sessions)
 WHERE (value->>'expires')::bigint>$4 AND key<>$2 ORDER BY (value->>'expires')::bigint DESC LIMIT 19) live
 ),'{}'::jsonb)||jsonb_build_object($2::text,$3::jsonb),last_login_at=CASE WHEN $5 THEN now() ELSE last_login_at END
 WHERE id=$1`, id, sid, p.JSON(state), now.Unix(), login)
	if err != nil {
		return nil, err
	}
	account, err := me(r)
	if err != nil {
		return nil, err
	}
	return gin.H{"access_token": access, "refresh_token": refresh, "scope": scope, "expires_in": 900, "admin": account}, nil
}

func logout(r *p.Request) (any, error) {
	_, err := r.DB.Exec(r.Context(), "UPDATE admin_users SET auth_sessions=auth_sessions-$2::text WHERE id=$1", r.Identity.UserID, r.Identity.SessionID)
	return nil, err
}

const publicAdmin = `(to_jsonb(a)-'password_hash'-'auth_sessions'-'totp_secret'-'totp_step'-'recovery_digests'-'mfa_version')`

func permissions(r *p.Request, row map[string]any) {
	list := []string{}
	for _, route := range r.App.Contract.Routes {
		if slices.Contains(route.AdminRoles, p.S(row, "role")) {
			list = append(list, route.Operation)
		}
	}
	row["permissions"] = list
}
func adminByID(r *p.Request, id string) (map[string]any, error) {
	row, err := p.One(r.Context(), r.DB, "SELECT "+publicAdmin+" FROM admin_users a WHERE id=$1", id)
	if err == nil {
		permissions(r, row)
	}
	return row, err
}
func me(r *p.Request) (any, error) { return adminByID(r, r.Identity.UserID) }
