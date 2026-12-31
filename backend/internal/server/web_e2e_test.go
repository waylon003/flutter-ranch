//go:build web_e2e

package server

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base32"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"math"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/johannesboyne/gofakes3"
	"github.com/johannesboyne/gofakes3/backend/s3mem"
	p "moxton-ranch/backend/internal/platform"
)

type browserStorage struct {
	p.ObjectStorage
	apk p.ObjectStorage
}

func (s browserStorage) PresignGet(ctx context.Context, key string, ttl time.Duration) (string, error) {
	if strings.HasPrefix(key, "verified/releases/") {
		return s.apk.PresignGet(ctx, key, ttl)
	}
	return s.ObjectStorage.PresignGet(ctx, key, ttl)
}

// 仅供 apps/web_admin 的浏览器验收。真实路由、临时 PostgreSQL schema、私有测试桶。
// 不注册测试登录路由，所有账号、角色和媒体都通过原有接口创建。
func TestWebWorkspace(t *testing.T) {
	dir := os.Getenv("MOXTON_WEB_FIXTURE_DIR")
	if dir == "" || os.Getenv("TEST_DATABASE_URL") == "" {
		t.Fatal("browser fixture requires MOXTON_WEB_FIXTURE_DIR and TEST_DATABASE_URL")
	}
	bucket := gofakes3.New(s3mem.New(), gofakes3.WithAutoBucket(true)).Server()
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		origin, _ := os.ReadFile(filepath.Join(dir, "web.origin"))
		if p.CORS(w, r, []string{string(origin)}, true) {
			return
		}
		bucket.ServeHTTP(w, r)
	})
	s3 := httptest.NewServer(handler)
	defer s3.Close()
	storage, err := p.NewS3(p.S3Config{Endpoint: strings.TrimPrefix(s3.URL, "http://"), AccessKey: "web-test-access", SecretKey: "web-test-secret", Bucket: "phase1-test", Region: "ap-southeast-2", PathStyle: true})
	if err != nil {
		t.Fatal(err)
	}
	operations := os.Getenv("MOXTON_WEB_SUITE") == "admin"
	var h *harness
	var adminToken string
	if operations {
		// 仅本地验收使用同一临时桶的 TLS 下载入口，保持 APK 对 HTTPS 的要求。
		downloads := httptest.NewTLSServer(handler)
		defer downloads.Close()
		secure, err := p.NewS3(p.S3Config{Endpoint: strings.TrimPrefix(downloads.URL, "https://"), Secure: true, AccessKey: "web-test-access", SecretKey: "web-test-secret", Bucket: "phase1-test", Region: "ap-southeast-2", PathStyle: true})
		if err != nil {
			t.Fatal(err)
		}
		h, adminToken = adminHarness(t, func(o *Options) { o.Storage = browserStorage{storage, secure} })
	} else {
		h = configuredHarness(t, func(o *Options) { o.Storage = storage })
	}
	owner := h.login("owner@example.test")
	viewer := h.login("viewer@example.test")
	operator := h.login("operator@example.test")
	manager := h.login("manager@example.test")
	guest := h.login("guest@example.test")
	input := ranchInput()
	input["name"] = "Glenwood Station"
	input["longitude"], input["latitude"] = 151.582, -30.562
	ranch := p.S(h.call("POST", "/ranches", owner.token, input, 201)["ranch"].(map[string]any), "id")
	input["name"] = "Riverbend"
	h.call("POST", "/ranches", owner.token, input, 201)
	h.call("PATCH", "/me", owner.token, gin.H{"active_ranch_id": ranch}, 200)
	h.join(owner, viewer, ranch, "viewer")
	h.join(owner, operator, ranch, "operator")
	h.join(owner, manager, ranch, "admin")
	base := root(ranch)
	analyzer := h.device(owner, ranch, "WOOL-001")
	if operations {
		polygon := gin.H{"type": "Polygon", "coordinates": [][][]float64{{{151.58, -30.56}, {151.585, -30.56}, {151.585, -30.565}, {151.58, -30.565}, {151.58, -30.56}}}}
		zone := h.call("POST", base+"/zones", owner.token, gin.H{"name": "South Paddock", "boundary_geojson": polygon}, 201)
		h.call("PATCH", base+"/devices/"+analyzer, owner.token, gin.H{"zone_id": zone["id"]}, 200)
	}
	batch := h.batch(owner, ranch, analyzer, 1, nil)
	recID := p.ID()
	record := boardRecord(recID, "000731", 1)
	bins := make([]uint32, 31)
	copy(bins[15:], []uint32{1, 2, 3, 5, 8, 10, 8, 5, 3, 2, 1})
	stats := record["stats"].(gin.H)
	stats["bins"], stats["points"], stats["minimum"], stats["maximum"] = bins, 48, 15, 26
	dist := make([]uint32, 256)
	copy(dist, bins)
	record["distribution"].(gin.H)["bins"] = dist
	h.result(h.ingest(owner, ranch, item(analyzer, batch, record)), 0, "successful", "")
	livestock := !operations && os.Getenv("MOXTON_E2E_LIVESTOCK") == "1"
	if livestock {
		flock := h.call("POST", base+"/flocks", owner.token, gin.H{"name": "A 群", "number": "A-01", "breed": "Merino", "flock_type": "mixed", "quantity": 200, "zone_id": nil, "health_status": "healthy", "status": "active"}, 201)
		sampled := h.batch(owner, ranch, analyzer, 2, gin.H{"flock_id": flock["id"]})
		for i := 0; i < 50; i++ {
			rec := boardRecord(p.ID(), "TMP-"+time.Unix(int64(i), 0).UTC().Format("150405"), 2)
			rec["source"] = 2
			h.result(h.ingest(owner, ranch, item(analyzer, sampled, rec)), 0, "successful", "")
		}
	}
	var temporaryGroup string
	for i := 0; i < 26; i++ {
		animal, source := "T"+time.Unix(int64(i), 0).UTC().Format("150405"), 1
		record := boardRecord(p.ID(), animal, 1)
		switch i {
		case 0:
			animal, source, temporaryGroup = "TMP-DEMO-1", 2, record["record_id"].(string)
		case 1:
			animal, source = "TMP-DEMO-1", 2
			record["retest_group"] = temporaryGroup
			record["retest_number"] = 1
		case 2:
			animal, source = "TMP-DEMO-2", 2
		case 3:
			animal = "000731"
		}
		record["animal_id"], record["source"] = animal, source
		h.result(h.ingest(owner, ranch, item(analyzer, batch, record)), 0, "successful", "")
	}
	data := testMicrograph(t)
	photos := base + "/wool-records/" + recID + "/photo-uploads"
	for _, variant := range []string{"preview", "original"} {
		up := h.call("POST", photos, owner.token, gin.H{"photo_index": 0, "variant": variant, "content_type": "image/png", "byte_size": len(data), "sha256": p.Digest(string(data))}, 201)
		h.put(up, data)
		h.call("POST", photos+"/"+p.S(up, "upload_id")+"/complete", owner.token, gin.H{"completion_token": up["completion_token"]}, 200)
	}
	if os.Getenv("MOXTON_E2E_MAP_TRANSFERS") == "1" {
		for i, name := range []string{"North", "South"} {
			x := 151.578 + 0.004*float64(i)
			polygon := gin.H{"type": "Polygon", "coordinates": [][][]float64{{{x, -30.56}, {x + 0.0038, -30.56}, {x + 0.0038, -30.564}, {x, -30.564}, {x, -30.56}}}}
			zone := h.call("POST", base+"/zones", owner.token, gin.H{"name": name, "area_ha": 2, "target_dse_per_ha": 8, "boundary_geojson": polygon}, 201)
			body := flockInput(name, 20)
			body["zone_id"] = zone["id"]
			body["dse_per_head"] = 1
			f := h.call("POST", base+"/flocks", owner.token, body, 201)
			inv := assetRoot(ranch) + "/inventories"
			product := h.call("POST", inv, owner.token, gin.H{"name": name, "category": "FEED", "unit": "kg", "remaining_qty": 10, "meat_whp_days": 7}, 201)
			kind, target := "FLOCK", f["id"]
			if i == 1 {
				kind, target = "ZONE", zone["id"]
			}
			h.call("POST", inv+"/"+p.S(product, "id")+"/apply", owner.token, gin.H{"target_type": kind, "target_id": target, "applied_date": time.Now().UTC().Format(time.DateOnly), "quantity_used": 1}, 201)
		}
	}
	camera := p.S(h.call("POST", base+"/devices", owner.token, gin.H{"name": "East Gate", "device_sn": "CAM-002", "product_type": "ai_camera"}, 201), "id")
	sessions := base + "/devices/" + camera + "/camera-sessions"
	start := time.Now().Add(-time.Hour).UnixMilli()
	h.call("POST", sessions, owner.token, gin.H{"session_id": 26, "started_at_ms": 0, "ended_at_ms": 0, "total": nil}, 200)
	session := h.call("POST", sessions, owner.token, gin.H{"session_id": 27, "started_at_ms": start, "ended_at_ms": start + 3000, "total": 18}, 200)
	if os.Getenv("MOXTON_WEB_SUITE") != "m1" {
		video, err := os.ReadFile(filepath.Join(dir, "fixture.mp4"))
		if err != nil {
			t.Fatal(err)
		}
		sum := sha256.Sum256(video)
		videos := sessions + "/" + p.S(session, "id") + "/video-uploads"
		signed := h.call("POST", videos, owner.token, gin.H{"source_video_id": 1, "duration_ms": 3000, "count_total": 18, "byte_size": len(video), "sha256": hex.EncodeToString(sum[:])}, 200)
		h.put(signed, video)
		h.call("POST", videos+"/"+p.S(signed, "upload_id")+"/complete", owner.token, gin.H{"completion_token": signed["completion_token"]}, 200)
	}
	if operations {
		feedback := h.call("POST", "/me/feedback-uploads", owner.token, gin.H{"content_type": "image/png", "sha256": p.Digest(string(data)), "byte_size": len(data)}, 201)
		h.put(feedback, data)
		h.call("POST", "/me/feedback", owner.token, gin.H{
			"message": "East Gate 数羊仪回放需要帮助", "category": "hardware", "locale": "zh-CN",
			"attachments": []gin.H{{"upload_id": feedback["upload_id"], "completion_token": feedback["completion_token"]}},
		}, 201)
		h.call("POST", adminRoot+"/legal-documents", adminToken, gin.H{
			"version": "fixture-1", "documents": []gin.H{{"locale": "en-AU", "terms_markdown": "Terms 1", "privacy_markdown": "Privacy 1"}},
		}, 201)
	}
	h.clock.Add(int64(61 * time.Second))
	for _, a := range []account{owner, manager, operator, viewer, guest} {
		ch := h.challenge(a.email, "reset_password")
		h.call("POST", "/auth/password-reset", "", gin.H{"challenge_id": ch["challenge_id"], "code": h.sender.code(a.email), "new_password": "workspace-fixture-2026"}, 204)
	}
	h.clock.Add(int64(61 * time.Second))
	if operations {
		// 浏览器套件在临时目录中模拟验证器，时间与测试时钟保持一致。
		if err := os.WriteFile(filepath.Join(dir, "factor"), []byte(fmt.Sprintf("%d %s", time.Unix(0, h.clock.Load()).Unix()/30, base32.StdEncoding.EncodeToString(h.seeds["manager@example.com"]))), 0600); err != nil {
			t.Fatal(err)
		}
	}
	web := httptest.NewServer(h.router)
	defer web.Close()
	if err := os.WriteFile(filepath.Join(dir, "server.url"), []byte(web.URL), 0600); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(40 * time.Minute)
	var advanced bool
	delivered := map[string]string{}
	previousReset := h.sender.code("owner@example.test")
	for time.Now().Before(deadline) {
		if operations && !advanced {
			if _, err := os.Stat(filepath.Join(dir, "advance-clock")); err == nil {
				h.clock.Add(int64(16 * time.Minute))
				if operations {
					raw := fmt.Sprintf("%d %s", time.Unix(0, h.clock.Load()).Unix()/30, base32.StdEncoding.EncodeToString(h.seeds["manager@example.com"]))
					if err := os.WriteFile(filepath.Join(dir, "factor"), []byte(raw), 0600); err != nil {
						t.Fatal(err)
					}
				}
				advanced = true
				if err := os.WriteFile(filepath.Join(dir, "clock-ready"), []byte("ok"), 0600); err != nil {
					t.Fatal(err)
				}
			}
		}
		if _, err := os.Stat(filepath.Join(dir, "done")); err == nil {
			if _, err := os.Stat(filepath.Join(dir, "browser-passed")); err == nil {
				if operations {
					checkOperations(h, base, h.adminLogin("manager@example.com"))
				} else if !livestock && os.Getenv("MOXTON_WEB_SUITE") != "m1" {
					checkWebWrites(h, base)
				}
			}
			return
		}
		// 只传递本次隔离测试账号的开发验证码给本机脚本。
		for _, name := range []string{"onboarding", "invited"} {
			if code := h.sender.code(name + "@example.test"); code != "" && code != delivered[name] {
				if err := os.WriteFile(filepath.Join(dir, name+".code"), []byte(code), 0600); err != nil {
					t.Fatal(err)
				}
				delivered[name] = code
			}
		}
		if code := h.sender.code("owner@example.test"); code != "" && code != previousReset {
			if err := os.WriteFile(filepath.Join(dir, "reset.code"), []byte(code), 0600); err != nil {
				t.Fatal(err)
			}
			previousReset = code
		}
		time.Sleep(150 * time.Millisecond)
	}
	t.Fatal("browser fixture timed out")
}

