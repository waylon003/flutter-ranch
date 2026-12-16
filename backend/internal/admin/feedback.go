package admin

import (
	"time"

	"github.com/gin-gonic/gin"
	"moxton-ranch/backend/internal/apierror"
	p "moxton-ranch/backend/internal/platform"
)

const ticketFrom = `feedback_tickets t JOIN users u ON u.id=t.user_id
 LEFT JOIN ranches r ON r.id=t.ranch_id LEFT JOIN admin_users h ON h.id=t.handled_by`
const ticketJSON = `(to_jsonb(t)-'attachments')||jsonb_build_object(
 'user_contact',coalesce(u.email,u.phone_e164),'user_display_name',u.display_name,'ranch_name',r.name,
 'handler_name',h.display_name,'handler_email',h.email,'attachments',
 COALESCE((SELECT jsonb_agg(a-'object_key') FROM jsonb_array_elements(t.attachments) a),'[]'))`

func listFeedback(r *p.Request) (any, error) {
	return listing{value: ticketJSON, from: ticketFrom, order: "t.created_at DESC,t.id DESC",
		search:  "concat_ws(' ',t.message,u.email,u.phone_e164,u.display_name,r.name)",
		filters: []string{"status:t.status", "category:t.category", "user_id:t.user_id", "ranch_id:t.ranch_id"}}.page(r)
}
func getFeedback(r *p.Request) (any, error) {
	return p.One(r.Context(), r.DB, "SELECT "+ticketJSON+" FROM "+ticketFrom+" WHERE t.id=$1", r.C.Param("feedbackId"))
}
func updateFeedback(r *p.Request) (any, error) {
	_, reply := r.Body["platform_response"]
	_, version := r.Body["resolved_version"]
	_, err := r.DB.Exec(r.Context(), `UPDATE feedback_tickets SET status=COALESCE($2,status),
 platform_response=CASE WHEN $3 THEN $4 ELSE platform_response END,
 resolved_version=CASE WHEN $5 THEN $6 ELSE resolved_version END,
 handled_by=$7,updated_at=now() WHERE id=$1`, r.C.Param("feedbackId"), r.Body["status"], reply, r.Body["platform_response"], version, r.Body["resolved_version"], r.Identity.UserID)
	if err != nil {
		return nil, err
	}
	return getFeedback(r)
}
func downloadAttachment(r *p.Request) (any, error) {
	upload := r.C.Param("uploadId")
	attachment, err := p.One(r.Context(), r.DB, `SELECT a FROM feedback_tickets t, jsonb_array_elements(t.attachments) a
 WHERE t.id=$1 AND a->>'upload_id'=$2`, r.C.Param("feedbackId"), upload)
	if err != nil {
		return nil, err
	}
	key := p.S(attachment, "object_key")
	if key != "verified/feedback/"+upload {
		return nil, p.NotFound()
	}
	if r.App.Storage == nil {
		return nil, apierror.New(503, "OBJECT_STORAGE_UNAVAILABLE", "对象存储未配置。")
	}
	const ttl = 5 * time.Minute
	url, err := r.App.Storage.PresignGet(r.Context(), key, ttl)
	if err != nil {
		return nil, err
	}
	return gin.H{"download_url": url, "expires_at": r.App.Now().Add(ttl).UTC(), "sha256": attachment["sha256"], "byte_size": attachment["byte_size"]}, nil
}
