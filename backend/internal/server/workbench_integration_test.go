package server

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

func TestRanchDirectBindingDeletionAndMemberHints(t *testing.T) {
	h := newHarness(t)
	a, viewer := h.login("qa-user@example.com"), h.login("+61412341234")
	ranch, other := h.ranch(a), h.ranch(a)
	h.join(a, viewer, ranch, "viewer")
	path := root(ranch)
	members := h.array(path+"/members", a.token, "Member")
	raw := string(p.JSON(members))
	if !strings.Contains(raw, "qa***@example.com") || !strings.Contains(raw, "+61****1234") || strings.Contains(raw, a.email) || strings.Contains(raw, viewer.email) {
		t.Fatal(raw)
	}
	h.call("GET", path+"/members", viewer.token, nil, 403)
	h.call("GET", root(other)+"/dashboard", viewer.token, nil, 404)
	devices := path + "/devices"
	z := h.call("POST", path+"/zones", a.token, gin.H{"name": "北区"}, 201)
	claim := gin.H{"device_sn": "Sn-123", "name": "打印机", "product_type": "rfid_printer", "zone_id": z["id"]}
	h.call("POST", root(other)+"/devices", a.token, claim, 404)
	h.call("POST", devices, viewer.token, claim, 403)
	d := h.call("POST", devices, a.token, claim, 201)
	if _, ok := d["unbound_at"]; ok {
		t.Fatal(d)
	}
	id := p.S(d, "id")
	h.call("PATCH", devices+"/"+id, a.token, gin.H{"status": "inactive"}, 200)
	claim["name"] = "不可覆盖"
	claim["device_sn"] = "SN-123"
	claim["zone_id"] = nil
	claim["claim_proof"] = nil
	retry := h.call("POST", devices, a.token, claim, 200)
	if retry["id"] != id || retry["name"] != d["name"] || retry["zone_id"] != z["id"] || retry["status"] != "inactive" {
		t.Fatal(retry)
	}
	h.call("POST", root(other)+"/devices", a.token, claim, 409)
	claim["product_type"] = "ai_camera"
	h.call("POST", devices, a.token, claim, 409)
	h.call("DELETE", devices+"/"+id, viewer.token, nil, 403)
	h.call("DELETE", root(other)+"/devices/"+id, a.token, nil, 404)
	h.call("DELETE", devices+"/"+id, a.token, nil, 204)
	h.call("POST", root(other)+"/devices", a.token, claim, 201)
	for _, sn := range []string{"", "A B", "A\nB", "A\u0085B", "A\u3000B", strings.Repeat("A", 129)} {
		claim["device_sn"] = sn
		h.call("POST", devices, a.token, claim, 400)
	}
	dash := h.call("GET", path+"/dashboard", viewer.token, nil, 200)
	if p.I(dash, "zone_count") != 1 || dash["mean_um_30d"] != nil || len(dash["recent_camera_sessions"].([]any)) != 0 {
		t.Fatal(dash)
	}
}

func TestRanchConcurrentSN(t *testing.T) {
	h := newHarness(t)
	owner := h.login("race@example.com")
	results := make(chan int, 2)
	for _, sn := range []string{"Device-111", "device-111"} {
		path := root(h.ranch(owner)) + "/devices"
		go func() {
			results <- h.request("POST", path, owner.token, gin.H{"name": "并发", "device_sn": sn, "product_type": "ai_camera"}, nil).Code
		}()
	}
	a, b := <-results, <-results
	if (a != 201 || b != 409) && (b != 201 || a != 409) {
		t.Fatal(a, b)
	}
}

func (h *harness) download(path, token string, data []byte) {
	h.t.Helper()
	link := h.call("GET", path, token, nil, 200)
	res, err := http.Get(p.S(link, "download_url"))
	if err != nil {
		h.t.Fatal(err)
	}
	defer res.Body.Close()
	body, err := io.ReadAll(res.Body)
	if err != nil || res.StatusCode != 200 || !bytes.Equal(body, data) {
		h.t.Fatal("download failed")
	}
}

