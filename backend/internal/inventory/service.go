package inventory

import (
	"fmt"
	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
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
	b := r.Body
	qty, err := decimal.NewFromString(fmt.Sprint(b["quantity_used"]))
	if err != nil || !qty.IsPositive() {
		return nil, p.Validation()
	}
	client := p.S(b, "client_uuid")
	if client != "" {
		if _, err = r.DB.Exec(r.Context(), `SELECT pg_advisory_xact_lock(hashtextextended($1,0))`, r.RanchID+":"+client); err != nil {
			return nil, err
		}
		var existing string
		err = r.DB.QueryRow(r.Context(), `SELECT id::text FROM inventory_applications WHERE ranch_id=$1 AND client_uuid=$2`, r.RanchID, client).Scan(&existing)
		if err == nil {
			p.Status(r, 200)
			row, e := p.One(r.Context(), r.DB, `SELECT to_jsonb(a) FROM inventory_applications a WHERE ranch_id=$1 AND id=$2`, r.RanchID, existing)
			if e == nil && !r.Perms.CanSeeFinanceSensitive() {
				redactApplication(row)
			}
			return row, e
		}
		if err != pgx.ErrNoRows {
			return nil, err
		}
	}
	inv, err := p.One(r.Context(), r.DB, `SELECT to_jsonb(i) FROM farm_inventories i WHERE ranch_id=$1 AND id=$2 AND is_active FOR UPDATE`, r.RanchID, r.C.Param("invId"))
	if err != nil {
		return nil, err
	}
	var enough bool
	if err = r.DB.QueryRow(r.Context(), `SELECT remaining_qty >= $3::numeric FROM farm_inventories WHERE ranch_id=$1 AND id=$2`, r.RanchID, r.C.Param("invId"), qty.String()).Scan(&enough); err != nil {
		return nil, err
	}
	if !enough {
		return nil, p.Conflict("INSUFFICIENT_STOCK")
	}
	type_, target := p.S(b, "target_type"), p.S(b, "target_id")
	table, active := "zones", "deleted_at IS NULL"
	if type_ == "FLOCK" {
		table, active = "flocks", "status='active'"
	} else if type_ != "ZONE" {
		return nil, p.Validation()
	}
	var found bool
	if err = r.DB.QueryRow(r.Context(), `SELECT EXISTS(SELECT 1 FROM `+table+` WHERE ranch_id=$1 AND id=$2 AND `+active+`)`, r.RanchID, target).Scan(&found); err != nil {
		return nil, err
	}
	if !found {
		return nil, p.NotFound()
	}
	cost := decimal.Zero
	if inv["cost_per_unit"] != nil {
		cost, err = decimal.NewFromString(fmt.Sprint(inv["cost_per_unit"]))
		if err != nil {
			return nil, err
		}
	}
	total := qty.Mul(cost).Round(2)
	var appID string
	err = r.DB.QueryRow(r.Context(), `INSERT INTO inventory_applications(ranch_id,inventory_id,client_uuid,target_type,target_id,applied_date,quantity_used,total_cost,whp_expires_at,esi_expires_at,notes,created_by) SELECT $1,i.id,NULLIF($3,'')::uuid,$4,$5::uuid,$6::date,$7::numeric,$8::numeric,CASE WHEN meat_whp_days>0 THEN $6::date+meat_whp_days END,CASE WHEN esi_days>0 THEN $6::date+esi_days END,NULLIF($9,''),$10::uuid FROM farm_inventories i WHERE i.ranch_id=$1 AND i.id=$2 RETURNING id::text`, r.RanchID, r.C.Param("invId"), client, type_, target, p.S(b, "applied_date"), qty.String(), total.String(), p.S(b, "notes"), r.Identity.UserID).Scan(&appID)
	if err != nil {
		return nil, err
	}
	if _, err = r.DB.Exec(r.Context(), `UPDATE farm_inventories SET remaining_qty=remaining_qty-$3::numeric,updated_at=clock_timestamp() WHERE ranch_id=$1 AND id=$2`, r.RanchID, r.C.Param("invId"), qty.String()); err != nil {
		return nil, err
	}
	if total.IsPositive() {
		var txID string
		err = r.DB.QueryRow(r.Context(), `INSERT INTO finance_transactions(ranch_id,tx_date,direction,amount,status,source_type,source_id,asset_type,asset_id,description,created_by) VALUES($1,$2::date,'OUT',$3::numeric,'PENDING_REVIEW','MANUAL',NULL,CASE WHEN $4='ZONE' THEN 'ZONE' ELSE NULL END,CASE WHEN $4='ZONE' THEN $5::uuid ELSE NULL END,$6,$7::uuid) RETURNING id::text`, r.RanchID, p.S(b, "applied_date"), total.String(), type_, target, "Inventory application "+appID, r.Identity.UserID).Scan(&txID)
		if err != nil {
			return nil, err
		}
		if _, err = r.DB.Exec(r.Context(), `UPDATE inventory_applications SET synced_tx_id=$3 WHERE ranch_id=$1 AND id=$2`, r.RanchID, appID, txID); err != nil {
			return nil, err
		}
	}
	row, err := p.One(r.Context(), r.DB, `SELECT to_jsonb(a) FROM inventory_applications a WHERE ranch_id=$1 AND id=$2`, r.RanchID, appID)
	if err == nil && !r.Perms.CanSeeFinanceSensitive() {
		redactApplication(row)
	}
	return row, err
}
