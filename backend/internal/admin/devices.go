package admin

import (
	"crypto/ed25519"
	"encoding/base64"
	"strings"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

const registryJSON = `to_jsonb(g)||jsonb_build_object('device_id',d.id,'ranch_id',d.ranch_id,'ranch_name',r.name)`
const registryFrom = `device_registry g LEFT JOIN devices d ON upper(g.device_sn)=upper(d.device_sn) AND d.unbound_at IS NULL LEFT JOIN ranches r ON r.id=d.ranch_id`

func listRegistry(r *p.Request) (any, error) {
	return listing{registryJSON, registryFrom, "g.created_at DESC,g.device_sn", "concat_ws(' ',g.device_sn,g.hardware_model,g.batch_code,r.name)", []string{"bound:(d.id IS NOT NULL)", "lifecycle_status:g.lifecycle_status", "product_type:g.product_type", "ranch_id:d.ranch_id"}}.page(r)
}
func registryDevice(r *p.Request, sn string) (map[string]any, error) {
	return p.One(r.Context(), r.DB, "SELECT "+registryJSON+" FROM "+registryFrom+" WHERE upper(g.device_sn)=upper($1)", sn)
}

func importRegistry(r *p.Request) (any, error) {
	inputs, ok := r.Body["items"].([]any)
	if !ok {
		inputs = []any{r.Body}
	}
	sns := make([]string, 0, len(inputs))
	for _, input := range inputs {
		b := input.(map[string]any)
		key, err := base64.StdEncoding.Strict().DecodeString(p.S(b, "public_key_b64"))
		if err != nil || len(key) != ed25519.PublicKeySize {
			return nil, p.Validation()
		}
		_, err = r.DB.Exec(r.Context(), `INSERT INTO device_registry(device_sn,product_type,public_key_b64,hardware_model,batch_code,notes,created_by)
  VALUES($1,$2,$3,$4,$5,$6,$7)`, b["device_sn"], b["product_type"], b["public_key_b64"], b["hardware_model"], b["batch_code"], b["notes"], r.Identity.UserID)
		if err != nil {
			return nil, err
		}
		sns = append(sns, p.S(b, "device_sn"))
	}
	items, err := p.Many(r.Context(), r.DB, "SELECT "+registryJSON+" FROM "+registryFrom+" WHERE g.device_sn=ANY($1::text[]) ORDER BY array_position($1::text[],g.device_sn::text)", sns)
	return gin.H{"items": items}, err
}

func updateRegistry(r *p.Request) (any, error) {
	sn := r.C.Param("deviceSn")
	_, notes := r.Body["notes"]
	_, err := r.DB.Exec(r.Context(), `UPDATE device_registry SET lifecycle_status=coalesce($2,lifecycle_status),
 notes=CASE WHEN $3 THEN $4 ELSE notes END,updated_at=now() WHERE upper(device_sn)=upper($1)`, sn, r.Body["lifecycle_status"], notes, r.Body["notes"])
	if err != nil {
		return nil, err
	}
	return registryDevice(r, sn)
}

func unbind(r *p.Request) (any, error) {
	if strings.TrimSpace(p.S(r.Body, "reason")) == "" {
		return nil, p.Validation()
	}
	id := r.C.Param("deviceId")
	var ranch string
	if err := r.DB.QueryRow(r.Context(), "SELECT ranch_id FROM devices WHERE id=$1 AND unbound_at IS NULL", id).Scan(&ranch); err != nil {
		return nil, err
	}
	if err := p.LockRanch(r.Context(), r.DB, ranch); err != nil {
		return nil, err
	}
	return p.One(r.Context(), r.DB, `UPDATE devices SET unbound_at=now(),status='inactive'
 WHERE ranch_id=$1 AND id=$2 AND unbound_at IS NULL RETURNING jsonb_build_object('id',id,'ranch_id',ranch_id,'status',status,'device_sn',device_sn,'unbound_at',unbound_at)`, ranch, id)
}
