package livestock

import (
	"math"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	p "moxton-ranch/backend/internal/platform"
)

const movementJSON = "to_jsonb(m)-'camera_device_id'"

func (s *Service) RegisterMovements(g *gin.RouterGroup) {
	const path = "/ranches/:ranchId/flocks/:flockId/movements"
	g.GET(path, s.App.HandlePerm("", 200, p.PermReq{Module: "asset", MinLevel: "read"}, s.movements))
	g.POST(path, s.App.HandlePerm("createLivestockMovement", 201, p.PermReq{Module: "asset", MinLevel: "operate"}, s.createMovement))
}

func (s *Service) movements(r *p.Request) (any, error) {
	return p.Many(r.Context(), r.DB, `SELECT `+movementJSON+` FROM livestock_movements m
		WHERE ranch_id=$1 AND flock_id=$2 ORDER BY event_date DESC,created_at DESC,id DESC`,
		r.RanchID, r.C.Param("flockId"))
}

// 先比对已落账的请求，避免重试时根据新的存栏重新计算旧盘点。
func replayMovement(r *p.Request) (map[string]any, error) {
	b := r.Body
	if b["client_uuid"] == nil {
		return nil, nil
	}
	// jsonb 按数值比较单价与总价，避免 12 与 12.00 被视作不同请求。
	old, err := p.One(r.Context(), r.DB, `SELECT CASE WHEN flock_id=$3 AND created_by=$4
		AND to_jsonb(m) @> ('{"unit_price":null,"total_amount":null}'::jsonb || $5::jsonb)
		THEN `+movementJSON+` ELSE '{}'::jsonb END FROM livestock_movements m
		WHERE ranch_id=$1 AND client_uuid=$2`, r.RanchID, b["client_uuid"], r.C.Param("flockId"), r.Identity.UserID, p.JSON(b))
	if err == pgx.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	if len(old) == 0 {
		return nil, p.Conflict("CONFLICT")
	}
	p.Status(r, 200)
	return old, nil
}

func cameraDelta(r *p.Request, base int64) (int64, error) {
	var total *int64
	err := r.DB.QueryRow(r.Context(), `SELECT (camera_sessions->$3::text->>'total')::numeric::bigint
		FROM devices WHERE ranch_id=$1 AND id=$2 AND product_type='ai_camera'
		AND status='active' AND unbound_at IS NULL AND camera_sessions ? $3`,
		r.RanchID, r.Body["source_ref_id"], r.Body["source_ref_key"]).Scan(&total)
	if err != nil {
		return 0, err
	}
	// 无计数的采集场次不能被当成零头盘点。
	if total == nil || *total < 0 || *total > math.MaxInt32 || *total-base < math.MinInt32 {
		return 0, p.Validation()
	}
	return *total - base, nil
}

func (s *Service) createMovement(r *p.Request) (any, error) {
	b := r.Body
	if b["source_ref_type"] == nil {
		b["source_ref_type"] = "MANUAL"
	}
	b["notes"] = p.S(b, "notes")
	if old, err := replayMovement(r); err != nil || old != nil {
		return old, err
	}

	// HandlePerm 已在当前事务内取得牧场锁。读取快照、写审计与累加头数共用该事务。
	flock := r.C.Param("flockId")
	var quantity *int64
	var active bool
	if err := r.DB.QueryRow(r.Context(), `SELECT quantity,status='active' FROM flocks
		WHERE ranch_id=$1 AND id=$2 FOR UPDATE`, r.RanchID, flock).Scan(&quantity, &active); err != nil {
		return nil, err
	}
	if !active {
		return nil, p.Conflict("FLOCK_INACTIVE")
	}
	var base int64
	if quantity != nil {
		base = *quantity
	} else if b["event_type"] != "COUNT_ADJUST" {
		return nil, p.Conflict("HEADCOUNT_UNINITIALIZED")
	}

	delta := p.I(b, "headcount_delta")
	if b["source_ref_type"] == "CAMERA_SESSION" {
		observed, err := cameraDelta(r, base)
		if err != nil {
			return nil, err
		}
		if b["headcount_delta"] != nil && delta != observed {
			return nil, p.Conflict("CONFLICT")
		}
		delta = observed
	}
	if delta < -base {
		return nil, p.Conflict("INSUFFICIENT_HEADCOUNT")
	}
	row, err := p.One(r.Context(), r.DB, `INSERT INTO livestock_movements AS m
		(ranch_id,flock_id,client_uuid,event_type,event_date,headcount_delta,unit_price,total_amount,
		 source_ref_type,source_ref_id,source_ref_key,notes,created_by)
		VALUES ($1,$2,$3,$4,$5::text::date,$6,$7,$8,$9,$10,$11,$12,$13) RETURNING `+movementJSON,
		r.RanchID, flock, b["client_uuid"], b["event_type"], b["event_date"], delta, b["unit_price"], b["total_amount"],
		b["source_ref_type"], b["source_ref_id"], b["source_ref_key"], b["notes"], r.Identity.UserID)
	if err != nil {
		return nil, err
	}
	_, err = r.DB.Exec(r.Context(), `UPDATE flocks SET quantity=coalesce(quantity,0)+$3,version=version+1
		WHERE ranch_id=$1 AND id=$2`, r.RanchID, flock, delta)
	if err != nil {
		return nil, err
	}
	if b["event_type"] == "PURCHASE" || b["event_type"] == "SALE" {
		direction := "IN"
		if b["event_type"] == "PURCHASE" {
			direction = "OUT"
		}
		_, err = r.DB.Exec(r.Context(), `INSERT INTO finance_transactions(ranch_id,client_uuid,tx_date,direction,amount,status,source_type,source_id,asset_type,asset_id,description,created_by)
		 SELECT m.ranch_id,m.client_uuid,m.event_date,$3,m.total_amount,'PENDING_REVIEW','LIVESTOCK_MOVEMENT',m.id,'FLOCK',m.flock_id,m.event_type,$4::uuid FROM livestock_movements m WHERE m.ranch_id=$1 AND m.id=$2 AND m.total_amount IS NOT NULL
		 ON CONFLICT(ranch_id,source_type,source_id) WHERE source_id IS NOT NULL AND deleted_at IS NULL DO NOTHING`, r.RanchID, row["id"], direction, r.Identity.UserID)
	}
	return row, err
}
