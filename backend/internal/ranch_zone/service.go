package ranch_zone

import (
	"net/http"
	"strings"
	"time"
	_ "time/tzdata"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	p "moxton-ranch/backend/internal/platform"
)

type Service struct {
	App              *p.App
	State            *p.ExpiringState
	GoogleMapsAPIKey string
	PlacesBaseURL    string
	HTTPClient       *http.Client
	places           placesCache
}

const RanchJSON = `(jsonb_strip_nulls(to_jsonb(r)) || jsonb_build_object('longitude',r.longitude,'latitude',r.latitude))`

func (s *Service) Register(g *gin.RouterGroup) {
	a := s.App
	g.GET("/system/au-localities", a.Handle("", 200, nil, s.localities))
	g.GET("/system/address-autocomplete", a.Handle("", 200, nil, s.addressAutocomplete))
	g.GET("/system/address-details", a.Handle("", 200, nil, s.addressDetails))
	g.GET("/ranches", a.Handle("", 200, nil, s.list))
	g.POST("/ranches", a.Handle("createRanch", 201, nil, s.create))
	assetRead := p.PermReq{Module: "asset", MinLevel: "read"}
	assetOperate := p.PermReq{Module: "asset", MinLevel: "operate"}
	pins := "/ranches/:ranchId/map-pins"
	g.GET(pins, a.HandlePerm("", 200, assetRead, listPins))
	g.POST(pins, a.HandlePerm("createMapPin", 201, assetOperate, createPin))
	g.PATCH(pins+"/:pinId", a.HandlePerm("patchMapPin", 200, assetOperate, patchPin))
	g.DELETE(pins+"/:pinId", a.HandlePerm("", 204, p.PermReq{Module: "asset", MinLevel: "admin"}, deletePin))
	g.GET("/ranches/:ranchId", a.HandlePerm("", 200, assetRead, s.get))
	g.PUT("/ranches/:ranchId", a.Handle("updateRanch", 200, p.Owner, s.update))
	g.DELETE("/ranches/:ranchId", a.Handle("", 204, p.Owner, s.remove))
	g.GET("/ranches/:ranchId/dashboard", a.HandlePerm("", 200, assetRead, Dashboard))
	g.GET("/ranches/:ranchId/zones", a.HandlePerm("", 200, assetRead, Zones))
	g.POST("/ranches/:ranchId/zones", a.HandlePerm("createZone", 201, assetOperate, s.createZone))
	g.PATCH("/ranches/:ranchId/zones/:zoneId", a.HandlePerm("updateZone", 200, assetOperate, s.updateZone))
	g.DELETE("/ranches/:ranchId/zones/:zoneId", a.HandlePerm("", 204, assetOperate, s.deleteZone))
}

