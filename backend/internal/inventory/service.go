package inventory

import (
	"fmt"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/shopspring/decimal"
	p "moxton-ranch/backend/internal/platform"
)

type Service struct{ App *p.App }

func (s *Service) Register(g *gin.RouterGroup) {
	base := "/ranches/:ranchId/inventories"
	g.GET(base, s.App.HandlePerm("", 200, p.PermReq{Module: "asset", MinLevel: "read"}, s.list))
	g.POST(base, s.App.HandlePerm("inventoryCreate", 201, p.PermReq{Module: "asset", MinLevel: "admin"}, s.create))
	g.PATCH(base+"/:invId", s.App.HandlePerm("inventoryPatch", 200, p.PermReq{Module: "asset", MinLevel: "admin"}, s.patch))
	g.DELETE(base+"/:invId", s.App.HandlePerm("", 204, p.PermReq{Module: "asset", MinLevel: "admin"}, s.delete))
	g.GET(base+"/:invId/restocks", s.App.HandlePerm("", 200, p.PermReq{Module: "asset", MinLevel: "read"}, s.restocks))
	g.POST(base+"/:invId/restock", s.App.HandlePerm("inventoryRestock", 201, p.PermReq{Module: "asset", MinLevel: "admin"}, s.restock))
	g.GET(base+"/:invId/applications", s.App.HandlePerm("", 200, p.PermReq{Module: "asset", MinLevel: "read"}, s.applications))
	g.POST(base+"/:invId/apply", s.App.HandlePerm("inventoryApply", 201, p.PermReq{Module: "asset", MinLevel: "operate"}, s.apply))
}

func (s *Service) list(r *p.Request) (any, error) {
	rows, err := p.Many(r.Context(), r.DB, `SELECT to_jsonb(i)||jsonb_build_object('total_value',round(i.remaining_qty*i.cost_per_unit,2)) FROM farm_inventories i WHERE ranch_id=$1 ORDER BY category,name,id`, r.RanchID)
	if err == nil && !r.Perms.CanSeeFinanceSensitive() {
		for _, row := range rows {
			redactInventory(row)
		}
	}
	return rows, err
}
func redactInventory(row map[string]any)   { delete(row, "cost_per_unit"); delete(row, "total_value") }
func redactApplication(row map[string]any) { delete(row, "total_cost") }

func (s *Service) create(r *p.Request) (any, error) {
	b := r.Body
	if _, err := decimal.NewFromString(fmt.Sprint(b["remaining_qty"])); err != nil {
		return nil, p.Validation()
	}
	row, err := p.One(r.Context(), r.DB, `INSERT INTO farm_inventories(ranch_id,category,name,batch_no,expiry_date,container_size,unit,remaining_qty,low_stock_threshold,cost_per_unit,meat_whp_days,esi_days,is_active) VALUES($1,$2,$3,NULLIF($4,'') ,NULLIF($5,'')::date,NULLIF($6::text,'')::numeric,$7,$8::numeric,NULLIF($9::text,'')::numeric,NULLIF($10::text,'')::numeric,coalesce($11::integer,0),coalesce($12::integer,0),coalesce($13::boolean,true)) RETURNING to_jsonb(farm_inventories)`, r.RanchID, p.S(b, "category"), p.S(b, "name"), p.S(b, "batch_no"), p.S(b, "expiry_date"), numeric(b, "container_size"), p.S(b, "unit"), numeric(b, "remaining_qty"), numeric(b, "low_stock_threshold"), numeric(b, "cost_per_unit"), integer(b, "meat_whp_days"), integer(b, "esi_days"), b["is_active"])
	if err == nil && !r.Perms.CanSeeFinanceSensitive() {
		redactInventory(row)
	}
	return row, err
}

