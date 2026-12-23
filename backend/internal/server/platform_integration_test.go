package server

import (
	"context"
	"crypto/ed25519"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha1"
	"encoding/base32"
	"encoding/base64"
	"encoding/binary"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"moxton-ranch/backend/internal/admin"
	p "moxton-ranch/backend/internal/platform"
)

const adminRoot = "/api/admin/v1"
const adminPassword = "integration-only-passphrase"

func adminHarness(t *testing.T, configure func(*Options)) (*harness, string) {
	t.Helper()
	h := configuredHarness(t, func(o *Options) {
		o.EnableAdminAPI = true
		if configure != nil {
			configure(o)
		}
	})
	if err := admin.Bootstrap(context.Background(), h.pool, "Manager@Example.com", adminPassword); err != nil {
		t.Fatal(err)
	}
	return h, h.adminLogin("manager@example.com")
}
func (h *harness) adminLogin(email string) string {
	h.t.Helper()
	return p.S(h.adminSession(email), "access_token")
}
func (h *harness) adminSession(email string) map[string]any {
	h.t.Helper()
	h.clock.Add(int64(30 * time.Second))
	v := h.call("POST", adminRoot+"/auth/sessions", "", gin.H{"email": email, "password": adminPassword}, 200)
	if v["access_token"] != nil {
		h.t.Fatal("session before MFA")
	}
	if v["step"] == "enrol" {
		u, _ := url.Parse(p.S(v, "otpauth_uri"))
		if h.seeds == nil {
			h.seeds = map[string][]byte{}
		}
		h.seeds[email], _ = base32.StdEncoding.DecodeString(u.Query().Get("secret"))
	}
	result := h.call("POST", adminRoot+"/auth/mfa/verify", "", gin.H{"challenge_id": v["challenge_id"], "method": "totp", "code": h.otp(email)}, 200)
	if codes, ok := result["recovery_codes"].([]any); ok {
		if h.recoveryCodes == nil {
			h.recoveryCodes = map[string][]string{}
		}
		for _, code := range codes {
			h.recoveryCodes[email] = append(h.recoveryCodes[email], code.(string))
		}
	}
	return result
}
func (h *harness) otp(email string) string {
	mac := hmac.New(sha1.New, h.seeds[email])
	mac.Write(binary.BigEndian.AppendUint64(nil, uint64(time.Unix(0, h.clock.Load()).Unix()/30)))
	b := mac.Sum(nil)
	return fmt.Sprintf("%06d", (binary.BigEndian.Uint32(b[b[19]&15:])&0x7fffffff)%1000000)
}
func (h *harness) adminUser(role string) (string, string) {
	h.t.Helper()
	email := role + "@example.com"
	v := h.call("POST", adminRoot+"/admins", h.adminLogin("manager@example.com"), gin.H{"email": email, "password": adminPassword, "role": role, "display_name": "测试"}, 201)
	return p.S(v, "id"), h.adminLogin(email)
}
func TestPlatformSessionIsolationRolesAndAudit(t *testing.T) {
	h, rootToken := adminHarness(t, nil)
	ctx := context.Background()
	if err := admin.Bootstrap(ctx, h.pool, "ignored@example.com", "another-password"); err != nil {
		t.Fatal(err)
	}
	admins := adminRoot + "/admins"
	audit := adminRoot + "/audit-logs"
	sessions := adminRoot + "/auth/sessions"
	me := adminRoot + "/me"
	app := h.login("manager@example.com")
	h.call("GET", me, app.token, nil, 401)
	h.call("GET", "/me", rootToken, nil, 401)
	h.call("POST", sessions, "", gin.H{"email": app.email, "password": "wrong-password"}, 401)
	user := h.call("GET", me, rootToken, nil, 200)
	h.call("PATCH", admins+"/"+p.S(user, "id"), rootToken, gin.H{"role": "ops_admin"}, 409)
	if v := h.call("GET", admins+"?q=MANAGER&role=super_admin", rootToken, nil, 200); p.I(v, "total") != 1 {
		t.Fatal(v)
	}
	id, ops := h.adminUser("ops_admin")
	h.call("GET", admins, ops, nil, 403)
	h.call("GET", audit+"?page_size=1", ops, nil, 200)
	h.call("PATCH", admins+"/"+id, rootToken, gin.H{"status": "disabled"}, 200)
	h.call("GET", me, ops, nil, 401)
	h.call("PATCH", admins+"/"+id, rootToken, gin.H{"role": "support_viewer", "status": "active"}, 200)
	h.call("GET", me, ops, nil, 401)
	viewer := h.adminLogin("ops_admin@example.com")
	h.call("GET", audit, viewer, nil, 403)
	h.call("POST", adminRoot+"/device-registry", viewer, gin.H{}, 403)
	h.call("POST", adminRoot+"/app-releases", viewer, gin.H{}, 403)
	h.call("PATCH", adminRoot+"/users/"+app.id, viewer, nil, 403)
	h.call("GET", adminRoot+"/users?q=manager", viewer, nil, 200)
	h.call("GET", adminRoot+"/users/"+app.id, viewer, nil, 200)
	h.call("PATCH", adminRoot+"/users/"+app.id, rootToken, gin.H{"revoke_sessions": true}, 200)
	h.call("GET", "/me", app.token, nil, 401)
	v := h.adminSession("manager@example.com")
	old := p.S(v, "access_token")
	body := gin.H{"refresh_token": v["refresh_token"]}
	h.call("GET", me, p.S(v, "refresh_token"), nil, 401)
	h.call("POST", sessions+"/refresh", "", gin.H{"refresh_token": app.refresh}, 401)
	rotated := h.call("POST", sessions+"/refresh", "", body, 200)
	h.call("POST", sessions+"/refresh", "", body, 401)
	h.call("GET", me, old, nil, 401)
	h.call("DELETE", sessions+"/current", p.S(rotated, "access_token"), nil, 204)
	h.call("POST", sessions+"/refresh", "", gin.H{"refresh_token": rotated["refresh_token"]}, 401)
	logs := h.call("GET", audit, rootToken, nil, 200)
	if p.I(logs, "total") < 9 || strings.Contains(string(p.JSON(logs)), adminPassword) {
		t.Fatal("audit data")
	}
	for _, verb := range []string{"UPDATE admin_audit_logs SET action='x'", "DELETE FROM admin_audit_logs", "TRUNCATE admin_audit_logs"} {
		if _, err := h.pool.Exec(ctx, verb); err == nil {
			t.Fatal("audit log was mutable")
		}
	}
	h.clock.Add(int64(16 * time.Minute))
	h.call("GET", me, rootToken, nil, 401)
}

