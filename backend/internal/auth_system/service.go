package auth_system

import (
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"maps"
	"math/big"
	"net/http"
	"slices"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"golang.org/x/crypto/bcrypt"
	"moxton-ranch/backend/internal/apierror"
	p "moxton-ranch/backend/internal/platform"
)

const LegalVersion = "2026-12-10"

// CodeSender 由部署方注入；生产实现不得将验证码写普通访问日志。
type CodeSender interface {
	SendCode(context.Context, string, string, string, string, string) error
	SendInvitation(context.Context, string, string, string, string) error
}
type Service struct {
	Social      *Social
	App         *p.App
	State       *p.ExpiringState
	Sender      CodeSender
	RefreshDays int
}
type challenge struct {
	Identifier, Kind, Purpose, UserID, SubjectID, Locale, Digest string
	Attempts                                                     int
}
type session struct {
	AccessDigest, RefreshDigest, ClientID        string
	UsedRefresh                                  []string
	AccessExpires, RefreshExpires, RecentExpires time.Time
}
type user struct {
	Public   map[string]any
	Password *string
	Sessions map[string]session
}

func (s *Service) Register(router *gin.Engine) {
	a := s.App
	public := router.Group("/api/v1")
	public.GET("/system/legal", s.legal)
	public.POST("/auth/challenges", a.Handle("createLoginChallenge", 202, nil, s.createChallenge))
	public.POST("/auth/sessions", a.Handle("createSession", 200, nil, s.login))
	public.POST("/auth/sessions/refresh", a.Handle("refreshSession", 200, nil, s.refresh))
	public.POST("/auth/password-reset", a.Handle("resetPassword", 204, nil, s.resetPassword))
	g := router.Group("/api/v1")
	g.Use(s.Authenticate())
	s.registerSocial(public, g)
	g.DELETE("/auth/sessions/current", a.Handle("", 204, nil, s.logout))
	g.GET("/me", a.Handle("", 200, nil, s.me))
	g.PATCH("/me", a.Handle("updateMe", 200, nil, s.updateMe))
	g.DELETE("/me", a.Handle("", 204, nil, s.deleteAccount))
	g.POST("/me/identifier-challenges", a.Handle("createIdentifierChangeChallenge", 202, nil, s.identifierChallenge))
	g.PUT("/me/identifiers", a.Handle("changeIdentifier", 200, nil, s.changeIdentifier))
	g.GET("/ranches/:ranchId/members", a.Handle("", 200, p.Maintain, ListMembers))
	g.POST("/ranches/:ranchId/members", a.Handle("inviteMember", 201, p.Maintain, s.invite))
	g.PATCH("/ranches/:ranchId/members/:memberId", a.Handle("changeMemberRole", 200, p.Maintain, s.changeRole))
	g.DELETE("/ranches/:ranchId/members/:memberId", a.Handle("", 204, p.Maintain, s.removeMember))
	g.GET("/me/ranch-invitations", a.Handle("", 200, nil, s.invitations))
	g.POST("/me/ranch-invitations/accept-code", a.Handle("acceptInvitationByCode", 200, nil, s.acceptByCode))
	g.POST("/me/ranch-invitations/:invitationId/accept", a.Handle("", 200, nil, s.accept))
}
func (s *Service) Authenticate() gin.HandlerFunc {
	return func(c *gin.Context) {
		value := c.GetHeader("Authorization")
		parts := strings.Split(strings.TrimPrefix(value, "Bearer "), ".")
		if !strings.HasPrefix(value, "Bearer ") || len(parts) != 3 || !p.ValidUUID(parts[0]) || !p.ValidUUID(parts[1]) || s.App.DB == nil {
			p.Fail(c, p.Unauthorized())
			return
		}
		var data []byte
		err := s.App.DB.QueryRow(c.Request.Context(), "SELECT auth_sessions FROM users WHERE id=$1 AND deleted_at IS NULL", parts[0]).Scan(&data)
		states := map[string]session{}
		if err != nil || json.Unmarshal(data, &states) != nil {
			p.Fail(c, p.Unauthorized())
			return
		}
		state, ok := states[parts[1]]
		if !ok || !state.AccessExpires.After(s.App.Now()) || !hmac.Equal([]byte(state.AccessDigest), []byte(p.Digest(strings.TrimPrefix(value, "Bearer ")))) {
			p.Fail(c, p.Unauthorized())
			return
		}
		c.Set("identity", p.Identity{UserID: parts[0], SessionID: parts[1]})
		c.Next()
	}
}
func loadUser(r *p.Request, id string, lock bool) (user, error) {
	suffix := ""
	if lock {
		suffix = " FOR UPDATE"
	}
	var public, auth []byte
	u := user{}
	err := r.DB.QueryRow(r.Context(), `SELECT jsonb_build_object('id',id,'email',email,'phone_e164',phone_e164,'display_name',display_name,'locale',locale,'active_ranch_id',active_ranch_id),password_hash,auth_sessions FROM users WHERE id=$1 AND deleted_at IS NULL`+suffix, id).Scan(&public, &u.Password, &auth)
	if err != nil {
		return u, err
	}
	if err = json.Unmarshal(public, &u.Public); err != nil {
		return u, err
	}
	if err = json.Unmarshal(auth, &u.Sessions); err != nil {
		return u, err
	}
	return u, nil
}
func saveSessions(r *p.Request, id string, states map[string]session) error {
	_, err := r.DB.Exec(r.Context(), "UPDATE users SET auth_sessions=$2::jsonb WHERE id=$1 AND deleted_at IS NULL", id, p.JSON(states))
	return err
}
func identifier(b map[string]any) (string, string) {
	i := b["identifier"].(map[string]any)
	kind := p.S(i, "kind")
	v := p.S(i, "value")
	if kind == "email" {
		v = strings.ToLower(v)
	}
	return kind, v
}
func lookup(r *p.Request, kind, value string) (string, error) {
	var id string
	col := "email"
	if kind == "phone" {
		col = "phone_e164"
	}
	err := r.DB.QueryRow(r.Context(), "SELECT id FROM users WHERE "+col+"=$1 AND deleted_at IS NULL", value).Scan(&id)
	return id, err
}
func (s *Service) codeDigest(id, code string) string {
	h := hmac.New(sha256.New, s.App.SigningKey)
	_, _ = h.Write([]byte(id + ":" + code))
	return hex.EncodeToString(h.Sum(nil))
}
func (s *Service) issueChallenge(r *p.Request, kind, value, purpose, uid, locale string) (any, error) {
	for _, v := range []struct {
		k string
		n int
		d time.Duration
	}{{"ip:" + r.C.ClientIP(), 30, time.Minute}, {"device:" + r.C.GetHeader("X-Client-ID"), 60, time.Minute}} {
		if err := s.State.Rate(v.k, v.n, v.d); err != nil {
			r.C.Header("Retry-After", "60")
			return nil, err
		}
	}
	if s.Sender == nil {
		return nil, apierror.New(503, "CHALLENGE_DELIVERY_UNAVAILABLE", "验证码发送器未配置。")
	}
	n, err := rand.Int(rand.Reader, big.NewInt(1000000))
	if err != nil {
		return nil, err
	}
	code := n.String()
	code = strings.Repeat("0", 6-len(code)) + code
	id := p.ID()
	expiry := s.App.Now().Add(5 * time.Minute)
	state := challenge{Identifier: value, Kind: kind, Purpose: purpose, UserID: uid, Locale: locale, Digest: s.codeDigest(id, code)}
	if purpose == "reset_password" || purpose == "manage_identity" {
		subject, err := lookup(r, kind, value)
		if err == nil {
			state.SubjectID = subject
		} else if !errors.Is(err, pgx.ErrNoRows) {
			return nil, err
		}
	}
	if purpose == "change_identifier" {
		u, err := loadUser(r, uid, false)
		if err != nil {
			return nil, err
		}
		recent := u.Sessions[r.Identity.SessionID].RecentExpires
		if recent.Before(expiry) {
			expiry = recent
		}
	}
	lock := "delivery:" + p.Digest(value)
	if err := s.State.Update(lock, func(old *p.Entry) (*p.Entry, error) {
		if old != nil {
			return old, apierror.New(429, "RATE_LIMITED", "请稍后重试。")
		}
		return &p.Entry{Value: id, Expires: s.App.Now().Add(time.Minute)}, nil
	}); err != nil {
		r.C.Header("Retry-After", "60")
		return nil, err
	}
	release := func() {
		_ = s.State.Update(lock, func(e *p.Entry) (*p.Entry, error) {
			if e != nil && e.Value == id {
				return nil, nil
			}
			return e, nil
		})
	}
	if err := s.State.Update("challenge:"+id, func(*p.Entry) (*p.Entry, error) { return &p.Entry{Value: state, Expires: expiry}, nil }); err != nil {
		release()
		return nil, err
	}
	if err := s.Sender.SendCode(r.Context(), kind, value, code, locale, purpose); err != nil {
		release()
		_ = s.State.Update("challenge:"+id, func(*p.Entry) (*p.Entry, error) { return nil, nil })
		return nil, apierror.New(503, "CHALLENGE_DELIVERY_UNAVAILABLE", "暂时无法发送验证码。")
	}
	expiresIn := int64(expiry.Sub(s.App.Now()).Seconds())
	if expiresIn < 1 {
		expiresIn = 1
	}
	return gin.H{"challenge_id": id, "expires_in": expiresIn, "retry_after": 60}, nil
}
func (s *Service) consume(id, code, purpose, uid string) (challenge, error) {
	return s.checkCode(id, code, purpose, uid, true)
}
func (s *Service) checkCode(id, code, purpose, uid string, consume bool) (challenge, error) {
	var result challenge
	err := s.State.Update("challenge:"+id, func(old *p.Entry) (*p.Entry, error) {
		if old == nil {
			return nil, p.Unauthorized()
		}
		v := old.Value.(challenge)
		if v.Purpose != purpose || v.UserID != uid {
			return old, p.Unauthorized()
		}
		v.Attempts++
		if !hmac.Equal([]byte(v.Digest), []byte(s.codeDigest(id, code))) {
			if v.Attempts >= 5 {
				return nil, p.Unauthorized()
			}
			return &p.Entry{Value: v, Expires: old.Expires}, p.Unauthorized()
		}
		result = v
		if !consume {
			return old, nil
		}
		return nil, nil
	})
	return result, err
}
func (s *Service) createChallenge(r *p.Request) (any, error) {
	kind, value := identifier(r.Body)
	return s.issueChallenge(r, kind, value, p.S(r.Body, "purpose"), "", p.S(r.Body, "locale"))
}
func acceptLegal(r *p.Request, uid string) error {
	var version, accepted string
	if err := r.DB.QueryRow(r.Context(), "SELECT COALESCE((SELECT version FROM legal_documents WHERE locale='en-AU' AND is_active),$1),COALESCE(accepted_legal_version,'') FROM users WHERE id=$2 AND deleted_at IS NULL FOR UPDATE", LegalVersion, uid).Scan(&version, &accepted); err != nil {
		return err
	}
	supplied := p.S(r.Body, "accepted_legal_version")
	if supplied == "" && accepted == version {
		return nil
	}
	if supplied != version {
		return apierror.New(400, "LEGAL_VERSION_REQUIRED", "请确认当前协议版本。")
	}
	_, err := r.DB.Exec(r.Context(), "UPDATE users SET accepted_legal_version=$1 WHERE id=$2", version, uid)
	return err
}
func (s *Service) login(r *p.Request) (any, error) {
	if err := s.State.Rate("login:"+r.C.ClientIP(), 60, time.Minute); err != nil {
		return nil, err
	}
	var uid string
	method := p.S(r.Body, "method")
	link, linking := r.Body["link_identity"].(map[string]any)
	if linking && method == "register" {
		return nil, p.Validation()
	}
	if method == "register" {
		var current string
		if err := r.DB.QueryRow(r.Context(), "SELECT COALESCE((SELECT version FROM legal_documents WHERE locale='en-AU' AND is_active),$1)", LegalVersion).Scan(&current); err != nil {
			return nil, err
		}
		if p.S(r.Body, "accepted_legal_version") != current {
			return nil, apierror.New(400, "LEGAL_VERSION_REQUIRED", "请确认当前协议版本。")
		}
	}
	if method != "password" {
		id, code := p.S(r.Body, "challenge_id"), p.S(r.Body, "code")
		ch, err := s.checkCode(id, code, "login", "", false)
		if err != nil {
			return nil, err
		}
		col := "email"
		if ch.Kind == "phone" {
			col = "phone_e164"
		}
		uid, err = lookup(r, ch.Kind, ch.Identifier)
		if errors.Is(err, pgx.ErrNoRows) {
			if linking || r.Body["sign_in_only"] == true {
				return nil, p.Conflict("REGISTRATION_REQUIRED")
			}
			var hash *string
			if method == "register" {
				b, err := bcrypt.GenerateFromPassword(passwordInput(p.S(r.Body, "password")), 12)
				if err != nil {
					return nil, err
				}
				v := "$moxton-sha256$" + string(b)
				hash = &v
			}
			err = r.DB.QueryRow(r.Context(), "INSERT INTO users ("+col+",locale,password_hash) VALUES ($1,$2,$3) ON CONFLICT DO NOTHING RETURNING id", ch.Identifier, ch.Locale, hash).Scan(&uid)
			if errors.Is(err, pgx.ErrNoRows) {
				return nil, p.Conflict("ACCOUNT_EXISTS")
			}
			if err == nil {
				err = s.onboard(r, uid, ch.Kind, ch.Identifier, ch.Locale)
			}
		} else if err == nil && method == "register" {
			return nil, p.Conflict("ACCOUNT_EXISTS")
		}
		if err != nil {
			return nil, err
		}
		if err = acceptLegal(r, uid); err != nil {
			return nil, err
		}
		if _, err = s.consume(id, code, "login", ""); err != nil {
			return nil, err
		}

	} else {
		kind, value := identifier(r.Body)
		var err error
		uid, err = lookup(r, kind, value)
		if err != nil {
			_ = bcrypt.CompareHashAndPassword([]byte(dummyHash), passwordInput(p.S(r.Body, "password")))
			return nil, p.Unauthorized()
		}
		u, err := loadUser(r, uid, true)
		if err != nil {
			return nil, p.Unauthorized()
		}
		hash := "$moxton-sha256$" + dummyHash
		if u.Password != nil {
			hash = *u.Password
		}
		passwordErr := comparePassword(hash, p.S(r.Body, "password"))
		if u.Password == nil || passwordErr != nil {
			return nil, p.Unauthorized()
		}
		if err = acceptLegal(r, uid); err != nil {
			return nil, err
		}
	}
	if linking {
		if _, err := s.attach(r, uid, link); err != nil {
			return nil, err
		}
	}
	return s.newSession(r, uid)
}
func (s *Service) newSession(r *p.Request, uid string) (any, error) {
	u, err := loadUser(r, uid, true)
	if err != nil {
		return nil, err
	}
	now := s.App.Now()
	clientID := p.S(r.Body, "client_id")
	for id, state := range u.Sessions {
		if !state.RefreshExpires.After(now) || (clientID != "" && state.ClientID == clientID) {
			delete(u.Sessions, id)
		}
	}
	const maxSessions = 20
	if len(u.Sessions) >= maxSessions {
		// 为本次登录留一个位置，历史数据超限时一次清理到位。
		ids := slices.SortedFunc(maps.Keys(u.Sessions), func(a, b string) int {
			if order := u.Sessions[a].RefreshExpires.Compare(u.Sessions[b].RefreshExpires); order != 0 {
				return order
			}
			return strings.Compare(a, b)
		})
		for _, id := range ids[:len(ids)-maxSessions+1] {
			delete(u.Sessions, id)
		}
	}
	sid := p.ID()
	state := session{ClientID: clientID, RecentExpires: now.Add(5 * time.Minute)}
	return s.rotate(r, uid, sid, state, u)
}

