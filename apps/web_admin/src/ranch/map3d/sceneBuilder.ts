import {
  AdditiveBlending,
  BackSide,
  BoxGeometry,
  BufferGeometry,
  type Camera,
  Color,
  CylinderGeometry,
  DirectionalLight,
  DoubleSide,
  DynamicDrawUsage,
  Float32BufferAttribute,
  FogExp2,
  Group,
  HemisphereLight,
  IcosahedronGeometry,
  InstancedMesh,
  LineBasicMaterial,
  LineSegments,
  MathUtils,
  Mesh,
  MeshBasicMaterial,
  MeshStandardMaterial,
  NormalBlending,
  Object3D,
  Scene,
  ShaderMaterial,
  SphereGeometry,
  Texture,
  TorusGeometry,
  Vector2,
  Vector3,
} from 'three'
import type { MapTransferEdge, ZoneOverlayData } from '../map/types'
import type { Point, Zone } from '../workspace'
import { pointInPolygon } from '../zoneColors'
import { cachedRunner, loadModel, type ModelName, type ModelPart } from './assets'
import { gateClearance, planGates, tripMs, type Gap } from './farmGates'
import type { createProjection } from './projection'
import { makeTerrain, type Survey, type Terrain } from './terrain'

export type LightingMode = 'day' | 'dusk' | 'night'
type Projection = ReturnType<typeof createProjection>

const skies = {
  day: { sky: '#589fe2', fog: '#daeaff', sun: '#fff6e5', power: 2.5, elevation: 1.2, fill: 1.54 },
  dusk: { sky: '#76628c', fog: '#f5ac76', sun: '#ff9d49', power: 3.2, elevation: 0.36, fill: 1.03 },
  night: { sky: '#030920', fog: '#233d62', sun: '#8bb6ff', power: 0.89, elevation: 1.24, fill: 0.64 },
}

function skyDome() {
  const material = new ShaderMaterial({
    side: BackSide,
    depthWrite: false,
    uniforms: { zenith: { value: new Color() }, horizon: { value: new Color() }, stars: { value: 0 } },
    vertexShader: `
  varying vec3 direction;
  void main(){
    direction=position;
    gl_Position=projectionMatrix*vec4(mat3(viewMatrix)*position,1.);
    gl_Position.z=gl_Position.w;
  }`,
    fragmentShader: `
  varying vec3 direction;
  uniform vec3 zenith,horizon;
  uniform float stars;
  void main(){
    vec3 dir=normalize(direction);
    float t=smoothstep(-.04,.51,dir.y);
    vec3 color=mix(horizon,zenith,pow(t,.58));
    vec3 cell=dir*420.;
    float seed=fract(sin(dot(floor(cell),vec3(12.9898,78.233,35.43)))*43758.5453);
    float spark=1.-smoothstep(.01,.44,length(fract(cell)-.5));
    color+=stars*smoothstep(.967,1.,seed)*spark*smoothstep(.01,.18,dir.y);
    gl_FragColor=vec4(color,1.);
    #include <colorspace_fragment>
  }`,
  })
  const dome = new Mesh(new SphereGeometry(1, 40, 20), material)
  dome.frustumCulled = false
  dome.renderOrder = -10
  return dome
}

function randomSource() {
  let seed = 137
  return () => (seed = (Math.imul(1664525, seed) + 1013904223) >>> 0) / 4294967296
}

// 同时在网格边和三角形对角线上补点，使每段线都贴着同一三角面。
function gridCuts(x: number, z: number, u: number, v: number, step: number) {
  const cuts = [0]
  for (const [start, end] of [
    [x, u],
    [z, v],
    [x + z, u + v],
  ]) {
    for (let k = Math.floor(Math.min(start, end) / step) + 1; k * step < Math.max(start, end); k++) {
      cuts.push((k * step - start) / (end - start))
    }
  }
  return cuts.sort((a, b) => a - b)
}

// 对两条共线围栏投影取交集，允许一侧多出分段点。角点相接不算共用围栏。
function sharedGate(from: Point[], to: Point[], tolerance: number) {
  let best = tolerance
  let gate: Point | undefined
  for (let i = 0; i < from.length; i++) {
    const [x, z] = from[i],
      [u, v] = from[(i + 1) % from.length]
    const length = Math.hypot(u - x, v - z)
    if (length <= tolerance) continue
    const dx = (u - x) / length,
      dz = (v - z) / length
    for (let j = 0; j < to.length; j++) {
      const [a, b] = to[j],
        [c, d] = to[(j + 1) % to.length]
      if (
        Math.abs((a - x) * dz - (b - z) * dx) > tolerance ||
        Math.abs((c - x) * dz - (d - z) * dx) > tolerance
      )
        continue
      const p = (a - x) * dx + (b - z) * dz,
        q = (c - x) * dx + (d - z) * dz
      const low = Math.max(0, Math.min(p, q)),
        high = Math.min(length, Math.max(p, q))
      if (high - low <= best) continue
      best = high - low
      const mid = (low + high) / 2
      gate = [x + dx * mid, z + dz * mid]
    }
  }
  return gate && { center: gate, width: best }
}

function trail(
  edge: MapTransferEdge,
  start: Vector3,
  end: Vector3,
  terrain: Terrain,
  projection: Projection,
) {
  const { radius, rings } = projection
  const gate = sharedGate(rings.get(edge.fromZoneId)!, rings.get(edge.toZoneId)!, radius * 1e-5)
  const dx = end.x - start.x,
    dz = end.z - start.z
  const span = Math.hypot(dx, dz)
  // 上游已对反向路线的序号做镜像，基础弯度也随方向翻转，避免往返路线重叠。
  const lane = edge.curveIndex - (edge.curveTotal - 1) / 2
  const gap = Math.min(span * 0.065, radius * 0.045, (radius * 0.3) / edge.curveTotal)
  const bend = (edge.fromZoneId < edge.toZoneId ? 1 : -1) * Math.min(span * 0.085, radius * 0.07) + lane * gap
  const points: Vector3[] = []
  const lengths: number[] = []
  let distance = 0
  function add(x: number, z: number) {
    const pt = new Vector3(x, terrain.sampleTerrainHeight(x, z), z)
    const previous = points.at(-1)
    if (previous) {
      const segment = pt.distanceTo(previous)
      if (segment < radius * 1e-7) return
      distance += segment
    }
    points.push(pt)
    lengths.push(distance)
  }
  let x = start.x,
    z = start.z
  function lineTo(u: number, v: number) {
    for (const cut of gridCuts(x, z, u, v, terrain.step)) add(x + (u - x) * cut, z + (v - z) * cut)
    x = u
    z = v
  }
  if (gate) {
    lineTo(gate.center[0], gate.center[1])
    lineTo(end.x, end.z)
  } else {
    for (let i = 1; i <= 32; i++) {
      const t = i / 32,
        offset = (Math.sin(t * Math.PI) * bend) / span
      lineTo(start.x + dx * t - dz * offset, start.z + dz * t + dx * offset)
    }
  }
  add(end.x, end.z)

  // 按三维里程采样，坡度和地形网格密度不影响行进速度。
  function sample(at: number, out: Vector3) {
    let lo = 0,
      hi = lengths.length - 1
    while (hi - lo > 1) {
      const mid = (lo + hi) >> 1
      if (lengths[mid] < at) lo = mid
      else hi = mid
    }
    return out.lerpVectors(points[lo], points[hi], (at - lengths[lo]) / (lengths[hi] - lengths[lo]))
  }
  return { points, lengths, distance, sample, gateWidth: gate?.width ?? Infinity }
}

