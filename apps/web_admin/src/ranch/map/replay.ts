import type { Point } from '../workspace'
import { pointInPolygon } from '../zoneColors'

export function interpolate(a: Point, b: Point, t: number): Point {
  return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]
}

// 闭合经纬度外环。沿较长的边合并重叠段，兼容反向绘制及一侧围栏多出的顶点。
export function sharedGate(a: Point[], b: Point[]): Point | null {
  let gate: Point | null = null
  let longest = 0
  function scan(first: Point[], second: Point[]) {
    for (let i = 1; i < first.length; i++) {
      const start = first[i - 1]
      const end = first[i]
      const cos = Math.cos(start[1] * Math.PI / 180)
      const dx = (end[0] - start[0]) * cos
      const dy = end[1] - start[1]
      const length = Math.hypot(dx, dy)
      if (length <= longest || length < 1e-8) continue
      const spans: Point[] = []
      function along(point: Point) {
        const x = (point[0] - start[0]) * cos
        const y = point[1] - start[1]
        if (Math.abs(dx * y - dy * x) > length * 0.000005) return null
        return (dx * x + dy * y) / length
      }
      for (let j = 1; j < second.length; j++) {
        const p = along(second[j - 1])
        const q = along(second[j])
        if (p == null || q == null) continue
        const left = Math.max(0, Math.min(p, q))
        const right = Math.min(length, Math.max(p, q))
        if (right - left > 1e-8) spans.push([left, right])
      }
      let lo = 0
      let hi = -1
      for (const [left, right] of spans.sort((p, q) => p[0] - q[0])) {
        if (left > hi + 1e-8) lo = left
        hi = Math.max(hi, right)
        if (hi - lo > longest) {
          longest = hi - lo
          gate = interpolate(start, end, (lo + hi) / (2 * length))
        }
      }
    }
  }
  scan(a, b)
  scan(b, a)
  return gate
}

// 点阵仅表示移动方向和聚散程度，大群也限制点数。经纬度锚点随缩放、拖动重新投影。
export function flockPoints(center: Point, gate: Point, ring: Point[], count: number): Point[] {
  const radius = Math.hypot(center[0] - gate[0], center[1] - gate[1]) * 0.45
  return Array.from({ length: count }, (_, index) => {
    const angle = index * 2.4
    for (let r = radius * Math.sqrt((index + 1) / count); r > 1e-8; r *= 0.7) {
      const point: Point = [center[0] + Math.cos(angle) * r, center[1] + Math.sin(angle) * r]
      if (pointInPolygon(point, ring)) return point
    }
    return center
  })
}

export function flockFrame(start: Point[], end: Point[], gate: Point, progress: number) {
  let passed = 0
  const dots = start.map((point, i) => {
    const delay = (i + 0.5) / start.length * 0.38
    const t = Math.max(0, Math.min(1, (progress - delay) / 0.62))
    const phase = t * t * (3 - 2 * t)
    if (phase < 0.5) return interpolate(point, gate, phase * 2)
    passed++
    return interpolate(gate, end[i], phase * 2 - 1)
  })
  return { dots, fraction: passed / dots.length }
}