func TestPlatformInspectionsMediaAndUnbindHistory(t *testing.T) {
	h, token := adminHarness(t, nil)
	a := h.login("media@example.com")
	ranch, other := h.ranch(a), h.ranch(a)
	path := root(ranch)
	devices := path + "/devices"
	wool := h.device(a, ranch, "WOOL-001")
	camera := p.S(h.call("POST", devices, a.token, gin.H{"name": "数羊", "device_sn": "CAM-01", "product_type": "ai_camera"}, 201), "id")
	batch := h.batch(a, ranch, wool, 1, nil)
	if out := h.call("DELETE", devices+"/"+wool, a.token, nil, 409); out["code"] != "DEVICE_IN_USE" {
		t.Fatal(out)
	}
	recordID := p.ID()
	original := item(wool, batch, boardRecord(recordID, "002", 1))
	h.result(h.ingest(a, ranch, original), 0, "successful", "")
	photo := path + "/wool-records/" + recordID
	data := []byte("private test bytes")
	upload := h.call("POST", photo+"/photo-uploads", a.token, gin.H{"photo_index": 0, "variant": "preview", "content_type": "image/jpeg", "byte_size": len(data), "sha256": p.Digest(string(data))}, 201)
	h.put(upload, data)
	h.call("POST", photo+"/photo-uploads/"+p.S(upload, "upload_id")+"/complete", a.token, gin.H{"completion_token": upload["completion_token"]}, 200)
	sessions := devices + "/" + camera + "/camera-sessions"
	session := h.call("POST", sessions, a.token, gin.H{"session_id": 1, "started_at_ms": 10, "ended_at_ms": 20, "total": 9}, 200)
	if out := h.call("DELETE", devices+"/"+camera, a.token, nil, 409); out["code"] != "DEVICE_IN_USE" {
		t.Fatal(out)
	}
	base := sessions + "/" + p.S(session, "id")
	video := h.call("POST", base+"/video-uploads", a.token, gin.H{"source_video_id": 1, "duration_ms": 10, "count_total": 9, "byte_size": len(data), "sha256": p.Digest(string(data))}, 200)
	h.put(video, data)
	media := h.call("POST", base+"/video-uploads/"+p.S(video, "upload_id")+"/complete", a.token, gin.H{"completion_token": video["completion_token"]}, 200)
	dash := h.call("GET", path+"/dashboard", a.token, nil, 200)
	if p.I(dash, "sheep_count") != 1 || p.I(dash, "wool_records_30d") != 1 || len(dash["wool_trend"].([]any)) != 1 || len(dash["recent_camera_sessions"].([]any)) != 1 || p.I(dash["active_devices"].(map[string]any), "ai_camera") != 1 {
		t.Fatal(dash)
	}
	if m, _ := dash["mean_um_30d"].(json.Number).Float64(); m != 19.8 {
		t.Fatal(dash)
	}
	h.call("GET", adminRoot+"/ranches?q=armidale", token, nil, 200)
	h.call("GET", adminRoot+path, token, nil, 200)
	h.call("GET", adminRoot+path+"/wool-records", token, nil, 200)
	h.call("GET", adminRoot+root(other)+"/wool-records?device_id="+wool, token, nil, 404)
	h.call("GET", adminRoot+sessions, token, nil, 200)
	h.call("GET", adminRoot+strings.Replace(sessions, ranch, other, 1), token, nil, 404)
	for _, id := range []string{wool, camera} {
		unbind := adminRoot + "/devices/" + id + "/unbind"
		h.call("POST", unbind, token, gin.H{"reason": "  "}, 400)
		h.call("POST", unbind, token, gin.H{"reason": "返厂转售"}, 200)
		h.call("PATCH", devices+"/"+id, a.token, gin.H{"status": "active"}, 404)
		h.call("DELETE", devices+"/"+id, a.token, nil, 404)
	}
	if devices := h.array(devices, a.token, "Device"); len(devices) != 0 {
		t.Fatal(devices)
	}
	archives := h.call("GET", path+"/dashboard", a.token, nil, 200)["camera_archives"].([]any)
	if len(archives) != 1 || p.S(archives[0].(map[string]any), "device_id") != camera {
		t.Fatal("解绑后仍应能按原设备找到数羊归档")
	}
	if rows := h.call("GET", root(other)+"/dashboard", a.token, nil, 200)["camera_archives"].([]any); len(rows) != 0 {
		t.Fatal("其他牧场不应看到原牧场的数羊归档")
	}
	h.call("POST", root(other)+"/devices", a.token, gin.H{"name": "新设备", "device_sn": "wool-001", "product_type": "wool_analyzer"}, 201)
	archived := h.call("GET", path+"/wool-batches", a.token, nil, 200)["items"].([]any)
	if len(archived) != 1 {
		t.Fatal(archived)
	}
	source := archived[0].(map[string]any)
	if source["id"] != batch || source["device_id"] != wool || source["device_sn"] != "WOOL-001" || source["device_unbound"] != true {
		t.Fatal(source)
	}
	for _, collection := range []string{"/wool-batches", "/wool-records"} {
		if rows := h.call("GET", root(other)+collection, a.token, nil, 200)["items"].([]any); len(rows) != 0 {
			t.Fatal(rows)
		}
	}
	h.call("PATCH", path+"/wool-batches/"+batch, a.token, gin.H{"name": "禁止改名"}, 404)
	h.call("GET", strings.Replace(photo, ranch, other, 1), a.token, nil, 404)
	h.call("GET", strings.Replace(photo, ranch, other, 1)+"/photos/0/download?variant=preview", a.token, nil, 404)
	h.download(photo+"/photos/0/download?variant=preview", a.token, data)
	if record := h.call("GET", photo, a.token, nil, 200); record["device_id"] != wool {
		t.Fatal(record)
	}
	h.call("GET", sessions, a.token, nil, 200)
	h.call("POST", sessions, a.token, gin.H{"session_id": 2, "started_at_ms": 0, "ended_at_ms": 0, "total": nil}, 409)
	h.call("POST", path+"/wool-batches", a.token, gin.H{"name": "不可新增", "source_batch_id": 2, "device_id": wool}, 404)
	h.result(h.ingest(a, ranch, item(wool, batch, boardRecord(p.ID(), "003", 1))), 0, "rejected", "DEVICE_INACTIVE")
	h.result(h.ingest(a, ranch, original), 0, "duplicate", "")
	for _, link := range []string{photo + "/photos/0/download?variant=preview", base + "/videos/" + p.S(media, "id") + "/download"} {
		h.call("GET", adminRoot+strings.Replace(link, ranch, other, 1), token, nil, 404)
		h.download(adminRoot+link, token, data)
	}
	for _, action := range []string{"adminVideoDownload", "adminWoolDownload", "unbindDevice"} {
		log := h.call("GET", adminRoot+"/audit-logs?action="+action, token, nil, 200)
		if p.I(log, "total") == 0 || (action == "unbindDevice" && !strings.Contains(string(p.JSON(log)), "返厂转售")) {
			t.Fatal(log)
		}
	}
	dash = h.call("GET", path+"/dashboard", a.token, nil, 200)
	if p.I(dash["active_devices"].(map[string]any), "ai_camera") != 0 || p.I(dash, "wool_records_30d") != 1 {
		t.Fatal(dash)
	}
}

