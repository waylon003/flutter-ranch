package ranch_zone

import p "moxton-ranch/backend/internal/platform"

func (s *Service) mapSummary(r *p.Request) (any, error) {
	result, err := p.One(r.Context(), r.DB, `SELECT jsonb_build_object(
		'zones',coalesce((SELECT jsonb_agg(q.item ORDER BY q.name,q.id) FROM (
			SELECT z.id,z.name,jsonb_build_object(
				'id',z.id,'name',z.name,'area_ha',z.area_ha,
				'target_dse_per_ha',z.target_dse_per_ha,
				'total_head',stock.head,'total_dse',stock.dse,
				'dse_per_ha',CASE WHEN z.area_ha>0 THEN stock.dse/z.area_ha END,
				'last_grazed_at',CASE WHEN stock.head=0 THEN (SELECT max(event_date)::text FROM livestock_movements
					WHERE ranch_id=z.ranch_id AND from_zone_id=z.id) END,
				'zone_withholding_until',(SELECT max(greatest(whp_expires_at,esi_expires_at))::text FROM inventory_applications
					WHERE ranch_id=z.ranch_id AND target_type='ZONE' AND target_id=z.id AND greatest(whp_expires_at,esi_expires_at)>=CURRENT_DATE),
				'flocks',stock.flocks) AS item
			FROM zones z CROSS JOIN LATERAL (
				SELECT coalesce(sum(f.quantity),0) head,coalesce(sum(f.quantity*f.dse_per_head),0) dse,
					coalesce(jsonb_agg(jsonb_build_object(
						'id',f.id,'name',f.name,'quantity',f.quantity,'dse_per_head',f.dse_per_head,
						'in_withholding',period.expires IS NOT NULL,'withholding_until',period.expires
					) ORDER BY f.name,f.id),'[]'::jsonb) flocks
				FROM flocks f CROSS JOIN LATERAL (
					SELECT max(greatest(a.whp_expires_at,a.esi_expires_at))::text expires
					FROM inventory_applications a WHERE a.ranch_id=f.ranch_id AND a.target_type='FLOCK'
					AND a.target_id=f.id AND greatest(a.whp_expires_at,a.esi_expires_at)>=CURRENT_DATE
				) period
				WHERE f.ranch_id=z.ranch_id AND f.zone_id=z.id AND f.status='active'
			) stock WHERE z.ranch_id=$1 AND z.deleted_at IS NULL
		) q),'[]'::jsonb),
		'pins',coalesce((SELECT jsonb_agg(to_jsonb(m)-'deleted_at' ORDER BY created_at DESC,id)
			FROM farm_map_pins m WHERE ranch_id=$1 AND deleted_at IS NULL AND status='ACTIVE'),'[]'::jsonb),
		'pending_transfer_tasks',coalesce((SELECT jsonb_agg(jsonb_build_object(
			'id',id,'title',title,'flock_id',target_id,'to_zone_id',to_zone_id,'assignee_user_id',assignee_user_id,
			'planned_date',planned_date,'status',status) ORDER BY planned_date,created_at,id)
			FROM farm_tasks WHERE ranch_id=$1 AND deleted_at IS NULL AND status IN ('TODO','IN_PROGRESS')
			AND target_type='FLOCK' AND to_zone_id IS NOT NULL),'[]'::jsonb),
		'devices',coalesce((SELECT jsonb_agg(jsonb_build_object(
			'id',d.id,'name',d.name,'product_type',d.product_type,'status',d.status,'zone_id',d.zone_id,'online',d.status='active')
			ORDER BY d.name,d.id)
			FROM devices d JOIN zones z ON z.ranch_id=d.ranch_id AND z.id=d.zone_id AND z.deleted_at IS NULL
			WHERE d.ranch_id=$1 AND d.unbound_at IS NULL AND d.status='active'),'[]'::jsonb),
		'recent_transfers',coalesce((SELECT jsonb_agg(jsonb_build_object(
			'id',m.id,'from_zone_id',m.from_zone_id,'to_zone_id',m.to_zone_id,
			'flock_id',m.flock_id,'flock_name',f.name,'headcount_delta',m.headcount_delta,
			'source_ref_type',m.source_ref_type,'source_ref_id',m.source_ref_id,'source_ref_key',m.source_ref_key,
			'event_date',m.event_date,'created_at',m.created_at)
			ORDER BY m.created_at DESC,m.id)
			FROM livestock_movements m JOIN flocks f ON f.ranch_id=m.ranch_id AND f.id=m.flock_id
			WHERE m.ranch_id=$1 AND m.to_zone_id IS NOT NULL AND m.created_at BETWEEN now()-interval '72 hours' AND now()),'[]'::jsonb))`, r.RanchID)
	return result, err
}
