package server

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"moxton-ranch/backend/internal/contract"
	p "moxton-ranch/backend/internal/platform"
)

func assetRoot(ranch string) string { return "/api/v1/ranches/" + ranch }

func TestAssetNoneCannotReadFlocksOrZones(t *testing.T) {
	h := newHarness(t)
	owner := h.login("asset-none-owner@example.com")
	member := h.login("asset-none-member@example.com")
	ranch := h.ranch(owner)
	memberID := h.join(owner, member, ranch, "viewer")
	if _, err := h.pool.Exec(t.Context(), `UPDATE ranch_members SET module_perms=$2::jsonb WHERE id=$1`, memberID,
		`{"iot":{"level":"none"},"asset":{"level":"none"},"task":{"level":"none","scope":"assigned_only"},"finance":{"level":"none","sensitive":false}}`); err != nil {
		t.Fatal(err)
	}
	h.call("GET", assetRoot(ranch)+"/flocks", member.token, nil, 403)
	h.call("GET", assetRoot(ranch)+"/zones", member.token, nil, 403)
}

func flockInput(number string, quantity any) gin.H {
	return gin.H{"number": number, "name": number, "flock_type": "mixed", "breed": "Merino",
		"zone_id": nil, "quantity": quantity, "health_status": "healthy", "status": "active"}
}

func TestM1ZoneAndFlockFieldsAndTenantReferences(t *testing.T) {
	h := newHarness(t)
	owner := h.login("fields@example.com")
	ranch, other := h.ranch(owner), h.ranch(owner)
	enterprise := func(id string) string {
		return p.S(h.call("POST", assetRoot(id)+"/enterprises", owner.token,
			gin.H{"name": "Beef", "category": "CATTLE", "unit_basis": "HEAD"}, 201), "id")
	}
	local, foreign := enterprise(ranch), enterprise(other)
	zones := root(ranch) + "/zones"
	zone := h.call("POST", zones, owner.token, gin.H{"name": "Lal Lal", "area_ha": 40.1234,
		"land_use": "CROP", "enterprise_id": strings.ToUpper(local), "extra_json": gin.H{"irrigated": true}}, 201)
	if zone["enterprise_id"] != local || zone["land_use"] != "CROP" || zone["area_ha"] != json.Number("40.1234") {
		t.Fatal(zone)
	}
	zonePath := zones + "/" + p.S(zone, "id")
	h.call("PATCH", zonePath, owner.token, gin.H{"version": 1, "enterprise_id": foreign}, 404)
	h.call("POST", zones, owner.token, gin.H{"name": "Outside", "enterprise_id": foreign}, 404)
	h.call("POST", zones, owner.token, gin.H{"name": "Negative", "area_ha": -1}, 400)
	h.call("PATCH", zonePath, owner.token, gin.H{"version": 1, "land_use": "INVALID"}, 400)
	h.call("PATCH", zonePath, owner.token, gin.H{"version": 1, "name": "West"}, 200)
	h.call("PATCH", zonePath, owner.token, gin.H{"version": 1, "area_ha": 10}, 409)
	rows := h.array(zones, owner.token, "Zone")
	saved := rows[0].(map[string]any)
	if saved["area_ha"] != zone["area_ha"] || saved["extra_json"].(map[string]any)["irrigated"] != true {
		t.Fatal(saved)
	}
	cleared := h.call("PATCH", zonePath, owner.token, gin.H{"version": 2, "enterprise_id": nil, "area_ha": nil, "land_use": "FODDER", "extra_json": gin.H{}}, 200)
	if cleared["enterprise_id"] != nil || cleared["area_ha"] != nil || cleared["land_use"] != "FODDER" || len(cleared["extra_json"].(map[string]any)) != 0 {
		t.Fatal(cleared)
	}

	otherZone := h.call("POST", root(other)+"/zones", owner.token, gin.H{"name": "Outside"}, 201)
	flocks := root(ranch) + "/flocks"
	body := flockInput("Cows", 0)
	body["breed"], body["species"], body["livestock_class"] = "Angus", "CATTLE", "Cows"
	body["dse_per_head"], body["book_value_per_head"] = 8.75, 1550.25
	body["zone_id"], body["enterprise_id"] = zone["id"], foreign
	h.call("POST", flocks, owner.token, body, 404)
	body["enterprise_id"], body["zone_id"] = local, otherZone["id"]
	h.call("POST", flocks, owner.token, body, 404)
	body["zone_id"] = zone["id"]
	cows := h.call("POST", flocks, owner.token, body, 201)
	path := flocks + "/" + p.S(cows, "id")
	legacy := flockInput("Cows", 0)
	legacy["version"] = 1
	h.call("PUT", path, owner.token, legacy, 200)
	h.call("PUT", path, owner.token, legacy, 409)
	f := h.call("GET", path, owner.token, nil, 200)
	if f["enterprise_id"] != local || f["species"] != "CATTLE" || f["livestock_class"] != "Cows" ||
		f["dse_per_head"] != json.Number("8.75") || f["book_value_per_head"] != json.Number("1550.25") {
		t.Fatal(f)
	}
	body["version"], body["enterprise_id"] = 2, foreign
	h.call("PUT", path, owner.token, body, 404)
	body["enterprise_id"], body["livestock_class"], body["book_value_per_head"] = nil, "Heifers", nil
	body["dse_per_head"] = -1
	h.call("PUT", path, owner.token, body, 400)
	body["dse_per_head"] = 6.25
	out := h.call("PUT", path, owner.token, body, 200)
	if out["enterprise_id"] != nil || out["livestock_class"] != "Heifers" || out["book_value_per_head"] != nil || out["dse_per_head"] != json.Number("6.25") {
		t.Fatal(out)
	}

	assets := assetRoot(ranch) + "/fixed-assets"
	h.call("POST", assets, owner.token, gin.H{"name": "Ute", "asset_group": "VEHICLE", "zone_id": otherZone["id"]}, 404)
	asset := h.call("POST", assets, owner.token, gin.H{"name": "Ute", "asset_group": "VEHICLE", "zone_id": zone["id"]}, 201)
	h.call("PATCH", assets+"/"+p.S(asset, "id"), owner.token, gin.H{"version": 1, "zone_id": otherZone["id"]}, 404)
	h.call("DELETE", zonePath, owner.token, nil, 409)
	foreignPath := assetRoot(other) + "/fixed-assets/" + p.S(asset, "id")
	h.call("GET", foreignPath, owner.token, nil, 404)
	h.call("POST", foreignPath+"/report-issue", owner.token, gin.H{"version": 1}, 404)
	h.call("DELETE", foreignPath, owner.token, nil, 404)
	h.call("GET", assetRoot(other)+"/flocks/"+p.S(cows, "id")+"/movements", owner.token, nil, 404)
}

