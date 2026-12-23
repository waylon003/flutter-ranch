package farm_task

import (
	"context"
	"fmt"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"moxton-ranch/backend/internal/apierror"
	p "moxton-ranch/backend/internal/platform"
)

func (s *Service) registerPhotos(g *gin.RouterGroup, item string) {
	operate := p.PermReq{Module: "task", MinLevel: "operate"}
	read := p.PermReq{Module: "task", MinLevel: "read"}
	g.POST(item+"/photo-uploads", s.App.HandlePerm("signFarmTaskPhotoUpload", 201, operate, s.signPhoto))
	g.POST(item+"/photo-uploads/:uploadId/complete", s.App.HandlePerm("completeFarmTaskPhotoUpload", 200, operate, s.completePhoto))
	g.GET(item+"/photos/:photoId/download", s.App.HandlePerm("", 200, read, s.downloadPhoto))
}

type taskPhotoTicket struct {
	UserID, RanchID, TaskID, UploadID, ContentType, SHA256 string
	ByteSize                                               int64
	ExpiresAt                                              time.Time
}

func photoKey(task, id string) string {
	return "verified/tasks/" + task + "/" + id
}

// 每一步重新检查任务归属和当前指派。客户端可写 photos，不能直接用其中的字符串签发下载。
func photoAccess(r *p.Request, key string) (status string, attached bool, err error) {
	err = r.DB.QueryRow(r.Context(), "SELECT t.status,t.photos ? $3 FROM farm_tasks t WHERE t.ranch_id=$1 AND t.id=$2 AND t.deleted_at IS NULL"+taskScope(r), r.RanchID, r.C.Param("taskId"), key).Scan(&status, &attached)
	return
}

func (s *Service) signPhoto(r *p.Request) (any, error) {
	status, _, err := photoAccess(r, "")
	if err != nil {
		return nil, err
	}
	if status == "DONE" || status == "CANCELLED" {
		return nil, p.Conflict("TASK_STATE_CONFLICT")
	}
	if s.App.Storage == nil {
		return nil, apierror.New(503, "OBJECT_STORAGE_UNAVAILABLE", "对象存储未配置。")
	}
	// 类型、大小和 SHA-256 格式由 HandlePerm 按 OpenAPI 限制。相同照片重签时沿用同一个对象。
	t := taskPhotoTicket{
		UserID: r.Identity.UserID, RanchID: r.RanchID, TaskID: r.C.Param("taskId"),
		ContentType: p.S(r.Body, "content_type"), SHA256: p.S(r.Body, "sha256"),
		ByteSize: p.I(r.Body, "byte_size"), ExpiresAt: s.App.Now().Add(24 * time.Hour),
	}
	identity := fmt.Sprintf("task/%s/%s/%s/%s/%d/%s", t.RanchID, t.TaskID, t.UserID, t.ContentType, t.ByteSize, t.SHA256)
	t.UploadID = uuid.NewSHA1(uuid.NameSpaceOID, []byte(identity)).String()
	url, headers, err := s.App.Storage.PresignPut(r.Context(), "staging/"+t.UploadID, t.ContentType, t.ByteSize, t.SHA256, 15*time.Minute)
	if err != nil {
		return nil, err
	}
	return gin.H{"upload_id": t.UploadID, "upload_url": url, "method": "PUT", "headers": headers, "expires_at": s.App.Now().Add(15 * time.Minute).UTC(), "completion_token": s.App.Sign(t)}, nil
}

func (s *Service) completePhoto(r *p.Request) (any, error) {
	var t taskPhotoTicket
	if s.App.Verify(p.S(r.Body, "completion_token"), &t) != nil || t.UserID != r.Identity.UserID || t.RanchID != r.RanchID || t.TaskID != r.C.Param("taskId") || t.UploadID != r.C.Param("uploadId") || !t.ExpiresAt.After(s.App.Now()) {
		return nil, p.NotFound()
	}
	key := photoKey(t.TaskID, t.UploadID)
	status, attached, err := photoAccess(r, key)
	if err != nil {
		return nil, err
	}
	result := gin.H{"photo_id": t.UploadID, "object_key": key}
	if s.App.Storage == nil {
		return nil, apierror.New(503, "OBJECT_STORAGE_UNAVAILABLE", "对象存储未配置。")
	}
	ctx, cancel := context.WithTimeout(r.Context(), 90*time.Second)
	defer cancel()
	if attached {
		// 仅验证过的私有对象可作为幂等回执，防止伪造 photos 跳过校验。
		if body, _, err := s.App.Storage.Open(ctx, key); err == nil {
			_ = body.Close()
			return result, nil
		}
	}
	if status == "DONE" || status == "CANCELLED" {
		return nil, p.Conflict("TASK_STATE_CONFLICT")
	}
	if err := p.ValidateObject(ctx, s.App.Storage, "staging/"+t.UploadID, key, t.ContentType, t.ByteSize, t.SHA256); err != nil {
		return nil, err
	}
	if !attached {
		_, err = r.DB.Exec(ctx, "UPDATE farm_tasks SET photos=photos || jsonb_build_array($3::text),version=version+1,updated_at=clock_timestamp() WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL", t.RanchID, t.TaskID, key)
	}
	return result, err
}

func (s *Service) downloadPhoto(r *p.Request) (any, error) {
	key := photoKey(r.C.Param("taskId"), r.C.Param("photoId"))
	_, attached, err := photoAccess(r, key)
	if err != nil {
		return nil, err
	}
	if !attached {
		return nil, p.NotFound()
	}
	if s.App.Storage == nil {
		return nil, apierror.New(503, "OBJECT_STORAGE_UNAVAILABLE", "对象存储未配置。")
	}
	// photos 可通过原有任务接口写入。只为私有目录中实际存在的对象签名。
	body, _, err := s.App.Storage.Open(r.Context(), key)
	if err != nil {
		return nil, p.NotFound()
	}
	_ = body.Close()
	url, err := s.App.Storage.PresignGet(r.Context(), key, 5*time.Minute)
	if err != nil {
		return nil, err
	}
	return gin.H{"download_url": url, "expires_at": s.App.Now().Add(5 * time.Minute).UTC()}, nil
}