function fence(ring: Point[], terrain: Terrain, scale: number, warning: boolean, cuts?: Gap[][]) {
  const { step, sampleTerrainHeight: h } = terrain
  // 保留原来的桩数和警示带范围，实体围栏最高 1.5 米。
  const postScale = Math.min(scale, 100)
  const points: Vector3[] = []
  const stakes: Vector3[] = []
  const offsets: Point[] = []
  for (let i = 0; i < ring.length; i++) {
    const [x, z] = ring[i],
      [u, v] = ring[(i + 1) % ring.length]
    const dx = u - x,
      dz = v - z
    const distance = Math.hypot(dx, dz)
    if (!distance) continue
    // 每一道实体铁丝、地块线和警示带使用相同的断点，不让闭合线重新跨过门洞。
    const gaps = cuts?.[i] ?? []
    const knots = gridCuts(x, z, u, v, step)
    for (const [start, end] of gaps) knots.push(start, end)
    knots.push(1)
    knots.sort((a, b) => a - b)
    function blocked(t: number) {
      return gaps.some(([start, end]) => t >= start && t <= end)
    }
    function vertex(t: number) {
      const px = x + dx * t,
        pz = z + dz * t
      points.push(new Vector3(px, h(px, pz) + postScale * 0.0014, pz))
      offsets.push([-dz / distance, dx / distance])
    }
    for (let j = 1; j < knots.length; j++) {
      const a = knots[j - 1],
        b = knots[j]
      if (b <= a || blocked((a + b) / 2)) continue
      vertex(a)
      vertex(b)
    }
    const count = Math.ceil(distance / (scale * 0.045))
    for (let j = 0; j < count; j++) {
      if (
        blocked(j / count) ||
        (j === 0 && cuts?.[(i + ring.length - 1) % ring.length].some(([, end]) => end === 1))
      )
        continue
      const px = x + (dx * j) / count,
        pz = z + (dz * j) / count
      stakes.push(new Vector3(px, h(px, pz), pz))
    }
  }
  const line = new LineSegments(
    new BufferGeometry().setFromPoints(points),
    new LineBasicMaterial({ toneMapped: false }),
  )
  const posts = new InstancedMesh(
    new CylinderGeometry(0.00145 * postScale, 0.0021 * postScale, 0.015 * postScale, 5),
    new MeshStandardMaterial({ color: '#493626' }),
    stakes.length,
  )
  const dummy = new Object3D()
  stakes.forEach((point, i) => {
    dummy.position.copy(point)
    dummy.position.y += 0.006 * postScale
    dummy.updateMatrix()
    posts.setMatrixAt(i, dummy.matrix)
  })
  posts.castShadow = true
  line.add(posts)
  const wire = new LineBasicMaterial({ color: '#bdc4c5', transparent: true, opacity: 0.62 })
  for (const level of [0.42, 0.82]) {
    const strand = new LineSegments(line.geometry, wire)
    strand.position.y = (0.015 * level - 0.0014) * postScale
    line.add(strand)
  }

  function ribbon(vertical: boolean) {
    const pos: number[] = [],
      colors: number[] = [],
      index: number[] = []
    const levels = vertical ? [0, 0.18, 0.5, 1] : [-1, 0, 1]
    points.forEach(({ x, y, z }, i) => {
      const [dx, dz] = offsets[i]
      const base = i * levels.length,
        next = base + levels.length
      levels.forEach((t, j) => {
        const a = x + (vertical ? 0 : dx * t * scale * 0.012),
          b = z + (vertical ? 0 : dz * t * scale * 0.012)
        pos.push(a, vertical ? y + t * scale * 0.029 : h(a, b) + 0.001 * scale, b)
        colors.push(1, 1, 1, vertical ? (1 - t) ** 2 : 1 - Math.abs(t))
        if (j && i % 2 === 0) {
          const k = base + j,
            l = next + j
          index.push(k - 1, l - 1, k, k, l - 1, l)
        }
      })
    })
    const mesh = new BufferGeometry()
    mesh.setAttribute('position', new Float32BufferAttribute(pos, 3))
    mesh.setAttribute('color', new Float32BufferAttribute(colors, 4))
    mesh.setIndex(index)
    return new Mesh(
      mesh,
      new MeshBasicMaterial({
        color: vertical ? '#ff1536' : '#fff4cc',
        vertexColors: true,
        transparent: true,
        side: DoubleSide,
        depthWrite: false,
        toneMapped: false,
        blending: vertical ? NormalBlending : AdditiveBlending,
      }),
    )
  }
  const wall = warning ? ribbon(true) : null
  if (wall) line.add(wall)
  const glow = ribbon(false)
  line.add(glow)
  return { line, wall, glow }
}

// 以到最近边的距离约束羊的完整足迹，狭长、凹形地块也不会越界。
function clearance([x, z]: Point, ring: Point[]) {
  let distance = Infinity
  for (let i = 0; i < ring.length; i++) {
    const [a, b] = ring[i],
      [u, v] = ring[(i + 1) % ring.length]
    const dx = u - a,
      dz = v - b
    const t = Math.max(0, Math.min(1, ((x - a) * dx + (z - b) * dz) / (dx * dx + dz * dz || 1)))
    distance = Math.min(distance, (x - a - t * dx) ** 2 + (z - b - t * dz) ** 2)
  }
  return Math.sqrt(distance)
}

type Upgrade = (name: ModelName, apply: (parts: ModelPart[]) => void) => void
type Footprint = { x: number; z: number; radius: number }
type Animal = Footprint & { angle: number; phase: number; stride: number; unit: number }