func TestM1FixedAssetLifecyclePermissionsAndRedaction(t *testing.T) {
	h := newHarness(t)
	owner := h.login("assets@example.com")
	manager := h.login("manager@example.com")
	worker := h.login("worker@example.com")
	reader := h.login("reader@example.com")
	ranch := h.ranch(owner)
	managerID := h.join(owner, manager, ranch, "viewer")
	h.join(owner, worker, ranch, "operator")
	readerID := h.join(owner, reader, ranch, "viewer")
	setPerms := func(id, asset, finance string, sensitive bool) {
		h.call("PATCH", root(ranch)+"/members/"+id, owner.token, gin.H{"module_perms": gin.H{
			"asset": gin.H{"level": asset}, "finance": gin.H{"level": finance, "sensitive": sensitive}}}, 200)
	}
	setPerms(managerID, "admin", "operate", false)
	setPerms(readerID, "read", "read", true)
	base := assetRoot(ranch) + "/fixed-assets"
	private := func(v map[string]any) {
		t.Helper()
		if strings.Contains(string(p.JSON(v)), `"purchase_cost"`) {
			t.Fatalf("响应泄露采购成本 %v", v)
		}
	}
	key := p.ID()
	body := gin.H{"name": "Tractor 1 - 155 Massey", "asset_group": "PLANT", "sub_type": "Tractor", "identifier": "MF155",
		"client_uuid": strings.ToUpper(key), "purchase_cost": 12345.67, "purchase_date": "2025-02-28", "meter_type": "HOURS",
		"meter_reading": 15.25, "photos": []string{"tractor.jpg"}, "extra_json": gin.H{"hp": 155}}
	h.call("POST", base, worker.token, body, 403)
	tractor := h.call("POST", base, owner.token, body, 201)
	if tractor["client_uuid"] != key || tractor["status"] != "ACTIVE" || tractor["purchase_date"] != "2025-02-28" ||
		tractor["purchase_cost"] != json.Number("12345.67") || tractor["meter_reading"] != json.Number("15.25") {
		t.Fatal(tractor)
	}
	h.call("POST", base, owner.token, body, 409)
	h.call("POST", base, owner.token, gin.H{"name": "bad", "asset_group": "PLANT", "purchase_date": "2026-02-29"}, 400)
	h.call("POST", base, owner.token, gin.H{"name": "bad", "asset_group": "PLANT", "purchase_cost": -1}, 400)
	h.call("POST", base, owner.token, gin.H{"name": "bad", "asset_group": "PLANT", "ranch_id": ranch}, 400)
	private(h.call("POST", base, manager.token, gin.H{"name": "Ute 2 - Landcruiser", "asset_group": "VEHICLE"}, 201))
	fence := h.call("POST", base, owner.token, gin.H{"name": "West fence", "asset_group": "STRUCTURE", "sub_type": "Fence", "status": "DISPOSED"}, 201)
	h.call("POST", base+"/"+p.S(fence, "id")+"/report-issue", worker.token, gin.H{"version": 1}, 409)
	items := h.array(base, manager.token, "FixedAsset")
	if len(items) != 3 {
		t.Fatal(items)
	}
	for _, item := range items {
		private(item.(map[string]any))
	}
	path := base + "/" + p.S(tractor, "id")
	private(h.call("GET", path, manager.token, nil, 200))
	if h.call("GET", path, reader.token, nil, 200)["purchase_cost"] != tractor["purchase_cost"] {
		t.Fatal("只读敏感成员应能查看采购成本")
	}
	h.call("PATCH", path, reader.token, gin.H{"version": 1, "status": "DISPOSED"}, 403)
	h.call("POST", path+"/report-issue", reader.token, gin.H{"version": 1}, 403)
	h.call("DELETE", path, worker.token, nil, 403)
	h.call("POST", path+"/report-issue", worker.token, gin.H{"version": 1, "purchase_cost": 0}, 400)
	photo := []byte("verified field photo")
	upload := h.call("POST", path+"/photo-uploads", worker.token, gin.H{
		"content_type": "image/jpeg", "byte_size": len(photo), "sha256": p.Digest(string(photo)),
	}, 201)
	h.put(upload, photo)
	uploaded := h.call("POST", path+"/photo-uploads/"+p.S(upload, "upload_id")+"/complete", worker.token, gin.H{
		"completion_token": upload["completion_token"],
	}, 200)
	photoKey := p.S(uploaded, "object_key")
	clientIssue := p.ID()
	issueBody := gin.H{"version": 1, "client_uuid": clientIssue, "notes": "Flat tyre", "photos": []string{photoKey}}
	issue := h.call("POST", path+"/report-issue", worker.token, issueBody, 200)
	private(issue)
	extra := issue["extra_json"].(map[string]any)
	last := extra["last_issue"].(map[string]any)
	if issue["status"] != "BROKEN" || p.I(issue, "version") != 2 || p.I(extra, "hp") != 155 || last["notes"] != "Flat tyre" ||
		last["reported_by"] != worker.id || len(last["photos"].([]any)) != 1 {
		t.Fatal(issue)
	}
	replay := h.call("POST", path+"/report-issue", worker.token, issueBody, 200)
	if p.I(replay, "version") != 2 {
		t.Fatal(replay)
	}
	h.call("POST", path+"/report-issue", worker.token, gin.H{"version": 1, "client_uuid": p.ID(), "notes": "changed"}, 409)
	h.call("PATCH", path, manager.token, gin.H{"version": 1, "status": "ACTIVE"}, 409)
	h.call("PATCH", path, manager.token, gin.H{"version": 2, "client_uuid": p.ID()}, 400)
	update := h.call("PATCH", path, manager.token, gin.H{"version": 2, "status": "MAINTENANCE", "meter_reading": nil}, 200)
	private(update)
	if update["meter_reading"] != nil || update["status"] != "MAINTENANCE" || p.I(update, "version") != 3 ||
		h.call("GET", path, owner.token, nil, 200)["purchase_cost"] != tractor["purchase_cost"] {
		t.Fatal(update)
	}
	setPerms(readerID, "none", "admin", true)
	h.call("GET", base, reader.token, nil, 403)
	h.call("DELETE", path+"?version=2", manager.token, nil, 409)
	h.call("DELETE", path+"?version=3", manager.token, nil, 204)
	h.call("GET", path, owner.token, nil, 404)
	h.call("PATCH", path, owner.token, gin.H{"version": 4, "name": "Restore"}, 404)
	h.call("POST", path+"/report-issue", worker.token, gin.H{"version": 4}, 404)
	h.call("POST", base, owner.token, body, 409)
	if len(h.array(base, owner.token, "FixedAsset")) != 2 {
		t.Fatal("已软删资产仍出现在列表")
	}

	empty := h.ranch(owner)
	only := h.call("POST", assetRoot(empty)+"/fixed-assets", owner.token, body, 201)
	h.call("DELETE", assetRoot(empty)+"/fixed-assets/"+p.S(only, "id"), owner.token, nil, 204)
	if h.call("DELETE", root(empty), owner.token, nil, 409)["code"] != "RANCH_NOT_EMPTY" {
		t.Fatal("软删台账应保留")
	}
}