func checkOperations(h *harness, base, token string) {
	h.t.Helper()
	version := h.call("GET", "/system/app-version", "", nil, 200)
	if len(version) != 5 || version["latest_version"] != "1.1.0" || version["force_update"] != false {
		h.t.Fatal("版本回滚结果不符合 App 契约")
	}
	for _, lang := range []string{"zh-CN", "en-AU"} {
		if doc := h.call("GET", "/system/legal?locale="+lang, "", nil, 200); doc["version"] != "fixture-1" {
			h.t.Fatal("双语法务回滚失败")
		}
	}
	dash := h.call("GET", adminRoot+base, token, nil, 200)["dashboard"].(map[string]any)
	if p.I(dash, "wool_records_30d") != 27 {
		h.t.Fatal("售后解绑后历史测毛记录丢失")
	}
	for _, op := range []string{"importRegistry", "updateRegistry", "unbindDevice", "adminWoolDownload", "adminVideoDownload", "adminAttachmentDownload", "updateFeedback", "maintainCustomer", "createAdmin", "updateAdmin", "createLegal", "activateLegal", "signApk", "createRelease", "activateRelease", "adminLogout", "adminRefresh"} {
		log := h.call("GET", adminRoot+"/audit-logs?action="+op, token, nil, 200)
		if p.I(log, "total") == 0 {
			h.t.Fatalf("缺少审计操作 %s", op)
		}
	}
	h.t.Log("通过 版本五字段、双语回滚、解绑保历史、17 类审计核对")
}

