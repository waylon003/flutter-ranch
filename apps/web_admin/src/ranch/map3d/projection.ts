import type { Point, Zone } from '../workspace'
import { visualCenter } from '../zoneColors'

const metresPerDegree = (Math.PI * 6371008.8) / 180
export const fieldOfView = 40

function bounds(points: Point[]) {
  let left = Infinity,
    right = -Infinity,
    top = Infinity,
    bottom = -Infinity
  for (const [x, z] of points) {
    left = Math.min(left, x)
    right = Math.max(right, x)
    top = Math.min(top, z)
    bottom = Math.max(bottom, z)
  }
  const width = right - left,
    depth = bottom - top
  return { x: (left + right) / 2, z: (top + bottom) / 2, width, depth, radius: Math.hypot(width, depth) / 2 }
}

export type Bounds = ReturnType<typeof bounds>

export function createProjection(zones: Zone[], home: Point) {
  const rings = new Map<string, Point[]>()
  for (const zone of zones) {
    const points = zone.boundary_geojson?.coordinates[0] ?? []
    const last = points.at(-1)
    const ring = last && last[0] === points[0][0] && last[1] === points[0][1] ? points.slice(0, -1) : points
    if (ring.length >= 3 && ring.every(([x, z]) => Number.isFinite(x) && Number.isFinite(z)))
      rings.set(zone.id, ring)
  }
  const all = Array.from(rings.values()).flat()
  const origin = bounds(all.length ? all : [home])
  const eastScale = metresPerDegree * Math.cos((origin.z * Math.PI) / 180)
  // 相机从南侧向北看，北方对应世界坐标 -Z。
  const project = ([lng, lat]: Point): Point => [(lng - origin.x) * eastScale, (origin.z - lat) * metresPerDegree]
  for (const [id, ring] of rings) rings.set(id, ring.map(project))
  const extent = bounds(
    all.length
      ? all.map(project)
      : [
          [-250, -250],
          [250, 250],
        ],
  )
  const getZoneBounds = (zone: Zone) => {
    const ring = rings.get(zone.id)
    return ring ? bounds(ring) : extent
  }
  const getZoneCenter = (zone: Zone): Point => {
    const ring = rings.get(zone.id)
    return ring ? visualCenter(ring) : [0, 0]
  }
  return { rings, origin, project, extent, radius: Math.max(1, extent.radius), getZoneBounds, getZoneCenter }
}

// 45° 俯视时，近端边缘比中心更接近相机。按近端的有效视宽、视高留出工具条空间。
export function cameraDistance(box: Bounds, aspect: number) {
  const nearEdge = (box.depth * Math.SQRT1_2) / 2
  const halfHeight = Math.max(nearEdge / 0.69, box.width / (2 * aspect * 0.86))
  return nearEdge + halfHeight / Math.tan((fieldOfView * Math.PI) / 360)
}