func TestFixedAssetPrivatePhotos(t *testing.T) {
	h := newHarness(t)
	owner, worker, viewer := h.login("owner-photos@example.com"), h.login("worker-photos@example.com"), h.login("viewer-photos@example.com")
	ranch, other := h.ranch(owner), h.ranch(owner)
	h.join(owner, worker, ranch, "operator")
	member := h.join(owner, viewer, ranch, "viewer")
	base := assetRoot(ranch) + "/fixed-assets"
	asset := h.call("POST", base, owner.token, gin.H{"name": "Tractor", "asset_group": "PLANT", "photos": []string{"old.jpg"}}, 201)
	path := base + "/" + p.S(asset, "id")
	data := []byte("asset field photo")
	up := h.call("POST", path+"/photo-uploads", worker.token, gin.H{"content_type": "image/jpeg", "byte_size": len(data), "sha256": p.Digest(string(data))}, 201)
	id := p.S(up, "upload_id")
	photo := "/photos/" + id
	download := photo + "/download"
	h.call("GET", path+download, viewer.token, nil, 404)
	h.put(up, data)
	h.call("POST", path+"/photo-uploads/"+id+"/complete", worker.token, gin.H{"completion_token": up["completion_token"]}, 200)
	signed := h.call("GET", path+download, viewer.token, nil, 200)
	h.download(path+download+"?variant=original", viewer.token, data)
	h.download(path+download+"?variant=thumb", viewer.token, data)
	for _, query := range []string{"?variant=preview", "?variant=", "?variant=thumb&variant=original"} {
		if failure := h.call("GET", path+download+query, viewer.token, nil, 400); failure["code"] != "INVALID_PHOTO_VARIANT" {
			t.Fatal(failure)
		}
	}
	resp, err := http.Get(p.S(signed, "download_url"))
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(resp.Body)
	if err != nil || string(raw) != string(data) || signed["expires_at"] == nil {
		t.Fatal("签名照片内容或有效期错误", err)
	}
	foreign := assetRoot(other) + "/fixed-assets/" + p.S(asset, "id")
	h.call("GET", foreign+download, owner.token, nil, 404)
	h.call("DELETE", foreign+photo, owner.token, nil, 404)
	h.call("DELETE", path+photo, worker.token, nil, 403)
	h.call("PATCH", root(ranch)+"/members/"+member, owner.token, gin.H{"module_perms": gin.H{"asset": gin.H{"level": "none"}}}, 200)
	h.call("GET", path+download, viewer.token, nil, 403)
	h.call("GET", path+download+"?variant=thumb", viewer.token, nil, 403)
	removed := h.call("DELETE", path+photo, owner.token, nil, 200)
	if string(p.JSON(removed["photos"])) != `["old.jpg"]` || p.I(removed, "version") != 2 {
		t.Fatal(removed)
	}
	h.call("GET", path+download, owner.token, nil, 404)
	h.call("DELETE", path+photo, owner.token, nil, 404)
	fake := p.ID()
	h.call("PATCH", path, owner.token, gin.H{"version": 2, "photos": []string{"verified/fixed-assets/" + p.S(asset, "id") + "/" + fake}}, 200)
	h.call("GET", path+"/photos/"+fake+"/download", owner.token, nil, 404)
}

