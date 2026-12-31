package farm_task

import (
	"errors"
	"fmt"
	"math"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"moxton-ranch/backend/internal/apierror"
	"moxton-ranch/backend/internal/device_camera"
	"moxton-ranch/backend/internal/inventory"
	p "moxton-ranch/backend/internal/platform"
)

type Service struct{ App *p.App }

func (s *Service) Register(g *gin.RouterGroup) {
	base := "/ranches/:ranchId/tasks"
	s.registerTemplates(g)
	s.registerPhotos(g, base+"/:taskId")
	g.GET(base, s.App.HandlePerm("", 200, p.PermReq{Module: "task", MinLevel: "read"}, s.list))
	g.POST(base, s.App.HandlePerm("createFarmTask", 201, p.PermReq{Module: "task", MinLevel: "admin"}, s.create))
	g.PATCH(base+"/:taskId", s.App.HandlePerm("patchFarmTask", 200, p.PermReq{Module: "task", MinLevel: "admin"}, s.patch))
	g.POST(base+"/sync-batch", s.App.HandlePerm("syncFarmTasks", 200, p.PermReq{Module: "task", MinLevel: "operate"}, s.syncBatch))
	g.POST(base+"/:taskId/complete", s.App.HandlePerm("completeFarmTask", 200, p.PermReq{Module: "task", MinLevel: "operate"}, s.complete))
	g.POST(base+"/:taskId/cancel", s.App.HandlePerm("cancelFarmTask", 200, p.PermReq{Module: "task", MinLevel: "admin"}, s.cancel))
	g.POST(base+"/:taskId/apply-camera-count", s.App.HandlePerm("applyCameraCount", 200, p.PermReq{Module: "task", MinLevel: "operate"}, s.applyCameraCount))
}

func (s *Service) applyCameraCount(r *p.Request) (any, error) {
	id := r.C.Param("taskId")
	status, err := s.taskForWrite(r, id)
	if err != nil {
		return nil, err
	}
	if status == "CANCELLED" {
		return nil, p.Conflict("TASK_CANCELLED")
	}
	if status == "DONE" {
		task, err := s.visible(r)
		if err != nil {
			return nil, err
		}
		if task["to_zone_id"] != nil {
			return nil, p.Conflict("TASK_ALREADY_DONE")
		}
	}
	total, err := device_camera.SessionTotal(r)
	if err != nil {
		return nil, err
	}
	return p.One(r.Context(), r.DB, `UPDATE farm_tasks t SET actual_qty=$3,
		camera_source_ref_id=$4::uuid,camera_source_ref_key=$5,
		version=version+1,updated_at=clock_timestamp()
		WHERE t.ranch_id=$1 AND t.id=$2 AND t.deleted_at IS NULL AND t.status<>'CANCELLED'
		RETURNING `+projection, r.RanchID, id, total, r.Body["source_ref_id"], p.S(r.Body, "source_ref_key"))
}

const projection = `to_jsonb(t)-'deleted_at' || jsonb_build_object('cost_items',coalesce((SELECT jsonb_agg(to_jsonb(c)-'ranch_id') FROM task_cost_items c WHERE c.ranch_id=t.ranch_id AND c.task_id=t.id),'[]'::jsonb))`

