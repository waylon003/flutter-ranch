package fixed_asset

import (
	"context"
	"encoding/hex"
	"time"

	"github.com/google/uuid"
	"moxton-ranch/backend/internal/apierror"
	p "moxton-ranch/backend/internal/platform"
)

type assetPhotoTicket struct {
	UserID, RanchID, AssetID, UploadID, ContentType, SHA256 string
	ByteSize                                                int64
	ExpiresAt                                               time.Time
}

const maxAssetPhotoBytes = 20 << 20

func (s *Service) signPhotoUpload(r *p.Request) (any, error) {
	if s.App.Storage == nil {
		return nil, apierror.New(503, "OBJECT_STORAGE_UNAVAILABLE", "对象存储未配置。")
	}
	contentType := p.S(r.Body, "content_type")
	if contentType != "image/jpeg" && contentType != "image/png" && contentType != "image/webp" {
		return nil, p.Validation()
	}
	size, digest := p.I(r.Body, "byte_size"), p.S(r.Body, "sha256")
	if size < 1 || size > maxAssetPhotoBytes {
		return nil, p.Validation()
	}
	raw, err := hex.DecodeString(digest)
	if err != nil || len(raw) != 32 {
		return nil, p.Validation()
	}
	if _, err := photoKeys(r); err != nil {
		return nil, err
	}
	ticket := assetPhotoTicket{UserID: r.Identity.UserID, RanchID: r.RanchID, AssetID: r.C.Param("assetId"), UploadID: uuid.NewString(), ContentType: contentType, SHA256: digest, ByteSize: size, ExpiresAt: s.App.Now().Add(24 * time.Hour)}
	url, headers, err := s.App.Storage.PresignPut(r.Context(), "staging/"+ticket.UploadID, contentType, size, digest, 15*time.Minute)
	if err != nil {
		return nil, err
	}
	return map[string]any{"upload_id": ticket.UploadID, "upload_url": url, "method": "PUT", "headers": headers, "expires_at": s.App.Now().Add(15 * time.Minute).UTC(), "completion_token": s.App.Sign(ticket)}, nil
}

func (s *Service) completePhotoUpload(r *p.Request) (any, error) {
	var ticket assetPhotoTicket
	if s.App.Verify(p.S(r.Body, "completion_token"), &ticket) != nil || ticket.UserID != r.Identity.UserID || ticket.RanchID != r.RanchID || ticket.AssetID != r.C.Param("assetId") || ticket.UploadID != r.C.Param("uploadId") || !ticket.ExpiresAt.After(s.App.Now()) {
		return nil, p.NotFound()
	}
	key := "verified/fixed-assets/" + ticket.AssetID + "/" + ticket.UploadID
	keys, err := photoKeys(r)
	if err != nil {
		return nil, err
	}
	for _, existing := range keys {
		if existing == key && s.App.Storage != nil {
			// 老版本允许直接写入 photos，只有真实存在的私有对象才可以幂等确认。
			body, _, err := s.App.Storage.Open(r.Context(), key)
			if err != nil {
				break
			}
			_ = body.Close()
			return map[string]any{"photo_id": ticket.UploadID, "object_key": key}, nil
		}
	}
	if s.App.Storage == nil {
		return nil, apierror.New(503, "OBJECT_STORAGE_UNAVAILABLE", "对象存储未配置。")
	}
	ctx, cancel := context.WithTimeout(r.Context(), 90*time.Second)
	defer cancel()
	if err := p.ValidateObject(ctx, s.App.Storage, "staging/"+ticket.UploadID, key, ticket.ContentType, ticket.ByteSize, ticket.SHA256); err != nil {
		return nil, err
	}
	if err := addPhotoKey(r, key); err != nil {
		return nil, err
	}
	return map[string]any{"photo_id": ticket.UploadID, "object_key": key}, nil
}

func assetPhotoKey(r *p.Request) string {
	return "verified/fixed-assets/" + r.C.Param("assetId") + "/" + r.C.Param("photoId")
}

func (s *Service) downloadPhoto(r *p.Request) (any, error) {
	key := assetPhotoKey(r)
	var attached bool
	if err := r.DB.QueryRow(r.Context(), "SELECT photos ? $3 FROM fixed_assets WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL", r.RanchID, r.C.Param("assetId"), key).Scan(&attached); err != nil {
		return nil, err
	}
	if !attached {
		return nil, p.NotFound()
	}
	return s.App.SignPhotoDownload(r, key)
}

func (s *Service) deletePhoto(r *p.Request) (any, error) {
	// 仅移除指定关联，保留其他成员刚上传的照片及报修历史。
	return p.One(r.Context(), r.DB, `UPDATE fixed_assets AS a SET photos=photos-$3::text,
        version=version+1,updated_at=clock_timestamp()
        WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL AND photos ? $3
        RETURNING `+assetJSON(r), r.RanchID, r.C.Param("assetId"), assetPhotoKey(r))
}
