package server

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/johannesboyne/gofakes3"
	"github.com/johannesboyne/gofakes3/backend/s3mem"
	"moxton-ranch/backend/internal/contract"
	"moxton-ranch/backend/internal/database"
	"moxton-ranch/backend/internal/device_wool"
	p "moxton-ranch/backend/internal/platform"
)

type captureSender struct {
	mu    sync.Mutex
	codes map[string]string
}

func (s *captureSender) SendCode(_ context.Context, _ string, value, code, _, _ string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.codes[value] = code
	return nil
}
func (s *captureSender) SendInvitation(context.Context, string, string, string, string) error {
	return nil
}
func (s *captureSender) code(value string) string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.codes[value]
}

type harness struct {
	seeds         map[string][]byte
	recoveryCodes map[string][]string
	t             *testing.T
	router        http.Handler
	pool          *pgxpool.Pool
	sender        *captureSender
	clock         atomic.Int64
	key           ed25519.PrivateKey
	storage       *p.S3Storage
	validator     *contract.Validator
}
type account struct{ token, refresh, recent, id, email string }

func newHarness(t *testing.T) *harness {
	t.Helper()
	return configuredHarness(t, nil)
}
func configuredHarness(t *testing.T, setup func(*Options)) *harness {
	t.Helper()
	dbURL := os.Getenv("TEST_DATABASE_URL")
	if dbURL == "" {
		t.Skip("TEST_DATABASE_URL 未设置；业务集成测试需要真实 PostgreSQL")
	}
	gin.SetMode(gin.TestMode)
	ctx := context.Background()
	admin, err := database.Open(ctx, dbURL)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(admin.Close)
	schema := "phase4a_" + strings.ReplaceAll(p.ID(), "-", "")
	quoted := pgx.Identifier{schema}.Sanitize()
	if _, err := admin.Exec(ctx, "CREATE SCHEMA "+quoted); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_, _ = admin.Exec(ctx, "DROP SCHEMA "+quoted+" CASCADE")
		_, _ = admin.Exec(ctx, "DELETE FROM _moxton_internal.schema_migrations WHERE schema_name=$1", schema)
	})
	cfg, err := pgxpool.ParseConfig(dbURL)
	if err != nil {
		t.Fatal(err)
	}
	cfg.ConnConfig.RuntimeParams["search_path"] = schema
	cfg.ConnConfig.RuntimeParams["timezone"] = "UTC"
	cfg.MaxConns = 20
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	if err := database.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	fake := gofakes3.New(s3mem.New(), gofakes3.WithAutoBucket(true))
	ts := httptest.NewServer(fake.Server())
	t.Cleanup(ts.Close)
	storage, err := p.NewS3(p.S3Config{Endpoint: strings.TrimPrefix(ts.URL, "http://"), AccessKey: "integration-access", SecretKey: "integration-secret", Bucket: "phase1-test", Region: "ap-southeast-2", PathStyle: true})
	if err != nil {
		t.Fatal(err)
	}
	public, private, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	h := &harness{t: t, pool: pool, sender: &captureSender{codes: map[string]string{}}, key: private, storage: storage}
	h.clock.Store(time.Now().UnixNano())
	h.validator, err = contract.New()
	if err != nil {
		t.Fatal(err)
	}
	opts := Options{DB: pool, SigningKey: []byte("integration-signing-key-32-characters-minimum"), Storage: storage, CodeSender: h.sender, DevicePublicKeys: map[string]ed25519.PublicKey{"WOOL-001": public, "WOOL-002": public}, Now: func() time.Time { return time.Unix(0, h.clock.Load()) }}
	if setup != nil {
		setup(&opts)
	}
	h.router = NewRouter(opts)
	return h
}
func (h *harness) request(method, path, token string, body any, headers map[string]string) *httptest.ResponseRecorder {
	var input io.Reader
	if body != nil {
		input = bytes.NewReader(p.JSON(body))
	}
	if !strings.HasPrefix(path, "/api/admin/v1/") && !strings.HasPrefix(path, "/api/v1/") {
		path = "/api/v1" + path
	}
	req := httptest.NewRequest(method, path, input)
	req.Header.Set("Content-Type", "application/json")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	w := httptest.NewRecorder()
	h.router.ServeHTTP(w, req)
	return w
}
func (h *harness) call(method, path, token string, body any, status int) map[string]any {
	h.t.Helper()
	w := h.request(method, path, token, body, nil)
	if w.Code != status {
		h.t.Fatalf("%s %s: %d %s; want %d", method, path, w.Code, w.Body, status)
	}
	if status == 204 {
		parsed, _ := url.Parse(path)
		if err := h.validator.ValidateResponse(method, parsed.Path, status, nil); err != nil {
			h.t.Fatal(err)
		}
		return nil
	}
	out, err := contract.Decode(w.Body)
	if err != nil {
		h.t.Fatalf("decode %s: %v", w.Body, err)
	}
	parsed, _ := url.Parse(path)
	contractPath := parsed.Path
	if !strings.HasPrefix(contractPath, "/api/admin/v1/") && !strings.HasPrefix(contractPath, "/api/v1/") {
		contractPath = "/api/v1" + contractPath
	}
	if err := h.validator.ValidateResponse(method, contractPath, status, out); err != nil {
		h.t.Fatalf("%s %s: %v", method, path, err)
	}
	if status >= 400 {
		if err := h.validator.Validate("ApiError", out); err != nil {
			h.t.Fatal(err)
		}
		if p.S(out, "request_id") == "" {
			h.t.Fatal("missing request ID")
		}
	}
	return out
}
func (h *harness) check(schema string, value any) {
	h.t.Helper()
	if err := h.validator.Validate(schema, value); err != nil {
		h.t.Fatal(err)
	}
}
func (h *harness) login(value string) account {
	h.t.Helper()
	kind := "email"
	if strings.HasPrefix(value, "+") {
		kind = "phone"
	}
	// 通用登录夹具模拟已有账号，牧场和角色由各业务用例自行安排。新注册走独立用例。
	col := "email"
	if kind == "phone" {
		col = "phone_e164"
	}
	if _, err := h.pool.Exec(context.Background(), "INSERT INTO users ("+col+",locale) VALUES ($1,'en-AU') ON CONFLICT DO NOTHING", strings.ToLower(value)); err != nil {
		h.t.Fatal(err)
	}
	ch := h.call("POST", "/auth/challenges", "", gin.H{"identifier": gin.H{"kind": kind, "value": value}, "purpose": "login", "locale": "en-AU"}, 202)
	session := h.call("POST", "/auth/sessions", "", gin.H{"method": "code", "client_id": p.ID(), "accepted_legal_version": "2026-12-10", "challenge_id": ch["challenge_id"], "code": h.sender.code(strings.ToLower(value))}, 200)
	h.check("Session", session)
	u := session["user"].(map[string]any)
	return account{p.S(session, "access_token"), p.S(session, "refresh_token"), p.S(session, "recent_login_token"), p.S(u, "id"), value}
}
func ranchInput() gin.H {
	return gin.H{"name": "集成牧场", "state_code": "NSW", "locality": "Armidale", "time_zone": "Australia/Sydney", "longitude": 151.66, "latitude": -30.51}
}
func (h *harness) ranch(a account) string {
	h.t.Helper()
	v := h.call("POST", "/ranches", a.token, ranchInput(), 201)
	h.check("RanchMembership", v)
	return p.S(v["ranch"].(map[string]any), "id")
}
func root(id string) string { return "/ranches/" + id }
func (h *harness) join(owner, target account, ranch, role string) string {
	h.t.Helper()
	kind := "email"
	if strings.HasPrefix(target.email, "+") {
		kind = "phone"
	}
	v := h.call("POST", root(ranch)+"/members", owner.token, gin.H{"identifier": gin.H{"kind": kind, "value": target.email}, "role": role}, 201)
	h.check("Member", v)
	id := p.S(v, "id")
	accepted := h.call("POST", "/me/ranch-invitations/"+id+"/accept", target.token, nil, 200)
	h.check("RanchMembership", accepted)
	return id
}
func (h *harness) proof(a account, ranch, sn string) string {
	payload := device_wool.ClaimPayload{Version: 1, DeviceSN: sn, RanchID: ranch, UserID: a.id, Nonce: p.Secret(), IssuedAt: time.Unix(0, h.clock.Load()).Unix(), ExpiresAt: time.Unix(0, h.clock.Load()).Add(3 * time.Minute).Unix()}
	raw := base64.RawURLEncoding.EncodeToString(p.JSON(payload))
	return raw + "." + base64.RawURLEncoding.EncodeToString(ed25519.Sign(h.key, []byte(raw)))
}
func (h *harness) device(a account, ranch, sn string) string {
	h.t.Helper()
	v := h.call("POST", root(ranch)+"/devices", a.token, gin.H{"device_sn": sn, "product_type": "wool_analyzer", "name": "测毛仪", "claim_proof": h.proof(a, ranch, sn)}, 201)
	h.check("Device", v)
	return p.S(v, "id")
}
func (h *harness) batch(a account, ranch, device string, source int, extra gin.H) string {
	h.t.Helper()
	b := gin.H{"device_id": device, "source_batch_id": source, "name": "板端批次"}
	for k, v := range extra {
		b[k] = v
	}
	out := h.call("POST", root(ranch)+"/wool-batches", a.token, b, 201)
	h.check("WoolBatch", out)
	return p.S(out, "id")
}
func boardRecord(id, animal string, source int) gin.H {
	bins := make([]uint32, 31)
	bins[19] = 10
	dist := make([]uint32, 256)
	dist[19] = 10
	return gin.H{"record_id": id, "batch_id": source, "animal_id": animal, "time": "2026-12-10 14:30:00", "measured_at": "2026-12-10T14:30:00+11:00", "mode": 0, "source": 1, "unit": "μm", "stats": gin.H{"mean": 19.8, "stddev": 3.2, "cv": 16.16, "minimum": 18, "maximum": 21, "median": 20, "points": 10, "bins": bins}, "distribution": gin.H{"bin_width_um": 1, "bins": dist}, "complete": true, "requested": 2, "captured": 2, "analyzed": 2, "light": 75, "comparison_id": "", "comparison_round": 0, "retest_group": nil, "retest_number": 0}
}
func item(device, batch string, rec any) gin.H {
	return gin.H{"device_id": device, "cloud_batch_id": batch, "record": rec, "availability": gin.H{"details_available": true, "original_count": 2}}
}
func (h *harness) ingest(a account, ranch string, items ...gin.H) []any {
	h.t.Helper()
	v := h.call("POST", root(ranch)+"/wool-records:ingest", a.token, gin.H{"items": items}, 200)
	return v["items"].([]any)
}
func (h *harness) result(results []any, index int, status, code string) {
	h.t.Helper()
	v := results[index].(map[string]any)
	h.check("IngestResult", v)
	if v["status"] != status {
		h.t.Fatalf("result: %s, want %s", p.JSON(v), status)
	}
	if code != "" && p.S(v["error"].(map[string]any), "code") != code {
		h.t.Fatalf("result: %s, want %s", p.JSON(v), code)
	}
}

