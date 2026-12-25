package server

import (
	"encoding/json"
	"fmt"
	"testing"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

func TestM7InventoryApplicationsWithholdingAndPermissions(t *testing.T) {
	h := newHarness(t)
	owner := h.login("m7-owner@example.com")
	reader := h.login("m7-reader@example.com")
	operator := h.login("m7-operator@example.com")
	foreignOwner := h.login("m7-foreign@example.com")
	ranch := h.ranch(owner)
	foreignRanch := h.ranch(foreignOwner)
	readerMember := h.join(owner, reader, ranch, "viewer")
	h.join(owner, operator, ranch, "operator")
	if _, err := h.pool.Exec(t.Context(), `UPDATE ranch_members SET module_perms=$2::jsonb WHERE id=$1`, readerMember,
		`{"asset":{"level":"admin"},"finance":{"level":"none","sensitive":false}}`); err != nil {
		t.Fatal(err)
	}
	zone := h.call("POST", root(ranch)+"/zones", owner.token, gin.H{"name": "M7 zone"}, 201)
	flockBody := flockInput("M7 flock", 25)
	flockBody["zone_id"] = zone["id"]
	flockBody["dse_per_head"] = json.Number("1")
	flock := h.call("POST", root(ranch)+"/flocks", owner.token, flockBody, 201)
	foreignFlock := h.call("POST", root(foreignRanch)+"/flocks", foreignOwner.token, flockInput("Foreign flock", 10), 201)
	path := "/api/v1/ranches/" + ranch + "/inventories"
	input := gin.H{"category": "LIVESTOCK_TREATMENT", "name": "Drench", "batch_no": "B-1", "expiry_date": "2027-12-31", "container_size": json.Number("10"), "unit": "ml", "remaining_qty": json.Number("10"), "low_stock_threshold": json.Number("2"), "cost_per_unit": json.Number("1.235"), "meat_whp_days": json.Number("7"), "esi_days": json.Number("14")}
	created := h.call("POST", path, owner.token, input, 201)
	invID := p.S(created, "id")
	h.call("PATCH", path+"/"+invID, owner.token, gin.H{"name": "Drench Updated", "low_stock_threshold": json.Number("3")}, 200)
	listed := h.array(path, reader.token, "FarmInventory")
	if len(listed) != 1 {
		t.Fatalf("inventory list %#v", listed)
	}
	if _, ok := listed[0].(map[string]any)["cost_per_unit"]; ok {
		t.Fatalf("reader saw unit cost %#v", listed[0])
	}
	if _, ok := listed[0].(map[string]any)["total_value"]; ok {
		t.Fatalf("reader saw total value %#v", listed[0])
	}
	date := "2026-12-24"
	applyPath := path + "/" + invID + "/apply"
	client := p.ID()
	applyBody := gin.H{"client_uuid": client, "target_type": "FLOCK", "target_id": flock["id"], "applied_date": date, "quantity_used": json.Number("2.5"), "notes": "routine"}
	app := h.call("POST", applyPath, owner.token, applyBody, 201)
	if p.S(app, "whp_expires_at") != "2026-12-31" || p.S(app, "esi_expires_at") != "2027-01-07" || fmt.Sprint(app["total_cost"]) != "3.09" || app["synced_tx_id"] == nil {
		t.Fatalf("application result %#v", app)
	}
	var remaining string
	if err := h.pool.QueryRow(t.Context(), `SELECT remaining_qty::text FROM farm_inventories WHERE ranch_id=$1 AND id=$2`, ranch, invID).Scan(&remaining); err != nil || remaining != "7.5000" {
		t.Fatalf("remaining %q err %v", remaining, err)
	}
	var amount, status string
	if err := h.pool.QueryRow(t.Context(), `SELECT amount::text,status FROM finance_transactions WHERE ranch_id=$1 AND id=$2`, ranch, app["synced_tx_id"]).Scan(&amount, &status); err != nil || amount != "3.09" || status != "PENDING_REVIEW" {
		t.Fatalf("finance amount=%s status=%s err=%v", amount, status, err)
	}
	replay := h.call("POST", applyPath, owner.token, applyBody, 200)
	if replay["id"] != app["id"] {
		t.Fatalf("idempotent replay %#v", replay)
	}
	operatorApp := h.call("POST", applyPath, operator.token, gin.H{"target_type": "FLOCK", "target_id": flock["id"], "applied_date": date, "quantity_used": json.Number("1")}, 201)
	if _, ok := operatorApp["total_cost"]; ok {
		t.Fatalf("operator saw application cost %#v", operatorApp)
	}
	h.call("POST", applyPath, owner.token, gin.H{"target_type": "FLOCK", "target_id": flock["id"], "applied_date": date, "quantity_used": json.Number("100")}, 409)
	h.call("POST", applyPath, owner.token, gin.H{"target_type": "FLOCK", "target_id": foreignFlock["id"], "applied_date": date, "quantity_used": json.Number("1")}, 404)
	apps := h.array(path+"/"+invID+"/applications", reader.token, "InventoryApplication")
	if len(apps) != 2 {
		t.Fatalf("applications %#v", apps)
	}
	if _, ok := apps[0].(map[string]any)["total_cost"]; ok {
		t.Fatalf("reader saw application cost %#v", apps[0])
	}
	flocks := h.array("/api/v1/ranches/"+ranch+"/flocks", owner.token, "Flock")
	if len(flocks) != 1 || flocks[0].(map[string]any)["in_withholding"] != true || flocks[0].(map[string]any)["withholding_until"] != "2027-01-07" {
		t.Fatalf("flock withholding %#v", flocks)
	}
	snapshotFlocks := h.array("/api/v1/ranches/"+ranch+"/flocks?as_of=2026-12-24", owner.token, "HistoricalFlock")
	if len(snapshotFlocks) != 1 || snapshotFlocks[0].(map[string]any)["in_withholding"] != true || snapshotFlocks[0].(map[string]any)["withholding_until"] != "2027-01-07" {
		t.Fatalf("snapshot withholding %#v", snapshotFlocks)
	}
	summary := h.call("GET", "/api/v1/ranches/"+ranch+"/zones/map-summary", owner.token, nil, 200)
	found := false
	for _, raw := range summary["zones"].([]any) {
		zone := raw.(map[string]any)
		for _, fraw := range zone["flocks"].([]any) {
			f := fraw.(map[string]any)
			if f["id"] == flock["id"] {
				found = f["in_withholding"] == true && f["withholding_until"] == "2027-01-07"
			}
		}
	}
	if !found {
		t.Fatalf("map summary withholding %#v", summary)
	}
	// A separate unreferenced inventory exercises successful deletion.
	other := h.call("POST", path, owner.token, gin.H{"category": "FEED", "name": "Hay", "unit": "kg", "remaining_qty": json.Number("2")}, 201)
	h.call("DELETE", path+"/"+p.S(other, "id"), owner.token, nil, 204)
	h.call("DELETE", path+"/"+invID, owner.token, nil, 409)
	redactedCreate := h.call("POST", path, reader.token, gin.H{"category": "PADDOCK_INPUT", "name": "Lime", "unit": "kg", "remaining_qty": json.Number("4"), "cost_per_unit": json.Number("2.5")}, 201)
	if _, ok := redactedCreate["cost_per_unit"]; ok {
		t.Fatalf("admin without finance:read saw create cost %#v", redactedCreate)
	}
	redactedPatch := h.call("PATCH", path+"/"+p.S(redactedCreate, "id"), reader.token, gin.H{"cost_per_unit": json.Number("3.5")}, 200)
	if _, ok := redactedPatch["cost_per_unit"]; ok {
		t.Fatalf("admin without finance:read saw patch cost %#v", redactedPatch)
	}
}