func taskScope(r *p.Request) string {
	if r.Perms.Task.Scope == "assigned_only" {
		return " AND t.assignee_user_id='" + strings.ReplaceAll(r.Identity.UserID, "'", "") + "'::uuid"
	}
	return ""
}
func (s *Service) list(r *p.Request) (any, error) {
	return p.Many(r.Context(), r.DB, "SELECT "+projection+" FROM farm_tasks t WHERE t.ranch_id=$1 AND t.deleted_at IS NULL"+taskScope(r)+" ORDER BY t.planned_date NULLS LAST,t.created_at DESC,t.id", r.RanchID)
}
func (s *Service) validateRefs(r *p.Request) error {
	if id := p.S(r.Body, "enterprise_id"); id != "" {
		if err := p.Ref(r, "enterprises", id); err != nil {
			return err
		}
	}
	if id := p.S(r.Body, "assignee_user_id"); id != "" {
		var ok bool
		err := r.DB.QueryRow(r.Context(), "SELECT EXISTS(SELECT 1 FROM ranch_members WHERE ranch_id=$1 AND user_id=$2 AND status='active')", r.RanchID, id).Scan(&ok)
		if err != nil {
			return err
		}
		if !ok {
			return p.NotFound()
		}
	}
	typ, id := p.S(r.Body, "target_type"), p.S(r.Body, "target_id")
	if dest := r.Body["to_zone_id"]; dest != nil {
		if typ != "FLOCK" {
			return p.Validation()
		}
		if err := p.Ref(r, "zones", dest); err != nil {
			return err
		}
	}
	if typ == "" || typ == "NONE" {
		if id != "" {
			return p.Validation()
		}
		return nil
	}
	tables := map[string]string{"ZONE": "zones", "FLOCK": "flocks", "FIXED_ASSET": "fixed_assets", "DEVICE": "devices"}
	table, ok := tables[typ]
	if !ok || id == "" {
		return p.Validation()
	}
	where := "ranch_id=$1 AND id=$2"
	if typ == "FIXED_ASSET" || typ == "ZONE" {
		where += " AND deleted_at IS NULL"
	}
	if typ == "DEVICE" {
		where += " AND unbound_at IS NULL"
	}
	var found bool
	err := r.DB.QueryRow(r.Context(), "SELECT EXISTS(SELECT 1 FROM "+table+" WHERE "+where+")", r.RanchID, id).Scan(&found)
	if err != nil {
		return err
	}
	if !found {
		return p.NotFound()
	}
	return nil
}

func (s *Service) validatePatchRefs(r *p.Request, current map[string]any) error {
	merged := make(map[string]any, len(current)+len(r.Body))
	for key, value := range current {
		merged[key] = value
	}
	for key, value := range r.Body {
		merged[key] = value
	}
	if p.S(r.Body, "target_type") == "NONE" && p.S(r.Body, "target_id") == "" {
		merged["target_id"] = nil
	}
	body := r.Body
	r.Body = merged
	err := s.validateRefs(r)
	r.Body = body
	return err
}
func (s *Service) create(r *p.Request) (any, error) {
	if err := s.validateRefs(r); err != nil {
		return nil, err
	}
	return p.One(r.Context(), r.DB, `INSERT INTO farm_tasks AS t(ranch_id,client_uuid,enterprise_id,task_category,activity_code,title,target_type,target_id,assignee_user_id,planned_date,planned_qty,qty_unit,weather_sensitive,photos,notes,created_by,to_zone_id)
 SELECT $1,(b->>'client_uuid')::uuid,(b->>'enterprise_id')::uuid,coalesce(b->>'task_category','GENERAL'),coalesce(b->>'activity_code',''),b->>'title',coalesce(b->>'target_type','NONE'),(b->>'target_id')::uuid,(b->>'assignee_user_id')::uuid,(b->>'planned_date')::date,(b->>'planned_qty')::numeric,coalesce(b->>'qty_unit',''),coalesce((b->>'weather_sensitive')::boolean,false),coalesce(b->'photos','[]'),coalesce(b->>'notes',''),$3::uuid,(b->>'to_zone_id')::uuid FROM (SELECT $2::jsonb b) x RETURNING `+projection, r.RanchID, p.JSON(r.Body), r.Identity.UserID)
}
func (s *Service) visible(r *p.Request) (map[string]any, error) {
	q := `SELECT ` + projection + ` FROM farm_tasks t WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL` + taskScope(r)
	return p.One(r.Context(), r.DB, q, r.RanchID, r.C.Param("taskId"))
}
func (s *Service) patch(r *p.Request) (any, error) {
	current, err := s.visible(r)
	if err != nil {
		return nil, err
	}
	if err := s.validatePatchRefs(r, current); err != nil {
		return nil, err
	}
	out, err := p.One(r.Context(), r.DB, `UPDATE farm_tasks t SET to_zone_id=CASE WHEN b?'to_zone_id' THEN (b->>'to_zone_id')::uuid ELSE to_zone_id END,title=coalesce(b->>'title',title),task_category=coalesce(b->>'task_category',task_category),activity_code=coalesce(b->>'activity_code',activity_code),enterprise_id=CASE WHEN b?'enterprise_id' THEN (b->>'enterprise_id')::uuid ELSE enterprise_id END,target_type=coalesce(b->>'target_type',target_type),target_id=CASE WHEN b->>'target_type'='NONE' THEN NULL WHEN b?'target_id' THEN (b->>'target_id')::uuid ELSE target_id END,assignee_user_id=CASE WHEN b?'assignee_user_id' THEN (b->>'assignee_user_id')::uuid ELSE assignee_user_id END,planned_date=CASE WHEN b?'planned_date' THEN (b->>'planned_date')::date ELSE planned_date END,planned_qty=CASE WHEN b?'planned_qty' THEN (b->>'planned_qty')::numeric ELSE planned_qty END,qty_unit=coalesce(b->>'qty_unit',qty_unit),weather_sensitive=coalesce((b->>'weather_sensitive')::boolean,weather_sensitive),photos=coalesce(b->'photos',photos),notes=coalesce(b->>'notes',notes),version=version+1,updated_at=clock_timestamp() FROM (SELECT $4::jsonb b)x WHERE t.ranch_id=$1 AND t.id=$2 AND t.version=$3 AND t.deleted_at IS NULL RETURNING `+projection, r.RanchID, r.C.Param("taskId"), p.I(r.Body, "version"), p.JSON(r.Body))
	if err == pgx.ErrNoRows {
		return nil, p.Conflict("VERSION_CONFLICT")
	}
	return out, err
}