const dummyHash = "$2a$12$RbP2Ld0AM9V5IGU16RnGsOUPRQ3N5z2qkbjsaM1fv38uJQqPQZgsK"

func (s *Service) rotate(r *p.Request, uid, sid string, state session, u user) (any, error) {
	access := uid + "." + sid + "." + p.Secret()
	// 新令牌携带与用户和会话绑定的 MAC。只保留旧版摘要即可检测任意历史重放。
	prefix := uid + "." + sid + "." + p.Secret()
	refresh := prefix + "~" + s.codeDigest("refresh", prefix)
	days := s.RefreshDays
	if days == 0 {
		days = 90
	}
	state.RefreshExpires = s.App.Now().Add(time.Duration(days) * 24 * time.Hour)
	state.AccessDigest = p.Digest(access)
	state.RefreshDigest = p.Digest(refresh)
	state.AccessExpires = s.App.Now().Add(15 * time.Minute)
	u.Sessions[sid] = state
	if err := saveSessions(r, uid, u.Sessions); err != nil {
		return nil, err
	}
	var recent, expiry any
	if state.RecentExpires.After(s.App.Now()) {
		recent = s.recent(uid, sid, state.RecentExpires)
		expiry = state.RecentExpires.UTC()
	}
	return gin.H{"access_token": access, "refresh_token": refresh, "expires_in": 900, "recent_login_token": recent, "recent_login_expires_at": expiry, "user": u.Public}, nil
}
func (s *Service) recent(uid, sid string, expires time.Time) string {
	return s.App.Sign(gin.H{"kind": "recent", "user": uid, "session": sid, "expires": expires.UTC().Format(time.RFC3339Nano)})
}
func (s *Service) requireRecent(r *p.Request, u user, token string) error {
	state, ok := u.Sessions[r.Identity.SessionID]
	if !ok || !state.RecentExpires.After(s.App.Now()) || !hmac.Equal([]byte(token), []byte(s.recent(r.Identity.UserID, r.Identity.SessionID, state.RecentExpires))) {
		return apierror.New(401, "RECENT_LOGIN_REQUIRED", "请重新登录后执行此操作。")
	}
	return nil
}
func (s *Service) refresh(r *p.Request) (any, error) {
	token := p.S(r.Body, "refresh_token")
	parts := strings.Split(token, ".")
	if len(parts) != 3 || !p.ValidUUID(parts[0]) || !p.ValidUUID(parts[1]) {
		return nil, p.Unauthorized()
	}
	u, err := loadUser(r, parts[0], true)
	if err != nil {
		return nil, p.Unauthorized()
	}
	state, ok := u.Sessions[parts[1]]
	if !ok || !state.RefreshExpires.After(s.App.Now()) {
		return nil, p.Unauthorized()
	}
	digest := p.Digest(token)
	if !hmac.Equal([]byte(state.RefreshDigest), []byte(digest)) {
		prefix, mac, signed := strings.Cut(token, "~")
		replay := signed && hmac.Equal([]byte(mac), []byte(s.codeDigest("refresh", prefix)))
		for _, used := range state.UsedRefresh {
			if hmac.Equal([]byte(used), []byte(digest)) {
				replay = true
				break
			}
		}
		if replay {
			delete(u.Sessions, parts[1])
			if err := saveSessions(r, parts[0], u.Sessions); err != nil {
				return nil, err
			}
			r.CommitOnError = true
		}
		return nil, p.Unauthorized()
	}
	if !strings.Contains(token, "~") {
		state.UsedRefresh = append(state.UsedRefresh, digest)
	}
	return s.rotate(r, parts[0], parts[1], state, u)
}
func (s *Service) resetPassword(r *p.Request) (any, error) {
	ch, err := s.consume(p.S(r.Body, "challenge_id"), p.S(r.Body, "code"), "reset_password", "")
	if err != nil {
		return nil, err
	}
	if ch.SubjectID == "" {
		return nil, p.Unauthorized()
	}
	u, err := loadUser(r, ch.SubjectID, true)
	col := "email"
	if ch.Kind == "phone" {
		col = "phone_e164"
	}
	if err != nil || u.Public[col] != ch.Identifier {
		return nil, p.Unauthorized()
	}
	uid := ch.SubjectID
	hash, err := bcrypt.GenerateFromPassword(passwordInput(p.S(r.Body, "new_password")), 12)
	if err != nil {
		return nil, err
	}
	_, err = r.DB.Exec(r.Context(), "UPDATE users SET password_hash=$2,auth_sessions='{}'::jsonb WHERE id=$1", uid, "$moxton-sha256$"+string(hash))
	return nil, err
}

