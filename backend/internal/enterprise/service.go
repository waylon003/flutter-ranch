package enterprise

import (
	"strings"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

type Service struct{ App *p.App }

func writePermission() p.PermReq {
	return p.PermReq{AnyOf: []p.PermReq{
		{Module: "asset", MinLevel: "admin"},
		{Module: "finance", MinLevel: "admin"},
	}}
}

func (s *Service) Register(g *gin.RouterGroup) {
	a := s.App
	g.GET("/ranches/:ranchId/enterprises", a.HandlePerm("", 200, p.PermReq{Module: "asset", MinLevel: "none"}, s.list))
	g.POST("/ranches/:ranchId/enterprises", a.HandlePerm("createEnterprise", 201, writePermission(), s.create))
	g.PATCH("/ranches/:ranchId/enterprises/:enterpriseId", a.HandlePerm("updateEnterprise", 200, writePermission(), s.update))
}

func (s *Service) list(r *p.Request) (any, error) {
	return p.Many(r.Context(), r.DB, "SELECT to_jsonb(e) FROM enterprises e WHERE ranch_id=$1 ORDER BY category,name,id", r.RanchID)
}

func (s *Service) create(r *p.Request) (any, error) {
	b := r.Body
	name := strings.TrimSpace(p.S(b, "name"))
	if name == "" {
		return nil, p.Validation()
	}
	active := true
	if value, ok := b["is_active"].(bool); ok {
		active = value
	}
	return p.One(r.Context(), r.DB, `INSERT INTO enterprises AS e(ranch_id,name,category,unit_basis,is_active)
		VALUES($1,$2,$3,$4,$5) RETURNING to_jsonb(e)`, r.RanchID, name, b["category"], b["unit_basis"], active)
}

func (s *Service) update(r *p.Request) (any, error) {
	b := r.Body
	var name any
	if _, ok := b["name"]; ok {
		trimmed := strings.TrimSpace(p.S(b, "name"))
		if trimmed == "" {
			return nil, p.Validation()
		}
		name = trimmed
	}
	return p.One(r.Context(), r.DB, `UPDATE enterprises AS e SET
		name=coalesce($3::varchar,name),
		category=coalesce($4::text,category),
		unit_basis=coalesce($5::text,unit_basis),
		is_active=coalesce($6::boolean,is_active),
		updated_at=clock_timestamp()
		WHERE ranch_id=$1 AND id=$2 RETURNING to_jsonb(e)`,
		r.RanchID, r.C.Param("enterpriseId"), name, b["category"], b["unit_basis"], b["is_active"])
}
