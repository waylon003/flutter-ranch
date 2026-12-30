package platform

import (
	"bytes"
	"context"
	"encoding/json"
	"strconv"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"moxton-ranch/backend/internal/apierror"
)

type UploadService struct{ App *App }
type uploadTicket struct {
	Kind, UserID, RanchID, RecordID, UploadID, StagingKey, ObjectKey string
	PhotoIndex                                                       int64
	Variant, ContentType, SHA256                                     string
	ByteSize                                                         int64
	ExpiresAt                                                        time.Time
}

func requireRecord(r *Request) error {
	var id string
	return r.DB.QueryRow(r.Context(), "SELECT record_id FROM wool_records w JOIN devices d ON d.id=w.device_id WHERE w.ranch_id=$1 AND record_id=$2 AND d.unbound_at IS NULL", r.RanchID, r.C.Param("recordId")).Scan(&id)
}
func (s *UploadService) available() error {
	if s.App.Storage == nil {
		return apierror.New(503, "OBJECT_STORAGE_UNAVAILABLE", "对象存储未配置。")
	}
	return nil
}
func (s *UploadService) sign(r *Request, kind string) (any, error) {
	if err := s.available(); err != nil {
		return nil, err
	}
	b := r.Body
	ticket := uploadTicket{Kind: kind, UserID: r.Identity.UserID, RanchID: r.RanchID, RecordID: r.C.Param("recordId"), PhotoIndex: I(b, "photo_index"), Variant: S(b, "variant"), ContentType: S(b, "content_type"), SHA256: S(b, "sha256"), ByteSize: I(b, "byte_size"), ExpiresAt: s.App.Now().Add(24 * time.Hour)}
	identity := s.App.Sign(gin.H{"kind": kind, "user": ticket.UserID, "ranch": ticket.RanchID, "record": ticket.RecordID, "index": ticket.PhotoIndex, "variant": ticket.Variant, "type": ticket.ContentType, "bytes": ticket.ByteSize, "sha256": ticket.SHA256})
	ticket.UploadID = uuid.NewSHA1(uuid.NameSpaceOID, []byte(identity)).String()
	ticket.StagingKey = "staging/" + ticket.UploadID
	ticket.ObjectKey = "verified/" + kind + "/" + ticket.UploadID
	url, headers, err := s.App.Storage.PresignPut(r.Context(), ticket.StagingKey, ticket.ContentType, ticket.ByteSize, ticket.SHA256, 15*time.Minute)
	if err != nil {
		return nil, err
	}
	return gin.H{"upload_id": ticket.UploadID, "upload_url": url, "method": "PUT", "headers": headers, "expires_at": s.App.Now().Add(15 * time.Minute).UTC(), "completion_token": s.App.Sign(ticket)}, nil
}
func (s *UploadService) SignAPK(r *Request) (any, error) { return s.sign(r, "releases") }

func (s *UploadService) VerifyAPK(r *Request, upload map[string]any, hash string) (string, error) {
	t, err := s.ticket(r, S(upload, "completion_token"), "releases")
	if err != nil {
		return "", err
	}
	if t.UploadID != S(upload, "upload_id") || t.SHA256 != hash || !t.ExpiresAt.After(s.App.Now()) {
		return "", Conflict("APK_UPLOAD_MISMATCH")
	}
	if err := s.available(); err != nil {
		return "", err
	}
	if err := ValidateObject(r.Context(), s.App.Storage, t.StagingKey, t.ObjectKey, t.ContentType, t.ByteSize, hash); err != nil {
		if e, ok := err.(*apierror.Error); ok && e.Code == "PHOTO_UPLOAD_MISMATCH" {
			return "", Conflict("APK_UPLOAD_MISMATCH")
		}
		return "", err
	}
	return t.ObjectKey, nil
}