func TestLoginWithStorageDisabled(t *testing.T) {
	h := configuredHarness(t, func(opts *Options) { opts.Storage = nil })
	user := h.login("owner@example.test")
	h.call("GET", "/me", user.token, nil, 200)
	res := h.call("POST", "/me/feedback", user.token, gin.H{"message": "test", "locale": "en-AU"}, 503)
	if res["code"] != "OBJECT_STORAGE_UNAVAILABLE" {
		t.Fatal("未配置存储时反馈应明确返回不可用")
	}
}

func TestBusinessAuthSessionsAndAccount(t *testing.T) {
	h := newHarness(t)
	a := h.login("Mixed.Case@example.com")
	var securityState string
	if err := h.pool.QueryRow(context.Background(), "SELECT auth_sessions::text FROM users WHERE id=$1", a.id).Scan(&securityState); err != nil {
		t.Fatal(err)
	}
	for _, secret := range []string{a.token, a.refresh, a.recent, h.sender.code(strings.ToLower(a.email))} {
		if secret != "" && strings.Contains(securityState, secret) {
			t.Fatal("raw authentication secret persisted")
		}
	}
	me := h.call("GET", "/me", a.token, nil, 200)
	if me["email"] != "mixed.case@example.com" {
		t.Fatal(me)
	}
	h.call("PATCH", "/me", a.token, gin.H{"display_name": "牧场主", "locale": "zh-CN", "active_ranch_id": nil}, 200)
	h.call("PATCH", "/me", a.token, gin.H{"active_ranch_id": p.ID()}, 404)
	fresh := h.call("POST", "/auth/sessions/refresh", "", gin.H{"refresh_token": a.refresh}, 200)
	h.check("Session", fresh)
	if fresh["recent_login_token"] != a.recent {
		t.Fatal("refresh extended/replaced recent authentication")
	}
	h.call("GET", "/me", a.token, nil, 401)
	h.call("POST", "/auth/sessions/refresh", "", gin.H{"refresh_token": a.refresh}, 401)
	h.call("GET", "/me", p.S(fresh, "access_token"), nil, 401)
	phone := h.login("+61412345678")
	ranch := h.ranch(phone)
	denied := h.request("DELETE", "/me", phone.token, nil, map[string]string{"X-Recent-Login-Token": phone.recent})
	if denied.Code != 409 {
		t.Fatalf("owner closure: %d %s", denied.Code, denied.Body)
	}
	h.call("DELETE", root(ranch), phone.token, nil, 204)
	closed := h.request("DELETE", "/me", phone.token, nil, map[string]string{"X-Recent-Login-Token": phone.recent})
	if closed.Code != 204 {
		t.Fatalf("closure: %d %s", closed.Code, closed.Body)
	}
	h.call("GET", "/me", phone.token, nil, 401)
	var email string
	var phoneDB *string
	var sessions []byte
	if err := h.pool.QueryRow(context.Background(), "SELECT email,phone_e164,auth_sessions FROM users WHERE id=$1", phone.id).Scan(&email, &phoneDB, &sessions); err != nil || phoneDB != nil || !strings.HasSuffix(email, "@anonymized.invalid") || string(sessions) != "{}" {
		t.Fatalf("deidentification: %s %v %s %v", email, phoneDB, sessions, err)
	}
}