func numeric(b map[string]any, key string) any {
	if b[key] == nil {
		return nil
	}
	return fmt.Sprint(b[key])
}
func integer(b map[string]any, key string) any {
	if b[key] == nil {
		return nil
	}
	return p.I(b, key)
}
func has(b map[string]any, k string) bool { _, ok := b[k]; return ok }
func (s *Service) patch(r *p.Request) (any, error) {
	b := r.Body
	row, err := p.One(r.Context(), r.DB, `UPDATE farm_inventories SET category=coalesce($3,category),name=coalesce($4,name),batch_no=CASE WHEN $5 THEN NULLIF($6,'') ELSE batch_no END,expiry_date=CASE WHEN $7 THEN NULLIF($8,'')::date ELSE expiry_date END,container_size=CASE WHEN $9 THEN NULLIF($10::text,'')::numeric ELSE container_size END,unit=coalesce($11,unit),remaining_qty=coalesce($12::numeric,remaining_qty),low_stock_threshold=CASE WHEN $13 THEN NULLIF($14::text,'')::numeric ELSE low_stock_threshold END,cost_per_unit=CASE WHEN $15 THEN NULLIF($16::text,'')::numeric ELSE cost_per_unit END,meat_whp_days=coalesce($17::integer,meat_whp_days),esi_days=coalesce($18::integer,esi_days),is_active=coalesce($19::boolean,is_active),updated_at=clock_timestamp() WHERE ranch_id=$1 AND id=$2 RETURNING to_jsonb(farm_inventories)`, r.RanchID, r.C.Param("invId"), b["category"], b["name"], has(b, "batch_no"), p.S(b, "batch_no"), has(b, "expiry_date"), p.S(b, "expiry_date"), has(b, "container_size"), numeric(b, "container_size"), b["unit"], numeric(b, "remaining_qty"), has(b, "low_stock_threshold"), numeric(b, "low_stock_threshold"), has(b, "cost_per_unit"), numeric(b, "cost_per_unit"), integer(b, "meat_whp_days"), integer(b, "esi_days"), b["is_active"])
	if err == nil && !r.Perms.CanSeeFinanceSensitive() {
		redactInventory(row)
	}
	return row, err
}
func (s *Service) delete(r *p.Request) (any, error) {
	tag, err := r.DB.Exec(r.Context(), `DELETE FROM farm_inventories WHERE ranch_id=$1 AND id=$2`, r.RanchID, r.C.Param("invId"))
	if err == nil && tag.RowsAffected() == 0 {
		return nil, p.NotFound()
	}
	return nil, err
}
func (s *Service) applications(r *p.Request) (any, error) {
	rows, err := p.Many(r.Context(), r.DB, `SELECT to_jsonb(a) FROM inventory_applications a WHERE ranch_id=$1 AND inventory_id=$2 ORDER BY applied_date DESC,created_at DESC,id`, r.RanchID, r.C.Param("invId"))
	if err == nil && !r.Perms.CanSeeFinanceSensitive() {
		for _, row := range rows {
			redactApplication(row)
		}
	}
	return rows, err
}

func (s *Service) apply(r *p.Request) (any, error) {
	taskID := p.S(r.Body, "task_id")
	if taskID != "" {
		var found bool
		err := r.DB.QueryRow(r.Context(), `SELECT EXISTS(SELECT 1 FROM farm_tasks
            WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL AND (NOT $3::boolean OR assignee_user_id=$4))`,
			r.RanchID, taskID, r.Perms.Task.Scope == "assigned_only", r.Identity.UserID).Scan(&found)
		if err != nil {
			return nil, err
		}
		if !found {
			return nil, p.NotFound()
		}
	}
	row, err := applyStock(r, r.C.Param("invId"), taskID, r.Body)
	if err == nil && !r.Perms.CanSeeFinanceSensitive() {
		redactApplication(row)
	}
	return row, err
}

// ApplyForTask 在调用方已锁定的任务事务内领用，未指定目标时沿用任务目标。
func ApplyForTask(r *p.Request, taskID, targetType, targetID string, items []any) error {
	if !r.Perms.Allows(p.PermReq{Module: "asset", MinLevel: "operate"}) {
		return p.Forbidden()
	}
	for _, raw := range items {
		item, ok := raw.(map[string]any)
		if !ok {
			return p.Validation()
		}
		if p.S(item, "target_type") == "" {
			item["target_type"], item["target_id"] = targetType, targetID
		}
		if _, err := applyStock(r, p.S(item, "inventory_id"), taskID, item); err != nil {
			return err
		}
	}
	return nil
}

