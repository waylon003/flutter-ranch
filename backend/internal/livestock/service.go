package livestock

import (
	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	p "moxton-ranch/backend/internal/platform"
	"strings"
)

type Service struct{ App *p.App }

func (s *Service) Register(g *gin.RouterGroup) {
	a := s.App
	g.GET("/ranches/:ranchId/flocks", a.Handle("", 200, p.Read, s.listFlocks))
	g.POST("/ranches/:ranchId/flocks", a.Handle("createFlock", 201, p.Maintain, s.createFlock))
	g.GET("/ranches/:ranchId/flocks/:flockId", a.Handle("", 200, p.Read, s.getFlock))
	g.PUT("/ranches/:ranchId/flocks/:flockId", a.Handle("updateFlock", 200, p.Maintain, s.updateFlock))
	g.GET("/ranches/:ranchId/sheep", a.Handle("", 200, p.Read, s.listSheep))
	g.PATCH("/ranches/:ranchId/sheep", a.Handle("moveSheep", 200, p.Maintain, s.moveSheep))
	g.PATCH("/ranches/:ranchId/sheep/:sheepId", a.Handle("updateSheepFlock", 200, p.Maintain, s.updateSheep))
}

const flockQuery = `SELECT to_jsonb(f) || jsonb_build_object(
 'tag_count',(SELECT count(*) FROM sheep s WHERE s.ranch_id=f.ranch_id AND s.flock_id=f.id AND ` + p.VisibleSheepSQL + `),
 'test_count',(SELECT count(*) FROM wool_batches b JOIN wool_records w ON w.ranch_id=b.ranch_id AND w.batch_id=b.id WHERE b.ranch_id=f.ranch_id AND b.flock_id=f.id)
) FROM flocks f WHERE ranch_id=$1 AND `

func quantity(b map[string]any) any {
	if b["quantity"] == nil {
		return nil
	}
	return p.I(b, "quantity")
}

func (s *Service) listFlocks(r *p.Request) (any, error) {
	if err := p.QueryRef(r, "zone_id", "zones"); err != nil {
		return nil, err
	}
	return p.Many(r.Context(), r.DB, flockQuery+"($2::uuid IS NULL OR zone_id=$2) ORDER BY id", r.RanchID, nullableQuery(r, "zone_id"))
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
	return p.One(r.Context(), r.DB, "INSERT INTO flocks AS f(ranch_id,number,name,flock_type,breed,zone_id,quantity,health_status,status) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9) RETURNING to_jsonb(f)", r.RanchID, b["number"], b["name"], b["flock_type"], b["breed"], b["zone_id"], quantity(b), b["health_status"], b["status"])
}
func (s *Service) getFlock(r *p.Request) (any, error) {
	return p.One(r.Context(), r.DB, flockQuery+"id=$2", r.RanchID, r.C.Param("flockId"))
}
func (s *Service) updateFlock(r *p.Request) (any, error) {
	b := r.Body
	if err := p.Ref(r, "zones", b["zone_id"]); err != nil {
		return nil, err
	}
	out, err := p.One(r.Context(), r.DB, "UPDATE flocks AS f SET number=$3,name=$4,flock_type=$5,breed=$6,zone_id=$7,quantity=$8,health_status=$9,status=$10,version=version+1 WHERE ranch_id=$1 AND id=$2 AND version=$11 RETURNING to_jsonb(f)", r.RanchID, r.C.Param("flockId"), b["number"], b["name"], b["flock_type"], b["breed"], b["zone_id"], quantity(b), b["health_status"], b["status"], p.I(b, "version"))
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
	unassigned := r.C.Query("unassigned")
	if unassigned != "" && unassigned != "true" && unassigned != "false" || unassigned == "true" && nullableQuery(r, "flock_id") != nil {
		return nil, p.Validation()
	}
	// 先统计所有符合条件的有效耳标，再按游标截取。
	out, err := p.Many(r.Context(), r.DB, `WITH matching AS (
 SELECT s.*,count(*) OVER() AS total FROM sheep s WHERE ranch_id=$1
 AND ($2::text IS NULL OR animal_id=$2) AND ($3::uuid IS NULL OR flock_id=$3)
 AND first_seen_at<=$4 AND (NOT $7 OR flock_id IS NULL) AND `+p.VisibleSheepSQL+`
	) SELECT to_jsonb(m) || (
	 SELECT jsonb_build_object('sources',jsonb_agg(DISTINCT board_record->'source' ORDER BY board_record->'source'),
	 'test_count',count(*))
 FROM wool_records w WHERE w.ranch_id=m.ranch_id AND w.sheep_id=m.id AND `+p.TaggedSQL+`)
 FROM matching m WHERE ($5::uuid IS NULL OR id>$5) ORDER BY id LIMIT $6`, r.RanchID, animal, nullableQuery(r, "flock_id"), cur.Snapshot, last, limit+1, unassigned == "true")
	if err != nil {
		return nil, err
	}
	return p.CountedPage(r, out, limit, cur, "id", ""), nil
}

func destination(r *p.Request) error {
	id := r.Body["flock_id"]
	if id == nil {
		return nil
	}
	var active bool
	err := r.DB.QueryRow(r.Context(), "SELECT status='active' FROM flocks WHERE ranch_id=$1 AND id=$2", r.RanchID, id).Scan(&active)
	if err == pgx.ErrNoRows {
		return p.NotFound()
	}
	if err != nil {
		return err
	}
	if !active {
		return p.Validation()
	}
	return nil
}

// Handle 已在同一事务中锁定牧场并复核权限，任一错误都会回滚全部更新。
func (s *Service) moveSheep(r *p.Request) (any, error) {
	if err := destination(r); err != nil {
		return nil, err
	}
	seen := map[string]bool{}
	for _, raw := range r.Body["items"].([]any) {
		item := raw.(map[string]any)
		id := strings.ToLower(p.S(item, "id"))
		if seen[id] || p.I(item, "version") < 1 {
			return nil, p.Validation()
		}
		seen[id] = true
		if _, err := move(r, id, p.I(item, "version")); err != nil {
			return nil, err
		}
	}
	return gin.H{"updated": len(seen)}, nil
}
func (s *Service) updateSheep(r *p.Request) (any, error) {
	if err := destination(r); err != nil {
		return nil, err
	}
	return move(r, r.C.Param("sheepId"), p.I(r.Body, "version"))
}
func move(r *p.Request, id string, version int64) (any, error) {
	out, err := p.One(r.Context(), r.DB, "UPDATE sheep AS s SET flock_id=$3,version=version+1 WHERE ranch_id=$1 AND id=$2 AND version=$4 AND "+p.VisibleSheepSQL+" RETURNING to_jsonb(s)", r.RanchID, id, r.Body["flock_id"], version)
	if err == pgx.ErrNoRows {
		var visible bool
		if err := r.DB.QueryRow(r.Context(), "SELECT EXISTS(SELECT 1 FROM sheep s WHERE ranch_id=$1 AND id=$2 AND "+p.VisibleSheepSQL+")", r.RanchID, id).Scan(&visible); err != nil {
			return nil, err
		}
		if !visible {
			return nil, p.NotFound()
		}
		return nil, p.VersionFailure(r.Context(), r.DB, "sheep", r.RanchID, id)
	}
	return out, err
}
