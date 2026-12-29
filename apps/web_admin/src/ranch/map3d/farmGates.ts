import {
  BoxGeometry,
  Color,
  Group,
  InstancedMesh,
  MathUtils,
  MeshStandardMaterial,
  Object3D,
  type Vector3,
} from 'three'
import type { Point } from '../workspace'
import type { Terrain } from './terrain'

export const tripMs = 8500
// 半门宽覆盖编队最外侧的横移、摆动、半个身长和门柱余量。
export const gateClearance = 1.38

type Passage = {
  points: Vector3[]
  lengths: number[]
  length: number
  tail: number
  gateRanges: Gap[]
  period: number
  elapsed: (time: number) => number
}
type Visit = { team: Passage; enter: number; exit: number }
type Opening = { low: number; high: number; visits: Visit[] }
type FenceAxis = {
  x: number
  z: number
  dx: number
  dz: number
  spans: { start: number; end: number; gaps: Gap[] }[]
}
export type Gap = [number, number]

// 同一直线的两侧围栏共用一组门。每条边保留自己的方向和长度，以便切掉原有木桩和铁丝。
function fenceAxes(rings: Map<string, Point[]>, tolerance: number) {
  const axes: FenceAxis[] = []
  const cuts = new Map<string, Gap[][]>()
  for (const [id, ring] of rings) {
    const gaps: Gap[][] = ring.map(() => [])
    cuts.set(id, gaps)
    for (let i = 0; i < ring.length; i++) {
      const [x, z] = ring[i],
        [u, v] = ring[(i + 1) % ring.length]
      const length = Math.hypot(u - x, v - z)
      if (length <= tolerance) continue
      let axis = axes.find(
        (a) =>
          Math.abs((x - a.x) * a.dz - (z - a.z) * a.dx) <= tolerance &&
          Math.abs((u - a.x) * a.dz - (v - a.z) * a.dx) <= tolerance,
      )
      if (!axis) {
        axis = { x, z, dx: (u - x) / length, dz: (v - z) / length, spans: [] }
        axes.push(axis)
      }
      const { x: ox, z: oz, dx, dz } = axis
      axis.spans.push({
        start: (x - ox) * dx + (z - oz) * dz,
        end: (u - ox) * dx + (v - oz) * dz,
        gaps: gaps[i],
      })
    }
  }
  return { axes, cuts }
}

// 将路径裁到围栏两侧的安全带内。斜穿或在门口转向时，门宽覆盖整段队形而非单个交点。
function crossings(axis: FenceAxis, team: Passage, openings: Opening[]) {
  const { points, lengths, length, tail } = team
  const { x, z, dx, dz } = axis
  const clearance = length * gateClearance
  const ms = tripMs / (lengths[lengths.length - 1] + tail)
  let first = Infinity,
    last = 0,
    low = Infinity,
    high = -Infinity
  let crosses = false
  for (let i = 1; i < points.length; i++) {
    const a = points[i - 1],
      b = points[i]
    const d0 = (a.x - x) * dz - (a.z - z) * dx,
      d1 = (b.x - x) * dz - (b.z - z) * dx
    if (Math.min(d0, d1) > clearance || Math.max(d0, d1) < -clearance) continue
    const s0 = (a.x - x) * dx + (a.z - z) * dz,
      s1 = (b.x - x) * dx + (b.z - z) * dz
    const t0 = Math.abs(d0) <= clearance ? 0 : (Math.sign(d0) * clearance - d0) / (d1 - d0)
    const t1 = Math.abs(d1) <= clearance ? 1 : (Math.sign(d1) * clearance - d0) / (d1 - d0)
    const u = s0 + (s1 - s0) * t0,
      v = s0 + (s1 - s0) * t1
    const segment = lengths[i] - lengths[i - 1]
    first = Math.min(first, lengths[i - 1] + segment * t0)
    last = lengths[i - 1] + segment * t1
    low = Math.min(low, u - clearance, v - clearance)
    high = Math.max(high, u + clearance, v + clearance)
    if (d0 * d1 <= 0 && d0 !== d1) {
      const at = s0 + ((s1 - s0) * d0) / (d0 - d1)
      crosses ||= axis.spans.some(
        ({ start, end }) => at >= Math.min(start, end) - clearance && at <= Math.max(start, end) + clearance,
      )
    }
    if (Math.abs(d1) <= clearance && i + 1 < points.length) continue
    if (crosses) {
      team.gateRanges.push([first, last + tail])
      openings.push({ low, high, visits: [{ team, enter: first * ms, exit: (last + tail) * ms }] })
    }
    first = low = Infinity
    high = -Infinity
    crosses = false
  }
}