func TestWoolRetryOnlyAdvancesIncrementalCursorWhenAvailabilityChanges(t *testing.T) {
	h := newHarness(t)
	a := h.login("retry-incremental@example.com")
	ranch := h.ranch(a)
	device := h.device(a, ranch, "WOOL-001")
	batch := h.batch(a, ranch, device, 1, nil)
	recordID := p.ID()
	upload := item(device, batch, boardRecord(recordID, "000017", 1))
	h.result(h.ingest(a, ranch, upload), 0, "successful", "")

	path := root(ranch) + "/wool-records?limit=100"
	first := h.call("GET", path, a.token, nil, 200)["items"].([]any)[0].(map[string]any)
	since := path + "&updated_after=" + url.QueryEscape(p.S(first, "updated_at"))
	// 模拟首次写入成功但回执丢失。重放应返回确认，其他手机无需重新下载。
	h.result(h.ingest(a, ranch, upload), 0, "duplicate", "")
	if rows := h.call("GET", since, a.token, nil, 200)["items"].([]any); len(rows) != 0 {
		t.Fatalf("相同内容重放后增量查询多返回 %d 条记录", len(rows))
	}

	upload["availability"] = gin.H{"details_available": false, "original_count": 0}
	h.result(h.ingest(a, ranch, upload), 0, "duplicate", "")
	rows := h.call("GET", since, a.token, nil, 200)["items"].([]any)
	if len(rows) != 1 {
		t.Fatalf("图片可用性变化后增量查询返回 %d 条记录，预期 1 条", len(rows))
	}
	changed := rows[0].(map[string]any)
	availability := changed["availability"].(map[string]any)
	if p.S(changed, "record_id") != recordID || availability["details_available"] != false || p.I(availability, "original_count") != 0 {
		t.Fatal("增量记录未反映图片可用性变化")
	}
}