function fallbackFlock(animals: Animal[], terrain: Terrain) {
  const count = animals.length
  const wool = new InstancedMesh(
    new IcosahedronGeometry(1, 1),
    new MeshStandardMaterial({ color: '#f8f0da', flatShading: true, emissive: '#363536' }),
    count,
  )
  const heads = new InstancedMesh(
    new IcosahedronGeometry(1),
    new MeshStandardMaterial({ color: '#393532' }),
    count,
  )
  const legs = new InstancedMesh(new CylinderGeometry(0.12, 0.09, 0.74, 5), heads.material, count * 4)
  const dummy = new Object3D()
  animals.forEach(({ x, z, angle, unit }, i) => {
    const height = terrain.sampleTerrainHeight(x, z)
    function place(
      mesh: InstancedMesh,
      index: number,
      dx: number,
      y: number,
      dz: number,
      w: number,
      h: number,
      d: number,
    ) {
      dummy.position.set(
        x + unit * (dx * Math.cos(angle) + dz * Math.sin(angle)),
        height + y * unit,
        z + unit * (dz * Math.cos(angle) - dx * Math.sin(angle)),
      )
      dummy.rotation.y = angle
      if (mesh === legs) {
        const foot = terrain.sampleTerrainHeight(dummy.position.x, dummy.position.z)
        h = Math.max(0.1, (height - foot) / unit + 0.76)
        dummy.position.y = foot + (0.37 * h - 0.035) * unit
      }
      dummy.scale.set(w * unit, h * unit, d * unit)
      dummy.updateMatrix()
      mesh.setMatrixAt(index, dummy.matrix)
    }
    place(wool, i, 0, 0.83, 0, 0.94, 0.58, 0.54)
    place(heads, i, 0.96, 0.82, 0, 0.34, 0.35, 0.32)
    for (let j = 0; j < 4; j++)
      place(legs, i * 4 + j, j < 2 ? -0.42 : 0.42, 0.33, j % 2 ? -0.27 : 0.27, 1, 1, 1)
  })
  wool.castShadow = true
  wool.add(heads, legs)
  return wool
}

function contactShadows(count: number, terrain: Terrain) {
  // 一批共用一张接触阴影网格，外沿逐点采样，避免坡面悬空。
  const shade = new Float32BufferAttribute(new Float32Array(count * 33), 3)
  const fade: number[] = [],
    triangles: number[] = []
  const circle: Point[] = [[0, 0]]
  for (let j = 0; j < 10; j++)
    circle.push([Math.cos((j * Math.PI) / 5) * 1.2, Math.sin((j * Math.PI) / 5) * 1.2])
  function shadow(i: number, x: number, z: number, u: number) {
    for (let j = 0; j < circle.length; j++) {
      const a = x + circle[j][0] * u,
        b = z + circle[j][1] * u
      shade.setXYZ(i * 11 + j, a, terrain.sampleTerrainHeight(a, b) + u * 0.03, b)
    }
  }
  for (let i = 0; i < count; i++) {
    fade.push(1, 1, 1, 0.52)
    const base = i * 11
    for (let j = 0; j < 10; j++) {
      fade.push(1, 1, 1, 0)
      triangles.push(base, base + 1 + ((j + 1) % 10), base + 1 + j)
    }
  }
  const shadows = new BufferGeometry()
  shadows.setAttribute('position', shade.setUsage(DynamicDrawUsage))
  shadows.setAttribute('color', new Float32BufferAttribute(fade, 4))
  shadows.setIndex(triangles)
  const contact = new Mesh(
    shadows,
    new MeshBasicMaterial({ color: '#211c14', vertexColors: true, transparent: true, depthWrite: false }),
  )
  contact.raycast = () => {}
  return { contact, shadow, shade, shadows }
}

function isCattle(f: { species?: string; breed?: string }) {
  return /cattle|beef|angus|bovine|hereford|brahman|cow|牛/i.test([f.species, f.breed].join(' '))
}

function transferSpecies(edge: MapTransferEdge, overlays: Record<string, ZoneOverlayData>): 'yang' | 'niu' {
  const flocks = [...overlays[edge.toZoneId].flocks, ...overlays[edge.fromZoneId].flocks]
  const flock = edge.flock ?? flocks.find((f) => f.id === edge.transfer.flock_id) ?? flocks[0]
  return flock && isCattle(flock) ? 'niu' : 'yang'
}

// 资产最长水平边已归一化为 1，草场和转场共用米制体长。
const bodyLength = { yang: 1.5, niu: 2.6 }
const maxOverviewScale = 1.8

// 以身长为单位的前后间距和侧向偏移。领头先进入，队尾离开后整队才进入下一轮。
const formation = [
  [0, 0],
  [1.12, -0.55],
  [1.48, 0.51],
  [2.33, -0.39],
  [2.69, 0.67],
] as const
const maxTeams = 8

