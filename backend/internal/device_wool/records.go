package device_wool

import (
	"encoding/json"
	"errors"
	"math/big"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"moxton-ranch/backend/internal/apierror"
	p "moxton-ranch/backend/internal/platform"
)

func validateRecord(r *p.Request, item map[string]any) error {
	if err := r.App.Contract.Validate("IngestItem", item); err != nil {
		return p.Validation()
	}
	rec := item["record"].(map[string]any)
	if err := r.App.Contract.Validate("AnimalId", rec["animal_id"]); err != nil {
		return p.Validation()
	}
	if p.I(rec, "batch_id") < 1 {
		return p.Validation()
	}
	if _, err := time.Parse("2006-01-02 15:04:05", p.S(rec, "time")); err != nil {
		return p.Validation()
	}
	stats := rec["stats"].(map[string]any)
	dist := rec["distribution"].(map[string]any)
	for _, bins := range []any{stats["bins"], dist["bins"]} {
		var total int64
		for _, v := range bins.([]any) {
			total += p.I(map[string]any{"v": v}, "v")
		}
		if total != p.I(stats, "points") {
			return p.Validation()
		}
	}
	width, ok := new(big.Rat).SetString(dist["bin_width_um"].(json.Number).String())
	if !ok || !width.IsInt() || width.Sign() <= 0 {
		return p.Validation()
	}
	n := width.Num()
	if new(big.Int).And(n, new(big.Int).Sub(n, big.NewInt(1))).Sign() != 0 {
		return p.Validation()
	}
	return nil
}
func (s *Service) ingest(r *p.Request) (any, error) {
	items, ok := r.Body["items"].([]any)
	if !ok || len(r.Body) != 1 || len(items) < 1 || len(items) > 100 {
		return nil, p.Validation()
	}
	// 无法定位 UUID 的结构错误拒绝整个信封；可定位的项目独立校验、独立提交。
	for _, raw := range items {
		v, ok := raw.(map[string]any)
		if !ok {
			return nil, p.Validation()
		}
		rec, ok := v["record"].(map[string]any)
		if !ok || !p.ValidUUID(p.S(rec, "record_id")) {
			return nil, p.Validation()
		}
	}
	out := []any{}
	for _, raw := range items {
		item := raw.(map[string]any)
		rec := item["record"].(map[string]any)
		rid := strings.ToLower(p.S(rec, "record_id"))
		result := gin.H{"record_id": rid}
		received, status, err := s.ingestOne(r, item)
		if err != nil {
			var failure *apierror.Error
			if !errors.As(err, &failure) {
				if errors.Is(err, pgx.ErrNoRows) {
					failure = p.NotFound()
				} else {
					failure = apierror.New(500, "INTERNAL_ERROR", "该记录暂时无法入库。")
				}
			}
			failure = &apierror.Error{Status: failure.Status, Code: failure.Code, Message: failure.Message, RequestID: r.C.Writer.Header().Get("X-Request-ID")}
			result["status"] = "rejected"
			result["error"] = failure
		} else {
			result["status"] = status
			result["received_at"] = received.UTC()
		}
		out = append(out, result)
	}
	return gin.H{"items": out}, nil
}
func (s *Service) ingestOne(r *p.Request, item map[string]any) (time.Time, string, error) {
	zero := time.Time{}
	if err := validateRecord(r, item); err != nil {
		return zero, "", err
	}
	p.NormalizeReferences(item)
	rec := item["record"].(map[string]any)
	recordID := strings.ToLower(p.S(rec, "record_id"))
	rec["record_id"] = recordID
	tx, err := s.App.DB.Begin(r.Context())
	if err != nil {
		return zero, "", err
	}
	defer func() { _ = tx.Rollback(r.Context()) }()
	local := *r
	local.DB = tx
	if err := p.LockRanch(r.Context(), tx, r.RanchID); err != nil {
		return zero, "", err
	}
	if _, err := p.Require(r.Context(), tx, r.Identity.UserID, r.RanchID, p.Import); err != nil {
		return zero, "", err
	}
	if _, err := tx.Exec(r.Context(), "SELECT pg_advisory_xact_lock(hashtextextended($1,0))", "record:"+recordID); err != nil {
		return zero, "", err
	}
	for k, table := range map[string]string{"device_id": "devices", "cloud_batch_id": "wool_batches"} {
		if err := p.Ref(&local, table, item[k]); err != nil {
			return zero, "", err
		}
	}
	var device string
	var source int64
	var flock *string
	if err := tx.QueryRow(r.Context(), "SELECT device_id,source_batch_id,flock_id FROM wool_batches WHERE ranch_id=$1 AND id=$2", r.RanchID, item["cloud_batch_id"]).Scan(&device, &source, &flock); err != nil {
		return zero, "", err
	}
	if device != p.S(item, "device_id") || source != p.I(rec, "batch_id") {
		return zero, "", p.Conflict("BATCH_CONTEXT_CONFLICT")
	}
	var ranch, oldDevice, oldBatch string
	var payload []byte
	var received time.Time
	err = tx.QueryRow(r.Context(), "SELECT ranch_id,device_id,batch_id,board_record,received_at FROM wool_records WHERE record_id=$1", recordID).Scan(&ranch, &oldDevice, &oldBatch, &payload, &received)
	if err == nil {
		if ranch != r.RanchID {
			return zero, "", p.Conflict("CONFLICT")
		}
		old, err := decodeMap(payload)
		if err != nil {
			return zero, "", err
		}
		if oldDevice != device || oldBatch != p.S(item, "cloud_batch_id") || !equivalentRecord(old, rec) {
			return zero, "", p.Conflict("RECORD_CONFLICT")
		}
		// 相同回执重放不触发 updated_at 更新。解绑后的历史快照仍保持只读。
		if _, err := tx.Exec(r.Context(), `UPDATE wool_records SET availability=$2::jsonb
			WHERE record_id=$1 AND availability IS DISTINCT FROM $2::jsonb
			AND EXISTS(SELECT 1 FROM devices d WHERE d.id=wool_records.device_id AND d.unbound_at IS NULL)`, recordID, p.JSON(item["availability"])); err != nil {
			return zero, "", err
		}
		if err := tx.Commit(r.Context()); err != nil {
			return zero, "", err
		}
		return received, "duplicate", nil
	}
	if !errors.Is(err, pgx.ErrNoRows) {
		return zero, "", err
	}
	var bound bool
	if err := tx.QueryRow(r.Context(), "SELECT unbound_at IS NULL FROM devices WHERE ranch_id=$1 AND id=$2", r.RanchID, device).Scan(&bound); err != nil {
		return zero, "", err
	}
	if !bound {
		return zero, "", p.Conflict("DEVICE_INACTIVE")
	}
	var sheepID string
	// 临时检测仅取得不可空外键，不修改真实耳标的版本、时间或归属。
	if p.I(rec, "source") == 2 {
		_, err = tx.Exec(r.Context(), `INSERT INTO sheep(ranch_id,animal_id,first_seen_at,last_seen_at) VALUES($1,$2,clock_timestamp(),clock_timestamp()) ON CONFLICT(ranch_id,animal_id) DO NOTHING`, r.RanchID, rec["animal_id"])
		if err == nil {
			err = tx.QueryRow(r.Context(), "SELECT id FROM sheep WHERE ranch_id=$1 AND animal_id=$2", r.RanchID, rec["animal_id"]).Scan(&sheepID)
		}
	} else {
		err = tx.QueryRow(r.Context(), `INSERT INTO sheep(ranch_id,animal_id,flock_id,first_seen_at,last_seen_at) VALUES($1,$2,$3,clock_timestamp(),clock_timestamp()) ON CONFLICT(ranch_id,animal_id) DO UPDATE SET flock_id=CASE WHEN EXISTS(SELECT 1 FROM wool_records WHERE ranch_id=sheep.ranch_id AND sheep_id=sheep.id AND `+p.TaggedSQL+`) THEN sheep.flock_id ELSE EXCLUDED.flock_id END,last_seen_at=GREATEST(sheep.last_seen_at,EXCLUDED.last_seen_at),version=sheep.version+1 RETURNING id`, r.RanchID, rec["animal_id"], flock).Scan(&sheepID)
	}
	if err != nil {
		return zero, "", err
	}
	err = tx.QueryRow(r.Context(), `INSERT INTO wool_records(record_id,ranch_id,device_id,batch_id,source_batch_id,sheep_id,animal_id,board_record,availability,received_at) VALUES($1,$2,$3,$4,$5,$6,$7,$8::jsonb,$9::jsonb,clock_timestamp()) RETURNING received_at`, recordID, r.RanchID, device, item["cloud_batch_id"], source, sheepID, rec["animal_id"], p.JSON(rec), p.JSON(item["availability"])).Scan(&received)
	if err != nil {
		return zero, "", err
	}
	if err := tx.Commit(r.Context()); err != nil {
		return zero, "", err
	}
	return received, "successful", nil
}
func decodeMap(b []byte) (map[string]any, error) {
	var out map[string]any
	d := json.NewDecoder(strings.NewReader(string(b)))
	d.UseNumber()
	err := d.Decode(&out)
	return out, err
}
func equalValue(a, b any) bool {
	if a == nil || b == nil {
		return a == nil && b == nil
	}
	switch av := a.(type) {
	case json.Number:
		bv, ok := b.(json.Number)
		if !ok {
			return false
		}
		x, xok := new(big.Rat).SetString(av.String())
		y, yok := new(big.Rat).SetString(bv.String())
		return xok && yok && x.Cmp(y) == 0
	case map[string]any:
		bv, ok := b.(map[string]any)
		if !ok || len(av) != len(bv) {
			return false
		}
		for k, v := range av {
			other, ok := bv[k]
			if !ok || !equalValue(v, other) {
				return false
			}
		}
		return true
	case []any:
		bv, ok := b.([]any)
		if !ok || len(av) != len(bv) {
			return false
		}
		for i, v := range av {
			if !equalValue(v, bv[i]) {
				return false
			}
		}
		return true
	default:
		return a == b
	}
}
func equivalentRecord(a, b map[string]any) bool {
	aa := map[string]any{}
	bb := map[string]any{}
	for k, v := range a {
		aa[k] = v
	}
	for k, v := range b {
		bb[k] = v
	}
	for _, v := range []map[string]any{aa, bb} {
		if _, ok := v["elapsed_seconds"]; !ok {
			v["elapsed_seconds"] = nil
		}
		if raw, ok := v["measured_at"].(string); ok {
			ts, err := time.Parse(time.RFC3339Nano, raw)
			if err != nil {
				return false
			}
			v["measured_at"] = ts.UTC().Format(time.RFC3339Nano)
		}
	}
	return equalValue(aa, bb)
}