func TestWoolIncrementalRefreshIncludesBackfilledPhotosAndBatchRenames(t *testing.T) {
	h := newHarness(t)
	a := h.login("incremental@example.com")
	ranch := h.ranch(a)
	device := h.device(a, ranch, "WOOL-001")
	batch := h.batch(a, ranch, device, 1, nil)
	recordID := p.ID()
	h.result(h.ingest(a, ranch, item(device, batch, boardRecord(recordID, "000017", 1))), 0, "successful", "")
	base := root(ranch) + "/wool-records?limit=100"
	first := h.call("GET", base, a.token, nil, 200)
	record := first["items"].([]any)[0].(map[string]any)
	updatedAt := p.S(record, "updated_at")
	if updatedAt == "" {
		t.Fatal("record response omitted updated_at")
	}
	query := "?limit=100&updated_after=" + url.QueryEscape(updatedAt)
	before := h.call("GET", root(ranch)+"/wool-records"+query, a.token, nil, 200)
	if len(before["items"].([]any)) != 0 {
		t.Fatal("unchanged record was returned by incremental request", before)
	}
	if _, err := h.pool.Exec(context.Background(), "UPDATE wool_records SET photos='[{\"photo_index\":0,\"variant\":\"original\",\"content_type\":\"image/jpeg\",\"byte_size\":24,\"sha256\":\""+strings.Repeat("a", 64)+"\",\"uploaded_at\":\"2026-12-20T00:00:00Z\"}]'::jsonb WHERE ranch_id=$1 AND record_id=$2", ranch, recordID); err != nil {
		t.Fatal(err)
	}
	after := h.call("GET", root(ranch)+"/wool-records"+query, a.token, nil, 200)
	items := after["items"].([]any)
	if len(items) != 1 {
		t.Fatalf("photo backfill missing from incremental request: %v", after)
	}
	changed := items[0].(map[string]any)
	if p.S(changed, "record_id") != recordID || p.S(changed, "updated_at") <= updatedAt || len(changed["photos"].([]any)) != 1 {
		t.Fatalf("incremental response omitted changed evidence: %v", changed)
	}
	h.call("PATCH", root(ranch)+"/wool-batches/"+batch, a.token, gin.H{"name": "Cloud rename"}, 200)
	updatedBatch := h.call("GET", root(ranch)+"/wool-batches", a.token, nil, 200)["items"].([]any)[0].(map[string]any)
	if p.S(updatedBatch, "name") != "Cloud rename" {
		t.Fatalf("old batch rename was not returned: %v", updatedBatch)
	}
	h.call("GET", root(ranch)+"/wool-records?updated_after=invalid", a.token, nil, 400)
}

