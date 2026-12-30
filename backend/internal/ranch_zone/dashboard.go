package ranch_zone

import p "moxton-ranch/backend/internal/platform"

// Dashboard 在一个快照中汇总，羊只按身份计数，场次保留采集版固件的空计数。
func Dashboard(r *p.Request) (any, error) {
	canReadTasks := r.Perms.Allows(p.PermReq{Module: "task", MinLevel: "read"})
	canReadFinance := r.Perms.Allows(p.PermReq{Module: "finance", MinLevel: "read"})
	var assignee *string
	if r.Perms.Task.Scope == "assigned_only" {
		assignee = &r.Identity.UserID
	}
	return p.One(r.Context(), r.DB, `
	WITH wool AS (
	  SELECT (received_at AT TIME ZONE 'UTC')::date AS day, animal_id,board_record,
	         (board_record #>> '{stats,mean}')::numeric AS mean
	  FROM wool_records WHERE ranch_id=$1 AND received_at >= now()-interval '30 days'
	), daily AS (
	  SELECT day AS date, count(*) AS record_count, avg(mean) AS mean_um FROM wool GROUP BY day
	), recent AS (
	  SELECT d.id AS device_id, d.name AS device_name, s.key AS id,
	         (s.value->>'started_at_ms')::bigint AS started_at_ms,
	         (s.value->>'ended_at_ms')::bigint AS ended_at_ms, s.value->'total' AS total
	  FROM devices d, jsonb_each(d.camera_sessions) s
	  WHERE d.ranch_id=$1 AND d.product_type='ai_camera'
	  ORDER BY started_at_ms DESC, s.key DESC LIMIT 10
	), inventory AS (
	  SELECT count(*) FILTER (WHERE low_stock_threshold IS NOT NULL AND remaining_qty <= low_stock_threshold) AS low_stock,
	         count(*) FILTER (WHERE expiry_date IS NOT NULL AND expiry_date <= CURRENT_DATE + 30) AS expiring
	  FROM farm_inventories WHERE ranch_id=$1 AND is_active
	), tasks AS (
	  SELECT count(*) AS pending, count(*) FILTER (WHERE planned_date < CURRENT_DATE) AS overdue
	  FROM farm_tasks
	  WHERE $2 AND ranch_id=$1 AND deleted_at IS NULL AND status IN ('TODO','IN_PROGRESS')
	    AND ($3::uuid IS NULL OR assignee_user_id=$3)
	)
	SELECT jsonb_build_object(
	  'ranch_id', $1::uuid,
	  'zone_count', (SELECT count(*) FROM zones WHERE ranch_id=$1 AND deleted_at IS NULL),
	  'low_stock_inventory_count', inventory.low_stock,
	  'expiring_inventory_count', inventory.expiring,
	  'withholding_flock_count', (SELECT count(*) FROM flocks f
	    WHERE f.ranch_id=$1 AND f.status='active' AND EXISTS (
	      SELECT 1 FROM inventory_applications a
	      WHERE a.ranch_id=f.ranch_id AND a.target_type='FLOCK' AND a.target_id=f.id
	        AND greatest(coalesce(a.whp_expires_at,'0001-01-01'::date),
	                     coalesce(a.esi_expires_at,'0001-01-01'::date)) >= CURRENT_DATE)),
	  'broken_asset_count', (SELECT count(*) FROM fixed_assets WHERE ranch_id=$1 AND deleted_at IS NULL AND status='BROKEN'),
	  'pending_task_count', CASE WHEN $2 THEN tasks.pending END,
	  'overdue_task_count', CASE WHEN $2 THEN tasks.overdue END,
	  'pending_finance_tx_count', CASE WHEN $4 THEN (
	    SELECT count(*) FROM finance_transactions t
	    LEFT JOIN finance_accounts a ON a.ranch_id=t.ranch_id AND a.id=t.account_id
	    WHERE t.ranch_id=$1 AND t.deleted_at IS NULL AND t.status='PENDING_REVIEW'
	      AND ($5 OR a.section IS DISTINCT FROM 'LABOUR')) END,
	  'flock_count', (SELECT count(*) FROM flocks WHERE ranch_id=$1),
	  'sheep_count', (SELECT count(*) FROM sheep s WHERE ranch_id=$1 AND `+p.VisibleSheepSQL+`),
	  'inactive_device_count', (SELECT count(*) FROM devices WHERE ranch_id=$1 AND status='inactive' AND unbound_at IS NULL),
      'attention_flock_count', (SELECT count(*) FROM flocks WHERE ranch_id=$1 AND health_status IN ('attention','quarantine')),
      'active_devices', (SELECT jsonb_build_object(
	    'wool_analyzer', count(*) FILTER (WHERE product_type='wool_analyzer'),
	    'ai_camera', count(*) FILTER (WHERE product_type='ai_camera'),
	    'rfid_printer', count(*) FILTER (WHERE product_type='rfid_printer'))
	    FROM devices WHERE ranch_id=$1 AND status='active' AND unbound_at IS NULL),
	  'wool_records_30d', (SELECT count(*) FROM wool),
	  'temporary_count_30d',(SELECT count(*) FROM wool WHERE `+p.TemporarySQL+`),
 'animal_count_30d',(SELECT count(DISTINCT animal_id) FROM wool WHERE `+p.TaggedSQL+`),
 'mean_um_30d', (SELECT avg(mean) FROM wool),
	  'wool_trend', COALESCE((SELECT jsonb_agg(daily ORDER BY date) FROM daily),'[]'),
	  'camera_archives', COALESCE((SELECT jsonb_agg(jsonb_build_object(
	    'device_id', id, 'device_name', name) ORDER BY name,id)
	    FROM devices WHERE ranch_id=$1 AND product_type='ai_camera' AND camera_sessions <> '{}'::jsonb),'[]'),
	  'recent_camera_sessions', COALESCE((SELECT jsonb_agg(recent ORDER BY started_at_ms DESC,id DESC) FROM recent),'[]')
	) FROM inventory CROSS JOIN tasks`, r.RanchID, canReadTasks, assignee, canReadFinance, r.Perms.CanSeeFinanceSensitive())
}