func TestBusinessRBACRanchZoneAndLivestock(t *testing.T) {
	h := newHarness(t)
	owner := h.login("owner@example.com")
	admin := h.login("admin@example.com")
	operator := h.login("operator@example.com")
	viewer := h.login("viewer@example.com")
	outsider := h.login("outsider@example.com")
	ranch := h.ranch(owner)
	other := h.ranch(outsider)
	adminID := h.join(owner, admin, ranch, "admin")
	opID := h.join(owner, operator, ranch, "operator")
	if _, err := h.pool.Exec(t.Context(), `UPDATE ranch_members SET module_perms=$2::jsonb WHERE id=$1`, opID, `{"asset":{"level":"read"}}`); err != nil {
		t.Fatal(err)
	}
	h.join(admin, viewer, ranch, "viewer")
	for _, a := range []account{owner, admin, operator, viewer} {
		h.call("GET", root(ranch), a.token, nil, 200)
		h.call("GET", root(other), a.token, nil, 404)
	}
	h.call("GET", root(ranch)+"/members", viewer.token, nil, 403)
	h.call("PATCH", root(ranch)+"/members/"+adminID, admin.token, gin.H{"role": "operator"}, 403)
	h.call("DELETE", root(ranch)+"/members/"+adminID, admin.token, nil, 403)
	h.call("PATCH", root(ranch)+"/members/"+opID, admin.token, gin.H{"role": "admin"}, 403)
	h.call("PUT", root(ranch), admin.token, ranchInput(), 403)
	h.call("POST", root(ranch)+"/zones", viewer.token, gin.H{"name": "no"}, 403)
	h.call("POST", root(ranch)+"/zones", operator.token, gin.H{"name": "operator zone"}, 403)
	h.call("POST", root(ranch)+"/wool-batches", operator.token, gin.H{"device_id": p.ID(), "source_batch_id": 1, "name": "x"}, 403)
	h.call("POST", root(ranch)+"/wool-batches", viewer.token, gin.H{"device_id": p.ID(), "source_batch_id": 1, "name": "x"}, 403)
	h.call("GET", root(other)+"/zones", viewer.token, nil, 404)
	invalid := ranchInput()
	invalid["time_zone"] = "UTC+10"
	h.call("POST", "/ranches", owner.token, invalid, 400)
	invalid = ranchInput()
	invalid["state_code"] = "XX"
	h.call("POST", "/ranches", owner.token, invalid, 400)
	z := h.call("POST", root(ranch)+"/zones", owner.token, gin.H{"name": "北区"}, 201)
	h.check("Zone", z)
	zone := p.S(z, "id")
	if z["boundary_geojson"] != nil || p.I(z, "version") != 1 {
		t.Fatal("新建分区应当允许无边界", z)
	}
	device := h.device(owner, ranch, "WOOL-001")
	devicePath := root(ranch) + "/devices/" + device
	h.call("PATCH", devicePath, admin.token, gin.H{"zone_id": zone}, 200)
	h.call("DELETE", root(ranch)+"/zones/"+zone, owner.token, nil, 409)
	foreign := h.call("POST", root(other)+"/zones", outsider.token, gin.H{"name": "北区"}, 201)
	h.call("PATCH", devicePath, owner.token, gin.H{"zone_id": foreign["id"]}, 404)
	for _, a := range []account{viewer, operator} {
		h.call("PATCH", root(ranch)+"/zones/"+zone, a.token, gin.H{"name": "越权修改", "version": 1}, 403)
	}
	for _, coords := range []any{[][][]float64{{{150, -30}, {151, -29}, {150, -29}, {151, -30}, {150, -30}}}, [][][]float64{{{150, -30}, {151, -30}, {151, -29}, {150, -29}}}} {
		h.call("PATCH", root(ranch)+"/zones/"+zone, admin.token, gin.H{"version": 1, "boundary_geojson": gin.H{"type": "Polygon", "coordinates": coords}}, 400)
	}
	valid := gin.H{"type": "Polygon", "coordinates": [][][]float64{{{150, -30}, {151, -30}, {151, -29}, {150, -30}}}}
	h.call("PATCH", root(ranch)+"/zones/"+zone, admin.token, gin.H{"version": 1, "boundary_geojson": valid}, 200)
	conflict := h.call("PATCH", root(ranch)+"/zones/"+zone, owner.token, gin.H{"version": 1, "name": "覆盖"}, 409)
	if conflict["code"] != "VERSION_CONFLICT" {
		t.Fatal(conflict)
	}
	visible := h.array(root(ranch)+"/zones", viewer.token, "Zone")
	devices := h.array(root(ranch)+"/devices", viewer.token, "Device")
	if len(visible) != 1 || len(devices) != 1 {
		t.Fatal("跨牧场同名分区或设备列表不正确")
	}
	saved := visible[0].(map[string]any)
	if saved["id"] != zone || saved["name"] != "北区" || p.I(saved, "version") != 2 ||
		!bytes.Equal(p.JSON(saved["boundary_geojson"]), p.JSON(valid)) || devices[0].(map[string]any)["zone_id"] != zone {
		t.Fatal("补画及冲突后应保留已提交边界和设备归属", saved, devices)
	}
	h.call("PATCH", devicePath, owner.token, gin.H{"zone_id": nil}, 200)
	keep := h.call("PATCH", root(ranch)+"/zones/"+zone, owner.token, gin.H{"version": 2, "name": "改名"}, 200)
	if keep["boundary_geojson"] == nil {
		t.Fatal("omitted boundary lost")
	}
	h.call("PATCH", root(ranch)+"/zones/"+zone, owner.token, gin.H{"version": 3, "boundary_geojson": nil}, 200)
	flockBody := gin.H{"number": "0001", "name": "美利奴", "flock_type": "breeding", "breed": "Merino", "zone_id": zone, "quantity": 88, "health_status": "healthy", "status": "active"}
	f := h.call("POST", root(ranch)+"/flocks", admin.token, flockBody, 201)
	h.check("Flock", f)
	flock := p.S(f, "id")
	h.call("POST", root(ranch)+"/flocks", owner.token, flockBody, 409)
	flockBody["version"] = 1
	flockBody["status"] = "inactive"
	h.call("PUT", root(ranch)+"/flocks/"+flock, admin.token, flockBody, 200)
	h.call("PUT", root(ranch)+"/flocks/"+flock, owner.token, flockBody, 409)
	h.call("DELETE", root(ranch)+"/zones/"+zone, owner.token, nil, 409)
	h.call("DELETE", root(ranch), owner.token, nil, 409)
	h.call("POST", root(other)+"/flocks", outsider.token, flockBody, 404)
	h.call("PATCH", "/me", owner.token, gin.H{"active_ranch_id": ranch}, 200)
	h.call("DELETE", root(ranch)+"/members/"+opID, admin.token, nil, 204)
	h.call("GET", root(ranch), operator.token, nil, 404)
}

