package ranch_zone

import p "moxton-ranch/backend/internal/platform"

func (s *Service) mapSummary(r *p.Request) (any, error) {
	result, err := p.One(r.Context(), r.DB, `SELECT jsonb_build_object(
		'zones',coalesce((SELECT jsonb_agg(q.item ORDER BY q.name,q.id) FROM (
			SELECT z.id,z.name,jsonb_build_object(
				'id',z.id,'name',z.name,'area_ha',z.area_ha,
				'total_head',coalesce((SELECT sum(f.quantity) FROM flocks f WHERE f.ranch_id=z.ranch_id AND f.zone_id=z.id AND f.status='active'),0),
				'total_dse',coalesce((SELECT sum(f.quantity*f.dse_per_head) FROM flocks f WHERE f.ranch_id=z.ranch_id AND f.zone_id=z.id AND f.status='active'),0),
				'dse_per_ha',CASE WHEN z.area_ha>0 THEN coalesce((SELECT sum(f.quantity*f.dse_per_head) FROM flocks f WHERE f.ranch_id=z.ranch_id AND f.zone_id=z.id AND f.status='active'),0)/z.area_ha ELSE NULL END,
				'flocks',coalesce((SELECT jsonb_agg(jsonb_build_object('id',f.id,'name',f.name,'quantity',f.quantity,'dse_per_head',f.dse_per_head,
					'in_withholding',EXISTS(SELECT 1 FROM inventory_applications a WHERE a.ranch_id=f.ranch_id AND a.target_type='FLOCK' AND a.target_id=f.id AND greatest(coalesce(a.whp_expires_at,'0001-01-01'::date),coalesce(a.esi_expires_at,'0001-01-01'::date))>=CURRENT_DATE),
					'withholding_until',(SELECT max(greatest(coalesce(a.whp_expires_at,'0001-01-01'::date),coalesce(a.esi_expires_at,'0001-01-01'::date)))::text FROM inventory_applications a WHERE a.ranch_id=f.ranch_id AND a.target_type='FLOCK' AND a.target_id=f.id AND greatest(coalesce(a.whp_expires_at,'0001-01-01'::date),coalesce(a.esi_expires_at,'0001-01-01'::date))>=CURRENT_DATE)) ORDER BY f.name,f.id)
					FROM flocks f WHERE f.ranch_id=z.ranch_id AND f.zone_id=z.id AND f.status='active'),'[]'::jsonb)) AS item
			FROM zones z WHERE z.ranch_id=$1 AND z.deleted_at IS NULL
		) q),'[]'::jsonb),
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