func (s *UploadService) SignFeedback(r *Request) (any, error) { return s.sign(r, "feedback") }
func (s *UploadService) SignWool(r *Request) (any, error) {
	if err := requireRecord(r); err != nil {
		return nil, err
	}
	photos, err := storedPhotos(r)
	if err != nil {
		return nil, err
	}
	for _, photo := range photos {
		if I(photo, "photo_index") == I(r.Body, "photo_index") && S(photo, "variant") == S(r.Body, "variant") && (S(photo, "sha256") != S(r.Body, "sha256") || I(photo, "byte_size") != I(r.Body, "byte_size") || S(photo, "content_type") != S(r.Body, "content_type")) {
			return nil, Conflict("PHOTO_CONFLICT")
		}
	}
	return s.sign(r, "wool")
}
func (s *UploadService) ticket(r *Request, token, kind string) (uploadTicket, error) {
	var ticket uploadTicket
	if s.App.Verify(token, &ticket) != nil || ticket.Kind != kind || ticket.UserID != r.Identity.UserID || ticket.RanchID != r.RanchID || ticket.RecordID != r.C.Param("recordId") || !ValidUUID(ticket.UploadID) || ticket.StagingKey != "staging/"+ticket.UploadID || ticket.ObjectKey != "verified/"+kind+"/"+ticket.UploadID {
		return ticket, NotFound()
	}
	return ticket, nil
}
func storedPhotos(r *Request) ([]map[string]any, error) {
	var raw []byte
	if err := r.DB.QueryRow(r.Context(), "SELECT photos FROM wool_records WHERE ranch_id=$1 AND record_id=$2", r.RanchID, r.C.Param("recordId")).Scan(&raw); err != nil {
		return nil, err
	}
	var photos []map[string]any
	d := json.NewDecoder(bytes.NewReader(raw))
	d.UseNumber()
	if err := d.Decode(&photos); err != nil {
		return nil, err
	}
	return photos, nil
}
func publicPhoto(v map[string]any) map[string]any {
	out := map[string]any{}
	for k, value := range v {
		if k != "_object_key" && k != "_upload_id" {
			out[k] = value
		}
	}
	return out
}
func (s *UploadService) CompleteWool(r *Request) (any, error) {
	if err := requireRecord(r); err != nil {
		return nil, err
	}
	ticket, err := s.ticket(r, S(r.Body, "completion_token"), "wool")
	if err != nil {
		return nil, err
	}
	if ticket.UploadID != r.C.Param("uploadId") {
		return nil, NotFound()
	}
	photos, err := storedPhotos(r)
	if err != nil {
		return nil, err
	}
	for _, photo := range photos {
		if I(photo, "photo_index") == ticket.PhotoIndex && S(photo, "variant") == ticket.Variant {
			if S(photo, "sha256") != ticket.SHA256 || I(photo, "byte_size") != ticket.ByteSize || S(photo, "content_type") != ticket.ContentType {
				return nil, Conflict("PHOTO_CONFLICT")
			}
			return publicPhoto(photo), nil
		}
	}
	if !ticket.ExpiresAt.After(s.App.Now()) {
		return nil, Conflict("UPLOAD_EXPIRED")
	}
	if err := s.available(); err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(r.Context(), 90*time.Second)
	defer cancel()
	if err := ValidateObject(ctx, s.App.Storage, ticket.StagingKey, ticket.ObjectKey, ticket.ContentType, ticket.ByteSize, ticket.SHA256); err != nil {
		return nil, err
	}
	photo := map[string]any{"photo_index": json.Number(strconv.FormatInt(ticket.PhotoIndex, 10)), "variant": ticket.Variant, "content_type": ticket.ContentType, "byte_size": json.Number(strconv.FormatInt(ticket.ByteSize, 10)), "sha256": ticket.SHA256, "uploaded_at": s.App.Now().UTC().Format(time.RFC3339Nano), "_object_key": ticket.ObjectKey, "_upload_id": ticket.UploadID}
	photos = append(photos, photo)
	if _, err := r.DB.Exec(r.Context(), "UPDATE wool_records SET photos=$3::jsonb WHERE ranch_id=$1 AND record_id=$2", r.RanchID, r.C.Param("recordId"), JSON(photos)); err != nil {
		return nil, err
	}
	return publicPhoto(photo), nil
}
func (s *UploadService) DownloadWool(r *Request) (any, error) {
	index, err := strconv.ParseInt(r.C.Param("photoIndex"), 10, 64)
	if err != nil || index < 0 {
		return nil, Validation()
	}
	variant := r.C.Query("variant")
	if variant != "preview" && variant != "original" {
		return nil, Validation()
	}
	photos, err := storedPhotos(r)
	if err != nil {
		return nil, err
	}
	for _, photo := range photos {
		if I(photo, "photo_index") == index && S(photo, "variant") == variant {
			if err := s.available(); err != nil {
				return nil, err
			}
			url, err := s.App.Storage.PresignGet(r.Context(), S(photo, "_object_key"), 5*time.Minute)
			if err != nil {
				return nil, err
			}
			return gin.H{"download_url": url, "expires_at": s.App.Now().Add(5 * time.Minute).UTC(), "sha256": photo["sha256"], "byte_size": photo["byte_size"]}, nil
		}
	}
	return nil, apierror.New(404, "PHOTO_NOT_AVAILABLE", "图片尚未完成云端备份。")
}
func (s *UploadService) SubmitFeedback(r *Request) (any, error) {
	if err := s.available(); err != nil {
		return nil, err
	}
	attachments := []any{}
	if values, ok := r.Body["attachments"].([]any); ok {
		for _, v := range values {
			b := v.(map[string]any)
			ticket, err := s.ticket(r, S(b, "completion_token"), "feedback")
			if err != nil {
				return nil, err
			}
			if ticket.UploadID != S(b, "upload_id") || !ticket.ExpiresAt.After(s.App.Now()) {
				return nil, Conflict("UPLOAD_EXPIRED")
			}
			if err := ValidateObject(r.Context(), s.App.Storage, ticket.StagingKey, ticket.ObjectKey, ticket.ContentType, ticket.ByteSize, ticket.SHA256); err != nil {
				return nil, err
			}
			attachments = append(attachments, gin.H{"upload_id": ticket.UploadID, "object_key": ticket.ObjectKey, "content_type": ticket.ContentType, "byte_size": ticket.ByteSize, "sha256": ticket.SHA256})
		}
	}
	id := ID()
	var ranch *string
	category := S(r.Body, "category")
	if category == "" {
		category = "other"
	}
	err := r.DB.QueryRow(r.Context(), `INSERT INTO feedback_tickets(id,user_id,ranch_id,category,message,locale,attachments)
 SELECT $1,id,active_ranch_id,$3,$4,$5,$6::jsonb FROM users WHERE id=$2 AND deleted_at IS NULL RETURNING ranch_id`,
		id, r.Identity.UserID, category, r.Body["message"], r.Body["locale"], JSON(attachments)).Scan(&ranch)
	if err != nil {
		return nil, err
	}
	body := JSON(gin.H{"feedback_id": id, "user_id": r.Identity.UserID, "ranch_id": ranch, "category": category, "message": r.Body["message"], "locale": r.Body["locale"], "attachments": attachments, "created_at": s.App.Now().UTC()})
	if err := s.App.Storage.Put(r.Context(), "feedback/"+r.Identity.UserID+"/"+id+".json", bytes.NewReader(body), int64(len(body)), "application/json"); err != nil {
		return nil, err
	}
	return gin.H{"feedback_id": id}, nil
}

// SignPhotoDownload 仅接受业务层按当前资源构造并核对过归属的私有对象键。
func (a *App) SignPhotoDownload(r *Request, key string) (any, error) {
	variant := "original"
	if values, ok := r.C.GetQueryArray("variant"); ok {
		if len(values) != 1 || (values[0] != "original" && values[0] != "thumb") {
			return nil, apierror.New(400, "INVALID_PHOTO_VARIANT", "variant 仅允许 original 或 thumb。")
		}
		variant = values[0]
	}
	if a.Storage == nil {
		return nil, apierror.New(503, "OBJECT_STORAGE_UNAVAILABLE", "对象存储未配置。")
	}
	body, _, err := a.Storage.Open(r.Context(), key)
	if err != nil {
		return nil, NotFound()
	}
	_ = body.Close()
	sign := a.Storage.PresignGet
	if thumbnails, ok := a.Storage.(ThumbnailStorage); ok && variant == "thumb" {
		sign = thumbnails.PresignThumbnail
	}
	const ttl = 5 * time.Minute
	url, err := sign(r.Context(), key, ttl)
	if err != nil {
		return nil, err
	}
	return gin.H{"download_url": url, "expires_at": a.Now().Add(ttl).UTC()}, nil
}