func TestBusinessConcurrentIdempotencyConflictsAndHistory(t *testing.T) {
	h := newHarness(t)
	a := h.login("ingest@example.com")
	ranch := h.ranch(a)
	device := h.device(a, ranch, "WOOL-001")
	const n = 12
	ids := make(chan string, n)
	errs := make(chan string, n)
	var wg sync.WaitGroup
	for i := 0; i < n; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			w := h.request("POST", root(ranch)+"/wool-batches", a.token, gin.H{"device_id": device, "source_batch_id": 1, "name": "同源"}, nil)
			if w.Code != 200 && w.Code != 201 {
				errs <- fmt.Sprintf("%d %s", w.Code, w.Body)
				return
			}
			v, e := contract.Decode(w.Body)
			if e != nil {
				errs <- e.Error()
				return
			}
			ids <- p.S(v, "id")
		}()
	}
	wg.Wait()
	close(ids)
	close(errs)
	for e := range errs {
		t.Fatal(e)
	}
	batch := ""
	for id := range ids {
		if batch != "" && id != batch {
			t.Fatal("split batch identity")
		}
		batch = id
	}
	recordID := p.ID()
	rec := boardRecord(recordID, "000000123", 1)
	statuses := make(chan string, n)
	for i := 0; i < n; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			w := h.request("POST", root(ranch)+"/wool-records:ingest", a.token, gin.H{"items": []any{item(device, batch, rec)}}, nil)
			v, e := contract.Decode(w.Body)
			if e != nil || w.Code != 200 {
				statuses <- "http error"
				return
			}
			statuses <- p.S(v["items"].([]any)[0].(map[string]any), "status")
		}()
	}
	wg.Wait()
	close(statuses)
	success, duplicates := 0, 0
	for status := range statuses {
		switch status {
		case "successful":
			success++
		case "duplicate":
			duplicates++
		default:
			t.Fatal(status)
		}
	}
	if success != 1 || duplicates != n-1 {
		t.Fatalf("success=%d duplicate=%d", success, duplicates)
	}
	changed := boardRecord(recordID, "000000123", 1)
	changed["mode"] = 2
	h.result(h.ingest(a, ranch, item(device, batch, changed)), 0, "rejected", "RECORD_CONFLICT")
	bad := boardRecord(p.ID(), "bad sheep", 1)
	good := boardRecord(p.ID(), "00002", 1)
	h.result(h.ingest(a, ranch, item(device, batch, bad), item(device, batch, good)), 0, "rejected", "VALIDATION_FAILED")
	var count int
	if err := h.pool.QueryRow(context.Background(), "SELECT count(*) FROM wool_records WHERE ranch_id=$1", ranch).Scan(&count); err != nil || count != 2 {
		t.Fatalf("partial commit count=%d %v", count, err)
	}
	h.call("PATCH", root(ranch)+"/wool-batches/"+batch, a.token, gin.H{"name": "人工改名"}, 200)
	resolved := h.call("POST", root(ranch)+"/wool-batches", a.token, gin.H{"device_id": device, "source_batch_id": 1, "name": "板端旧名称"}, 200)
	if resolved["name"] != "人工改名" {
		t.Fatal("overwrote manual name")
	}
	zone := h.call("POST", root(ranch)+"/zones", a.token, gin.H{"name": "引用区"}, 201)
	h.call("POST", root(ranch)+"/wool-batches", a.token, gin.H{"device_id": device, "source_batch_id": 1, "name": "x", "zone_id": zone["id"]}, 409)
	b := h.login("other-ingest@example.com")
	other := h.ranch(b)
	otherDevice := h.device(b, other, "WOOL-002")
	otherBatch := h.batch(b, other, otherDevice, 1, nil)
	h.result(h.ingest(b, other, item(otherDevice, otherBatch, rec)), 0, "rejected", "CONFLICT")
	h.call("GET", root(other)+"/wool-records/"+recordID, a.token, nil, 404)
	h.result(h.ingest(a, ranch, item(otherDevice, batch, boardRecord(p.ID(), "001", 1))), 0, "rejected", "NOT_FOUND")
	h.call("GET", root(ranch)+"/wool-records/"+recordID, a.token, nil, 200)
	page := h.call("GET", root(ranch)+"/wool-records?limit=1", a.token, nil, 200)
	if page["next_cursor"] == nil {
		t.Fatal("missing record cursor")
	}
	for _, v := range page["items"].([]any) {
		h.check("WoolRecord", v)
	}
	h.ingest(a, ranch, item(device, batch, boardRecord(p.ID(), "later", 1)))
	next := h.call("GET", root(ranch)+"/wool-records?limit=1&cursor="+url.QueryEscape(p.S(page, "next_cursor")), a.token, nil, 200)
	if next["next_cursor"] != nil || len(next["items"].([]any)) != 1 {
		t.Fatal("snapshot included new ingest", next)
	}
	h.call("GET", root(ranch)+"/wool-records?time_basis=invalid", a.token, nil, 400)
	sheep := h.call("GET", root(ranch)+"/sheep?animal_id=000000123", a.token, nil, 200)
	s := sheep["items"].([]any)[0].(map[string]any)
	if s["animal_id"] != "000000123" {
		t.Fatal(s)
	}
	f := h.call("POST", root(ranch)+"/flocks", a.token, gin.H{"number": "F1", "name": "new", "flock_type": "mixed", "breed": "Merino", "zone_id": nil, "quantity": 50, "health_status": "unknown", "status": "active"}, 201)
	h.call("PATCH", root(ranch)+"/sheep/"+p.S(s, "id"), a.token, gin.H{"flock_id": f["id"], "version": s["version"]}, 200)
	h.ingest(a, ranch, item(device, batch, boardRecord(p.ID(), "000000123", 1)))
	moved := h.call("GET", root(ranch)+"/sheep?animal_id=000000123", a.token, nil, 200)
	if moved["items"].([]any)[0].(map[string]any)["flock_id"] != f["id"] {
		t.Fatal("ingest changed current flock")
	}
	history := h.call("GET", root(ranch)+"/wool-records?flock_id="+p.S(f, "id"), a.token, nil, 200)
	if len(history["items"].([]any)) != 0 {
		t.Fatal("history followed current flock")
	}
	h.call("PATCH", root(ranch)+"/devices/"+device, a.token, gin.H{"status": "inactive"}, 200)
	h.call("GET", root(ranch)+"/wool-records/"+recordID, a.token, nil, 200)
}

