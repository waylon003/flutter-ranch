package server

import (
	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
	"testing"
)

func TestMapPinsLifecycle(t *testing.T) {
	h := newHarness(t)
	owner, worker, reader := h.login("pin@example.com"), h.login("pin-worker@example.com"), h.login("pin-read@example.com")
	ranch, other := h.ranch(owner), h.ranch(owner)
	h.join(owner, worker, ranch, "operator")
	h.join(owner, reader, ranch, "viewer")
	path := assetRoot(ranch) + "/map-pins"
	foreign := h.call("POST", root(other)+"/zones", owner.token, gin.H{"name": "other"}, 201)
	body := gin.H{"pin_type": "HAZARD", "name": "Wire", "lat": -31.25, "lng": 120, "zone_id": foreign["id"]}
	h.call("POST", path, reader.token, body, 403)
	h.call("POST", path, worker.token, body, 404)
	delete(body, "zone_id")
	pin := h.call("POST", path, worker.token, body, 201)
	id := "/" + p.S(pin, "id")
	if len(h.array(path, reader.token, "MapPin")) != 1 {
		t.Fatal("missing pin")
	}
	h.call("PATCH", assetRoot(other)+"/map-pins"+id, owner.token, gin.H{"name": "cross"}, 404)
	h.call("PATCH", path+id, worker.token, gin.H{"lat": 91}, 400)
	h.call("PATCH", path+id, worker.token, gin.H{"name": " "}, 400)
	resolved := h.call("PATCH", path+id, worker.token, gin.H{"status": "RESOLVED", "name": "Fixed", "lng": 121}, 200)
	if resolved["resolved_by"] != worker.id || resolved["resolved_at"] == nil || resolved["name"] != "Fixed" || len(h.array(path+"?status=ACTIVE", owner.token, "MapPin")) != 0 {
		t.Fatal(resolved)
	}
	if len(h.array(path+"?status=RESOLVED", owner.token, "MapPin")) != 1 {
		t.Fatal("missing resolved pin")
	}
	pin = h.call("PATCH", path+id, worker.token, gin.H{"status": "ACTIVE"}, 200)
	if pin["resolved_by"] != nil || pin["resolved_at"] != nil {
		t.Fatal(pin)
	}
	summary := h.call("GET", assetRoot(ranch)+"/zones/map-summary", owner.token, nil, 200)
	if len(summary["pins"].([]any)) != 1 {
		t.Fatal(summary)
	}
	h.call("DELETE", path+id, worker.token, nil, 403)
	h.call("DELETE", path+id, owner.token, nil, 204)
	h.call("PATCH", path+id, owner.token, gin.H{"name": "gone"}, 404)
	if len(h.array(path+"?status=ALL", owner.token, "MapPin")) != 0 {
		t.Fatal("soft deletion")
	}
}

