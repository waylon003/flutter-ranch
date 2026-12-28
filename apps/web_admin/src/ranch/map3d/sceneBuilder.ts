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
  LineLoop,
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
import { loadModel, type ModelName, type ModelPart } from './assets'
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

function trail(
  edge: MapTransferEdge,
  start: Vector3,
  end: Vector3,
  terrain: Terrain,
  radius: number,
  viewport: Vector2,
) {
  const dx = end.x - start.x,
    dz = end.z - start.z
  const span = Math.hypot(dx, dz)
  // 上游已对反向路线的序号做镜像，基础弯度也随方向翻转，避免往返路线重叠。
  const lane = edge.curveIndex - (edge.curveTotal - 1) / 2
  const gap = Math.min(span * 0.065, radius * 0.045, (radius * 0.3) / edge.curveTotal)
  const bend = (edge.fromZoneId < edge.toZoneId ? 1 : -1) * Math.min(span * 0.085, radius * 0.07) + lane * gap
  const points: Vector3[] = []
  const lift = radius * 0.004
  function add(x: number, z: number) {
    const pt = new Vector3(x, terrain.sampleTerrainHeight(x, z) + lift, z)
    if (!points.length || pt.distanceToSquared(points[points.length - 1]) > radius * radius * 1e-14)
      points.push(pt)
  }
  let x = start.x,
    z = start.z
  for (let i = 1; i <= 32; i++) {
    const t = i / 32,
      offset = (Math.sin(t * Math.PI) * bend) / span
    const u = start.x + dx * t - dz * offset,
      v = start.z + dz * t + dx * offset
    for (const cut of gridCuts(x, z, u, v, terrain.step)) add(x + (u - x) * cut, z + (v - z) * cut)
    x = u
    z = v
  }
  add(end.x, end.z)
  // 沿三维折线累计实际里程，粒子跨坡、跨网格时也保持匀速。
  const positions: number[] = [],
    directions: number[] = [],
    uv: number[] = [],
    indices: number[] = []
  const tangent = new Vector3()
  let distance = 0
  points.forEach((point, i) => {
    if (i) distance += point.distanceTo(points[i - 1])
    tangent.subVectors(points[i + 1] ?? point, points[i - 1] ?? point).normalize()
    for (const sign of [-1, 1]) {
      positions.push(point.x, point.y, point.z)
      directions.push(tangent.x, tangent.y, tangent.z)
      uv.push(distance, sign)
    }
    const k = i * 2
    if (i) indices.push(k - 2, k - 1, k, k, k - 1, k + 1)
  })
  const geometry = new BufferGeometry()
  geometry.setAttribute('position', new Float32BufferAttribute(positions, 3))
  geometry.setAttribute('along', new Float32BufferAttribute(directions, 3))
  geometry.setAttribute('uv', new Float32BufferAttribute(uv, 2))
  geometry.setIndex(indices)
  // 在屏幕空间展开光带，缩放时保持线宽。虚线、柔光和流光共用一次绘制。
  const material = new ShaderMaterial({
    transparent: true,
    depthWrite: false,
    side: DoubleSide,
    forceSinglePass: true,
    uniforms: {
      viewport: { value: viewport },
      tint: { value: new Color(edge.isCamera ? '#36efcf' : '#ffc05a') },
      intensity: { value: 0.72 },
      travel: { value: 0 },
      pixelRatio: { value: 1 },
      spacing: { value: distance / (span > radius * 0.5 ? 3 : 2) },
    },
    vertexShader: `
      attribute vec3 along;
      uniform vec2 viewport;
      varying vec2 track;
      void main(){
        vec4 p=projectionMatrix*modelViewMatrix*vec4(position,1.);
        vec4 d=projectionMatrix*modelViewMatrix*vec4(along,0.);
        vec2 direction=(d.xy*p.w-p.xy*d.w)*viewport;
        vec2 normal=vec2(-direction.y,direction.x)/max(length(direction),.00001);
        p.xy+=normal*uv.y*10.*p.w/viewport;
        track=vec2(uv.x,uv.y*5.);
        gl_Position=p;
      }`,
    fragmentShader: `
      uniform vec3 tint;
      uniform float intensity, travel, spacing, pixelRatio;
      varying vec2 track;
      void main(){
        float side=abs(track.y);
        float phase=fract((track.x-travel)/spacing+.5)-.5;
        float px=max(length(vec2(dFdx(track.x),dFdy(track.x))),.00001);
        float alongPx=phase*spacing/(px*pixelRatio);
        float pulse=length(vec2(alongPx*.78,side));
        float point=1.-smoothstep(1.05,2.15,pulse);
        float dash=1.-smoothstep(.64,.78,fract(track.x*6./spacing));
        float line=(1.-smoothstep(.3,1.15,side))*(.38+.55*dash);
        float glow=exp(-side*side*.26)*.2+exp(-pulse*pulse*.09)*.38;
        float alpha=min(1.,line+glow+point);
        gl_FragColor=vec4(mix(tint,vec3(1.),point*.5),alpha*intensity);
        #include <colorspace_fragment>
      }`,
  })
  const mesh = new Mesh(geometry, material)
  mesh.renderOrder = 3
  return { edge, points, mesh }
}

