import type { Point } from './workspace'

/**
 * 与 Flutter App (MoxtonColors.zonePalette) 1:1 同步的高对比度分区调色板。
 */
export const ZONE_PALETTE = [
  '#F39A50', // Brand Amber Orange
  '#4DA6FF', // Sky Blue
  '#5BD196', // Emerald Green
  '#E8C547', // Warm Gold
  '#B58BFF', // Soft Violet
  '#4FD1D9', // Cyan Teal
  '#FF7B89', // Coral Rose
  '#A8D85B', // Lime Meadow
] as const

export function zoneColor(zoneId: string, allZoneIds: string[]): string {
  const unique = Array.from(new Set(allZoneIds)).sort((a, b) => (a < b ? -1 : a > b ? 1 : 0))
  const idx = unique.indexOf(zoneId)
  if (idx >= 0) return ZONE_PALETTE[idx % ZONE_PALETTE.length]
  let hash = 0
  for (let i = 0; i < zoneId.length; i++) {
    hash = (hash * 31 + zoneId.charCodeAt(i)) & 0x7fffffff
  }
  return ZONE_PALETTE[hash % ZONE_PALETTE.length]
}

export function zoneColorMap(zones: { id: string }[]): Record<string, string> {
  const ids = zones.map(z => z.id)
  const out: Record<string, string> = {}
  for (const z of zones) {
    out[z.id] = zoneColor(z.id, ids)
  }
  return out
}

export function hexAlpha(hex: string, alpha: number): string {
  const clean = hex.replace('#', '')
  if (clean.length !== 6) return `rgba(243, 154, 80, ${alpha})`
  const r = Number.parseInt(clean.slice(0, 2), 16)
  const g = Number.parseInt(clean.slice(2, 4), 16)
  const b = Number.parseInt(clean.slice(4, 6), 16)
  return `rgba(${r}, ${g}, ${b}, ${alpha})`
}

export function pointInPolygon(p: Point, ring: Point[]): boolean {
  let inside = false
  for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    const [xi, yi] = ring[i]
    const [xj, yj] = ring[j]
    const intersects = (yi > p[1]) !== (yj > p[1]) &&
      p[0] < ((xj - xi) * (p[1] - yi)) / (yj - yi === 0 ? 1e-12 : yj - yi) + xi
    if (intersects) inside = !inside
  }
  return inside
}

/**
 * 与 App 端一致的多边形视觉中心算法：优先面积加权质心，凹多边形回退最长内弦中点。
 */
export function visualCenter(ring: Point[]): Point {
  if (!ring.length) return [133.7751, -25.2744]
  if (ring.length < 3) {
    return ring.reduce<Point>((acc, p) => [acc[0] + p[0] / ring.length, acc[1] + p[1] / ring.length], [0, 0])
  }
  let area2 = 0
  let cx = 0
  let cy = 0
  for (let i = 0; i < ring.length; i++) {
    const a = ring[i]
    const b = ring[(i + 1) % ring.length]
    const cross = a[0] * b[1] - b[0] * a[1]
    area2 += cross
    cx += (a[0] + b[0]) * cross
    cy += (a[1] + b[1]) * cross
  }
  if (Math.abs(area2) > 1e-14) {
    const centroid: Point = [cx / (3 * area2), cy / (3 * area2)]
    if (Number.isFinite(centroid[0]) && Number.isFinite(centroid[1]) && pointInPolygon(centroid, ring)) {
      return centroid
    }
  }
  const ys = ring.map(p => p[1])
  const midY = (Math.min(...ys) + Math.max(...ys)) / 2
  const xs: number[] = []
  for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    const a = ring[i]
    const b = ring[j]
    if ((a[1] > midY) !== (b[1] > midY)) {
      const t = (midY - a[1]) / (b[1] - a[1])
      xs.push(a[0] + t * (b[0] - a[0]))
    }
  }
  if (xs.length >= 2) {
    xs.sort((a, b) => a - b)
    let bestX = (xs[0] + xs[1]) / 2
    let bestSpan = xs[1] - xs[0]
    for (let i = 2; i + 1 < xs.length; i += 2) {
      const span = xs[i + 1] - xs[i]
      if (span > bestSpan) {
        bestSpan = span
        bestX = (xs[i] + xs[i + 1]) / 2
      }
    }
    return [bestX, midY]
  }
  return ring.reduce<Point>((acc, p) => [acc[0] + p[0] / ring.length, acc[1] + p[1] / ring.length], [0, 0])
}