func TestWoolBatchSearchFiltersBeforeCursorPagination(t *testing.T) {
	h := newHarness(t)
	a := h.login("batch-search@example.com")
	ranch := h.ranch(a)
	device := h.device(a, ranch, "WOOL-001")
	for i := 1; i <= 51; i++ {
		name := fmt.Sprintf("Common %02d", i)
		if i == 51 {
			name = "Target Spring"
		}
		h.batch(a, ranch, device, i, gin.H{"name": name})
	}
	page := h.call("GET", root(ranch)+"/wool-batches?order=desc&limit=50&name_q=Target", a.token, nil, 200)
	items := page["items"].([]any)
	if len(items) != 1 || p.S(items[0].(map[string]any), "name") != "Target Spring" || page["next_cursor"] != nil {
		t.Fatalf("name filter was applied after pagination: %v", page)
	}
	devicePage := h.call("GET", root(ranch)+"/wool-batches?order=desc&limit=50&device_id="+device, a.token, nil, 200)
	if len(devicePage["items"].([]any)) != 50 {
		t.Fatalf("device filter omitted batches: %v", devicePage)
	}
	h.call("GET", root(ranch)+"/wool-batches?order=desc&name_q="+strings.Repeat("a", 121), a.token, nil, 400)
}

func TestPlatformFeedbackAssociationAndAttachment(t *testing.T) {
	h, token := adminHarness(t, nil)
	a := h.login("feedback@example.com")
	ranch := h.ranch(a)
	path := adminRoot + "/feedback"
	v := h.call("POST", "/me/feedback", a.token, gin.H{"message": "兼容", "locale": "en-AU"}, 201)
	original := path + "/" + p.S(v, "feedback_id")
	if old := h.call("GET", original, token, nil, 200); old["category"] != "other" || old["ranch_id"] != nil {
		t.Fatal(old)
	}
	h.call("PATCH", "/me", a.token, gin.H{"active_ranch_id": ranch}, 200)
	data := []byte("feedback attachment")
	up := h.call("POST", "/me/feedback-uploads", a.token, gin.H{"content_type": "image/png", "byte_size": len(data), "sha256": p.Digest(string(data))}, 201)
	h.put(up, data)
	v = h.call("POST", "/me/feedback", a.token, gin.H{"message": "硬件问题", "locale": "zh-CN", "category": "hardware", "attachments": []any{gin.H{"upload_id": up["upload_id"], "completion_token": up["completion_token"]}}}, 201)
	id := p.S(v, "feedback_id")
	backup, _, err := h.storage.Open(context.Background(), "feedback/"+a.id+"/"+id+".json")
	if err != nil {
		t.Fatal(err)
	}
	defer backup.Close()
	body, err := io.ReadAll(backup)
	if err != nil || !strings.Contains(string(body), "verified/feedback/") {
		t.Fatal("missing JSON backup")
	}
	page := h.call("GET", path+"?user_id="+a.id+"&ranch_id="+ranch+"&category=hardware&status=received", token, nil, 200)
	if p.I(page, "total") != 1 || strings.Contains(string(p.JSON(page)), "object_key") {
		t.Fatal(page)
	}
	updated := h.call("PATCH", path+"/"+id, token, gin.H{"status": "resolved", "platform_response": "处理完成", "resolved_version": "2.0"}, 200)
	for _, q := range []string{"硬件", "FEEDBACK@example", "集成牧场"} {
		result := h.call("GET", path+"?q="+q+"&category=hardware", token, nil, 200)
		if p.I(result, "total") != 1 {
			t.Fatal(q, result, updated)
		}
	}
	if updated["user_contact"] != a.email || updated["handler_name"] == nil || updated["handler_email"] == nil || updated["ranch_name"] == nil || updated["status"] != "resolved" || updated["handled_by"] == nil || updated["ranch_id"] != ranch {
		t.Fatal(updated)
	}
	suffix := "/attachments/" + p.S(up, "upload_id") + "/download"
	h.call("GET", original+suffix, token, nil, 404)
	h.download(path+"/"+id+suffix, token, data)
	log := h.call("GET", adminRoot+"/audit-logs?action=adminAttachmentDownload", token, nil, 200)
	if p.I(log, "total") != 1 {
		t.Fatal(log)
	}
	entry := log["items"].([]any)[0].(map[string]any)
	if entry["admin_email"] == nil || entry["admin_display_name"] == nil {
		t.Fatal(entry)
	}
	audit := adminRoot + "/audit-logs?action=adminAttachmentDownload&"
	at := strings.ReplaceAll(p.S(entry, "created_at"), "+", "%2B")
	if p.I(h.call("GET", audit+"from="+at, token, nil, 200), "total") != 1 || p.I(h.call("GET", audit+"to="+at, token, nil, 200), "total") != 0 {
		t.Fatal(entry)
	}
	h.call("GET", audit+"from=bad", token, nil, 400)
	h.call("GET", audit+"from="+at+"&to="+at, token, nil, 400)
}

