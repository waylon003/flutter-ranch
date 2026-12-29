package platform

import (
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"math/big"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
	"moxton-ranch/backend/internal/apierror"
	"moxton-ranch/backend/internal/contract"
)

type DB interface {
	Exec(context.Context, string, ...any) (pgconn.CommandTag, error)
	Query(context.Context, string, ...any) (pgx.Rows, error)
	QueryRow(context.Context, string, ...any) pgx.Row
}
type Identity struct{ UserID, SessionID string }
type App struct {
	DB         *pgxpool.Pool
	Contract   *contract.Validator
	SigningKey []byte
	Storage    ObjectStorage
	Now        func() time.Time
}
type Request struct {
	C             *gin.Context
	App           *App
	DB            DB
	Identity      Identity
	Body          map[string]any
	RanchID, Role string
	Perms         ModulePerms
	CommitOnError bool
	RawResponse   bool
}

func (r *Request) Context() context.Context { return r.C.Request.Context() }

// CSVFile 仅在事务提交成功后写入响应，避免导出标记回滚时客户端已收到文件。
type CSVFile struct {
	Name, BatchID string
	Data          []byte
}

type Endpoint func(*Request) (any, error)

var Read = []string{"owner", "admin", "operator", "viewer"}
var Maintain = []string{"owner", "admin"}
var Import = []string{"owner", "admin", "operator"}
var Owner = []string{"owner"}

func (a *App) Handle(operation string, status int, roles []string, fn Endpoint) gin.HandlerFunc {
	return a.handle(operation, status, roles, nil, nil, fn)
}

// HandlePerm applies effective module permissions inside the same transaction and
// ranch-scope checks as legacy App.Handle routes.
func (a *App) HandlePerm(operation string, status int, req PermReq, fn Endpoint) gin.HandlerFunc {
	return a.handle(operation, status, nil, nil, &req, fn)
}