func (s *Service) taskForWrite(r *p.Request, id string) (string, error) {
	var assignee *string
	var status string
	err := r.DB.QueryRow(r.Context(), "SELECT assignee_user_id::text,status FROM farm_tasks WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL FOR UPDATE", r.RanchID, id).Scan(&assignee, &status)
	if err != nil {
		return "", err
	}
	if r.Perms.Task.Scope == "assigned_only" && (assignee == nil || *assignee != r.Identity.UserID) {
		return "", p.NotFound()
	}
	var active bool
	err = r.DB.QueryRow(r.Context(), "SELECT EXISTS(SELECT 1 FROM ranch_members WHERE ranch_id=$1 AND user_id=$2 AND status='active')", r.RanchID, r.Identity.UserID).Scan(&active)
	if err != nil {
		return "", err
	}
	if !active {
		return "", p.Forbidden()
	}
	return status, nil
}
func (s *Service) saveCosts(r *p.Request, id string, raw any) error {
	if raw == nil {
		return nil
	}
	items, ok := raw.([]any)
	if !ok {
		return p.Validation()
	}
	if _, err := r.DB.Exec(r.Context(), "DELETE FROM task_cost_items WHERE ranch_id=$1 AND task_id=$2 AND synced_tx_id IS NULL", r.RanchID, id); err != nil {
		return err
	}
	for _, v := range items {
		item, ok := v.(map[string]any)
		if !ok {
			return p.Validation()
		}
		name := p.S(item, "item_name")
		if strings.TrimSpace(name) == "" {
			return p.Validation()
		}
		_, err := r.DB.Exec(r.Context(), `INSERT INTO task_cost_items(ranch_id,task_id,item_name,quantity,unit,unit_cost,total_cost,account_id) VALUES($1,$2,$3,$4::numeric,$5,$6::numeric,$7::numeric,NULLIF($8,'')::uuid)`, r.RanchID, id, name, fmt.Sprint(item["quantity"]), p.S(item, "unit"), fmt.Sprint(item["unit_cost"]), fmt.Sprint(item["total_cost"]), p.S(item, "account_id"))
		if err != nil {
			return err
		}
	}
	return nil
}

func (s *Service) cancel(r *p.Request) (any, error) {
	id := r.C.Param("taskId")
	status, err := s.taskForWrite(r, id)
	if err != nil {
		return nil, err
	}
	switch status {
	case "TODO", "IN_PROGRESS":
		return p.One(r.Context(), r.DB, `UPDATE farm_tasks t
			SET status='CANCELLED',version=version+1,updated_at=clock_timestamp()
			WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL RETURNING `+projection, r.RanchID, id)
	case "DONE":
		return nil, p.Conflict("TASK_ALREADY_DONE")
	default:
		return nil, p.Conflict("TASK_CANCELLED")
	}
}

func (s *Service) complete(r *p.Request) (any, error) {
	id := r.C.Param("taskId")
	status, err := s.taskForWrite(r, id)
	if err != nil {
		return nil, err
	}
	if status == "DONE" {
		return s.visible(r)
	}
	if status == "CANCELLED" {
		return nil, p.Conflict("TASK_CANCELLED")
	}
	if err := s.saveProgress(r, id, "DONE", r.Body); err != nil {
		return nil, err
	}
	return s.visible(r)
}