func (s *Service) RegisterMapSummary(g *gin.RouterGroup) {
	g.GET("/ranches/:ranchId/zones/map-summary", s.App.HandlePerm("", 200, p.PermReq{Module: "asset", MinLevel: "read"}, s.mapSummary))
}
func (s *Service) list(r *p.Request) (any, error) {
	rows, err := p.Many(r.Context(), r.DB, "SELECT jsonb_build_object('ranch',"+RanchJSON+",'role',m.role,'module_perms',m.module_perms) FROM ranch_members m JOIN ranches r ON r.id=m.ranch_id WHERE m.user_id=$1 AND m.status='active' ORDER BY r.id", r.Identity.UserID)
	if err != nil {
		return nil, err
	}
	for index, membership := range rows {
		rows[index], err = membershipPermissions(membership)
		if err != nil {
			return nil, err
		}
	}
	return rows, nil
}
func membershipPermissions(membership map[string]any) (map[string]any, error) {
	var raw []byte
	if membership["module_perms"] != nil {
		raw = p.JSON(membership["module_perms"])
	}
	perms, err := p.ResolvePerms(p.S(membership, "role"), raw)
	if err != nil {
		return nil, p.Conflict("PERMISSIONS_INVALID")
	}
	delete(membership, "module_perms")
	membership["effective_perms"] = perms
	return membership, nil
}
func validRanch(b map[string]any) error {
	zone := p.S(b, "time_zone")
	if zone == "Local" {
		return p.Validation()
	}
	if _, err := time.LoadLocation(zone); err != nil {
		return p.Validation()
	}
	return nil
}
func (s *Service) create(r *p.Request) (any, error) {
	if err := validRanch(r.Body); err != nil {
		return nil, err
	}
	var uid string
	if err := r.DB.QueryRow(r.Context(), "SELECT id FROM users WHERE id=$1 AND deleted_at IS NULL FOR UPDATE", r.Identity.UserID).Scan(&uid); err != nil {
		return nil, err
	}
	b := r.Body
	v, err := p.One(r.Context(), r.DB, "INSERT INTO ranches AS r(name,state_code,locality,address,longitude,latitude,time_zone) VALUES($1,$2,$3,$4,$5,$6,$7) RETURNING "+RanchJSON, b["name"], b["state_code"], b["locality"], b["address"], b["longitude"], b["latitude"], b["time_zone"])
	if err != nil {
		return nil, err
	}
	if _, err := r.DB.Exec(r.Context(), "INSERT INTO ranch_members(ranch_id,user_id,role,status) VALUES($1,$2,'owner','active')", v["id"], r.Identity.UserID); err != nil {
		return nil, err
	}
	return gin.H{"ranch": v, "role": "owner", "effective_perms": p.DefaultPermsForRole("owner")}, nil
}
func (s *Service) get(r *p.Request) (any, error) {
	return p.One(r.Context(), r.DB, "SELECT "+RanchJSON+" FROM ranches r WHERE r.id=$1", r.RanchID)
}
func (s *Service) update(r *p.Request) (any, error) {
	if err := validRanch(r.Body); err != nil {
		return nil, err
	}
	b := r.Body
	return p.One(r.Context(), r.DB, "UPDATE ranches AS r SET name=$2,state_code=$3,locality=$4,address=$5,longitude=$6,latitude=$7,time_zone=$8,updated_at=clock_timestamp() WHERE id=$1 RETURNING "+RanchJSON, r.RanchID, b["name"], b["state_code"], b["locality"], b["address"], b["longitude"], b["latitude"], b["time_zone"])
}
func (s *Service) remove(r *p.Request) (any, error) {
	for _, table := range []string{
		"zones", "flocks", "devices", "sheep", "wool_batches", "wool_records",
		"enterprises", "fixed_assets", "livestock_movements", "farm_tasks",
		"task_cost_items", "finance_accounts", "budget_plans", "budget_lines",
		"finance_transactions", "farm_notes", "farm_inventories", "inventory_applications", "inventory_restocks",
	} {
		var found bool
		if err := r.DB.QueryRow(r.Context(), "SELECT EXISTS(SELECT 1 FROM "+table+" WHERE ranch_id=$1)", r.RanchID).Scan(&found); err != nil {
			return nil, err
		}
		if found {
			return nil, p.Conflict("RANCH_NOT_EMPTY")
		}
	}
	var other bool
	if err := r.DB.QueryRow(r.Context(), "SELECT EXISTS(SELECT 1 FROM ranch_members WHERE ranch_id=$1 AND user_id IS DISTINCT FROM $2)", r.RanchID, r.Identity.UserID).Scan(&other); err != nil {
		return nil, err
	}
	if other {
		return nil, p.Conflict("RANCH_NOT_EMPTY")
	}
	if _, err := r.DB.Exec(r.Context(), "DELETE FROM ranch_members WHERE ranch_id=$1", r.RanchID); err != nil {
		return nil, err
	}
	_, err := r.DB.Exec(r.Context(), "DELETE FROM ranches WHERE id=$1", r.RanchID)
	return nil, err
}
func Zones(r *p.Request) (any, error) {
	return p.Many(r.Context(), r.DB, "SELECT to_jsonb(z)-'created_at'-'deleted_at' FROM zones z WHERE ranch_id=$1 AND deleted_at IS NULL ORDER BY id", r.RanchID)
}
func (s *Service) createZone(r *p.Request) (any, error) {
	if err := p.Ref(r, "enterprises", r.Body["enterprise_id"]); err != nil {
		return nil, err
	}
	if err := ValidateBoundary(r.Body["boundary_geojson"]); err != nil {
		return nil, err
	}
	var boundary any
	if r.Body["boundary_geojson"] != nil {
		boundary = p.JSON(r.Body["boundary_geojson"])
	}
	return p.One(r.Context(), r.DB, `INSERT INTO zones AS z(ranch_id,name,boundary_geojson,area_ha,land_use,enterprise_id,extra_json,target_dse_per_ha)
		VALUES ($1,$2,$3::jsonb,$4,coalesce($5,'PASTURE'),$6,coalesce($7::jsonb,'{}'),$8)
		RETURNING to_jsonb(z)-'created_at'-'deleted_at'`, r.RanchID, r.Body["name"], boundary,
		r.Body["area_ha"], r.Body["land_use"], r.Body["enterprise_id"], r.Body["extra_json"], r.Body["target_dse_per_ha"])
}
func (s *Service) updateZone(r *p.Request) (any, error) {
	if err := p.Ref(r, "enterprises", r.Body["enterprise_id"]); err != nil {
		return nil, err
	}
	if err := ValidateBoundary(r.Body["boundary_geojson"]); err != nil {
		return nil, err
	}
	v, err := p.One(r.Context(), r.DB, "SELECT to_jsonb(z)-'created_at'-'deleted_at' FROM zones z WHERE ranch_id=$1 AND id=$2", r.RanchID, r.C.Param("zoneId"))
	if err != nil {
		return nil, err
	}
	for k, value := range r.Body {
		if k != "version" {
			v[k] = value
		}
	}
	var boundary any
	if v["boundary_geojson"] != nil {
		boundary = p.JSON(v["boundary_geojson"])
	}
	out, err := p.One(r.Context(), r.DB, `UPDATE zones AS z SET name=$3,boundary_geojson=$4::jsonb,
		area_ha=$6,land_use=$7,enterprise_id=$8,extra_json=$9::jsonb,target_dse_per_ha=$10,version=version+1,updated_at=clock_timestamp()
		WHERE ranch_id=$1 AND id=$2 AND version=$5 RETURNING to_jsonb(z)-'created_at'-'deleted_at'`,
		r.RanchID, r.C.Param("zoneId"), v["name"], boundary, p.I(r.Body, "version"),
		v["area_ha"], v["land_use"], v["enterprise_id"], v["extra_json"], v["target_dse_per_ha"])
	if err == pgx.ErrNoRows {
		return nil, p.Conflict("VERSION_CONFLICT")
	}
	return out, err
}
func (s *Service) deleteZone(r *p.Request) (any, error) {
	tag, err := r.DB.Exec(r.Context(), "DELETE FROM zones WHERE ranch_id=$1 AND id=$2", r.RanchID, r.C.Param("zoneId"))
	if err == nil && tag.RowsAffected() == 0 {
		return nil, p.NotFound()
	}
	return nil, err
}