function transferTeam(
  edge: MapTransferEdge,
  path: ReturnType<typeof trail>,
  name: 'yang' | 'niu',
  terrain: Terrain,
  index: number,
  total: number,
) {
  const group = new Group()
  const cow = name === 'niu'
  const limit = Math.min(path.distance * 0.043, path.gateWidth / (2 * gateClearance))
  const length = Math.min(bodyLength[name], limit)
  const tail = formation[formation.length - 1][0] * length
  const gateRanges: Gap[] = []
  const { contact, shadow, shade } = contactShadows(formation.length, terrain)
  contact.frustumCulled = false
  group.add(contact)
  const members = formation.map(() => {
    const body = new Group()
    const material = new MeshStandardMaterial({ color: cow ? '#342e2b' : '#f8f0da', transparent: true })
    solid(body, new IcosahedronGeometry(1, 1), material, 0, 0.38, -0.06).scale.set(0.21, 0.24, 0.44)
    solid(body, new IcosahedronGeometry(0.15, 1), material, 0, 0.48, 0.36)
    for (const x of [-0.12, 0.12])
      for (const z of [-0.31, 0.21])
        solid(body, new CylinderGeometry(0.045, 0.032, 0.28, 5), material, x, 0.14, z)
    body.traverse((part) => {
      part.castShadow = false
    })
    group.add(body)
    return { body, material, model: null as ModelPart | null }
  })
  let night = false
  function light(dark: boolean) {
    night = dark
    for (const member of members) member.material.emissive.set(dark ? 0x424855 : 0x000000)
  }
  void cachedRunner(name).then((part) => {
    if (!part || !group.parent?.parent) return
    for (const member of members) {
      disposeTree(member.body)
      member.material = part.material.clone()
      member.material.transparent = true
      member.model = new Mesh(part.geometry, member.material)
      member.model.receiveShadow = true
      member.body.add(member.model)
    }
    light(night)
  })

  const slot = index % maxTeams
  const turns = Math.ceil((total - slot) / maxTeams)
  const turn = Math.floor(index / maxTeams)
  const period = turns * tripMs
  function elapsed(time: number) {
    return (((time + (slot * 0.382 - turn) * tripMs) % period) + period) % period
  }
  const centre = new Vector3(),
    before = new Vector3(),
    after = new Vector3()
  const h = terrain.sampleTerrainHeight
  let opacity = 1
  function focus(dim: boolean) {
    opacity = dim ? 0.28 : 1
    contact.material.opacity = opacity
  }
  function animate(time: number, overviewScale: number) {
    const t = elapsed(time)
    group.visible = t < tripMs
    if (!group.visible) return
    const progress = (t / tripMs) * (path.distance + tail)
    // 门前收回远景放大，队尾离门后再展开。里程、门宽和开关时刻只使用真实体长。
    let spacing = length
    if (overviewScale > 1 && length < limit) {
      let room = path.distance + tail - progress
      for (let i = 0; i < gateRanges.length; i++) {
        const range = gateRanges[i]
        room = Math.min(room, Math.max(range[0] - progress, progress - range[1]))
      }
      const expanded = Math.min(limit, length * overviewScale)
      spacing = MathUtils.lerp(length, expanded, MathUtils.smoothstep(room, 0, 3 * tail))
    }
    for (let i = 0; i < members.length; i++) {
      const member = members[i]
      const body = member.body
      const at = MathUtils.clamp(progress - formation[i][0] * spacing, 0, path.distance)
      const fade = MathUtils.smoothstep(Math.min(at, path.distance - at), 0, path.distance * 0.1)
      path.sample(at, centre)
      path.sample(Math.max(0, at - length * 0.4), before)
      path.sample(Math.min(path.distance, at + length * 0.4), after)
      const yaw = Math.atan2(after.x - before.x, after.z - before.z)
      const stride = time * 0.014 + i * 2.4
      const sway = Math.sin(stride)
      const size = spacing * fade
      // 领头始终走在中心线上，确保经过共用围栏的门中点。
      const lateral = i === 0 ? 0 : (formation[i][1] + 0.035 * sway) * size
      const x = centre.x + Math.cos(yaw) * lateral,
        z = centre.z - Math.sin(yaw) * lateral
      body.visible = fade > 0
      member.material.opacity = fade * opacity
      body.position.set(x, h(x, z), z)
      const dx = h(x + length * 0.5, z) - h(x - length * 0.5, z)
      const dz = h(x, z + length * 0.5) - h(x, z - length * 0.5)
      body.rotation.set(-Math.atan2(dz, length), yaw, Math.atan2(dx, length) + sway * 0.045, 'ZXY')
      // 从蹄底向上起伏，保持接地点不跳离坡面。
      body.scale.set(size, size * (1 + 0.065 * Math.cos(stride * 2)), size)
      if (member.model) member.model.morphTargetInfluences![0] = 0.5 + 0.5 * sway
      shadow(i, x, z, size * 0.52)
    }
    shade.needsUpdate = true
  }
  return {
    edge,
    points: path.points,
    lengths: path.lengths,
    gateRanges,
    length,
    tail,
    elapsed,
    period,
    group,
    members,
    animate,
    focus,
    light,
  }
}

function flock(
  ring: Point[],
  center: Point,
  data: ZoneOverlayData,
  terrain: Terrain,
  obstacles: Footprint[],
  upgrade: Upgrade,
) {
  const count = Math.min(40, Math.max(5, Math.round(Math.log10(data.totalHead + 1) * 11)))
  let cattle = 0,
    sheep = 0
  for (const f of data.flocks) {
    const heads = Math.max(0, f.quantity ?? 1)
    if (isCattle(f)) cattle += heads
    else sheep += heads
  }
  const cows =
    cattle && sheep
      ? Math.max(1, Math.min(count - 1, Math.round((count * cattle) / (cattle + sheep))))
      : cattle
        ? count
        : 0
  const random = randomSource()
  const space = clearance(center, ring)
  // 简模以 2.12 个局部单位近似一身长，分布范围与模型大小分开计算。
  const localLength = 2.12
  const spread = Math.min(18, space * 0.6)
  let placed = 0
  const batches: Record<'yang' | 'niu', Animal[]> = { yang: [], niu: [] }
  for (let attempt = 0; attempt < count * 60 && placed < count; attempt++) {
    const i = placed
    const cow = Math.round(((i + 1) * cows) / count) > Math.round((i * cows) / count)
    const u = Math.min(bodyLength[cow ? 'niu' : 'yang'] / localLength, space / 16)
    const stride = u * (0.32 + random() * 0.38)
    // 包含转身、低头后的完整包围圆，以及漫步半径。
    const radius = 1.55 * u * maxOverviewScale + stride
    const cluster = ((attempt % 3) - 1) * 0.45
    const x = center[0] + cluster * space + (random() + random() - 1) * spread
    const z = center[1] + space * (0.32 - Math.abs(cluster)) + (random() + random() - 1) * spread
    if (!pointInPolygon([x, z], ring) || clearance([x, z], ring) < radius) continue
    if (obstacles.some((p) => (p.x - x) ** 2 + (p.z - z) ** 2 < (p.radius + radius) ** 2)) continue
    const animal = { x, z, radius, unit: u, stride, angle: random() * Math.PI * 2, phase: i * 2.4 }
    placed++
    obstacles.push(animal)
    batches[cow ? 'niu' : 'yang'].push(animal)
  }

  const root = new Group()
  const updates: Array<(time: number, overviewScale: number) => void> = []
  const materials: MeshStandardMaterial[] = []
  let night = false
  function light(dark: boolean) {
    night = dark
    for (const material of materials) material.emissive.set(dark ? 0x303849 : 0x000000)
  }
  for (const name of ['yang', 'niu'] as const) {
    const animals = batches[name]
    if (!animals.length) continue
    const fallback = fallbackFlock(animals, terrain)
    root.add(fallback)
    const { contact, shadow, shade, shadows } = contactShadows(animals.length, terrain)
    animals.forEach((a, i) => shadow(i, a.x, a.z, a.unit))
    root.add(contact)

    upgrade(name, ([part]) => {
      const mesh = new InstancedMesh(part.geometry, part.material.clone(), animals.length)
      mesh.instanceMatrix.setUsage(DynamicDrawUsage)
      mesh.castShadow = mesh.receiveShadow = true
      materials.push(mesh.material)
      light(night)
      const dummy = new Object3D()
      const h = terrain.sampleTerrainHeight
      function move(time: number, overviewScale: number) {
        const t = time * 0.001
        for (let i = 0; i < animals.length; i++) {
          const a = animals[i]
          const drift = a.stride * Math.sin(t * 0.094 + a.phase)
          const x = a.x + Math.sin(a.angle) * drift,
            z = a.z + Math.cos(a.angle) * drift
          dummy.position.set(x, h(x, z), z)
          const dx = h(x + a.unit, z) - h(x - a.unit, z)
          const dz = h(x, z + a.unit) - h(x, z - a.unit)
          dummy.rotation.set(
            -Math.atan2(dz, 2 * a.unit),
            a.angle + Math.sin(t * 0.57 + a.phase) * 0.14,
            Math.atan2(dx, 2 * a.unit),
            'ZXY',
          )
          dummy.scale.setScalar(a.unit * localLength * overviewScale)
          dummy.updateMatrix()
          mesh.setMatrixAt(i, dummy.matrix)
          part.morphTargetInfluences![0] = 0.5 + 0.5 * Math.sin(t * 0.73 + a.phase)
          mesh.setMorphAt(i, part)
          shadow(i, x, z, a.unit * overviewScale)
        }
        mesh.instanceMatrix.needsUpdate = true
        mesh.morphTexture!.needsUpdate = true
        shade.needsUpdate = true
      }
      move(performance.now(), maxOverviewScale)
      const driftMargin = animals[0].unit * 2
      mesh.computeBoundingSphere()
      mesh.boundingSphere!.radius += driftMargin
      shadows.computeBoundingSphere()
      shadows.boundingSphere!.radius += driftMargin
      updates.push(move)
      root.remove(fallback)
      disposeTree(fallback)
      root.add(mesh)
    })
  }
  function animate(time: number, overviewScale: number) {
    if (root.visible) for (let i = 0; i < updates.length; i++) updates[i](time, overviewScale)
  }
  return { root, animate, light }
}