func TestPlatformAuditRequestCorrelation(t *testing.T) {
	h, token := adminHarness(t, nil)
	customer := h.login("audit-request@example.com")
	ticket := h.call("POST", "/me/feedback", customer.token, gin.H{"message": "换机后查不到历史", "locale": "zh-CN"}, 201)
	id := p.S(ticket, "feedback_id")
	target := adminRoot + "/feedback/" + id
	// 代理应记录牧场服务返回的编号。外部传入的同名请求头不能指定审计编号。
	const upstreamID = "upstream-test-request"
	resp := h.request("PATCH", target, token, gin.H{"status": "resolved", "platform_response": "已核对"}, map[string]string{"X-Request-ID": upstreamID})
	requestID := resp.Header().Get("X-Request-ID")
	if resp.Code != http.StatusOK || requestID == "" || requestID == upstreamID {
		t.Fatalf("工单响应未返回独立请求编号，状态码 %d", resp.Code)
	}
	path := adminRoot + "/audit-logs?request_id="
	query := path + url.QueryEscape(requestID)
	logs := h.call("GET", query, token, nil, 200)
	if p.I(logs, "total") != 1 {
		t.Fatalf("按请求编号应只返回一次工单变更，实际 %d 条", p.I(logs, "total"))
	}
	row := logs["items"].([]any)[0].(map[string]any)
	if row["request_id"] != requestID || row["action"] != "updateFeedback" || row["target_id"] != id {
		t.Fatal("审计记录未关联本次请求及工单")
	}
	for _, other := range []string{path + upstreamID, query + "&action=adminAttachmentDownload"} {
		if p.I(h.call("GET", other, token, nil, 200), "total") != 0 {
			t.Fatal("请求编号和操作筛选必须同时满足")
		}
	}
	h.call("GET", path, token, nil, 400)
	h.call("GET", path+strings.Repeat("x", 65), token, nil, 400)
	h.call("GET", query, customer.token, nil, 401)
	_, viewer := h.adminUser("support_viewer")
	h.call("GET", query, viewer, nil, 403)
}

