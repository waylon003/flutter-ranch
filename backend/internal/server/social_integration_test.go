package server

import (
	"context"
	"crypto"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/pem"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"moxton-ranch/backend/internal/auth_system"
	p "moxton-ranch/backend/internal/platform"
)

type providerFixture struct {
	key     *rsa.PrivateKey
	claims  gin.H
	invalid bool
}

func (f *providerFixture) RoundTrip(r *http.Request) (*http.Response, error) {
	encode := base64.RawURLEncoding.EncodeToString
	out := gin.H{"keys": []gin.H{{"kty": "RSA", "alg": "RS256", "kid": "test", "use": "sig", "n": encode(f.key.N.Bytes()), "e": "AQAB"}}}
	if r.Method == "POST" {
		input := encode(p.JSON(gin.H{"alg": "RS256", "kid": "test"})) + "." + encode(p.JSON(f.claims))
		digest := sha256.Sum256([]byte(input))
		sig, err := rsa.SignPKCS1v15(rand.Reader, f.key, crypto.SHA256, digest[:])
		if err != nil {
			return nil, err
		}
		if f.invalid {
			sig[0] ^= 1
		}
		out = gin.H{"id_token": input + "." + encode(sig)}
	}
	return &http.Response{StatusCode: 200, Header: http.Header{"Content-Type": {"application/json"}}, Body: io.NopCloser(strings.NewReader(string(p.JSON(out))))}, nil
}
func TestPairedOIDCFlows(t *testing.T) {
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	f := &providerFixture{key: key}
	googleOnlyEnv := map[string]string{
		"GOOGLE_CLIENT_ID":     "google",
		"GOOGLE_CLIENT_SECRET": "test",
		"SOCIAL_API_ORIGIN":    "https://api.example.test",
		"SOCIAL_WEB_ORIGIN":    "https://web.example.test",
	}
	googleOnlyCfg, err := auth_system.ConfigureSocial(func(k string) string { return googleOnlyEnv[k] }, f)
	if err != nil || googleOnlyCfg == nil {
		t.Fatalf("google-only social config should succeed: %v", err)
	}
	hGoogle := configuredHarness(t, func(o *Options) { o.Social = googleOnlyCfg })
	googleStatus := hGoogle.call("GET", "/auth/social", "", nil, 200)
	if googleStatus["enabled"] != true || len(googleStatus["providers"].([]any)) != 1 || googleStatus["providers"].([]any)[0] != "google" {
		t.Fatalf("expected google-only status, got %v", googleStatus)
	}
	hGoogle.call("POST", "/auth/social/start", "", gin.H{"provider": "google", "platform": "web"}, 200)
	hGoogle.call("POST", "/auth/social/start", "", gin.H{"provider": "apple", "platform": "web"}, 503)

	env := map[string]string{"GOOGLE_CLIENT_ID": "google", "GOOGLE_CLIENT_SECRET": "test", "APPLE_CLIENT_ID": "apple", "SOCIAL_API_ORIGIN": "https://api.example.test", "SOCIAL_WEB_ORIGIN": "https://web.example.test"}
	get := func(k string) string { return env[k] }
	if cfg, err := auth_system.ConfigureSocial(get, f); err == nil || cfg != nil {
		t.Fatal("a partially configured provider must fail clearly")
	}
	env["APPLE_CLIENT_SECRET"] = "test"
	appleKey, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	keyDER, err := x509.MarshalPKCS8PrivateKey(appleKey)
	if err != nil {
		t.Fatal(err)
	}
	keyPath := filepath.Join(t.TempDir(), "apple.p8")
	if err = os.WriteFile(keyPath, pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: keyDER}), 0600); err != nil {
		t.Fatal(err)
	}
	env["APPLE_TEAM_ID"] = "TEAM123456"
	env["APPLE_KEY_ID"] = "KEY1234567"
	env["APPLE_PRIVATE_KEY_PATH"] = keyPath
	cfg, err := auth_system.ConfigureSocial(get, f)
	if err != nil {
		t.Fatal(err)
	}
	h := configuredHarness(t, func(o *Options) { o.Social = cfg })
	status := h.call("GET", "/auth/social", "", nil, 200)
	if status["enabled"] != true || len(status["providers"].([]any)) != 2 {
		t.Fatalf("expected both providers enabled, got %v", status)
	}
	issue := func(provider, subject, email, platform, bad string) gin.H {
		t.Helper()
		start := h.call("POST", "/auth/social/start", "", gin.H{"provider": provider, "platform": platform}, 200)
		target, _ := url.Parse(p.S(start, "url"))
		q := target.Query()
		f.claims = gin.H{"iss": "https://accounts.google.com", "sub": subject, "aud": provider, "nonce": q.Get("nonce"), "exp": time.Now().Add(time.Hour).Unix(), "iat": time.Now().Unix()}
		if email != "" {
			f.claims["email"] = email
			f.claims["email_verified"] = "true"
		}
		values := url.Values{"state": {q.Get("state")}, "code": {"test"}}
		if provider == "apple" {
			f.claims["iss"] = "https://appleid.apple.com"
			if email != "" {
				values.Set("user", string(p.JSON(gin.H{"name": gin.H{"firstName": "Pat", "lastName": "Example"}})))
			}
		}
		f.invalid = bad == "signature"
		if bad == "exp" {
			f.claims[bad] = 1
		} else if bad != "" {
			f.claims[bad] = "wrong"
		}
		callback := func() *httptest.ResponseRecorder {
			req := httptest.NewRequest("GET", q.Get("redirect_uri")+"?"+values.Encode(), nil)
			if provider == "apple" {
				req = httptest.NewRequest("POST", q.Get("redirect_uri"), strings.NewReader(values.Encode()))
				req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
			}
			res := httptest.NewRecorder()
			h.router.ServeHTTP(res, req)
			return res
		}
		w := callback()
		if w.Code != 303 || callback().Code != 401 {
			t.Fatal("invalid callback or replay allowed", w.Code)
		}
		uri, err := url.Parse(w.Header().Get("Location"))
		if err != nil || platform == "app" && uri.Scheme != "com.moxton.ranch.auth" || platform == "web" && uri.Host != "web.example.test" {
			t.Fatal("callback destination")
		}
		params, _ := url.ParseQuery(uri.Fragment)
		if bad != "" {
			if params.Get("ticket") != "" || params.Get("error") == "" {
				t.Fatal("accepted invalid token", bad)
			}
			return nil
		}
		if params.Get("ticket") == "" {
			t.Fatal("no ticket", provider)
		}
		return gin.H{"ticket": params.Get("ticket"), "proof": start["proof"]}
	}
	const email = "pat@privaterelay.appleid.com"
	for _, bad := range []string{"iss", "aud", "nonce", "exp", "signature"} {
		issue("google", "sub", email, "app", bad)
	}
	login := func(ticket gin.H, action string, status int) map[string]any {
		t.Helper()
		return h.call("POST", "/auth/social/sessions", "", gin.H{"action": action, "client_id": p.ID(), "identity": ticket, "locale": "en-AU", "accepted_legal_version": "2026-12-10"}, status)
	}
	apple := issue("apple", "a", email, "app", "")
	login(gin.H{"ticket": apple["ticket"], "proof": p.Secret()}, "login", 401)
	withoutConsent := h.call("POST", "/auth/social/sessions", "", gin.H{"action": "login", "client_id": p.ID(), "identity": apple, "locale": "en-AU"}, 400)
	if withoutConsent["code"] != "LEGAL_VERSION_REQUIRED" {
		t.Fatalf("首次社交建号须遵循协议确认: %v", withoutConsent)
	}
	var pendingUsers, pendingIdentities int
	if err := h.pool.QueryRow(context.Background(), "SELECT count(*) FROM users WHERE email=$1 AND deleted_at IS NULL", email).Scan(&pendingUsers); err != nil {
		t.Fatal(err)
	}
	if err := h.pool.QueryRow(context.Background(), "SELECT count(*) FROM user_identities WHERE provider='apple' AND provider_subject='a'").Scan(&pendingIdentities); err != nil {
		t.Fatal(err)
	}
	if pendingUsers != 0 || pendingIdentities != 0 {
		t.Fatalf("协议未确认时不得留下账号或身份: users=%d identities=%d", pendingUsers, pendingIdentities)
	}
	created := login(apple, "login", 200)
	login(apple, "login", 401)
	user := created["user"].(map[string]any)
	if user["email"] != email || user["display_name"] != "Pat Example" {
		t.Fatal("first Apple response not saved")
	}
	uid := p.S(user, "id")
	access := p.S(created, "access_token")
	ranch := p.S(user, "active_ranch_id")
	if ranch == "" {
		t.Fatal("首次社交注册未选中默认牧场")
	}
	if len(h.array("/ranches", access, "RanchMembership")) != 1 {
		t.Fatal("首次社交注册应只创建一个默认牧场")
	}
	if noEmail := login(issue("google", "no-verified-email", "", "web", ""), "login", 409); noEmail["code"] != "VERIFIED_EMAIL_REQUIRED" {
		t.Fatalf("无已验证邮箱不可自动创建账号: %v", noEmail)
	}
	const invitedEmail = "invited-social@example.test"
	invite := h.call("POST", root(ranch)+"/members", access, gin.H{
		"identifier": gin.H{"kind": "email", "value": invitedEmail}, "role": "viewer",
	}, 201)
	invited := login(issue("google", "invited-social", invitedEmail, "web", ""), "login", 200)
	invitedToken := p.S(invited, "access_token")
	pending := h.array("/me/ranch-invitations", invitedToken, "Invitation")
	if len(pending) != 1 || pending[0].(map[string]any)["id"] != invite["id"] {
		t.Fatal("首次社交登录应按已验证邮箱回绑邀请并等待确认")
	}
	h.call("POST", "/me/ranch-invitations/accept-code", invitedToken, gin.H{"invitation_code": invite["invitation_code"]}, 200)
	compat := login(issue("google", "legacy-create-action", "legacy@example.test", "web", ""), "create", 200)
	if p.S(compat["user"].(map[string]any), "active_ranch_id") == "" {
		t.Fatal("旧 create action 仍应走自动创建及默认牧场初始化")
	}
	web := login(issue("apple", "a", "", "web", ""), "login", 200)
	memberships := h.array("/ranches", p.S(web, "access_token"), "RanchMembership")
	if len(memberships) != 1 || memberships[0].(map[string]any)["ranch"].(map[string]any)["id"] != ranch {
		t.Fatal("different ranch on web")
	}
	duplicate := issue("google", "g", email, "web", "")
	if login(duplicate, "login", 409)["code"] != "ACCOUNT_EXISTS" {
		t.Fatal("已存在邮箱应提示验证原账号后绑定")
	}
	if login(duplicate, "create", 409)["code"] != "ACCOUNT_EXISTS" {
		t.Fatal("兼容旧 action 也不得自动合并邮箱冲突")
	}
	var collisionCount int
	if err := h.pool.QueryRow(context.Background(), "SELECT count(*) FROM users WHERE email=$1 AND deleted_at IS NULL", email).Scan(&collisionCount); err != nil || collisionCount != 1 {
		t.Fatalf("邮箱冲突不能额外建号: count=%d err=%v", collisionCount, err)
	}
	list := func() []any { return h.array("/me/identities", access, "LinkedIdentity") }
	proof := func() gin.H {
		h.clock.Add(int64(61 * time.Second))
		ch := h.challenge(email, "manage_identity")
		return gin.H{"challenge_id": ch["challenge_id"], "code": h.sender.code(email)}
	}
	first := list()[0].(map[string]any)
	path := "/me/identities/" + p.S(first, "id") + "/unlink"
	check := proof()
	wrong := "000000"
	if check["code"] == wrong {
		wrong = "111111"
	}
	h.call("POST", path, access, gin.H{"challenge_id": check["challenge_id"], "code": wrong}, 422)
	h.call("GET", "/me", access, nil, 200)
	if first["can_unlink"] != false || h.call("POST", path, access, check, 409)["code"] != "LAST_LOGIN_METHOD" {
		t.Fatal("last method could be removed")
	}
	h.clock.Add(int64(61 * time.Second))
	ch := h.challenge(email, "login")
	body := gin.H{"method": "code", "client_id": p.ID(), "challenge_id": ch["challenge_id"], "code": h.sender.code(email), "link_identity": duplicate}
	h.call("POST", "/auth/sessions", "", body, 200)
	if len(list()) != 2 {
		t.Fatal("missing explicit link")
	}
	google := login(issue("google", "g", "new@example.test", "app", ""), "login", 200)
	if google["user"].(map[string]any)["id"] != uid {
		t.Fatal("subject changed owners")
	}
	h.call("POST", path, access, proof(), 200)
	h.call("GET", "/me", p.S(google, "access_token"), nil, 401)
	h.call("POST", "/me/identities/link", access, gin.H{"identity": issue("apple", "a", "", "web", ""), "verification": proof()}, 200)
	if len(list()) != 2 {
		t.Fatal("verified account link was not persisted")
	}
}