function disposeTree(root: Object3D, disposeTextures = true) {
  const materials = new Set<MeshStandardMaterial | MeshBasicMaterial | LineBasicMaterial | ShaderMaterial>()
  root.traverse((obj) => {
    if (obj instanceof InstancedMesh) obj.dispose()
    if (obj instanceof Mesh || obj instanceof LineSegments) {
      obj.geometry.dispose()
      for (const material of [obj.material].flat()) materials.add(material)
    }
  })
  for (const material of materials) {
    if (disposeTextures)
      for (const value of Object.values(material)) if (value instanceof Texture) value.dispose()
    material.dispose()
  }
  root.clear()
}

// 屋脊沿东西向，基础下沿埋入坡面，双坡铁皮屋顶、檐口和卷帘门以本地坐标建模。
function shearingShed(ring: Point[], origin: Point, scale: number, terrain: Terrain, upgrade: Upgrade) {
  const group = new Group()
  const unit = Math.min(clearance(origin, ring) * 0.56, scale * 0.085, 12)
  const [x, z] = origin
  const h = terrain.sampleTerrainHeight
  const base = h(x, z)
  let high = base,
    low = base
  for (const dx of [-0.65, 0, 0.65])
    for (const dz of [-0.4, 0, 0.4]) {
      const y = h(x + dx * unit, z + dz * unit)
      high = Math.max(high, y)
      low = Math.min(low, y)
    }
  group.position.set(x, high, z)
  group.scale.setScalar(unit)
  const depth = (high - low) / unit + 0.04
  const steel = new MeshStandardMaterial({ color: '#c9c9bb', metalness: 0.25, roughness: 0.6 })
  const roof = new MeshStandardMaterial({ color: '#e1e0d7', metalness: 0.17, roughness: 0.64 })
  const trim = new MeshStandardMaterial({ color: '#714538' })
  const door = new MeshStandardMaterial({ color: '#434b4a' })
  function box(w: number, h: number, d: number, x: number, y: number, z: number, m: MeshStandardMaterial) {
    const mesh = new Mesh(new BoxGeometry(w, h, d), m)
    mesh.position.set(x, y, z)
    mesh.castShadow = mesh.receiveShadow = true
    group.add(mesh)
    return mesh
  }
  box(1.34, 0.39 + depth, 0.78, 0, (0.39 - depth) / 2, 0, steel)
  box(0.45, 0.32 + depth, 0.02, -0.22, (0.32 - depth) / 2, 0.4, door)
  const windowLight = door.clone()
  box(0.21, 0.12, 0.02, 0.35, 0.24, 0.4, windowLight)
  box(1.42, 0.052, 0.83, 0, 0.37, 0, trim)
  const ribs = new InstancedMesh(new BoxGeometry(0.012, 0.018, 0.5), steel, 36)
  const dummy = new Object3D()
  for (const side of [-1, 1]) {
    const slope = side * 0.34
    box(1.5, 0.05, 0.5, 0, 0.47, side * 0.22, roof).rotation.x = slope
    for (let j = 0; j < 18; j++) {
      dummy.position.set(-0.7 + j * 0.082, 0.497, side * 0.22)
      dummy.rotation.x = slope
      dummy.updateMatrix()
      ribs.setMatrixAt((side + 1) * 9 + j, dummy.matrix)
    }
  }
  group.add(ribs)
  box(1.52, 0.04, 0.07, 0, 0.57, 0, trim)
  upgrade('yangmaopeng', ([part]) => {
    disposeTree(group)
    // 沿用坡面最高点和最低点之间的基础，防止下坡侧悬空。
    solid(
      group,
      new BoxGeometry(1.38, depth, 0.79),
      new MeshStandardMaterial({ color: '#888981' }),
      0,
      -depth / 2,
      0,
    )
    const model = solid(group, part.geometry, part.material, 0, 0, 0)
    model.rotation.y = Math.PI / 2
    model.scale.setScalar(1.5)
  })
  return { group, windowLight, roof }
}
function solid(
  group: Group,
  geometry: BufferGeometry,
  material: MeshStandardMaterial,
  x: number,
  y: number,
  z: number,
) {
  const mesh = new Mesh(geometry, material)
  mesh.position.set(x, y, z)
  mesh.castShadow = mesh.receiveShadow = true
  group.add(mesh)
  return mesh
}

function waterStation() {
  const group = new Group()
  const iron = new MeshStandardMaterial({ color: '#b7c2c3', metalness: 0.38, roughness: 0.56 })
  const rim = new MeshStandardMaterial({ color: '#809093', metalness: 0.25 })
  solid(group, new CylinderGeometry(0.42, 0.42, 0.78, 32), iron, -0.27, 0.31, 0)
  solid(group, new CylinderGeometry(0.1, 0.445, 0.105, 32), rim, -0.27, 0.75, 0)
  solid(group, new CylinderGeometry(0.085, 0.085, 0.035, 16), iron, -0.27, 0.815, 0)
  const ribs = new InstancedMesh(new TorusGeometry(0.421, 0.012, 6, 32), iron, 15)
  const dummy = new Object3D()
  dummy.rotation.x = Math.PI / 2
  for (let i = 0; i < ribs.count; i++) {
    dummy.position.set(-0.27, 0.035 + i * 0.046, 0)
    dummy.updateMatrix()
    ribs.setMatrixAt(i, dummy.matrix)
  }
  group.add(ribs)
  solid(group, new BoxGeometry(0.31, 0.29, 0.99), rim, 0.43, 0.055, 0)
  const water = new MeshStandardMaterial({ color: '#519aa7', roughness: 0.18, metalness: 0.18 })
  solid(group, new BoxGeometry(0.264, 0.008, 0.94), water, 0.43, 0.201, 0)
  solid(group, new CylinderGeometry(0.024, 0.024, 0.3, 8), iron, 0.26, 0.31, 0).rotation.z = Math.PI / 2
  return group
}

