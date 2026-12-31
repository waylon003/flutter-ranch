package farm_task

import (
	"github.com/gin-gonic/gin"
	"moxton-ranch/backend/internal/apierror"
	p "moxton-ranch/backend/internal/platform"
)

func (s *Service) registerTemplates(g *gin.RouterGroup) {
	const base = "/ranches/:ranchId/task-templates"
	admin := p.PermReq{Module: "task", MinLevel: "admin"}
	g.GET(base, s.App.HandlePerm("", 200, p.PermReq{Module: "task", MinLevel: "read"}, listTemplates))
	g.POST(base, s.App.HandlePerm("createFarmTaskTemplate", 201, admin, createTemplate))
	g.PATCH(base+"/:templateId", s.App.HandlePerm("patchFarmTaskTemplate", 200, admin, patchTemplate))
	g.DELETE(base+"/:templateId", s.App.HandlePerm("", 204, admin, deleteTemplate))
}

const templateProjection = "to_jsonb(t)-'deleted_at'"

func listTemplates(r *p.Request) (any, error) {
	return p.Many(r.Context(), r.DB, `SELECT `+templateProjection+` FROM farm_task_templates t
		WHERE ranch_id=$1 AND deleted_at IS NULL ORDER BY created_at DESC,id`, r.RanchID)
}

func createTemplate(r *p.Request) (any, error) {
	// HandlePerm 已取得当前牧场的事务锁，计数与写入串行执行。
	var count int
	if err := r.DB.QueryRow(r.Context(), "SELECT count(*) FROM farm_task_templates WHERE ranch_id=$1 AND deleted_at IS NULL", r.RanchID).Scan(&count); err != nil {
		return nil, err
	}
	if count >= 30 {
		return nil, apierror.New(409, "TASK_TEMPLATE_LIMIT", "每个牧场最多保留 30 个自定义任务模板，请先删除不再使用的模板。")
	}
	return p.One(r.Context(), r.DB, `INSERT INTO farm_task_templates AS t
		(ranch_id,name,title,task_category,activity_code,default_target_type,default_qty_unit,weather_sensitive,notes,created_by)
		SELECT $1,b->>'name',b->>'title',b->>'task_category',b->>'activity_code',coalesce(b->>'default_target_type','NONE'),
			b->>'default_qty_unit',coalesce((b->>'weather_sensitive')::boolean,false),coalesce(b->>'notes',''),$3
		FROM (SELECT $2::jsonb b) x RETURNING `+templateProjection, r.RanchID, p.JSON(r.Body), r.Identity.UserID)
}

func patchTemplate(r *p.Request) (any, error) {
	return p.One(r.Context(), r.DB, `UPDATE farm_task_templates t SET
		name=coalesce(b->>'name',name), title=coalesce(b->>'title',title),
		task_category=coalesce(b->>'task_category',task_category),
		activity_code=CASE WHEN b?'activity_code' THEN b->>'activity_code' ELSE activity_code END,
		default_target_type=coalesce(b->>'default_target_type',default_target_type),
		default_qty_unit=CASE WHEN b?'default_qty_unit' THEN b->>'default_qty_unit' ELSE default_qty_unit END,
		weather_sensitive=coalesce((b->>'weather_sensitive')::boolean,weather_sensitive),
		notes=coalesce(b->>'notes',notes), updated_at=clock_timestamp()
		FROM (SELECT $3::jsonb b) x WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL
		RETURNING `+templateProjection, r.RanchID, r.C.Param("templateId"), p.JSON(r.Body))
}

func deleteTemplate(r *p.Request) (any, error) {
	tag, err := r.DB.Exec(r.Context(), `UPDATE farm_task_templates SET deleted_at=clock_timestamp(),updated_at=clock_timestamp()
		WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL`, r.RanchID, r.C.Param("templateId"))
	if err == nil && tag.RowsAffected() == 0 {
		return nil, p.NotFound()
	}
	return nil, err
}
