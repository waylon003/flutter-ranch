package device_wool

import (
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"errors"
	"strings"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	p "moxton-ranch/backend/internal/platform"
)

type Service struct {
	App                   *p.App
	Claims                DeviceClaimVerifier
	RequireDeviceRegistry bool
	State                 *p.ExpiringState
	Uploads               *p.UploadService
}

func (s *Service) Register(g *gin.RouterGroup) {
	a := s.App
	iotRead := p.PermReq{Module: "iot", MinLevel: "read"}
	iotOperate := p.PermReq{Module: "iot", MinLevel: "operate"}
	assetRead := p.PermReq{Module: "asset", MinLevel: "read"}
	assetOperate := p.PermReq{Module: "asset", MinLevel: "operate"}
	g.GET("/ranches/:ranchId/devices", a.HandlePerm("", 200, iotRead, s.devices))
	g.POST("/ranches/:ranchId/devices", a.HandlePerm("claimDevice", 201, iotOperate, s.claim))
	g.DELETE("/ranches/:ranchId/devices/:deviceId", a.HandlePerm("", 204, iotOperate, s.deleteDevice))
	g.PATCH("/ranches/:ranchId/devices/:deviceId", a.HandlePerm("updateDevice", 200, iotOperate, s.updateDevice))
	g.GET("/ranches/:ranchId/wool-batches", a.HandlePerm("", 200, assetRead, s.batches))
	g.POST("/ranches/:ranchId/wool-batches", a.HandlePerm("resolveWoolBatch", 201, assetOperate, s.resolveBatch))
	g.PATCH("/ranches/:ranchId/wool-batches/:batchId", a.HandlePerm("renameWoolBatch", 200, assetOperate, s.renameBatch))
	g.POST("/ranches/:ranchId/wool-records\\:ingest", a.HandlePerm("ingestWoolRecords", 200, assetOperate, s.ingest))
	g.GET("/ranches/:ranchId/wool-records", a.HandlePerm("", 200, assetRead, Records))
	g.GET("/ranches/:ranchId/wool-records/:recordId", a.HandlePerm("", 200, assetRead, s.record))
	g.POST("/ranches/:ranchId/wool-records/:recordId/photo-uploads", a.HandlePerm("signWoolPhotoUpload", 201, assetOperate, s.Uploads.SignWool))
	g.POST("/ranches/:ranchId/wool-records/:recordId/photo-uploads/:uploadId/complete", a.HandlePerm("completeWoolPhotoUpload", 200, assetOperate, s.Uploads.CompleteWool))
	// 下载按契约的 import_and_upload 能力限制。
	g.GET("/ranches/:ranchId/wool-records/:recordId/photos/:photoIndex/download", a.HandlePerm("", 200, assetOperate, s.Uploads.DownloadWool))
}

const deviceJSON = `to_jsonb(d)-'created_at'-'camera_sessions'-'unbound_at'`

