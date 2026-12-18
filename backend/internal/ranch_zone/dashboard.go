package ranch_zone

import p "moxton-ranch/backend/internal/platform"

// Dashboard 在一个快照中汇总，羊只按身份计数，场次保留采集版固件的空计数。
func Dashboard(r *p.Request) (any, error) {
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
	)
	SELECT jsonb_build_object(
	  'ranch_id', $1::uuid,
	  'zone_count', (SELECT count(*) FROM zones WHERE ranch_id=$1),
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
	)`, r.RanchID)
}