// 调用方已锁定任务并检查状态。完工、记账与流水回写共用同一事务或批次保存点。
func (s *Service) saveProgress(r *p.Request, id, status string, body map[string]any) error {
	if err := s.saveCosts(r, id, body["cost_items"]); err != nil {
		return err
	}
	applications, _ := body["inventory_applications"].([]any)
	if len(applications) > 0 && status != "DONE" {
		return p.Validation()
	}
	var targetType, targetID, dest string
	err := r.DB.QueryRow(r.Context(), `UPDATE farm_tasks SET
		status=coalesce(nullif($3,''),status),
		completed_at=CASE WHEN $3='DONE' THEN clock_timestamp() ELSE completed_at END,
		actual_qty=CASE WHEN to_zone_id IS NOT NULL AND camera_source_ref_id IS NOT NULL THEN actual_qty
			ELSE coalesce(($4::jsonb->>'actual_qty')::numeric,actual_qty) END,
		photos=coalesce($4::jsonb->'photos',photos),
		version=version+1,updated_at=clock_timestamp()
		WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL
		RETURNING target_type,coalesce(target_id::text,''),coalesce(to_zone_id::text,'')`, r.RanchID, id, status, p.JSON(body)).Scan(&targetType, &targetID, &dest)
	if err != nil || status != "DONE" {
		return err
	}
	if targetType == "FLOCK" && dest != "" {
		if err := postTransfer(r, id, targetID, dest, p.S(body, "notes")); err != nil {
			return err
		}
	}
	if len(applications) > 0 {
		if err := inventory.ApplyForTask(r, id, targetType, targetID, applications); err != nil {
			return err
		}
	}
	return syncCostTransactions(r, id)
}

