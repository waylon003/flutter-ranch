import { area } from '../geometry'
import { ZONE_PALETTE, zoneColorMap } from '../zoneColors'
import type { Enterprise, Zone } from '../workspace'
import type { MapColorMode, MapSummaryTransfer, MapSummaryZone } from './types'

export interface ColorLegendItem {
  key: string
  label: string
  color: string
  dashed?: boolean
}

export const LAND_USE_COLORS: Record<string, string> = {
  PASTURE: '#3FB97A',
  CROP: '#E8B838',
  FODDER: '#79C753',
  YARD: '#7E8B99',
  OTHER: '#9E86D8',
}

const ENTERPRISE_CATEGORY_COLORS: Record<string, string> = {
  SHEEP: '#F39A50',
  CATTLE: '#E05A47',
  CROP: '#5BD196',
  FODDER: '#A8D85B',
  PASTURE: '#4FD1D9',
  OVERHEAD: '#B58BFF',
}

export const UNASSIGNED_COLOR = '#8C8984'

export const STOCKING_TIERS = [
  { key: 'empty', min: 0, max: 0, color: '#60A5FA', labelKey: 'mapHeatEmpty' },
  { key: 'low', min: 0.0001, max: 8, color: '#4ADE80', labelKey: 'mapHeatLow' },
  { key: 'moderate', min: 8, max: 15, color: '#FACC15', labelKey: 'mapHeatModerate' },
  { key: 'high', min: 15, max: 22, color: '#FB923C', labelKey: 'mapHeatHigh' },
  { key: 'heavy', min: 22, max: Number.POSITIVE_INFINITY, color: '#EF4444', labelKey: 'mapHeatHeavy' },
] as const

export function effectiveZoneAreaHa(zone: Zone, summary?: MapSummaryZone): number | null {
  if (summary?.area_ha != null && summary.area_ha > 0) return Number(summary.area_ha)
  if (zone.area_ha != null && zone.area_ha > 0) return Number(zone.area_ha)
  const ring = zone.boundary_geojson?.coordinates[0]
  if (ring && ring.length >= 4) {
    const computed = area(ring.slice(0, -1)) / 10000
    if (computed > 0) return computed
  }
  return null
}

export function effectiveDsePerHa(zone: Zone, summary?: MapSummaryZone): number | null {
  if (summary?.dse_per_ha != null && Number.isFinite(Number(summary.dse_per_ha))) {
    return Number(summary.dse_per_ha)
  }
  const areaHa = effectiveZoneAreaHa(zone, summary)
  if (!areaHa || areaHa <= 0) return null
  const totalDse = summary ? Number(summary.total_dse || 0) : 0
  return totalDse / areaHa
}

export function stockingHeatColor(dsePerHa: number | null): string {
  if (dsePerHa == null || !Number.isFinite(dsePerHa)) return UNASSIGNED_COLOR
  if (dsePerHa <= 0) return STOCKING_TIERS[0].color
  if (dsePerHa < 8) return STOCKING_TIERS[1].color
  if (dsePerHa < 15) return STOCKING_TIERS[2].color
  if (dsePerHa < 22) return STOCKING_TIERS[3].color
  return STOCKING_TIERS[4].color
}

export function stockingTierTone(dsePerHa: number | null): 'neutral' | 'info' | 'success' | 'warning' | 'danger' {
  if (dsePerHa == null || !Number.isFinite(dsePerHa)) return 'neutral'
  if (dsePerHa <= 0) return 'info'
  if (dsePerHa < 15) return 'success'
  if (dsePerHa < 22) return 'warning'
  return 'danger'
}

// event_date 是牧场业务日期，离线补传时不能用上传时间计算休牧天数。
export function restDaysByZone(transfers: MapSummaryTransfer[], today: string) {
  const latest = new Map<string, number>()
  const now = Date.parse(today)
  for (const tr of transfers) {
    if (!tr.from_zone_id || tr.from_zone_id === tr.to_zone_id) continue
    const day = Date.parse(tr.event_date.slice(0, 10))
    if (!Number.isFinite(day) || day > now) continue
    latest.set(tr.from_zone_id, Math.max(day, latest.get(tr.from_zone_id) ?? day))
  }
  const days = new Map<string, number>()
  for (const [id, day] of latest) days.set(id, Math.floor((now - day) / 86400000))
  return days
}