func TestBusinessS3PhotoAndFeedbackLifecycle(t *testing.T) {
	h := newHarness(t)
	a := h.login("photo@example.com")
	ranch := h.ranch(a)
	device := h.device(a, ranch, "WOOL-001")
	batch := h.batch(a, ranch, device, 1, nil)
	id := p.ID()
	h.result(h.ingest(a, ranch, item(device, batch, boardRecord(id, "00009", 1))), 0, "successful", "")
	base := root(ranch) + "/wool-records/" + id
	h.call("GET", base+"/photos/0/download?variant=original", a.token, nil, 404)
	data := []byte("actual microscope photo bytes")
	sum := sha256.Sum256(data)
	hash := hex.EncodeToString(sum[:])
	body := gin.H{"photo_index": 0, "variant": "original", "content_type": "image/jpeg", "byte_size": len(data), "sha256": hash}
	upload := h.call("POST", base+"/photo-uploads", a.token, body, 201)
	h.check("SignedUpload", upload)
	again := h.call("POST", base+"/photo-uploads", a.token, body, 201)
	if upload["upload_id"] != again["upload_id"] {
		t.Fatal("resign changed upload identity")
	}
	complete := base + "/photo-uploads/" + p.S(upload, "upload_id") + "/complete"
	h.call("POST", complete, a.token, gin.H{"completion_token": upload["completion_token"]}, 409)
	h.put(upload, data)
	photo := h.call("POST", complete, a.token, gin.H{"completion_token": upload["completion_token"]}, 200)
	h.check("CloudPhoto", photo)
	h.call("POST", complete, a.token, gin.H{"completion_token": upload["completion_token"]}, 200)
	// 暂存对象在签名到期前被重传，也不能替换已验证图片。
	h.put(upload, bytes.Repeat([]byte("x"), len(data)))
	download := h.call("GET", base+"/photos/0/download?variant=original", a.token, nil, 200)
	res, err := http.Get(p.S(download, "download_url"))
	if err != nil {
		t.Fatal(err)
	}
	downloaded, err := io.ReadAll(res.Body)
	_ = res.Body.Close()
	if err != nil || res.StatusCode != 200 || !bytes.Equal(downloaded, data) {
		t.Fatalf("download %d %q %v", res.StatusCode, downloaded, err)
	}
	record := h.call("GET", base, a.token, nil, 200)
	h.check("WoolRecord", record)
	if strings.Contains(string(p.JSON(record)), "_object_key") {
		t.Fatal("private storage metadata leaked")
	}
	body["sha256"] = strings.Repeat("a", 64)
	h.call("POST", base+"/photo-uploads", a.token, body, 409)
	for _, tc := range []struct {
		name  string
		size  int
		sha   string
		bytes []byte
	}{{"size", len(data) + 1, hash, data}, {"sha", len(data), strings.Repeat("a", 64), data}} {
		up := h.call("POST", base+"/photo-uploads", a.token, gin.H{"photo_index": 1, "variant": "preview", "content_type": "image/png", "byte_size": tc.size, "sha256": tc.sha}, 201)
		// S3 兼容测试服务允许注入损坏对象；完整性由业务服务独立实查。
		parsed, _ := url.Parse(p.S(up, "upload_url"))
		key := strings.TrimPrefix(parsed.Path, "/phase1-test/")
		if err := h.storage.Put(context.Background(), key, bytes.NewReader(tc.bytes), int64(len(tc.bytes)), "image/png"); err != nil {
			t.Fatal(err)
		}
		h.call("POST", base+"/photo-uploads/"+p.S(up, "upload_id")+"/complete", a.token, gin.H{"completion_token": up["completion_token"]}, 409)
	}
	fb := h.call("POST", "/me/feedback-uploads", a.token, gin.H{"content_type": "image/png", "byte_size": len(data), "sha256": hash}, 201)
	h.put(fb, data)
	h.call("POST", "/me/feedback", a.token, gin.H{"message": "同步反馈", "locale": "zh-CN", "attachments": []any{gin.H{"upload_id": fb["upload_id"], "completion_token": fb["completion_token"]}}}, 201)
	other := h.login("photo-other@example.com")
	h.call("POST", "/me/feedback", other.token, gin.H{"message": "越权", "locale": "zh-CN", "attachments": []any{gin.H{"upload_id": fb["upload_id"], "completion_token": fb["completion_token"]}}}, 404)
}
func (h *harness) put(upload map[string]any, data []byte) {
	h.t.Helper()
	u, _ := url.Parse(p.S(upload, "upload_url"))
	signed := u.Query().Get("X-Amz-SignedHeaders")
	for _, name := range []string{"content-length", "content-type", "x-amz-checksum-sha256"} {
		if !strings.Contains(signed, name) {
			h.t.Fatalf("unsigned constraint %s: %s", name, signed)
		}
	}
	req, err := http.NewRequest("PUT", u.String(), bytes.NewReader(data))
	if err != nil {
		h.t.Fatal(err)
	}
	for k, v := range upload["headers"].(map[string]any) {
		req.Header.Set(k, v.(string))
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		h.t.Fatal(err)
	}
	raw, _ := io.ReadAll(res.Body)
	_ = res.Body.Close()
	if res.StatusCode != 200 {
		h.t.Fatalf("PUT %d %s", res.StatusCode, raw)
	}
}