// 任务行已由 taskForWrite 锁定。先查已关联的异动，再以畜群行锁下的实际存栏为基数。
func postTransfer(r *p.Request, id, flock, dest, notes string) error {
	ctx := r.Context()
	var posted bool
	if err := r.DB.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM livestock_movements
	WHERE ranch_id=$1 AND target_task_id=$2 AND event_type='TRANSFER')`, r.RanchID, id).Scan(&posted); err != nil || posted {
		return err
	}
	if err := p.Ref(r, "zones", dest); err != nil {
		return err
	}
	var base, actual *int64
	var active bool
	var from *string
	if err := r.DB.QueryRow(ctx, `SELECT f.quantity,f.status='active',f.zone_id::text,round(t.actual_qty)::bigint
	FROM flocks f JOIN farm_tasks t ON t.ranch_id=f.ranch_id AND t.target_id=f.id
	WHERE f.ranch_id=$1 AND f.id=$2 AND t.id=$3 FOR UPDATE OF f`, r.RanchID, flock, id).Scan(&base, &active, &from, &actual); err != nil {
		return err
	}
	if !active {
		return p.Conflict("FLOCK_INACTIVE")
	}
	delta, err := transferDelta(base, actual)
	if err != nil {
		return err
	}
	_, err = r.DB.Exec(ctx, `INSERT INTO livestock_movements(ranch_id,target_task_id,flock_id,event_type,event_date,
	from_zone_id,to_zone_id,headcount_delta,source_ref_type,source_ref_id,source_ref_key,notes,created_by)
	SELECT ranch_id,id,target_id,'TRANSFER',
		(completed_at AT TIME ZONE (SELECT time_zone FROM ranches WHERE id=$1))::date,$3,to_zone_id,$4,
	CASE WHEN camera_source_ref_id IS NULL THEN 'FARM_TASK' ELSE 'CAMERA_SESSION' END,
	coalesce(camera_source_ref_id,id),camera_source_ref_key,coalesce(nullif($5,''),notes),$6
	FROM farm_tasks WHERE ranch_id=$1 AND id=$2`, r.RanchID, id, from, delta, notes, r.Identity.UserID)
	if err != nil {
		return err
	}
	_, err = r.DB.Exec(ctx, `UPDATE flocks SET zone_id=$3,quantity=quantity+$4,version=version+1
	WHERE ranch_id=$1 AND id=$2`, r.RanchID, flock, dest, delta)
	return err
}

func transferDelta(base, actual *int64) (int64, error) {
	if base == nil {
		return 0, p.Conflict("HEADCOUNT_UNINITIALIZED")
	}
	if actual == nil {
		return 0, nil
	}
	delta := *actual - *base
	if *actual < 0 || delta > math.MaxInt32 || delta < math.MinInt32 {
		return 0, p.Validation()
	}
	return delta, nil
}

func syncCostTransactions(r *p.Request, id string) error {
	_, err := r.DB.Exec(r.Context(), `INSERT INTO finance_transactions(ranch_id,tx_date,enterprise_id,account_id,direction,amount,is_cash,status,source_type,source_id,description,created_by,tax_code,gst_amount)
	 SELECT c.ranch_id,coalesce(t.completed_at::date,current_date),t.enterprise_id,c.account_id,'OUT',c.total_cost,true,'PENDING_REVIEW','FARM_TASK',c.id,c.item_name,$3::uuid,
		coalesce(a.default_tax_code,'BAS_EXCLUDED'),CASE WHEN a.default_tax_code='GST_10' THEN round(c.total_cost/11,2) ELSE 0 END
		FROM task_cost_items c JOIN farm_tasks t ON t.ranch_id=c.ranch_id AND t.id=c.task_id
		LEFT JOIN finance_accounts a ON a.ranch_id=c.ranch_id AND a.id=c.account_id
		WHERE c.ranch_id=$1 AND c.task_id=$2 AND c.synced_tx_id IS NULL ON CONFLICT(ranch_id,source_type,source_id) WHERE source_id IS NOT NULL AND deleted_at IS NULL DO NOTHING`, r.RanchID, id, r.Identity.UserID)
	if err != nil {
		return err
	}
	_, err = r.DB.Exec(r.Context(), `UPDATE task_cost_items c SET synced_tx_id=x.id FROM finance_transactions x
		WHERE x.ranch_id=c.ranch_id AND x.source_type='FARM_TASK' AND x.source_id=c.id AND x.deleted_at IS NULL
		AND c.ranch_id=$1 AND c.task_id=$2 AND c.synced_tx_id IS NULL`, r.RanchID, id)
	return err
}

func (s *Service) syncBatch(r *p.Request) (any, error) {
	items, ok := r.Body["items"].([]any)
	if !ok {
		return nil, p.Validation()
	}
	results := make([]gin.H, 0, len(items))
	for i, v := range items {
		item, ok := v.(map[string]any)
		id := p.S(item, "id")
		if !ok || id == "" {
			results = append(results, gin.H{"index": i, "error": "VALIDATION_FAILED"})
			continue
		}
		sp := fmt.Sprintf("task_item_%d", i)
		if _, err := r.DB.Exec(r.Context(), "SAVEPOINT "+sp); err != nil {
			return nil, err
		}
		fail := func(code string) {
			_, _ = r.DB.Exec(r.Context(), "ROLLBACK TO SAVEPOINT "+sp)
			_, _ = r.DB.Exec(r.Context(), "RELEASE SAVEPOINT "+sp)
			results = append(results, gin.H{"index": i, "id": id, "error": code})
		}
		status, err := s.taskForWrite(r, id)
		if err != nil {
			fail("FORBIDDEN")
			continue
		}
		next := p.S(item, "status")
		if next == "CANCELLED" {
			fail("FORBIDDEN")
			continue
		}
		if status == "CANCELLED" || (status == "DONE" && next != "DONE") {
			fail("TASK_STATE_CONFLICT")
			continue
		}
		if status != "DONE" {
			if err := s.saveProgress(r, id, next, item); err != nil {
				var failure *apierror.Error
				if errors.As(err, &failure) {
					fail(failure.Code)
				} else if errors.Is(err, pgx.ErrNoRows) {
					fail("NOT_FOUND")
				} else {
					fail("VALIDATION_FAILED")
				}
				continue
			}
		}
		out, err := s.visibleTask(r, id)
		if err != nil {
			fail("NOT_FOUND")
			continue
		}
		_, _ = r.DB.Exec(r.Context(), "RELEASE SAVEPOINT "+sp)
		results = append(results, gin.H{"index": i, "id": id, "task": out})
	}
	return gin.H{"results": results}, nil
}
func (s *Service) visibleTask(r *p.Request, id string) (map[string]any, error) {
	return p.One(r.Context(), r.DB, "SELECT "+projection+" FROM farm_tasks t WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL", r.RanchID, id)
}