func TestWorkspaceOrderAndAggregates(t *testing.T) {
	h, token := adminHarness(t, nil)
	a := h.login("earlier@example.com")
	b := h.login("later@example.com")
	first := func(page map[string]any) map[string]any { return page["items"].([]any)[0].(map[string]any) }
	if first(h.call("GET", adminRoot+"/users", token, nil, 200))["id"] != b.id {
		t.Fatal("注册顺序")
	}
	ranch := h.ranch(a)
	path := root(ranch)
	wool := h.device(a, ranch, "WOOL-001")
	empty := h.batch(a, ranch, wool, 1, nil)
	batch := h.batch(a, ranch, wool, 2, nil)
	old, newID := p.ID(), p.ID()
	for _, id := range []string{old, newID} {
		h.result(h.ingest(a, ranch, item(wool, batch, boardRecord(id, "009", 2))), 0, "successful", "")
	}
	get := func(s string) map[string]any { return h.call("GET", path+s, a.token, nil, 200) }
	if first(get("/wool-records"))["record_id"] != old {
		t.Fatal("默认顺序")
	}
	for _, endpoint := range []string{"/wool-records", "/wool-batches"} {
		h.call("GET", path+endpoint+"?order=invalid", a.token, nil, 400)
		q := endpoint + "?order=desc&limit=1"
		page := get(q)
		x, y := first(page), first(get(q+"&cursor="+p.S(page, "next_cursor")))
		if endpoint == "/wool-records" {
			if x["record_id"] != newID || y["record_id"] != old || x["batch_name"] != "板端批次" {
				t.Fatal(x, y)
			}
		} else if x["id"] != batch || p.I(x, "record_count") != 2 || x["mean_um"] == nil || x["latest_received_at"] == nil || y["id"] != empty || y["mean_um"] != nil || y["latest_received_at"] != nil {
			t.Fatal(x, y)
		}
	}
	h.call("POST", path+"/flocks", a.token, gin.H{"number": "F1", "name": "test", "flock_type": "mixed", "breed": "Merino", "zone_id": nil, "quantity": 5, "health_status": "attention", "status": "active"}, 201)
	h.call("PATCH", path+"/devices/"+wool, a.token, gin.H{"status": "inactive"}, 200)
	d := get("/dashboard")
	if p.I(d, "inactive_device_count") != 1 || p.I(d, "attention_flock_count") != 1 {
		t.Fatal(d)
	}
}