func TestTemporarySamplesAndEarTags(t *testing.T) {
	h := newHarness(t)
	a := h.login("samples@example.com")
	ranch := h.ranch(a)
	device := h.device(a, ranch, "WOOL-001")
	batch := h.batch(a, ranch, device, 1, nil)
	get := func(path string) map[string]any { return h.call("GET", root(ranch)+path, a.token, nil, 200) }
	rows := func(path string) []any { return get(path)["items"].([]any) }
	invalid := boardRecord(p.ID(), "TMP-INVALID", 2)
	delete(invalid, "source")
	h.result(h.ingest(a, ranch, item(device, batch, invalid)), 0, "rejected", "VALIDATION_FAILED")
	first := p.ID()
	for i, source := range []int{2, 2, 2, 0, 1} {
		rec := boardRecord(p.ID(), "000017", 1)
		rec["source"] = source
		if i == 0 {
			rec["record_id"] = first
		}
		if i == 1 {
			rec["retest_group"] = first
			rec["retest_number"] = 1
		}
		if i == 2 {
			rec["animal_id"] = "TMP-2"
		}
		it := item(device, batch, rec)
		h.result(h.ingest(a, ranch, it), 0, "successful", "")
		h.result(h.ingest(a, ranch, it), 0, "duplicate", "")
		if i == 2 || i == 4 {
			tags := i/2 - 1
			b := rows("/wool-batches")[0].(map[string]any)
			d := get("/dashboard")
			if len(rows("/sheep")) != tags || p.I(b, "animal_count") != int64(tags) || p.I(b, "temporary_count") != 3 || p.I(b, "record_count") != int64(i+1) || p.I(d, "sheep_count") != int64(tags) || p.I(d, "temporary_count_30d") != 3 || p.I(d, "animal_count_30d") != int64(tags) {
				t.Fatal(b, d)
			}
			if i == 2 {
				if get("/wool-records/" + first)["sheep_id"] != nil {
					t.Fatal("temporary record exposed internal sheep reference")
				}
				var id string
				if err := h.pool.QueryRow(context.Background(), "SELECT sheep_id::text FROM wool_records WHERE ranch_id=$1 AND record_id=$2", ranch, first).Scan(&id); err != nil {
					t.Fatal(err)
				}
				h.call("PATCH", root(ranch)+"/sheep/"+id, a.token, gin.H{"version": 1, "flock_id": nil}, 404)
			}
		}
	}
	if len(rows("/wool-records?animal_id=000017")) != 2 || len(rows("/wool-records?identity=temporary")) != 3 || len(rows("/wool-records?identity=tagged&limit=1")) != 1 || len(rows("/wool-records?identity=temporary&related_to="+first)) != 2 {
		t.Fatal("source filtering")
	}
	otherDevice := h.device(a, ranch, "WOOL-002")
	otherBatch := h.batch(a, ranch, otherDevice, 1, nil)
	repeated := boardRecord(p.ID(), "TMP-2", 1)
	repeated["source"] = 2
	repeated["retest_group"] = first
	h.result(h.ingest(a, ranch, item(otherDevice, otherBatch, repeated)), 0, "successful", "")
	if len(rows("/wool-records?identity=temporary")) != 4 || len(rows("/wool-records?identity=temporary&related_to="+first)) != 2 || len(rows("/sheep")) != 1 {
		t.Fatal("same temporary id crossed device/batch isolation")
	}

	h.call("GET", root(ranch)+"/wool-records?identity=bad", a.token, nil, 400)
	h.call("GET", root(ranch)+"/wool-records?related_to="+first, a.token, nil, 400)
}