export function pressureColor(dse: number | null): string | null {
  const tone = stockingTierTone(dse)
  return tone === 'warning' || tone === 'danger' ? stockingHeatColor(dse) : null
}

export function enterpriseColorMap(enterprises: Enterprise[]): Record<string, string> {
  const used = new Set<string>()
  const out: Record<string, string> = {}
  const sorted = [...enterprises].sort((a, b) => a.name.localeCompare(b.name))
  let paletteIdx = 0
  for (const ent of sorted) {
    const preferred = ENTERPRISE_CATEGORY_COLORS[ent.category]
    if (preferred && !used.has(preferred)) {
      out[ent.id] = preferred
      used.add(preferred)
    } else {
      let candidate = ZONE_PALETTE[paletteIdx % ZONE_PALETTE.length]
      let guard = 0
      while (used.has(candidate) && guard < ZONE_PALETTE.length) {
        paletteIdx += 1
        candidate = ZONE_PALETTE[paletteIdx % ZONE_PALETTE.length]
        guard += 1
      }
      out[ent.id] = candidate
      used.add(candidate)
      paletteIdx += 1
    }
  }
  return out
}

export function computeZoneColors(
  mode: MapColorMode,
  zones: Zone[],
  enterprises: Enterprise[],
  summaryByZone: Record<string, MapSummaryZone>,
): Record<string, string> {
  if (mode === 'zone') return zoneColorMap(zones)
  if (mode === 'enterprise') {
    const entColors = enterpriseColorMap(enterprises)
    const out: Record<string, string> = {}
    for (const z of zones) {
      out[z.id] = z.enterprise_id ? entColors[z.enterprise_id] ?? UNASSIGNED_COLOR : UNASSIGNED_COLOR
    }
    return out
  }
  if (mode === 'land_use') {
    const out: Record<string, string> = {}
    for (const z of zones) {
      out[z.id] = LAND_USE_COLORS[z.land_use ?? 'PASTURE'] ?? LAND_USE_COLORS.OTHER
    }
    return out
  }
  const out: Record<string, string> = {}
  for (const z of zones) {
    out[z.id] = stockingHeatColor(effectiveDsePerHa(z, summaryByZone[z.id]))
  }
  return out
}

export function buildColorLegend(
  mode: MapColorMode,
  enterprises: Enterprise[],
  zones: Zone[],
  t: (key: string) => string,
): ColorLegendItem[] {
  if (mode === 'zone') return []
  if (mode === 'enterprise') {
    const entColors = enterpriseColorMap(enterprises)
    const usedEntIds = new Set(zones.map(z => z.enterprise_id).filter((v): v is string => !!v))
    const items: ColorLegendItem[] = enterprises
      .filter(e => e.is_active || usedEntIds.has(e.id))
      .map(e => ({
        key: e.id,
        label: e.name,
        color: entColors[e.id] ?? UNASSIGNED_COLOR,
      }))
    if (zones.some(z => !z.enterprise_id) || !items.length) {
      items.push({ key: 'unassigned', label: t('unassigned'), color: UNASSIGNED_COLOR })
    }
    return items
  }
  if (mode === 'land_use') {
    return (['PASTURE', 'CROP', 'FODDER', 'YARD', 'OTHER'] as const).map(code => ({
      key: code,
      label: t('landUse_' + code),
      color: LAND_USE_COLORS[code],
    }))
  }
  return [
    ...STOCKING_TIERS.map(tier => ({
      key: tier.key,
      label: t(tier.labelKey),
      color: tier.color,
    })),
    { key: 'unknown', label: t('mapHeatNoArea'), color: UNASSIGNED_COLOR, dashed: true },
  ]
}
