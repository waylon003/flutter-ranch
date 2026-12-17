// Package admin 提供与牧场成员体系隔离的平台运营接口。
package admin

import (
	"moxton-ranch/backend/internal/auth_system"
	"regexp"
	"slices"
	"strconv"
	"strings"

	"github.com/gin-gonic/gin"
	"moxton-ranch/backend/internal/contract"
	"moxton-ranch/backend/internal/device_camera"
	"moxton-ranch/backend/internal/device_wool"
	p "moxton-ranch/backend/internal/platform"
)

type service struct {
	sender  auth_system.CodeSender
	state   *p.ExpiringState
	uploads *p.UploadService
}

type operation struct {
	handle p.Endpoint
	// 写操作与签发链接的资源类型和路径参数。创建资源时取返回值的 id。
	target, param string
}

var pathParam = regexp.MustCompile(`\{(\w+)\}`)

// 路径、权限矩阵与请求体校验均来自内置 OpenAPI；缺少实现或鉴权声明时启动失败。
func Register(router *gin.Engine, app *p.App, state *p.ExpiringState, uploads *p.UploadService, sender auth_system.CodeSender) {
	s := &service{sender: sender, state: state, uploads: uploads}
	operations := map[string]operation{
		"adminLogin":              {s.login, "session", ""},
		"adminMfaEmail":           {s.email, "session", ""},
		"adminMfaVerify":          {s.verify, "session", ""},
		"adminRefresh":            {refresh, "session", ""},
		"adminLogout":             {logout, "session", ""},
		"adminMe":                 {handle: me},
		"listAdmins":              {handle: listAdmins},
		"createAdmin":             {createAdmin, "admin", ""},
		"updateAdmin":             {updateAdmin, "admin", "adminId"},
		"listAuditLogs":           {handle: listAuditLogs},
		"listRegistry":            {handle: listRegistry},
		"importRegistry":          {importRegistry, "registry", ""},
		"updateRegistry":          {updateRegistry, "registry", "deviceSn"},
		"unbindDevice":            {unbind, "device", "deviceId"},
		"listCustomers":           {handle: listCustomers},
		"getCustomer":             {handle: getCustomer},
		"maintainCustomer":        {maintainCustomer, "user", "userId"},
		"inspectRanches":          {handle: inspectRanches},
		"inspectRanch":            {handle: inspectRanch},
		"inspectWool":             {handle: device_wool.Records},
		"adminWoolDownload":       {uploads.DownloadWool, "wool_photo", "recordId"},
		"inspectCamera":           {handle: device_camera.List},
		"adminVideoDownload":      {device_camera.Download, "camera_video", "videoId"},
		"listFeedback":            {handle: listFeedback},
		"getFeedback":             {handle: getFeedback},
		"adminAttachmentDownload": {downloadAttachment, "feedback_attachment", "uploadId"},
		"updateFeedback":          {updateFeedback, "feedback", "feedbackId"},
		"listReleases":            {handle: listReleases},
		"signApk":                 {uploads.SignAPK, "apk_upload", ""},
		"createRelease":           {s.createRelease, "release", ""},
		"activateRelease":         {activateRelease, "release", "releaseId"},
		"listLegal":               {handle: listLegal},
		"createLegal":             {createLegal, "legal", ""},
		"activateLegal":           {activateLegal, "legal", "version"},
	}
	for _, route := range app.Contract.Routes {
		if !strings.HasPrefix(route.Path, "/api/admin/v1/") {
			continue
		}
		op := operations[route.Operation]
		if op.handle == nil || (route.Method != "GET" && op.target == "") {
			panic("incomplete admin operation " + route.Operation)
		}
		if len(route.AdminRoles) == 0 && route.Operation != "adminLogin" && route.Operation != "adminRefresh" && route.Operation != "adminMfaVerify" && route.Operation != "adminMfaEmail" {
			panic("missing admin role policy")
		}
		var body string
		if route.HasBody {
			body = route.Operation
		}
		var status int
		for code := range route.Responses {
			if strings.HasPrefix(code, "2") {
				status, _ = strconv.Atoi(code)
			}
		}
		if status == 0 {
			panic("missing success response")
		}
		handler := app.HandleAdmin(body, status, authorize(route), func(r *p.Request) (any, error) {
			data, err := op.handle(r)
			if err == nil && op.target != "" {
				err = audit(r, route.Operation, op, data)
			}
			return data, err
		})
		router.Handle(route.Method, pathParam.ReplaceAllString(route.Path, ":$1"), handler)
		delete(operations, route.Operation)
	}
	if len(operations) != 0 {
		panic("undocumented admin operation")
	}
}

func authorize(route contract.Route) func(*p.Request) error {
	return func(r *p.Request) error {
		r.C.Header("Cache-Control", "no-store")
		if len(route.AdminRoles) == 0 {
			return nil
		}
		token, ok := strings.CutPrefix(r.C.GetHeader("Authorization"), "Bearer ")
		if !ok {
			return p.Unauthorized()
		}
		if err := authenticate(r, token, "access"); err != nil {
			return err
		}
		if !slices.Contains(route.AdminRoles, r.Role) {
			return p.Forbidden()
		}
		if r.RanchID != "" {
			var exists bool
			if err := r.DB.QueryRow(r.Context(), "SELECT EXISTS(SELECT 1 FROM ranches WHERE id=$1)", r.RanchID).Scan(&exists); err != nil {
				return err
			}
			if !exists {
				return p.NotFound()
			}
		}
		return nil
	}
}

func audit(r *p.Request, action string, op operation, data any) error {
	id := r.C.Param(op.param)
	payload := gin.H{}
	// 只收集必要的业务字段，避免写入密码、凭据、私有 URL 和附件内容。
	for _, k := range []string{"role", "status", "lifecycle_status", "reason", "version", "revoke_sessions"} {
		if v, ok := r.Body[k]; ok {
			payload[k] = v
		}
	}
	for _, k := range []string{"ranchId", "deviceId", "sessionId", "photoIndex", "feedbackId"} {
		if v := r.C.Param(k); v != "" {
			payload[k] = v
		}
	}
	if op.target == "device" {
		if row, ok := data.(map[string]any); ok {
			payload["device_sn"] = row["device_sn"]
			payload["ranchId"] = row["ranch_id"]
		}
	}
	if op.target == "wool_photo" {
		payload["variant"] = r.C.Query("variant")
	}
	if id == "" {
		switch op.target {
		case "session":
			id = r.Identity.SessionID
		case "legal":
			id = p.S(r.Body, "version")
		case "registry":
			id = p.S(r.Body, "device_sn")
			if items, ok := r.Body["items"].([]any); ok {
				sns := []string{}
				for _, v := range items {
					sns = append(sns, p.S(v.(map[string]any), "device_sn"))
				}
				payload["device_sns"] = sns
			}
		case "apk_upload":
			id = p.S(data.(gin.H), "upload_id")
		default:
			if row, ok := data.(map[string]any); ok {
				id = p.S(row, "id")
			}
		}
	}
	_, err := r.DB.Exec(r.Context(), `INSERT INTO admin_audit_logs(admin_id,action,target_type,target_id,request_id,ip,payload)
 VALUES($1,$2,$3,NULLIF($4,''),$5,$6,$7::jsonb)`, r.Identity.UserID, action, op.target, id, r.C.Writer.Header().Get("X-Request-ID"), r.C.ClientIP(), p.JSON(payload))
	return err
}
