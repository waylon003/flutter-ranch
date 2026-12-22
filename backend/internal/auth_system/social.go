package auth_system

import (
	"context"
	"crypto/ecdsa"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"io"
	"net/http"
	"net/mail"
	"net/url"
	"os"
	"strings"
	"time"

	"github.com/coreos/go-oidc/v3/oidc"
	"github.com/gin-gonic/gin"
	"moxton-ranch/backend/internal/apierror"
	p "moxton-ranch/backend/internal/platform"
)

type provider struct {
	id, secret, authorize, token string
	verifier                     *oidc.IDTokenVerifier
	appleKey                     *ecdsa.PrivateKey
	appleTeam, appleKeyID        string
}
type Social struct {
	providers     map[string]provider
	callback, web string
	client        *http.Client
}
type flow struct{ Provider, Nonce, Destination, Proof string }
type socialIdentity struct{ Provider, Subject, Name, Email, Proof string }

func ConfigureSocial(env func(string) string, transport http.RoundTripper) (*Social, error) {
	config := &Social{providers: map[string]provider{}, client: &http.Client{Transport: transport, Timeout: 10 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}}
	val := func(k string) string { return strings.TrimSpace(env(k)) }

	googleID, googleSecret := val("GOOGLE_CLIENT_ID"), val("GOOGLE_CLIENT_SECRET")
	googleCount := 0
	if googleID != "" {
		googleCount++
	}
	if googleSecret != "" {
		googleCount++
	}
	if googleCount == 1 {
		return nil, errors.New("Google sign-in configuration is incomplete")
	}
	hasGoogle := googleCount == 2

	appleID, appleTeam, appleKeyID := val("APPLE_CLIENT_ID"), val("APPLE_TEAM_ID"), val("APPLE_KEY_ID")
	privateKeyText, privateKeyPath := val("APPLE_PRIVATE_KEY"), val("APPLE_PRIVATE_KEY_PATH")
	appleCount := 0
	for _, v := range []string{appleID, appleTeam, appleKeyID} {
		if v != "" {
			appleCount++
		}
	}
	if privateKeyText != "" || privateKeyPath != "" {
		appleCount++
	}
	if appleCount > 0 && appleCount < 4 {
		return nil, errors.New("Apple sign-in configuration is incomplete")
	}
	hasApple := appleCount == 4

	if !hasGoogle && !hasApple {
		return nil, nil
	}

	for _, key := range []string{"SOCIAL_API_ORIGIN", "SOCIAL_WEB_ORIGIN"} {
		u, err := url.Parse(val(key))
		if err != nil || u.Scheme != "https" || u.Hostname() == "" || u.User != nil || u.String() != "https://"+u.Host {
			return nil, errors.New("invalid social origin")
		}
	}
	config.callback = val("SOCIAL_API_ORIGIN") + "/api/v1/auth/social/callback"
	config.web = val("SOCIAL_WEB_ORIGIN") + "/social-return.html"

	add := func(name, id, secret, issuer, authorize, token, keys string) {
		ctx := oidc.ClientContext(context.Background(), config.client)
		verifier := oidc.NewVerifier(issuer, oidc.NewRemoteKeySet(ctx, keys), &oidc.Config{ClientID: id, SupportedSigningAlgs: []string{"RS256"}})
		config.providers[name] = provider{id: id, secret: secret, authorize: authorize, token: token, verifier: verifier}
	}
	if hasGoogle {
		add("google", googleID, googleSecret, "https://accounts.google.com", "https://accounts.google.com/o/oauth2/v2/auth", "https://oauth2.googleapis.com/token", "https://www.googleapis.com/oauth2/v3/certs")
	}
	if hasApple {
		pemBytes := []byte(privateKeyText)
		if len(pemBytes) == 0 {
			var err error
			pemBytes, err = os.ReadFile(privateKeyPath)
			if err != nil {
				return nil, errors.New("could not read Apple private key")
			}
		}
		block, _ := pem.Decode(pemBytes)
		if block == nil {
			return nil, errors.New("invalid Apple private key")
		}
		parsedKey, err := x509.ParsePKCS8PrivateKey(block.Bytes)
		if err != nil {
			parsedKey, err = x509.ParseECPrivateKey(block.Bytes)
		}
		appleKey, ok := parsedKey.(*ecdsa.PrivateKey)
		if err != nil || !ok || appleKey.Curve.Params().Name != "P-256" {
			return nil, errors.New("Apple key must be an ES256 P-256 private key")
		}
		add("apple", appleID, "", "https://appleid.apple.com", "https://appleid.apple.com/auth/authorize", "https://appleid.apple.com/auth/token", "https://appleid.apple.com/auth/keys")
		apple := config.providers["apple"]
		apple.appleKey, apple.appleTeam, apple.appleKeyID = appleKey, appleTeam, appleKeyID
		config.providers["apple"] = apple
	}
	return config, nil
}