// 首尾时刻均来自小队的同一里程时钟，包含轮换的空档和跨循环的开关门过程。
function openingAt(visit: Visit, time: number) {
  const { team, enter, exit } = visit
  const t = team.elapsed(time)
  if (t >= enter && t <= exit) return 1
  const until = t < enter ? enter - t : enter + team.period - t
  const since = t > exit ? t - exit : t + team.period - exit
  return Math.max(1 - MathUtils.smoothstep(until, 0, 900), 1 - MathUtils.smoothstep(since, 120, 1720))
}

// 镀锌双扇平移门。门柱、导轮和两扇带斜撑的管框分别合批，只移动门扇父节点。
function slidingGate(axis: FenceAxis, opening: Opening, span: Gap, terrain: Terrain, radius: number) {
  const { visits } = opening
  const low = Math.max(span[0], opening.low),
    high = Math.min(span[1], opening.high)
  const mid = (low + high) / 2,
    half = (high - low) / 2
  const height = Math.min(1.45, radius * 0.023, half * 0.6)
  const root = new Group()
  root.position.set(axis.x + mid * axis.dx, 0, axis.z + mid * axis.dz)
  root.rotation.y = -Math.atan2(axis.dz, axis.dx)
  function ground(localX: number, localZ = 0) {
    return terrain.sampleTerrainHeight(
      root.position.x + axis.dx * localX - axis.dz * localZ,
      root.position.z + axis.dz * localX + axis.dx * localZ,
    )
  }
  const steel = new MeshStandardMaterial({ metalness: 0.34, roughness: 0.48 })
  const tube = new BoxGeometry()
  const part = new Object3D()
  const dark = new Color('#48534f'),
    zinc = new Color('#cfdbda'),
    reflector = new Color('#ffc052')
  function batch(count: number) {
    const mesh = new InstancedMesh(tube, steel, count)
    mesh.receiveShadow = true
    root.add(mesh)
    return mesh
  }
  function bar(
    mesh: InstancedMesh,
    i: number,
    x: number,
    y: number,
    z: number,
    w: number,
    h: number,
    d: number,
    color = zinc,
    angle = 0,
  ) {
    part.position.set(x, y, z)
    part.rotation.z = angle
    part.scale.set(w, h, d)
    part.updateMatrix()
    mesh.setMatrixAt(i, part.matrix)
    mesh.setColorAt(i, color)
  }
  // 靠近拐角时，两扇门沿错开的导轨向同一侧叠放。拐角也在通道内时不竖门柱。
  const left = low - span[0],
    right = span[1] - high
  const stack = Math.min(left, right) > half + height * 0.1 || left === right ? 0 : left > right ? -1 : 1
  const posts = batch(8)
  posts.castShadow = true
  posts.count = 0
  const leaves: InstancedMesh[] = []
  for (const side of [-1, 1]) {
    const x = side * half,
      y = ground(x)
    if ((side < 0 ? left : right) > 0) {
      bar(posts, posts.count++, x, y + height * 0.52, 0, height * 0.16, height * 1.22, height * 0.16, dark)
      bar(posts, posts.count++, x, y + height * 1.14, 0, height * 0.19, height * 0.05, height * 0.19)
      for (let j = 0; j < 2; j++)
        bar(
          posts,
          posts.count++,
          x,
          y + height * (0.22 + j * 0.58),
          height * 0.1,
          height * 0.19,
          height * 0.08,
          height * (stack ? 0.42 : 0.27),
          dark,
        )
    }
    const leaf = batch(10)
    const width = half - height * 0.04,
      rise = height * 0.82
    for (let j = 0; j < 5; j++) {
      const thickness = height * (j === 0 || j === 4 ? 0.065 : 0.038)
      bar(leaf, j, 0, height * 0.13 + (rise * j) / 4, 0, width, thickness, thickness)
    }
    for (let j = 0; j < 3; j++)
      bar(leaf, 5 + j, ((j - 1) * width) / 2, height * 0.54, 0, height * 0.055, rise, height * 0.055)
    bar(
      leaf,
      8,
      0,
      height * 0.54,
      0,
      Math.hypot(width, rise),
      height * 0.042,
      height * 0.042,
      zinc,
      -side * Math.atan2(rise, width),
    )
    bar(
      leaf,
      9,
      -side * (width / 2 - height * 0.08),
      height * 0.94,
      0,
      height * 0.15,
      height * 0.1,
      height * 0.09,
      reflector,
    )
    leaves.push(leaf)
  }
  let previous = -1
  function animate(time: number) {
    let open = 0
    for (let i = 0; i < visits.length && open < 1; i++) open = Math.max(open, openingAt(visits[i], time))
    if (open === previous) return
    previous = open
    for (let i = 0; i < 2; i++) {
      const leaf = leaves[i]
      const side = i === 0 ? -1 : 1
      const railZ = height * (stack === -side ? 0.28 : 0.16)
      // 短边和相邻门洞之间没有足够的侧移空间时，门扇伸缩收拢，不侵入另一条通道。
      const direction = stack || side
      const room = direction < 0 ? left : right
      const travel = Math.min(half, Math.max(0, room - height * 0.1))
      const width = MathUtils.lerp(half, travel, open)
      leaf.visible = width > half * 0.001
      if (!leaf.visible) continue
      const x = MathUtils.lerp(
        side * half * 0.5,
        direction * (half + travel * 0.5 + Math.min(room, height * 0.1)),
        open,
      )
      const a = ground(x - width * 0.5, railZ),
        b = ground(x + width * 0.5, railZ)
      leaf.position.set(x, Math.max((a + b) / 2, ground(x, railZ)), railZ)
      leaf.rotation.z = Math.atan2(b - a, width)
      leaf.scale.x = Math.hypot(width, b - a) / half
    }
  }
  return { root, animate }
}

