package server

import (
	"context"
	"encoding/json"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

func TestFinancePermissionIsolationValidationAndReviewState(t *testing.T) {
	h := newHarness(t)
	owner := h.login("finance-owner@example.com")
	operator := h.login("finance-operator@example.com")
	viewer := h.login("finance-viewer@example.com")
	manager := h.login("finance-sensitive-manager@example.com")
	ranch := h.ranch(owner)
	operatorMember := h.join(owner, operator, ranch, "operator")
	viewerMember := h.join(owner, viewer, ranch, "viewer")
	managerMember := h.join(owner, manager, ranch, "operator")
	_, err := h.pool.Exec(context.Background(), `UPDATE ranch_members SET module_perms=jsonb_set(coalesce(module_perms,'{}'::jsonb),'{finance}','{"level":"operate","sensitive":false}') WHERE ranch_id=$1 AND id=$2`, ranch, operatorMember)
	if err != nil {
		t.Fatal(err)
	}
	_, err = h.pool.Exec(context.Background(), `UPDATE ranch_members SET module_perms=jsonb_set(coalesce(module_perms,'{}'::jsonb),'{finance}','{"level":"admin","sensitive":false}') WHERE ranch_id=$1 AND id=$2`, ranch, managerMember)
	if err != nil {
		t.Fatal(err)
	}
	_, err = h.pool.Exec(context.Background(), `UPDATE ranch_members SET module_perms=jsonb_set(coalesce(module_perms,'{}'::jsonb),'{finance}','{"level":"read","sensitive":true}') WHERE ranch_id=$1 AND id=$2`, ranch, viewerMember)
	if err != nil {
		t.Fatal(err)
	}
	base := "/api/v1" + root(ranch) + "/finance"
	h.call("POST", base+"/templates/apply", owner.token, gin.H{"template": "AU_MIXED_FARM"}, 201)
	var labourID string
	if err := h.pool.QueryRow(context.Background(), "SELECT id::text FROM finance_accounts WHERE ranch_id=$1 AND account_code='65010'", ranch).Scan(&labourID); err != nil {
		t.Fatal(err)
	}
	h.call("PATCH", base+"/accounts/"+labourID, manager.token, gin.H{"name": "Private wage"}, 403)
	h.call("DELETE", base+"/accounts/"+labourID, manager.token, nil, 403)
	accountResponse := h.request("GET", base+"/accounts", operator.token, nil, nil)
	if accountResponse.Code != 200 || strings.Contains(accountResponse.Body.String(), "65010") {
		t.Fatalf("sensitive account leaked or request failed: %d %s", accountResponse.Code, accountResponse.Body.String())
	}
	h.call("POST", base+"/transactions", operator.token, gin.H{"tx_date": "2025-07-01", "direction": "OUT", "amount": 10, "account_id": labourID}, 403)
	h.call("POST", base+"/templates/apply", viewer.token, gin.H{"template": "AU_MIXED_FARM"}, 403)
	enterprise := h.call("POST", "/api/v1"+root(ranch)+"/enterprises", owner.token, gin.H{"name": "Merino", "category": "SHEEP", "unit_basis": "HEAD"}, 201)
	plan := h.call("POST", base+"/plans", owner.token, gin.H{"name": "FY25", "fiscal_year_start": "2025-07-01", "fiscal_year_end": "2026-06-30"}, 201)
	if plan["currency"] != "AUD" {
		t.Fatalf("default budget currency = %v", plan["currency"])
	}
	nzd := h.call("POST", base+"/plans", owner.token, gin.H{"name": "NZ FY25", "fiscal_year_start": "2025-07-01", "fiscal_year_end": "2026-06-30", "currency": "nzd"}, 201)
	if nzd["currency"] != "NZD" {
		t.Fatalf("normalized budget currency = %v", nzd["currency"])
	}
	h.call("POST", base+"/plans", owner.token, gin.H{"name": "Bad currency", "fiscal_year_start": "2025-07-01", "fiscal_year_end": "2026-06-30", "currency": "USD"}, 400)
	updatedPlan := h.call("PATCH", base+"/plans/"+p.S(plan, "id"), owner.token, gin.H{"currency": "nzd"}, 200)
	if updatedPlan["currency"] != "NZD" {
		t.Fatalf("updated budget currency = %v", updatedPlan["currency"])
	}
	h.call("PATCH", base+"/plans/"+p.S(plan, "id"), owner.token, gin.H{"currency": "CNY"}, 400)
	linesPath := base + "/plans/" + p.S(plan, "id") + "/lines"
	bad := gin.H{"lines": []any{gin.H{"enterprise_id": p.S(enterprise, "id"), "account_id": labourID, "month_date": "2025-07-01", "calc_mode": "DRIVER", "driver_type": "PER_HEAD_TREATMENT", "driver_params": gin.H{"headcount": -1, "unit_price": 5}}}}
	h.call("PUT", linesPath, owner.token, bad, 400)
	bad["lines"] = []any{gin.H{"enterprise_id": p.S(enterprise, "id"), "account_id": labourID, "month_date": "2025-07-02", "calc_mode": "FIXED", "driver_params": gin.H{}, "budget_amount": 10}}
	h.call("PUT", linesPath, owner.token, bad, 400)
	valid := gin.H{"lines": []any{gin.H{"enterprise_id": p.S(enterprise, "id"), "account_id": labourID, "month_date": "2025-07-01", "calc_mode": "DRIVER", "driver_type": "PER_HEAD_TREATMENT", "driver_params": gin.H{"headcount": 4965, "times": 1, "ratio": 1, "unit_price": 11}}}}
	lineResult := h.call("PUT", linesPath, owner.token, valid, 200)
	if got := lineResult["lines"].([]any)[0].(map[string]any)["budget_amount"]; got != "54615.00" && got != json.Number("54615.00") {
		t.Fatalf("golden budget amount = %v", got)
	}
	ownerLines := h.request("GET", linesPath, owner.token, nil, nil)
	var ownerItems []any
	if ownerLines.Code != 200 || json.Unmarshal(ownerLines.Body.Bytes(), &ownerItems) != nil || len(ownerItems) != 1 {
		t.Fatalf("owner budget lines = %d %s", ownerLines.Code, ownerLines.Body.String())
	}
	operatorLines := h.request("GET", linesPath, operator.token, nil, nil)
	if operatorLines.Code != 200 || strings.Contains(operatorLines.Body.String(), labourID) {
		t.Fatalf("sensitive budget line leaked or read failed: %d %s", operatorLines.Code, operatorLines.Body.String())
	}
	tx := h.call("POST", base+"/transactions", owner.token, gin.H{"tx_date": "2025-07-01", "direction": "OUT", "amount": 0, "account_id": labourID}, 201)
	h.call("POST", base+"/transactions/"+p.S(tx, "id")+"/review", owner.token, gin.H{"status": "CONFIRMED"}, 200)
	h.call("POST", base+"/transactions/"+p.S(tx, "id")+"/review", owner.token, gin.H{"status": "VOID"}, 409)
	for _, entry := range []struct {
		code, direction string
		amount          float64
	}{{"41010", "IN", 3400}, {"51020", "OUT", 74531.50}, {"65010", "OUT", 29436.69}, {"61010", "OUT", 191794.17}} {
		var accountID string
		if err := h.pool.QueryRow(context.Background(), "SELECT id::text FROM finance_accounts WHERE ranch_id=$1 AND account_code=$2", ranch, entry.code).Scan(&accountID); err != nil {
			t.Fatal(err)
		}
		actual := h.call("POST", base+"/transactions", owner.token, gin.H{"tx_date": "2025-07-01", "direction": entry.direction, "amount": entry.amount, "account_id": accountID}, 201)
		h.call("POST", base+"/transactions/"+p.S(actual, "id")+"/review", owner.token, gin.H{"status": "CONFIRMED"}, 200)
	}
	full := h.call("GET", base+"/reports/operating-bva?plan_id="+p.S(plan, "id"), owner.token, nil, 200)
	if full["excludes_stock_valuation"] != true || full["operating_net"] != json.Number("-292362.36") {
		t.Fatalf("sensitive BvA golden result = %#v", full)
	}
	h.call("GET", base+"/reports/operating-bva?plan_id="+p.ID(), owner.token, nil, 404)
	months := full["months"].([]any)
	if len(months) != 12 {
		t.Fatalf("BvA month count = %d", len(months))
	}
	if first := months[0].(map[string]any); first["month_date"] != "2025-07-01T00:00:00Z" && first["month_date"] != "2025-07-01" {
		t.Fatalf("unexpected first BvA month %#v", first)
	}
	noAccount := h.call("POST", base+"/transactions", owner.token, gin.H{"tx_date": "2025-07-02", "direction": "OUT", "amount": 5}, 201)
	h.call("POST", base+"/transactions/"+p.S(noAccount, "id")+"/review", owner.token, gin.H{"status": "CONFIRMED", "account_id": p.ID()}, 404)
	h.call("POST", base+"/transactions/"+p.S(noAccount, "id")+"/review", owner.token, gin.H{"status": "CONFIRMED", "account_id": labourID, "enterprise_id": p.S(enterprise, "id")}, 200)
	var selectedAccount, selectedEnterprise, reviewStatus string
	if err := h.pool.QueryRow(context.Background(), "SELECT account_id::text,enterprise_id::text,status FROM finance_transactions WHERE id=$1", p.S(noAccount, "id")).Scan(&selectedAccount, &selectedEnterprise, &reviewStatus); err != nil || selectedAccount != labourID || selectedEnterprise != p.S(enterprise, "id") || reviewStatus != "CONFIRMED" {
		t.Fatalf("review selections account=%s enterprise=%s status=%s err=%v", selectedAccount, selectedEnterprise, reviewStatus, err)
	}
	otherYear := h.call("POST", base+"/transactions", owner.token, gin.H{"tx_date": "2024-06-30", "direction": "IN", "amount": 9999, "account_id": labourID}, 201)
	h.call("POST", base+"/transactions/"+p.S(otherYear, "id")+"/review", owner.token, gin.H{"status": "CONFIRMED"}, 200)
	filteredEnterprise := h.call("GET", base+"/reports/operating-bva?plan_id="+p.S(plan, "id")+"&enterprise_id="+p.S(enterprise, "id"), owner.token, nil, 200)
	if got := filteredEnterprise["actual"].(map[string]any)["LABOUR"]; got != json.Number("5.00") {
		t.Fatalf("enterprise filtered actual = %#v", filteredEnterprise["actual"])
	}
	updatedFull := h.call("GET", base+"/reports/operating-bva?plan_id="+p.S(plan, "id"), owner.token, nil, 200)
	if got := updatedFull["operating_net"]; got != json.Number("-292367.36") {
		t.Fatalf("out-of-fiscal-year transaction was included: net=%v", got)
	}
	filtered := h.call("GET", base+"/reports/operating-bva?plan_id="+p.S(plan, "id"), operator.token, nil, 200)
	if _, ok := filtered["operating_net"]; ok {
		t.Fatal("non-sensitive report exposed ranch net")
	}
	if strings.Contains(string(p.JSON(filtered["actual"])), "LABOUR") {
		t.Fatal("non-sensitive report exposed LABOUR")
	}
	for _, month := range filtered["months"].([]any) {
		if _, ok := month.(map[string]any)["operating_net"]; ok {
			t.Fatal("non-sensitive monthly report exposed operating net")
		}
	}
	task := h.call("POST", "/api/v1"+root(ranch)+"/tasks", owner.token, gin.H{"title": "Drench flock"}, 201)
	taskPath := "/api/v1" + root(ranch) + "/tasks/" + p.S(task, "id")
	cost := gin.H{"cost_items": []any{gin.H{"item_name": "Drench", "quantity": 1, "unit": "dose", "unit_cost": 20, "total_cost": 20, "account_id": labourID}}}
	h.call("POST", taskPath+"/complete", owner.token, cost, 200)
	h.call("POST", taskPath+"/complete", owner.token, gin.H{}, 200)
	var syncedCount, txCount int
	if err := h.pool.QueryRow(context.Background(), "SELECT count(*),count(synced_tx_id) FROM task_cost_items WHERE task_id=$1", p.S(task, "id")).Scan(&syncedCount, &txCount); err != nil || syncedCount != 1 || txCount != 1 {
		t.Fatalf("task cost sync rows=%d synced=%d err=%v", syncedCount, txCount, err)
	}
	flock := h.call("POST", root(ranch)+"/flocks", owner.token, flockInput("FINANCE-FLOCK", int64(10)), 201)
	movement := h.call("POST", "/api/v1"+root(ranch)+"/flocks/"+p.S(flock, "id")+"/movements", owner.token, gin.H{"event_type": "PURCHASE", "event_date": "2025-07-01", "headcount_delta": 2, "unit_price": 100, "total_amount": 200}, 201)
	var movementTxCount int
	if err := h.pool.QueryRow(context.Background(), "SELECT count(*) FROM finance_transactions WHERE ranch_id=$1 AND source_type='LIVESTOCK_MOVEMENT' AND source_id=$2", ranch, p.S(movement, "id")).Scan(&movementTxCount); err != nil || movementTxCount != 1 {
		t.Fatalf("livestock purchase finance rows=%d err=%v", movementTxCount, err)
	}
}