// 固定长度预散列避免 bcrypt 的 72 字节限制截断契约允许的 128 字符密码。
func passwordInput(password string) []byte {
	sum := sha256.Sum256([]byte(password))
	return []byte(base64.RawStdEncoding.EncodeToString(sum[:]))
}
func comparePassword(hash, password string) error {
	if strings.HasPrefix(hash, "$moxton-sha256$") {
		return bcrypt.CompareHashAndPassword([]byte(strings.TrimPrefix(hash, "$moxton-sha256$")), passwordInput(password))
	}
	return bcrypt.CompareHashAndPassword([]byte(hash), []byte(password))
}
func (s *Service) logout(r *p.Request) (any, error) {
	u, err := loadUser(r, r.Identity.UserID, true)
	if err != nil {
		return nil, err
	}
	delete(u.Sessions, r.Identity.SessionID)
	return nil, saveSessions(r, r.Identity.UserID, u.Sessions)
}
func (s *Service) me(r *p.Request) (any, error) {
	u, err := loadUser(r, r.Identity.UserID, false)
	return u.Public, err
}
func (s *Service) updateMe(r *p.Request) (any, error) {
	u, err := loadUser(r, r.Identity.UserID, true)
	if err != nil {
		return nil, err
	}
	for k, v := range r.Body {
		u.Public[k] = v
	}
	if v, ok := r.Body["active_ranch_id"]; ok && v != nil {
		if _, err := p.Require(r.Context(), r.DB, r.Identity.UserID, v.(string), p.Read); err != nil {
			return nil, err
		}
	}
	_, err = r.DB.Exec(r.Context(), "UPDATE users SET display_name=$2,locale=$3,active_ranch_id=$4 WHERE id=$1", r.Identity.UserID, u.Public["display_name"], u.Public["locale"], u.Public["active_ranch_id"])
	return u.Public, err
}
func (s *Service) deleteAccount(r *p.Request) (any, error) {
	u, err := loadUser(r, r.Identity.UserID, true)
	if err != nil {
		return nil, err
	}
	if err := s.requireRecent(r, u, r.C.GetHeader("X-Recent-Login-Token")); err != nil {
		return nil, err
	}
	var owned bool
	if err := r.DB.QueryRow(r.Context(), "SELECT EXISTS(SELECT 1 FROM ranch_members WHERE user_id=$1 AND role='owner')", r.Identity.UserID).Scan(&owned); err != nil {
		return nil, err
	}
	if owned {
		return nil, p.Conflict("ACCOUNT_OWNS_RANCHES")
	}
	if _, err := r.DB.Exec(r.Context(), "DELETE FROM user_identities WHERE user_id=$1", r.Identity.UserID); err != nil {
		return nil, err
	}
	if _, err := r.DB.Exec(r.Context(), "DELETE FROM ranch_members WHERE user_id=$1", r.Identity.UserID); err != nil {
		return nil, err
	}
	_, err = r.DB.Exec(r.Context(), "UPDATE users SET email=$2,phone_e164=NULL,display_name='',active_ranch_id=NULL,password_hash=NULL,auth_sessions='{}'::jsonb,deleted_at=clock_timestamp() WHERE id=$1", r.Identity.UserID, "deleted-"+r.Identity.UserID+"@anonymized.invalid")
	return nil, err
}
func (s *Service) identifierChallenge(r *p.Request) (any, error) {
	u, err := loadUser(r, r.Identity.UserID, true)
	if err != nil {
		return nil, err
	}
	if err := s.requireRecent(r, u, p.S(r.Body, "recent_login_token")); err != nil {
		return nil, err
	}
	kind, value := identifier(r.Body)
	if _, err := lookup(r, kind, value); err == nil {
		return nil, p.Conflict("IDENTIFIER_CONFLICT")
	} else if !errors.Is(err, pgx.ErrNoRows) {
		return nil, err
	}
	return s.issueChallenge(r, kind, value, "change_identifier", r.Identity.UserID, p.S(u.Public, "locale"))
}
func (s *Service) changeIdentifier(r *p.Request) (any, error) {
	ch, err := s.consume(p.S(r.Body, "challenge_id"), p.S(r.Body, "code"), "change_identifier", r.Identity.UserID)
	if err != nil {
		return nil, err
	}
	u, err := loadUser(r, r.Identity.UserID, true)
	if err != nil {
		return nil, err
	}
	col := "email"
	if ch.Kind == "phone" {
		col = "phone_e164"
	}
	current := u.Sessions[r.Identity.SessionID]
	u.Sessions = map[string]session{r.Identity.SessionID: current}
	if _, err := r.DB.Exec(r.Context(), "UPDATE users SET "+col+"=$2,auth_sessions=$3::jsonb WHERE id=$1", r.Identity.UserID, ch.Identifier, p.JSON(u.Sessions)); err != nil {
		return nil, err
	}
	u.Public[col] = ch.Identifier
	return u.Public, nil
}
func (s *Service) legal(c *gin.Context) {
	locale := c.DefaultQuery("locale", "en-AU")
	if locale != "zh-CN" && locale != "en-AU" {
		p.Fail(c, p.Validation())
		return
	}
	if s.App.DB != nil {
		doc, err := p.One(c.Request.Context(), s.App.DB, `SELECT jsonb_build_object('version',version,'terms_markdown',terms_markdown,'privacy_markdown',privacy_markdown) FROM legal_documents WHERE locale=$1 AND is_active`, locale)
		if err == nil {
			c.JSON(http.StatusOK, doc)
			return
		}
		if !errors.Is(err, pgx.ErrNoRows) {
			p.Fail(c, err)
			return
		}
	}
	privacy := "Moxton Ranch stores account details, ranch membership and measurement history to provide this service. Photos are stored privately and shared through expiring links. Account closure removes identifying account details while ranch measurement history is retained. Contact your ranch owner to resolve ownership before closing an account."
	terms := "Use Moxton Ranch only with authorized ranch and device access. You are responsible for the accuracy of imported data and for keeping login credentials secure. Measurements retain the device's original values. Offline delivery to a phone does not mean cloud backup; check synchronization status before clearing local data."
	if locale == "zh-CN" {
		privacy = "Moxton Ranch 为提供服务保存账号信息、牧场成员关系和检测历史。图片存于私有对象存储，通过短时链接访问。注销账号时去除个人身份标识，牧场检测历史予以保留。注销前须处理本人拥有的牧场。"
		terms = "请仅在取得授权的牧场及设备上使用 Moxton Ranch。使用者应确保导入数据准确并保护登录凭据。检测保留设备原始数值；已传手机不代表已备份云端，清理本机数据前应确认同步状态。"
	}
	c.JSON(http.StatusOK, gin.H{"version": LegalVersion, "privacy_markdown": privacy, "terms_markdown": terms})
}