function hayRoll() {
  const group = new Group()
  const straw = new MeshStandardMaterial({ color: '#dca644', roughness: 1 })
  const twine = new MeshStandardMaterial({ color: '#a57b34' })
  solid(group, new CylinderGeometry(0.46, 0.46, 1, 24), straw, 0, 0.44, 0).rotation.x = Math.PI / 2
  for (const z of [-0.29, 0.29]) solid(group, new TorusGeometry(0.459, 0.013, 5, 24), twine, 0, 0.44, z)
  return group
}

function hardware(device: ZoneOverlayData['devices'][number]) {
  const group = new Group()
  const dark = new MeshStandardMaterial({ color: '#34424d' })
  const white = new MeshStandardMaterial({ color: '#ecf0eb' })
  const panel = new MeshStandardMaterial({ color: '#102434', roughness: 0.34 })
  const lamp = new Mesh(
    new SphereGeometry(0.038, 10, 6),
    new MeshBasicMaterial({ color: device.online ? '#43ffda' : '#deb573', toneMapped: false }),
  )
  if (device.product_type === 'ai_camera') {
    solid(group, new CylinderGeometry(0.036, 0.054, 1.76, 10), dark, 0, 0.84, 0)
    solid(group, new BoxGeometry(0.43, 0.055, 0.065), dark, 0.18, 1.62, 0)
    solid(group, new CylinderGeometry(0.112, 0.112, 0.36, 16), white, 0.34, 1.51, 0.04).rotation.x = 1.8
    solid(group, new CylinderGeometry(0.089, 0.089, 0.038, 16), panel, 0.34, 1.466, 0.23).rotation.x = 1.8
    lamp.position.set(0.24, 1.51, 0.14)
  } else if (device.product_type === 'wool_analyzer') {
    solid(group, new BoxGeometry(0.58, 1.05, 0.46), white, 0, 0.51, 0)
    solid(group, new BoxGeometry(0.38, 0.24, 0.03), panel, 0, 0.8, 0.235)
    solid(group, new BoxGeometry(0.4, 0.055, 0.04), dark, 0, 0.43, 0.235)
    lamp.position.set(0.16, 0.57, 0.24)
  } else {
    solid(group, new BoxGeometry(0.24, 0.55, 0.24), dark, 0, 0.25, 0)
    solid(group, new BoxGeometry(0.72, 0.06, 0.55), white, 0, 0.55, 0)
    solid(group, new BoxGeometry(0.5, 0.31, 0.43), dark, 0, 0.735, 0)
    solid(group, new BoxGeometry(0.5, 0.07, 0.43), white, 0, 0.9, 0)
    solid(group, new BoxGeometry(0.31, 0.04, 0.08), panel, 0, 0.71, 0.218)
    lamp.position.set(0.16, 0.81, 0.22)
  }
  group.add(lamp)
  return group
}

// 在地块外侧取样，剔除相邻地块及围栏附近的点。全场按材质合批。
function shelterBelt(scene: Scene, projection: Projection, terrain: Terrain, upgrade: Upgrade) {
  const random = randomSource()
  const rings = [...projection.rings.values()]
  const trees: Object3D[] = []
  const unit = projection.radius * 0.064
  for (let i = 0; i < 180 && trees.length < 18 && rings.length; i++) {
    const ring = rings[i % rings.length]
    const j = Math.floor(random() * ring.length)
    const [a, b] = ring[j],
      [c, d] = ring[(j + 1) % ring.length]
    const t = random(),
      angle = random() * Math.PI * 2
    const dist = unit * (0.72 + random() * 1.9)
    const x = a + (c - a) * t + Math.sin(angle) * dist
    const z = b + (d - b) * t + Math.cos(angle) * dist
    if (rings.some((r) => pointInPolygon([x, z], r) || clearance([x, z], r) < unit * 0.72)) continue
    if (trees.some((p) => Math.hypot(x - p.position.x, z - p.position.z) < unit * 0.9)) continue
    const tree = new Object3D()
    tree.position.set(x, terrain.sampleTerrainHeight(x, z), z)
    tree.rotation.y = random() * Math.PI * 2
    tree.scale.setScalar(unit * (0.8 + 0.45 * random()))
    tree.updateMatrix()
    trees.push(tree)
  }
  if (!trees.length) return
  function plant(parent: Object3D, geometry: BufferGeometry, material: MeshStandardMaterial) {
    const mesh = new InstancedMesh(geometry, material, trees.length)
    trees.forEach((tree, i) => mesh.setMatrixAt(i, tree.matrix))
    mesh.castShadow = mesh.receiveShadow = true
    parent.add(mesh)
  }
  const fallback = new Group()
  plant(
    fallback,
    new CylinderGeometry(0.027, 0.046, 0.53, 7).translate(0, 0.26, 0),
    new MeshStandardMaterial({ color: '#69523c' }),
  )
  plant(
    fallback,
    new IcosahedronGeometry(0.34, 1).translate(0, 0.59, 0),
    new MeshStandardMaterial({ color: '#526d38' }),
  )
  scene.add(fallback)
  upgrade('tree', (parts) => {
    for (const part of parts) plant(scene, part.geometry, part.material)
    scene.remove(fallback)
    disposeTree(fallback)
  })
}