func TestM1MovementLedgerAndReversal(t *testing.T) {
	h := newHarness(t)
	owner := h.login("ledger@example.com")
	worker := h.login("ledger-operator@example.com")
	viewer := h.login("ledger-viewer@example.com")
	ranch := h.ranch(owner)
	h.join(owner, worker, ranch, "operator")
	h.join(owner, viewer, ranch, "viewer")
	rootPath := root(ranch) + "/flocks"
	body := flockInput("Merino", 0)
	f := h.call("POST", rootPath, owner.token, body, 201)
	id := p.S(f, "id")
	if f["species"] != "SHEEP" || f["livestock_class"] != "" {
		t.Fatal(f)
	}
	path := assetRoot(ranch) + "/flocks/" + id + "/movements"
	get := func() map[string]any { return h.call("GET", rootPath+"/"+id, owner.token, nil, 200) }
	check := func(count int, quantity int64) {
		t.Helper()
		items := h.array(path, viewer.token, "LivestockMovement")
		var sum int64
		for _, raw := range items {
			row := raw.(map[string]any)
			if row["flock_id"] != id || row["created_by"] != worker.id {
				t.Fatal(row)
			}
			sum += p.I(row, "headcount_delta")
		}
		snap := get()
		if len(items) != count || sum != quantity || p.I(snap, "quantity") != sum || p.I(snap, "version") != int64(count+1) {
			t.Fatalf("期望 %d 笔合计 %d，实际 %d 笔合计 %d，快照 %v", count, quantity, len(items), sum, snap)
		}
	}
	events := []gin.H{
		{"event_type": "BIRTH", "headcount_delta": 10},
		{"event_type": "PURCHASE", "headcount_delta": 20, "unit_price": 110, "total_amount": 2200, "client_uuid": strings.ToUpper(p.ID())},
		{"event_type": "SALE", "headcount_delta": -5, "unit_price": 130.55, "total_amount": 652.75},
		{"event_type": "DEATH", "headcount_delta": -2},
		{"event_type": "COUNT_ADJUST", "headcount_delta": -1},
		{"event_type": "RECLASS", "headcount_delta": -2},
		{"event_type": "RECLASS", "headcount_delta": 2, "notes": "冲正上一笔转群"},
	}
	var purchase map[string]any
	for i, b := range events {
		b["event_date"] = "2026-01-15"
		h.call("POST", path, viewer.token, b, 403)
		out := h.call("POST", path, worker.token, b, 201)
		if i == 1 {
			purchase = out
		}
		check(i+1, []int64{10, 30, 25, 23, 22, 20, 22}[i])
	}
	if purchase["unit_price"] != json.Number("110.00") || purchase["total_amount"] != json.Number("2200.00") {
		t.Fatal(purchase)
	}
	retry := h.call("POST", path, worker.token, events[1], 200)
	if retry["id"] != purchase["id"] {
		t.Fatal(retry)
	}
	events[1]["headcount_delta"] = 21
	h.call("POST", path, worker.token, events[1], 409)
	for _, event := range []string{"DEATH", "SALE", "COUNT_ADJUST"} {
		err := h.call("POST", path, worker.token, gin.H{"event_type": event, "event_date": "2026-02-01", "headcount_delta": -23}, 409)
		if err["code"] != "INSUFFICIENT_HEADCOUNT" {
			t.Fatal(err)
		}
	}
	for _, b := range []gin.H{
		{"event_type": "BIRTH", "headcount_delta": -1},
		{"event_type": "SALE", "headcount_delta": 1},
		{"event_type": "RECLASS", "headcount_delta": 0},
		{"event_type": "COUNT_ADJUST"},
		{"event_type": "PURCHASE", "headcount_delta": 1.5},
		{"event_type": "DEATH", "headcount_delta": -1, "source_ref_id": p.ID()},
		{"event_type": "COUNT_ADJUST", "source_ref_type": "CAMERA_SESSION", "headcount_delta": 10},
		{"event_type": "COUNT_ADJUST", "source_ref_type": "FARM_TASK", "source_ref_id": p.ID(), "headcount_delta": 10},
		{"event_type": "BIRTH", "headcount_delta": 1, "created_by": owner.id},
	} {
		b["event_date"] = "2026-01-15"
		h.call("POST", path, worker.token, b, 400)
	}
	for _, method := range []string{"DELETE", "PUT", "PATCH"} {
		if w := h.request(method, path, owner.token, nil, nil); w.Code != 405 {
			t.Fatalf("%s 异动列表返回 %d，期望 405", method, w.Code)
		}
		w := h.request(method, path+"/"+p.S(purchase, "id"), owner.token, nil, nil)
		if w.Code != 404 && w.Code != 405 {
			t.Fatalf("%s 修改历史异动返回 %d", method, w.Code)
		}
	}
	for _, query := range []string{"UPDATE livestock_movements SET headcount_delta=100 WHERE id=$1", "DELETE FROM livestock_movements WHERE id=$1"} {
		if _, err := h.pool.Exec(t.Context(), query, purchase["id"]); err == nil {
			t.Fatal("数据库允许改写历史")
		}
	}
	body["version"], body["quantity"] = 8, 100
	if err := h.call("PUT", rootPath+"/"+id, owner.token, body, 409); err["code"] != "MOVEMENT_REQUIRED" {
		t.Fatal(err)
	}
	body["quantity"] = nil
	h.call("PUT", rootPath+"/"+id, owner.token, body, 409)
	check(len(events), 22)
	body["quantity"], body["status"] = 22, "inactive"
	h.call("PUT", rootPath+"/"+id, owner.token, body, 200)
	if err := h.call("POST", path, worker.token, events[0], 409); err["code"] != "FLOCK_INACTIVE" {
		t.Fatal(err)
	}
}