func TestTransferTaskPosting(t *testing.T) {
	h := newHarness(t)
	owner := h.login("transfer@example.com")
	ranch, other := h.ranch(owner), h.ranch(owner)
	zones := root(ranch) + "/zones"
	a := h.call("POST", zones, owner.token, gin.H{"name": "A", "target_dse_per_ha": 8}, 201)
	dest := h.call("POST", zones, owner.token, gin.H{"name": "B"}, 201)
	foreign := h.call("POST", root(other)+"/zones", owner.token, gin.H{"name": "other"}, 201)
	h.call("PATCH", zones+"/"+p.S(dest, "id"), owner.token, gin.H{"version": 1, "target_dse_per_ha": 12}, 200)
	body := flockInput("transfer", 50)
	body["zone_id"] = a["id"]
	flock := h.call("POST", root(ranch)+"/flocks", owner.token, body, 201)
	flockPath := root(ranch) + "/flocks/" + p.S(flock, "id")
	tasks := taskRoot(ranch)
	input := gin.H{"title": "Move", "activity_code": "ROTATIONAL_MOVE", "target_type": "FLOCK", "target_id": flock["id"], "to_zone_id": foreign["id"]}
	h.call("POST", tasks, owner.token, input, 404)
	input["to_zone_id"] = dest["id"]
	task := h.call("POST", tasks, owner.token, input, 201)
	path := tasks + "/" + p.S(task, "id")
	h.call("PATCH", path, owner.token, gin.H{"version": 1, "to_zone_id": foreign["id"]}, 404)
	h.call("PATCH", path, owner.token, gin.H{"version": 1, "to_zone_id": dest["id"]}, 200)
	summary := func() map[string]any {
		return h.call("GET", assetRoot(ranch)+"/zones/map-summary", owner.token, nil, 200)
	}
	before := summary()
	if len(before["pending_transfer_tasks"].([]any)) != 1 || before["zones"].([]any)[0].(map[string]any)["last_grazed_at"] != nil {
		t.Fatal(before)
	}
	inventory := assetRoot(ranch) + "/inventories"
	product := h.call("POST", inventory, owner.token, gin.H{"category": "FEED", "name": "Hay", "unit": "kg", "remaining_qty": 2, "esi_days": 10}, 201)
	var today, businessDate string
	if err := h.pool.QueryRow(t.Context(), "select current_date::text,(now() at time zone time_zone)::date::text from ranches where id=$1", ranch).Scan(&today, &businessDate); err != nil {
		t.Fatal(err)
	}
	app := h.call("POST", inventory+"/"+p.S(product, "id")+"/apply", owner.token, gin.H{"target_type": "ZONE", "target_id": a["id"], "quantity_used": 1, "applied_date": today}, 201)
	// 异动插入之后的库存领用失败，任务、异动、畜群必须一起回滚。
	rejected := h.call("POST", path+"/complete", owner.token, gin.H{"actual_qty": 42,
		"inventory_applications": []any{gin.H{"inventory_id": product["id"], "quantity_used": 10, "applied_date": today}}}, 409)
	unchanged := h.call("GET", flockPath, owner.token, nil, 200)
	if rejected["code"] != "INSUFFICIENT_STOCK" || unchanged["zone_id"] != a["id"] || p.I(unchanged, "quantity") != 50 ||
		len(summary()["recent_transfers"].([]any)) != 0 || len(summary()["pending_transfer_tasks"].([]any)) != 1 {
		t.Fatal(rejected, unchanged)
	}
	h.call("POST", path+"/complete", owner.token, gin.H{"actual_qty": 47.5, "notes": "counted"}, 200)
	h.call("POST", path+"/complete", owner.token, gin.H{"actual_qty": 100}, 200)
	after := summary()
	z := after["zones"].([]any)[0].(map[string]any)
	if p.I(z, "target_dse_per_ha") != 8 || z["last_grazed_at"] != businessDate || z["zone_withholding_until"] == nil || z["zone_withholding_until"] != app["esi_expires_at"] || len(after["pending_transfer_tasks"].([]any)) != 0 {
		t.Fatal(after)
	}
	moves := h.array(assetRoot(ranch)+"/flocks/"+p.S(flock, "id")+"/movements", owner.token, "LivestockMovement")
	if len(moves) != 1 {
		t.Fatal(moves)
	}
	m := moves[0].(map[string]any)
	if p.I(m, "headcount_delta") != -2 || m["source_ref_type"] != "FARM_TASK" || m["target_task_id"] != task["id"] || m["notes"] != "counted" || m["from_zone_id"] != a["id"] {
		t.Fatal(moves)
	}
	camera := h.call("POST", root(ranch)+"/devices", owner.token, gin.H{"name": "Cam", "device_sn": "MOVE-CAM", "product_type": "ai_camera"}, 201)
	session := h.call("POST", root(ranch)+"/devices/"+p.S(camera, "id")+"/camera-sessions", owner.token, gin.H{"session_id": 2, "started_at_ms": 10, "ended_at_ms": 20, "total": 51}, 200)
	input["to_zone_id"] = a["id"]
	next := h.call("POST", tasks, owner.token, input, 201)
	h.call("POST", tasks+"/"+p.S(next, "id")+"/apply-camera-count", owner.token, gin.H{"source_ref_id": camera["id"], "source_ref_key": session["id"]}, 200)
	h.call("POST", tasks+"/sync-batch", owner.token, gin.H{"items": []any{gin.H{"id": next["id"], "status": "DONE", "actual_qty": 99}}}, 200)
	result := h.call("GET", flockPath, owner.token, nil, 200)
	latest := summary()["recent_transfers"].([]any)[0].(map[string]any)
	if result["zone_id"] != a["id"] || p.I(result, "quantity") != 51 || p.I(latest, "headcount_delta") != 3 || latest["source_ref_type"] != "CAMERA_SESSION" || latest["source_ref_key"] != session["id"] {
		t.Fatal(result, latest)
	}
	input["to_zone_id"] = dest["id"]
	// 已有人工异动关联任务，完工不能再次迁区或覆盖现有头数。
	posted := h.call("POST", tasks, owner.token, input, 201)
	h.call("POST", assetRoot(ranch)+"/flocks/"+p.S(flock, "id")+"/movements", owner.token,
		gin.H{"event_date": today, "event_type": "TRANSFER", "target_task_id": posted["id"], "to_zone_id": dest["id"]}, 201)
	h.call("POST", tasks+"/"+p.S(posted, "id")+"/complete", owner.token, gin.H{"actual_qty": 5}, 200)
	if p.I(h.call("GET", flockPath, owner.token, nil, 200), "quantity") != 51 || len(summary()["recent_transfers"].([]any)) != 3 {
		t.Fatal("already posted transfer repeated")
	}
	input["to_zone_id"] = a["id"]
	failed := h.call("POST", tasks, owner.token, input, 201)
	if _, err := h.pool.Exec(t.Context(), "UPDATE flocks SET status='inactive' WHERE id=$1", flock["id"]); err != nil {
		t.Fatal(err)
	}
	h.call("POST", tasks+"/"+p.S(failed, "id")+"/complete", owner.token, gin.H{}, 409)
	if len(summary()["pending_transfer_tasks"].([]any)) != 1 || len(summary()["recent_transfers"].([]any)) != 3 {
		t.Fatal("failed posting did not roll back")
	}
}
