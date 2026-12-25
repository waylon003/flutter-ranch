// Package device_camera 只处理已结束的数羊场次与私有视频；设备控制始终留在局域网。
package device_camera

import (
	"context"
	"fmt"
	"math"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"moxton-ranch/backend/internal/apierror"
	p "moxton-ranch/backend/internal/platform"
)

func Register(g *gin.RouterGroup, a *p.App) {
	root := "/ranches/:ranchId/devices/:deviceId/camera-sessions"
	read := p.PermReq{Module: "iot", MinLevel: "read"}
	operate := p.PermReq{Module: "iot", MinLevel: "operate"}
	g.GET(root, a.HandlePerm("", 200, read, List))
	g.POST(root, a.HandlePerm("ingestCameraSession", 200, operate, ingest))
	root += "/:sessionId"
	g.POST(root+"/video-uploads", a.HandlePerm("signCameraVideo", 200, operate, sign))
	g.POST(root+"/video-uploads/:uploadId/complete", a.HandlePerm("completeCameraVideo", 200, operate, complete))
	g.GET(root+"/videos/:videoId/download", a.HandlePerm("", 200, operate, Download))
}

// SessionTotal 只读取当前牧场已绑定且启用的数羊仪场次，供异动和任务回填共用。
func SessionTotal(r *p.Request) (int64, error) {
	var total *int64
	err := r.DB.QueryRow(r.Context(), `SELECT (camera_sessions->$3::text->>'total')::numeric::bigint
		FROM devices WHERE ranch_id=$1 AND id=$2 AND product_type='ai_camera'
		AND status='active' AND unbound_at IS NULL AND camera_sessions ? $3 FOR SHARE`,
		r.RanchID, r.Body["source_ref_id"], r.Body["source_ref_key"]).Scan(&total)
	if err != nil {
		return 0, err
	}
	// 无计数的采集场次不能被当成零头盘点。
	if total == nil || *total < 0 || *total > math.MaxInt32 {
		return 0, p.Validation()
	}
	return *total, nil
}

func check(r *p.Request, write bool) error {
	var active bool
	if err := r.DB.QueryRow(r.Context(), "SELECT status='active' FROM devices WHERE ranch_id=$1 AND id=$2 AND product_type='ai_camera'", r.RanchID, r.C.Param("deviceId")).Scan(&active); err != nil {
		return err
	}
	if write && !active {
		return p.Conflict("DEVICE_INACTIVE")
	}
	return nil
}

func List(r *p.Request) (any, error) {
	if err := check(r, false); err != nil {
		return nil, err
	}
	limit, cur, err := p.Page(r)
	if err != nil {
		return nil, err
	}
	var last any
	if cur.LastID != "" {
		last = cur.LastID
	}
	items, err := p.Many(r.Context(), r.DB, `SELECT value-'received_at' FROM devices d, jsonb_each(d.camera_sessions)
 WHERE d.ranch_id=$1 AND d.id=$2 AND (value->>'received_at')::timestamptz <= $3
 AND ($4::text IS NULL OR ((value->>'started_at_ms')::bigint,key) <
 ((d.camera_sessions->$4::text->>'started_at_ms')::bigint,$4))
 ORDER BY (value->>'started_at_ms')::bigint DESC,key DESC LIMIT $5`, r.RanchID, r.C.Param("deviceId"), cur.Snapshot, last, limit+1)
	if err != nil {
		return nil, err
	}
	return p.PageResponse(r, items, limit, cur, "id", ""), nil
}

func ingest(r *p.Request) (any, error) {
	if err := check(r, true); err != nil {
		return nil, err
	}
	b := r.Body
	start, end := p.I(b, "started_at_ms"), p.I(b, "ended_at_ms")
	// 采集版固件没有计数与时钟，保留空值，禁止把占位零写作计数。
	if (start == 0 && (end != 0 || b["total"] != nil)) || (start > 0 && (end < start || b["total"] == nil)) {
		return nil, p.Validation()
	}
	device := r.C.Param("deviceId")
	// 重置过的设备可能复用场次号，加入开始时间区分。
	id := uuid.NewSHA1(uuid.NameSpaceOID, []byte(fmt.Sprintf("%s/%d/%d", device, p.I(b, "session_id"), p.I(b, "started_at_ms")))).String()
	b["id"] = id
	b["videos"] = []any{}
	var same bool
	if err := r.DB.QueryRow(r.Context(), `UPDATE devices
 SET camera_sessions = CASE WHEN camera_sessions ? $3 THEN camera_sessions
 ELSE jsonb_set(camera_sessions,ARRAY[$3],$4::jsonb || jsonb_build_object('received_at',clock_timestamp())) END
 WHERE ranch_id=$1 AND id=$2 RETURNING ((camera_sessions->$3::text)-'received_at'-'videos')=($4::jsonb-'videos')`, r.RanchID, device, id, p.JSON(b)).Scan(&same); err != nil {
		return nil, err
	}
	if !same {
		return nil, p.Conflict("CAMERA_SESSION_CONFLICT")
	}
	return session(r, id)
}

