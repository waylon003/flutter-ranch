package server

import (
	"fmt"
	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
	"net/url"
	"testing"
)

func TestLivestockManagement(t *testing.T) {
	h := newHarness(t)
	a := h.login("flock@example.com")
	r := h.ranch(a)
	base := root(r)
	call := func(method, path string, b any, status int) map[string]any {
		return h.call(method, base+path, a.token, b, status)
	}
	create := func(n string, q any) string {
		b := gin.H{"name": n, "number": n, "breed": "Merino", "flock_type": "mixed", "quantity": q, "zone_id": nil, "health_status": "unknown", "status": "active"}
		f := call("POST", "/flocks", b, 201)
		b["version"] = 1
		b["name"] = n + "2"
		path := "/flocks/" + p.S(f, "id")
		call("PUT", path, b, 200)
		if fmt.Sprint(call("GET", path, nil, 200)["quantity"]) != fmt.Sprint(q) {
			t.Fatal(f)
		}
		return p.S(f, "id")
	}
	create("blank", nil)
	B := create("zero", 0)
	A := create("A", 200)
	d := h.device(a, r, "WOOL-001")
	batch := h.batch(a, r, d, 1, gin.H{"flock_id": A})
	measure := func(batch string, batchID, i, src int) {
		rec := boardRecord(p.ID(), fmt.Sprintf("%06d", i), batchID)
		rec["source"] = src
		h.result(h.ingest(a, r, item(d, batch, rec)), 0, "successful", "")
	}
	for i := 1; i <= 50; i++ {
		measure(batch, 1, i, 2)
	}
	check := func(tags, tests int) {
		f := call("GET", "/flocks/"+A, nil, 200)
		if p.I(f, "quantity") != 200 || int(p.I(f, "tag_count")) != tags || int(p.I(f, "test_count")) != tests {
			t.Fatal(f)
		}
	}
	check(0, 50)
	if len(call("GET", "/wool-records?flock_id="+A+"&limit=50", nil, 200)["items"].([]any)) != 50 || len(call("GET", "/sheep", nil, 200)["items"].([]any)) != 0 {
		t.Fatal("抽检隔离")
	}
	measure(batch, 1, 17, 0)
	secondBatch := h.batch(a, r, d, 2, gin.H{"flock_id": B})
	measure(secondBatch, 2, 17, 1)
	measure(secondBatch, 2, 18, 1)
	measure(batch, 1, 19, 0)
	check(2, 52)
	for _, tc := range []struct {
		id, tags string
		quantity int64
		tests    int64
	}{{A, "2", 200, 52}, {B, "1", 0, 2}} {
		flock := call("GET", "/flocks/"+tc.id, nil, 200)
		if p.I(flock, "quantity") != tc.quantity || p.I(flock, "test_count") != tc.tests || fmt.Sprint(flock["tag_count"]) != tc.tags {
			t.Fatal(flock)
		}
	}

	camera := p.S(call("POST", "/devices", gin.H{"name": "数羊仪", "device_sn": "CAM-01", "product_type": "ai_camera"}, 201), "id")
	task := call("POST", "/devices/"+camera+"/camera-sessions", gin.H{"session_id": 1, "started_at_ms": 10, "ended_at_ms": 20, "total": 128}, 200)
	if p.I(task, "total") != 128 || len(call("GET", "/sheep", nil, 200)["items"].([]any)) != 3 {
		t.Fatal(task)
	}
	check(2, 52)
	otherAccount := h.login("other-flock@example.com")
	other := h.ranch(otherAccount)
	foreign := h.call("POST", root(other)+"/flocks", otherAccount.token, gin.H{"name": "outside", "number": "x", "breed": "Merino", "flock_type": "mixed", "quantity": 0, "zone_id": nil, "health_status": "unknown", "status": "active"}, 201)

	list := func(q string) map[string]any { return call("GET", "/sheep?"+q, nil, 200) }
	firstPage := list("limit=1")
	secondPage := list("limit=1&cursor=" + url.QueryEscape(p.S(firstPage, "next_cursor")))
	if p.I(firstPage, "total") != 3 || p.I(secondPage, "total") != 3 || len(list("unassigned=true")["items"].([]any)) != 0 {
		t.Fatal("分页")
	}
	if firstPage["items"].([]any)[0].(map[string]any)["id"] == secondPage["items"].([]any)[0].(map[string]any)["id"] {
		t.Fatal("分页返回重复羊只")
	}
	s := list("animal_id=000017")["items"].([]any)[0].(map[string]any)
	if p.I(s, "test_count") != 2 || len(s["sources"].([]any)) != 2 {
		t.Fatal(s)
	}
	entry := func(tag string) gin.H {
		items := list("animal_id=" + tag)["items"].([]any)
		v := items[0].(map[string]any)
		return gin.H{"id": v["id"], "version": v["version"]}
	}
	path := "/sheep"
	entry17, entry18, entry19 := entry("000017"), entry("000018"), entry("000019")
	b := gin.H{"items": []gin.H{entry17, entry17}, "flock_id": B}
	call("PATCH", path, b, 400)
	b["items"] = []gin.H{entry17, {"id": p.ID(), "version": 1}}
	call("PATCH", path, b, 404)
	b["items"] = []gin.H{entry17, entry18}
	b["flock_id"] = foreign["id"]
	call("PATCH", path, b, 404)
	b["flock_id"] = B
	h.call("PATCH", root(other)+path, a.token, gin.H{"items": b["items"], "flock_id": nil}, 404)
	for _, role := range []string{"operator", "viewer", "admin"} {
		u := h.login(role + "@example.com")
		mid := h.join(a, u, r, role)
		if role == "operator" {
			if _, err := h.pool.Exec(t.Context(), `UPDATE ranch_members SET module_perms=$2::jsonb WHERE id=$1`, mid, `{"asset":{"level":"read"}}`); err != nil {
				t.Fatal(err)
			}
		}
		h.call("GET", base+path, u.token, nil, 200)
		if role == "admin" {
			h.call("PATCH", base+path, u.token, b, 200)
			call("PATCH", "/members/"+mid, gin.H{"role": "operator"}, 200)
		}
		status := 403
		if role == "admin" {
			status = 409
		}
		h.call("PATCH", base+path, u.token, b, status)
		h.call("PATCH", base+path+"/"+p.S(entry("000017"), "id"), u.token, gin.H{"version": 1, "flock_id": nil}, status)
	}
	call("PATCH", path, b, 409)
	for _, tc := range []struct {
		id, tags string
		quantity int64
		tests    int64
	}{{A, "1", 200, 52}, {B, "2", 0, 2}} {
		flock := call("GET", "/flocks/"+tc.id, nil, 200)
		if p.I(flock, "quantity") != tc.quantity || p.I(flock, "test_count") != tc.tests || fmt.Sprint(flock["tag_count"]) != tc.tags {
			t.Fatal(flock)
		}
	}
	b["flock_id"] = nil
	b["items"] = []gin.H{entry19, entry17}
	call("PATCH", path, b, 409)
	b["items"] = []gin.H{entry("000019"), entry("000017")}
	call("PATCH", path, b, 200)
	call("PATCH", path, b, 409)
	if p.I(list("unassigned=true&limit=1"), "total") != 2 {
		t.Fatal("未分群")
	}
	for _, tc := range []struct {
		id, tags string
		quantity int64
		tests    int64
	}{{A, "0", 200, 52}, {B, "1", 0, 2}} {
		flock := call("GET", "/flocks/"+tc.id, nil, 200)
		if p.I(flock, "quantity") != tc.quantity || p.I(flock, "test_count") != tc.tests || fmt.Sprint(flock["tag_count"]) != tc.tags {
			t.Fatal(flock)
		}
	}
	flockB := call("GET", "/flocks/"+B, nil, 200)
	flockB["status"] = "inactive"
	call("PUT", "/flocks/"+B, gin.H{"number": flockB["number"], "name": flockB["name"], "flock_type": flockB["flock_type"], "breed": flockB["breed"], "zone_id": flockB["zone_id"], "quantity": flockB["quantity"], "health_status": flockB["health_status"], "status": flockB["status"], "version": flockB["version"]}, 200)
	b["items"] = []gin.H{entry("000017")}
	b["flock_id"] = B
	call("PATCH", path, b, 400)
	if p.I(list("unassigned=true"), "total") != 2 {
		t.Fatal("失效目标不应覆盖羊只")
	}
}
