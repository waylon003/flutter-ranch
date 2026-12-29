package farm_calendar

import (
	"bytes"
	"encoding/csv"
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

type Service struct{ App *p.App }

func (s *Service) Register(g *gin.RouterGroup) {
	read := p.PermReq{AnyOf: []p.PermReq{{Module: "task", MinLevel: "read"}, {Module: "asset", MinLevel: "read"}}}
	g.GET("/ranches/:ranchId/notes", s.App.HandlePerm("", 200, read, s.listNotes))
	g.POST("/ranches/:ranchId/notes", s.App.HandlePerm("createFarmNote", 201, p.PermReq{AnyOf: []p.PermReq{{Module: "task", MinLevel: "operate"}, {Module: "asset", MinLevel: "operate"}}}, s.createNote))
	g.PATCH("/ranches/:ranchId/notes/:noteId", s.App.HandlePerm("patchFarmNote", 200, p.PermReq{AnyOf: []p.PermReq{{Module: "task", MinLevel: "operate"}, {Module: "asset", MinLevel: "operate"}}}, s.patchNote))
	g.DELETE("/ranches/:ranchId/notes/:noteId", s.App.HandlePerm("", 204, p.PermReq{AnyOf: []p.PermReq{{Module: "task", MinLevel: "operate"}, {Module: "asset", MinLevel: "operate"}}}, s.deleteNote))
	g.GET("/ranches/:ranchId/calendar", s.App.HandlePerm("", 200, read, s.calendar))
	g.GET("/ranches/:ranchId/reports/livestock-reconciliation", s.App.HandlePerm("", 200, p.PermReq{Module: "asset", MinLevel: "read"}, s.report))
}

const noteProjection = `to_jsonb(n)-'deleted_at'`

func (s *Service) listNotes(r *p.Request) (any, error) {
	return p.Many(r.Context(), r.DB, "SELECT "+noteProjection+" FROM farm_notes n WHERE ranch_id=$1 AND deleted_at IS NULL ORDER BY note_date,id", r.RanchID)
}
func (s *Service) validateUser(r *p.Request) error {
	if r.Body["related_user_id"] == nil {
		return nil
	}
	var ok bool
	err := r.DB.QueryRow(r.Context(), "SELECT EXISTS(SELECT 1 FROM ranch_members WHERE ranch_id=$1 AND user_id=$2 AND status='active')", r.RanchID, r.Body["related_user_id"]).Scan(&ok)
	if err != nil {
		return err
	}
	if !ok {
		return p.NotFound()
	}
	return nil
}
func (s *Service) createNote(r *p.Request) (any, error) {
	if err := s.validateUser(r); err != nil {
		return nil, err
	}
	return p.One(r.Context(), r.DB, "INSERT INTO farm_notes AS n(ranch_id,note_date,note_type,title,content,rainfall_mm,related_user_id,created_by) VALUES($1,$2::date,$3,$4,$5,$6,$7,$8) RETURNING "+noteProjection, r.RanchID, r.Body["note_date"], r.Body["note_type"], p.S(r.Body, "title"), p.S(r.Body, "content"), r.Body["rainfall_mm"], r.Body["related_user_id"], r.Identity.UserID)
}
func (s *Service) patchNote(r *p.Request) (any, error) {
	if err := s.validateUser(r); err != nil {
		return nil, err
	}
	return p.One(r.Context(), r.DB, "UPDATE farm_notes n SET note_date=coalesce($3::date,note_date),note_type=coalesce($4,note_type),title=coalesce($5,title),content=coalesce($6,content),rainfall_mm=CASE WHEN $7 THEN $8::numeric ELSE rainfall_mm END,related_user_id=CASE WHEN $9 THEN $10::uuid ELSE related_user_id END,updated_at=clock_timestamp() WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL RETURNING "+noteProjection, r.RanchID, r.C.Param("noteId"), r.Body["note_date"], r.Body["note_type"], r.Body["title"], r.Body["content"], has(r.Body, "rainfall_mm"), r.Body["rainfall_mm"], has(r.Body, "related_user_id"), r.Body["related_user_id"])
}
func (s *Service) deleteNote(r *p.Request) (any, error) {
	_, err := r.DB.Exec(r.Context(), "UPDATE farm_notes SET deleted_at=clock_timestamp(),updated_at=clock_timestamp() WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL", r.RanchID, r.C.Param("noteId"))
	return nil, err
}
func has(m map[string]any, k string) bool { _, ok := m[k]; return ok }
func optionalQuery(r *p.Request, key string) any {
	value, ok := r.C.GetQuery(key)
	if !ok || value == "" {
		return nil
	}
	return value
}
func dates(r *p.Request) (string, string, error) {
	a, b := r.C.Query("from"), r.C.Query("to")
	x, e := time.Parse("2006-01-02", a)
	if e != nil {
		return "", "", p.Validation()
	}
	y, e := time.Parse("2006-01-02", b)
	if e != nil || x.After(y) {
		return "", "", p.Validation()
	}
	return a, b, nil
}
func (s *Service) calendar(r *p.Request) (any, error) {
	a, b, e := dates(r)
	if e != nil {
		return nil, e
	}
	allowed := map[string]bool{"TASK": true, "MOVEMENT": true, "NOTE": true, "LEAVE": true, "RAINFALL": true}
	types := map[string]bool{}
	if raw := r.C.Query("types"); raw != "" {
		for _, value := range strings.Split(raw, ",") {
			value = strings.TrimSpace(strings.ToUpper(value))
			if !allowed[value] || types[value] {
				return nil, p.Validation()
			}
			types[value] = true
		}
	}
	filter := func(kind string) bool { return len(types) == 0 || types[kind] }
	if id := r.C.Query("user_id"); id != "" {
		var active bool
		if err := r.DB.QueryRow(r.Context(), `SELECT EXISTS(SELECT 1 FROM ranch_members WHERE ranch_id=$1 AND user_id=$2 AND status='active')`, r.RanchID, id).Scan(&active); err != nil {
			return nil, err
		}
		if !active {
			return nil, p.NotFound()
		}
	}
	userID := r.C.Query("user_id")
	events := []map[string]any{}
	if r.Perms.Task.Level != "none" && filter("TASK") {
		q := `SELECT jsonb_build_object('type','TASK','date',t.planned_date,'item',
			(to_jsonb(t)-'deleted_at') || jsonb_build_object(
				'assignee_name',u.display_name,'target_name',coalesce(z.name,f.name,a.name)))
			FROM farm_tasks t
			LEFT JOIN users u ON u.id=t.assignee_user_id
			LEFT JOIN zones z ON t.target_type='ZONE' AND z.ranch_id=t.ranch_id AND z.id=t.target_id
			LEFT JOIN flocks f ON t.target_type='FLOCK' AND f.ranch_id=t.ranch_id AND f.id=t.target_id
			LEFT JOIN fixed_assets a ON t.target_type='FIXED_ASSET' AND a.ranch_id=t.ranch_id AND a.id=t.target_id
			WHERE t.ranch_id=$1 AND t.deleted_at IS NULL AND t.planned_date BETWEEN $2::date AND $3::date`
		args := []any{r.RanchID, a, b}
		if r.Perms.Task.Scope == "assigned_only" {
			args = append(args, r.Identity.UserID)
			placeholder := len(args)
			q += fmt.Sprintf(" AND (t.assignee_user_id=$%d::uuid OR t.created_by=$%d::uuid)", placeholder, placeholder)
		}
		if userID != "" {
			args = append(args, userID)
			placeholder := len(args)
			q += fmt.Sprintf(" AND (t.assignee_user_id=$%d::uuid OR t.created_by=$%d::uuid)", placeholder, placeholder)
		}
		rows, err := p.Many(r.Context(), r.DB, q, args...)
		if err != nil {
			return nil, err
		}
		events = append(events, rows...)
	}
	if r.Perms.Asset.Level != "none" && filter("MOVEMENT") {
		q := `SELECT jsonb_build_object('type','MOVEMENT','date',m.event_date,'item',
			(to_jsonb(m)-'camera_device_id') || jsonb_build_object(
				'flock_name',f.name,'from_zone_name',src.name,'to_zone_name',dst.name,
				-- 整群转场的净变化通常为零。按业务日期和同日入账顺序还原转场后的存栏。
				'transfer_headcount',CASE WHEN m.event_type='TRANSFER' THEN f.quantity-coalesce((
					SELECT sum(later.headcount_delta) FROM livestock_movements later
					WHERE later.ranch_id=m.ranch_id AND later.flock_id=m.flock_id
					AND (later.event_date,later.created_at,later.id)>(m.event_date,m.created_at,m.id)
				),0) END))
			FROM livestock_movements m
			LEFT JOIN flocks f ON f.ranch_id=m.ranch_id AND f.id=m.flock_id
			LEFT JOIN zones src ON src.ranch_id=m.ranch_id AND src.id=m.from_zone_id
			LEFT JOIN zones dst ON dst.ranch_id=m.ranch_id AND dst.id=m.to_zone_id
			WHERE m.ranch_id=$1 AND m.event_date BETWEEN $2::date AND $3::date`
		args := []any{r.RanchID, a, b}
		rows, err := p.Many(r.Context(), r.DB, q, args...)
		if err != nil {
			return nil, err
		}
		events = append(events, rows...)
	}
	for _, kind := range []string{"NOTE", "LEAVE", "RAINFALL"} {
		if !filter(kind) {
			continue
		}
		q := `SELECT jsonb_build_object('type',n.note_type,'date',n.note_date,'item',
			(to_jsonb(n)-'deleted_at') || jsonb_build_object(
				'related_user_name',member.display_name,'created_by_name',creator.display_name))
			FROM farm_notes n
			LEFT JOIN users member ON member.id=n.related_user_id
			LEFT JOIN users creator ON creator.id=n.created_by
			WHERE n.ranch_id=$1 AND n.deleted_at IS NULL AND n.note_date BETWEEN $2::date AND $3::date`
		args := []any{r.RanchID, a, b}
		args = append(args, kind)
		q += fmt.Sprintf(" AND note_type=$%d", len(args))
		if userID != "" {
			args = append(args, userID)
			q += fmt.Sprintf(" AND related_user_id=$%d::uuid", len(args))
		}
		rows, err := p.Many(r.Context(), r.DB, q, args...)
		if err != nil {
			return nil, err
		}
		events = append(events, rows...)
	}
	return events, nil
}

type line struct {
	ID, Name                                                   string
	Opening, Births, Purchases, Sales, Deaths, Adjust, Closing int64
}

func (s *Service) report(r *p.Request) (any, error) {
	if format := r.C.Query("format"); format != "" && format != "json" && format != "csv" {
		return nil, p.Validation()
	}
	a, b, e := dates(r)
	if e != nil {
		return nil, e
	}
	rows, err := p.Many(r.Context(), r.DB, `WITH base AS (
	 SELECT f.id,f.name,coalesce(f.quantity,0) current_head,
	 coalesce(sum(m.headcount_delta) FILTER(WHERE m.event_date >= $2::date),0) after_open,
	 coalesce(sum(m.headcount_delta) FILTER(WHERE m.event_date > $3::date),0) after_close,
	 coalesce(sum(m.headcount_delta) FILTER(WHERE m.event_type='BIRTH' AND m.event_date BETWEEN $2::date AND $3::date),0) births,
	 coalesce(sum(m.headcount_delta) FILTER(WHERE m.event_type='PURCHASE' AND m.event_date BETWEEN $2::date AND $3::date),0) purchases,
	 coalesce(sum(m.headcount_delta) FILTER(WHERE m.event_type='TRANSFER' AND m.headcount_delta>0 AND m.event_date BETWEEN $2::date AND $3::date),0) transfers_in,
	 -coalesce(sum(m.headcount_delta) FILTER(WHERE m.event_type='SALE' AND m.event_date BETWEEN $2::date AND $3::date),0) sales,
	 -coalesce(sum(m.headcount_delta) FILTER(WHERE m.event_type='DEATH' AND m.event_date BETWEEN $2::date AND $3::date),0) deaths,
	 -coalesce(sum(m.headcount_delta) FILTER(WHERE m.event_type='TRANSFER' AND m.headcount_delta<0 AND m.event_date BETWEEN $2::date AND $3::date),0) transfers_out,
	 coalesce(sum(m.headcount_delta) FILTER(WHERE m.event_type IN ('COUNT_ADJUST','RECLASS') AND m.event_date BETWEEN $2::date AND $3::date),0) adjustments
	 FROM flocks f LEFT JOIN livestock_movements m ON m.ranch_id=f.ranch_id AND m.flock_id=f.id
	 WHERE f.ranch_id=$1 AND ($4::uuid IS NULL OR f.enterprise_id=$4) GROUP BY f.id
	), totals AS (SELECT *,current_head-after_open opening_head,current_head-after_close closing_head FROM base)
	SELECT jsonb_build_object('id',id,'name',name,'opening_head',opening_head,'births',births,'purchases',purchases,'transfers_in',transfers_in,'sales',sales,'deaths',deaths,'transfers_out',transfers_out,'adjustments',adjustments,'closing_head',closing_head,'check_difference',opening_head+births+purchases+transfers_in-sales-deaths-transfers_out+adjustments-closing_head) FROM totals ORDER BY id`, r.RanchID, a, b, optionalQuery(r, "enterprise_id"))
	if err != nil {
		return nil, err
	}
	if r.C.Query("format") == "csv" {
		var payload bytes.Buffer
		payload.Write([]byte{0xEF, 0xBB, 0xBF})
		w := csv.NewWriter(&payload)
		r.C.Header("Content-Type", "text/csv; charset=utf-8")
		r.C.Header("Content-Disposition", "attachment; filename=livestock-reconciliation.csv")
		r.C.Status(http.StatusOK)
		_ = w.Write([]string{"flock_id", "flock_name", "opening_head", "births", "purchases", "transfers_in", "sales", "deaths", "transfers_out", "adjustments", "closing_head", "check_difference"})
		for _, v := range rows {
			_ = w.Write([]string{fmt.Sprint(v["id"]), fmt.Sprint(v["name"]), fmt.Sprint(v["opening_head"]), fmt.Sprint(v["births"]), fmt.Sprint(v["purchases"]), fmt.Sprint(v["transfers_in"]), fmt.Sprint(v["sales"]), fmt.Sprint(v["deaths"]), fmt.Sprint(v["transfers_out"]), fmt.Sprint(v["adjustments"]), fmt.Sprint(v["closing_head"]), fmt.Sprint(v["check_difference"])})
		}
		total := map[string]int64{}
		for _, v := range rows {
			for _, k := range []string{"opening_head", "births", "purchases", "transfers_in", "sales", "deaths", "transfers_out", "adjustments", "closing_head", "check_difference"} {
				if n, ok := v[k].(json.Number); ok {
					var value int64
					_, _ = fmt.Sscan(n.String(), &value)
					total[k] += value
				}
			}
		}
		_ = w.Write([]string{"", "Total", fmt.Sprint(total["opening_head"]), fmt.Sprint(total["births"]), fmt.Sprint(total["purchases"]), fmt.Sprint(total["transfers_in"]), fmt.Sprint(total["sales"]), fmt.Sprint(total["deaths"]), fmt.Sprint(total["transfers_out"]), fmt.Sprint(total["adjustments"]), fmt.Sprint(total["closing_head"]), fmt.Sprint(total["check_difference"])})
		w.Flush()
		r.C.Writer.Write(payload.Bytes())
		r.RawResponse = true
		return nil, nil
	}
	return rows, nil
}
