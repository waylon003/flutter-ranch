package server

import (
	"testing"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

func TestFarmTaskTemplates(t *testing.T) {
	h := newHarness(t)
	owner, manager := h.login("templates-owner@example.com"), h.login("templates-manager@example.com")
	worker, finance := h.login("templates-worker@example.com"), h.login("templates-finance@example.com")
	ranch := h.ranch(owner)
	h.join(owner, manager, ranch, "admin")
	h.join(owner, worker, ranch, "operator")
	member := h.join(owner, finance, ranch, "viewer")
	if _, err := h.pool.Exec(t.Context(), `UPDATE ranch_members SET module_perms='{"task":{"level":"read","scope":"all"},"finance":{"level":"admin","sensitive":true}}' WHERE id=$1`, member); err != nil {
		t.Fatal(err)
	}
	base := "/api/v1" + root(ranch) + "/task-templates"
	other := "/api/v1" + root(h.ranch(owner)) + "/task-templates"
	body := gin.H{"name": "Spray", "title": "Spray north", "task_category": "PADDOCK", "activity_code": "SPRAY_FERTILISE", "default_target_type": "ZONE", "default_qty_unit": "ha", "weather_sensitive": true, "notes": "Dry only"}
	first := h.call("POST", base, manager.token, body, 201)
	id := p.S(first, "id")
	path := base + "/" + id
	if first["created_by"] != manager.id {
		t.Fatal(first)
	}
	for _, a := range []account{owner, manager, worker, finance} {
		if items := h.array(base, a.token, "FarmTaskTemplate"); len(items) != 1 || items[0].(map[string]any)["id"] != id {
			t.Fatal(items)
		}
	}
	for _, a := range []account{worker, finance} {
		h.call("POST", base, a.token, body, 403)
		h.call("PATCH", path, a.token, gin.H{"name": "Denied"}, 403)
		h.call("DELETE", path, a.token, nil, 403)
	}
	if items := h.array(other, owner.token, "FarmTaskTemplate"); len(items) != 0 {
		t.Fatal(items)
	}
	h.call("PATCH", other+"/"+id, owner.token, gin.H{"name": "Foreign"}, 404)
	h.call("DELETE", other+"/"+id, owner.token, nil, 404)
	h.call("PATCH", path, manager.token, gin.H{"task_category": "BAD"}, 400)
	h.call("PATCH", path, owner.token, gin.H{"name": " "}, 400)
	h.call("PATCH", path, owner.token, gin.H{"target_type": "ZONE"}, 400)
	updated := h.call("PATCH", path, manager.token, gin.H{"name": "Updated", "default_qty_unit": nil, "weather_sensitive": false}, 200)
	if updated["name"] != "Updated" || updated["default_qty_unit"] != nil || updated["weather_sensitive"] != false || updated["notes"] != "Dry only" {
		t.Fatal(updated)
	}
	var last map[string]any
	for i := 1; i < 30; i++ {
		last = h.call("POST", base, owner.token, gin.H{"name": "Check", "title": "Check", "task_category": "GENERAL"}, 201)
	}
	items := h.array(base, worker.token, "FarmTaskTemplate")
	if len(items) != 30 || items[0].(map[string]any)["id"] != last["id"] {
		t.Fatal("template count or ordering")
	}
	if res := h.call("POST", base, owner.token, body, 409); res["code"] != "TASK_TEMPLATE_LIMIT" {
		t.Fatal(res)
	}
	h.call("POST", other, owner.token, body, 201)
	h.call("DELETE", path, manager.token, nil, 204)
	h.call("PATCH", path, owner.token, gin.H{"name": "Deleted"}, 404)
	h.call("DELETE", path, owner.token, nil, 404)
	var deleted bool
	if err := h.pool.QueryRow(t.Context(), "SELECT deleted_at IS NOT NULL FROM farm_task_templates WHERE id=$1", id).Scan(&deleted); err != nil || !deleted {
		t.Fatal(err, deleted)
	}
	if items := h.array(base, finance.token, "FarmTaskTemplate"); len(items) != 29 {
		t.Fatal(len(items))
	}
	h.call("POST", base, owner.token, body, 201)
}