func TestPlatformRegistryAndClaimProof(t *testing.T) {
	h, token := adminHarness(t, func(o *Options) { o.RequireDeviceRegistry = true })
	a := h.login("registry@example.com")
	ranch := h.ranch(a)
	devices := root(ranch) + "/devices"
	registry := adminRoot + "/device-registry"
	direct := gin.H{"product_type": "wool_analyzer", "device_sn": "WOOL-001", "name": "设备"}
	if out := h.call("POST", devices, a.token, direct, 409); out["code"] != "DEVICE_CLAIM_CONFLICT" {
		t.Fatal(out)
	}
	// 即使开启直绑台账门禁，旧设备的有效签名仍可使用环境密钥。
	h.device(a, ranch, "WOOL-002")
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	entry := func(sn string) gin.H {
		return gin.H{"device_sn": sn, "product_type": "wool_analyzer", "public_key_b64": base64.StdEncoding.EncodeToString(pub)}
	}
	_, factory := h.adminUser("factory_operator")
	h.call("POST", registry, factory, gin.H{"items": []any{entry("wool-001"), entry("WOOL-001")}}, 409)
	h.call("POST", registry, factory, gin.H{"items": []any{entry("wool-001"), entry("other")}}, 201)
	h.call("POST", registry, factory, entry("another"), 201)
	h.call("PATCH", registry+"/OTHER", factory, gin.H{"notes": "测试"}, 403)
	h.call("POST", devices, a.token, gin.H{"product_type": "ai_camera", "device_sn": "OTHER", "name": "数羊仪"}, 409)
	direct["claim_proof"] = h.proof(a, ranch, "WOOL-001")
	h.call("POST", devices, a.token, direct, 409)
	h.key = priv
	direct["claim_proof"] = h.proof(a, ranch, "WOOL-001")
	h.call("POST", devices, a.token, direct, 201)
	h.call("POST", devices, a.token, direct, 409)
	page := h.call("GET", registry+"?q=WOOL&ranch_id="+ranch, factory, nil, 200)
	if p.I(page, "total") != 1 {
		t.Fatal(page)
	}
	h.call("PATCH", registry+"/WOOL-001", token, gin.H{"lifecycle_status": "revoked"}, 200)
	direct["claim_proof"] = h.proof(a, ranch, "WOOL-001")
	h.call("POST", devices, a.token, direct, 409)
	direct["claim_proof"] = nil
	h.call("POST", devices, a.token, direct, 409)
	h.call("PATCH", registry+"/WOOL-001", token, gin.H{"lifecycle_status": "active", "notes": "恢复"}, 200)
	h.call("POST", devices, a.token, direct, 200)
}

