package server

import (
	"encoding/json"
	"testing"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

func TestInventoryRestockAccountingAndRedaction(t *testing.T) {
	h := newHarness(t)
	owner := h.login("stock-owner@example.com")
	admin := h.login("stock-admin@example.com")
	worker := h.login("stock-worker@example.com")
	ranch := h.ranch(owner)
	h.join(owner, admin, ranch, "admin")
	h.join(owner, worker, ranch, "operator")
	base := root(ranch)
	inv := h.call("POST", base+"/inventories", owner.token, gin.H{"category": "FEED", "name": "Hay", "unit": "kg", "remaining_qty": 5, "cost_per_unit": 1}, 201)
	path := base + "/inventories/" + p.S(inv, "id")
	input := gin.H{"client_uuid": p.ID(), "restock_date": "2026-12-01", "quantity_added": 2.5, "total_cost": 11, "batch_no": "B-2", "expiry_date": "2027-06-30", "counterparty": "Supplier", "invoice_no": "A123"}
	h.call("POST", path+"/restock", worker.token, input, 403)
	first := h.call("POST", path+"/restock", owner.token, input, 201)
	if first["unit_cost"] != json.Number("4.4000") || first["synced_tx_id"] == nil {
		t.Fatal(first)
	}
	checkHidden := func(row map[string]any) {
		t.Helper()
		for _, key := range []string{"unit_cost", "total_cost"} {
			if _, found := row[key]; found {
				t.Fatalf("sensitive price exposed: %#v", row)
			}
		}
	}
	again := h.call("POST", path+"/restock", admin.token, input, 200)
	checkHidden(again)
	if again["id"] != first["id"] {
		t.Fatal(again)
	}
	rows := h.array(path+"/restocks", worker.token, "InventoryRestock")
	if len(rows) != 1 {
		t.Fatal(rows)
	}
	checkHidden(rows[0].(map[string]any))
	free := h.call("POST", path+"/restock", admin.token, gin.H{"restock_date": "2026-12-02", "quantity_added": 1}, 201)
	checkHidden(free)
	if free["synced_tx_id"] != nil {
		t.Fatal(free)
	}
	stock := h.array(base+"/inventories", owner.token, "FarmInventory")[0].(map[string]any)
	if stock["remaining_qty"] != json.Number("8.5000") || stock["cost_per_unit"] != json.Number("4.4000") || stock["batch_no"] != "B-2" || stock["expiry_date"] != "2027-06-30" {
		t.Fatal(stock)
	}
	txs := h.array(base+"/finance/transactions", owner.token, "FinanceTransaction")
	if len(txs) != 1 {
		t.Fatal(txs)
	}
	tx := txs[0].(map[string]any)
	if tx["id"] != first["synced_tx_id"] || tx["source_id"] != first["id"] || tx["source_type"] != "INVENTORY_RESTOCK" ||
		tx["is_cash"] != true || tx["direction"] != "OUT" || tx["status"] != "PENDING_REVIEW" || tx["amount"] != json.Number("11.00") ||
		tx["quantity"] != json.Number("2.5000") || tx["unit"] != "kg" || tx["unit_price"] != json.Number("4.4000") ||
		tx["counterparty"] != "Supplier" || tx["invoice_no"] != "A123" {
		t.Fatal(tx)
	}
	h.call("POST", path+"/restock", owner.token, gin.H{"restock_date": "2026-12-03", "quantity_added": 2, "unit_cost": 1, "total_cost": 3}, 400)
	priced := h.call("POST", path+"/restock", owner.token, gin.H{"restock_date": "2026-12-03", "quantity_added": 3, "unit_cost": 1.235}, 201)
	if priced["total_cost"] != json.Number("3.71") {
		t.Fatal(priced)
	}
	h.call("DELETE", path, owner.token, nil, 409)
}

func TestTaskInventoryCompletionRollbackAndCashOnly(t *testing.T) {
	h := newHarness(t)
	owner, worker := h.login("apply-owner@example.com"), h.login("apply-worker@example.com")
	ranch := h.ranch(owner)
	member := h.join(owner, worker, ranch, "operator")
	base := root(ranch)
	enterprise := h.call("POST", base+"/enterprises", owner.token, gin.H{"name": "Merino", "category": "SHEEP", "unit_basis": "HEAD"}, 201)
	flockBody := flockInput("Ewes", 12)
	flockBody["enterprise_id"] = enterprise["id"]
	flock := h.call("POST", base+"/flocks", owner.token, flockBody, 201)
	zone := h.call("POST", base+"/zones", owner.token, gin.H{"name": "West", "enterprise_id": enterprise["id"]}, 201)
	inv := h.call("POST", base+"/inventories", owner.token, gin.H{"category": "LIVESTOCK_TREATMENT", "name": "Drench", "unit": "ml", "remaining_qty": 0, "meat_whp_days": 7, "esi_days": 14}, 201)
	path := base + "/inventories/" + p.S(inv, "id")
	restock := h.call("POST", path+"/restock", owner.token, gin.H{"restock_date": "2026-12-01", "quantity_added": 10, "unit_cost": 2}, 201)
	task := func() string {
		return p.S(h.call("POST", taskRoot(ranch), owner.token, gin.H{"title": "Treatment", "target_type": "FLOCK", "target_id": flock["id"], "assignee_user_id": worker.id}, 201), "id")
	}
	first, second := task(), task()
	line := func(q int) gin.H {
		return gin.H{"inventory_id": inv["id"], "quantity_used": q, "applied_date": "2026-12-02", "notes": "Dose"}
	}
	failed := gin.H{"inventory_applications": []any{line(2), line(9)}, "cost_items": []any{gin.H{"item_name": "Labour", "quantity": 1, "unit_cost": 10, "total_cost": 10}}}
	if got := h.call("POST", taskRoot(ranch)+"/"+first+"/complete", worker.token, failed, 409); got["code"] != "INSUFFICIENT_STOCK" {
		t.Fatal(got)
	}
	checkState := func(stock string, apps, txs int) {
		t.Helper()
		var ok bool
		if err := h.pool.QueryRow(t.Context(), `SELECT remaining_qty=$2::numeric
            AND (SELECT count(*) FROM inventory_applications WHERE inventory_id=$1)=$3
            AND (SELECT count(*) FROM finance_transactions WHERE ranch_id=$4)=$5
            AND NOT EXISTS(SELECT 1 FROM task_cost_items WHERE ranch_id=$4)
            AND EXISTS(SELECT 1 FROM farm_tasks WHERE id=$6 AND status='TODO' AND completed_at IS NULL AND version=1)
            FROM farm_inventories WHERE id=$1`, inv["id"], stock, apps, ranch, txs, first).Scan(&ok); err != nil || !ok {
			t.Fatalf("stock=%s apps=%d txs=%d err=%v", stock, apps, txs, err)
		}
	}
	checkState("10", 0, 1)
	failed["id"], failed["status"] = first, "DONE"
	batch := gin.H{"items": []any{failed, gin.H{"id": second, "status": "DONE", "inventory_applications": []any{line(3)}}}}
	for i := 0; i < 2; i++ {
		results := h.call("POST", taskRoot(ranch)+"/sync-batch", worker.token, batch, 200)["results"].([]any)
		if results[0].(map[string]any)["error"] != "INSUFFICIENT_STOCK" || results[1].(map[string]any)["task"] == nil {
			t.Fatal(results)
		}
		checkState("7", 1, 2)
	}
	app := h.array(path+"/applications", owner.token, "InventoryApplication")[0].(map[string]any)
	if app["task_id"] != second || app["target_id"] != flock["id"] || app["whp_expires_at"] != "2026-12-09" || app["esi_expires_at"] != "2026-12-16" || app["notes"] != "Dose" {
		t.Fatal(app)
	}
	tx := h.array(base+"/finance/transactions", owner.token, "FinanceTransaction")[0].(map[string]any)
	if tx["source_type"] != "INVENTORY_APPLICATION" || tx["source_id"] != app["id"] || tx["id"] != app["synced_tx_id"] || tx["is_cash"] != false ||
		tx["asset_type"] != "FLOCK" || tx["asset_id"] != flock["id"] || tx["enterprise_id"] != enterprise["id"] || tx["amount"] != json.Number("6.00") {
		t.Fatal(tx)
	}

	finance := base + "/finance"
	account := h.call("POST", finance+"/accounts", owner.token, gin.H{"name": "Treatment", "account_code": "500", "section": "OVERHEAD", "default_tax_code": "BAS_EXCLUDED"}, 201)
	plan := h.call("POST", finance+"/plans", owner.token, gin.H{"name": "FY26", "fiscal_year_start": "2026-07-01", "fiscal_year_end": "2027-06-30"}, 201)
	for _, record := range []map[string]any{restock, app} {
		h.call("POST", finance+"/transactions/"+p.S(record, "synced_tx_id")+"/review", owner.token, gin.H{"status": "CONFIRMED", "account_id": account["id"]}, 200)
	}
	for cash, net := range map[string]string{"true": "-20.00", "false": "-26.00"} {
		report := h.call("GET", finance+"/reports/operating-bva?plan_id="+p.S(plan, "id")+"&cash_only="+cash, owner.token, nil, 200)
		if report["operating_net"] != json.Number(net) {
			t.Fatal(report)
		}
	}

	third := task()
	complete := gin.H{"inventory_applications": []any{line(1)}}
	for i := 0; i < 2; i++ {
		h.call("POST", taskRoot(ranch)+"/"+third+"/complete", worker.token, complete, 200)
	}
	checkState("6", 2, 3)
	if _, err := h.pool.Exec(t.Context(), `UPDATE ranch_members SET module_perms='{"asset":{"level":"read"}}' WHERE id=$1`, member); err != nil {
		t.Fatal(err)
	}
	h.call("POST", taskRoot(ranch)+"/"+first+"/complete", worker.token, complete, 403)
	checkState("6", 2, 3)
	direct := gin.H{"target_type": "ZONE", "target_id": zone["id"], "applied_date": "2026-12-03", "quantity_used": 1, "task_id": p.ID()}
	h.call("POST", path+"/apply", owner.token, direct, 404)
	foreign := h.call("POST", taskRoot(h.ranch(owner)), owner.token, gin.H{"title": "Other ranch"}, 201)
	direct["task_id"] = foreign["id"]
	h.call("POST", path+"/apply", owner.token, direct, 404)
	deleted := task()
	if _, err := h.pool.Exec(t.Context(), `UPDATE farm_tasks SET deleted_at=now() WHERE id=$1`, deleted); err != nil {
		t.Fatal(err)
	}
	direct["task_id"] = deleted
	h.call("POST", path+"/apply", owner.token, direct, 404)
	checkState("6", 2, 3)
	direct["task_id"] = first
	used := h.call("POST", path+"/apply", owner.token, direct, 201)
	actual := h.array(finance+"/transactions", owner.token, "FinanceTransaction")[0].(map[string]any)
	if used["task_id"] != first || actual["asset_type"] != "ZONE" || actual["asset_id"] != zone["id"] || actual["enterprise_id"] != enterprise["id"] || actual["is_cash"] != false {
		t.Fatal(used, actual)
	}
	h.call("PATCH", finance+"/transactions/"+p.S(actual, "id"), owner.token, gin.H{"is_cash": true}, 400)
	if _, err := h.pool.Exec(t.Context(), `DELETE FROM farm_tasks WHERE id=$1`, first); err != nil {
		t.Fatal(err)
	}
	var retained bool
	if err := h.pool.QueryRow(t.Context(), `SELECT task_id IS NULL AND ranch_id=$2 AND synced_tx_id=$3
        FROM inventory_applications WHERE id=$1`, used["id"], ranch, actual["id"]).Scan(&retained); err != nil || !retained {
		t.Fatalf("application retained=%v err=%v", retained, err)
	}
}
