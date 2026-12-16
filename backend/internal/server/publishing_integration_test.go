package server

import (
	"context"
	"io"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/johannesboyne/gofakes3"
	"github.com/johannesboyne/gofakes3/backend/s3mem"
	p "moxton-ranch/backend/internal/platform"
)

// 同一私有桶提供本机 HTTP 直传与独立 HTTPS 下载域名。
type releaseStorage struct {
	p.ObjectStorage
	download p.ObjectStorage
}

func (s releaseStorage) PresignGet(ctx context.Context, key string, ttl time.Duration) (string, error) {
	return s.download.PresignGet(ctx, key, ttl)
}

func TestPlatformReleaseFallbackPrivateAPKAndRollback(t *testing.T) {
	fake := gofakes3.New(s3mem.New(), gofakes3.WithAutoBucket(true))
	httpServer := httptest.NewServer(fake.Server())
	defer httpServer.Close()
	httpsServer := httptest.NewTLSServer(fake.Server())
	defer httpsServer.Close()
	storage := func(endpoint string, secure bool) p.ObjectStorage {
		s, err := p.NewS3(p.S3Config{Endpoint: strings.Split(endpoint, "://")[1], AccessKey: "test-access", SecretKey: "test-secret", Bucket: "phase1-test", Region: "ap-southeast-2", PathStyle: true, Secure: secure})
		if err != nil {
			t.Fatal(err)
		}
		return s
	}
	h, token := adminHarness(t, func(o *Options) {
		o.Storage = releaseStorage{storage(httpServer.URL, false), storage(httpsServer.URL, true)}
	})
	for k, v := range map[string]string{"APP_LATEST_VERSION": "1.0", "APP_FORCE_UPDATE": "false", "APP_ANDROID_DOWNLOAD_URL": "https://example.com/old.apk", "APP_ANDROID_SHA256": strings.Repeat("0", 64), "APP_IOS_STORE_URL": "https://example.com/app"} {
		t.Setenv(k, v)
	}
	version := func(expected string) string {
		t.Helper()
		v := h.call("GET", "/system/app-version", "", nil, 200)
		if len(v) != 5 || v["latest_version"] != expected {
			t.Fatal(v)
		}
		return p.S(v, "android_download_url")
	}
	version("1.0")
	path := adminRoot + "/app-releases"
	body := gin.H{"version": "2.0", "force_update": true, "android_download_url": "https://example.com/new.apk", "android_sha256": strings.Repeat("a", 64), "ios_store_url": "https://example.com/app", "release_notes_zh": "外链发版"}
	external := h.call("POST", path, token, body, 201)
	version("1.0")
	activate := func(release map[string]any) {
		t.Helper()
		h.call("POST", path+"/"+p.S(release, "id")+"/activate", token, nil, 200)
	}
	activate(external)
	if external["published_by_name"] == nil {
		t.Fatal(external)
	}
	h.call("GET", path+"?active_first=true", token, nil, 200)
	if version("2.0") != body["android_download_url"] {
		t.Fatal("external URL")
	}
	data := []byte("signed APK test data")
	hash := p.Digest(string(data))
	up := h.call("POST", path+"/apk-uploads", token, gin.H{"content_type": "application/vnd.android.package-archive", "byte_size": len(data), "sha256": hash}, 201)
	body["apk_upload"] = gin.H{"upload_id": up["upload_id"], "completion_token": up["completion_token"]}
	body["version"] = "3.0"
	h.call("POST", path, token, body, 400)
	delete(body, "android_download_url")
	h.call("POST", path, token, body, 409)
	body["android_sha256"] = hash
	h.call("POST", path, token, body, 409)
	h.put(up, data)
	private := h.call("POST", path, token, body, 201)
	if private["has_private_apk"] != true {
		t.Fatal(private)
	}
	h.put(up, []byte(strings.Repeat("x", len(data))))
	activate(private)
	url := version("3.0")
	if !strings.HasPrefix(url, "https://") || !strings.Contains(url, "verified/releases/") || !strings.Contains(url, "X-Amz-Signature=") {
		t.Fatal("missing HTTPS signature")
	}
	res, err := httpsServer.Client().Get(url)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	raw, err := io.ReadAll(res.Body)
	if err != nil || string(raw) != string(data) {
		t.Fatal("verified APK changed")
	}
	activate(external)
	version("2.0")
	if v := h.call("GET", path, token, nil, 200); p.I(v, "total") != 2 || strings.Contains(string(p.JSON(v)), "android_object_key") {
		t.Fatal(v)
	}
}

func TestPlatformAtomicLegalVersionsAndLogin(t *testing.T) {
	h, token := adminHarness(t, nil)
	path := adminRoot + "/legal-documents"
	check := func(version string) {
		t.Helper()
		for _, locale := range []string{"zh-CN", "en-AU"} {
			doc := h.call("GET", "/system/legal?locale="+locale, "", nil, 200)
			if doc["version"] != version || (version != "2026-12-10" && doc["terms_markdown"] != version+locale) {
				t.Fatal(doc)
			}
		}
	}
	create := func(version string, locales ...string) {
		t.Helper()
		docs := []any{}
		for _, locale := range locales {
			docs = append(docs, gin.H{"locale": locale, "privacy_markdown": "隐私", "terms_markdown": version + locale})
		}
		h.call("POST", path, token, gin.H{"version": version, "documents": docs}, 201)
	}
	check("2026-12-10")
	create("v1", "en-AU", "zh-CN")
	h.call("POST", path+"/v1/activate", token, nil, 200)
	check("v1")
	create("v2", "zh-CN")
	pair := h.call("GET", path+"?by_version=true&page_size=1", token, nil, 200)
	docs := pair["items"].([]any)
	if p.I(pair, "total") != 2 || len(docs) != 2 || docs[0].(map[string]any)["published_by_name"] == nil {
		t.Fatal(pair)
	}
	h.call("POST", path+"/v2/activate", token, nil, 409)
	check("v1")
	create("v2", "en-AU")
	h.call("POST", path+"/v2/activate", token, nil, 200)
	check("v2")
	ch := h.challenge("legal@example.com", "login")
	body := gin.H{"method": "code", "client_id": p.ID(), "challenge_id": ch["challenge_id"], "code": h.sender.code("legal@example.com"), "accepted_legal_version": "v1"}
	if v := h.call("POST", "/auth/sessions", "", body, 400); v["code"] != "LEGAL_VERSION_REQUIRED" {
		t.Fatal(v)
	}
	body["accepted_legal_version"] = "v2"
	h.call("POST", "/auth/sessions", "", body, 200)
	h.call("POST", path+"/v1/activate", token, nil, 200)
	check("v1")
	done := make(chan int, 8)
	for i := 0; i < 8; i++ {
		version := []string{"v1", "v2"}[i%2]
		go func() { done <- h.request("POST", path+"/"+version+"/activate", token, nil, nil).Code }()
	}
	for i := 0; i < 8; i++ {
		if status := <-done; status != 200 {
			t.Error(status)
		}
	}
	page := h.call("GET", path, token, nil, 200)
	active := map[string]int{}
	for _, item := range page["items"].([]any) {
		doc := item.(map[string]any)
		if doc["is_active"] == true {
			active[p.S(doc, "version")]++
		}
	}
	if len(active) != 1 || active["v1"]+active["v2"] != 2 {
		t.Fatal(active)
	}
}