// HandleAdmin 与牧场接口共用事务和校验。管理员必须提供独立的鉴权逻辑，不能复用 ranch_members。
func (a *App) HandleAdmin(operation string, status int, authorize func(*Request) error, fn Endpoint) gin.HandlerFunc {
	if authorize == nil {
		panic("missing admin authorization")
	}
	return a.handle(operation, status, nil, authorize, nil, fn)
}
func (a *App) handle(operation string, status int, roles []string, authorize func(*Request) error, permission *PermReq, fn Endpoint) gin.HandlerFunc {
	return func(c *gin.Context) {
		responseStatus := status
		r := &Request{C: c, App: a, DB: a.DB}
		if id, ok := c.Get("identity"); ok {
			r.Identity = id.(Identity)
		}
		for i, param := range c.Params {
			if authorize != nil && (param.Key == "deviceSn" || param.Key == "version") {
				schema := "BindingSN"
				if param.Key == "version" {
					schema = "LegalVersion"
				}
				if a.Contract.Validate(schema, param.Value) != nil {
					Fail(c, Validation())
					return
				}
				continue
			}
			if param.Key != "photoIndex" && !ValidUUID(param.Value) {
				Fail(c, Validation())
				return
			}
			if param.Key != "photoIndex" {
				c.Params[i].Value = strings.ToLower(param.Value)
			}
		}
		r.RanchID = c.Param("ranchId")
		if permission != nil && r.RanchID == "" {
			Fail(c, Validation())
			return
		}
		if a.DB == nil {
			Fail(c, apierror.New(503, "SERVICE_UNAVAILABLE", "服务尚未配置。"))
			return
		}
		var tx pgx.Tx
		if operation != "ingestWoolRecords" {
			var err error
			tx, err = a.DB.Begin(r.Context())
			if err != nil {
				Fail(c, err)
				return
			}
			defer func() { _ = tx.Rollback(r.Context()) }()
			r.DB = tx
		}
		if authorize != nil {
			if err := authorize(r); err != nil {
				Fail(c, err)
				return
			}
		} else if r.RanchID != "" {
			if tx != nil {
				if err := LockRanch(r.Context(), tx, r.RanchID); err != nil {
					Fail(c, err)
					return
				}
			}
			role, perms, err := loadMemberAccess(r.Context(), r.DB, r.Identity.UserID, r.RanchID)
			if err != nil {
				Fail(c, err)
				return
			}
			r.Role = role
			r.Perms = perms
			if err := pathResources(r); err != nil {
				Fail(c, err)
				return
			}
			if permission != nil {
				if !r.Perms.Allows(*permission) {
					Fail(c, Forbidden())
					return
				}
			} else {
				permitted := false
				for _, allowed := range roles {
					if allowed == role {
						permitted = true
						break
					}
				}
				if !permitted {
					Fail(c, Forbidden())
					return
				}
			}
		}
		if operation != "" {
			b, err := contract.Decode(http.MaxBytesReader(c.Writer, c.Request.Body, 8<<20))
			if err != nil {
				Fail(c, Validation())
				return
			}
			r.Body = b
			if operation != "ingestWoolRecords" {
				if err := a.Contract.Validate(operation, b); err != nil {
					Fail(c, Validation())
					return
				}
				for _, key := range []string{"version", "quantity", "headcount_delta", "source_batch_id", "photo_index", "byte_size"} {
					if raw, ok := b[key].(json.Number); ok {
						n, valid := new(big.Rat).SetString(raw.String())
						if !valid || !n.IsInt() || !n.Num().IsInt64() {
							Fail(c, Validation())
							return
						}
					}
				}
			}
			NormalizeReferences(b)
		}
		data, err := fn(r)
		if err != nil {
			if tx != nil && r.CommitOnError {
				if commitErr := tx.Commit(r.Context()); commitErr != nil {
					Fail(c, commitErr)
					return
				}
			}
			Fail(c, err)
			return
		}
		if tx != nil {
			if err = tx.Commit(r.Context()); err != nil {
				Fail(c, err)
				return
			}
		}
		if changed, ok := c.Get("response_status"); ok {
			responseStatus = changed.(int)
		}
		if r.RawResponse {
			return
		} else if file, ok := data.(CSVFile); ok {
			c.Header("Content-Disposition", `attachment; filename="`+file.Name+`"`)
			c.Header("X-Export-Batch-Id", file.BatchID)
			c.Header("Cache-Control", "no-store")
			c.Data(responseStatus, "text/csv; charset=utf-8", file.Data)
		} else if responseStatus == 204 {
			c.Status(responseStatus)
		} else {
			c.JSON(responseStatus, data)
		}
	}
}
func NormalizeReferences(b map[string]any) {
	for _, k := range []string{
		"active_ranch_id", "device_id", "cloud_batch_id", "zone_id", "from_zone_id", "to_zone_id", "flock_id", "enterprise_id",
		"asset_id", "task_id", "assignee_user_id", "target_id", "client_uuid", "source_ref_id", "challenge_id", "client_id",
	} {
		if v, ok := b[k].(string); ok && ValidUUID(v) {
			b[k] = strings.ToLower(v)
		}
	}
}
func pathResources(r *Request) error {
	for key, table := range map[string]string{
		"zoneId": "zones", "flockId": "flocks", "deviceId": "devices", "batchId": "wool_batches",
		"sheepId": "sheep", "memberId": "ranch_members", "recordId": "wool_records",
		"enterpriseId": "enterprises", "assetId": "fixed_assets", "taskId": "farm_tasks",
		"accountId": "finance_accounts", "planId": "budget_plans", "txId": "finance_transactions", "exportBatchId": "finance_export_batches",
	} {
		if value := r.C.Param(key); value != "" {
			column := "id"
			if key == "recordId" {
				column = "record_id"
			}
			where := "ranch_id=$1 AND " + column + "=$2"
			if key == "assetId" || key == "zoneId" {
				where += " AND deleted_at IS NULL"
			}
			var found bool
			if err := r.DB.QueryRow(r.Context(), "SELECT EXISTS(SELECT 1 FROM "+table+" WHERE "+where+")", r.RanchID, value).Scan(&found); err != nil {
				return err
			}
			if !found {
				return NotFound()
			}
		}
	}
	return nil
}
func LockRanch(ctx context.Context, db DB, ranch string) error {
	_, err := db.Exec(ctx, "SELECT pg_advisory_xact_lock(hashtextextended($1,0))", "ranch:"+ranch)
	return err
}
func Require(ctx context.Context, db DB, user, ranch string, roles []string) (string, error) {
	role, _, err := loadMemberAccess(ctx, db, user, ranch)
	if err != nil {
		return "", err
	}
	for _, v := range roles {
		if role == v {
			return role, nil
		}
	}
	return "", Forbidden()
}

