package server

import (
	"encoding/json"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

func TestLivestockTradeFinanceAndEnterpriseBVA(t *testing.T) {
	h := newHarness(t)
	owner := h.login("flock-trade@example.com")
	ranch := h.ranch(owner)
	base := assetRoot(ranch)
	post := func(path string, body gin.H) map[string]any {
		t.Helper()
		return h.call("POST", base+path, owner.token, body, 201)
	}
	enterprise := post("/enterprises", gin.H{"name": "Merino", "category": "SHEEP", "unit_basis": "HEAD"})
	body := flockInput("Trade", 10)
	body["enterprise_id"] = enterprise["id"]
	flock := h.call("POST", root(ranch)+"/flocks", owner.token, body, 201)
	plan := post("/finance/plans", gin.H{"name": "FY25", "fiscal_year_start": "2025-07-01", "fiscal_year_end": "2026-06-30"})

	for _, tc := range []struct {
		event, direction, section string
		delta                     int
		price, amount, gst        float64
	}{
		{"PURCHASE", "OUT", "DIRECT_COST", 2, 100, 200, 18.18},
		{"SALE", "IN", "INCOME", -3, 120.55, 361.65, 32.88},
	} {
		move := post("/flocks/"+p.S(flock, "id")+"/movements", gin.H{
			"client_uuid": p.ID(), "event_type": tc.event, "event_date": "2025-07-02",
			"headcount_delta": tc.delta, "unit_price": tc.price, "total_amount": tc.amount,
		})
		var txID string
		err := h.pool.QueryRow(t.Context(), `SELECT id::text FROM finance_transactions
			WHERE ranch_id=$1 AND source_type='LIVESTOCK_MOVEMENT' AND source_id=$2 AND status='PENDING_REVIEW'
			AND enterprise_id=$3 AND direction=$4 AND quantity=abs($5::int) AND unit='head' AND unit_price=$6
			AND amount=$7 AND tax_code='GST_10' AND tax_inclusive AND gst_amount=$8`,
			ranch, move["id"], enterprise["id"], tc.direction, tc.delta, tc.price, tc.amount, tc.gst).Scan(&txID)
		if err != nil {
			t.Fatalf("%s 待审核流水不符合预期: %v", tc.event, err)
		}
		account := post("/finance/accounts", gin.H{"name": tc.event, "account_code": tc.event, "section": tc.section})
		txPath := base + "/finance/transactions/" + txID
		if tc.event == "PURCHASE" {
			edited := h.call("PATCH", txPath, owner.token, gin.H{"tax_code": "GST_FREE"}, 200)
			if edited["tax_code"] != "GST_FREE" || edited["gst_amount"] != json.Number("0.00") || edited["enterprise_id"] != enterprise["id"] {
				t.Fatalf("待审核流水调整税码失败: %v", edited)
			}
		}
		// 选择科目时使用该科目的默认 GST_10。
		h.call("POST", txPath+"/review", owner.token,
			gin.H{"status": "CONFIRMED", "account_id": account["id"]}, 200)
	}
	report := h.call("GET", base+"/finance/reports/operating-bva?plan_id="+p.S(plan, "id")+"&enterprise_id="+p.S(enterprise, "id"), owner.token, nil, 200)
	actual := report["actual"].(map[string]any)
	if actual["DIRECT_COST"] != json.Number("181.82") || actual["INCOME"] != json.Number("328.77") {
		t.Fatalf("产线预实对比未正确计入买卖净额: %v", actual)
	}
}

func TestLivestockSaleWithholdingAndReplay(t *testing.T) {
	h := newHarness(t)
	owner := h.login("flock-whp@example.com")
	ranch := h.ranch(owner)
	flock := h.call("POST", root(ranch)+"/flocks", owner.token, flockInput("WHP", 10), 201)
	inventories := assetRoot(ranch) + "/inventories"
	apply := func(name string, whp, esi int) {
		t.Helper()
		inv := h.call("POST", inventories, owner.token, gin.H{"category": "LIVESTOCK_TREATMENT", "name": name,
			"unit": "ml", "remaining_qty": 10, "meat_whp_days": whp, "esi_days": esi}, 201)
		h.call("POST", inventories+"/"+p.S(inv, "id")+"/apply", owner.token, gin.H{
			"target_type": "FLOCK", "target_id": flock["id"], "applied_date": "2020-01-01", "quantity_used": 1,
		}, 201)
	}
	apply("Drench", 7, 14)
	apply("Injection", 10, 0)
	path := assetRoot(ranch) + "/flocks/" + p.S(flock, "id") + "/movements"
	sale := gin.H{"client_uuid": p.ID(), "event_type": "SALE", "event_date": "2020-01-10", "headcount_delta": -2, "total_amount": 220}
	blocked := func() {
		t.Helper()
		res := h.call("POST", path, owner.token, sale, 409)
		details, _ := res["details"].(map[string]any)
		if res["code"] != "FLOCK_IN_WITHHOLDING" || details["withholding_until"] != "2020-01-15" || !strings.Contains(p.S(res, "message"), "2020-01-15") {
			t.Fatalf("休药期冲突未返回最晚截止日: %v", res)
		}
	}
	blocked()
	sale["event_date"] = "2020-01-15"
	sale["notes"] = "NVD checked"
	blocked()
	sale["confirm_withholding_override"] = true
	delete(sale, "notes")
	blocked()
	sale["notes"] = " \t "
	blocked()
	if rows := h.array(path, owner.token, "LivestockMovement"); len(rows) != 0 {
		t.Fatalf("被拦截的出售已落账: %v", rows)
	}
	sale["notes"] = "NVD checked"
	move := h.call("POST", path, owner.token, sale, 201)
	if move["notes"] != sale["notes"] {
		t.Fatal(move)
	}
	for _, override := range []bool{true, false} {
		sale["confirm_withholding_override"] = override
		if replay := h.call("POST", path, owner.token, sale, 200); replay["id"] != move["id"] {
			t.Fatal(replay)
		}
	}
	delete(sale, "confirm_withholding_override")
	h.call("POST", path, owner.token, sale, 200)
	sale["notes"] = "changed"
	if res := h.call("POST", path, owner.token, sale, 409); res["code"] != "CONFLICT" {
		t.Fatal(res)
	}
	h.call("POST", path, owner.token, gin.H{"event_type": "SALE", "event_date": "2020-01-16", "headcount_delta": -1}, 201)
	// 新增更晚的纯 WHP 记录后，之前已成功的请求仍可重放。
	apply("Long WHP", 21, 0)
	sale["notes"] = "NVD checked"
	h.call("POST", path, owner.token, sale, 200)
	if res := h.call("POST", path, owner.token, gin.H{"event_type": "SALE", "event_date": "2020-01-22", "headcount_delta": -1}, 409); res["code"] != "FLOCK_IN_WITHHOLDING" {
		t.Fatal(res)
	}
	if got := h.call("GET", root(ranch)+"/flocks/"+p.S(flock, "id"), owner.token, nil, 200); p.I(got, "quantity") != 7 {
		t.Fatal(got)
	}
	var count int
	if err := h.pool.QueryRow(t.Context(), `SELECT count(*) FROM finance_transactions
		WHERE ranch_id=$1 AND source_type='LIVESTOCK_MOVEMENT'`, ranch).Scan(&count); err != nil || count != 1 {
		t.Fatalf("休药期放行、幂等重放及无金额出售合计应生成一条流水，实际 %d: %v", count, err)
	}
}
