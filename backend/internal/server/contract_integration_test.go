package server

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"moxton-ranch/backend/internal/contract"
	p "moxton-ranch/backend/internal/platform"
)

func TestCloudRoutesExactlyMatchOpenAPI(t *testing.T) {
	v, err := contract.New()
	if err != nil {
		t.Fatal(err)
	}
	routes := map[string]bool{}
	param := regexp.MustCompile(`/:([A-Za-z]+)`)
	for _, r := range NewRouter(Options{EnableAdminAPI: true}).Routes() {
		path := strings.TrimPrefix(r.Path, "/api/v1")
		path = strings.ReplaceAll(path, `\:`, ":")
		path = param.ReplaceAllString(path, `/{$1}`)
		routes[r.Method+" "+path] = true
	}
	for _, r := range v.Routes {
		key := r.Method + " " + r.Path
		if !routes[key] {
			t.Errorf("未注册契约路径 %s", key)
		}
		delete(routes, key)
	}
	for extra := range routes {
		t.Errorf("契约外路径 %s", extra)
	}
	raw, err := os.ReadFile(filepath.Join("..", "..", "..", "docs", "03-backend-openapi-and-sync.yaml"))
	if err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256(raw)
	if hex.EncodeToString(sum[:]) != v.SourceSHA256 {
		t.Fatal("内置 Schema 与定稿 OpenAPI 不一致")
	}
}
func TestBusinessResourceLifecycleAndFrozenHistoricalContext(t *testing.T) {
	h := newHarness(t)
	a := h.login("lifecycle@example.com")
	ranch := h.ranch(a)
	updated := ranchInput()
	updated["name"] = "更新牧场"
	h.call("PUT", root(ranch), a.token, updated, 200)
	empty := h.call("POST", root(ranch)+"/zones", a.token, gin.H{"name": "可删除"}, 201)
	h.call("DELETE", root(ranch)+"/zones/"+p.S(empty, "id"), a.token, nil, 204)
	za := h.call("POST", root(ranch)+"/zones", a.token, gin.H{"name": "历史区"}, 201)
	zb := h.call("POST", root(ranch)+"/zones", a.token, gin.H{"name": "当前区"}, 201)
	flockBody := gin.H{"number": "A", "name": "羊群", "flock_type": "mixed", "breed": "Merino", "zone_id": za["id"], "quantity": json.Number("5.0"), "health_status": "unknown", "status": "active"}
	f := h.call("POST", root(ranch)+"/flocks", a.token, flockBody, 201)
	flock := p.S(f, "id")
	h.call("GET", root(ranch)+"/flocks/"+flock, a.token, nil, 200)
	h.array(root(ranch)+"/flocks?zone_id="+p.S(za, "id"), a.token, "Flock")
	device := h.device(a, ranch, "WOOL-001")
	batch := h.batch(a, ranch, device, 1, gin.H{"flock_id": flock})
	recordID := p.ID()
	h.result(h.ingest(a, ranch, item(device, batch, boardRecord(recordID, "001", 1))), 0, "successful", "")
	conflict := h.call("POST", root(ranch)+"/wool-batches", a.token, gin.H{"device_id": device, "source_batch_id": 1, "name": "retry", "zone_id": nil}, 409)
	if conflict["code"] != "BATCH_CONTEXT_CONFLICT" {
		t.Fatal(conflict)
	}
	flockBody["version"] = 1
	flockBody["zone_id"] = zb["id"]
	h.call("PUT", root(ranch)+"/flocks/"+flock, a.token, flockBody, 200)
	h.call("PATCH", root(ranch)+"/wool-batches/"+batch, a.token, gin.H{"name": "保留历史关联的改名"}, 200)
	result := h.call("GET", root(ranch)+"/wool-batches?zone_id="+p.S(za, "id"), a.token, nil, 200)
	if len(result["items"].([]any)) != 1 {
		t.Fatal("historical zone drifted", result)
	}
	history := h.call("GET", root(ranch)+"/wool-records?flock_id="+flock, a.token, nil, 200)
	if len(history["items"].([]any)) != 1 {
		t.Fatal(history)
	}
	sheep := h.call("GET", root(ranch)+"/sheep?flock_id="+flock, a.token, nil, 200)
	s := sheep["items"].([]any)[0].(map[string]any)
	h.call("PATCH", root(ranch)+"/sheep/"+p.S(s, "id"), a.token, gin.H{"flock_id": nil, "version": s["version"]}, 200)
	h.call("PATCH", root(ranch)+"/sheep/"+p.S(s, "id"), a.token, gin.H{"flock_id": flock, "version": s["version"]}, 409)
	huge := json.Number("9007199254740993")
	large := h.call("POST", root(ranch)+"/wool-batches", a.token, gin.H{"device_id": device, "source_batch_id": huge, "name": "大来源编号"}, 201)
	if large["source_batch_id"].(json.Number) != huge {
		t.Fatal("source batch integer rounded")
	}
	h.call("GET", root(ranch)+"/wool-batches?limit=1", a.token, nil, 200)
	for _, path := range []string{"/wool-records?limit=", "/wool-records?from=", "/wool-records?time_basis=", "/sheep?flock_id="} {
		h.call("GET", root(ranch)+path, a.token, nil, 400)
	}
}

func TestBusinessAccountClosurePreservesRanchHistory(t *testing.T) {
	h := newHarness(t)
	owner := h.login("history-owner@example.com")
	operator := h.login("history-operator@example.com")
	ranch := h.ranch(owner)
	h.join(owner, operator, ranch, "operator")
	device := h.device(owner, ranch, "WOOL-001")
	batch := h.batch(operator, ranch, device, 1, nil)
	id := p.ID()
	h.result(h.ingest(operator, ranch, item(device, batch, boardRecord(id, "00199", 1))), 0, "successful", "")
	w := h.request("DELETE", "/me", operator.token, nil, map[string]string{"X-Recent-Login-Token": operator.recent})
	if w.Code != 204 {
		t.Fatalf("closure: %d %s", w.Code, w.Body)
	}
	h.call("GET", root(ranch)+"/wool-records/"+id, owner.token, nil, 200)
	h.call("GET", "/me", operator.token, nil, 401)
}