function fence(ring: Point[], terrain: Terrain, scale: number, warning: boolean) {
  const { step, sampleTerrainHeight: h } = terrain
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
    for (const t of gridCuts(x, z, u, v, step)) {
      const px = x + dx * t,
        pz = z + dz * t
      points.push(new Vector3(px, h(px, pz) + scale * 0.0014, pz))
      offsets.push([-dz / distance, dx / distance])
    }
    const count = Math.ceil(distance / (scale * 0.045))
    for (let j = 0; j < count; j++) {
      const px = x + (dx * j) / count,
        pz = z + (dz * j) / count
      stakes.push(new Vector3(px, h(px, pz), pz))
    }
  }
  const line = new LineLoop(
    new BufferGeometry().setFromPoints(points),
    new LineBasicMaterial({ toneMapped: false }),
  )
  const posts = new InstancedMesh(
    new CylinderGeometry(0.00145 * scale, 0.0021 * scale, 0.015 * scale, 5),
    new MeshStandardMaterial({ color: '#493626' }),
    stakes.length,
  )
  const dummy = new Object3D()
  stakes.forEach((point, i) => {
    dummy.position.copy(point)
    dummy.position.y += 0.006 * scale
    dummy.updateMatrix()
    posts.setMatrixAt(i, dummy.matrix)
  })
  posts.castShadow = true
  line.add(posts)
  const wire = new LineBasicMaterial({ color: '#bdc4c5', transparent: true, opacity: 0.62 })
  for (const level of [0.42, 0.82]) {
    const strand = new LineLoop(line.geometry, wire)
    strand.position.y = (0.015 * level - 0.0014) * scale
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
        next = ((i + 1) % points.length) * levels.length
      levels.forEach((t, j) => {
        const a = x + (vertical ? 0 : dx * t * scale * 0.012),
          b = z + (vertical ? 0 : dz * t * scale * 0.012)
        pos.push(a, vertical ? y + t * scale * 0.029 : h(a, b) + 0.001 * scale, b)
        colors.push(1, 1, 1, vertical ? (1 - t) ** 2 : 1 - Math.abs(t))
        if (j) {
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

function flock(
  ring: Point[],
  center: Point,
  size: number,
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
    if (/cattle|beef|angus|bovine|hereford|brahman|cow|牛/i.test([f.species, f.breed].join(' ')))
      cattle += heads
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
  const unit = Math.min(size, space / 16)
  let placed = 0
  const batches: Record<'yang' | 'niu', Animal[]> = { yang: [], niu: [] }
  for (let attempt = 0; attempt < count * 60 && placed < count; attempt++) {
    const i = placed
    const cow = Math.round(((i + 1) * cows) / count) > Math.round((i * cows) / count)
    const u = unit * (cow ? 1.38 : 1)
    const stride = u * (0.32 + random() * 0.38)
    // 包含转身、低头后的完整包围圆，以及漫步半径。
    const radius = 1.55 * u + stride
    const cluster = ((attempt % 3) - 1) * 0.45
    const x = center[0] + cluster * space + (random() + random() - 1) * unit * 10
    const z = center[1] + space * (0.32 - Math.abs(cluster)) + (random() + random() - 1) * unit * 10
    if (!pointInPolygon([x, z], ring) || clearance([x, z], ring) < radius) continue
    if (obstacles.some((p) => (p.x - x) ** 2 + (p.z - z) ** 2 < (p.radius + radius) ** 2)) continue
    const animal = { x, z, radius, unit: u, stride, angle: random() * Math.PI * 2, phase: i * 2.4 }
    placed++
    obstacles.push(animal)
    batches[cow ? 'niu' : 'yang'].push(animal)
  }

  const root = new Group()
  const updates: Array<(time: number) => void> = []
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
    // 一批共用一张接触阴影网格，外沿逐点采样，避免坡面悬空。
    const shade = new Float32BufferAttribute(new Float32Array(animals.length * 33), 3)
    const fade: number[] = [],
      triangles: number[] = []
    const circle: Point[] = [[0, 0]]
    for (let j = 0; j < 10; j++)
      circle.push([Math.cos((j * Math.PI) / 5) * 1.2, Math.sin((j * Math.PI) / 5) * 1.2])
    function shadow(i: number, x: number, z: number) {
      const u = animals[i].unit
      for (let j = 0; j < circle.length; j++) {
        const a = x + circle[j][0] * u,
          b = z + circle[j][1] * u
        shade.setXYZ(i * 11 + j, a, terrain.sampleTerrainHeight(a, b) + u * 0.03, b)
      }
    }
    animals.forEach(({ x, z }, i) => {
      shadow(i, x, z)
      fade.push(1, 1, 1, 0.52)
      const base = i * 11
      for (let j = 0; j < 10; j++) {
        fade.push(1, 1, 1, 0)
        triangles.push(base, base + 1 + ((j + 1) % 10), base + 1 + j)
      }
    })
    const shadows = new BufferGeometry()
    shadows.setAttribute('position', shade.setUsage(DynamicDrawUsage))
    shadows.setAttribute('color', new Float32BufferAttribute(fade, 4))
    shadows.setIndex(triangles)
    const contact = new Mesh(
      shadows,
      new MeshBasicMaterial({ color: '#211c14', vertexColors: true, transparent: true, depthWrite: false }),
    )
    contact.raycast = () => {}
    root.add(contact)

    upgrade(name, ([part]) => {
      const mesh = new InstancedMesh(part.geometry, part.material.clone(), animals.length)
      mesh.instanceMatrix.setUsage(DynamicDrawUsage)
      mesh.castShadow = mesh.receiveShadow = true
      materials.push(mesh.material)
      light(night)
      const dummy = new Object3D()
      const h = terrain.sampleTerrainHeight
      function move(time: number) {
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
          dummy.scale.setScalar(a.unit * 2.12)
          dummy.updateMatrix()
          mesh.setMatrixAt(i, dummy.matrix)
          part.morphTargetInfluences![0] = 0.5 + 0.5 * Math.sin(t * 0.73 + a.phase)
          mesh.setMorphAt(i, part)
          shadow(i, x, z)
        }
        mesh.instanceMatrix.needsUpdate = true
        mesh.morphTexture!.needsUpdate = true
        shade.needsUpdate = true
      }
      move(performance.now())
      mesh.computeBoundingSphere()
      mesh.boundingSphere!.radius += unit * 2
      shadows.computeBoundingSphere()
      shadows.boundingSphere!.radius += unit * 2
      updates.push(move)
      root.remove(fallback)
      disposeTree(fallback)
      root.add(mesh)
    })
  }
  function animate(time: number) {
    if (root.visible) for (let i = 0; i < updates.length; i++) updates[i](time)
  }
  return { root, animate, light }
}

function disposeTree(root: Object3D) {
  const materials = new Set<MeshStandardMaterial | MeshBasicMaterial | LineBasicMaterial | ShaderMaterial>()
  root.traverse((obj) => {
    if (obj instanceof InstancedMesh) obj.dispose()
    if (obj instanceof Mesh || obj instanceof LineLoop) {
      obj.geometry.dispose()
      for (const material of [obj.material].flat()) materials.add(material)
    }
  })
  for (const material of materials) {
    for (const value of Object.values(material)) if (value instanceof Texture) value.dispose()
    material.dispose()
  }
  root.clear()
}

// 屋脊沿东西向，基础下沿埋入坡面，双坡铁皮屋顶、檐口和卷帘门以本地坐标建模。
function shearingShed(ring: Point[], origin: Point, scale: number, terrain: Terrain, upgrade: Upgrade) {
  const group = new Group()
  const unit = Math.min(clearance(origin, ring) * 0.56, scale * 0.085)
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
  const { line, wall, glow } = fence(ring, terrain, scale, data.hasWithholding)
  group.add(ground, line)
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
    const angle = (i * Math.PI) / 8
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
  if (zone.land_use === 'PASTURE') place(group, waterStation(), ...edge, unit)
  if (zone.land_use === 'YARD' || zone.land_use === 'FODDER') {
    const size = unit * 0.54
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
  const cluster =
    data.flockCount && space > 0
      ? flock(ring, center, scale * 0.0085, data, terrain, obstacles, upgrade)
      : null
  if (cluster) group.add(cluster.root)

  return {
    zone,
    group,
    ground,
    tint,
    wall,
    glow,
    line,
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
  const paths: ReturnType<typeof trail>[] = []
  const viewport = new Vector2(1, 1)
  function showTransfers(edges: MapTransferEdge[], active: Set<string>) {
    disposeTree(routes)
    paths.length = 0
    for (const edge of edges) {
      const start = anchors.get(edge.fromZoneId),
        end = anchors.get(edge.toZoneId)
      if (
        !start ||
        !end ||
        !active.has(edge.fromZoneId) ||
        !active.has(edge.toZoneId) ||
        start.distanceTo(end) < radius * 1e-6
      )
        continue
      const route = trail(edge, start, end, terrain, radius, viewport)
      paths.push(route)
      routes.add(route.mesh)
    }
  }
  const a = new Vector3(),
    b = new Vector3()
  function routeAt(camera: Camera, x: number, y: number) {
    let nearest = 7 * 7
    let id: string | null = null
    for (const { edge, points } of paths) {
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
    for (const { edge, mesh } of paths) {
      const match = hovered ? edge.id === hovered : edge.fromZoneId === selected || edge.toZoneId === selected
      mesh.material.uniforms.intensity.value = match ? 1 : selected || hovered ? 0.13 : 0.74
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

  let night = false

  function light(mode: LightingMode) {
    const preset = skies[mode]
    night = mode === 'night'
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
    for (const { zone, tint, line, glow, beacons, wall, cluster } of plots) {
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
  function animate(time: number, width: number, height: number, pixelRatio: number) {
    viewport.set(width, height)
    // 软阴影逐帧跟随，较昂贵的太阳投影仅随缓慢位移间歇刷新。
    if (hasFlocks && time - lastShadow > 1500) {
      sun.shadow.needsUpdate = true
      lastShadow = time
    }
    for (let i = 0; i < plots.length; i++) {
      const plot = plots[i]
      plot.cluster?.animate(time)
      if (plot.wall) plot.wall.material.opacity = 0.82 + 0.17 * Math.sin(time * 0.0027)
    }
    for (const { mesh } of paths) {
      mesh.material.uniforms.travel.value = time * 0.0001 * radius
      mesh.material.uniforms.pixelRatio.value = pixelRatio
    }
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