func session(r *p.Request, id string) (map[string]any, error) {
	return p.One(r.Context(), r.DB, `SELECT (camera_sessions->$3::text)-'received_at' FROM devices WHERE ranch_id=$1 AND id=$2 AND camera_sessions ? $3`, r.RanchID, r.C.Param("deviceId"), id)
}

type ticket struct {
	User, Ranch, Device, Session, Upload, Hash string
	Source, Duration, Count, Size, Expiry      int64
}

func (t ticket) id() string {
	return uuid.NewSHA1(uuid.NameSpaceOID, []byte(fmt.Sprintf("%s/%d", t.Session, t.Source))).String()
}
func (t ticket) stage() string { return "staging/camera/" + t.Upload }
func key(r *p.Request, id, sha string) string {
	return "verified/camera/" + r.RanchID + "/" + r.C.Param("deviceId") + "/" + r.C.Param("sessionId") + "/" + id + "/" + sha
}
func video(s map[string]any, id string) map[string]any {
	for _, v := range s["videos"].([]any) {
		item := v.(map[string]any)
		if p.S(item, "id") == id {
			return item
		}
	}
	return nil
}
func current(r *p.Request, write bool) (map[string]any, error) {
	if err := check(r, write); err != nil {
		return nil, err
	}
	if r.App.Storage == nil {
		return nil, apierror.New(503, "OBJECT_STORAGE_UNAVAILABLE", "对象存储未配置。")
	}
	return session(r, r.C.Param("sessionId"))
}
func sign(r *p.Request) (any, error) {
	s, err := current(r, true)
	if err != nil {
		return nil, err
	}
	b := r.Body
	t := ticket{User: r.Identity.UserID, Ranch: r.RanchID, Device: r.C.Param("deviceId"), Session: r.C.Param("sessionId"),
		Upload: p.ID(), Hash: p.S(b, "sha256"), Source: p.I(b, "source_video_id"), Duration: p.I(b, "duration_ms"), Count: p.I(b, "count_total"), Size: p.I(b, "byte_size"), Expiry: r.App.Now().Add(24 * time.Hour).Unix()}
	if v := video(s, t.id()); v != nil && !t.matches(v) {
		return nil, p.Conflict("CAMERA_VIDEO_CONFLICT")
	}
	const ttl = 15 * time.Minute
	url, headers, err := r.App.Storage.PresignPut(r.Context(), t.stage(), "video/mp4", t.Size, t.Hash, ttl)
	if err != nil {
		return nil, err
	}
	return gin.H{"upload_id": t.Upload, "upload_url": url, "method": "PUT", "headers": headers, "expires_at": r.App.Now().Add(ttl).UTC(), "completion_token": r.App.Sign(t)}, nil
}
func (t ticket) matches(v map[string]any) bool {
	return p.S(v, "sha256") == t.Hash && p.I(v, "byte_size") == t.Size && p.I(v, "duration_ms") == t.Duration && p.I(v, "count_total") == t.Count
}
func complete(r *p.Request) (any, error) {
	var t ticket
	if r.App.Verify(p.S(r.Body, "completion_token"), &t) != nil || t.User != r.Identity.UserID || t.Ranch != r.RanchID || t.Device != r.C.Param("deviceId") || t.Session != r.C.Param("sessionId") || t.Upload != r.C.Param("uploadId") {
		return nil, p.NotFound()
	}
	s, err := current(r, true)
	if err != nil {
		return nil, err
	}
	if previous := video(s, t.id()); previous != nil {
		if !t.matches(previous) {
			return nil, p.Conflict("CAMERA_VIDEO_CONFLICT")
		}
		return previous, nil
	}
	if r.App.Now().Unix() >= t.Expiry {
		return nil, p.Conflict("UPLOAD_EXPIRED")
	}
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Minute)
	defer cancel()
	if err := p.ValidateObject(ctx, r.App.Storage, t.stage(), key(r, t.id(), t.Hash), "video/mp4", t.Size, t.Hash); err != nil {
		return nil, p.Conflict("CAMERA_VIDEO_MISMATCH")
	}
	item := gin.H{"id": t.id(), "source_video_id": t.Source, "duration_ms": t.Duration, "count_total": t.Count, "byte_size": t.Size, "sha256": t.Hash}
	_, err = r.DB.Exec(r.Context(), `UPDATE devices SET camera_sessions=jsonb_set(camera_sessions,ARRAY[$3::text,'videos'],(camera_sessions->$3::text->'videos') || $4::jsonb) WHERE ranch_id=$1 AND id=$2`, t.Ranch, t.Device, t.Session, p.JSON(item))
	return item, err
}
func Download(r *p.Request) (any, error) {
	s, err := current(r, false)
	if err != nil {
		return nil, err
	}
	v := video(s, r.C.Param("videoId"))
	if v == nil {
		return nil, p.NotFound()
	}
	const ttl = 5 * time.Minute
	url, err := r.App.Storage.PresignGet(r.Context(), key(r, p.S(v, "id"), p.S(v, "sha256")), ttl)
	if err != nil {
		return nil, err
	}
	return gin.H{"download_url": url, "expires_at": r.App.Now().Add(ttl).UTC(), "sha256": v["sha256"], "byte_size": v["byte_size"]}, nil
}
