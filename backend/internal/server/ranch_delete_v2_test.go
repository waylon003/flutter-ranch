package server

import (
	"testing"

	p "moxton-ranch/backend/internal/platform"
)

func TestRanchDeletionChecksEveryV2FinanceAndOperationsTable(t *testing.T) {
	h := newHarness(t)
	owner := h.login("ranch-delete-v2@example.com")
	checks := []string{"enterprises", "fixed_assets", "livestock_movements", "farm_tasks", "task_cost_items", "finance_accounts", "budget_plans", "budget_lines", "finance_transactions", "farm_inventories", "inventory_applications", "inventory_restocks"}
	for _, table := range checks {
		t.Run(table, func(t *testing.T) {
			ranch := h.ranch(owner)
			var enterprise, flock, account, plan, task string
			var inventory string
			if err := h.pool.QueryRow(t.Context(), `INSERT INTO enterprises(ranch_id,name,category,unit_basis) VALUES($1,$2,'SHEEP','HEAD') RETURNING id::text`, ranch, "enterprise-"+p.ID()).Scan(&enterprise); err != nil {
				t.Fatal(err)
			}
			if err := h.pool.QueryRow(t.Context(), `INSERT INTO flocks(ranch_id,number,name,flock_type,breed,quantity,health_status,status) VALUES($1,$2,'Flock','mixed','Merino',1,'unknown','active') RETURNING id::text`, ranch, p.ID()).Scan(&flock); err != nil {
				t.Fatal(err)
			}
			if err := h.pool.QueryRow(t.Context(), `INSERT INTO finance_accounts(ranch_id,account_code,name,section) VALUES($1,$2,'Test account','OVERHEAD') RETURNING id::text`, ranch, p.ID()[:8]).Scan(&account); err != nil {
				t.Fatal(err)
			}
			if err := h.pool.QueryRow(t.Context(), `INSERT INTO budget_plans(ranch_id,name,fiscal_year_start,fiscal_year_end) VALUES($1,'Test plan','2026-07-01','2027-06-30') RETURNING id::text`, ranch).Scan(&plan); err != nil {
				t.Fatal(err)
			}
			if err := h.pool.QueryRow(t.Context(), `INSERT INTO farm_tasks(ranch_id,title) VALUES($1,'Test task') RETURNING id::text`, ranch).Scan(&task); err != nil {
				t.Fatal(err)
			}
			if table == "farm_inventories" || table == "inventory_applications" || table == "inventory_restocks" {
				if err := h.pool.QueryRow(t.Context(), `INSERT INTO farm_inventories(ranch_id,category,name,unit) VALUES($1,'FEED','Test feed','kg') RETURNING id::text`, ranch).Scan(&inventory); err != nil {
					t.Fatal(err)
				}
			}
			seed := map[string]string{
				"enterprises":            `INSERT INTO enterprises(ranch_id,name,category,unit_basis) VALUES($1,'Target','SHEEP','HEAD')`,
				"fixed_assets":           `INSERT INTO fixed_assets(ranch_id,asset_group,name) VALUES($1,'EQUIPMENT','Target asset')`,
				"livestock_movements":    `INSERT INTO livestock_movements(ranch_id,flock_id,event_type,event_date,headcount_delta,created_by) VALUES($1,$2,'BIRTH','2026-12-01',1,$3)`,
				"farm_tasks":             `INSERT INTO farm_tasks(ranch_id,title) VALUES($1,'Target task')`,
				"task_cost_items":        `INSERT INTO task_cost_items(ranch_id,task_id,item_name,quantity,unit_cost,total_cost) VALUES($1,$2,'Target cost',1,1,1)`,
				"finance_accounts":       `INSERT INTO finance_accounts(ranch_id,account_code,name,section) VALUES($1,$2,'Target account','OVERHEAD')`,
				"budget_plans":           `INSERT INTO budget_plans(ranch_id,name,fiscal_year_start,fiscal_year_end) VALUES($1,'Target plan','2026-07-01','2027-06-30')`,
				"budget_lines":           `INSERT INTO budget_lines(ranch_id,plan_id,enterprise_id,account_id,month_date,calc_mode,budget_amount) VALUES($1,$2,$3,$4,'2026-07-01','FIXED',1)`,
				"finance_transactions":   `INSERT INTO finance_transactions(ranch_id,tx_date,direction,amount,created_by) VALUES($1,'2026-12-01','OUT',1,$2)`,
				"farm_inventories":       `INSERT INTO farm_inventories(ranch_id,category,name,unit) VALUES($1,'FEED','Target feed','kg')`,
				"inventory_restocks":     `INSERT INTO inventory_restocks(ranch_id,inventory_id,restock_date,quantity_added,unit_cost,total_cost,created_by) VALUES($1,$2,'2026-12-01',1,2,2,$3)`,
				"inventory_applications": `INSERT INTO inventory_applications(ranch_id,inventory_id,target_type,target_id,applied_date,quantity_used,created_by) VALUES($1,$2,'FLOCK',$3,'2026-12-01',1,$4)`,
			}
			var err error
			switch table {
			case "livestock_movements":
				_, err = h.pool.Exec(t.Context(), seed[table], ranch, flock, owner.id)
			case "task_cost_items":
				_, err = h.pool.Exec(t.Context(), seed[table], ranch, task)
			case "finance_accounts":
				_, err = h.pool.Exec(t.Context(), seed[table], ranch, p.ID()[:8])
			case "budget_lines":
				_, err = h.pool.Exec(t.Context(), seed[table], ranch, plan, enterprise, account)
			case "finance_transactions":
				_, err = h.pool.Exec(t.Context(), seed[table], ranch, owner.id)
			case "inventory_restocks":
				_, err = h.pool.Exec(t.Context(), seed[table], ranch, inventory, owner.id)
			case "inventory_applications":
				_, err = h.pool.Exec(t.Context(), seed[table], ranch, inventory, flock, owner.id)
			default:
				_, err = h.pool.Exec(t.Context(), seed[table], ranch)
			}
			if err != nil {
				t.Fatal(err)
			}
			result := h.call("DELETE", root(ranch), owner.token, nil, 409)
			if result["code"] != "RANCH_NOT_EMPTY" {
				t.Fatalf("table %s did not protect ranch deletion: %#v", table, result)
			}
		})
	}
	empty := h.ranch(owner)
	h.call("DELETE", root(empty), owner.token, nil, 204)
}
