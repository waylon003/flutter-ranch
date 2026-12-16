package admin

import (
	"strings"

	"github.com/gin-gonic/gin"
	"moxton-ranch/backend/internal/auth_system"
	p "moxton-ranch/backend/internal/platform"
)

const releaseJSON = `(to_jsonb(a)-'android_object_key')||jsonb_build_object('published_by_name',(SELECT display_name FROM admin_users WHERE id=a.published_by),'has_private_apk',a.android_object_key IS NOT NULL)`

func listReleases(r *p.Request) (any, error) {
	order := "created_at DESC,id DESC"
	switch r.C.DefaultQuery("active_first", "false") {
	case "true":
		order = "is_active DESC," + order
	case "false":
	default:
		return nil, p.Validation()
	}
	return listing{value: releaseJSON, from: "app_releases a", order: order}.page(r)
}
func (s *service) createRelease(r *p.Request) (any, error) {
	b := r.Body
	version, url := p.S(b, "version"), p.S(b, "android_download_url")
	if strings.TrimSpace(version) != version || !p.IsHTTPSURL(p.S(b, "ios_store_url")) {
		return nil, p.Validation()
	}
	var object any
	if upload, ok := b["apk_upload"].(map[string]any); ok {
		key, err := s.uploads.VerifyAPK(r, upload, p.S(b, "android_sha256"))
		if err != nil {
			return nil, err
		}
		object = key
	} else if !p.IsHTTPSURL(url) {
		return nil, p.Validation()
	}
	return p.One(r.Context(), r.DB, `INSERT INTO app_releases AS a
 (version,force_update,android_download_url,android_object_key,android_sha256,ios_store_url,release_notes_zh,release_notes_en,published_by)
 VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9) RETURNING `+releaseJSON, version, b["force_update"], url, object, b["android_sha256"], b["ios_store_url"], p.S(b, "release_notes_zh"), p.S(b, "release_notes_en"), r.Identity.UserID)
}
func activateRelease(r *p.Request) (any, error) {
	id := r.C.Param("releaseId")
	var key *string
	var url string
	err := r.DB.QueryRow(r.Context(), "SELECT android_object_key,android_download_url FROM app_releases WHERE id=$1", id).Scan(&key, &url)
	if err != nil {
		return nil, err
	}
	if _, err := p.APKURL(r.Context(), r.App.Storage, key, url); err != nil {
		return nil, err
	}
	// 事务锁同时覆盖首次激活和回滚，不依赖旧的活动行已经存在。
	if _, err := r.DB.Exec(r.Context(), "SELECT pg_advisory_xact_lock(1297043028,3)"); err != nil {
		return nil, err
	}
	if _, err := r.DB.Exec(r.Context(), "UPDATE app_releases SET is_active=false WHERE is_active"); err != nil {
		return nil, err
	}
	return p.One(r.Context(), r.DB, "UPDATE app_releases AS a SET is_active=true,published_by=$2,published_at=clock_timestamp() WHERE id=$1 RETURNING "+releaseJSON, id, r.Identity.UserID)
}

const legalJSON = `to_jsonb(l)||jsonb_build_object('published_by_name',(SELECT display_name FROM admin_users WHERE id=l.published_by))`

func listLegal(r *p.Request) (any, error) {
	switch r.C.DefaultQuery("by_version", "false") {
	case "true":
		page, size, err := pagination(r)
		if err != nil {
			return nil, err
		}
		var total int64
		if err := r.DB.QueryRow(r.Context(), "SELECT count(DISTINCT version) FROM legal_documents").Scan(&total); err != nil {
			return nil, err
		}
		rows, err := p.Many(r.Context(), r.DB, `WITH versions AS (
 SELECT version,bool_or(is_active) AS active,max(created_at) AS newest FROM legal_documents
 GROUP BY version ORDER BY active DESC,newest DESC,version DESC LIMIT $1 OFFSET $2
 ) SELECT `+legalJSON+` FROM versions v JOIN legal_documents l USING(version)
 ORDER BY v.active DESC,v.newest DESC,v.version DESC,l.locale`, size, int64(page-1)*int64(size))
		return gin.H{"items": rows, "page": page, "page_size": size, "total": total}, err
	case "false":
	default:
		return nil, p.Validation()
	}
	return listing{value: legalJSON, from: "legal_documents l", order: "created_at DESC,version DESC,locale"}.page(r)
}

func legalPair(r *p.Request, version string) (any, error) {
	rows, err := p.Many(r.Context(), r.DB, "SELECT "+legalJSON+" FROM legal_documents l WHERE version=$1 ORDER BY locale", version)
	return gin.H{"documents": rows}, err
}

func createLegal(r *p.Request) (any, error) {
	version := p.S(r.Body, "version")
	if version == auth_system.LegalVersion {
		return nil, p.Conflict("LEGAL_VERSION_EXISTS")
	}
	for _, raw := range r.Body["documents"].([]any) {
		doc := raw.(map[string]any)
		if strings.TrimSpace(p.S(doc, "terms_markdown")) == "" || strings.TrimSpace(p.S(doc, "privacy_markdown")) == "" {
			return nil, p.Validation()
		}
		_, err := r.DB.Exec(r.Context(), `INSERT INTO legal_documents(version,locale,terms_markdown,privacy_markdown,published_by)
  VALUES($1,$2,$3,$4,$5)`, version, doc["locale"], doc["terms_markdown"], doc["privacy_markdown"], r.Identity.UserID)
		if err != nil {
			return nil, err
		}
	}
	return legalPair(r, version)
}
func activateLegal(r *p.Request) (any, error) {
	if _, err := r.DB.Exec(r.Context(), "SELECT pg_advisory_xact_lock(1297043028,4)"); err != nil {
		return nil, err
	}
	version := r.C.Param("version")
	var count int
	if err := r.DB.QueryRow(r.Context(), "SELECT count(*) FROM legal_documents WHERE version=$1", version).Scan(&count); err != nil {
		return nil, err
	}
	if count == 0 {
		return nil, p.NotFound()
	}
	if count != 2 {
		return nil, p.Conflict("LEGAL_TRANSLATION_MISSING")
	}
	if _, err := r.DB.Exec(r.Context(), "UPDATE legal_documents SET is_active=false WHERE is_active"); err != nil {
		return nil, err
	}
	if _, err := r.DB.Exec(r.Context(), "UPDATE legal_documents SET is_active=true,published_by=$2,published_at=now() WHERE version=$1", version, r.Identity.UserID); err != nil {
		return nil, err
	}
	return legalPair(r, version)
}