// 另开一个 App API 会话读取 Web 写入，不复用浏览器缓存或数据库直查。
func checkWebWrites(h *harness, base string) {
	h.t.Helper()
	// 浏览器刚重置过密码，用新密码独立登录，避免在验证码冷却期内重复申请。
	app := h.passwordLogin("owner@example.test", "workspace-fixture-2026")
	profile := h.call("GET", "/me", app.token, nil, 200)
	if profile["display_name"] != "Ranch Owner" {
		h.t.Fatal("App 接口未读到更新后的个人资料")
	}
	zones := h.array(base+"/zones", app.token, "Zone")
	if len(zones) != 1 || zones[0].(map[string]any)["name"] != "South Creek" || zones[0].(map[string]any)["boundary_geojson"] == nil {
		h.t.Fatal("App 接口未读到 Web 保存的分区")
	}
	flocks := h.array(base+"/flocks", app.token, "Flock")
	sheep := h.call("GET", base+"/sheep?animal_id=000731", app.token, nil, 200)["items"].([]any)
	var merinos, counted map[string]any
	for _, value := range flocks {
		flock := value.(map[string]any)
		switch flock["number"] {
		case "F-01":
			merinos = flock
		case "M1-WEB-01":
			counted = flock
		}
	}
	if len(flocks) != 2 || merinos["status"] != "inactive" || len(sheep) != 1 ||
		sheep[0].(map[string]any)["flock_id"] != merinos["id"] || counted["quantity"] != json.Number("18") {
		h.t.Fatal("App 接口未读到调群与停用结果")
	}
	batches := h.call("GET", base+"/wool-batches", app.token, nil, 200)["items"].([]any)
	results := h.call("GET", base+"/wool-records?animal_id=000731", app.token, nil, 200)["items"].([]any)
	hasUploadedPhotos := false
	for _, row := range results {
		if len(row.(map[string]any)["photos"].([]any)) == 3 {
			hasUploadedPhotos = true
		}
	}
	if len(batches) != 1 || batches[0].(map[string]any)["name"] != "Autumn 2026" || len(results) != 2 || !hasUploadedPhotos {
		h.t.Fatal("App 接口未读到批次改名和新增照片")
	}
	h.t.Log("通过 独立 App API 会话回读分区、调群、停用、测毛批次与上传照片")
}

func testMicrograph(t *testing.T) []byte {
	t.Helper()
	img := image.NewGray(image.Rect(0, 0, 480, 300))
	for y := 0; y < 300; y++ {
		for x := 0; x < 480; x++ {
			shade := 210 + (x*13+y*19)%18
			for i := 0; i < 6; i++ {
				d := math.Abs(float64(y) - float64(i*63) + 36 - 0.14*float64(x) - 12*math.Sin(float64(x+i*90)/90))
				if d < 11 {
					shade = 152 + int(d)*4
				}
				if math.Abs(d-10) < 1.5 {
					shade = 55
				}
			}
			img.SetGray(x, y, color.Gray{Y: uint8(shade)})
		}
	}
	var b bytes.Buffer
	if err := png.Encode(&b, img); err != nil {
		t.Fatal(err)
	}
	return b.Bytes()
}