func TestM1OpeningBalanceAndTransactionalRollback(t *testing.T) {
	h := newHarness(t)
	a := h.login("opening@example.com")
	ranch := h.ranch(a)
	makeFlock := func(name string, qty any) (string, string) {
		body := flockInput(name, qty)
		body["species"], body["breed"] = "CATTLE", "Angus"
		f := h.call("POST", root(ranch)+"/flocks", a.token, body, 201)
		id := p.S(f, "id")
		return root(ranch) + "/flocks/" + id, assetRoot(ranch) + "/flocks/" + id + "/movements"
	}
	path, moves := makeFlock("Cows", nil)
	b := gin.H{"event_type": "BIRTH", "headcount_delta": 1, "event_date": "2026-02-01"}
	if err := h.call("POST", moves, a.token, b, 409); err["code"] != "HEADCOUNT_UNINITIALIZED" {
		t.Fatal(err)
	}
	b["event_type"], b["headcount_delta"] = "COUNT_ADJUST", -1
	h.call("POST", moves, a.token, b, 409)
	if h.call("GET", path, a.token, nil, 200)["quantity"] != nil || len(h.array(moves, a.token, "LivestockMovement")) != 0 {
		t.Fatal("空存栏被隐式覆盖")
	}
	b["headcount_delta"] = 15
	h.call("POST", moves, a.token, b, 201)
	if p.I(h.call("GET", path, a.token, nil, 200), "quantity") != 15 {
		t.Fatal("初始盘点未入账")
	}

	// 强制在 INSERT 成功后触发快照更新失败，验证事务连同幂等键一起回滚。
	full, overflow := makeFlock("Full", json.Number("9223372036854775807"))
	b["event_type"], b["headcount_delta"], b["client_uuid"] = "BIRTH", 1, p.ID()
	h.call("POST", overflow, a.token, b, 400)
	if len(h.array(overflow, a.token, "LivestockMovement")) != 0 || p.I(h.call("GET", full, a.token, nil, 200), "version") != 1 {
		t.Fatal("更新存栏失败后留下流水")
	}
	h.call("POST", moves, a.token, b, 201)
	if p.I(h.call("GET", path, a.token, nil, 200), "quantity") != 16 {
		t.Fatal("建账后异动未累加")
	}
}

