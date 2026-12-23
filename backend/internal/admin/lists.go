package admin

import (
	"fmt"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

// 列名、表达式和排序全部由调用方固定。查询参数只作为 PostgreSQL 占位符传入。
type listing struct {
	value, from, order, search string
	filters                    []string
}

func pagination(r *p.Request) (int, int, error) {
	page, err := strconv.Atoi(r.C.DefaultQuery("page", "1"))
	if err != nil || page < 1 || page > 2147483647 {
		return 0, 0, p.Validation()
	}
	size, err := strconv.Atoi(r.C.DefaultQuery("page_size", "50"))
	if err != nil || size < 1 || size > 100 {
		return 0, 0, p.Validation()
	}
	return page, size, nil
}
func (l listing) page(r *p.Request) (gin.H, error) {
	page, size, err := pagination(r)
	if err != nil {
		return nil, err
	}
	var args []any
	var start time.Time
	var conditions []string
	if q, ok := r.C.GetQuery("q"); ok && l.search != "" {
		if q == "" || utf8.RuneCountInString(q) > 128 {
			return nil, p.Validation()
		}
		args = append(args, q)
		conditions = append(conditions, "strpos(lower("+l.search+"),lower($1))>0")
	}
	for _, filter := range l.filters {
		key, column, ok := strings.Cut(filter, ":")
		if !ok {
			column = key
		}
		if v, ok := r.C.GetQuery(key); ok {
			if v == "" || utf8.RuneCountInString(v) > 128 {
				return nil, p.Validation()
			}
			if key == "request_id" {
				// 请求编号由服务端生成，历史初始化记录使用 bootstrap。
				if utf8.RuneCountInString(v) > 64 {
					return nil, p.Validation()
				}
			} else if strings.HasSuffix(key, "_id") && key != "target_id" && !p.ValidUUID(v) {
				return nil, p.Validation()
			}
			if key == "bound" {
				if v != "true" && v != "false" {
					return nil, p.Validation()
				}
				args = append(args, v == "true")
				conditions = append(conditions, fmt.Sprintf("%s=$%d", column, len(args)))
				continue
			}
			if key == "from" || key == "to" {
				ts, err := time.Parse(time.RFC3339Nano, v)
				if err != nil {
					return nil, p.Validation()
				}
				op := ">="
				if key == "from" {
					start = ts
				} else {
					if !start.IsZero() && !ts.After(start) {
						return nil, p.Validation()
					}
					op = "<"
				}
				args = append(args, ts)
				conditions = append(conditions, fmt.Sprintf("%s%s$%d", column, op, len(args)))
				continue
			}
			shape := map[string]string{"role": "AdminRole", "lifecycle_status": "RegistryStatus", "product_type": "ProductType", "status": "FeedbackStatus", "category": "FeedbackCategory"}[key]
			if shape != "" && r.App.Contract.Validate(shape, v) != nil {
				return nil, p.Validation()
			}
			args = append(args, v)
			conditions = append(conditions, fmt.Sprintf("%s=$%d", column, len(args)))
		}
	}
	from := " FROM " + l.from
	if len(conditions) > 0 {
		from += " WHERE " + strings.Join(conditions, " AND ")
	}
	var total int64
	if err := r.DB.QueryRow(r.Context(), "SELECT count(*)"+from, args...).Scan(&total); err != nil {
		return nil, err
	}
	query := "SELECT " + l.value + from + " ORDER BY " + l.order + fmt.Sprintf(" LIMIT $%d OFFSET $%d", len(args)+1, len(args)+2)
	rows, err := p.Many(r.Context(), r.DB, query, append(args, size, int64(page-1)*int64(size))...)
	if err != nil {
		return nil, err
	}
	return gin.H{"items": rows, "page": page, "page_size": size, "total": total}, nil
}

func listAdmins(r *p.Request) (any, error) {
	out, err := (listing{publicAdmin, "admin_users a", "created_at DESC,id DESC", "concat_ws(' ',email,display_name)", []string{"role"}}).page(r)
	if err != nil {
		return nil, err
	}
	for _, item := range out["items"].([]map[string]any) {
		permissions(r, item)
	}
	return out, nil
}

func listAuditLogs(r *p.Request) (any, error) {
	return listing{
		value:   "to_jsonb(a)||jsonb_build_object('admin_display_name',u.display_name,'admin_email',u.email)",
		from:    "admin_audit_logs a LEFT JOIN admin_users u ON u.id=a.admin_id",
		order:   "a.created_at DESC,a.id DESC",
		filters: []string{"admin_id", "request_id:a.request_id", "action", "target_type", "target_id", "from:a.created_at", "to:a.created_at"},
	}.page(r)
}

func createAdmin(r *p.Request) (any, error) {
	hash, err := hashPassword(p.S(r.Body, "password"))
	if err != nil {
		return nil, err
	}
	var id string
	err = r.DB.QueryRow(r.Context(), `INSERT INTO admin_users(email,display_name,password_hash,role) VALUES(lower($1),$2,$3,$4) RETURNING id`, r.Body["email"], r.Body["display_name"], hash, r.Body["role"]).Scan(&id)
	if err != nil {
		return nil, err
	}
	return adminByID(r, id)
}

func updateAdmin(r *p.Request) (any, error) {
	var password any
	if v, ok := r.Body["password"]; ok {
		hash, err := hashPassword(v.(string))
		if err != nil {
			return nil, err
		}
		password = hash
	}
	if _, err := r.DB.Exec(r.Context(), "SELECT pg_advisory_xact_lock(1297043028,2)"); err != nil {
		return nil, err
	}
	id := r.C.Param("adminId")
	tag, err := r.DB.Exec(r.Context(), `UPDATE admin_users SET mfa_version=mfa_version+1,display_name=coalesce($2,display_name),role=coalesce($3,role),
 status=coalesce($4,status),password_hash=coalesce($5,password_hash),updated_at=now(),
 auth_sessions=CASE WHEN $5::text IS NOT NULL OR coalesce($3,role)<>role OR coalesce($4,status)<>status THEN '{}'::jsonb ELSE auth_sessions END WHERE id=$1`,
		id, r.Body["display_name"], r.Body["role"], r.Body["status"], password)
	if err != nil {
		return nil, err
	}
	if tag.RowsAffected() == 0 {
		return nil, p.NotFound()
	}
	var hasSuper bool
	if err := r.DB.QueryRow(r.Context(), "SELECT EXISTS(SELECT 1 FROM admin_users WHERE role='super_admin' AND status='active')").Scan(&hasSuper); err != nil {
		return nil, err
	}
	if !hasSuper {
		return nil, p.Conflict("LAST_SUPER_ADMIN")
	}
	return adminByID(r, id)
}
