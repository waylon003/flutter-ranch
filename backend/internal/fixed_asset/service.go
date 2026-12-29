package fixed_asset

import (
	"strconv"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	p "moxton-ranch/backend/internal/platform"
)

type Service struct{ App *p.App }

func (s *Service) Register(g *gin.RouterGroup) {
	const base = "/ranches/:ranchId/fixed-assets"
	const item = base + "/:assetId"
	read := p.PermReq{Module: "asset", MinLevel: "read"}
	admin := p.PermReq{Module: "asset", MinLevel: "admin"}
	operate := p.PermReq{Module: "asset", MinLevel: "operate"}
	a := s.App
	g.GET(base, a.HandlePerm("", 200, read, s.list))
	g.GET(item, a.HandlePerm("", 200, read, s.get))
	g.POST(base, a.HandlePerm("createFixedAsset", 201, admin, s.create))
	g.PATCH(item, a.HandlePerm("updateFixedAsset", 200, admin, s.update))
	g.DELETE(item, a.HandlePerm("", 204, admin, s.remove))
	g.POST(item+"/report-issue", a.HandlePerm("reportFixedAssetIssue", 200, operate, s.reportIssue))
	g.GET(item+"/photos/:photoId/download", a.HandlePerm("", 200, read, s.downloadPhoto))
	g.DELETE(item+"/photos/:photoId", a.HandlePerm("", 200, admin, s.deletePhoto))
	g.POST(item+"/photo-uploads", a.HandlePerm("signFixedAssetPhotoUpload", 201, operate, s.signPhoto))
	g.POST(item+"/photo-uploads/:uploadId/complete", a.HandlePerm("completeFixedAssetPhotoUpload", 200, operate, s.completePhoto))
}

// 查询及所有写操作的 RETURNING 共用投影，敏感字段在数据库返回前移除。
func assetJSON(r *p.Request) string {
	const fields = "to_jsonb(a)-'deleted_at'"
	if !r.Perms.CanSeeFinanceSensitive() {
		return fields + "-'purchase_cost'"
	}
	return fields
}

func (s *Service) list(r *p.Request) (any, error) {
	return p.Many(r.Context(), r.DB, "SELECT "+assetJSON(r)+` FROM fixed_assets a
		WHERE ranch_id=$1 AND deleted_at IS NULL ORDER BY asset_group,name,id`, r.RanchID)
}

func (s *Service) get(r *p.Request) (any, error) {
	return p.One(r.Context(), r.DB, "SELECT "+assetJSON(r)+` FROM fixed_assets a
		WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL`, r.RanchID, r.C.Param("assetId"))
}

func validate(r *p.Request) error {
	if name, ok := r.Body["name"].(string); ok {
		r.Body["name"] = strings.TrimSpace(name)
		if r.Body["name"] == "" {
			return p.Validation()
		}
	}
	return p.Ref(r, "zones", r.Body["zone_id"])
}

func (s *Service) create(r *p.Request) (any, error) {
	if err := validate(r); err != nil {
		return nil, err
	}
	return p.One(r.Context(), r.DB, `INSERT INTO fixed_assets AS a (ranch_id,client_uuid,asset_group,sub_type,name,
		identifier,zone_id,status,purchase_date,purchase_cost,meter_type,meter_reading,photos,extra_json)
		SELECT $1,(b->>'client_uuid')::uuid,b->>'asset_group',coalesce(b->>'sub_type',''),b->>'name',
		coalesce(b->>'identifier',''),(b->>'zone_id')::uuid,coalesce(b->>'status','ACTIVE'),
		(b->>'purchase_date')::date,(b->>'purchase_cost')::numeric,coalesce(b->>'meter_type','NONE'),
		(b->>'meter_reading')::numeric,coalesce(b->'photos','[]'),coalesce(b->'extra_json','{}')
		FROM (SELECT $2::jsonb AS b) input RETURNING `+assetJSON(r), r.RanchID, p.JSON(r.Body))
}

func (s *Service) update(r *p.Request) (any, error) {
	if err := validate(r); err != nil {
		return nil, err
	}
	// 可空列区分显式清空和未提交，尤其不能因回包脱敏而清空采购成本。
	out, err := p.One(r.Context(), r.DB, `UPDATE fixed_assets AS a SET
		asset_group=coalesce(b->>'asset_group',asset_group),sub_type=coalesce(b->>'sub_type',sub_type),
		name=coalesce(b->>'name',name),identifier=coalesce(b->>'identifier',identifier),
		zone_id=CASE WHEN b ? 'zone_id' THEN (b->>'zone_id')::uuid ELSE zone_id END,
		status=coalesce(b->>'status',status),
		purchase_date=CASE WHEN b ? 'purchase_date' THEN (b->>'purchase_date')::date ELSE purchase_date END,
		purchase_cost=CASE WHEN b ? 'purchase_cost' THEN (b->>'purchase_cost')::numeric ELSE purchase_cost END,
		meter_type=coalesce(b->>'meter_type',meter_type),
		meter_reading=CASE WHEN b ? 'meter_reading' THEN (b->>'meter_reading')::numeric ELSE meter_reading END,
		photos=coalesce(b->'photos',photos),extra_json=coalesce(b->'extra_json',extra_json),
		version=version+1,updated_at=clock_timestamp() FROM (SELECT $4::jsonb AS b) input
		WHERE ranch_id=$1 AND id=$2 AND version=$3 AND deleted_at IS NULL RETURNING `+assetJSON(r),
		r.RanchID, r.C.Param("assetId"), p.I(r.Body, "version"), p.JSON(r.Body))
	if err == pgx.ErrNoRows {
		return nil, p.Conflict("VERSION_CONFLICT")
	}
	return out, err
}