func TestM1CameraObservationConfirmationRace(t *testing.T) {
	h := newHarness(t)
	owner := h.login("count@example.com")
	ranch, other := h.ranch(owner), h.ranch(owner)
	flock := h.call("POST", root(ranch)+"/flocks", owner.token, flockInput("Ewes", 42), 201)
	id := p.S(flock, "id")
	path := assetRoot(ranch) + "/flocks/" + id + "/movements"
	get := func() map[string]any { return h.call("GET", root(ranch)+"/flocks/"+id, owner.token, nil, 200) }
	camera := func(ranch, sn string) string {
		return p.S(h.call("POST", root(ranch)+"/devices", owner.token, gin.H{"name": sn, "device_sn": sn, "product_type": "ai_camera"}, 201), "id")
	}
	device := camera(ranch, "CAM-11")
	foreign := camera(other, "CAM-12")
	sessions := root(ranch) + "/devices/" + device + "/camera-sessions"
	obs := h.call("POST", sessions, owner.token, gin.H{"session_id": 17, "started_at_ms": 10, "ended_at_ms": 20, "total": 35}, 200)
	blank := h.call("POST", sessions, owner.token, gin.H{"session_id": 18, "started_at_ms": 0, "ended_at_ms": 0, "total": nil}, 200)
	if p.I(get(), "quantity") != 42 || len(h.array(path, owner.token, "LivestockMovement")) != 0 {
		t.Fatal("上传观测改变了存栏")
	}
	b := gin.H{"event_type": "COUNT_ADJUST", "event_date": "2026-03-01", "source_ref_type": "CAMERA_SESSION", "source_ref_id": foreign, "source_ref_key": obs["id"]}
	h.call("POST", path, owner.token, b, 404)
	b["source_ref_id"] = h.device(owner, ranch, "WOOL-001")
	h.call("POST", path, owner.token, b, 404)
	b["source_ref_id"], b["source_ref_key"] = device, p.ID()
	h.call("POST", path, owner.token, b, 404)
	b["source_ref_key"] = blank["id"]
	h.call("POST", path, owner.token, b, 400)
	b["source_ref_key"] = obs["id"]
	b["event_type"], b["headcount_delta"] = "SALE", -7
	h.call("POST", path, owner.token, b, 409)
	b["event_type"], b["headcount_delta"] = "COUNT_ADJUST", 35
	h.call("POST", path, owner.token, b, 409)
	delete(b, "headcount_delta")
	start := make(chan struct{})
	responses := make(chan *httptest.ResponseRecorder, 2)
	for i := 0; i < 2; i++ {
		go func() {
			<-start
			responses <- h.request("POST", path, owner.token, b, nil)
		}()
	}
	close(start)
	first, second := <-responses, <-responses
	if first.Code == 409 {
		first, second = second, first
	}
	if first.Code != 201 || second.Code != 409 {
		t.Fatalf("并发确认 %d %s / %d %s", first.Code, first.Body, second.Code, second.Body)
	}
	conflict, err := contract.Decode(second.Body)
	if err != nil || conflict["code"] != "CONFLICT" {
		t.Fatal(conflict, err)
	}
	all := h.array(path, owner.token, "LivestockMovement")
	if len(all) != 1 {
		t.Fatal(all)
	}
	m := all[0].(map[string]any)
	saved := get()
	if p.I(m, "headcount_delta") != -7 || m["source_ref_key"] != obs["id"] || m["source_ref_id"] != device ||
		m["created_by"] != owner.id || p.I(saved, "quantity") != 35 || p.I(saved, "version") != 2 {
		t.Fatal(m, saved)
	}
	zero := h.call("POST", sessions, owner.token, gin.H{"session_id": 19, "started_at_ms": 30, "ended_at_ms": 40, "total": 0}, 200)
	b["source_ref_key"], b["client_uuid"] = zero["id"], p.ID()
	adjust := h.call("POST", path, owner.token, b, 201)
	retry := h.call("POST", path, owner.token, b, 200)
	if retry["id"] != adjust["id"] || p.I(adjust, "headcount_delta") != -35 || p.I(get(), "quantity") != 0 || p.I(get(), "version") != 3 {
		t.Fatal(adjust, retry)
	}
	// 同一场次可关联另一畜群，空存栏由明确确认的实际观测建账。
	otherFlock := h.call("POST", root(ranch)+"/flocks", owner.token, flockInput("Lambs", nil), 201)
	otherID := p.S(otherFlock, "id")
	otherPath := assetRoot(ranch) + "/flocks/" + otherID + "/movements"
	delete(b, "client_uuid")
	b["source_ref_key"] = obs["id"]
	opened := h.call("POST", otherPath, owner.token, b, 201)
	if p.I(opened, "headcount_delta") != 35 || p.I(h.call("GET", root(ranch)+"/flocks/"+otherID, owner.token, nil, 200), "quantity") != 35 {
		t.Fatal(opened)
	}
	if _, err := h.pool.Exec(t.Context(), "UPDATE devices SET status='inactive',unbound_at=clock_timestamp() WHERE id=$1", device); err != nil {
		t.Fatal(err)
	}
	b["source_ref_key"] = zero["id"]
	h.call("POST", otherPath, owner.token, b, 404)
}