func TestPlatformWriteRollsBackIfAuditFails(t *testing.T) {
	h, token := adminHarness(t, nil)
	a := h.login("rollback@example.com")
	ranch := h.ranch(a)
	device := h.device(a, ranch, "WOOL-001")
	if _, err := h.pool.Exec(context.Background(), `ALTER TABLE admin_audit_logs ADD CONSTRAINT test_reject CHECK (action<>'unbindDevice')`); err != nil {
		t.Fatal(err)
	}
	h.call("POST", adminRoot+"/devices/"+device+"/unbind", token, gin.H{"reason": "测试事务回滚"}, 400)
	list := h.array(root(ranch)+"/devices", a.token, "Device")
	if len(list) != 1 || list[0].(map[string]any)["status"] != "active" {
		t.Fatal("unbind committed without audit")
	}
}
func TestPlatformCORSAndDisabledRoutes(t *testing.T) {
	origins, err := p.ParseOrigins("https://ranch.example.com, http://localhost:5173")
	if err != nil {
		t.Fatal(err)
	}
	for _, bad := range []string{"*", "null", "https://*.example.com", "https://site.test/path"} {
		if _, err := p.ParseOrigins(bad); err == nil {
			t.Fatal(bad)
		}
	}
	router := NewRouter(Options{CORSAllowedOrigins: origins})
	if get(router, adminRoot+"/me").Code != 404 {
		t.Fatal("admin should be opt-in")
	}
	for _, origin := range append(origins, "https://ranch.example.com.evil.test", "null") {
		for _, method := range []string{"OPTIONS", "GET"} {
			req := httptest.NewRequest(method, "/api/v1/me", nil)
			req.Header.Set("Origin", origin)
			req.Header.Set("Access-Control-Request-Method", "PATCH")
			w := httptest.NewRecorder()
			router.ServeHTTP(w, req)
			if origin == origins[0] || origin == origins[1] {
				if w.Header().Get("Access-Control-Allow-Origin") != origin || !strings.Contains(w.Header().Get("Access-Control-Allow-Headers"), "Authorization") || !strings.Contains(w.Header().Get("Access-Control-Expose-Headers"), "Retry-After") {
					t.Fatal(w.Header())
				}
				if (method == "OPTIONS" && w.Code != 204) || (method == "GET" && w.Code != http.StatusUnauthorized) {
					t.Fatal(w.Code, w.Body)
				}
			} else if w.Header().Get("Access-Control-Allow-Origin") != "" {
				t.Fatal(origin)
			}
		}
	}
}

func TestAdminRecoveryIsOneTimeAndRequiresAuthenticatorRebinding(t *testing.T) {
	h, token := adminHarness(t, nil)
	oldCodes := h.recoveryCodes["manager@example.com"]
	if len(oldCodes) != 8 {
		t.Fatalf("expected 8 recovery codes, got %d", len(oldCodes))
	}
	challenge := h.call("POST", adminRoot+"/auth/sessions", "", gin.H{"email": "manager@example.com", "password": adminPassword}, 200)
	if challenge["step"] != "verify" || challenge["access_token"] != nil {
		t.Fatalf("password alone issued a session: %#v", challenge)
	}
	verify := adminRoot + "/auth/mfa/verify"
	setup := h.call("POST", verify, "", gin.H{"challenge_id": challenge["challenge_id"], "method": "recovery", "code": oldCodes[0]}, 200)
	if setup["step"] != "enrol" || setup["access_token"] != nil {
		t.Fatalf("recovery did not require rebinding: %#v", setup)
	}
	next := h.call("POST", adminRoot+"/auth/sessions", "", gin.H{"email": "manager@example.com", "password": adminPassword}, 200)
	h.call("POST", verify, "", gin.H{"challenge_id": next["challenge_id"], "method": "recovery", "code": oldCodes[0]}, 401)
	u, _ := url.Parse(p.S(setup, "otpauth_uri"))
	seed, _ := base32.StdEncoding.DecodeString(u.Query().Get("secret"))
	h.seeds["manager@example.com"] = seed
	h.clock.Add(int64(30 * time.Second))
	bound := h.call("POST", verify, "", gin.H{"challenge_id": setup["challenge_id"], "method": "totp", "code": h.otp("manager@example.com")}, 200)
	if _, ok := bound["recovery_codes"]; !ok {
		t.Fatal("new recovery codes were not displayed once")
	}
	h.call("GET", adminRoot+"/me", token, nil, 401)
	login := h.call("POST", adminRoot+"/auth/sessions", "", gin.H{"email": "manager@example.com", "password": adminPassword}, 200)
	h.call("POST", verify, "", gin.H{"challenge_id": login["challenge_id"], "method": "totp", "code": h.otp("manager@example.com")}, 401)
	h.call("POST", adminRoot+"/auth/mfa/email", "", gin.H{"challenge_id": login["challenge_id"]}, 200)
	mail := h.call("POST", verify, "", gin.H{"challenge_id": login["challenge_id"], "method": "email", "code": h.sender.code("manager@example.com")}, 200)
	if mail["step"] != "enrol" || mail["access_token"] != nil {
		t.Fatal("email bypassed enrolment")
	}
}