func (s *Service) devices(r *p.Request) (any, error) {
	return p.Many(r.Context(), r.DB, "SELECT "+deviceJSON+" FROM devices d WHERE ranch_id=$1 AND unbound_at IS NULL ORDER BY id", r.RanchID)
}
func (s *Service) claim(r *p.Request) (any, error) {
	if err := p.Ref(r, "zones", r.Body["zone_id"]); err != nil {
		return nil, err
	}
	sn, product := p.S(r.Body, "device_sn"), p.S(r.Body, "product_type")
	reject := p.Conflict("DEVICE_CLAIM_CONFLICT")
	var registered, key, status string
	err := r.DB.QueryRow(r.Context(), `SELECT product_type,public_key_b64,lifecycle_status FROM device_registry
	WHERE upper(device_sn)=upper($1) FOR SHARE`, sn).Scan(&registered, &key, &status)
	missing := errors.Is(err, pgx.ErrNoRows)
	if err != nil && !missing {
		return nil, err
	}
	if !missing && (registered != product || status == "revoked") {
		return nil, reject
	}
	if r.Body["claim_proof"] != nil {
		claims := s.Claims
		if !missing {
			decoded, err := base64.StdEncoding.Strict().DecodeString(key)
			if err != nil || len(decoded) != ed25519.PublicKeySize {
				return nil, reject
			}
			// 单次请求独立使用台账密钥，不修改并发共享的环境公钥映射。
			claims = &Ed25519ClaimVerifier{PublicKeys: map[string]ed25519.PublicKey{sn: decoded}, State: s.State, Now: s.App.Now}
		}
		want := ClaimContext{sn, r.RanchID, r.Identity.UserID}
		proof := p.S(r.Body, "claim_proof")
		if verifier, ok := claims.(interface {
			VerifyProduct(context.Context, ClaimContext, string, string) error
		}); ok {
			err = verifier.VerifyProduct(r.Context(), want, proof, product)
		} else if claims != nil && product == "wool_analyzer" {
			err = claims.Verify(r.Context(), want, proof)
		} else {
			return nil, reject
		}
		if err != nil {
			return nil, err
		}
	} else if missing && s.RequireDeviceRegistry {
		return nil, reject
	}

	out, err := p.One(r.Context(), r.DB, `INSERT INTO devices AS d(ranch_id,device_sn,product_type,name,zone_id)
	VALUES($1,$2,$3,$4,$5) ON CONFLICT (upper(device_sn)) WHERE unbound_at IS NULL DO NOTHING RETURNING `+deviceJSON,
		r.RanchID, sn, product, r.Body["name"], r.Body["zone_id"])
	if !errors.Is(err, pgx.ErrNoRows) {
		return out, err
	}
	out, err = p.One(r.Context(), r.DB, "SELECT "+deviceJSON+" FROM devices d WHERE upper(device_sn)=upper($1) AND unbound_at IS NULL AND ranch_id=$2 AND product_type=$3", sn, r.RanchID, product)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, reject
	}
	p.Status(r, 200)
	return out, err
}

func (s *Service) deleteDevice(r *p.Request) (any, error) {
	var empty bool
	id := r.C.Param("deviceId")
	err := r.DB.QueryRow(r.Context(), `SELECT camera_sessions='{}'::jsonb AND NOT EXISTS
	    (SELECT 1 FROM wool_batches WHERE ranch_id=$1 AND device_id=$2)
	    FROM devices WHERE ranch_id=$1 AND id=$2 AND unbound_at IS NULL FOR UPDATE`, r.RanchID, id).Scan(&empty)
	if err != nil {
		return nil, err
	}
	if !empty {
		return nil, p.Conflict("DEVICE_IN_USE")
	}
	_, err = r.DB.Exec(r.Context(), "DELETE FROM devices WHERE ranch_id=$1 AND id=$2 AND unbound_at IS NULL", r.RanchID, id)
	return nil, err
}
func (s *Service) updateDevice(r *p.Request) (any, error) {
	if err := p.Ref(r, "zones", r.Body["zone_id"]); err != nil {
		return nil, err
	}
	out, err := p.One(r.Context(), r.DB, "SELECT "+deviceJSON+" FROM devices d WHERE ranch_id=$1 AND id=$2", r.RanchID, r.C.Param("deviceId"))
	if err != nil {
		return nil, err
	}
	for k, v := range r.Body {
		out[k] = v
	}
	return p.One(r.Context(), r.DB, "UPDATE devices AS d SET name=$3,zone_id=$4,status=$5 WHERE ranch_id=$1 AND id=$2 AND unbound_at IS NULL RETURNING "+deviceJSON, r.RanchID, r.C.Param("deviceId"), out["name"], out["zone_id"], out["status"])
}