func TestM5CameraTransferFinanceTaskAndMapSummary(t *testing.T) {
	h := newHarness(t)
	owner := h.login("m5-camera@example.com")
	ranch, other := h.ranch(owner), h.ranch(owner)
	zoneA := h.call("POST", root(ranch)+"/zones", owner.token, gin.H{"name": "A", "area_ha": 10}, 201)
	zoneB := h.call("POST", root(ranch)+"/zones", owner.token, gin.H{"name": "B", "area_ha": 20}, 201)
	foreignZone := h.call("POST", root(other)+"/zones", owner.token, gin.H{"name": "Foreign"}, 201)
	deletedZone := h.call("POST", root(ranch)+"/zones", owner.token, gin.H{"name": "Deleted"}, 201)
	if _, err := h.pool.Exec(t.Context(), "UPDATE zones SET deleted_at=clock_timestamp() WHERE id=$1", deletedZone["id"]); err != nil {
		t.Fatal(err)
	}
	flock := h.call("POST", root(ranch)+"/flocks", owner.token, gin.H{
		"number": "M5", "name": "Mob", "flock_type": "mixed", "breed": "Merino", "zone_id": zoneA["id"],
		"quantity": 50, "health_status": "healthy", "status": "active", "species": "SHEEP", "dse_per_head": 1.5,
	}, 201)
	flockID := p.S(flock, "id")
	device := h.call("POST", root(ranch)+"/devices", owner.token, gin.H{"name": "Camera", "device_sn": "M5-CAM", "product_type": "ai_camera", "zone_id": zoneA["id"]}, 201)
	foreignDevice := h.call("POST", root(other)+"/devices", owner.token, gin.H{"name": "Other", "device_sn": "M5-OTHER", "product_type": "ai_camera"}, 201)
	cameraID := p.S(device, "id")
	sessions := root(ranch) + "/devices/" + cameraID + "/camera-sessions"
	ingest := func(session, total int64) map[string]any {
		return h.call("POST", sessions, owner.token, gin.H{"session_id": session, "started_at_ms": session * 10, "ended_at_ms": session*10 + 1, "total": total}, 200)
	}
	path := assetRoot(ranch) + "/flocks/" + flockID + "/movements"
	transferSession := ingest(1, 12)
	move := h.call("POST", path, owner.token, gin.H{"event_type": "TRANSFER", "event_date": "2026-03-01", "source_ref_type": "CAMERA_SESSION", "source_ref_id": cameraID, "source_ref_key": transferSession["id"], "to_zone_id": zoneB["id"]}, 201)
	if p.I(move, "headcount_delta") != -38 || move["from_zone_id"] != zoneA["id"] {
		t.Fatalf("bad camera transfer %v", move)
	}
	if p.S(h.call("GET", root(ranch)+"/flocks/"+flockID, owner.token, nil, 200), "zone_id") != p.S(zoneB, "id") {
		t.Fatal("transfer did not update flock zone")
	}
	saleSession := ingest(2, 5)
	saleBody := gin.H{"event_type": "SALE", "event_date": "2026-03-01", "source_ref_type": "CAMERA_SESSION", "source_ref_id": cameraID, "source_ref_key": saleSession["id"], "total_amount": 500}
	sale := h.call("POST", path, owner.token, saleBody, 201)
	purchaseSession := ingest(3, 3)
	purchase := h.call("POST", path, owner.token, map[string]any{"event_type": "PURCHASE", "event_date": "2026-03-01", "source_ref_type": "CAMERA_SESSION", "source_ref_id": cameraID, "source_ref_key": purchaseSession["id"], "total_amount": json.Number("300")}, 201)
	if p.I(sale, "headcount_delta") != -5 || p.I(purchase, "headcount_delta") != 3 {
		t.Fatalf("bad load/unload deltas: %v %v", sale, purchase)
	}
	var pending int
	if err := h.pool.QueryRow(t.Context(), "SELECT count(*) FROM finance_transactions WHERE ranch_id=$1 AND status='PENDING_REVIEW' AND source_type='LIVESTOCK_MOVEMENT'", ranch).Scan(&pending); err != nil || pending != 2 {
		t.Fatalf("camera finance pending=%d err=%v", pending, err)
	}
	h.call("POST", path, owner.token, gin.H{"event_type": "TRANSFER", "event_date": "2026-03-01", "to_zone_id": foreignZone["id"]}, 404)
	h.call("POST", path, owner.token, gin.H{"event_type": "TRANSFER", "event_date": "2026-03-01", "to_zone_id": deletedZone["id"]}, 404)
	h.call("POST", path, owner.token, gin.H{"event_type": "COUNT_ADJUST", "event_date": "2026-03-01", "source_ref_type": "CAMERA_SESSION", "source_ref_id": foreignDevice["id"], "source_ref_key": transferSession["id"]}, 404)

	task := h.call("POST", taskRoot(ranch), owner.token, gin.H{"title": "Camera count", "assignee_user_id": owner.id}, 201)
	h.call("POST", taskRoot(ranch)+"/"+p.S(task, "id")+"/apply-camera-count", owner.token, gin.H{"source_ref_id": cameraID, "source_ref_key": purchaseSession["id"]}, 200)
	var actual int
	if err := h.pool.QueryRow(t.Context(), "SELECT actual_qty::int FROM farm_tasks WHERE id=$1", task["id"]).Scan(&actual); err != nil || actual != 3 {
		t.Fatalf("camera task actual=%d err=%v", actual, err)
	}
	summary := h.call("GET", "/api/v1/ranches/"+ranch+"/zones/map-summary", owner.token, nil, 200)
	zones := summary["zones"].([]any)
	foundDSE := false
	for _, raw := range zones {
		z := raw.(map[string]any)
		if z["id"] == zoneB["id"] {
			foundDSE = p.I(z, "total_dse") == 15
		}
	}
	if !foundDSE || len(summary["recent_transfers"].([]any)) != 1 {
		t.Fatalf("bad map summary %v", summary)
	}
	manual := h.call("POST", path, owner.token, gin.H{"event_type": "TRANSFER", "event_date": "2026-03-01", "to_zone_id": zoneA["id"]}, 201)
	if p.I(manual, "headcount_delta") != 0 || manual["from_zone_id"] != zoneB["id"] {
		t.Fatalf("bad manual zone-only transfer %v", manual)
	}
	h.call("POST", path, owner.token, gin.H{"event_type": "TRANSFER", "event_date": "2026-03-01", "headcount_delta": 1, "to_zone_id": zoneB["id"]}, 400)
}