function buildPlot(
  zone: Zone,
  projection: Projection,
  terrain: Terrain,
  data: ZoneOverlayData,
  upgrade: Upgrade,
) {
  const ring = projection.rings.get(zone.id)!
  const center = projection.getZoneCenter(zone)
  const scale = Math.min(projection.radius, projection.getZoneBounds(zone).radius * 3)
  const group = new Group()
  const { geometry, alphaMap } = terrain.drape(zone, ring)
  const tint = new MeshBasicMaterial({
    transparent: true,
    alphaMap,
    depthWrite: false,
    polygonOffset: true,
    polygonOffsetFactor: -1,
    polygonOffsetUnits: -2,
    toneMapped: false,
  })
  const ground = new Mesh(geometry, tint)
  const boundary = fence(ring, terrain, scale, data.hasWithholding)
  group.add(ground, boundary.line)
  const space = clearance(center, ring)
  const obstacles: Footprint[] = []
  const shed =
    zone.land_use === 'YARD' && space > 0 ? shearingShed(ring, center, scale, terrain, upgrade) : null
  if (shed) {
    group.add(shed.group)
    obstacles.push({ x: center[0], z: center[1], radius: shed.group.scale.x })
  }
  function place(parent: Group, item: Group, x: number, z: number, unit: number) {
    item.position.set(x, terrain.sampleTerrainHeight(x, z), z)
    item.scale.setScalar(unit)
    parent.add(item)
    obstacles.push({ x, z, radius: unit * 0.8 })
  }
  // 在内切圆靠近围栏的一侧布置设施，保留中间放牧与剪毛空间。
  const unit = Math.min(scale * 0.04, space * 0.17)
  let edge: Point = [0, 0],
    margin = Infinity
  for (let i = 0; i < 16; i++) {
    // 错开半个采样步，给矩形草场中央通往围栏中点的转场路线留出空间。
    const angle = ((i + 0.5) * Math.PI) / 8
    const point: Point = [
      center[0] + space * 0.83 * Math.cos(angle),
      center[1] + space * 0.83 * Math.sin(angle),
    ]
    const gap = clearance(point, ring)
    if (gap < margin) {
      edge = point
      margin = gap
    }
  }
  if (zone.land_use === 'PASTURE') place(group, waterStation(), ...edge, Math.min(unit, 3.6))
  if (zone.land_use === 'YARD' || zone.land_use === 'FODDER') {
    const size = Math.min(unit * 0.54, 1.6)
    const angle = Math.atan2(edge[0] - center[0], edge[1] - center[1])
    for (let i = -1; i <= 1; i++) {
      const bale = hayRoll()
      bale.rotation.y = angle + 0.16 + 0.09 * i
      const offset = i * size * 1.13
      place(group, bale, edge[0] + Math.cos(angle) * offset, edge[1] - Math.sin(angle) * offset, size)
    }
  }
  const beacons = new Group()
  group.add(beacons)
  data.devices.forEach((device, i) => {
    const angle = (2 * Math.PI * i) / data.devices.length + 0.82
    const radius = Math.min(scale * 0.25, space * 0.76)
    place(
      beacons,
      hardware(device),
      center[0] + Math.cos(angle) * radius,
      center[1] + Math.sin(angle) * radius,
      unit,
    )
  })
  const cluster = data.flockCount && space > 0 ? flock(ring, center, data, terrain, obstacles, upgrade) : null
  if (cluster) group.add(cluster.root)

  return {
    zone,
    group,
    ground,
    tint,
    boundary,
    scale,
    hasGates: false,
    cluster,
    beacons,
    shed,
    anchor: new Vector3(center[0], terrain.sampleTerrainHeight(...center), center[1]),
  }
}

