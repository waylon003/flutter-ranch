package ranch_zone

import p "moxton-ranch/backend/internal/platform"

func listPins(r *p.Request) (any, error) {
	status := r.C.DefaultQuery("status", "ALL")
	if status != "ACTIVE" && status != "RESOLVED" && status != "ALL" {
		return nil, p.Validation()
	}
	return p.Many(r.Context(), r.DB, `SELECT to_jsonb(m)-'deleted_at' FROM farm_map_pins m
		WHERE ranch_id=$1 AND deleted_at IS NULL AND ($2::text='ALL' OR status=$2)
		ORDER BY created_at DESC,id`, r.RanchID, status)
}

func createPin(r *p.Request) (any, error) {
	b := r.Body
	if err := p.Ref(r, "zones", b["zone_id"]); err != nil {
		return nil, err
	}
	return p.One(r.Context(), r.DB, `INSERT INTO farm_map_pins AS m(ranch_id,zone_id,pin_type,name,notes,lat,lng,created_by)
		VALUES($1,$2,$3,$4,coalesce($5,''),$6,$7,$8)
		RETURNING to_jsonb(m)-'deleted_at'`, r.RanchID, b["zone_id"], b["pin_type"], b["name"], b["notes"], b["lat"], b["lng"], r.Identity.UserID)
}

func patchPin(r *p.Request) (any, error) {
	b := r.Body
	return p.One(r.Context(), r.DB, `UPDATE farm_map_pins m SET pin_type=coalesce($3,pin_type),
		name=coalesce($4,name),notes=coalesce($5,notes),lat=coalesce($6,lat),lng=coalesce($7,lng),
		status=coalesce($8,status),
		resolved_by=CASE WHEN $8='ACTIVE' THEN NULL WHEN $8='RESOLVED' AND status='ACTIVE' THEN $9 ELSE resolved_by END,
		resolved_at=CASE WHEN $8='ACTIVE' THEN NULL WHEN $8='RESOLVED' AND status='ACTIVE' THEN clock_timestamp() ELSE resolved_at END,
		updated_at=clock_timestamp()
		WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL RETURNING to_jsonb(m)-'deleted_at'`,
		r.RanchID, r.C.Param("pinId"), b["pin_type"], b["name"], b["notes"], b["lat"], b["lng"], b["status"], r.Identity.UserID)
}

func deletePin(r *p.Request) (any, error) {
	tag, err := r.DB.Exec(r.Context(), `UPDATE farm_map_pins SET deleted_at=clock_timestamp()
		WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL`, r.RanchID, r.C.Param("pinId"))
	if err == nil && tag.RowsAffected() == 0 {
		return nil, p.NotFound()
	}
	return nil, err
}
