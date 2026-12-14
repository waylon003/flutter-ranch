package livestock

import (
	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	p "moxton-ranch/backend/internal/platform"
)

type Service struct{ App *p.App }

func (s *Service) Register(g *gin.RouterGroup) {
	a := s.App
	g.GET("/ranches/:ranchId/flocks", a.Handle("", 200, p.Read, s.listFlocks))
	g.POST("/ranches/:ranchId/flocks", a.Handle("createFlock", 201, p.Maintain, s.createFlock))
	g.GET("/ranches/:ranchId/flocks/:flockId", a.Handle("", 200, p.Read, s.getFlock))
	g.PUT("/ranches/:ranchId/flocks/:flockId", a.Handle("updateFlock", 200, p.Maintain, s.updateFlock))
	g.GET("/ranches/:ranchId/sheep", a.Handle("", 200, p.Read, s.listSheep))
	g.PATCH("/ranches/:ranchId/sheep/:sheepId", a.Handle("updateSheepFlock", 200, p.Maintain, s.updateSheep))
}
func (s *Service) listFlocks(r *p.Request) (any, error) {
	if err := p.QueryRef(r, "zone_id", "zones"); err != nil {
		return nil, err
	}
	return p.Many(r.Context(), r.DB, "SELECT to_jsonb(f) FROM flocks f WHERE ranch_id=$1 AND ($2::uuid IS NULL OR zone_id=$2) ORDER BY id", r.RanchID, nullableQuery(r, "zone_id"))
}
func nullableQuery(r *p.Request, key string) any {
	if v, ok := r.C.GetQuery(key); ok {
		return v
	}
	return nil
}
func (s *Service) createFlock(r *p.Request) (any, error) {
	b := r.Body
	if err := p.Ref(r, "zones", b["zone_id"]); err != nil {
		return nil, err
	}
	return p.One(r.Context(), r.DB, "INSERT INTO flocks AS f(ranch_id,number,name,flock_type,breed,zone_id,quantity,health_status,status) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9) RETURNING to_jsonb(f)", r.RanchID, b["number"], b["name"], b["flock_type"], b["breed"], b["zone_id"], p.I(b, "quantity"), b["health_status"], b["status"])
}
func (s *Service) getFlock(r *p.Request) (any, error) {
	return p.One(r.Context(), r.DB, "SELECT to_jsonb(f) FROM flocks f WHERE ranch_id=$1 AND id=$2", r.RanchID, r.C.Param("flockId"))
}
func (s *Service) updateFlock(r *p.Request) (any, error) {
	b := r.Body
	if err := p.Ref(r, "zones", b["zone_id"]); err != nil {
		return nil, err
	}
	out, err := p.One(r.Context(), r.DB, "UPDATE flocks AS f SET number=$3,name=$4,flock_type=$5,breed=$6,zone_id=$7,quantity=$8,health_status=$9,status=$10,version=version+1 WHERE ranch_id=$1 AND id=$2 AND version=$11 RETURNING to_jsonb(f)", r.RanchID, r.C.Param("flockId"), b["number"], b["name"], b["flock_type"], b["breed"], b["zone_id"], p.I(b, "quantity"), b["health_status"], b["status"], p.I(b, "version"))
	if err == pgx.ErrNoRows {
		return nil, p.VersionFailure(r.Context(), r.DB, "flocks", r.RanchID, r.C.Param("flockId"))
	}
	return out, err
}
func (s *Service) listSheep(r *p.Request) (any, error) {
	if err := p.QueryRef(r, "flock_id", "flocks"); err != nil {
		return nil, err
	}
	var animal any
	if v, ok := r.C.GetQuery("animal_id"); ok {
		if err := r.App.Contract.Validate("AnimalId", v); err != nil {
			return nil, p.Validation()
		}
		animal = v
	}
	limit, cur, err := p.Page(r)
	if err != nil {
		return nil, err
	}
	var last any
	if cur.LastID != "" {
		last = cur.LastID
	}
	out, err := p.Many(r.Context(), r.DB, "SELECT to_jsonb(s) FROM sheep s WHERE ranch_id=$1 AND ($2::text IS NULL OR animal_id=$2) AND ($3::uuid IS NULL OR flock_id=$3) AND first_seen_at<=$4 AND ($5::uuid IS NULL OR id>$5) ORDER BY id LIMIT $6", r.RanchID, animal, nullableQuery(r, "flock_id"), cur.Snapshot, last, limit+1)
	if err != nil {
		return nil, err
	}
	return p.PageResponse(r, out, limit, cur, "id", ""), nil
}
func (s *Service) updateSheep(r *p.Request) (any, error) {
	if err := p.Ref(r, "flocks", r.Body["flock_id"]); err != nil {
		return nil, err
	}
	out, err := p.One(r.Context(), r.DB, "UPDATE sheep AS s SET flock_id=$3,version=version+1 WHERE ranch_id=$1 AND id=$2 AND version=$4 RETURNING to_jsonb(s)", r.RanchID, r.C.Param("sheepId"), r.Body["flock_id"], p.I(r.Body, "version"))
	if err == pgx.ErrNoRows {
		return nil, p.VersionFailure(r.Context(), r.DB, "sheep", r.RanchID, r.C.Param("sheepId"))
	}
	return out, err
}
