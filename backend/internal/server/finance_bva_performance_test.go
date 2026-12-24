package server

import (
	"fmt"
	"sort"
	"testing"
	"time"
)

func TestFinanceOperatingBVAP95AtFiveThousandRows(t *testing.T) {
	h := newHarness(t)
	owner, privateReader := h.login("bva-perf-owner@example.com"), h.login("bva-perf-private@example.com")
	ranch := h.ranch(owner)
	member := h.join(owner, privateReader, ranch, "viewer")
	if _, err := h.pool.Exec(t.Context(), `UPDATE ranch_members SET module_perms='{"finance":{"level":"read","sensitive":false}}' WHERE id=$1`, member); err != nil {
		t.Fatal(err)
	}
	if _, err := h.pool.Exec(t.Context(), `INSERT INTO finance_accounts(ranch_id,account_code,name,section) VALUES($1,'PERF','Performance','OVERHEAD')`, ranch); err != nil {
		t.Fatal(err)
	}
	var account, plan string
	if err := h.pool.QueryRow(t.Context(), `SELECT id::text FROM finance_accounts WHERE ranch_id=$1 AND account_code='PERF'`, ranch).Scan(&account); err != nil {
		t.Fatal(err)
	}
	if err := h.pool.QueryRow(t.Context(), `INSERT INTO budget_plans(ranch_id,name,fiscal_year_start,fiscal_year_end,status) VALUES($1,'BvA performance','2026-07-01','2027-06-30','ACTIVE') RETURNING id::text`, ranch).Scan(&plan); err != nil {
		t.Fatal(err)
	}
	if _, err := h.pool.Exec(t.Context(), `INSERT INTO enterprises(ranch_id,name,category,unit_basis)
SELECT $1,'Perf '||n,'SHEEP','HEAD' FROM generate_series(1,5000) n`, ranch); err != nil {
		t.Fatal(err)
	}
	if _, err := h.pool.Exec(t.Context(), `INSERT INTO budget_lines(ranch_id,plan_id,enterprise_id,account_id,month_date,calc_mode,budget_amount,is_cash)
SELECT $1,$2,e.id,$3,(DATE '2026-07-01'+(((row_number() OVER(ORDER BY e.id)-1)%12)::int||' months')::interval)::date,'FIXED',100,(row_number() OVER(ORDER BY e.id)%2=0)
FROM enterprises e WHERE e.ranch_id=$1 ORDER BY e.id`, ranch, plan, account); err != nil {
		t.Fatal(err)
	}
	if _, err := h.pool.Exec(t.Context(), `WITH numbered AS (SELECT id,row_number() OVER(ORDER BY id) n FROM enterprises WHERE ranch_id=$1)
INSERT INTO finance_transactions(ranch_id,tx_date,enterprise_id,account_id,direction,amount,is_cash,status,created_by)
SELECT $1,(DATE '2026-07-01'+(((n-1)%365)::int||' days')::interval)::date,id,$2,CASE WHEN n%3=0 THEN 'IN' ELSE 'OUT' END,25,(n%2=0),'CONFIRMED',$3 FROM numbered`, ranch, account, owner.id); err != nil {
		t.Fatal(err)
	}
	var budgets, transactions int
	if err := h.pool.QueryRow(t.Context(), `SELECT (SELECT count(*) FROM budget_lines WHERE ranch_id=$1),(SELECT count(*) FROM finance_transactions WHERE ranch_id=$1)`, ranch).Scan(&budgets, &transactions); err != nil || budgets != 5000 || transactions != 5000 {
		t.Fatalf("fixture rows budget=%d tx=%d err=%v", budgets, transactions, err)
	}
	base := "/api/v2" + root(ranch) + "/finance/reports/operating-bva?plan_id=" + plan
	for _, sensitive := range []struct{ name, token string }{{"sensitive_true", owner.token}, {"sensitive_false", privateReader.token}} {
		for _, cash := range []bool{false, true} {
			path := base + "&cash_only=" + fmt.Sprint(cash)
			timings := make([]time.Duration, 0, 40)
			for i := 0; i < 40; i++ {
				start := time.Now()
				w := h.request("GET", path, sensitive.token, nil, nil)
				timings = append(timings, time.Since(start))
				if w.Code != 200 {
					t.Fatalf("%s cash_only=%t status=%d body=%s", sensitive.name, cash, w.Code, w.Body.String())
				}
			}
			sort.Slice(timings, func(i, j int) bool { return timings[i] < timings[j] })
			p95 := timings[38]
			t.Logf("bva_p95 sensitive=%s cash_only=%t rows=5000+5000 latency=%s", sensitive.name, cash, p95)
			if p95 >= 300*time.Millisecond {
				t.Errorf("BvA p95 %s cash_only=%t = %s, want <300ms", sensitive.name, cash, p95)
			}
		}
	}
}