export function planGates(rings: Map<string, Point[]>, teams: Passage[], terrain: Terrain, radius: number) {
  const gates: ReturnType<typeof slidingGate>[] = []
  if (!teams.length) return { gates, cuts: new Map<string, Gap[][]>() }
  const { axes, cuts } = fenceAxes(rings, radius * 1e-5)
  for (const axis of axes) {
    const openings: Opening[] = []
    for (const team of teams) crossings(axis, team, openings)
    if (!openings.length) continue
    // 共线围栏可能不相连。按实际连续的围栏长度截断，不能把中间的空地也封住。
    const spans: Gap[] = []
    for (const { start, end } of axis.spans
      .slice()
      .sort((a, b) => Math.min(a.start, a.end) - Math.min(b.start, b.end))) {
      const last = spans.at(-1)
      const low = Math.min(start, end),
        high = Math.max(start, end)
      if (last && low <= last[1] + radius * 1e-5) last[1] = Math.max(high, last[1])
      else spans.push([low, high])
    }
    openings.sort((a, b) => a.low - b.low)
    let previousEnd = -Infinity
    for (let i = 0; i < openings.length; i++) {
      const gate = openings[i]
      // 重叠门洞只建一扇门，所有经过这里的小队都离开后才允许关闭。
      while (i + 1 < openings.length && openings[i + 1].low <= gate.high + Math.min(0.8, radius * 0.008)) {
        const next = openings[++i]
        gate.high = Math.max(gate.high, next.high)
        gate.visits.push(...next.visits)
      }
      for (const { start, end, gaps } of axis.spans) {
        const a = (gate.low - start) / (end - start),
          b = (gate.high - start) / (end - start)
        const from = Math.max(0, Math.min(a, b)),
          to = Math.min(1, Math.max(a, b))
        if (from < to) gaps.push([from, to])
      }
      for (const span of spans) {
        if (gate.high <= span[0] || gate.low >= span[1]) continue
        const nextStart = openings[i + 1]?.low ?? Infinity
        const track: Gap = [
          Math.max(span[0], (previousEnd + gate.low) / 2),
          Math.min(span[1], (gate.high + nextStart) / 2),
        ]
        gates.push(slidingGate(axis, gate, track, terrain, radius))
      }
      previousEnd = gate.high
    }
  }
  return { gates, cuts }
}
