package server

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

func (h *harness) challenge(value, purpose string) map[string]any {
	h.t.Helper()
	kind := "email"
	if strings.HasPrefix(value, "+") {
		kind = "phone"
	}
	return h.call("POST", "/auth/challenges", "", gin.H{"identifier": gin.H{"kind": kind, "value": value}, "purpose": purpose, "locale": "zh-CN"}, 202)
}
func (h *harness) passwordLogin(email, password string) account {
	h.t.Helper()
	v := h.call("POST", "/auth/sessions", "", gin.H{"method": "password", "client_id": p.ID(), "accepted_legal_version": "2026-12-10", "identifier": gin.H{"kind": "email", "value": email}, "password": password}, 200)
	h.check("Session", v)
	return account{token: p.S(v, "access_token"), refresh: p.S(v, "refresh_token"), recent: p.S(v, "recent_login_token"), id: p.S(v["user"].(map[string]any), "id"), email: email}
}
func (h *harness) array(path, token, schema string) []any {
	h.t.Helper()
	w := h.request("GET", path, token, nil, nil)
	if w.Code != 200 {
		h.t.Fatalf("GET %s: %d %s", path, w.Code, w.Body)
	}
	var v []any
	d := json.NewDecoder(w.Body)
	d.UseNumber()
	if err := d.Decode(&v); err != nil {
		h.t.Fatal(err)
	}
	parsed, _ := url.Parse(path)
	if err := h.validator.ValidateResponse("GET", parsed.Path, 200, v); err != nil {
		h.t.Fatal(err)
	}
	for _, value := range v {
		if schema != "" {
			h.check(schema, value)
		}
	}
	return v
}
func TestBusinessPasswordResetIdentifierAndRecentWindow(t *testing.T) {
	h := newHarness(t)
	a := h.login("password@example.com")
	h.clock.Add(int64(61 * time.Second))
	reset := h.challenge(a.email, "reset_password")
	code := h.sender.code(a.email)
	password := strings.Repeat("长", 128)
	h.call("POST", "/auth/sessions", "", gin.H{"method": "code", "client_id": p.ID(), "accepted_legal_version": "2026-12-10", "challenge_id": reset["challenge_id"], "code": code}, 401)
	h.call("POST", "/auth/password-reset", "", gin.H{"challenge_id": reset["challenge_id"], "code": code, "new_password": password}, 204)
	h.call("GET", "/me", a.token, nil, 401)
	h.call("POST", "/auth/password-reset", "", gin.H{"challenge_id": reset["challenge_id"], "code": code, "new_password": password}, 401)
	current := h.passwordLogin(a.email, password)
	second := h.passwordLogin(a.email, password)
	h.call("POST", "/auth/sessions", "", gin.H{"method": "password", "client_id": p.ID(), "accepted_legal_version": "2026-12-10", "identifier": gin.H{"kind": "email", "value": a.email}, "password": "wrong password"}, 401)
	ch := h.call("POST", "/me/identifier-challenges", current.token, gin.H{"identifier": gin.H{"kind": "phone", "value": "+61499998888"}, "recent_login_token": current.recent}, 202)
	other := h.login("other-identifier@example.com")
	h.call("PUT", "/me/identifiers", other.token, gin.H{"challenge_id": ch["challenge_id"], "code": h.sender.code("+61499998888")}, 401)
	updated := h.call("PUT", "/me/identifiers", current.token, gin.H{"challenge_id": ch["challenge_id"], "code": h.sender.code("+61499998888")}, 200)
	if updated["phone_e164"] != "+61499998888" {
		t.Fatal(updated)
	}
	h.call("GET", "/me", second.token, nil, 401)
	h.call("PUT", "/me/identifiers", current.token, gin.H{"challenge_id": ch["challenge_id"], "code": h.sender.code("+61499998888")}, 401)
	h.clock.Add(int64(6 * time.Minute))
	renewed := h.call("POST", "/auth/sessions/refresh", "", gin.H{"refresh_token": current.refresh}, 200)
	if renewed["recent_login_token"] != nil || renewed["recent_login_expires_at"] != nil {
		t.Fatal("refresh renewed recent authentication", renewed)
	}
	h.call("POST", "/me/identifier-challenges", p.S(renewed, "access_token"), gin.H{"identifier": gin.H{"kind": "email", "value": "new@example.com"}, "recent_login_token": current.recent}, 401)
	h.call("DELETE", "/auth/sessions/current", p.S(renewed, "access_token"), nil, 204)
	h.call("POST", "/auth/sessions/refresh", "", gin.H{"refresh_token": renewed["refresh_token"]}, 401)
	var state string
	if err := h.pool.QueryRow(context.Background(), "SELECT auth_sessions::text FROM users WHERE id=$1", current.id).Scan(&state); err != nil {
		t.Fatal(err)
	}
	for _, secret := range []string{current.token, current.refresh, current.recent, code, password} {
		if strings.Contains(state, secret) {
			t.Fatal("raw authentication secret persisted")
		}
	}
}
func TestBusinessChallengesExpireLimitAndConsumeOnce(t *testing.T) {
	h := newHarness(t)
	value := "challenge@example.com"
	ch := h.challenge(value, "login")
	code := h.sender.code(value)
	h.call("POST", "/auth/challenges", "", gin.H{"identifier": gin.H{"kind": "email", "value": value}, "purpose": "login", "locale": "en-AU"}, 429)
	wrong := "000000"
	if code == wrong {
		wrong = "111111"
	}
	for i := 0; i < 5; i++ {
		h.call("POST", "/auth/sessions", "", gin.H{"method": "code", "client_id": p.ID(), "accepted_legal_version": "2026-12-10", "challenge_id": ch["challenge_id"], "code": wrong}, 401)
	}
	h.call("POST", "/auth/sessions", "", gin.H{"method": "code", "client_id": p.ID(), "accepted_legal_version": "2026-12-10", "challenge_id": ch["challenge_id"], "code": code}, 401)
	h.clock.Add(int64(61 * time.Second))
	ch = h.challenge(value, "login")
	code = h.sender.code(value)
	h.clock.Add(int64(6 * time.Minute))
	h.call("POST", "/auth/sessions", "", gin.H{"method": "code", "client_id": p.ID(), "accepted_legal_version": "2026-12-10", "challenge_id": ch["challenge_id"], "code": code}, 401)
	for _, value := range []string{"0412345678", "+610", "+061412345678"} {
		h.call("POST", "/auth/challenges", "", gin.H{"identifier": gin.H{"kind": "phone", "value": value}, "purpose": "login", "locale": "en-AU"}, 400)
	}
	ch = h.challenge(value, "login")
	code = h.sender.code(value)
	body := gin.H{"method": "code", "client_id": p.ID(), "accepted_legal_version": "2026-12-10", "challenge_id": ch["challenge_id"], "code": code}
	h.call("POST", "/auth/sessions", "", body, 200)
	h.call("POST", "/auth/sessions", "", body, 401)
	// 不信任任意 X-Forwarded-For，IP 限流不受客户端伪造头影响。
	for i := 0; i < 32; i++ {
		w := h.request("POST", "/auth/challenges", "", gin.H{"identifier": gin.H{"kind": "email", "value": fmt.Sprintf("ip%d@example.com", i)}, "purpose": "login", "locale": "en-AU"}, map[string]string{"X-Forwarded-For": fmt.Sprintf("10.0.0.%d", i+1)})
		if i == 31 && w.Code != 429 {
			t.Fatalf("IP throttle bypass %d %s", w.Code, w.Body)
		}
	}
}
func TestBusinessInvitationsIsolationExpiryAndOwner(t *testing.T) {
	h := newHarness(t)
	owner := h.login("inviter@example.com")
	target := h.login("invitee@example.com")
	other := h.login("not-invited@example.com")
	ranch := h.ranch(owner)
	m := h.call("POST", root(ranch)+"/members", owner.token, gin.H{"identifier": gin.H{"kind": "email", "value": target.email}, "role": "admin"}, 201)
	id := p.S(m, "id")
	h.array("/me/ranch-invitations", target.token, "Invitation")
	h.array("/ranches", owner.token, "RanchMembership")
	members := h.array(root(ranch)+"/members", owner.token, "Member")
	for _, v := range members {
		member := v.(map[string]any)
		if member["role"] == "owner" {
			h.call("PATCH", root(ranch)+"/members/"+p.S(member, "id"), owner.token, gin.H{"role": "admin"}, 403)
			h.call("DELETE", root(ranch)+"/members/"+p.S(member, "id"), owner.token, nil, 403)
		}
	}
	h.call("POST", "/me/ranch-invitations/"+id+"/accept", other.token, nil, 404)
	h.call("POST", "/me/ranch-invitations/"+id+"/accept", target.token, nil, 200)
	h.call("POST", "/me/ranch-invitations/"+id+"/accept", target.token, nil, 200)
	h.call("POST", root(ranch)+"/members", target.token, gin.H{"identifier": gin.H{"kind": "email", "value": other.email}, "role": "admin"}, 403)
	pending := h.call("POST", root(ranch)+"/members", owner.token, gin.H{"identifier": gin.H{"kind": "email", "value": other.email}, "role": "viewer"}, 201)
	if _, err := h.pool.Exec(context.Background(), "UPDATE ranch_members SET invitation_expires_at=clock_timestamp()-interval '1 second' WHERE id=$1", pending["id"]); err != nil {
		t.Fatal(err)
	}
	expired := h.call("POST", "/me/ranch-invitations/"+p.S(pending, "id")+"/accept", other.token, nil, 409)
	if expired["code"] != "INVITATION_EXPIRED" {
		t.Fatal(expired)
	}
	h.call("PATCH", root(ranch)+"/members/"+id, owner.token, gin.H{"role": "operator"}, 200)
	h.call("DELETE", root(ranch)+"/members/"+id, owner.token, nil, 204)
	h.call("GET", root(ranch), target.token, nil, 404)
	loc := h.array("/system/au-localities?state_code=NSW&q=armi", owner.token, "")
	if len(loc) != 1 || loc[0].(map[string]any)["name"] != "Armidale" {
		t.Fatal(loc)
	}
	h.call("GET", "/system/au-localities?state_code=XX", owner.token, nil, 400)
}
func TestBusinessClaimProofAndObjectRBAC(t *testing.T) {
	h := newHarness(t)
	owner := h.login("claim@example.com")
	admin := h.login("claim-admin@example.com")
	operator := h.login("claim-op@example.com")
	viewer := h.login("claim-view@example.com")
	ranch := h.ranch(owner)
	other := h.ranch(admin)
	h.join(owner, admin, ranch, "admin")
	h.join(owner, operator, ranch, "operator")
	h.join(owner, viewer, ranch, "viewer")
	body := gin.H{"device_sn": "WOOL-001", "product_type": "wool_analyzer", "name": "claim", "claim_proof": strings.Repeat("visibleSN", 5)}
	h.call("POST", root(ranch)+"/devices", owner.token, body, 409)
	proof := h.proof(owner, ranch, "WOOL-001")
	body["claim_proof"] = proof
	d := h.call("POST", root(ranch)+"/devices", owner.token, body, 201)
	h.call("POST", root(ranch)+"/devices", owner.token, body, 409)
	body["claim_proof"] = h.proof(owner, ranch, "WOOL-001")
	h.call("POST", root(ranch)+"/devices", owner.token, body, 200)
	body["claim_proof"] = h.proof(admin, other, "WOOL-001")
	h.call("POST", root(other)+"/devices", admin.token, body, 409)
	body["claim_proof"] = h.proof(owner, ranch, "WOOL-002")
	body["device_sn"] = "WOOL-002"
	h.call("POST", root(ranch)+"/devices", admin.token, body, 409)
	h.call("POST", root(ranch)+"/devices", operator.token, body, 409)
	h.call("POST", root(ranch)+"/devices", viewer.token, body, 403)
	device := p.S(d, "id")
	batch := h.batch(operator, ranch, device, 1, nil)
	id := p.ID()
	h.result(h.ingest(operator, ranch, item(device, batch, boardRecord(id, "0007", 1))), 0, "successful", "")
	base := root(ranch) + "/wool-records/" + id
	photo := gin.H{"photo_index": 0, "variant": "preview", "content_type": "image/png", "byte_size": 10, "sha256": strings.Repeat("a", 64)}
	h.call("POST", base+"/photo-uploads", viewer.token, photo, 403)
	h.call("POST", root(other)+"/wool-records/"+id+"/photo-uploads", admin.token, photo, 404)
	h.call("GET", base+"/photos/0/download?variant=preview", viewer.token, nil, 403)
	h.call("POST", root(ranch)+"/wool-records:ingest", viewer.token, gin.H{"items": []any{item(device, batch, boardRecord(p.ID(), "0008", 1))}}, 403)
	for _, path := range []string{"/devices", "/zones", "/flocks"} {
		h.array(root(ranch)+path, viewer.token, "")
	}
	h.call("GET", root(ranch)+"/wool-batches", viewer.token, nil, 200)
}
func TestBusinessIngestValidationTypedEqualityAndTimeFilters(t *testing.T) {
	h := newHarness(t)
	a := h.login("validation@example.com")
	ranch := h.ranch(a)
	device := h.device(a, ranch, "WOOL-001")
	batch := h.batch(a, ranch, device, 1, nil)
	cases := []struct {
		name   string
		mutate func(gin.H)
	}{
		{"31 bin sum", func(b gin.H) { b["stats"].(gin.H)["points"] = 11 }},
		{"256 bin sum", func(b gin.H) { b["distribution"].(gin.H)["bins"] = make([]uint32, 256) }},
		{"31 length", func(b gin.H) { b["stats"].(gin.H)["bins"] = make([]uint32, 30) }},
		{"256 length", func(b gin.H) { b["distribution"].(gin.H)["bins"] = make([]uint32, 255) }},
		{"uint32 overflow", func(b gin.H) { b["requested"] = uint64(4294967296) }},
		{"width", func(b gin.H) { b["distribution"].(gin.H)["bin_width_um"] = 3 }},
		{"mode", func(b gin.H) { b["mode"] = 3 }},
		{"source", func(b gin.H) { b["source"] = -1 }},
		{"light", func(b gin.H) { b["light"] = 101 }},
		{"incomplete", func(b gin.H) { b["complete"] = false }},
		{"calendar", func(b gin.H) { b["time"] = "2026-02-30 14:30:00" }},
		{"unknown field", func(b gin.H) { b["invented"] = true }},
		{"missing required nullable", func(b gin.H) { delete(b, "light") }},
		{"unicode whitespace", func(b gin.H) { b["animal_id"] = "A\u2003B" }},
		{"C1 control", func(b gin.H) { b["animal_id"] = "A\u0085B" }},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			parent := h.t
			h.t = t
			defer func() { h.t = parent }()
			b := boardRecord(p.ID(), "000001", 1)
			tc.mutate(b)
			results := h.ingest(a, ranch, item(device, batch, b))
			h.result(results, 0, "rejected", "VALIDATION_FAILED")
		})
	}
	id := p.ID()
	rec := boardRecord(id, "000001", 1)
	rec["distribution"].(gin.H)["bin_width_um"] = 2
	rec["retest_group"] = json.Number("9007199254740993")
	h.result(h.ingest(a, ranch, item(device, batch, rec)), 0, "successful", "")
	rec["elapsed_seconds"] = nil
	rec["measured_at"] = "2026-12-10T03:30:00Z"
	rec["stats"].(gin.H)["mean"] = json.Number("19.8000")
	h.result(h.ingest(a, ranch, item(device, batch, rec)), 0, "duplicate", "")
	rec["retest_group"] = "9007199254740993"
	h.result(h.ingest(a, ranch, item(device, batch, rec)), 0, "rejected", "RECORD_CONFLICT")
	unknown := boardRecord(p.ID(), "000002", 1)
	unknown["measured_at"] = nil
	h.result(h.ingest(a, ranch, item(device, batch, unknown)), 0, "successful", "")
	measured := h.call("GET", root(ranch)+"/wool-records?time_basis=measured_at&from="+url.QueryEscape("2026-12-10T03:00:00Z")+"&to="+url.QueryEscape("2026-12-10T04:00:00Z"), a.token, nil, 200)
	if len(measured["items"].([]any)) != 1 {
		t.Fatal(measured)
	}
	h.call("GET", root(ranch)+"/wool-records?from=2026-12-10T04:00:00Z&to=2026-12-10T03:00:00Z", a.token, nil, 400)
	h.call("GET", root(ranch)+"/wool-records?cursor=not-signed", a.token, nil, 400)
	h.call("GET", root(ranch)+"/sheep?limit=101", a.token, nil, 400)
	page := h.call("GET", root(ranch)+"/sheep?limit=1", a.token, nil, 200)
	if page["next_cursor"] == nil {
		t.Fatal(page)
	}
	h.call("GET", root(ranch)+"/sheep?limit=1&animal_id=000001&cursor="+url.QueryEscape(p.S(page, "next_cursor")), a.token, nil, 400)
	// 必须保留整数原样语义，而不是 float64 舍入。
	stored := h.call("GET", root(ranch)+"/wool-records/"+id, a.token, nil, 200)
	if p.S(stored["record"].(map[string]any), "animal_id") != "000001" {
		t.Fatal(stored)
	}
	h.call(http.MethodPatch, root(ranch)+"/sheep/"+p.ID(), a.token, gin.H{"flock_id": nil, "version": 1}, 404)
}

