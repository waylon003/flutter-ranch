package device_wool

import (
	"context"
	"errors"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	p "moxton-ranch/backend/internal/platform"
)

type Service struct {
	App     *p.App
	Claims  DeviceClaimVerifier
	Uploads *p.UploadService
}

func (s *Service) Register(g *gin.RouterGroup) {
	a := s.App
	g.GET("/ranches/:ranchId/devices", a.Handle("", 200, p.Read, s.devices))
	g.POST("/ranches/:ranchId/devices", a.Handle("claimDevice", 201, p.Maintain, s.claim))
	g.PATCH("/ranches/:ranchId/devices/:deviceId", a.Handle("updateDevice", 200, p.Maintain, s.updateDevice))
	g.GET("/ranches/:ranchId/wool-batches", a.Handle("", 200, p.Read, s.batches))
	g.POST("/ranches/:ranchId/wool-batches", a.Handle("resolveWoolBatch", 201, p.Import, s.resolveBatch))
	g.PATCH("/ranches/:ranchId/wool-batches/:batchId", a.Handle("renameWoolBatch", 200, p.Import, s.renameBatch))
	g.POST("/ranches/:ranchId/wool-records\\:ingest", a.Handle("ingestWoolRecords", 200, p.Import, s.ingest))
	g.GET("/ranches/:ranchId/wool-records", a.Handle("", 200, p.Read, s.records))
	g.GET("/ranches/:ranchId/wool-records/:recordId", a.Handle("", 200, p.Read, s.record))
	g.POST("/ranches/:ranchId/wool-records/:recordId/photo-uploads", a.Handle("signWoolPhotoUpload", 201, p.Import, s.Uploads.SignWool))
	g.POST("/ranches/:ranchId/wool-records/:recordId/photo-uploads/:uploadId/complete", a.Handle("completeWoolPhotoUpload", 200, p.Import, s.Uploads.CompleteWool))
	// 下载按契约的 import_and_upload 能力限制。
	g.GET("/ranches/:ranchId/wool-records/:recordId/photos/:photoIndex/download", a.Handle("", 200, p.Import, s.Uploads.DownloadWool))
}

const deviceJSON = `to_jsonb(d)-'created_at'-'camera_sessions'`

func (s *Service) devices(r *p.Request) (any, error) {
	return p.Many(r.Context(), r.DB, "SELECT "+deviceJSON+" FROM devices d WHERE ranch_id=$1 ORDER BY id", r.RanchID)
}
func (s *Service) claim(r *p.Request) (any, error) {
	if err := p.Ref(r, "zones", r.Body["zone_id"]); err != nil {
		return nil, err
	}
	if s.Claims == nil {
		return nil, p.Conflict("DEVICE_CLAIM_CONFLICT")
	}
	product := p.S(r.Body, "product_type")
	want := ClaimContext{p.S(r.Body, "device_sn"), r.RanchID, r.Identity.UserID}
	proof := p.S(r.Body, "claim_proof")
	var err error
	if product == "wool_analyzer" {
		err = s.Claims.Verify(r.Context(), want, proof)
	} else if verifier, ok := s.Claims.(interface {
		VerifyProduct(context.Context, ClaimContext, string, string) error
	}); ok && product == "ai_camera" {
		err = verifier.VerifyProduct(r.Context(), want, proof, product)
	} else {
		return nil, p.Conflict("DEVICE_CLAIM_CONFLICT")
	}
	if err != nil {
		return nil, err
	}
	var existing, ranch, kind string
	err = r.DB.QueryRow(r.Context(), "SELECT id,ranch_id,product_type FROM devices WHERE device_sn=$1", want.DeviceSN).Scan(&existing, &ranch, &kind)
	if err == nil {
		if ranch != r.RanchID || kind != product {
			return nil, p.Conflict("DEVICE_CLAIM_CONFLICT")
		}
		p.Status(r, 200)
		return p.One(r.Context(), r.DB, "SELECT "+deviceJSON+" FROM devices d WHERE ranch_id=$1 AND id=$2", r.RanchID, existing)
	}
	if !errors.Is(err, pgx.ErrNoRows) {
		return nil, err
	}
	out, err := p.One(r.Context(), r.DB, "INSERT INTO devices AS d(ranch_id,device_sn,product_type,name,zone_id) VALUES ($1,$2,$5,$3,$4) ON CONFLICT(device_sn) DO NOTHING RETURNING "+deviceJSON, r.RanchID, r.Body["device_sn"], r.Body["name"], r.Body["zone_id"], product)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, p.Conflict("DEVICE_CLAIM_CONFLICT")
	}
	return out, err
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
	return p.One(r.Context(), r.DB, "UPDATE devices AS d SET name=$3,zone_id=$4,status=$5 WHERE ranch_id=$1 AND id=$2 RETURNING "+deviceJSON, r.RanchID, r.C.Param("deviceId"), out["name"], out["zone_id"], out["status"])
}

