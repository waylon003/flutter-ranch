package admin

import (
	"github.com/gin-gonic/gin"
	"moxton-ranch/backend/internal/auth_system"
	p "moxton-ranch/backend/internal/platform"
	"moxton-ranch/backend/internal/ranch_zone"
)

const customerJSON = `jsonb_build_object('id',u.id,'email',u.email,'phone_e164',u.phone_e164,'display_name',u.display_name,
 'locale',u.locale,'active_ranch_id',u.active_ranch_id,'ranches',COALESCE((
 SELECT jsonb_agg(jsonb_build_object('role',m.role,'ranch',` + ranch_zone.RanchJSON + `) ORDER BY r.id)
 FROM ranch_members m JOIN ranches r ON m.ranch_id=r.id WHERE m.user_id=u.id AND m.status='active'),'[]'))`

func listCustomers(r *p.Request) (any, error) {
	return listing{customerJSON, "(SELECT * FROM users WHERE deleted_at IS NULL) u", "u.created_at DESC NULLS LAST,u.id DESC", "concat_ws(' ',email,phone_e164,display_name)", nil}.page(r)
}
func getCustomer(r *p.Request) (any, error) {
	return p.One(r.Context(), r.DB, "SELECT "+customerJSON+" FROM users u WHERE id=$1 AND deleted_at IS NULL", r.C.Param("userId"))
}
func maintainCustomer(r *p.Request) (any, error) {
	if _, err := r.DB.Exec(r.Context(), "UPDATE users SET auth_sessions='{}' WHERE id=$1 AND deleted_at IS NULL", r.C.Param("userId")); err != nil {
		return nil, err
	}
	return getCustomer(r)
}
func inspectRanches(r *p.Request) (any, error) {
	return listing{ranch_zone.RanchJSON, "ranches r", "created_at DESC,id DESC", "concat_ws(' ',name,state_code,locality,address)", nil}.page(r)
}
func inspectRanch(r *p.Request) (any, error) {
	ranch, err := p.One(r.Context(), r.DB, "SELECT "+ranch_zone.RanchJSON+" FROM ranches r WHERE id=$1", r.RanchID)
	if err != nil {
		return nil, err
	}
	devices, err := p.Many(r.Context(), r.DB, "SELECT to_jsonb(d)-'created_at'-'camera_sessions' FROM devices d WHERE ranch_id=$1 ORDER BY id", r.RanchID)
	if err != nil {
		return nil, err
	}
	result := gin.H{"ranch": ranch, "devices": devices}
	for key, load := range map[string]p.Endpoint{"members": auth_system.ListMembers, "zones": ranch_zone.Zones, "dashboard": ranch_zone.Dashboard} {
		result[key], err = load(r)
		if err != nil {
			return nil, err
		}
	}
	return result, nil
}