func (s *Service) remove(r *p.Request) (any, error) {
	var version any
	if raw, present := r.C.GetQuery("version"); present {
		n, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || n < 1 {
			return nil, p.Validation()
		}
		version = n
	}
	tag, err := r.DB.Exec(r.Context(), `UPDATE fixed_assets SET deleted_at=clock_timestamp(),
		updated_at=clock_timestamp(),version=version+1 WHERE ranch_id=$1 AND id=$2
		AND deleted_at IS NULL AND ($3::bigint IS NULL OR version=$3)`, r.RanchID, r.C.Param("assetId"), version)
	if err == nil && tag.RowsAffected() == 0 {
		return nil, p.Conflict("VERSION_CONFLICT")
	}
	return nil, err
}

func (s *Service) reportIssue(r *p.Request) (any, error) {
	if id := p.S(r.Body, "client_uuid"); id != "" {
		old, err := p.One(r.Context(), r.DB, "SELECT jsonb_build_object('asset',"+assetJSON(r)+",'issue',extra_json->'last_issue') FROM fixed_assets a WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL AND extra_json#>>'{last_issue,client_uuid}'=$3", r.RanchID, r.C.Param("assetId"), id)
		if err == nil {
			previous, _ := old["issue"].(map[string]any)
			for key, value := range r.Body {
				if key == "version" {
					continue
				}
				if previous == nil || string(p.JSON(previous[key])) != string(p.JSON(value)) {
					return nil, p.Conflict("CONFLICT")
				}
			}
			p.Status(r, 200)
			return old["asset"], nil
		}
		if err != pgx.ErrNoRows {
			return nil, err
		}
	}
	if raw, ok := r.Body["photos"]; ok {
		values, valid := raw.([]any)
		if !valid {
			return nil, p.Validation()
		}
		var stored []string
		if err := r.DB.QueryRow(r.Context(), "SELECT photos FROM fixed_assets WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL", r.RanchID, r.C.Param("assetId")).Scan(&stored); err != nil {
			return nil, err
		}
		for _, value := range values {
			key, ok := value.(string)
			if !ok {
				return nil, p.Validation()
			}
			found := false
			for _, candidate := range stored {
				if candidate == key {
					found = true
					break
				}
			}
			if !found {
				return nil, p.Validation()
			}
		}
	}
	// 报修只写故障状态和最近一次报修信息，不向操作员开放通用 PATCH。
	out, err := p.One(r.Context(), r.DB, `UPDATE fixed_assets AS a SET status='BROKEN',
		extra_json=jsonb_set(extra_json,'{last_issue}',($4::jsonb-'version') ||
			jsonb_build_object('reported_by',$5::uuid,'reported_at',clock_timestamp())),
		version=version+1,updated_at=clock_timestamp()
		WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL AND version=$3 AND status<>'DISPOSED'
		RETURNING `+assetJSON(r), r.RanchID, r.C.Param("assetId"), p.I(r.Body, "version"), p.JSON(r.Body), r.Identity.UserID)
	if err == pgx.ErrNoRows {
		return nil, p.Conflict("CONFLICT")
	}
	return out, err
}

func (s *Service) signPhoto(r *p.Request) (any, error)     { return s.signPhotoUpload(r) }
func (s *Service) completePhoto(r *p.Request) (any, error) { return s.completePhotoUpload(r) }
func photoKeys(r *p.Request) ([]string, error) {
	var keys []string
	err := r.DB.QueryRow(r.Context(), "SELECT photos FROM fixed_assets WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL", r.RanchID, r.C.Param("assetId")).Scan(&keys)
	return keys, err
}

func addPhotoKey(r *p.Request, key string) error {
	keys, err := photoKeys(r)
	if err != nil {
		return err
	}
	for _, existing := range keys {
		if existing == key {
			return nil
		}
	}
	keys = append(keys, key)
	_, err = r.DB.Exec(r.Context(), "UPDATE fixed_assets SET photos=$3::jsonb,updated_at=clock_timestamp() WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL", r.RanchID, r.C.Param("assetId"), p.JSON(keys))
	return err
}