func (cfg *Social) EnabledProviders() []string {
	out := make([]string, 0, 2)
	if cfg == nil {
		return out
	}
	for _, name := range []string{"google", "apple"} {
		if _, ok := cfg.providers[name]; ok {
			out = append(out, name)
		}
	}
	return out
}

func (c provider) clientSecret() (string, error) {
	if c.appleKey == nil {
		return c.secret, nil
	}
	encode := base64.RawURLEncoding.EncodeToString
	header, err := json.Marshal(map[string]string{"alg": "ES256", "kid": c.appleKeyID})
	if err != nil {
		return "", err
	}
	now := time.Now().Unix()
	claims, err := json.Marshal(map[string]any{"iss": c.appleTeam, "iat": now, "exp": now + 86400, "aud": "https://appleid.apple.com", "sub": c.id})
	if err != nil {
		return "", err
	}
	message := encode(header) + "." + encode(claims)
	digest := sha256.Sum256([]byte(message))
	r, sigS, err := ecdsa.Sign(rand.Reader, c.appleKey, digest[:])
	if err != nil {
		return "", err
	}
	signature := make([]byte, 64)
	r.FillBytes(signature[:32])
	sigS.FillBytes(signature[32:])
	return message + "." + encode(signature), nil
}

func (s *Service) registerSocial(public, account *gin.RouterGroup) {
	public.GET("/auth/social", func(c *gin.Context) {
		c.Header("Cache-Control", "no-store")
		providers := s.Social.EnabledProviders()
		c.JSON(200, gin.H{"enabled": len(providers) > 0, "providers": providers})
	})
	public.POST("/auth/social/start", s.App.Handle("startSocial", 200, nil, s.startSocial))
	public.GET("/auth/social/callback", s.socialCallback)
	public.POST("/auth/social/callback", s.socialCallback)
	public.POST("/auth/social/sessions", s.App.Handle("socialSession", 200, nil, s.socialLogin))
	account.GET("/me/identities", s.App.Handle("", 200, nil, s.identities))
	account.POST("/me/identities/link", s.App.Handle("linkIdentity", 200, nil, s.link))
	account.POST("/me/identities/:identityId/unlink", s.App.Handle("unlinkIdentity", 200, nil, s.unlink))
}

func (s *Service) startSocial(r *p.Request) (any, error) {
	r.C.Header("Cache-Control", "no-store")
	if s.Social == nil {
		return nil, apierror.New(503, "SOCIAL_UNAVAILABLE", "尚未配置第三方登录。")
	}
	providerName := p.S(r.Body, "provider")
	cfg, ok := s.Social.providers[providerName]
	if !ok {
		return nil, apierror.New(503, "SOCIAL_UNAVAILABLE", "尚未配置该第三方登录。")
	}
	if err := s.State.Rate("social:"+r.C.ClientIP(), 30, time.Minute); err != nil {
		return nil, err
	}
	state, proof := p.Secret(), p.Secret()
	v := flow{providerName, p.Secret(), s.Social.web, p.Digest(proof)}
	if r.Body["platform"] == "app" {
		v.Destination = "com.moxton.ranch.auth://callback"
	}
	query := url.Values{"client_id": {cfg.id}, "response_type": {"code"}, "redirect_uri": {s.Social.callback}, "scope": {"openid email profile"}, "nonce": {v.Nonce}, "state": {state}}
	if v.Provider == "apple" {
		query.Set("scope", "name email")
		query.Set("response_mode", "form_post")
	}
	err := s.State.Update("oauth:"+p.Digest(state), func(*p.Entry) (*p.Entry, error) {
		return &p.Entry{Value: v, Expires: s.App.Now().Add(5 * time.Minute)}, nil
	})
	return gin.H{"url": cfg.authorize + "?" + query.Encode(), "proof": proof}, err
}

