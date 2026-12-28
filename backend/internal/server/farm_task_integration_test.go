package server

import (
	"testing"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

func taskRoot(ranch string) string { return "/api/v1/ranches/" + ranch + "/tasks" }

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

func TestFarmTaskBatchCompletionPostsCostsOnce(t *testing.T) {
	h := newHarness(t)
	owner := h.login("task-batch@example.com")
	ranch := h.ranch(owner)
	base := taskRoot(ranch)
	id := p.S(h.call("POST", base, owner.token, gin.H{"title": "Fence"}, 201), "id")
	costs := []any{
		gin.H{"item_name": "Wire", "quantity": 2, "unit_cost": 3.5, "total_cost": 7},
		gin.H{"item_name": "Fuel", "quantity": 1, "unit_cost": 5, "total_cost": 5},
	}
	item := gin.H{"id": id, "status": "DONE", "actual_qty": 3, "cost_items": costs}
	batch := gin.H{"items": []any{item, item}}
	res := h.call("POST", base+"/sync-batch", owner.token, batch, 200)["results"].([]any)
	if len(res) != 2 {
		t.Fatalf("missing item result: %#v", res)
	}
	for _, result := range res {
		task, ok := result.(map[string]any)["task"].(map[string]any)
		if !ok || task["status"] != "DONE" || p.S(task, "completed_at") == "" || p.I(task, "version") != 2 {
			t.Fatalf("unexpected completion: %#v", result)
		}
		for _, cost := range task["cost_items"].([]any) {
			if p.S(cost.(map[string]any), "synced_tx_id") == "" {
				t.Fatalf("missing transaction: %#v", cost)
			}
		}
	}
	h.call("POST", base+"/sync-batch", owner.token, batch, 200)
	h.call("POST", base+"/"+id+"/complete", owner.token, gin.H{"cost_items": costs}, 200)
	var posted, total int
	err := h.pool.QueryRow(t.Context(), `SELECT count(*) FILTER (WHERE c.synced_tx_id=x.id
		AND x.direction='OUT' AND x.status='PENDING_REVIEW' AND x.amount=c.total_cost
		AND x.tx_date=t.completed_at::date AND t.version=2 AND t.actual_qty=3), count(*)
		FROM finance_transactions x
		LEFT JOIN task_cost_items c ON c.ranch_id=x.ranch_id AND c.id=x.source_id AND c.task_id=$2
		LEFT JOIN farm_tasks t ON t.ranch_id=c.ranch_id AND t.id=c.task_id
		WHERE x.ranch_id=$1 AND x.source_type='FARM_TASK'`, ranch, id).Scan(&posted, &total)
	if err != nil || posted != len(costs) || total != posted {
		t.Fatalf("posted=%d total=%d err=%v", posted, total, err)
	}
	if res := h.call("POST", base+"/"+id+"/cancel", owner.token, gin.H{}, 409); res["code"] != "TASK_ALREADY_DONE" {
		t.Fatalf("unexpected conflict: %#v", res)
	}
}

func TestFarmTaskBatchFinanceFailureRollsBackOnlyFailedItem(t *testing.T) {
	h := newHarness(t)
	owner := h.login("task-rollback@example.com")
	base := taskRoot(h.ranch(owner))
	id := p.S(h.call("POST", base, owner.token, gin.H{"title": "Fence"}, 201), "id")
	// 在独立测试 schema 内模拟流水写入失败，验证任务状态和费用明细一并回滚。
	if _, err := h.pool.Exec(t.Context(), `ALTER TABLE finance_transactions ADD CHECK (description <> 'Rejected')`); err != nil {
		t.Fatal(err)
	}
	batch := gin.H{"items": []any{
		gin.H{"id": id, "status": "DONE", "cost_items": []any{
			gin.H{"item_name": "Rejected", "quantity": 1, "unit_cost": 5, "total_cost": 5},
		}},
		gin.H{"id": id, "status": "IN_PROGRESS"},
	}}
	res := h.call("POST", base+"/sync-batch", owner.token, batch, 200)["results"].([]any)
	if len(res) != 2 || res[0].(map[string]any)["error"] == nil {
		t.Fatalf("expected per-item failure: %#v", res)
	}
	task, ok := res[1].(map[string]any)["task"].(map[string]any)
	if !ok || task["status"] != "IN_PROGRESS" || p.I(task, "version") != 2 || task["completed_at"] != nil || len(task["cost_items"].([]any)) != 0 {
		t.Fatalf("incomplete rollback: %#v", res)
	}
}

func TestFarmTaskCancellation(t *testing.T) {
	h := newHarness(t)
	owner, worker := h.login("task-cancel@example.com"), h.login("task-operator@example.com")
	ranch := h.ranch(owner)
	h.join(owner, worker, ranch, "operator")
	base := taskRoot(ranch)
	for _, status := range []string{"TODO", "IN_PROGRESS"} {
		task := h.call("POST", base, owner.token, gin.H{"title": "Fence", "assignee_user_id": worker.id}, 201)
		id := p.S(task, "id")
		path := base + "/" + id
		sync := func(status string) map[string]any {
			batch := gin.H{"items": []any{gin.H{"id": id, "status": status}}}
			return h.call("POST", base+"/sync-batch", worker.token, batch, 200)["results"].([]any)[0].(map[string]any)
		}
		version := int64(1)
		if status == "IN_PROGRESS" {
			if res := sync(status); res["task"] == nil {
				t.Fatalf("start: %#v", res)
			}
			version++
		}
		h.call("POST", path+"/cancel", worker.token, gin.H{}, 403)
		if res := sync("CANCELLED"); res["error"] != "FORBIDDEN" {
			t.Fatalf("batch cancellation: %#v", res)
		}
		cancelled := h.call("POST", path+"/cancel", owner.token, gin.H{}, 200)
		if cancelled["status"] != "CANCELLED" || p.I(cancelled, "version") != version+1 || cancelled["completed_at"] != nil {
			t.Fatalf("cancel %s: %#v", status, cancelled)
		}
		if res := h.call("POST", path+"/cancel", owner.token, gin.H{}, 409); res["code"] != "TASK_CANCELLED" {
			t.Fatalf("unexpected conflict: %#v", res)
		}
		h.call("POST", path+"/complete", owner.token, gin.H{}, 409)
		if res := sync("DONE"); res["error"] != "TASK_STATE_CONFLICT" {
			t.Fatalf("cancelled task completed: %#v", res)
		}
	}
}

func TestFarmTaskPatchClearAndVersion(t *testing.T) {
	h := newHarness(t)
	owner := h.login("task-state@example.com")
	ranch := h.ranch(owner)
	base := taskRoot(ranch)
	zone := h.call("POST", root(ranch)+"/zones", owner.token, gin.H{"name": "West"}, 201)
	enterprise := h.call("POST", "/api/v1"+root(ranch)+"/enterprises", owner.token, gin.H{"name": "Merino", "category": "SHEEP", "unit_basis": "HEAD"}, 201)
	task := h.call("POST", base, owner.token, gin.H{
		"title": "Fence", "target_type": "ZONE", "target_id": zone["id"], "enterprise_id": enterprise["id"],
		"assignee_user_id": owner.id, "planned_date": "2026-12-25", "planned_qty": 5, "notes": "West\ngate",
	}, 201)
	id := p.S(task, "id")
	updated := h.call("PATCH", base+"/"+id, owner.token, gin.H{"version": 1, "title": "Fence repaired"}, 200)
	if updated["notes"] != "West\ngate" || updated["target_id"] != zone["id"] {
		t.Fatalf("omitted fields changed: %#v", updated)
	}
	h.call("PATCH", base+"/"+id, owner.token, gin.H{"version": 1, "title": "Stale"}, 409)
	cleared := h.call("PATCH", base+"/"+id, owner.token, gin.H{
		"version": 2, "target_type": "NONE", "target_id": nil, "enterprise_id": nil,
		"assignee_user_id": nil, "planned_date": nil, "planned_qty": nil, "notes": "",
	}, 200)
	for _, key := range []string{"target_id", "enterprise_id", "assignee_user_id", "planned_date", "planned_qty"} {
		if value, ok := cleared[key]; !ok || value != nil {
			t.Fatalf("%s not cleared: %#v", key, cleared)
		}
	}
	if cleared["notes"] != "" || cleared["target_type"] != "NONE" {
		t.Fatalf("unexpected patch: %#v", cleared)
	}
}