func TestWoolBatchAttributionHistory(t *testing.T) {
	h := newHarness(t)
	a := h.login("attribution@example.com")
	ranch := h.ranch(a)
	device := h.device(a, ranch, "WOOL-001")
	call := func(method, path string, body any, status int) map[string]any {
		return h.call(method, root(ranch)+path, a.token, body, status)
	}
	rows := func(path string) []any { return call("GET", path, nil, 200)["items"].([]any) }
	zone := func(name string) string { return p.S(call("POST", "/zones", gin.H{"name": name}, 201), "id") }
	north, south := zone("北区"), zone("南区")
	flock := func(name, zone string) gin.H {
		return gin.H{"number": name, "name": name, "flock_type": "mixed", "breed": "Merino", "zone_id": zone, "quantity": 200, "health_status": "unknown", "status": "active"}
	}
	body := flock("A", north)
	A := p.S(call("POST", "/flocks", body, 201), "id")
	B := p.S(call("POST", "/flocks", flock("B", south), 201), "id")
	measure := func(batch string, n int, tag string, source int) string {
		id := p.ID()
		rec := boardRecord(id, tag, n)
		rec["source"] = source
		h.result(h.ingest(a, ranch, item(device, batch, rec)), 0, "successful", "")
		return id
	}
	first := h.batch(a, ranch, device, 1, gin.H{"flock_id": A})
	one := measure(first, 1, "000017", 0)
	sheep := func(tag string) map[string]any { return rows("/sheep?animal_id=" + tag)[0].(map[string]any) }
	s := sheep("000017")
	if s["flock_id"] != A {
		t.Fatal(s)
	}
	call("PATCH", "/sheep/"+p.S(s, "id"), gin.H{"version": s["version"], "flock_id": B}, 200)
	second := h.batch(a, ranch, device, 2, gin.H{"flock_id": B, "zone_id": south})
	two := measure(second, 2, "000017", 1)
	call("PATCH", "/devices/"+device, gin.H{"zone_id": south}, 200)
	call("PATCH", "/wool-batches/"+first, gin.H{"name": "云端改名"}, 200)
	body["zone_id"], body["version"] = south, 1
	call("PUT", "/flocks/"+A, body, 200)
	retry := gin.H{"device_id": device, "source_batch_id": 1, "name": "旧名"}
	retry["flock_id"] = B
	if out := call("POST", "/wool-batches", retry, 409); out["code"] != "BATCH_CONTEXT_CONFLICT" {
		t.Fatal(out)
	}
	retry["flock_id"] = nil
	call("POST", "/wool-batches", retry, 409)
	delete(retry, "flock_id")
	if b := call("POST", "/wool-batches", retry, 200); b["name"] != "云端改名" || b["flock_id"] != A || b["zone_id"] != north {
		t.Fatal(b)
	}
	for _, id := range []string{A, B} {
		f := call("GET", "/flocks/"+id, nil, 200)
		want := 1
		tags := 1
		if id == A {
			want = 1
			tags = 0
		}
		if p.I(f, "quantity") != 200 || p.I(f, "test_count") != int64(want) || p.I(f, "tag_count") != int64(tags) {
			t.Fatal(f)
		}
	}
	if sheep("000017")["flock_id"] != B || len(rows("/wool-records?animal_id=000017")) != 2 {
		t.Fatal("current flock or tag history changed")
	}
	for query, id := range map[string]string{"flock_id=" + A: one, "flock_id=" + B: two, "zone_id=" + north: one, "zone_id=" + south: two} {
		got := rows("/wool-records?" + query)
		if len(got) != 1 || got[0].(map[string]any)["record_id"] != id || got[0].(map[string]any)["current_flock_id"] != B {
			t.Fatal(query, len(got))
		}
	}
}