type locality struct {
	State    string `json:"state_code"`
	Name     string `json:"name"`
	Postcode string `json:"postcode"`
}

var auLocalities = []locality{
	{"ACT", "Canberra", "2600"}, {"ACT", "Hall", "2618"}, {"ACT", "Tharwa", "2620"},
	{"NSW", "Sydney", "2000"}, {"NSW", "Armidale", "2350"}, {"NSW", "Dubbo", "2830"}, {"NSW", "Wagga Wagga", "2650"}, {"NSW", "Tamworth", "2340"}, {"NSW", "Goulburn", "2580"}, {"NSW", "Orange", "2800"}, {"NSW", "Bathurst", "2795"}, {"NSW", "Yass", "2582"},
	{"NT", "Darwin", "0800"}, {"NT", "Alice Springs", "0870"}, {"NT", "Katherine", "0850"},
	{"QLD", "Brisbane", "4000"}, {"QLD", "Toowoomba", "4350"}, {"QLD", "Longreach", "4730"}, {"QLD", "Charleville", "4470"}, {"QLD", "Roma", "4455"}, {"QLD", "Townsville", "4810"},
	{"SA", "Adelaide", "5000"}, {"SA", "Mount Gambier", "5290"}, {"SA", "Clare", "5453"}, {"SA", "Port Augusta", "5700"},
	{"TAS", "Hobart", "7000"}, {"TAS", "Launceston", "7250"}, {"TAS", "Campbell Town", "7210"},
	{"VIC", "Melbourne", "3000"}, {"VIC", "Hamilton", "3300"}, {"VIC", "Ballarat", "3350"}, {"VIC", "Bendigo", "3550"}, {"VIC", "Horsham", "3400"}, {"VIC", "Warrnambool", "3280"},
	{"WA", "Perth", "6000"}, {"WA", "Albany", "6330"}, {"WA", "Katanning", "6317"}, {"WA", "Narrogin", "6312"}, {"WA", "Merredin", "6415"}, {"WA", "Geraldton", "6530"},
}

func (s *Service) localities(r *p.Request) (any, error) {
	state := r.C.Query("state_code")
	if state != "" && !strings.Contains("|ACT|NSW|NT|QLD|SA|TAS|VIC|WA|", "|"+state+"|") {
		return nil, p.Validation()
	}
	query := r.C.Query("q")
	if utf8.RuneCountInString(query) > 100 {
		return nil, p.Validation()
	}
	out := []locality{}
	for _, v := range auLocalities {
		if (state == "" || v.State == state) && (query == "" || strings.Contains(strings.ToLower(v.Name), strings.ToLower(query)) || strings.Contains(v.Postcode, query)) {
			out = append(out, v)
			if len(out) == 50 {
				break
			}
		}
	}
	return out, nil
}
