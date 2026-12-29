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
		actual := h.call("POST", base+"/transactions", owner.token, gin.H{"tx_date": "2025-07-01", "direction": entry.direction, "amount": entry.amount, "tax_code": "BAS_EXCLUDED", "account_id": accountID}, 201)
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

func TestFinanceExportsGSTAndRevert(t *testing.T) {
	h := newHarness(t)
	owner := h.login("gst-owner@example.com")
	op := h.login("gst-operator@example.com")
	ranch := h.ranch(owner)
	member := h.join(owner, op, ranch, "operator")
	if _, err := h.pool.Exec(t.Context(), `UPDATE ranch_members SET module_perms='{"finance":{"level":"operate","sensitive":false}}' WHERE ranch_id=$1 AND id=$2`, ranch, member); err != nil {
		t.Fatal(err)
	}
	base := "/api/v1" + root(ranch) + "/finance"
	labour := h.call("POST", base+"/accounts", owner.token, gin.H{"name": "Wages", "account_code": "600", "section": "LABOUR"}, 201)
	sale := h.call("POST", base+"/accounts", owner.token, gin.H{"name": "=Sales", "account_code": "400", "section": "INCOME"}, 201)
	if labour["default_tax_code"] != "BAS_EXCLUDED" || sale["default_tax_code"] != "GST_10" {
		t.Fatal(labour, sale)
	}
	plan := h.call("POST", base+"/plans", owner.token, gin.H{"name": "GST", "fiscal_year_start": "2025-07-01", "fiscal_year_end": "2026-06-30"}, 201)
	txPath := base + "/transactions"
	tx := h.call("POST", txPath, owner.token, gin.H{"account_id": sale["id"], "tx_date": "2025-07-02", "direction": "IN", "amount": 110, "counterparty": "@supplier", "invoice_no": "+123", "description": "-描述"}, 201)
	if tx["net_amount"] != json.Number("100.00") || tx["gst_amount"] != json.Number("10.00") || tx["tax_inclusive"] != true {
		t.Fatal(tx)
	}
	path := txPath + "/" + p.S(tx, "id")
	h.call("PATCH", path, owner.token, gin.H{"amount": 100.05, "tax_inclusive": false}, 200)
	h.call("PATCH", path, owner.token, gin.H{"is_cash": true}, 200)
	saved := h.call("POST", path+"/review", owner.token, gin.H{"status": "CONFIRMED"}, 200)
	if saved["net_amount"] != json.Number("100.05") || saved["amount"] != json.Number("110.06") || saved["gst_amount"] != json.Number("10.01") {
		t.Fatal(saved)
	}
	wage := h.call("POST", txPath, owner.token, gin.H{"account_id": labour["id"], "tx_date": "2025-07-02", "direction": "OUT", "amount": 80}, 201)
	h.call("POST", txPath+"/"+p.S(wage, "id")+"/review", owner.token, gin.H{"status": "CONFIRMED"}, 200)
	pending := h.call("POST", txPath, owner.token, gin.H{"account_id": sale["id"], "tx_date": "2025-07-02", "direction": "IN", "amount": 99}, 201)
	args := "?plan_id=" + p.S(plan, "id") + "&cash_only=true"
	report := h.call("GET", base+"/reports/operating-bva"+args, owner.token, nil, 200)
	if report["tax_basis"] != "EX_GST" || report["operating_net"] != json.Number("20.05") {
		t.Fatal(report)
	}
	export := func(token string, body gin.H) (string, string) {
		t.Helper()
		method, url := "POST", base+"/exports/transactions"
		if body == nil {
			method, url = "GET", base+"/exports/bva"+args
		}
		w := h.request(method, url, token, body, nil)
		id := w.Header().Get("X-Export-Batch-Id")
		data := w.Body.String()
		if w.Code != 200 || !p.ValidUUID(id) || w.Header().Get("Content-Type") != "text/csv; charset=utf-8" || !strings.Contains(w.Header().Get("Content-Disposition"), id+".csv") || !strings.HasPrefix(data, "\xef\xbb\xbf") {
			t.Fatalf("CSV %d %v %s", w.Code, w.Header(), data)
		}
		if err := h.validator.ValidateResponse(method, strings.Split(url, "?")[0], w.Code, data); err != nil {
			t.Fatal(err)
		}
		return id, data
	}
	general := gin.H{"format": "GENERAL_CSV"}
	id, data := export(op.token, general)
	if strings.Count(data, "\n") != 2 || !strings.Contains(data, "400,'=Sales,INCOME,'@supplier,'+123,MANUAL,GST_10,100.05,10.01,110.06,true,0,"+id+",'-描述") {
		t.Fatal(data)
	}
	_, empty := export(op.token, general)
	if strings.Count(empty, "\n") != 1 {
		t.Fatal(empty)
	}
	batches := base + "/export-batches"
	first := h.call("GET", batches+"?limit=1", op.token, nil, 200)
	second := h.call("GET", batches+"?limit=1&cursor="+p.S(first, "next_cursor"), op.token, nil, 200)
	batch := second["items"].([]any)[0].(map[string]any)
	if batch["id"] != id || batch["total_gst"] != json.Number("10.01") || batch["marked_exported"] != true {
		t.Fatal(batch)
	}
	list := h.request("GET", txPath+"?exported=exported", op.token, nil, nil)
	if list.Code != 200 || !strings.Contains(list.Body.String(), id) {
		t.Fatal(list.Body)
	}
	h.call("POST", batches+"/"+id+"/revert", op.token, nil, 200)
	if w := h.request("GET", txPath+"?exported=exported", op.token, nil, nil); w.Code != 200 || w.Body.String() != "[]" {
		t.Fatal(w.Body)
	}
	_, xero := export(op.token, gin.H{"format": "XERO_CSV", "mark_exported": false})
	if strings.Count(xero, "\n") != 2 || !strings.Contains(xero, "'+123,02/07/2025,02/07/2025,110.06,,'-描述,1,100.05,400,GST on Income,10.01,Enterprise,,AUD,IN") {
		t.Fatal(xero)
	}
	_, bva := export(op.token, nil)
	if strings.Contains(bva, "LABOUR") || strings.Contains(bva, "operating_net") || !strings.Contains(bva, "2025-07,INCOME,400,'=Sales,0.00,100.05,100.05") {
		t.Fatal(bva)
	}
	private, full := export(owner.token, general)
	if strings.Count(full, "\n") != 3 || !strings.Contains(full, "Wages") {
		t.Fatal(full)
	}
	if w := h.request("GET", batches, op.token, nil, nil); w.Code != 200 || strings.Contains(w.Body.String(), private) {
		t.Fatal(w.Body)
	}
	h.call("POST", batches+"/"+private+"/revert", op.token, nil, 404)
	h.call("POST", batches+"/"+private+"/revert", owner.token, nil, 200)
	h.call("POST", base+"/exports/transactions", op.token, gin.H{"format": "GENERAL_CSV", "date_from": "2025-07-05", "date_to": "2025-07-01"}, 400)
	_, none := export(op.token, gin.H{"format": "GENERAL_CSV", "date_to": "2025-07-01"})
	if strings.Count(none, "\n") != 1 {
		t.Fatal(none)
	}
	unreviewed, _ := export(op.token, gin.H{"format": "GENERAL_CSV", "status": "PENDING_REVIEW"})
	pendingPath := txPath + "/" + p.S(pending, "id")
	h.call("PATCH", pendingPath, op.token, gin.H{"amount": 50}, 409)
	h.call("POST", pendingPath+"/review", op.token, gin.H{"status": "CONFIRMED"}, 409)
	if _, err := h.pool.Exec(t.Context(), `UPDATE ranch_members SET module_perms='{"finance":{"level":"read","sensitive":false}}' WHERE ranch_id=$1 AND id=$2`, ranch, member); err != nil {
		t.Fatal(err)
	}
	h.call("POST", base+"/exports/transactions", op.token, general, 403)
	h.call("POST", batches+"/"+unreviewed+"/revert", op.token, nil, 403)
	export(op.token, gin.H{"format": "GENERAL_CSV", "mark_exported": false})
	h.call("POST", batches+"/"+unreviewed+"/revert", owner.token, nil, 200)
	adjusted := h.call("PATCH", pendingPath, owner.token, gin.H{"amount": 50, "gst_amount": 4.52}, 200)
	if adjusted["net_amount"] != json.Number("45.48") {
		t.Fatal(adjusted)
	}
	h.call("PATCH", base+"/accounts/"+p.S(sale, "id"), owner.token, gin.H{"default_tax_code": "GST_FREE"}, 200)
	free := h.call("POST", txPath, owner.token, gin.H{"account_id": sale["id"], "tx_date": "2025-07-02", "direction": "IN", "amount": 110}, 201)
	if free["tax_code"] != "GST_FREE" || free["net_amount"] != json.Number("110.00") {
		t.Fatal(free)
	}

	// 同一牧场并发请求只能有一个批次拿到两条已审核流水。
	results := make(chan int, 2)
	for range 2 {
		go func() {
			w := h.request("POST", base+"/exports/transactions", owner.token, general, nil)
			if w.Code != 200 {
				results <- -1
				return
			}
			results <- strings.Count(w.Body.String(), "\n") - 1
		}()
	}
	if a, b := <-results, <-results; !((a == 2 && b == 0) || (a == 0 && b == 2)) {
		t.Fatalf("concurrent export counts: %d %d", a, b)
	}
}
