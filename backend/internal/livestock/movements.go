package livestock

import (
	"math"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"moxton-ranch/backend/internal/device_camera"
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
		AND to_jsonb(m) @> ('{"unit_price":null,"total_amount":null,"to_zone_id":null}'::jsonb || $5::jsonb)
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

func cameraDelta(event string, total, base int64) (int64, error) {
	switch event {
	case "COUNT_ADJUST", "TRANSFER":
		if total-base < math.MinInt32 {
			return 0, p.Validation()
		}
		return total - base, nil
	case "SALE", "PURCHASE":
		if total == 0 {
			return 0, p.Validation()
		}
		if event == "SALE" {
			return -total, nil
		}
		return total, nil
	default:
		return 0, p.Validation()
	}
}

func (s *Service) createMovement(r *p.Request) (any, error) {
	b := r.Body
	if b["source_ref_type"] == nil {
		b["source_ref_type"] = "MANUAL"
	}
	b["notes"] = p.S(b, "notes")
	eventType := p.S(b, "event_type")
	if b["from_zone_id"] == nil {
		delete(b, "from_zone_id")
	}
	if eventType == "TRANSFER" && b["to_zone_id"] == nil {
		return nil, p.Validation()
	}
	// 放行确认只控制本次写入，不属于已落账异动的幂等比对字段。
	override := b["confirm_withholding_override"] == true
	delete(b, "confirm_withholding_override")
	if old, err := replayMovement(r); err != nil || old != nil {
		return old, err
	}

	// HandlePerm 已在当前事务内取得牧场锁。读取快照、写审计与累加头数共用该事务。
	flock := r.C.Param("flockId")
	var quantity *int64
	var active bool
	var currentZone, enterpriseID *string
	if err := r.DB.QueryRow(r.Context(), `SELECT quantity,status='active',zone_id::text,enterprise_id::text FROM flocks
		WHERE ranch_id=$1 AND id=$2 FOR UPDATE`, r.RanchID, flock).Scan(&quantity, &active, &currentZone, &enterpriseID); err != nil {
		return nil, err
	}
	if !active {
		return nil, p.Conflict("FLOCK_INACTIVE")
	}
	if eventType == "SALE" {
		var until *string
		err := r.DB.QueryRow(r.Context(), `SELECT max(expires_at)::text FROM (
			SELECT greatest(coalesce(whp_expires_at,'0001-01-01'::date),coalesce(esi_expires_at,'0001-01-01'::date)) AS expires_at
			FROM inventory_applications WHERE ranch_id=$1 AND target_type='FLOCK' AND target_id=$2
		) periods WHERE expires_at >= $3::text::date`, r.RanchID, flock, b["event_date"]).Scan(&until)
		if err != nil {
			return nil, err
		}
		if until != nil && (!override || strings.TrimSpace(p.S(b, "notes")) == "") {
			conflict := p.Conflict("FLOCK_IN_WITHHOLDING")
			conflict.Message = "该羊群休药期截至 " + *until + "（含当日），请确认风险并填写强制出栏原因。"
			conflict.Details = gin.H{"withholding_until": *until}
			return nil, conflict
		}
	}
	var base int64
	if quantity != nil {
		base = *quantity
	} else if b["event_type"] != "COUNT_ADJUST" {
		return nil, p.Conflict("HEADCOUNT_UNINITIALIZED")
	}

	delta := p.I(b, "headcount_delta")
	fromZone, toZone := b["from_zone_id"], b["to_zone_id"]
	if toZone != nil && fromZone == nil && currentZone != nil {
		fromZone = *currentZone
	}
	for _, zone := range []any{fromZone, toZone} {
		if zone == nil {
			continue
		}
		var found bool
		if err := r.DB.QueryRow(r.Context(), "SELECT EXISTS(SELECT 1 FROM zones WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL)", r.RanchID, zone).Scan(&found); err != nil {
			return nil, err
		}
		if !found {
			return nil, p.NotFound()
		}
	}
	if taskID := p.S(b, "target_task_id"); taskID != "" {
		if err := p.Ref(r, "farm_tasks", taskID); err != nil {
			return nil, err
		}
	}
	if b["source_ref_type"] == "CAMERA_SESSION" {
		total, err := device_camera.SessionTotal(r)
		if err != nil {
			return nil, err
		}
		observed, err := cameraDelta(eventType, total, base)
		if err != nil {
			return nil, err
		}
		if b["headcount_delta"] != nil && delta != observed {
			return nil, p.Conflict("CONFLICT")
		}
		delta = observed
	}
	if eventType == "TRANSFER" && b["source_ref_type"] == "MANUAL" {
		if b["headcount_delta"] != nil && delta != 0 {
			return nil, p.Validation()
		}
		delta = 0
	}
	if delta < -base {
		return nil, p.Conflict("INSUFFICIENT_HEADCOUNT")
	}
	row, err := p.One(r.Context(), r.DB, `INSERT INTO livestock_movements AS m
		(ranch_id,flock_id,client_uuid,event_type,event_date,headcount_delta,unit_price,total_amount,
		 source_ref_type,source_ref_id,source_ref_key,notes,created_by,from_zone_id,to_zone_id,target_task_id)
		VALUES ($1,$2,$3,$4,$5::text::date,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,NULLIF($16,'')::uuid) RETURNING `+movementJSON,
		r.RanchID, flock, b["client_uuid"], eventType, b["event_date"], delta, b["unit_price"], b["total_amount"],
		b["source_ref_type"], b["source_ref_id"], b["source_ref_key"], b["notes"], r.Identity.UserID, fromZone, toZone, p.S(b, "target_task_id"))
	if err != nil {
		return nil, err
	}
	_, err = r.DB.Exec(r.Context(), `UPDATE flocks SET quantity=coalesce(quantity,0)+$3,
   zone_id=coalesce($4::uuid,zone_id),version=version+1
   WHERE ranch_id=$1 AND id=$2`, r.RanchID, flock, delta, toZone)
	if err != nil {
		return nil, err
	}
	if eventType == "PURCHASE" || eventType == "SALE" {
		direction := "IN"
		if eventType == "PURCHASE" {
			direction = "OUT"
		}
		_, err = r.DB.Exec(r.Context(), `INSERT INTO finance_transactions(
			ranch_id,client_uuid,tx_date,direction,amount,status,source_type,source_id,asset_type,asset_id,description,created_by,
			enterprise_id,quantity,unit,unit_price,tax_code,tax_inclusive,gst_amount)
		 SELECT m.ranch_id,m.client_uuid,m.event_date,$3,m.total_amount,'PENDING_REVIEW','LIVESTOCK_MOVEMENT',m.id,'FLOCK',m.flock_id,m.event_type,m.created_by,
			$4::uuid,abs(m.headcount_delta::bigint),'head',m.unit_price,'GST_10',true,round(m.total_amount/11,2)
		 FROM livestock_movements m WHERE m.ranch_id=$1 AND m.id=$2 AND m.total_amount IS NOT NULL
		 ON CONFLICT(ranch_id,source_type,source_id) WHERE source_id IS NOT NULL AND deleted_at IS NULL DO NOTHING`, r.RanchID, row["id"], direction, enterpriseID)
	}
	return row, err
}