func TestWoolBatchInvalidAndOptionalAttribution(t *testing.T) {
	h := newHarness(t)
	a := h.login("optional@example.com")
	ranch := h.ranch(a)
	d := h.device(a, ranch, "WOOL-001")
	call := func(method, path string, body any, status int) map[string]any {
		return h.call(method, root(ranch)+path, a.token, body, status)
	}
	z := call("POST", "/zones", gin.H{"name": "North"}, 201)["id"]
	f := gin.H{"number": "A", "name": "A", "flock_type": "mixed", "breed": "Merino", "zone_id": z, "quantity": 200, "health_status": "unknown", "status": "active"}
	id := p.S(call("POST", "/flocks", f, 201), "id")
	plain := h.batch(a, ranch, d, 1, nil)
	onlyZone := h.batch(a, ranch, d, 2, gin.H{"zone_id": z})
	grouped := h.batch(a, ranch, d, 3, gin.H{"flock_id": id})
	for i, batch := range []string{plain, onlyZone, grouped} {
		rec := boardRecord(p.ID(), "000018", i+1)
		h.result(h.ingest(a, ranch, item(d, batch, rec)), 0, "successful", "")
	}
	temp := boardRecord(p.ID(), "000019", 3)
	temp["source"] = 2
	h.result(h.ingest(a, ranch, item(d, grouped, temp)), 0, "successful", "")
	temporary := call("GET", "/wool-records?identity=temporary&flock_id="+id, nil, 200)["items"].([]any)
	if len(temporary) != 1 {
		t.Fatal("temporary sample missing from grouped report")
	}
	row := temporary[0].(map[string]any)
	if row["current_flock_id"] != nil || row["sheep_id"] != nil || row["batch_flock_id"] != id || row["batch_zone_id"] != z {
		t.Fatal("sample must only inherit batch links")
	}
	sheep := call("GET", "/sheep", nil, 200)["items"].([]any)
	if len(sheep) != 1 || sheep[0].(map[string]any)["flock_id"] != nil {
		t.Fatal(sheep)
	}
	for _, v := range call("GET", "/wool-batches", nil, 200)["items"].([]any) {
		b := v.(map[string]any)
		if (b["id"] != grouped && b["flock_id"] != nil) || (b["id"] == onlyZone && b["zone_id"] != z) || (b["id"] == plain && b["zone_id"] != nil) {
			t.Fatal(b)
		}
	}
	for _, badZone := range []any{p.ID(), nil} {
		bad := gin.H{"device_id": d, "source_batch_id": 4, "name": "stale", "flock_id": id, "zone_id": badZone}
		if got := call("POST", "/wool-batches", bad, 409); got["code"] != "BATCH_CONTEXT_INVALID" {
			t.Fatal(got)
		}
	}
	f["version"], f["status"] = 1, "inactive"
	call("PUT", "/flocks/"+id, f, 200)
	stale := gin.H{"device_id": d, "name": "retry", "source_batch_id": 4, "flock_id": id}
	if out := call("POST", "/wool-batches", stale, 409); out["code"] != "BATCH_CONTEXT_INVALID" {
		t.Fatal(out)
	}
	delete(stale, "flock_id")
	call("POST", "/wool-batches", stale, 201)
}
