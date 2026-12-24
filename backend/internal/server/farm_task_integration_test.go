package server

import (
	"testing"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

func taskRoot(ranch string) string { return "/api/v2/ranches/" + ranch + "/tasks" }

func TestFarmTasksTenantScopeSyncAndCompletion(t *testing.T) {
	h := newHarness(t)
	owner, worker, outsider := h.login("task-owner@example.com"), h.login("task-worker@example.com"), h.login("task-outsider@example.com")
	ranch, other := h.ranch(owner), h.ranch(owner)
	member := h.join(owner, worker, ranch, "operator")
	zone := h.call("POST", root(other)+"/zones", owner.token, gin.H{"name": "Foreign"}, 201)
	base := taskRoot(ranch)
	h.call("POST", base, owner.token, gin.H{"title": "Cross-zone", "target_type": "ZONE", "target_id": zone["id"]}, 404)
	h.call("POST", base, owner.token, gin.H{"title": "Cross-member", "assignee_user_id": outsider.id}, 404)
	task := h.call("POST", base, owner.token, gin.H{"title": "Water trough", "assignee_user_id": worker.id}, 201)
	id := p.S(task, "id")
	h.call("PATCH", base+"/"+id, owner.token, gin.H{"version": 1, "target_type": "ZONE", "target_id": zone["id"]}, 404)

	_, err := h.pool.Exec(t.Context(), `UPDATE ranch_members SET module_perms=$2::jsonb WHERE id=$1`, member,
		`{"task":{"level":"operate","scope":"assigned_only"},"iot":{"level":"none"},"asset":{"level":"none"},"finance":{"level":"none","sensitive":false}}`)
	if err != nil {
		t.Fatal(err)
	}
	if got := h.array(base, worker.token, "FarmTask"); len(got) != 1 {
		t.Fatalf("assigned task missing: %#v", got)
	}
	otherTask := h.call("POST", base, owner.token, gin.H{"title": "Another", "assignee_user_id": owner.id}, 201)
	if got := h.array(base, worker.token, "FarmTask"); len(got) != 1 {
		t.Fatalf("assigned_only leaked tasks: %#v", got)
	}
	camera := h.call("POST", root(ranch)+"/devices", owner.token, gin.H{"name": "Task camera", "device_sn": "TASK-CAM", "product_type": "ai_camera"}, 201)
	session := h.call("POST", root(ranch)+"/devices/"+p.S(camera, "id")+"/camera-sessions", owner.token,
		gin.H{"session_id": 31, "started_at_ms": 100, "ended_at_ms": 200, "total": 19}, 200)
	h.call("POST", base+"/"+id+"/apply-camera-count", worker.token,
		gin.H{"source_ref_id": camera["id"], "source_ref_key": session["id"]}, 200)
	h.call("POST", base+"/"+p.S(otherTask, "id")+"/apply-camera-count", worker.token,
		gin.H{"source_ref_id": camera["id"], "source_ref_key": session["id"]}, 404)
	h.call("POST", base+"/"+p.S(otherTask, "id")+"/complete", worker.token, gin.H{}, 404)

	batch := gin.H{"items": []any{gin.H{"id": id, "actual_qty": 2, "cost_items": []any{gin.H{"item_name": "Drench", "quantity": 1, "unit": "L", "unit_cost": 12, "total_cost": 12}}}, gin.H{"id": p.ID(), "actual_qty": 4}}}
	res := h.call("POST", base+"/sync-batch", worker.token, batch, 200)["results"].([]any)
	if len(res) != 2 || res[0].(map[string]any)["task"] == nil || res[1].(map[string]any)["error"] == nil {
		t.Fatalf("unexpected item results: %#v", res)
	}
	// Replaying replaces unsynced cost details and leaves exactly one copy.
	h.call("POST", base+"/sync-batch", worker.token, batch, 200)
	var costs int
	if err := h.pool.QueryRow(t.Context(), "SELECT count(*) FROM task_cost_items WHERE task_id=$1", id).Scan(&costs); err != nil || costs != 1 {
		t.Fatalf("sync replay costs=%d err=%v", costs, err)
	}
	h.call("POST", base+"/"+id+"/complete", worker.token, gin.H{"cost_items": []any{gin.H{"item_name": "Fuel", "quantity": 1, "unit_cost": 5, "total_cost": 5}}}, 200)
	h.call("POST", base+"/"+id+"/complete", worker.token, gin.H{}, 200)
	if err := h.pool.QueryRow(t.Context(), "SELECT count(*) FROM task_cost_items WHERE task_id=$1", id).Scan(&costs); err != nil || costs != 1 {
		t.Fatalf("repeat completion costs=%d err=%v", costs, err)
	}

	h.call("DELETE", root(ranch)+"/members/"+member, owner.token, nil, 204)
	h.call("POST", base+"/sync-batch", worker.token, gin.H{"items": []any{gin.H{"id": id}}}, 404)
	h.call("POST", base+"/"+id+"/complete", worker.token, gin.H{}, 404)
}

func TestFarmTaskCompletionRejectsCancelledAndPatchVersion(t *testing.T) {
	h := newHarness(t)
	owner := h.login("task-state@example.com")
	ranch := h.ranch(owner)
	base := taskRoot(ranch)
	task := h.call("POST", base, owner.token, gin.H{"title": "Fence"}, 201)
	id := p.S(task, "id")
	h.call("PATCH", base+"/"+id, owner.token, gin.H{"version": 1, "title": "Fence repaired"}, 200)
	h.call("PATCH", base+"/"+id, owner.token, gin.H{"version": 1, "title": "Stale"}, 409)
	_, err := h.pool.Exec(t.Context(), "UPDATE farm_tasks SET status='CANCELLED' WHERE ranch_id=$1 AND id=$2", ranch, id)
	if err != nil {
		t.Fatal(err)
	}
	h.call("POST", base+"/"+id+"/complete", owner.token, gin.H{}, 409)
}