// 历史只按原绑定 ID 取来源。不能按 SN 查当前持有人，也不能返回设备管理信息。
const batchSource = ` FROM wool_batches b JOIN devices d ON d.ranch_id=b.ranch_id AND d.id=b.device_id `
const batchJSON = `(to_jsonb(b)-'created_at') || jsonb_build_object('device_sn',d.device_sn,'device_unbound',d.unbound_at IS NOT NULL,'record_count',(SELECT count(*) FROM wool_records w WHERE w.ranch_id=b.ranch_id AND w.batch_id=b.id),'animal_count',(SELECT count(DISTINCT w.animal_id) FILTER (WHERE ` + p.TaggedSQL + `) FROM wool_records w WHERE w.ranch_id=b.ranch_id AND w.batch_id=b.id),'temporary_count',(SELECT count(*) FROM wool_records w WHERE w.ranch_id=b.ranch_id AND w.batch_id=b.id AND ` + p.TemporarySQL + `))`

func getBatch(r *p.Request, id string) (map[string]any, error) {
	return p.One(r.Context(), r.DB, "SELECT "+batchJSON+batchSource+"WHERE b.ranch_id=$1 AND b.id=$2", r.RanchID, id)
}
func (s *Service) resolveBatch(r *p.Request) (any, error) {
	b := r.Body
	if p.I(b, "source_batch_id") < 1 {
		return nil, p.Validation()
	}
	if err := p.Ref(r, "devices", b["device_id"]); err != nil {
		return nil, err
	}
	var wool bool
	if err := r.DB.QueryRow(r.Context(), "SELECT product_type='wool_analyzer' FROM devices WHERE ranch_id=$1 AND id=$2 AND unbound_at IS NULL", r.RanchID, b["device_id"]).Scan(&wool); err != nil {
		return nil, err
	}
	if !wool {
		return nil, p.Validation()
	}
	var id string
	err := r.DB.QueryRow(r.Context(), "SELECT id FROM wool_batches WHERE ranch_id=$1 AND device_id=$2 AND source_batch_id=$3", r.RanchID, b["device_id"], p.I(b, "source_batch_id")).Scan(&id)
	if err == nil {
		existing, err := getBatch(r, id)
		if err != nil {
			return nil, err
		}
		for _, k := range []string{"zone_id", "flock_id"} {
			if v, ok := b[k]; ok && v != existing[k] {
				return nil, p.Conflict("BATCH_CONTEXT_CONFLICT")
			}
		}
		p.Status(r, 200)
		return existing, nil
	}
	if !errors.Is(err, pgx.ErrNoRows) {
		return nil, err
	}
	// 已建批只比较显式提交的快照。新批才验证当前归属是否仍可用。
	zone := b["zone_id"]
	if zone != nil {
		var found bool
		if err := r.DB.QueryRow(r.Context(), "SELECT EXISTS(SELECT 1 FROM zones WHERE ranch_id=$1 AND id=$2)", r.RanchID, zone).Scan(&found); err != nil {
			return nil, err
		}
		if !found {
			return nil, p.Conflict("BATCH_CONTEXT_INVALID")
		}
	}
	if b["flock_id"] != nil {
		var flockZone *string
		if err := r.DB.QueryRow(r.Context(), "SELECT zone_id FROM flocks WHERE ranch_id=$1 AND id=$2 AND status='active'", r.RanchID, b["flock_id"]).Scan(&flockZone); err != nil {
			if errors.Is(err, pgx.ErrNoRows) {
				return nil, p.Conflict("BATCH_CONTEXT_INVALID")
			}
			return nil, err
		}
		if flockZone != nil {
			if v, ok := b["zone_id"]; ok && v != *flockZone {
				return nil, p.Conflict("BATCH_CONTEXT_INVALID")
			}
			zone = *flockZone
		}
	}
	err = r.DB.QueryRow(r.Context(), "INSERT INTO wool_batches(ranch_id,device_id,source_batch_id,name,zone_id,flock_id,created_at) VALUES($1,$2,$3,$4,$5,$6,clock_timestamp()) RETURNING id", r.RanchID, b["device_id"], p.I(b, "source_batch_id"), b["name"], zone, b["flock_id"]).Scan(&id)
	if err != nil {
		return nil, err
	}
	return getBatch(r, id)
}
func (s *Service) renameBatch(r *p.Request) (any, error) {
	tag, err := r.DB.Exec(r.Context(), "UPDATE wool_batches SET name=$3 WHERE ranch_id=$1 AND id=$2 AND EXISTS (SELECT 1 FROM devices d WHERE d.id=wool_batches.device_id AND d.unbound_at IS NULL)", r.RanchID, r.C.Param("batchId"), r.Body["name"])
	if err != nil {
		return nil, err
	}
	if tag.RowsAffected() == 0 {
		return nil, p.NotFound()
	}
	return getBatch(r, r.C.Param("batchId"))
}
func queryValue(r *p.Request, key string) any {
	if v, ok := r.C.GetQuery(key); ok {
		return v
	}
	return nil
}
func (s *Service) batches(r *p.Request) (any, error) {
	for k, t := range map[string]string{"zone_id": "zones", "flock_id": "flocks", "device_id": "devices"} {
		if err := p.QueryRef(r, k, t); err != nil {
			return nil, err
		}
	}
	var nameQuery any
	if raw, ok := r.C.GetQuery("name_q"); ok {
		value := strings.TrimSpace(raw)
		if utf8.RuneCountInString(value) > 120 {
			return nil, p.Validation()
		}
		if value != "" {
			nameQuery = value
		}
	}
	limit, cur, err := p.Page(r)
	if err != nil {
		return nil, err
	}
	var last any
	if cur.LastID != "" {
		last = cur.LastID
	}
	// 快照同时限制入库记录，翻页期间新增检测不会改变批次的排序键。
	key, where, order := "", "b.id>$7", "b.id"
	switch r.C.DefaultQuery("order", "asc") {
	case "desc":
		key, where, order = "_activity", "(activity,b.id)<($8,$7)", "activity DESC,b.id DESC"
	case "asc":
	default:
		return nil, p.Validation()
	}
	query := `WITH batches AS (
 SELECT b.*,d.device_sn,d.unbound_at IS NOT NULL AS device_unbound,coalesce(w.latest_received_at,b.created_at) AS activity,w.*
 ` + batchSource + `CROSS JOIN LATERAL (
   SELECT count(*) AS record_count,count(DISTINCT animal_id) FILTER (WHERE ` + p.TaggedSQL + `) AS animal_count,count(*) FILTER (WHERE ` + p.TemporarySQL + `) AS temporary_count,
          avg((board_record #>> '{stats,mean}')::numeric) AS mean_um,max(received_at) AS latest_received_at
   FROM wool_records WHERE ranch_id=b.ranch_id AND batch_id=b.id AND received_at<=$6
 ) w WHERE b.ranch_id=$1 AND ($2::uuid IS NULL OR b.flock_id=$2) AND ($3::uuid IS NULL OR b.zone_id=$3)
 AND ($4::uuid IS NULL OR b.device_id=$4) AND ($5::text IS NULL OR position(lower($5) in lower(b.name))>0) AND b.created_at<=$6
 ) SELECT (to_jsonb(b)-'created_at'-'activity') || jsonb_build_object('_activity',activity)
 FROM batches b WHERE ($7::uuid IS NULL OR ` + where + `) AND $8::timestamptz IS NOT NULL ORDER BY ` + order + ` LIMIT $9`
	out, err := p.Many(r.Context(), r.DB, query, r.RanchID, queryValue(r, "flock_id"), queryValue(r, "zone_id"), queryValue(r, "device_id"), nameQuery, cur.Snapshot, last, cur.LastTime, limit+1)
	if err != nil {
		return nil, err
	}
	page := p.PageResponse(r, out, limit, cur, "id", key)
	for _, row := range out {
		delete(row, "_activity")
	}
	return page, nil
}