func loadMemberAccess(ctx context.Context, db DB, user, ranch string) (string, ModulePerms, error) {
	var role string
	var rawPerms []byte
	err := db.QueryRow(ctx, "SELECT role, module_perms FROM ranch_members WHERE ranch_id=$1 AND user_id=$2 AND status='active'", ranch, user).Scan(&role, &rawPerms)
	if err != nil {
		return "", ModulePerms{}, err
	}
	perms, err := ResolvePerms(role, rawPerms)
	if err != nil {
		return "", ModulePerms{}, apierror.New(http.StatusInternalServerError, "PERMISSIONS_INVALID", "成员权限数据无效。")
	}
	return role, perms, nil
}
func Fail(c *gin.Context, err error) {
	var e *apierror.Error
	if errors.As(err, &e) {
		apierror.Abort(c, e)
		return
	}
	if errors.Is(err, pgx.ErrNoRows) {
		apierror.Abort(c, NotFound())
		return
	}
	var pe *pgconn.PgError
	if errors.As(err, &pe) {
		switch pe.Code {
		case "23505":
			apierror.Abort(c, Conflict("CONFLICT"))
			return
		case "23503":
			apierror.Abort(c, Conflict("RESOURCE_IN_USE"))
			return
		case "23514", "22001", "22P02", "22007", "22008", "22003":
			apierror.Abort(c, Validation())
			return
		}
	}
	_ = c.Error(err)
	c.Abort()
}
func Validation() *apierror.Error {
	return apierror.New(400, "VALIDATION_FAILED", "请求字段不符合契约。")
}
func NotFound() *apierror.Error { return apierror.New(404, "NOT_FOUND", "资源不存在。") }
func Forbidden() *apierror.Error {
	return apierror.New(403, "FORBIDDEN", "当前角色无权执行此操作。")
}
func Unauthorized() *apierror.Error {
	return apierror.New(401, "UNAUTHORIZED", "登录凭据无效或已过期。")
}
func Conflict(code string) *apierror.Error {
	return apierror.New(409, code, "请求与现有状态冲突。")
}
func ValidUUID(v string) bool { _, err := uuid.Parse(v); return len(v) == 36 && err == nil }
func ID() string              { return uuid.NewString() }
func Secret() string {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return base64.RawURLEncoding.EncodeToString(b)
}
func Digest(s string) string              { v := sha256.Sum256([]byte(s)); return hex.EncodeToString(v[:]) }
func S(b map[string]any, k string) string { v, _ := b[k].(string); return v }
func I(b map[string]any, k string) int64 {
	v, ok := b[k].(json.Number)
	if !ok {
		return 0
	}
	n, ok := new(big.Rat).SetString(v.String())
	if !ok || !n.IsInt() || !n.Num().IsInt64() {
		return 0
	}
	return n.Num().Int64()
}
func JSON(v any) []byte {
	b, err := json.Marshal(v)
	if err != nil {
		panic(err)
	}
	return b
}
func Ref(r *Request, table string, id any) error {
	if id == nil {
		return nil
	}
	v, ok := id.(string)
	if !ok || !ValidUUID(v) {
		return Validation()
	}
	// table 只由服务端调用点提供。
	var found bool
	where := "ranch_id=$1 AND id=$2"
	if table == "zones" {
		where += " AND deleted_at IS NULL"
	}
	err := r.DB.QueryRow(r.Context(), "SELECT EXISTS(SELECT 1 FROM "+table+" WHERE "+where+")", r.RanchID, v).Scan(&found)
	if err != nil {
		return err
	}
	if !found {
		return NotFound()
	}
	return nil
}
func One(ctx context.Context, db DB, sql string, args ...any) (map[string]any, error) {
	var b []byte
	if err := db.QueryRow(ctx, sql, args...).Scan(&b); err != nil {
		return nil, err
	}
	var v map[string]any
	d := json.NewDecoder(strings.NewReader(string(b)))
	d.UseNumber()
	err := d.Decode(&v)
	return v, err
}
func Many(ctx context.Context, db DB, sql string, args ...any) ([]map[string]any, error) {
	rows, err := db.Query(ctx, sql, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []map[string]any{}
	for rows.Next() {
		var b []byte
		if err := rows.Scan(&b); err != nil {
			return nil, err
		}
		var v map[string]any
		d := json.NewDecoder(strings.NewReader(string(b)))
		d.UseNumber()
		if err := d.Decode(&v); err != nil {
			return nil, err
		}
		out = append(out, v)
	}
	return out, rows.Err()
}
func (a *App) Sign(value any) string {
	payload := base64.RawURLEncoding.EncodeToString(JSON(value))
	h := hmac.New(sha256.New, a.SigningKey)
	_, _ = h.Write([]byte(payload))
	return payload + "." + base64.RawURLEncoding.EncodeToString(h.Sum(nil))
}
func (a *App) Verify(token string, dest any) error {
	parts := strings.Split(token, ".")
	if len(parts) != 2 || len(token) > 8192 {
		return Validation()
	}
	h := hmac.New(sha256.New, a.SigningKey)
	_, _ = h.Write([]byte(parts[0]))
	sig, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil || !hmac.Equal(sig, h.Sum(nil)) {
		return Validation()
	}
	raw, err := base64.RawURLEncoding.DecodeString(parts[0])
	if err != nil {
		return Validation()
	}
	if json.Unmarshal(raw, dest) != nil {
		return Validation()
	}
	return nil
}

type Cursor struct {
	Ranch, Query, LastID string
	Snapshot, LastTime   time.Time
}

func Page(r *Request) (int, Cursor, error) {
	limit := 50
	if s, ok := r.C.GetQuery("limit"); ok {
		v, err := strconv.Atoi(s)
		if err != nil || v < 1 || v > 100 {
			return 0, Cursor{}, Validation()
		}
		limit = v
	}
	values := r.C.Request.URL.Query()
	values.Del("cursor")
	values.Del("limit")
	q := Digest(r.C.FullPath() + "?" + values.Encode())
	var snapshot time.Time
	if err := r.DB.QueryRow(r.Context(), "SELECT clock_timestamp()").Scan(&snapshot); err != nil {
		return 0, Cursor{}, err
	}
	cur := Cursor{Ranch: r.RanchID, Query: q, Snapshot: snapshot.UTC()}
	if s, ok := r.C.GetQuery("cursor"); ok {
		if err := r.App.Verify(s, &cur); err != nil || cur.Ranch != r.RanchID || cur.Query != q || !ValidUUID(cur.LastID) || cur.Snapshot.IsZero() || cur.Snapshot.After(snapshot.Add(time.Minute)) {
			return 0, Cursor{}, Validation()
		}
	}
	return limit, cur, nil
}
func PageResponse(r *Request, items []map[string]any, limit int, cur Cursor, idField, timeField string) gin.H {
	var next any
	if len(items) > limit {
		items = items[:limit]
		last := items[len(items)-1]
		cur.LastID = S(last, idField)
		if timeField != "" {
			cur.LastTime, _ = time.Parse(time.RFC3339Nano, S(last, timeField))
		}
		next = r.App.Sign(cur)
	}
	return gin.H{"items": items, "next_cursor": next}
}
func QueryRef(r *Request, key, table string) error {
	if s, ok := r.C.GetQuery(key); ok {
		return Ref(r, table, s)
	}
	return nil
}
func VersionFailure(ctx context.Context, db DB, table, ranch, id string) error {
	var exists bool
	if err := db.QueryRow(ctx, "SELECT EXISTS(SELECT 1 FROM "+table+" WHERE ranch_id=$1 AND id=$2)", ranch, id).Scan(&exists); err != nil {
		return err
	}
	if !exists {
		return NotFound()
	}
	return Conflict("VERSION_CONFLICT")
}
func Status(r *Request, status int) { r.C.Set("response_status", status) }

// CountedPage 将窗口计数提到分页响应顶层。
func CountedPage(r *Request, out []map[string]any, limit int, cur Cursor, idField, timeField string) gin.H {
	var total int64
	for _, row := range out {
		total = I(row, "total")
		delete(row, "total")
	}
	result := PageResponse(r, out, limit, cur, idField, timeField)
	result["total"] = total
	return result
}