func TestBusinessAuthorizationPrecedesPayloadAndUUIDCase(t *testing.T) {
	h := newHarness(t)
	owner := h.login("guard@example.com")
	viewer := h.login("guard-viewer@example.com")
	ranch := h.ranch(owner)
	other := h.ranch(viewer)
	h.join(owner, viewer, ranch, "viewer")
	foreignZone := h.call("POST", root(other)+"/zones", viewer.token, gin.H{"name": "other"}, 201)
	h.call("POST", root(ranch)+"/zones", viewer.token, gin.H{"invalid": true}, 403)
	h.call("POST", root(other)+"/zones", owner.token, gin.H{"invalid": true}, 404)
	h.call("PATCH", root(ranch)+"/zones/"+p.S(foreignZone, "id"), viewer.token, gin.H{"invalid": true}, 404)
	device := h.device(owner, ranch, "WOOL-001")
	batch := h.batch(owner, ranch, device, 1, nil)
	h.result(h.ingest(owner, strings.ToUpper(ranch), item(strings.ToUpper(device), strings.ToUpper(batch), boardRecord(strings.ToUpper(p.ID()), "00AbC", 1))), 0, "successful", "")
	sheep := h.call("GET", root(ranch)+"/sheep?animal_id=00AbC", owner.token, nil, 200)
	if len(sheep["items"].([]any)) != 1 {
		t.Fatal("animal ID casing lost")
	}
}

