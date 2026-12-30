import {
  AdditiveBlending,
  BackSide,
  BoxGeometry,
  BufferGeometry,
  type Camera,
  CanvasTexture,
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
  PointLight,
  RepeatWrapping,
  SRGBColorSpace,
  Scene,
  ShaderMaterial,
  SkinnedMesh,
  SphereGeometry,
  Texture,
  TorusGeometry,
  Vector2,
  Vector3,
} from 'three'
import type { MapTransferEdge, ZoneOverlayData } from '../map/types'
import type { Point, Zone } from '../workspace'
import { pointInPolygon } from '../zoneColors'
import {
  AnimatedAnimal,
  loadAnimatedModel,
  loadModel,
  strideSpeed,
  type AnimatedModel,
  type Behaviour,
  type ModelName,
  type ModelPart,
  type Species,
} from './assets'
import { gateClearance, planGates, type Gap } from './farmGates'
import { lightingPresets, type Lighting } from './lighting'
import type { createProjection } from './projection'
import { makeTerrain, type Survey, type Terrain } from './terrain'

export type { LightingMode } from './lighting'
type Projection = ReturnType<typeof createProjection>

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
  startOffset = 0,
  endOffset = 0,
) {
  const { radius, rings } = projection
  const gate = sharedGate(rings.get(edge.fromZoneId)!, rings.get(edge.toZoneId)!, radius * 1e-5)
  let startX = start.x,
    startZ = start.z
  let endX = end.x,
    endZ = end.z
  // 若作业区中央有剪毛棚，起终点外移至建筑外缘，避免畜群穿墙进出。
  const firstTargetX = gate ? gate.center[0] : endX
  const firstTargetZ = gate ? gate.center[1] : endZ
  if (startOffset > 0) {
    const leg = Math.hypot(firstTargetX - startX, firstTargetZ - startZ)
    if (leg > 1e-4) {
      const shift = Math.min(startOffset, leg * 0.42)
      startX += ((firstTargetX - startX) / leg) * shift
      startZ += ((firstTargetZ - startZ) / leg) * shift
    }
  }
  const lastSourceX = gate ? gate.center[0] : startX
  const lastSourceZ = gate ? gate.center[1] : startZ
  if (endOffset > 0) {
    const leg = Math.hypot(endX - lastSourceX, endZ - lastSourceZ)
    if (leg > 1e-4) {
      const shift = Math.min(endOffset, leg * 0.42)
      endX -= ((endX - lastSourceX) / leg) * shift
      endZ -= ((endZ - lastSourceZ) / leg) * shift
    }
  }
  const dx = endX - startX,
    dz = endZ - startZ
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
  let x = startX,
    z = startZ
  function lineTo(u: number, v: number) {
    for (const cut of gridCuts(x, z, u, v, terrain.step)) add(x + (u - x) * cut, z + (v - z) * cut)
    x = u
    z = v
  }
  let gateAt: number | null = null
  if (gate) {
    lineTo(gate.center[0], gate.center[1])
    add(gate.center[0], gate.center[1])
    gateAt = distance
    lineTo(endX, endZ)
  } else {
    for (let i = 1; i <= 32; i++) {
      const t = i / 32,
        offset = (Math.sin(t * Math.PI) * bend) / span
      lineTo(startX + dx * t - dz * offset, startZ + dz * t + dx * offset)
    }
  }
  add(endX, endZ)

  // 按三维里程采样，坡度和地形网格密度不影响行进速度。
  function sample(at: number, out: Vector3) {
    const clamped = MathUtils.clamp(at, 0, distance)
    let lo = 0,
      hi = lengths.length - 1
    while (hi - lo > 1) {
      const mid = (lo + hi) >> 1
      if (lengths[mid] < clamped) lo = mid
      else hi = mid
    }
    const seg = lengths[hi] - lengths[lo]
    return out.lerpVectors(points[lo], points[hi], seg > 1e-7 ? (clamped - lengths[lo]) / seg : 0)
  }
  const labelAt = gateAt ?? distance * 0.5
  const anchor = sample(labelAt, new Vector3())
  const ahead = sample(Math.min(distance, labelAt + Math.max(2, distance * 0.06)), new Vector3())
  return { points, lengths, distance, sample, gateWidth: gate?.width ?? Infinity, anchor, ahead }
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
  for (let i = 0; i < count; i++) {
    fade.push(1, 1, 1, 0.52)
    const base = i * 11
    for (let j = 0; j < 10; j++) {
      fade.push(1, 1, 1, 0)
      triangles.push(base, base + 1 + ((j + 1) % 10), base + 1 + j)
    }
  }
  const alphaAttr = new Float32BufferAttribute(new Float32Array(fade), 4).setUsage(DynamicDrawUsage)
  function shadow(i: number, x: number, z: number, u: number, alpha = 1) {
    alphaAttr.setW(i * 11, 0.52 * alpha)
    for (let j = 0; j < circle.length; j++) {
      const a = x + circle[j][0] * u,
        b = z + circle[j][1] * u
      shade.setXYZ(i * 11 + j, a, terrain.sampleTerrainHeight(a, b) + u * 0.03, b)
    }
  }
  const shadows = new BufferGeometry()
  shadows.setAttribute('position', shade.setUsage(DynamicDrawUsage))
  shadows.setAttribute('color', alphaAttr)
  shadows.setIndex(triangles)
  const contact = new Mesh(
    shadows,
    new MeshBasicMaterial({ color: '#211c14', vertexColors: true, transparent: true, depthWrite: false }),
  )
  contact.raycast = () => {}
  return { contact, shadow, shade, alphaAttr, shadows }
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

// 以身长为单位的前后间距、侧向偏移、个体体型比例与扬尘相位。领头先进入，队尾离开后整队才进入下一轮。
type FormationSlot = readonly [lag: number, lateral: number, scale: number, phaseOffset: number]
const sheepFormation: readonly FormationSlot[] = [
  [0, 0, 1.06, 0.0],
  [1.15, -0.54, 0.96, 1.7],
  [1.48, 0.5, 1.02, 3.4],
  [2.38, -0.22, 0.91, 4.9],
  [2.74, 0.58, 1.04, 0.9],
  [3.62, -0.48, 0.95, 2.6],
  [3.96, 0.32, 0.98, 4.1],
]
const cattleFormation: readonly FormationSlot[] = [
  [0, 0, 1.05, 0.0],
  [1.14, -0.54, 0.97, 1.9],
  [1.48, 0.5, 1.02, 3.7],
  [2.34, -0.38, 0.94, 5.1],
  [2.7, 0.62, 1.0, 1.1],
]
const maxTeams = 8

// 贴地虚线迁徙轨迹与起止标环，让管理者一眼识别跨区转场方向与出入口。
function routeGuide(
  path: ReturnType<typeof trail>,
  edge: MapTransferEdge,
  terrain: Terrain,
  radius: number,
) {
  const group = new Group()
  const h = terrain.sampleTerrainHeight
  const lift = Math.max(0.11, radius * 0.0012)
  const width = MathUtils.clamp(radius * 0.0055, 0.65, 9)
  const halfW = width * 0.5
  const dashLen = width * 3.1
  const strideLen = width * 5.4
  const tone = edge.isCamera ? '#34d399' : '#f59e0b'
  const pos: number[] = []
  const idx: number[] = []
  const p0 = new Vector3()
  const p1 = new Vector3()
  const step = Math.max(0.9, Math.min(width * 1.1, terrain.step * 0.75))
  let vert = 0

  function pushQuad(ax: number, az: number, bx: number, bz: number, nx: number, nz: number, hw: number) {
    const a1x = ax - nx * hw,
      a1z = az - nz * hw
    const a2x = ax + nx * hw,
      a2z = az + nz * hw
    const b1x = bx - nx * hw,
      b1z = bz - nz * hw
    const b2x = bx + nx * hw,
      b2z = bz + nz * hw
    pos.push(
      a1x, h(a1x, a1z) + lift, a1z,
      a2x, h(a2x, a2z) + lift, a2z,
      b1x, h(b1x, b1z) + lift, b1z,
      b2x, h(b2x, b2z) + lift, b2z,
    )
    idx.push(vert, vert + 2, vert + 1, vert + 1, vert + 2, vert + 3)
    vert += 4
  }

  for (let start = 0; start < path.distance; start += strideLen) {
    const end = Math.min(path.distance, start + dashLen)
    if (end - start < width * 0.45) continue
    for (let s = start; s < end; s += step) {
      const next = Math.min(end, s + step)
      path.sample(s, p0)
      path.sample(next, p1)
      const dx = p1.x - p0.x,
        dz = p1.z - p0.z
      const len = Math.hypot(dx, dz)
      if (len < 1e-4) continue
      pushQuad(p0.x, p0.z, p1.x, p1.z, -dz / len, dx / len, halfW)
    }
  }

  // 沿路径布置 2~3 个方向箭头，指示转场去向。
  const chevronCount = path.distance > width * 26 ? 3 : 2
  const wing = width * 2.15
  const barW = width * 0.48
  for (let k = 1; k <= chevronCount; k++) {
    const at = (path.distance * k) / (chevronCount + 1)
    path.sample(at, p0)
    path.sample(Math.min(path.distance, at + Math.max(1.5, width)), p1)
    const dx = p1.x - p0.x,
      dz = p1.z - p0.z
    const len = Math.hypot(dx, dz)
    if (len < 1e-4) continue
    const fx = dx / len,
      fz = dz / len
    const rx = -fz,
      rz = fx
    const tipX = p0.x + fx * wing * 0.55,
      tipZ = p0.z + fz * wing * 0.55
    for (const side of [-1, 1]) {
      const tailX = tipX - fx * wing + rx * side * wing * 0.78
      const tailZ = tipZ - fz * wing + rz * side * wing * 0.78
      const vx = tipX - tailX,
        vz = tipZ - tailZ
      const vl = Math.hypot(vx, vz)
      if (vl < 1e-4) continue
      pushQuad(tailX, tailZ, tipX, tipZ, -vz / vl, vx / vl, barW)
    }
  }

  // 起点圆环与终点汇聚环，给畜群起行与到达提供明确视觉落点。
  function ringAt(cx: number, cz: number, innerR: number, outerR: number, segments = 24) {
    for (let i = 0; i < segments; i++) {
      const a0 = (i / segments) * Math.PI * 2
      const a1 = ((i + 1) / segments) * Math.PI * 2
      const c0 = Math.cos(a0),
        s0 = Math.sin(a0)
      const c1 = Math.cos(a1),
        s1 = Math.sin(a1)
      const ix0 = cx + c0 * innerR,
        iz0 = cz + s0 * innerR
      const ox0 = cx + c0 * outerR,
        oz0 = cz + s0 * outerR
      const ix1 = cx + c1 * innerR,
        iz1 = cz + s1 * innerR
      const ox1 = cx + c1 * outerR,
        oz1 = cz + s1 * outerR
      pos.push(
        ix0, h(ix0, iz0) + lift, iz0,
        ox0, h(ox0, oz0) + lift, oz0,
        ix1, h(ix1, iz1) + lift, iz1,
        ox1, h(ox1, oz1) + lift, oz1,
      )
      idx.push(vert, vert + 2, vert + 1, vert + 1, vert + 2, vert + 3)
      vert += 4
    }
  }
  const originPt = path.points[0]
  const destPt = path.points[path.points.length - 1]
  ringAt(originPt.x, originPt.z, width * 1.4, width * 2.25)
  ringAt(destPt.x, destPt.z, width * 1.75, width * 2.75)

  const geometry = new BufferGeometry()
  geometry.setAttribute('position', new Float32BufferAttribute(pos, 3))
  geometry.setIndex(idx)
  const material = new MeshBasicMaterial({
    color: tone,
    transparent: true,
    opacity: 0.66,
    side: DoubleSide,
    depthWrite: false,
    polygonOffset: true,
    polygonOffsetFactor: -2,
    polygonOffsetUnits: -4,
    toneMapped: false,
  })
  const mesh = new Mesh(geometry, material)
  mesh.renderOrder = 2
  mesh.raycast = () => {}
  group.add(mesh)

  let baseOpacity = 0.66
  function setFocus(state: 'normal' | 'active' | 'dim') {
    baseOpacity = state === 'active' ? 0.94 : state === 'dim' ? 0.16 : 0.66
    material.opacity = baseOpacity
  }
  function pulse(time: number) {
    material.opacity = baseOpacity * (0.9 + 0.1 * Math.sin(time * 0.0032))
  }
  return { group, setFocus, pulse }
}

function alignToGround(body: Object3D, terrain: Terrain, x: number, z: number, yaw: number, size: number) {
  const h = terrain.sampleTerrainHeight
  const dx = Math.sin(yaw) * size * 0.5
  const dz = Math.cos(yaw) * size * 0.5
  const forward = h(x + dx, z + dz) - h(x - dx, z - dz)
  const lateral = h(x + dz, z - dx) - h(x - dz, z + dx)
  body.rotation.set(-Math.atan2(forward, size), yaw, Math.atan2(lateral, size), 'YXZ')
}

function transferTeam(
  edge: MapTransferEdge,
  path: ReturnType<typeof trail>,
  name: 'yang' | 'niu',
  terrain: Terrain,
  radius: number,
  queue: { period: number; phase: number },
) {
  const group = new Group()
  const cow = name === 'niu'
  const slots = cow ? cattleFormation : sheepFormation
  const limit = Math.min(path.distance * 0.043, path.gateWidth / (2 * gateClearance))
  const length = Math.min(bodyLength[name], limit)
  // 编队间距固定，缩放镜头或靠近门时只调整显示体长，不改变个体轨迹。
  const spacing = Math.min(limit, length * maxOverviewScale)
  const tail = slots[slots.length - 1][0] * spacing
  const speed = length * strideSpeed[name] * 1.8
  const tripMs = ((path.distance + tail) / speed) * 1000
  const start = queue.period
  if (!start) queue.phase *= tripMs
  queue.period += tripMs
  function elapsed(time: number) {
    return MathUtils.euclideanModulo(time + queue.phase - start, queue.period)
  }
  const gateRanges: Gap[] = []
  const guide = routeGuide(path, edge, terrain, radius)
  group.add(guide.group)
  const { contact, shadow, shade, alphaAttr } = contactShadows(slots.length, terrain)
  contact.frustumCulled = false
  group.add(contact)

  // 轻量化蹄下扬尘（单次合批 InstancedMesh，无阴影，零额外光照开销）。
  const puffsPerAnimal = 2
  const dustMaterial = new MeshBasicMaterial({
    color: '#d4c7ac',
    transparent: true,
    opacity: 0.24,
    depthWrite: false,
  })
  const dust = new InstancedMesh(new IcosahedronGeometry(1, 0), dustMaterial, slots.length * puffsPerAnimal)
  dust.castShadow = false
  dust.receiveShadow = false
  dust.frustumCulled = false
  dust.raycast = () => {}
  const dustDummy = new Object3D()
  const dustZero = new Object3D()
  dustZero.scale.setScalar(0.0001)
  dustZero.updateMatrix()
  for (let i = 0; i < slots.length * puffsPerAnimal; i++) dust.setMatrixAt(i, dustZero.matrix)
  dust.instanceMatrix.needsUpdate = true
  group.add(dust)

  const members = slots.map((slot) => {
    const body = new Group()
    const material = new MeshStandardMaterial({ color: cow ? '#342e2b' : '#f8f0da', transparent: true })
    solid(body, new IcosahedronGeometry(1, 1), material, 0, 0.38, -0.06).scale.set(0.21, 0.24, 0.44)
    solid(body, new IcosahedronGeometry(0.15, 1), material, 0, 0.48, 0.36)
    for (const z of [0.21, -0.31])
      for (const x of [0.12, -0.12])
        solid(body, new CylinderGeometry(0.045, 0.032, 0.28, 5), material, x, 0.14, z)
    body.traverse((part) => {
      part.castShadow = false
    })
    group.add(body)
    return {
      slot,
      body,
      material,
      rig: null as AnimatedAnimal | null,
      positioned: false,
    }
  })
  const dustDay = new Color('#d4c7ac')
  const dustNight = new Color('#5f7189')
  const animalGlow = new Color(cow ? 0x161d2b : 0x121824)
  let night = 0
  function light(dark: number) {
    night = dark
    // 调低平涂自发光，让冷月主光与反向轮廓光清晰刻画牛羊体积感。
    for (const member of members) {
      member.material.emissive.copy(animalGlow).multiplyScalar(dark)
    }
    dustMaterial.color.lerpColors(dustDay, dustNight, dark)
    dustMaterial.opacity = MathUtils.lerp(0.24, 0.14, dark) * opacity
  }
  let template: AnimatedModel | null = null
  void loadAnimatedModel(name).then(async (model) => {
    if (!group.parent?.parent) return
    if (model) {
      template = model
      return
    }
    const parts = await loadModel(name)
    if (!parts || !group.parent?.parent) return
    const [part] = parts
    for (const member of members) {
      disposeTree(member.body)
      member.material = part.material.clone()
      member.material.transparent = true
      const mesh = new Mesh(part.geometry, member.material)
      mesh.receiveShadow = true
      mesh.renderOrder = 3
      member.body.add(mesh)
    }
    light(night)
  })

  const centre = new Vector3(),
    before = new Vector3(),
    after = new Vector3()
  const h = terrain.sampleTerrainHeight
  const fadeSpan = Math.min(path.distance * 0.18, Math.max(length * 4.5, 14))
  let opacity = 1
  function focus(state: 'normal' | 'active' | 'dim') {
    opacity = state === 'dim' ? 0.28 : 1
    contact.material.opacity = opacity
    dustMaterial.opacity = MathUtils.lerp(0.24, 0.14, night) * opacity
    guide.setFocus(state)
  }
  function animate(time: number, overviewScale: number, delta: number) {
    guide.pulse(time)
    const t = elapsed(time)
    const moving = t < tripMs
    contact.visible = moving
    dust.visible = moving
    if (!moving) {
      // 同一轮换队列只保留出发队伍的骨架，最多 8 队 × 7 只。
      for (const member of members) {
        member.positioned = false
        member.body.visible = false
        if (member.rig) {
          disposeTree(member.body, false)
          member.rig = null
        }
      }
      return
    }
    const progress = (t / tripMs) * (path.distance + tail)
    // 门前收回远景放大，队尾离门后再自然散开。
    let gateRoom = path.distance + tail - progress
    for (let i = 0; i < gateRanges.length; i++) {
      const range = gateRanges[i]
      gateRoom = Math.min(gateRoom, Math.max(range[0] - progress, progress - range[1]))
    }
    const scale = MathUtils.lerp(
      length,
      Math.min(spacing, length * overviewScale),
      MathUtils.smoothstep(gateRoom, 0, 3 * tail),
    )
    for (let i = 0; i < members.length; i++) {
      const member = members[i]
      const [lag, baseLat, scaleFactor, phaseOffset] = member.slot
      const body = member.body
      const rawAt = progress - lag * spacing
      const at = MathUtils.clamp(rawAt, 0, path.distance)
      // 保持完整真实体长，仅用透明度柔和进出起终点，彻底避免 0→1 缩放造成的“从地里钻出”观感。
      const fade =
        rawAt <= 0 || rawAt >= path.distance
          ? 0
          : MathUtils.smoothstep(at, 0, fadeSpan) * MathUtils.smoothstep(path.distance - at, 0, fadeSpan)
      const alpha = fade * opacity
      body.visible = alpha > 0.02
      if (!body.visible) {
        member.positioned = false
        shadow(i, path.points[0].x, path.points[0].z, 0.01, 0)
        for (let p = 0; p < puffsPerAnimal; p++) dust.setMatrixAt(i * puffsPerAnimal + p, dustZero.matrix)
        continue
      }
      path.sample(at, centre)
      path.sample(Math.max(0, at - length * 0.45), before)
      path.sample(Math.min(path.distance, at + length * 0.45), after)
      const yaw = Math.atan2(after.x - before.x, after.z - before.z)
      const fx = Math.sin(yaw),
        fz = Math.cos(yaw)
      const rx = Math.cos(yaw),
        rz = -Math.sin(yaw)

      const size = scale * scaleFactor
      const lateral = baseLat * length
      const x = centre.x + rx * lateral
      const z = centre.z + rz * lateral
      const groundY = h(x, z)
      if (template && !member.rig) {
        disposeTree(body, false)
        const rig = new AnimatedAnimal(template, true)
        member.rig = rig
        member.material = rig.material
        member.material.emissive.copy(animalGlow).multiplyScalar(night)
        body.add(rig)
      }
      member.material.opacity = alpha
      // 使用个体在弯道、坡面和门口收队时实际走过的三维距离。
      const previous = body.position
      const velocity =
        member.positioned && delta > 0
          ? Math.hypot(x - previous.x, groundY - previous.y, z - previous.z) / delta
          : speed
      body.position.set(x, groundY, z)
      body.scale.setScalar(size)
      alignToGround(body, terrain, x, z, yaw, size)
      let cycleBase = (phaseOffset + time * 0.001) % 1
      if (member.rig) {
        const walk = member.rig.play('Walk')
        walk.timeScale = MathUtils.clamp(velocity / (size * strideSpeed[name]), 0.6, 2.4)
        member.rig.advance(delta, false)
        cycleBase = walk.time / walk.getClip().duration
      }
      member.positioned = true
      shadow(i, x, z, size * 0.5, fade)

      // 扬尘跟随实际步态相位。
      for (let p = 0; p < puffsPerAnimal; p++) {
        const life = (cycleBase + p * 0.5) % 1
        const puffScale = Math.sin(life * Math.PI) * fade * size * (cow ? 0.15 : 0.13)
        if (puffScale < 0.015) {
          dust.setMatrixAt(i * puffsPerAnimal + p, dustZero.matrix)
          continue
        }
        const backDist = size * (0.42 + life * 0.85)
        const sideJit = (p === 0 ? -0.14 : 0.14) * size * (0.6 + life)
        const px = x - fx * backDist + rx * sideJit
        const pz = z - fz * backDist + rz * sideJit
        const py = h(px, pz) + size * (0.07 + life * 0.28)
        dustDummy.position.set(px, py, pz)
        dustDummy.rotation.set(life * 2.1, phaseOffset + p * 1.9, life * 1.4)
        dustDummy.scale.set(puffScale * 1.15, puffScale * 0.78, puffScale * 1.15)
        dustDummy.updateMatrix()
        dust.setMatrixAt(i * puffsPerAnimal + p, dustDummy.matrix)
      }
    }
    shade.needsUpdate = true
    alphaAttr.needsUpdate = true
    dust.instanceMatrix.needsUpdate = true
  }
  return {
    edge,
    points: path.points,
    lengths: path.lengths,
    anchor: path.anchor,
    ahead: path.ahead,
    gateRanges,
    length,
    tail,
    elapsed,
    tripMs,
    get period() {
      return queue.period
    },
    group,
    members,
    animate,
    focus,
    light,
  }
}

const localLength = 2.12 // 简模中一体长对应的局部单位
const maxPastureRigs = 48

function walkTarget(a: Animal, ring: Point[], obstacles: Footprint[], size: number) {
  const start: Point = [a.x, a.z]
  for (let attempt = 0; attempt < 16; attempt++) {
    const angle = a.angle + (Math.random() - 0.5) * (attempt < 6 ? Math.PI : 2 * Math.PI)
    const distance = size * (2 + Math.random() * 4)
    const dx = Math.sin(angle) * distance
    const dz = Math.cos(angle) * distance
    const end: Point = [a.x + dx, a.z + dz]
    if (!pointInPolygon(end, ring)) continue
    if (obstacles.some((o) => o !== a && pointToSegmentDist([o.x, o.z], start, end) < a.radius + o.radius))
      continue
    // 凹多边形需要检查整段。半个采样间隔不超过预留的漂移量，覆盖采样点之间的足迹。
    const steps = Math.ceil(distance / (2 * a.stride))
    let safe = true
    for (let i = 1; i <= steps; i++) {
      const t = i / steps
      if (clearance([a.x + dx * t, a.z + dz * t], ring) < a.radius) {
        safe = false
        break
      }
    }
    if (safe) return { angle, distance }
  }
  return null
}

function pastureAnimal(
  a: Animal,
  rig: AnimatedAnimal,
  name: Species,
  ring: Point[],
  obstacles: Footprint[],
  terrain: Terrain,
) {
  let state: Behaviour = 'Idle'
  let target: ReturnType<typeof walkTarget> = null
  let remaining = 0

  function choose(size: number) {
    // 行走结束先停留。找不到安全路径时也留在原地。
    const roll = Math.random() * (state === 'Walk' ? 0.75 : 1)
    target = roll >= 0.75 ? walkTarget(a, ring, obstacles, size) : null
    state = target ? 'Walk' : roll < 0.45 ? 'Graze' : 'Idle'
    remaining = target ? 32 : 4 + Math.random() * 7
    rig.play(state)
  }

  return (delta: number, overviewScale: number) => {
    const size = a.unit * localLength * overviewScale
    remaining -= delta
    if (remaining <= 0) choose(size)
    if (target) {
      const turn = target.angle - a.angle
      const limit = delta * 2.8
      a.angle += MathUtils.clamp(turn, -limit, limit)
      // 转身期间放慢步态，朝向对齐后按原生步幅前进。
      const pace = Math.abs(turn) > limit ? 0.35 : 1
      rig.play('Walk').timeScale = pace
      if (pace === 1) {
        const step = Math.min(target.distance, size * strideSpeed[name] * delta)
        const x = a.x + Math.sin(a.angle) * step
        const z = a.z + Math.cos(a.angle) * step
        if (obstacles.some((o) => o !== a && Math.hypot(x - o.x, z - o.z) < a.radius + o.radius)) {
          choose(size)
        } else {
          a.x = x
          a.z = z
          target.distance -= step
          if (target.distance <= 0) choose(size)
        }
      }
    }
    rig.position.set(a.x, terrain.sampleTerrainHeight(a.x, a.z), a.z)
    rig.scale.setScalar(size)
    alignToGround(rig, terrain, a.x, a.z, a.angle, size)
    rig.advance(delta, overviewScale > 1.6)
  }
}

function flock(
  ring: Point[],
  center: Point,
  data: ZoneOverlayData,
  terrain: Terrain,
  obstacles: Footprint[],
  upgrade: Upgrade,
  budget: number,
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
  const updates: Array<(time: number, overviewScale: number, delta: number) => void> = []
  const materials: Array<{ material: MeshStandardMaterial; cow: boolean }> = []
  let night = 0
  function light(dark: number) {
    night = dark
    for (const { material, cow } of materials) {
      material.emissive.set(cow ? 0x151c29 : 0x101622).multiplyScalar(dark)
    }
  }
  function addBatch(name: Species, animals: Animal[], animated: boolean) {
    if (!animals.length) return
    const fallback = fallbackFlock(animals, terrain)
    root.add(fallback)
    const { contact, shadow, shade, shadows } = contactShadows(animals.length, terrain)
    animals.forEach((a, i) => shadow(i, a.x, a.z, a.unit))
    root.add(contact)

    if (animated) {
      void loadAnimatedModel(name).then((model) => {
        if (!root.parent?.parent) return
        if (!model) return useStatic()
        const movers = animals.map((animal) => {
          const rig = new AnimatedAnimal(model)
          materials.push({ material: rig.material, cow: name === 'niu' })
          root.add(rig)
          return pastureAnimal(animal, rig, name, ring, obstacles, terrain)
        })
        contact.frustumCulled = false
        updates.push((_, overviewScale, delta) => {
          for (let i = 0; i < movers.length; i++) {
            movers[i](delta, overviewScale)
            const a = animals[i]
            shadow(i, a.x, a.z, a.unit * overviewScale)
          }
          shade.needsUpdate = true
        })
        light(night)
        root.remove(fallback)
        disposeTree(fallback)
      })
    } else useStatic()

    function useStatic() {
      upgrade(name, ([part]) => {
        const mesh = new InstancedMesh(part.geometry, part.material.clone(), animals.length)
        mesh.instanceMatrix.setUsage(DynamicDrawUsage)
        mesh.castShadow = mesh.receiveShadow = true
        materials.push({ material: mesh.material, cow: name === 'niu' })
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
        move(0, maxOverviewScale)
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
  }
  const quota = Math.min(placed, budget)
  const sheepQuota = Math.round((quota * batches.yang.length) / Math.max(1, placed))
  for (const name of ['yang', 'niu'] as const) {
    const limit = name === 'yang' ? sheepQuota : quota - sheepQuota
    addBatch(name, batches[name].slice(0, limit), true)
    addBatch(name, batches[name].slice(limit), false)
  }
  function animate(time: number, overviewScale: number, delta: number) {
    if (root.visible) for (let i = 0; i < updates.length; i++) updates[i](time, overviewScale, delta)
  }
  return { root, animate, light, quota }
}

function disposeTree(root: Object3D, disposeTextures = true) {
  const materials = new Set<MeshStandardMaterial | MeshBasicMaterial | LineBasicMaterial | ShaderMaterial>()
  root.traverse((obj) => {
    if (obj instanceof AnimatedAnimal) obj.dispose()
    if (obj instanceof SkinnedMesh) obj.skeleton.dispose()
    if (obj instanceof InstancedMesh) obj.dispose()
    if (obj instanceof Mesh || obj instanceof LineSegments) {
      // 路线轮换时骨架和材质独立释放，共享的蒙皮几何与贴图随场景释放。
      if (disposeTextures || !(obj instanceof SkinnedMesh)) obj.geometry.dispose()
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

  // 檐下暖黄灯具与短半径无阴影点光源，夜间点亮剪毛棚门前场地形成冷月暖灯层次。
  const lampRig = new Group()
  const lanternBody = new MeshStandardMaterial({ color: '#3b352f', roughness: 0.7 })
  const warmGlow = new MeshBasicMaterial({ color: '#ffcb7a', toneMapped: false, transparent: true })
  const warmHalo = new MeshBasicMaterial({
    color: '#ffbe63',
    transparent: true,
    opacity: 0.28,
    blending: AdditiveBlending,
    depthWrite: false,
    toneMapped: false,
  })
  const eavesBulbGeo = new SphereGeometry(0.026, 10, 8)
  const eavesHaloGeo = new SphereGeometry(0.066, 12, 8)
  const capGeo = new CylinderGeometry(0.034, 0.048, 0.022, 10)
  const bulbs: Object3D[] = []
  const halos: Object3D[] = []
  const lampSpots: ReadonlyArray<readonly [number, number, number]> = [
    [-0.24, 0.37, 0.41],
    [0.32, 0.37, 0.41],
    [0.0, 0.37, -0.41],
  ]
  for (const [lx, ly, lz] of lampSpots) {
    const cap = new Mesh(capGeo, lanternBody)
    cap.position.set(lx, ly + 0.022, lz)
    lampRig.add(cap)
    const bulb = new Mesh(eavesBulbGeo, warmGlow)
    bulb.position.set(lx, ly, lz)
    bulb.visible = false
    lampRig.add(bulb)
    bulbs.push(bulb)
    const halo = new Mesh(eavesHaloGeo, warmHalo)
    halo.position.set(lx, ly - 0.01, lz)
    halo.visible = false
    lampRig.add(halo)
    halos.push(halo)
  }
  const yardLight = new PointLight('#ffcb7a', 0, unit * 3.8, 1.45)
  yardLight.castShadow = false
  yardLight.position.set(0.04, 0.48, 0.64)
  lampRig.add(yardLight)
  group.add(lampRig)

  const nightLampPower = Math.pow(Math.max(4, unit), 1.45) * 1.45
  let modelMaterial: MeshStandardMaterial | null = null
  let current = lightingPresets.day
  windowLight.emissive.set(0xffcb7a)
  roof.emissive.set(0x0d1422)
  function setLighting(state: Lighting) {
    current = state
    windowLight.emissiveIntensity = 1.15 * state.bulbs + 0.7 * state.night
    roof.emissiveIntensity = state.night
    if (modelMaterial) modelMaterial.emissiveIntensity = state.night
    warmGlow.opacity = state.bulbs
    warmHalo.opacity = 0.28 * state.night
    for (const bulb of bulbs) bulb.visible = state.bulbs > 0
    for (const halo of halos) halo.visible = state.night > 0
    yardLight.intensity = nightLampPower * state.yard
  }

  upgrade('yangmaopeng', ([part]) => {
    group.remove(lampRig)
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
    modelMaterial = part.material.clone()
    modelMaterial.emissive.set(0x0e1624)
    const model = solid(group, part.geometry, modelMaterial, 0, 0, 0)
    model.rotation.y = Math.PI / 2
    model.scale.setScalar(1.5)
    // 贴合写实剪毛棚的门廊与檐口高度重新挂回暖灯组。
    lampRig.position.set(0, 0.06, 0)
    group.add(lampRig)
    setLighting(current)
  })
  return { group, setLighting }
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
  // 顶部水位液位传感指示灯，夜间提亮以便快速识别饮水设施位置。
  const beaconMat = new MeshBasicMaterial({ color: '#5ce8d0', toneMapped: false })
  const beacon = new Mesh(new SphereGeometry(0.036, 10, 8), beaconMat)
  beacon.position.set(-0.27, 0.86, 0)
  group.add(beacon)
  const beaconHalo = new Mesh(
    new SphereGeometry(0.105, 12, 8),
    new MeshBasicMaterial({
      color: '#5ce8d0',
      transparent: true,
      opacity: 0.42,
      blending: AdditiveBlending,
      depthWrite: false,
      toneMapped: false,
    }),
  )
  beaconHalo.position.copy(beacon.position)
  beaconHalo.visible = false
  group.add(beaconHalo)

  const dayColor = new Color('#4ec9b5')
  const nightColor = new Color('#7affea')
  function setNight(night: number) {
    beacon.scale.setScalar(MathUtils.lerp(0.9, 1.38, night))
    beaconMat.color.lerpColors(dayColor, nightColor, night)
    beaconHalo.material.opacity = 0.42 * night
    beaconHalo.visible = night > 0
  }
  return { group, setNight }
}

interface HayCanvases {
  sideColor: HTMLCanvasElement
  sideBump: HTMLCanvasElement
  capColor: HTMLCanvasElement
  capBump: HTMLCanvasElement
}

let cachedHayCanvases: HayCanvases | null = null

// 懒生成干草卷的侧面草丝贴图、端面螺旋卷纹贴图及对应凹凸贴图，整页只绘制一次。
function getHayCanvases(): HayCanvases | null {
  if (cachedHayCanvases) return cachedHayCanvases
  if (typeof document === 'undefined') return null
  const size = 512
  const make = () => {
    const c = document.createElement('canvas')
    c.width = c.height = size
    return c
  }
  const sideColor = make(),
    sideBump = make(),
    capColor = make(),
    capBump = make()
  const sc = sideColor.getContext('2d')!
  const sb = sideBump.getContext('2d')!
  const cc = capColor.getContext('2d')!
  const cb = capBump.getContext('2d')!
  const rand = randomSource()
  const tones = [
    { hex: '#6f5122', h: 52 },
    { hex: '#8e6b31', h: 92 },
    { hex: '#ad8742', h: 132 },
    { hex: '#c5a055', h: 168 },
    { hex: '#d7b76c', h: 204 },
    { hex: '#e5cc88', h: 235 },
    { hex: '#f0dfa6', h: 252 },
  ]

  // 1. 侧面：密集交错的麦秆纤维 + 细麻绳缠绕纹理（u 方向无缝平铺）。
  sc.fillStyle = '#997537'
  sc.fillRect(0, 0, size, size)
  sb.fillStyle = '#5a5a5a'
  sb.fillRect(0, 0, size, size)
  for (let i = 0; i < 3400; i++) {
    const x = rand() * size
    const y = rand() * size
    const len = 14 + rand() * 38
    // 兼顾顺卷方向与纵横交错草茎，还原打捆机压紧后的乱草纤维质感。
    const angle = (rand() < 0.58 ? (rand() - 0.5) * 0.65 : (rand() - 0.5) * Math.PI)
    const dx = Math.cos(angle) * len
    const dy = Math.sin(angle) * len
    const w = 0.8 + rand() * 1.9
    const tone = tones[Math.floor(Math.pow(rand(), 0.92) * tones.length)]
    sc.strokeStyle = tone.hex
    sc.lineWidth = w
    sb.strokeStyle = `rgb(${tone.h},${tone.h},${tone.h})`
    sb.lineWidth = w + 0.4
    for (const wrapX of [-size, 0, size]) {
      const x0 = x + wrapX
      if (x0 + Math.abs(dx) < 0 || x0 - Math.abs(dx) > size) continue
      sc.beginPath()
      sc.moveTo(x0 - dx * 0.5, y - dy * 0.5)
      sc.lineTo(x0 + dx * 0.5, y + dy * 0.5)
      sc.stroke()
      sb.beginPath()
      sb.moveTo(x0 - dx * 0.5, y - dy * 0.5)
      sb.lineTo(x0 + dx * 0.5, y + dy * 0.5)
      sb.stroke()
    }
  }
  // 两侧端缘轻微压暗，强化圆捆边缘阴影与草丝层次。
  const edgeShade = sc.createLinearGradient(0, 0, 0, size)
  edgeShade.addColorStop(0, 'rgba(65,45,18,0.34)')
  edgeShade.addColorStop(0.08, 'rgba(65,45,18,0)')
  edgeShade.addColorStop(0.92, 'rgba(65,45,18,0)')
  edgeShade.addColorStop(1, 'rgba(65,45,18,0.34)')
  sc.fillStyle = edgeShade
  sc.fillRect(0, 0, size, size)
  // 细密淡色打包网线/麻绳。
  for (const frac of [0.16, 0.38, 0.62, 0.84]) {
    const py = frac * size
    sc.strokeStyle = 'rgba(222,202,150,0.48)'
    sc.lineWidth = 2.2
    sc.beginPath()
    sc.moveTo(0, py)
    sc.lineTo(size, py)
    sc.stroke()
    sb.strokeStyle = '#383838'
    sb.lineWidth = 3.2
    sb.beginPath()
    sb.moveTo(0, py)
    sb.lineTo(size, py)
    sb.stroke()
  }

  // 2. 端面：高密度螺旋盘卷干草草丝。
  const mid = size / 2
  const maxR = mid - 2
  const baseGrad = cc.createRadialGradient(mid, mid, 6, mid, mid, maxR)
  baseGrad.addColorStop(0, '#6a4d20')
  baseGrad.addColorStop(0.35, '#9d7939')
  baseGrad.addColorStop(0.85, '#b89249')
  baseGrad.addColorStop(1, '#7a5926')
  cc.fillStyle = baseGrad
  cc.fillRect(0, 0, size, size)
  cb.fillStyle = '#525252'
  cb.fillRect(0, 0, size, size)

  // 先绘柔和的阿基米德螺旋暗缝作为卷层底影。
  for (let pass = 0; pass < 2; pass++) {
    cc.beginPath()
    cb.beginPath()
    const turns = 7.5
    const steps = 420
    for (let i = 0; i <= steps; i++) {
      const t = i / steps
      const a = t * Math.PI * 2 * turns + pass * 0.25
      const r = 8 + t * (maxR - 12) + Math.sin(a * 3.7) * 2.5
      const px = mid + Math.cos(a) * r
      const py = mid + Math.sin(a) * r
      if (i === 0) {
        cc.moveTo(px, py)
        cb.moveTo(px, py)
      } else {
        cc.lineTo(px, py)
        cb.lineTo(px, py)
      }
    }
    cc.strokeStyle = pass === 0 ? 'rgba(72,50,18,0.42)' : 'rgba(232,206,138,0.22)'
    cc.lineWidth = pass === 0 ? 4.5 : 2.2
    cc.stroke()
    cb.strokeStyle = pass === 0 ? '#2a2a2a' : '#b8b8b8'
    cb.lineWidth = pass === 0 ? 5 : 2.5
    cb.stroke()
  }

  // 沿切向叠加数千根短草茎，形成蓬松自然的螺旋草卷端面。
  for (let i = 0; i < 4200; i++) {
    const r = Math.sqrt(rand()) * (maxR - 4)
    const theta = rand() * Math.PI * 2
    const cx = mid + Math.cos(theta) * r
    const cy = mid + Math.sin(theta) * r
    // 大多数草茎沿切向盘卷，小比例向外轻微散乱翘出。
    const tangent = theta + Math.PI / 2 + (rand() - 0.5) * (rand() < 0.78 ? 0.55 : 1.9)
    const len = 8 + rand() * 24 * (0.45 + 0.55 * (r / maxR))
    const dx = Math.cos(tangent) * len * 0.5
    const dy = Math.sin(tangent) * len * 0.5
    const w = 0.8 + rand() * 1.85
    const tone = tones[Math.floor(Math.pow(rand(), 0.88) * tones.length)]
    cc.strokeStyle = tone.hex
    cc.lineWidth = w
    cc.beginPath()
    cc.moveTo(cx - dx, cy - dy)
    cc.lineTo(cx + dx, cy + dy)
    cc.stroke()
    cb.strokeStyle = `rgb(${tone.h},${tone.h},${tone.h})`
    cb.lineWidth = w + 0.3
    cb.beginPath()
    cb.moveTo(cx - dx, cy - dy)
    cb.lineTo(cx + dx, cy + dy)
    cb.stroke()
  }

  cachedHayCanvases = { sideColor, sideBump, capColor, capBump }
  return cachedHayCanvases
}

function makeHayTexture(canvas: HTMLCanvasElement, srgb: boolean, wrapU: boolean) {
  const tex = new CanvasTexture(canvas)
  if (srgb) tex.colorSpace = SRGBColorSpace
  if (wrapU) tex.wrapS = RepeatWrapping
  tex.anisotropy = 4
  tex.needsUpdate = true
  return tex
}

function hayRoll() {
  const group = new Group()
  const geometry = new CylinderGeometry(0.47, 0.47, 0.98, 36, 12)
  const pos = geometry.getAttribute('position')
  for (let i = 0; i < pos.count; i++) {
    const x = pos.getX(i),
      y = pos.getY(i),
      z = pos.getZ(i)
    const r = Math.hypot(x, z)
    const theta = Math.atan2(z, x)
    if (r > 0.04) {
      // 柔化圆柱肩部棱角、叠加轻微打捆起伏与绳槽压痕，消除硬质塑料圆筒感。
      const edgeT = MathUtils.smoothstep(Math.abs(y), 0.34, 0.49)
      const bevel = 1 - edgeT * 0.07
      const barrel = 1 + 0.032 * Math.cos((y / 0.49) * Math.PI * 0.5)
      const lump =
        1 +
        0.024 * Math.sin(theta * 5 + y * 9.5) +
        0.015 * Math.cos(theta * 11 - y * 13) +
        0.01 * Math.sin(theta * 17 + y * 6)
      let cinch = 1
      for (const band of [-0.33, -0.11, 0.11, 0.33]) {
        cinch -= 0.018 * Math.exp(-(((y - band) / 0.038) ** 2))
      }
      const scale = bevel * barrel * lump * cinch
      pos.setX(i, x * scale)
      pos.setZ(i, z * scale)
    }
    if (Math.abs(y) > 0.46) {
      const jitter = 0.016 * Math.sin(r * 15 + theta * 5) + 0.01 * Math.cos(theta * 9)
      pos.setY(i, y + Math.sign(y) * jitter)
    }
  }
  geometry.computeVertexNormals()

  const canvases = getHayCanvases()
  const sideMat = new MeshStandardMaterial({
    color: canvases ? '#ffffff' : '#c9a252',
    map: canvases ? makeHayTexture(canvases.sideColor, true, true) : null,
    bumpMap: canvases ? makeHayTexture(canvases.sideBump, false, true) : null,
    bumpScale: 0.045,
    roughness: 0.98,
    metalness: 0,
  })
  const capMat = new MeshStandardMaterial({
    color: canvases ? '#ffffff' : '#b78e40',
    map: canvases ? makeHayTexture(canvases.capColor, true, false) : null,
    bumpMap: canvases ? makeHayTexture(canvases.capBump, false, false) : null,
    bumpScale: 0.05,
    roughness: 0.99,
    metalness: 0,
  })
  const bale = new Mesh(geometry, [sideMat, capMat, capMat])
  bale.position.set(0, 0.43, 0)
  bale.rotation.x = Math.PI / 2
  bale.castShadow = bale.receiveShadow = true
  group.add(bale)

  // 细麻绳扎带，贴合绳槽微陷而不喧宾夺主。
  const twine = new MeshStandardMaterial({ color: '#c4ab74', roughness: 0.95, metalness: 0 })
  for (const z of [-0.33, -0.11, 0.11, 0.33]) {
    solid(group, new TorusGeometry(0.471, 0.0055, 5, 32), twine, 0, 0.43, z)
  }
  return group
}

function hardware(device: ZoneOverlayData['devices'][number]) {
  const group = new Group()
  const dark = new MeshStandardMaterial({ color: '#34424d' })
  const white = new MeshStandardMaterial({ color: '#ecf0eb' })
  const panel = new MeshStandardMaterial({ color: '#102434', roughness: 0.34 })
  const lampColor = device.online ? '#43ffda' : '#deb573'
  const lampMat = new MeshBasicMaterial({ color: lampColor, toneMapped: false })
  const lamp = new Mesh(new SphereGeometry(0.042, 10, 6), lampMat)
  const halo = new Mesh(
    new SphereGeometry(0.115, 12, 8),
    new MeshBasicMaterial({
      color: device.online ? '#5efce8' : '#ffd17a',
      transparent: true,
      opacity: 0.46,
      blending: AdditiveBlending,
      depthWrite: false,
      toneMapped: false,
    }),
  )
  halo.visible = false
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
  halo.position.copy(lamp.position)
  group.add(lamp, halo)
  const dayColor = lampMat.color.clone()
  const nightColor = new Color(device.online ? '#7affea' : '#ffe08a')
  panel.emissive.set(device.online ? 0x164c66 : 0x4a3618)
  function setNight(night: number) {
    lamp.scale.setScalar(MathUtils.lerp(1, 1.45, night))
    lampMat.color.lerpColors(dayColor, nightColor, night)
    halo.visible = night > 0
    halo.material.opacity = 0.46 * night
    panel.emissiveIntensity = night
  }
  return { group, setNight }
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

function pointToSegmentDist([px, pz]: Point, [ax, az]: Point, [bx, bz]: Point) {
  const dx = bx - ax,
    dz = bz - az
  const t = Math.max(0, Math.min(1, ((px - ax) * dx + (pz - az) * dz) / (dx * dx + dz * dz || 1)))
  return Math.hypot(px - ax - t * dx, pz - az - t * dz)
}

function nearestFence(point: Point, ring: Point[]) {
  let bestDist = Infinity
  let bestEdge = 0
  let tx = 1,
    tz = 0
  for (let i = 0; i < ring.length; i++) {
    const a = ring[i],
      b = ring[(i + 1) % ring.length]
    const d = pointToSegmentDist(point, a, b)
    if (d < bestDist) {
      bestDist = d
      bestEdge = i
      const len = Math.hypot(b[0] - a[0], b[1] - a[1]) || 1
      tx = (b[0] - a[0]) / len
      tz = (b[1] - a[1]) / len
    }
  }
  return { dist: bestDist, edgeIndex: bestEdge, tx, tz }
}

function segmentIntersection(a: Point, b: Point, c: Point, d: Point): Point | null {
  const rx = b[0] - a[0],
    rz = b[1] - a[1]
  const sx = d[0] - c[0],
    sz = d[1] - c[1]
  const denom = rx * sz - rz * sx
  if (Math.abs(denom) < 1e-8) return null
  const qpx = c[0] - a[0],
    qpz = c[1] - a[1]
  const t = (qpx * sz - qpz * sx) / denom
  const u = (qpx * rz - qpz * rx) / denom
  if (t >= 0 && t <= 1 && u >= 0 && u <= 1) return [a[0] + t * rx, a[1] + t * rz]
  return null
}

function collectNoGoZones(
  zoneId: string,
  ring: Point[],
  center: Point,
  projection: Projection,
  transfers: MapTransferEdge[],
) {
  const tolerance = projection.radius * 1e-5
  const sharedEdges = new Set<number>()
  const gates: Point[] = []
  const corridors: Array<[Point, Point]> = []
  const neighborGates = new Map<string, Point>()

  for (const [otherId, otherRing] of projection.rings) {
    if (otherId === zoneId) continue
    for (let i = 0; i < ring.length; i++) {
      const [x, z] = ring[i],
        [u, v] = ring[(i + 1) % ring.length]
      const length = Math.hypot(u - x, v - z)
      if (length <= tolerance) continue
      const dx = (u - x) / length,
        dz = (v - z) / length
      for (let j = 0; j < otherRing.length; j++) {
        const [a, b] = otherRing[j],
          [c, d] = otherRing[(j + 1) % otherRing.length]
        if (
          Math.abs((a - x) * dz - (b - z) * dx) > tolerance ||
          Math.abs((c - x) * dz - (d - z) * dx) > tolerance
        )
          continue
        const p = (a - x) * dx + (b - z) * dz,
          q = (c - x) * dx + (d - z) * dz
        if (Math.min(length, Math.max(p, q)) - Math.max(0, Math.min(p, q)) > tolerance) {
          sharedEdges.add(i)
        }
      }
    }
    const gate = sharedGate(ring, otherRing, tolerance)
    if (gate) {
      neighborGates.set(otherId, gate.center)
      gates.push(gate.center)
      corridors.push([center, gate.center])
    }
  }

  for (const edge of transfers) {
    if (edge.fromZoneId !== zoneId && edge.toZoneId !== zoneId) continue
    const otherId = edge.fromZoneId === zoneId ? edge.toZoneId : edge.fromZoneId
    if (neighborGates.has(otherId)) continue
    const otherRing = projection.rings.get(otherId)
    if (!otherRing) continue
    // 非相邻分区的跨场转场路线：同样避开边界穿出点与起止走廊。
    let ox = 0,
      oz = 0
    for (const [px, pz] of otherRing) {
      ox += px
      oz += pz
    }
    const otherCenter: Point = [ox / otherRing.length, oz / otherRing.length]
    corridors.push([center, otherCenter])
    for (let i = 0; i < ring.length; i++) {
      const hit = segmentIntersection(center, otherCenter, ring[i], ring[(i + 1) % ring.length])
      if (hit) gates.push(hit)
    }
  }
  return { sharedEdges, gates, corridors }
}

function pickFacilitySpot(
  ring: Point[],
  center: Point,
  space: number,
  propRadius: number,
  spanHalf: number,
  shedRadius: number,
  sharedEdges: Set<number>,
  gates: Point[],
  corridors: Array<[Point, Point]>,
  obstacles: Footprint[],
) {
  const fenceSafe = Math.min(space * 0.62, propRadius + Math.min(3.5, Math.max(1.8, space * 0.08)))
  const minClear = Math.min(space * 0.48, propRadius * 1.15 + 0.8)
  const gateSafe = Math.max(18, propRadius * 4.8)
  const corridorSafe = Math.max(12, propRadius * 3.2)
  const candidates: Point[] = []

  // 1. 沿每条围栏边内缩取样（刻意避开共享边中点的转场门口）。
  for (let i = 0; i < ring.length; i++) {
    const [x, z] = ring[i],
      [u, v] = ring[(i + 1) % ring.length]
    const len = Math.hypot(u - x, v - z)
    if (len < 1e-3) continue
    const dx = (u - x) / len,
      dz = (v - z) / len
    const mx = (x + u) / 2,
      mz = (z + v) / 2
    let nx = -dz,
      nz = dx
    if (!pointInPolygon([mx + nx * Math.min(1, space * 0.2), mz + nz * Math.min(1, space * 0.2)], ring)) {
      nx = -nx
      nz = -nz
    }
    const fractions = sharedEdges.has(i) ? [0.16, 0.26, 0.74, 0.84] : [0.2, 0.35, 0.5, 0.65, 0.8]
    for (const frac of fractions) {
      for (const mult of [1.18, 1.55]) {
        const px = x + (u - x) * frac + nx * fenceSafe * mult
        const pz = z + (v - z) * frac + nz * fenceSafe * mult
        candidates.push([px, pz])
      }
    }
  }
  // 2. 各拐角向内回退取样（澳洲牧场水罐与草卷常靠外角放置，远离门道）。
  for (const [vx, vz] of ring) {
    const dx = center[0] - vx,
      dz = center[1] - vz
    const len = Math.hypot(dx, dz) || 1
    for (const mult of [1.5, 2.2]) {
      candidates.push([vx + (dx / len) * fenceSafe * mult, vz + (dz / len) * fenceSafe * mult])
    }
  }
  // 3. 内切圆兜底采样，确保极窄或异形地块仍有合法落点。
  const fallbackR = Math.max(shedRadius + propRadius + 2.2, Math.min(space * 0.78, space - fenceSafe))
  for (let i = 0; i < 24; i++) {
    const angle = ((i + 0.5) * Math.PI) / 12
    candidates.push([center[0] + fallbackR * Math.cos(angle), center[1] + fallbackR * Math.sin(angle)])
  }

  let best: { x: number; z: number; tx: number; tz: number; score: number } | null = null
  for (const pt of candidates) {
    if (!pointInPolygon(pt, ring)) continue
    const near = nearestFence(pt, ring)
    const probes: Point[] =
      spanHalf > 0
        ? [
            pt,
            [pt[0] - near.tx * spanHalf, pt[1] - near.tz * spanHalf],
            [pt[0] + near.tx * spanHalf, pt[1] + near.tz * spanHalf],
          ]
        : [pt]

    let valid = true
    let minGateDist = Infinity
    let minCorridorDist = Infinity
    for (const q of probes) {
      if (!pointInPolygon(q, ring) || clearance(q, ring) < minClear) {
        valid = false
        break
      }
      if (shedRadius > 0 && Math.hypot(q[0] - center[0], q[1] - center[1]) < shedRadius + propRadius + 2.2) {
        valid = false
        break
      }
      if (obstacles.some((o) => Math.hypot(q[0] - o.x, q[1] - o.z) < o.radius + propRadius + 1.4)) {
        valid = false
        break
      }
      for (const g of gates) minGateDist = Math.min(minGateDist, Math.hypot(q[0] - g[0], q[1] - g[1]))
      for (const [a, b] of corridors) minCorridorDist = Math.min(minCorridorDist, pointToSegmentDist(q, a, b))
    }
    if (!valid) continue

    let score = 0
    if (minGateDist < gateSafe) score -= 1200 * (gateSafe - minGateDist)
    if (minCorridorDist < corridorSafe) score -= 700 * (corridorSafe - minCorridorDist)
    if (!sharedEdges.has(near.edgeIndex)) score += 140
    score += Math.min(minGateDist, 55) * 1.6 + Math.min(minCorridorDist, 38) * 1.2
    score -= Math.abs(near.dist - fenceSafe * 1.25) * 1.6
    if (!best || score > best.score) {
      best = { x: pt[0], z: pt[1], tx: near.tx, tz: near.tz, score }
    }
  }
  if (best) return best
  const fallback = nearestFence(center, ring)
  return { x: center[0], z: center[1], tx: fallback.tx, tz: fallback.tz, score: -Infinity }
}

function buildPlot(
  zone: Zone,
  projection: Projection,
  terrain: Terrain,
  data: ZoneOverlayData,
  transfers: MapTransferEdge[],
  upgrade: Upgrade,
  budget: number,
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
  const shedRadius = shed ? shed.group.scale.x : 0
  if (shed) {
    group.add(shed.group)
    obstacles.push({ x: center[0], z: center[1], radius: shedRadius })
  }
  function place(parent: Group, item: Group, x: number, z: number, unit: number, obstacleFactor = 0.85) {
    item.position.set(x, terrain.sampleTerrainHeight(x, z), z)
    item.scale.setScalar(unit)
    parent.add(item)
    obstacles.push({ x, z, radius: unit * obstacleFactor })
  }
  // 布置水罐、干草卷与设备时主动避开所有共享围栏门口与转场通道，避免畜群过门时穿模。
  const unit = Math.min(scale * 0.04, space * 0.17)
  const noGo = collectNoGoZones(zone.id, ring, center, projection, transfers)
  const facilityGroup = new Group()
  group.add(facilityGroup)
  const facilityPoints: Point[] = []
  let facilityRadius = 0
  let waterNightHook: ((night: number) => void) | null = null
  let night = 0

  function populateFacility(extraCorridors: Array<[Point, Point]> = [], extraGates: Point[] = []) {
    disposeTree(facilityGroup)
    facilityPoints.length = 0
    waterNightHook = null
    const allGates = extraGates.length ? [...noGo.gates, ...extraGates] : noGo.gates
    const allCorridors = extraCorridors.length ? [...noGo.corridors, ...extraCorridors] : noGo.corridors
    const baseObstacles = shed ? [{ x: center[0], z: center[1], radius: shedRadius }] : []
    if (zone.land_use === 'PASTURE') {
      const size = Math.min(unit, 3.6)
      facilityRadius = size * 0.9
      const spot = pickFacilitySpot(
        ring,
        center,
        space,
        facilityRadius,
        0,
        shedRadius,
        noGo.sharedEdges,
        allGates,
        allCorridors,
        baseObstacles,
      )
      const station = waterStation()
      // 水罐与饮水槽沿最近围栏平行摆放，不斜插围栏线。
      station.group.rotation.y = Math.atan2(-spot.tz, spot.tx)
      place(facilityGroup, station.group, spot.x, spot.z, size, 1.05)
      waterNightHook = station.setNight
      waterNightHook(night)
      facilityPoints.push([spot.x, spot.z])
    } else if (zone.land_use === 'YARD' || zone.land_use === 'FODDER') {
      const size = Math.min(unit * 0.62, 1.95)
      facilityRadius = size * 0.72
      const spanHalf = size * 1.15
      const spot = pickFacilitySpot(
        ring,
        center,
        space,
        facilityRadius,
        spanHalf,
        shedRadius,
        noGo.sharedEdges,
        allGates,
        allCorridors,
        baseObstacles,
      )
      const align = Math.atan2(-spot.tz, spot.tx)
      for (let i = -1; i <= 1; i++) {
        const bale = hayRoll()
        bale.rotation.y = align + 0.14 + 0.08 * i
        const offset = i * spanHalf
        const bx = spot.x + spot.tx * offset,
          bz = spot.z + spot.tz * offset
        place(facilityGroup, bale, bx, bz, size, 0.9)
        facilityPoints.push([bx, bz])
      }
    }
  }
  populateFacility()

  const beacons = new Group()
  group.add(beacons)
  const deviceNightHooks: Array<(night: number) => void> = []
  data.devices.forEach((device) => {
    const devRadius = Math.max(1.2, unit * 0.65)
    const spot = pickFacilitySpot(
      ring,
      center,
      space,
      devRadius,
      0,
      shedRadius,
      noGo.sharedEdges,
      noGo.gates,
      noGo.corridors,
      obstacles,
    )
    const item = hardware(device)
    place(beacons, item.group, spot.x, spot.z, unit, 0.9)
    deviceNightHooks.push(item.setNight)
  })
  const cluster =
    data.flockCount && space > 0 ? flock(ring, center, data, terrain, obstacles, upgrade, budget) : null
  if (cluster) group.add(cluster.root)

  function setLighting(state: Lighting) {
    shed?.setLighting(state)
    night = state.night
    cluster?.light(night)
    waterNightHook?.(night)
    for (const hook of deviceNightHooks) hook(night)
  }

  // 动态轮询新增非相邻转场路线时，若路径逼近设施则自动重排到安全区。
  function avoidTransferPaths(liveCorridors: Array<[Point, Point]>, liveGates: Point[]) {
    if (!facilityPoints.length || (!liveCorridors.length && !liveGates.length)) return false
    const minGate = Math.max(14, facilityRadius * 3.8)
    const minLane = Math.max(9, facilityRadius * 2.5)
    const blocked = facilityPoints.some(
      (pt) =>
        liveGates.some((g) => Math.hypot(pt[0] - g[0], pt[1] - g[1]) < minGate) ||
        liveCorridors.some(([a, b]) => pointToSegmentDist(pt, a, b) < minLane),
    )
    if (!blocked) return false
    populateFacility(liveCorridors, liveGates)
    return true
  }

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
    shedRadius,
    setLighting,
    avoidTransferPaths,
    anchor: new Vector3(center[0], terrain.sampleTerrainHeight(...center), center[1]),
  }
}

export interface TransferAnchor {
  edge: MapTransferEdge
  anchor: Vector3
  ahead: Vector3
}

export function buildScene(
  projection: Projection,
  zones: Zone[],
  overlays: Record<string, ZoneOverlayData>,
  survey: Survey | null,
  anisotropy: number,
  initialTransfers: MapTransferEdge[] = [],
) {
  const { radius } = projection
  const terrain = makeTerrain(projection, survey, anisotropy)
  const scene = new Scene()
  const fog = new FogExp2(lightingPresets.day.horizon)
  scene.fog = fog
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
  // 夜晚专属冷银反向轮廓光，不投射阴影以保持 60 FPS。
  const rim = new DirectionalLight('#b7d0ff', 0)
  rim.castShadow = false
  rim.position.set(2.1 * radius, radius * 1.1, -1.6 * radius)
  scene.add(dome, sun, rim, sky, terrain.mesh)
  let disposed = false
  const upgrade: Upgrade = (name, apply) => {
    void loadModel(name).then((parts) => {
      if (disposed || !parts) return
      apply(parts)
      sun.shadow.needsUpdate = true
    })
  }
  shelterBelt(scene, projection, terrain, upgrade)
  const mapped = zones.filter((zone) => projection.rings.has(zone.id))
  let remaining = maxPastureRigs
  let groups = mapped.filter((zone) => overlays[zone.id].flockCount).length
  const plots = mapped.map((zone) => {
    const data = overlays[zone.id]
    const budget = data.flockCount ? Math.ceil(remaining / groups) : 0
    const plot = buildPlot(zone, projection, terrain, data, initialTransfers, upgrade, budget)
    if (data.flockCount) groups--
    remaining -= plot.cluster?.quota ?? 0
    return plot
  })
  for (const plot of plots) scene.add(plot.group)
  const routes = new Group()
  scene.add(routes)
  const anchors = new Map(plots.map((plot) => [plot.zone.id, plot.anchor]))
  const shedRadii = new Map(plots.map((plot) => [plot.zone.id, plot.shedRadius]))
  const paths: ReturnType<typeof transferTeam>[] = []
  const transferAnchors: TransferAnchor[] = []
  let gates: ReturnType<typeof planGates>['gates'] = []
  const viewport = new Vector2(1, 1)
  let lastRoutes = ''
  let night = 0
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
    transferAnchors.length = 0
    // 各路线行程时长不同，同一队列按实际时长串行轮换，初始进度错开。
    const queues = Array.from({ length: maxTeams }, (_, i) => ({
      period: 0,
      phase: 0.22 + ((i * 0.382) % 0.56),
    }))
    for (const [index, { edge, start, end, name }] of visible.entries()) {
      const fromOffset = (shedRadii.get(edge.fromZoneId) ?? 0) * 1.12
      const toOffset = (shedRadii.get(edge.toZoneId) ?? 0) * 1.12
      const path = trail(edge, start, end, terrain, projection, fromOffset, toOffset)
      const team = transferTeam(edge, path, name, terrain, radius, queues[index % maxTeams])
      team.light(night)
      paths.push(team)
      transferAnchors.push({ edge, anchor: team.anchor, ahead: team.ahead })
      routes.add(team.group)
    }
    const plan = planGates(projection.rings, paths, terrain, radius)
    gates = plan.gates
    const liveGates: Point[] = gates.map((g) => [g.root.position.x, g.root.position.z])
    const liveCorridors: Array<[Point, Point]> = []
    for (const team of paths) {
      for (let i = 1; i < team.points.length; i++) {
        liveCorridors.push([
          [team.points[i - 1].x, team.points[i - 1].z],
          [team.points[i].x, team.points[i].z],
        ])
      }
    }
    for (const gate of gates) routes.add(gate.root)
    for (const plot of plots) {
      plot.avoidTransferPaths(liveCorridors, liveGates)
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
    const filtering = !!(selected || hovered)
    for (const { edge, focus } of paths) {
      const match = hovered ? edge.id === hovered : edge.fromZoneId === selected || edge.toZoneId === selected
      focus(!filtering ? 'normal' : match ? 'active' : 'dim')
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

  const nightGlows: (typeof plots)[number]['boundary']['glow'][] = []
  function updateNightGlows() {
    for (const glow of nightGlows) {
      glow.visible = night > 0
      glow.material.opacity = 0.36 * night
    }
  }
  function light(state: Lighting) {
    night = state.night
    for (const team of paths) team.light(night)
    const uniforms = dome.material.uniforms
    uniforms.zenith.value.copy(state.zenith)
    uniforms.horizon.value.copy(state.horizon)
    uniforms.stars.value = night
    fog.color.copy(state.horizon)
    fog.density = state.density / radius
    sun.color.copy(state.sun)
    sun.position.set(-2 * radius, radius * 2 * state.elevation, radius)
    sun.intensity = state.power
    sun.shadow.needsUpdate = true
    rim.intensity = night * 0.68
    sky.color.copy(state.sky)
    sky.groundColor.copy(state.ground)
    sky.intensity = state.fill
    for (const plot of plots) plot.setLighting(state)
    updateNightGlows()
  }
  function style(
    colors: Record<string, string>,
    active: Set<string>,
    devices: boolean,
    selected: string | null,
    hover: string | null,
  ) {
    nightGlows.length = 0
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
      glow.visible = highlighted || (!!wall && !dim)
      if (!highlighted && !wall && !dim) nightGlows.push(glow)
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
    updateNightGlows()
  }
  let lastShadow = 0
  const hasFlocks = plots.some((plot) => plot.cluster)
  // 最大放大距离为半径的 0.12 倍，近景始终保持原尺寸。
  const near = Math.max(100, radius * 0.5)
  let previous: number | undefined
  let time = 0
  function animate(now: number, width: number, height: number, distance: number) {
    // 门、队形和骨骼共用限幅时钟，切回前台后不跳过一段路线。
    const delta = MathUtils.clamp((now - (previous ?? now)) / 1000, 0, 0.08)
    previous = now
    time += delta * 1000
    viewport.set(width, height)
    const overviewScale = MathUtils.lerp(1, maxOverviewScale, MathUtils.smoothstep(distance, near, near * 3))
    // 软阴影逐帧跟随，较昂贵的太阳投影仅随缓慢位移间歇刷新。
    if (hasFlocks && time - lastShadow > 1500) {
      sun.shadow.needsUpdate = true
      lastShadow = time
    }
    for (let i = 0; i < plots.length; i++) {
      const plot = plots[i]
      plot.cluster?.animate(time, overviewScale, delta)
      if (plot.boundary.wall) plot.boundary.wall.material.opacity = 0.82 + 0.17 * Math.sin(time * 0.0027)
    }
    for (let i = 0; i < paths.length; i++) paths[i].animate(time, overviewScale, delta)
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
    transferAnchors,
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