const batchJSON = `(to_jsonb(b)-'created_at') || jsonb_build_object('record_count',(SELECT count(*) FROM wool_records w WHERE w.ranch_id=b.ranch_id AND w.batch_id=b.id),'animal_count',(SELECT count(DISTINCT w.animal_id) FROM wool_records w WHERE w.ranch_id=b.ranch_id AND w.batch_id=b.id))`

func getBatch(r *p.Request, id string) (map[string]any, error) {
	return p.One(r.Context(), r.DB, "SELECT "+batchJSON+" FROM wool_batches b WHERE ranch_id=$1 AND id=$2", r.RanchID, id)
}
func (s *Service) resolveBatch(r *p.Request) (any, error) {
	b := r.Body
	if p.I(b, "source_batch_id") < 1 {
		return nil, p.Validation()
	}
	for k, table := range map[string]string{"device_id": "devices", "zone_id": "zones", "flock_id": "flocks"} {
		if err := p.Ref(r, table, b[k]); err != nil {
			return nil, err
		}
	}
	var wool bool
	if err := r.DB.QueryRow(r.Context(), "SELECT product_type='wool_analyzer' FROM devices WHERE ranch_id=$1 AND id=$2", r.RanchID, b["device_id"]).Scan(&wool); err != nil {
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
	zone := b["zone_id"]
	if b["flock_id"] != nil {
		var flockZone *string
		if err := r.DB.QueryRow(r.Context(), "SELECT zone_id FROM flocks WHERE ranch_id=$1 AND id=$2", r.RanchID, b["flock_id"]).Scan(&flockZone); err != nil {
			return nil, err
		}
		if flockZone != nil {
			if v, ok := b["zone_id"]; ok && v != *flockZone {
				return nil, p.Conflict("BATCH_CONTEXT_CONFLICT")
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
	tag, err := r.DB.Exec(r.Context(), "UPDATE wool_batches SET name=$3 WHERE ranch_id=$1 AND id=$2", r.RanchID, r.C.Param("batchId"), r.Body["name"])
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
	for k, t := range map[string]string{"zone_id": "zones", "flock_id": "flocks"} {
		if err := p.QueryRef(r, k, t); err != nil {
			return nil, err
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
	out, err := p.Many(r.Context(), r.DB, "SELECT "+batchJSON+" FROM wool_batches b WHERE ranch_id=$1 AND ($2::uuid IS NULL OR flock_id=$2) AND ($3::uuid IS NULL OR zone_id=$3) AND created_at<=$4 AND ($5::uuid IS NULL OR id>$5) ORDER BY id LIMIT $6", r.RanchID, queryValue(r, "flock_id"), queryValue(r, "zone_id"), cur.Snapshot, last, limit+1)
	if err != nil {
		return nil, err
	}
	return p.PageResponse(r, out, limit, cur, "id", ""), nil
}