export function buildScene(
  projection: Projection,
  zones: Zone[],
  overlays: Record<string, ZoneOverlayData>,
  survey: Survey | null,
  anisotropy: number,
) {
  const { radius } = projection
  const terrain = makeTerrain(projection, survey, anisotropy)
  const scene = new Scene()
  const dome = skyDome()
  const sun = new DirectionalLight()
  sun.castShadow = true
  sun.shadow.mapSize.set(2048, 2048)
  const span = radius * 1.2
  Object.assign(sun.shadow.camera, {
    left: -span,
    right: span,
    top: span,
    bottom: -span,
    near: radius * 0.01,
    far: radius * 8,
  })
  sun.shadow.camera.updateProjectionMatrix()
  sun.shadow.normalBias = radius * 0.0009
  sun.shadow.bias = -0.00015
  sun.shadow.radius = 2
  sun.shadow.autoUpdate = false
  const sky = new HemisphereLight(0xc8deff, 0xb59c78)
  scene.add(dome, sun, sky, terrain.mesh)
  let disposed = false
  const upgrade: Upgrade = (name, apply) => {
    void loadModel(name).then((parts) => {
      if (disposed || !parts) return
      apply(parts)
      sun.shadow.needsUpdate = true
    })
  }
  shelterBelt(scene, projection, terrain, upgrade)
  const plots = zones
    .filter((zone) => projection.rings.has(zone.id))
    .map((zone) => buildPlot(zone, projection, terrain, overlays[zone.id], upgrade))
  for (const plot of plots) scene.add(plot.group)
  const routes = new Group()
  scene.add(routes)
  const anchors = new Map(plots.map((plot) => [plot.zone.id, plot.anchor]))
  const paths: ReturnType<typeof transferTeam>[] = []
  let gates: ReturnType<typeof planGates>['gates'] = []
  const viewport = new Vector2(1, 1)
  let lastRoutes = ''
  let night = false
  function showTransfers(edges: MapTransferEdge[], active: Set<string>) {
    const visible = edges.flatMap((edge) => {
      const start = anchors.get(edge.fromZoneId),
        end = anchors.get(edge.toZoneId)
      if (
        !start ||
        !end ||
        !active.has(edge.fromZoneId) ||
        !active.has(edge.toZoneId) ||
        start.distanceTo(end) < radius * 1e-6
      )
        return []
      return [{ edge, start, end, name: transferSpecies(edge, overlays) }]
    })
    // 轮询新增记录时保留已有队列的出发顺序，避免整队突然跳到另一段路程。
    const order = new Map(paths.map(({ edge }, i) => [edge.id, i]))
    visible.sort((a, b) => (order.get(a.edge.id) ?? paths.length) - (order.get(b.edge.id) ?? paths.length))
    const signature = JSON.stringify(
      visible.map(({ edge, name }) => [
        edge.id,
        edge.fromZoneId,
        edge.toZoneId,
        edge.curveIndex,
        edge.curveTotal,
        name,
      ]),
    )
    if (signature === lastRoutes) return
    lastRoutes = signature
    // 材质由各队独立持有，贴图仍由草场共享。
    disposeTree(routes, false)
    paths.length = 0
    for (const [index, { edge, start, end, name }] of visible.entries()) {
      const path = trail(edge, start, end, terrain, projection)
      const team = transferTeam(edge, path, name, terrain, index, visible.length)
      team.light(night)
      paths.push(team)
      routes.add(team.group)
    }
    const plan = planGates(projection.rings, paths, terrain, radius)
    gates = plan.gates
    for (const gate of gates) routes.add(gate.root)
    for (const plot of plots) {
      const cuts = plan.cuts.get(plot.zone.id)
      const hasGates = !!cuts?.some((gaps) => gaps.length)
      if (!hasGates && !plot.hasGates) continue
      const old = plot.boundary
      plot.group.remove(old.line)
      disposeTree(old.line)
      plot.boundary = fence(projection.rings.get(plot.zone.id)!, terrain, plot.scale, !!old.wall, cuts)
      plot.group.add(plot.boundary.line)
      plot.hasGates = hasGates
    }
    sun.shadow.needsUpdate = true
  }
  const a = new Vector3(),
    b = new Vector3()
  function routeAt(camera: Camera, x: number, y: number, allowPath = true) {
    let nearest = 7 * 7
    let id: string | null = null
    // 优先拾取正在移动的动物，再检查不可见的中心线。
    let closest = Infinity
    for (const team of paths) {
      if (!team.group.visible) continue
      for (const { body } of team.members) {
        if (!body.visible) continue
        a.copy(body.position)
        a.y += body.scale.y * 0.4
        a.applyMatrix4(camera.matrixWorldInverse)
        if (a.z >= 0) continue
        const reach = Math.max(
          7,
          (body.scale.x * viewport.y * camera.projectionMatrix.elements[5] * 0.3) / -a.z,
        )
        a.applyMatrix4(camera.projectionMatrix)
        const dist = ((a.x - x) * viewport.x * 0.5) ** 2 + ((a.y - y) * viewport.y * 0.5) ** 2
        if (dist < reach * reach && dist < closest) {
          closest = dist
          id = team.edge.id
        }
      }
    }
    if (id || !allowPath) return id
    for (const { edge, points, group } of paths) {
      if (!group.visible) continue
      a.copy(points[0]).project(camera)
      for (let i = 1; i < points.length; i++) {
        b.copy(points[i]).project(camera)
        if (Math.abs(a.z) < 1 && Math.abs(b.z) < 1) {
          const dx = ((b.x - a.x) * viewport.x) / 2,
            dy = ((b.y - a.y) * viewport.y) / 2
          const u = ((x - a.x) * viewport.x) / 2,
            v = ((y - a.y) * viewport.y) / 2
          const t = Math.min(1, Math.max(0, (u * dx + v * dy) / (dx * dx + dy * dy || 1)))
          const dist = (u - t * dx) ** 2 + (v - t * dy) ** 2
          if (dist < nearest) {
            nearest = dist
            id = edge.id
          }
        }
        a.copy(b)
      }
    }
    return id
  }
  function focusRoutes(selected: string | null, hovered: string | null) {
    for (const { edge, focus } of paths) {
      const match = hovered ? edge.id === hovered : edge.fromZoneId === selected || edge.toZoneId === selected
      focus(!match && !!(selected || hovered))
    }
  }
  const targets: Object3D[] = []
  const hits = new Map<Object3D, { zone: Zone; flock: boolean }>()
  for (const { ground, cluster, zone } of plots) {
    targets.push(ground)
    hits.set(ground, { zone, flock: false })
    if (cluster) {
      targets.push(cluster.root)
      hits.set(cluster.root, { zone, flock: true })
    }
  }

  function light(mode: LightingMode) {
    const preset = skies[mode]
    night = mode === 'night'
    for (const team of paths) team.light(night)
    const uniforms = dome.material.uniforms
    uniforms.zenith.value.set(preset.sky)
    uniforms.horizon.value.set(preset.fog)
    uniforms.stars.value = night ? 1 : 0
    scene.fog = new FogExp2(preset.fog, (night ? 0.13 : mode === 'day' ? 0.078 : 0.1) / radius)
    sun.color.set(preset.sun)
    sun.position.set(-2 * radius, radius * 2 * preset.elevation, radius)
    sun.intensity = preset.power
    sun.shadow.needsUpdate = true
    sky.color.set(night ? '#6684cd' : mode === 'day' ? '#d2eaff' : '#ffd4bc')
    sky.groundColor.set(night ? '#364566' : '#bd9d71')
    sky.intensity = preset.fill
    for (const { shed, cluster } of plots) {
      cluster?.light(night)
      if (shed) {
        shed.windowLight.emissive.set(mode === 'day' ? 0x000000 : 0xffb855)
        shed.roof.emissive.set(night ? 0x31405b : 0x000000)
      }
    }
  }
  function style(
    colors: Record<string, string>,
    active: Set<string>,
    devices: boolean,
    selected: string | null,
    hover: string | null,
  ) {
    for (const {
      zone,
      tint,
      boundary: { line, glow, wall },
      beacons,
      cluster,
    } of plots) {
      const highlighted = selected === zone.id || hover === zone.id
      const dim = !active.has(zone.id) && !highlighted
      tint.color.set(colors[zone.id])
      tint.opacity = dim ? 0.025 : selected === zone.id ? 0.34 : highlighted ? 0.28 : 0.17
      line.material.color.set(wall ? '#ff3345' : highlighted ? '#fffad8' : colors[zone.id])
      if (!wall) line.material.color.lerp(new Color('#ffffff'), 0.36)
      line.material.transparent = true
      line.material.opacity = dim ? 0.23 : 1
      glow.visible = highlighted || ((night || !!wall) && !dim)
      glow.material.opacity = highlighted ? 0.75 : 0.36
      glow.material.color.copy(line.material.color)
      if (wall) wall.visible = !dim
      if (cluster && cluster.root.visible === dim) {
        cluster.root.visible = !dim
        sun.shadow.needsUpdate = true
      }
      if (beacons.visible !== (devices && !dim)) sun.shadow.needsUpdate = true
      beacons.visible = devices && !dim
    }
  }
  let lastShadow = 0
  const hasFlocks = plots.some((plot) => plot.cluster)
  // 最大放大距离为半径的 0.12 倍，近景始终保持原尺寸。
  const near = Math.max(100, radius * 0.5)
  function animate(time: number, width: number, height: number, distance: number) {
    viewport.set(width, height)
    const overviewScale = MathUtils.lerp(1, maxOverviewScale, MathUtils.smoothstep(distance, near, near * 3))
    // 软阴影逐帧跟随，较昂贵的太阳投影仅随缓慢位移间歇刷新。
    if (hasFlocks && time - lastShadow > 1500) {
      sun.shadow.needsUpdate = true
      lastShadow = time
    }
    for (let i = 0; i < plots.length; i++) {
      const plot = plots[i]
      plot.cluster?.animate(time, overviewScale)
      if (plot.boundary.wall) plot.boundary.wall.material.opacity = 0.82 + 0.17 * Math.sin(time * 0.0027)
    }
    for (let i = 0; i < paths.length; i++) paths[i].animate(time, overviewScale)
    for (let i = 0; i < gates.length; i++) gates[i].animate(time)
  }
  function dispose() {
    disposed = true
    disposeTree(scene)
    sun.shadow.dispose()
    terrain.dispose()
  }
  return {
    scene,
    plots,
    targets,
    hits,
    light,
    style,
    showTransfers,
    focusRoutes,
    routeAt,
    animate,
    dispose,
    sampleTerrainHeight: terrain.sampleTerrainHeight,
  }
}