func (s *Service) socialCallback(c *gin.Context) {
	c.Header("Cache-Control", "no-store")
	c.Header("Referrer-Policy", "no-referrer")
	if s.Social == nil {
		p.Fail(c, p.NotFound())
		return
	}
	req := c.Request
	req.Body = http.MaxBytesReader(c.Writer, req.Body, 32<<10)
	if req.ParseForm() != nil {
		p.Fail(c, p.Validation())
		return
	}
	values, expected := req.URL.Query(), "google"
	if req.Method == "POST" {
		values, expected = req.PostForm, "apple"
	}
	var v flow
	err := s.State.Update("oauth:"+p.Digest(values.Get("state")), func(e *p.Entry) (*p.Entry, error) {
		if e == nil {
			return nil, p.Unauthorized()
		}
		v = e.Value.(flow)
		if v.Provider != expected {
			return e, p.Unauthorized()
		}
		return nil, nil
	})
	if err != nil {
		p.Fail(c, err)
		return
	}
	fail := func() { c.Redirect(303, v.Destination+"#error=cancelled") }
	if values.Get("code") == "" || values.Get("error") != "" {
		fail()
		return
	}
	identity, err := s.Social.exchange(req.Context(), v, values)
	if err != nil {
		fail()
		return
	}
	ticket := p.Secret()
	err = s.State.Update("ticket:"+p.Digest(ticket), func(*p.Entry) (*p.Entry, error) {
		return &p.Entry{Value: identity, Expires: s.App.Now().Add(5 * time.Minute)}, nil
	})
	if err != nil {
		fail()
		return
	}
	c.Redirect(303, v.Destination+"#ticket="+url.QueryEscape(ticket))
}

func (cfg *Social) exchange(ctx context.Context, v flow, values url.Values) (socialIdentity, error) {
	var result socialIdentity
	client := cfg.providers[v.Provider]
	clientSecret, err := client.clientSecret()
	if err != nil {
		return result, err
	}
	data := url.Values{"code": {values.Get("code")}, "client_id": {client.id}, "client_secret": {clientSecret}, "redirect_uri": {cfg.callback}, "grant_type": {"authorization_code"}}
	req, err := http.NewRequestWithContext(ctx, "POST", client.token, strings.NewReader(data.Encode()))
	if err != nil {
		return result, p.Unauthorized()
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	res, err := cfg.client.Do(req)
	if err != nil {
		return result, p.Unauthorized()
	}
	defer res.Body.Close()
	var payload struct {
		Token string `json:"id_token"`
	}
	if res.StatusCode != 200 || json.NewDecoder(io.LimitReader(res.Body, 65536)).Decode(&payload) != nil {
		return result, p.Unauthorized()
	}
	id, err := client.verifier.Verify(ctx, payload.Token)
	if err != nil || id.Subject == "" || len(id.Subject) > 255 || id.Nonce == "" || !hmac.Equal([]byte(id.Nonce), []byte(v.Nonce)) || len(id.Audience) != 1 {
		return result, p.Unauthorized()
	}
	var claims struct {
		Email, Name, Azp string
		Verified         any `json:"email_verified"`
	}
	if id.Claims(&claims) != nil || claims.Azp != "" && claims.Azp != client.id {
		return result, p.Unauthorized()
	}
	result = socialIdentity{Provider: v.Provider, Subject: id.Subject, Proof: v.Proof}
	if claims.Verified == true || claims.Verified == "true" {
		email := strings.ToLower(strings.TrimSpace(claims.Email))
		if a, err := mail.ParseAddress(email); err == nil && a.Address == email && len(email) <= 254 {
			result.Email = email
		}
	}
	if v.Provider == "apple" {
		// Apple 的 user 仅作展示，身份和邮箱均取自验签后的令牌。
		var user struct {
			Name struct{ FirstName, LastName string }
		}
		if json.Unmarshal([]byte(values.Get("user")), &user) == nil {
			claims.Name = user.Name.FirstName + " " + user.Name.LastName
		}
	}
	name := []rune(strings.Join(strings.Fields(claims.Name), " "))
	result.Name = string(name[:min(len(name), 80)])
	return result, nil
}

func (s *Service) ticket(b map[string]any, consume bool) (socialIdentity, error) {
	var id socialIdentity
	err := s.State.Update("ticket:"+p.Digest(p.S(b, "ticket")), func(e *p.Entry) (*p.Entry, error) {
		if e == nil {
			return nil, p.Unauthorized()
		}
		value := e.Value.(socialIdentity)
		if !hmac.Equal([]byte(value.Proof), []byte(p.Digest(p.S(b, "proof")))) {
			return e, p.Unauthorized()
		}
		id = value
		if consume {
			return nil, nil
		}
		return e, nil
	})
	return id, err
}
