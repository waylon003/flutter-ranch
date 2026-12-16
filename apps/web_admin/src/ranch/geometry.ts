import type { Point } from './workspace'

// 单外环，编辑态不重复末尾顶点，保存时统一闭合。
const radians = Math.PI / 180
const radius = 6371008.8
export function area(points: Point[]) {
  if (points.length < 3) return 0
  let sum = 0
  for (let i = 0; i < points.length; i++) {
    const [x, y] = points[i]
    const [x2, y2] = points[(i + 1) % points.length]
    sum += (x2 - x) * radians * (Math.sin(y * radians) + Math.sin(y2 * radians))
  }
  return Math.abs(sum) * radius ** 2 / 2
}

function cross(a: Point, b: Point, c: Point) {
  return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
}
function onSegment(a: Point, b: Point, c: Point) {
  return cross(a, b, c) === 0 && (c[0] - a[0]) * (c[0] - b[0]) <= 0 && (c[1] - a[1]) * (c[1] - b[1]) <= 0
}
function intersects(a: Point, b: Point, c: Point, d: Point) {
  return onSegment(a, b, c) || onSegment(a, b, d) || onSegment(c, d, a) || onSegment(c, d, b)
    || (cross(a, b, c) * cross(a, b, d) < 0 && cross(c, d, a) * cross(c, d, b) < 0)
}

export function boundaryIssue(points: Point[]) {
  const n = points.length
  if (n === 0) return ''
  if (n > 999 || points.some(([x,y]) => !Number.isFinite(x) || !Number.isFinite(y) || Math.abs(x) > 180 || Math.abs(y) > 90)) return 'invalid'
  if (n < 3) return 'threePoints'
  for (let i = 0; i < n; i++) {
    const a = points[i], b = points[(i + 1) % n], c = points[(i + 2) % n]
    if (a[0] === b[0] && a[1] === b[1]) return 'duplicatePoint'
    if (onSegment(a, b, c) || onSegment(b, c, a)) return 'intersection'
    for (let j = i + 2; j < n; j++) {
      if (i === 0 && j === n - 1) continue
      if (intersects(a, b, points[j], points[(j + 1) % n])) return 'intersection'
    }
  }
  return area(points) > 0 ? '' : 'zeroArea'
}

// 卫星图与无影像网格共用 Web Mercator 投影。经纬度始终按 GeoJSON 顺序传输。
export function project([lng, lat]: Point): Point {
  const sin = Math.sin(Math.min(85.05112878, Math.max(-85.05112878, lat)) * radians)
  return [lng / 360 + 0.5, 0.5 - Math.log((1 + sin) / (1 - sin)) / (4 * Math.PI)]
}
export function unproject([x,y]: Point): Point {
  return [(x - 0.5) * 360, Math.atan(Math.sinh(Math.PI * (1 - 2 * y))) / radians]
}

export function distance([x,y]:Point,[u,v]:Point){
 const a=Math.sin((y-v)*radians/2)**2+Math.cos(y*radians)*Math.cos(v*radians)*Math.sin((x-u)*radians/2)**2
 const m=2*radius*Math.asin(Math.min(1,Math.sqrt(a)))
 return m>=1000?(m/1000).toFixed(2)+' km':m.toFixed(1)+' m'
}