func TestBusinessResetChallengeCannotFollowReassignedIdentifier(t *testing.T) {
	h := newHarness(t)
	a := h.login("old-mail@example.com")
	h.clock.Add(int64(61 * time.Second))
	reset := h.challenge(a.email, "reset_password")
	oldCode := h.sender.code(a.email)
	change := h.call("POST", "/me/identifier-challenges", a.token, gin.H{"identifier": gin.H{"kind": "email", "value": "new-mail@example.com"}, "recent_login_token": a.recent}, 202)
	h.call("PUT", "/me/identifiers", a.token, gin.H{"challenge_id": change["challenge_id"], "code": h.sender.code("new-mail@example.com")}, 200)
	h.clock.Add(int64(61 * time.Second))
	h.login(a.email)
	h.call("POST", "/auth/password-reset", "", gin.H{"challenge_id": reset["challenge_id"], "code": oldCode, "new_password": "a secure new password"}, 401)
}

func TestEmailRegistrationConsentPasswordAndDuplicateProtection(t *testing.T) {
	h := newHarness(t)
	email := "signup@example.test"
	ch := h.challenge(email, "login")
	body := gin.H{"method": "register", "client_id": p.ID(), "accepted_legal_version": "stale", "challenge_id": ch["challenge_id"], "code": h.sender.code(email), "password": "signup-password-2026"}
	if v := h.call("POST", "/auth/sessions", "", body, 400); v["code"] != "LEGAL_VERSION_REQUIRED" {
		t.Fatal(v)
	}
	var count int
	if err := h.pool.QueryRow(context.Background(), "SELECT count(*) FROM users WHERE email=$1", email).Scan(&count); err != nil || count != 0 {
		t.Fatalf("consent failure created account: %d %v", count, err)
	}
	body["accepted_legal_version"] = "2026-12-10"
	created := h.call("POST", "/auth/sessions", "", body, 200)
	h.check("Session", created)
	saved := h.passwordLogin(email, "signup-password-2026")
	if saved.id != p.S(created["user"].(map[string]any), "id") {
		t.Fatal("password login opened a different account")
	}
	h.clock.Add(int64(61 * time.Second))
	duplicate := h.challenge(email, "login")
	request := gin.H{"method": "register", "client_id": p.ID(), "accepted_legal_version": "2026-12-10", "challenge_id": duplicate["challenge_id"], "code": h.sender.code(email), "password": "attacker-password-2026"}
	if v := h.call("POST", "/auth/sessions", "", request, 409); v["code"] != "ACCOUNT_EXISTS" {
		t.Fatal(v)
	}
	h.passwordLogin(email, "signup-password-2026")
}

