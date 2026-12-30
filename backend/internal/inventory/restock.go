package inventory

import (
	"fmt"
	"strings"

	"github.com/jackc/pgx/v5"
	"github.com/shopspring/decimal"
	p "moxton-ranch/backend/internal/platform"
)

// 表名仅取自服务端。按牧场和客户端 UUID 串行化重放，避免重复扣库或入库。
func replay(r *p.Request, table, invID, client string) (map[string]any, error) {
	if client == "" {
		return nil, nil
	}
	if _, err := r.DB.Exec(r.Context(), `SELECT pg_advisory_xact_lock(hashtextextended($1,0))`, r.RanchID+":"+strings.ToLower(client)); err != nil {
		return nil, err
	}
	row, err := p.One(r.Context(), r.DB, `SELECT to_jsonb(x) FROM `+table+` x WHERE ranch_id=$1 AND client_uuid=$2`, r.RanchID, client)
	if err == pgx.ErrNoRows {
		return nil, nil
	}
	if err == nil && !strings.EqualFold(p.S(row, "inventory_id"), invID) {
		return nil, p.Conflict("CONFLICT")
	}
	return row, err
}

func redactRestock(row map[string]any) {
	delete(row, "unit_cost")
	delete(row, "total_cost")
}

func (s *Service) restocks(r *p.Request) (any, error) {
	rows, err := p.Many(r.Context(), r.DB, `SELECT to_jsonb(x) FROM inventory_restocks x
        WHERE ranch_id=$1 AND inventory_id=$2 ORDER BY restock_date DESC,created_at DESC,id`, r.RanchID, r.C.Param("invId"))
	if err == nil && !r.Perms.CanSeeFinanceSensitive() {
		for _, row := range rows {
			redactRestock(row)
		}
	}
	return rows, err
}

func (s *Service) restock(r *p.Request) (any, error) {
	b, invID := r.Body, r.C.Param("invId")
	client := p.S(b, "client_uuid")
	row, err := replay(r, "inventory_restocks", invID, client)
	if err != nil {
		return nil, err
	}
	if row != nil {
		p.Status(r, 200)
	} else {
		row, err = addStock(r, invID, b)
	}
	if err == nil && !r.Perms.CanSeeFinanceSensitive() {
		redactRestock(row)
	}
	return row, err
}

func addStock(r *p.Request, invID string, b map[string]any) (map[string]any, error) {
	qty, err := decimal.NewFromString(fmt.Sprint(b["quantity_added"]))
	if err != nil || !qty.IsPositive() {
		return nil, p.Validation()
	}
	unitCost, total := decimal.Zero, decimal.Zero
	if b["unit_cost"] != nil {
		unitCost, err = decimal.NewFromString(fmt.Sprint(b["unit_cost"]))
		if err != nil {
			return nil, p.Validation()
		}
		total = qty.Mul(unitCost).Round(2)
	}
	if b["total_cost"] != nil {
		amount, err := decimal.NewFromString(fmt.Sprint(b["total_cost"]))
		if err != nil || (b["unit_cost"] != nil && !amount.Equal(total)) {
			return nil, p.Validation()
		}
		total = amount
		if b["unit_cost"] == nil {
			unitCost = total.DivRound(qty, 4)
		}
	}

	// 用最新一次提供的入库单价计价，未报价时保留原成本。
	var name, unit string
	err = r.DB.QueryRow(r.Context(), `UPDATE farm_inventories SET remaining_qty=remaining_qty+$3::numeric,
        cost_per_unit=CASE WHEN $4 THEN $5::numeric ELSE cost_per_unit END,
        batch_no=coalesce(nullif($6,''),batch_no),expiry_date=coalesce(nullif($7,'')::date,expiry_date),
        updated_at=clock_timestamp() WHERE ranch_id=$1 AND id=$2 AND is_active RETURNING name,unit`,
		r.RanchID, invID, qty.String(), b["unit_cost"] != nil || total.IsPositive(), unitCost.String(), p.S(b, "batch_no"), p.S(b, "expiry_date")).Scan(&name, &unit)
	if err != nil {
		return nil, err
	}
	var id string
	err = r.DB.QueryRow(r.Context(), `INSERT INTO inventory_restocks(ranch_id,inventory_id,client_uuid,restock_date,
        quantity_added,unit_cost,total_cost,batch_no,expiry_date,counterparty,invoice_no,notes,created_by)
        VALUES($1,$2,nullif($3,'')::uuid,$4::date,$5::numeric,$6::numeric,$7::numeric,nullif($8,''),nullif($9,'')::date,$10,$11,nullif($12,''),$13)
        RETURNING id::text`, r.RanchID, invID, p.S(b, "client_uuid"), p.S(b, "restock_date"), qty.String(), unitCost.String(), total.String(),
		p.S(b, "batch_no"), p.S(b, "expiry_date"), p.S(b, "counterparty"), p.S(b, "invoice_no"), p.S(b, "notes"), r.Identity.UserID).Scan(&id)
	if err != nil {
		return nil, err
	}
	if total.IsPositive() {
		return p.One(r.Context(), r.DB, `WITH tx AS (
            INSERT INTO finance_transactions(ranch_id,tx_date,direction,amount,is_cash,status,source_type,source_id,
                quantity,unit,unit_price,counterparty,invoice_no,description,created_by)
            SELECT ranch_id,restock_date,'OUT',total_cost,true,'PENDING_REVIEW','INVENTORY_RESTOCK',id,
                quantity_added,$3,unit_cost,counterparty,invoice_no,$4,created_by
            FROM inventory_restocks WHERE ranch_id=$1 AND id=$2 RETURNING id
        ) UPDATE inventory_restocks x SET synced_tx_id=tx.id FROM tx WHERE x.ranch_id=$1 AND x.id=$2 RETURNING to_jsonb(x)`,
			r.RanchID, id, unit, name)
	}
	return p.One(r.Context(), r.DB, `SELECT to_jsonb(x) FROM inventory_restocks x WHERE ranch_id=$1 AND id=$2`, r.RanchID, id)
}
