package server

import (
	"encoding/json"
	"testing"

	p "moxton-ranch/backend/internal/platform"
)

func TestDashboardBusinessAlerts(t *testing.T) {
	h := newHarness(t)
	owner := h.login("dashboard-owner@example.com")
	admin := h.login("dashboard-admin@example.com")
	worker := h.login("dashboard-worker@example.com")
	ranch, other := h.ranch(owner), h.ranch(owner)
	h.join(owner, admin, ranch, "admin")
	member := h.join(owner, worker, ranch, "operator")

	exec := func(query string, args ...any) {
		t.Helper()
		if _, err := h.pool.Exec(t.Context(), query, args...); err != nil {
			t.Fatal(err)
		}
	}
	exec(`INSERT INTO zones (ranch_id,name,deleted_at) VALUES ($1,'East',NULL),($1,'West',now())`, ranch)
	inventory := p.ID()
	exec(`INSERT INTO farm_inventories (ranch_id,id,category,name,unit,remaining_qty,low_stock_threshold,expiry_date,is_active)
		VALUES ($1,$2,'LIVESTOCK_TREATMENT','Drench','ml',2,2,CURRENT_DATE+30,true),
		       ($1,gen_random_uuid(),'FEED','Hay','kg',1,2,CURRENT_DATE+31,true),
		       ($1,gen_random_uuid(),'FEED','Grain','kg',0,NULL,CURRENT_DATE-1,true),
		       ($1,gen_random_uuid(),'FEED','Silage','kg',3,2,CURRENT_DATE,true),
		       ($1,gen_random_uuid(),'FEED','Old','kg',0,2,CURRENT_DATE,false)`, ranch, inventory)

	whp, esi, past, inactive := p.ID(), p.ID(), p.ID(), p.ID()
	exec(`INSERT INTO flocks (ranch_id,id,number,name,flock_type,breed,quantity,health_status,status)
		VALUES ($1,$2,'1','WHP','ewes','Merino',10,'healthy','active'),
		       ($1,$3,'2','ESI','ewes','Merino',10,'healthy','active'),
		       ($1,$4,'3','Past','ewes','Merino',10,'healthy','active'),
		       ($1,$5,'4','Inactive','ewes','Merino',0,'healthy','inactive')`, ranch, whp, esi, past, inactive)
	exec(`INSERT INTO inventory_applications
		(ranch_id,inventory_id,created_by,target_type,target_id,applied_date,quantity_used,whp_expires_at,esi_expires_at)
		VALUES ($1,$2,$3,'FLOCK',$4,CURRENT_DATE-1,1,CURRENT_DATE,NULL),
		       ($1,$2,$3,'FLOCK',$4,CURRENT_DATE-1,1,CURRENT_DATE,NULL),
		       ($1,$2,$3,'FLOCK',$5,CURRENT_DATE-2,1,CURRENT_DATE-1,CURRENT_DATE+1),
		       ($1,$2,$3,'FLOCK',$6,CURRENT_DATE-2,1,NULL,CURRENT_DATE-1),
		       ($1,$2,$3,'ZONE', $6,CURRENT_DATE,1,CURRENT_DATE+1,NULL),
		       ($1,$2,$3,'FLOCK',$7,CURRENT_DATE,1,CURRENT_DATE+1,NULL)`, ranch, inventory, owner.id, whp, esi, past, inactive)
	exec(`INSERT INTO fixed_assets (ranch_id,asset_group,name,status,deleted_at)
		VALUES ($1,'PLANT','Pump','BROKEN',NULL),($1,'VEHICLE','Truck','MAINTENANCE',NULL),
		       ($1,'EQUIPMENT','Old pump','BROKEN',now())`, ranch)
	exec(`INSERT INTO farm_tasks (ranch_id,title,assignee_user_id,status,planned_date,deleted_at)
		VALUES ($1,'Late',$2,'IN_PROGRESS',CURRENT_DATE-1,NULL),
		       ($1,'Today',$2,'TODO',CURRENT_DATE,NULL),
		       ($1,'Owner',$3,'TODO',CURRENT_DATE-1,NULL),
		       ($1,'Unassigned',NULL,'TODO',NULL,NULL),
		       ($1,'Done',$2,'DONE',CURRENT_DATE-1,NULL),
		       ($1,'Cancelled',$2,'CANCELLED',CURRENT_DATE-1,NULL),
		       ($1,'Deleted',$2,'TODO',CURRENT_DATE-1,now())`, ranch, worker.id, owner.id)
	labour, feed := p.ID(), p.ID()
	exec(`INSERT INTO finance_accounts (ranch_id,id,account_code,name,section)
		VALUES ($1,$2,'WAGES','Wages','LABOUR'),($1,$3,'FEED','Feed','DIRECT_COST')`, ranch, labour, feed)
	exec(`INSERT INTO finance_transactions (ranch_id,created_by,tx_date,direction,amount,account_id,status,deleted_at)
		VALUES ($1,$2,CURRENT_DATE,'OUT',10,$3,'PENDING_REVIEW',NULL),
		       ($1,$2,CURRENT_DATE,'OUT',10,$4,'PENDING_REVIEW',NULL),
		       ($1,$2,CURRENT_DATE,'OUT',10,NULL,'PENDING_REVIEW',NULL),
		       ($1,$2,CURRENT_DATE,'OUT',10,$4,'CONFIRMED',NULL),
		       ($1,$2,CURRENT_DATE,'OUT',10,$4,'PENDING_REVIEW',now())`, ranch, owner.id, labour, feed)

	check := func(ranchID string, user account, want map[string]any) {
		t.Helper()
		dash := h.call("GET", root(ranchID)+"/dashboard", user.token, nil, 200)
		for key, expected := range want {
			got, exists := dash[key]
			if !exists || got != expected {
				t.Errorf("%s %s: got %v (present=%t), want %v", user.email, key, got, exists, expected)
			}
		}
	}
	check(ranch, owner, map[string]any{
		"zone_count": json.Number("1"), "flock_count": json.Number("4"),
		"low_stock_inventory_count": json.Number("2"), "expiring_inventory_count": json.Number("3"),
		"withholding_flock_count": json.Number("2"), "broken_asset_count": json.Number("1"),
		"pending_task_count": json.Number("4"), "overdue_task_count": json.Number("2"),
		"pending_finance_tx_count": json.Number("3"),
	})
	check(other, owner, map[string]any{
		"low_stock_inventory_count": json.Number("0"), "expiring_inventory_count": json.Number("0"),
		"withholding_flock_count": json.Number("0"), "broken_asset_count": json.Number("0"),
		"pending_task_count": json.Number("0"), "overdue_task_count": json.Number("0"),
		"pending_finance_tx_count": json.Number("0"),
	})
	check(ranch, admin, map[string]any{"pending_finance_tx_count": json.Number("2")})
	check(ranch, worker, map[string]any{
		"pending_task_count": json.Number("2"), "overdue_task_count": json.Number("1"), "pending_finance_tx_count": nil,
	})
	exec(`UPDATE ranch_members SET module_perms='{"task":{"level":"none","scope":"all"}}' WHERE id=$1`, member)
	check(ranch, worker, map[string]any{
		"pending_task_count": nil, "overdue_task_count": nil, "pending_finance_tx_count": nil,
	})
	exec(`UPDATE ranch_members SET module_perms='{"asset":{"level":"none"}}' WHERE id=$1`, member)
	h.call("GET", root(ranch)+"/dashboard", worker.token, nil, 403)
}
