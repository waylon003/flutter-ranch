package server

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"net/http"
	"net/http/httptest"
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
	v := h.call("POST", adminRoot+"/auth/sessions", "", gin.H{"email": email, "password": adminPassword}, 200)
	return p.S(v, "access_token")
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
	v := h.call("POST", sessions, "", gin.H{"email": "manager@example.com", "password": adminPassword}, 200)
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