func TestRefreshSlidesNinetyDaysAndAnySignedReplayRevokesSession(t *testing.T) {
	h := newHarness(t)
	a := h.login("sliding@example.test")
	sid := strings.Split(a.refresh, ".")[1]
	expiry := func() time.Time {
		var value time.Time
		if err := h.pool.QueryRow(context.Background(), "SELECT (auth_sessions->$2->>'RefreshExpires')::timestamptz FROM users WHERE id=$1", a.id, sid).Scan(&value); err != nil {
			t.Fatal(err)
		}
		return value
	}
	initial := expiry()
	if d := initial.Sub(time.Unix(0, h.clock.Load())); d < 90*24*time.Hour-time.Second || d > 90*24*time.Hour+time.Second {
		t.Fatalf("initial expiry %s", d)
	}
	h.clock.Add(int64(89 * 24 * time.Hour))
	first := h.call("POST", "/auth/sessions/refresh", "", gin.H{"refresh_token": a.refresh}, 200)
	sliding := expiry()
	if !sliding.After(initial.Add(88 * 24 * time.Hour)) {
		t.Fatalf("refresh did not slide expiry: %s -> %s", initial, sliding)
	}
	h.clock.Add(int64(89 * 24 * time.Hour))
	second := h.call("POST", "/auth/sessions/refresh", "", gin.H{"refresh_token": first["refresh_token"]}, 200)
	currentAccess := p.S(second, "access_token")
	h.call("POST", "/auth/sessions/refresh", "", gin.H{"refresh_token": first["refresh_token"]}, 401)
	h.call("GET", "/me", currentAccess, nil, 401)
}