const publicPhotos = `COALESCE((SELECT jsonb_agg(p - '_object_key' - '_upload_id') FROM jsonb_array_elements(w.photos) p),'[]'::jsonb)`
const recordJSON = `jsonb_build_object('record_id',w.record_id,'ranch_id',w.ranch_id,'device_id',w.device_id,'batch_id',w.batch_id,'current_flock_id',CASE WHEN ` + p.TaggedSQL + ` THEN (SELECT s.flock_id FROM sheep s WHERE s.ranch_id=w.ranch_id AND s.id=w.sheep_id) END,'sheep_id',CASE WHEN ` + p.TaggedSQL + ` THEN w.sheep_id END,'record',w.board_record,'availability',w.availability,'photos',` + publicPhotos + `,'received_at',w.received_at,'updated_at',w.updated_at)`

func (s *Service) record(r *p.Request) (any, error) {
	return p.One(r.Context(), r.DB, "SELECT "+recordJSON+" FROM wool_records w WHERE ranch_id=$1 AND record_id=$2", r.RanchID, r.C.Param("recordId"))
}
func Records(r *p.Request) (any, error) {
	for key, table := range map[string]string{"batch_id": "wool_batches", "zone_id": "zones", "flock_id": "flocks", "device_id": "devices"} {
		if err := p.QueryRef(r, key, table); err != nil {
			return nil, err
		}
	}
	var animal any
	if v, ok := r.C.GetQuery("animal_id"); ok {
		if r.App.Contract.Validate("AnimalId", v) != nil {
			return nil, p.Validation()
		}
		animal = v
	}
	identity := "TRUE"
	var relatedTo any
	if value, ok := r.C.GetQuery("related_to"); ok {
		if !p.ValidUUID(value) {
			return nil, p.Validation()
		}
		if r.C.Query("identity") != "temporary" {
			return nil, p.Validation()
		}
		relatedTo = value
	}
	switch r.C.Query("identity") {
	case "":
	case "tagged":
		identity = p.TaggedSQL
	case "temporary":
		identity = p.TemporarySQL
	case "review":
		identity = "(" + p.TaggedSQL + " OR " + p.TemporarySQL + ") IS NOT TRUE"
	default:
		return nil, p.Validation()
	}
	if animal != nil {
		identity += " AND " + p.TaggedSQL
	}
	basis := r.C.DefaultQuery("time_basis", "received_at")
	if basis != "received_at" && basis != "measured_at" {
		return nil, p.Validation()
	}
	var from, to any
	for key, dest := range map[string]*any{"from": &from, "to": &to} {
		if v, ok := r.C.GetQuery(key); ok {
			ts, err := time.Parse(time.RFC3339Nano, v)
			if err != nil {
				return nil, p.Validation()
			}
			*dest = ts
		}
	}
	var updatedAfter any
	if value, ok := r.C.GetQuery("updated_after"); ok {
		ts, err := time.Parse(time.RFC3339Nano, value)
		if err != nil {
			return nil, p.Validation()
		}
		updatedAfter = ts
	}
	if from != nil && to != nil && !to.(time.Time).After(from.(time.Time)) {
		return nil, p.Validation()
	}
	limit, cur, err := p.Page(r)
	if err != nil {
		return nil, err
	}
	var lastTime, lastID any
	if cur.LastID != "" {
		lastTime = cur.LastTime
		lastID = cur.LastID
	}
	timeExpr := "w.received_at"
	if basis == "measured_at" {
		timeExpr = "(w.board_record->>'measured_at')::timestamptz"
	}
	comparison, order := ">", "w.received_at,w.record_id"
	switch r.C.DefaultQuery("order", "asc") {
	case "desc":
		comparison, order = "<", "w.received_at DESC,w.record_id DESC"
	case "asc":
	default:
		return nil, p.Validation()
	}
	sql := `WITH matched AS (
 SELECT w.record_id,w.received_at,count(*) OVER() AS total
FROM wool_records w JOIN wool_batches b ON b.ranch_id=w.ranch_id AND b.id=w.batch_id
WHERE w.ranch_id=$1 AND ` + identity + ` AND ($2::uuid IS NULL OR w.batch_id=$2)
AND ($3::uuid IS NULL OR b.flock_id=$3) AND ($4::text IS NULL OR w.animal_id=$4)
AND ($5::uuid IS NULL OR w.device_id=$5) AND ` + timeExpr + ` IS NOT NULL
AND ($6::timestamptz IS NULL OR ` + timeExpr + `>=$6)
AND ($7::timestamptz IS NULL OR ` + timeExpr + `<$7) AND w.received_at<=$8
AND ($13::uuid IS NULL OR b.zone_id=$13)
AND ($14::timestamptz IS NULL OR w.updated_at>$14)
AND ($12::uuid IS NULL OR EXISTS (
 SELECT 1 FROM wool_records anchor WHERE anchor.ranch_id=w.ranch_id AND anchor.record_id=$12
 AND anchor.device_id=w.device_id AND anchor.batch_id=w.batch_id AND anchor.board_record->'source'='2'::jsonb
 AND (w.record_id=$12
 OR w.board_record->>'retest_group'=anchor.board_record->>'record_id'
 OR w.board_record->>'comparison_id'=anchor.board_record->>'record_id'
 OR anchor.board_record->>'retest_group'=w.board_record->>'record_id'
 OR anchor.board_record->>'comparison_id'=w.board_record->>'record_id'
 OR (anchor.board_record->'retest_group' NOT IN ('null'::jsonb,'0'::jsonb,'""'::jsonb) AND anchor.board_record->'retest_group'=w.board_record->'retest_group')
 OR (anchor.board_record->'comparison_id' NOT IN ('null'::jsonb,'0'::jsonb,'""'::jsonb) AND anchor.board_record->'comparison_id'=w.board_record->'comparison_id')
 )))
), page AS (
 SELECT * FROM matched w WHERE ($9::timestamptz IS NULL OR (w.received_at,w.record_id)` + comparison + `($9,$10::uuid))
 ORDER BY ` + order + ` LIMIT $11
)
SELECT ` + recordJSON + ` || jsonb_build_object('total',page.total,'batch_name',b.name,'batch_flock_id',b.flock_id,'batch_zone_id',b.zone_id)
FROM page JOIN wool_records w ON w.ranch_id=$1 AND w.record_id=page.record_id
JOIN wool_batches b ON b.ranch_id=w.ranch_id AND b.id=w.batch_id
ORDER BY ` + order
	out, err := p.Many(r.Context(), r.DB, sql, r.RanchID, queryValue(r, "batch_id"), queryValue(r, "flock_id"), animal, queryValue(r, "device_id"), from, to, cur.Snapshot, lastTime, lastID, limit+1, relatedTo, queryValue(r, "zone_id"), updatedAfter)
	if err != nil {
		return nil, err
	}
	return p.CountedPage(r, out, limit, cur, "record_id", "received_at"), nil
}