func applyStock(r *p.Request, invID, taskID string, b map[string]any) (map[string]any, error) {
	client := p.S(b, "client_uuid")
	row, err := replay(r, "inventory_applications", invID, client)
	if err != nil {
		return nil, err
	}
	if row != nil {
		if !strings.EqualFold(p.S(row, "task_id"), taskID) {
			return nil, p.Conflict("CONFLICT")
		}
		p.Status(r, 200)
		return row, nil
	}

	targetType, targetID := p.S(b, "target_type"), p.S(b, "target_id")
	table, active := "zones", "deleted_at IS NULL"
	if targetType == "FLOCK" {
		table, active = "flocks", "status='active'"
	} else if targetType != "ZONE" {
		return nil, p.Validation()
	}
	var enterpriseID *string
	err = r.DB.QueryRow(r.Context(), `SELECT enterprise_id::text FROM `+table+` WHERE ranch_id=$1 AND id=$2 AND `+active,
		r.RanchID, targetID).Scan(&enterpriseID)
	if err != nil {
		return nil, err
	}

	qty := numeric(b, "quantity_used")
	var enough bool
	err = r.DB.QueryRow(r.Context(), `SELECT remaining_qty >= $3::numeric FROM farm_inventories
        WHERE ranch_id=$1 AND id=$2 AND is_active FOR UPDATE`, r.RanchID, invID, qty).Scan(&enough)
	if err != nil {
		return nil, err
	}
	if !enough {
		return nil, p.Conflict("INSUFFICIENT_STOCK")
	}

	var appID string
	var billable bool
	err = r.DB.QueryRow(r.Context(), `WITH stock AS (
        UPDATE farm_inventories SET remaining_qty=remaining_qty-$3::numeric,updated_at=clock_timestamp()
        WHERE ranch_id=$1 AND id=$2 RETURNING ranch_id,id,cost_per_unit,meat_whp_days,esi_days
    ) INSERT INTO inventory_applications(ranch_id,inventory_id,quantity_used,client_uuid,target_type,target_id,applied_date,
        total_cost,whp_expires_at,esi_expires_at,notes,created_by,task_id)
    SELECT ranch_id,id,$3::numeric,nullif($4,'')::uuid,$5,$6::uuid,$7::date,round($3::numeric*coalesce(cost_per_unit,0),2),
        CASE WHEN meat_whp_days>0 THEN $7::date+meat_whp_days END,
        CASE WHEN esi_days>0 THEN $7::date+esi_days END,nullif($8,''),$9::uuid,nullif($10,'')::uuid
    FROM stock RETURNING id::text,total_cost>0`, r.RanchID, invID, qty, client, targetType, targetID, p.S(b, "applied_date"),
		p.S(b, "notes"), r.Identity.UserID, taskID).Scan(&appID, &billable)
	if err != nil {
		return nil, err
	}
	if billable {
		return p.One(r.Context(), r.DB, `WITH tx AS (
            INSERT INTO finance_transactions(ranch_id,tx_date,direction,amount,is_cash,status,source_type,source_id,
                enterprise_id,asset_type,asset_id,quantity,unit,unit_price,description,created_by)
            SELECT a.ranch_id,a.applied_date,'OUT',a.total_cost,false,'PENDING_REVIEW','INVENTORY_APPLICATION',a.id,
                $3::uuid,a.target_type,a.target_id,a.quantity_used,i.unit,i.cost_per_unit,i.name,a.created_by
            FROM inventory_applications a JOIN farm_inventories i ON i.ranch_id=a.ranch_id AND i.id=a.inventory_id
            WHERE a.ranch_id=$1 AND a.id=$2 RETURNING id
        ) UPDATE inventory_applications a SET synced_tx_id=tx.id FROM tx WHERE a.ranch_id=$1 AND a.id=$2 RETURNING to_jsonb(a)`,
			r.RanchID, appID, enterpriseID)
	}
	return p.One(r.Context(), r.DB, `SELECT to_jsonb(a) FROM inventory_applications a WHERE ranch_id=$1 AND id=$2`, r.RanchID, appID)
}
