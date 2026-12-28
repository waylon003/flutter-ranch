import {
  AdditiveBlending,
  BackSide,
  BoxGeometry,
  BufferGeometry,
  Color,
  ConeGeometry,
  CylinderGeometry,
  DirectionalLight,
  DoubleSide,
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
  QuadraticBezierCurve3,
  Scene,
  ShaderMaterial,
  SphereGeometry,
  TubeGeometry,
  Vector3,
} from 'three'
import type { MapTransferEdge, ZoneOverlayData } from '../map/types'
import type { Point, Zone } from '../workspace'
import { pointInPolygon } from '../zoneColors'
import type { createProjection } from './projection'
import { makeTerrain, type Survey, type Terrain } from './terrain'

export type LightingMode = 'day' | 'dusk' | 'night'
type Projection = ReturnType<typeof createProjection>

const skies = {
  day: { sky: '#75a9d9', fog: '#d4dece', sun: '#fff0da', power: 2.25, elevation: 1.2, fill: 1.68 },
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

// 沿网格的两条坐标轴和三角形对角线切分围栏，每段严格贴合一个三角面。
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
    for (const t of cuts.sort((a, b) => a - b)) {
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

function flock(ring: Point[], center: Point, size: number, count: number, terrain: Terrain) {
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
  const random = randomSource()
  const dummy = new Object3D()
  const space = clearance(center, ring)
  const unit = Math.min(size, space / 12)
  const groups = count >= 16 ? 3 : 2
  const centers: Point[] = []
  for (let i = 0; i < groups; i++) {
    const angle = ((i + 0.25) * Math.PI) / groups
    centers.push([center[0] + Math.cos(angle) * space * 0.58, center[1] + Math.sin(angle) * space * 0.52])
  }
  const positions: Point[] = []
  const shade: number[] = [],
    fade: number[] = [],
    triangles: number[] = []
  for (let attempt = 0; attempt < count * 35 && positions.length < count; attempt++) {
    const cluster = centers[attempt % groups]
    const x = cluster[0] + (random() + random() - 1) * unit * 7
    const z = cluster[1] + (random() + random() - 1) * unit * 6
    if (!pointInPolygon([x, z], ring) || clearance([x, z], ring) < unit * 1.3) continue
    if (positions.some(([a, b]) => (a - x) ** 2 + (b - z) ** 2 < 4 * unit * unit)) continue
    const i = positions.push([x, z]) - 1
    const angle = random() * Math.PI * 2
    const height = terrain.sampleTerrainHeight(x, z)
    // 把柔和接触阴影也投到斜坡上。同一羊群只额外绘制一次。
    const base = shade.length / 3
    shade.push(x, height + unit * 0.03, z)
    fade.push(1, 1, 1, 0.52)
    for (let j = 0; j < 10; j++) {
      const u = x + Math.cos((j * Math.PI) / 5) * unit * 1.2,
        v = z + Math.sin((j * Math.PI) / 5) * unit * 1.2
      shade.push(u, terrain.sampleTerrainHeight(u, v) + unit * 0.03, v)
      fade.push(1, 1, 1, 0)
      triangles.push(base, base + 1 + ((j + 1) % 10), base + 1 + j)
    }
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
    for (let j = 0; j < 4; j++) place(legs, i * 4 + j, j < 2 ? -0.42 : 0.42, 0.33, j % 2 ? -0.27 : 0.27, 1, 1, 1)
  }
  wool.count = heads.count = positions.length
  legs.count = positions.length * 4
  wool.castShadow = true
  const shadows = new BufferGeometry()
  shadows.setAttribute('position', new Float32BufferAttribute(shade, 3))
  shadows.setAttribute('color', new Float32BufferAttribute(fade, 4))
  shadows.setIndex(triangles)
  const contact = new Mesh(
    shadows,
    new MeshBasicMaterial({ color: '#211c14', vertexColors: true, transparent: true, depthWrite: false }),
  )
  wool.add(heads, legs)
  return { wool, contact }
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
    if (material instanceof MeshBasicMaterial) material.alphaMap?.dispose()
    material.dispose()
  }
  root.clear()
}

// 屋脊沿东西向，基础下沿埋入坡面，双坡铁皮屋顶、檐口和卷帘门以本地坐标建模。
function shearingShed(ring: Point[], origin: Point, scale: number, terrain: Terrain) {
  const group = new Group()
  const unit = Math.min(clearance(origin, ring) * 0.68, scale * 0.085)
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
  return { group, windowLight, roof }
}
function buildPlot(zone: Zone, projection: Projection, terrain: Terrain, data: ZoneOverlayData) {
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
  const shed = zone.land_use === 'YARD' ? shearingShed(ring, center, scale, terrain) : null
  if (shed) group.add(shed.group)
  const cluster = data.flockCount
    ? flock(
        ring,
        center,
        scale * 0.0085,
        Math.min(40, Math.max(5, Math.round(Math.log10(data.totalHead + 1) * 11))),
        terrain,
      )
    : null
  const sheep = cluster?.wool
  if (cluster) group.add(cluster.wool, cluster.contact)
  const beacons = new Group()
  group.add(beacons)
  const lamps = data.devices.map((device, i) => {
    const pole = new Mesh(
      new CylinderGeometry(0.003, 0.005, 0.085, 7),
      new MeshStandardMaterial({ color: '#395767' }),
    )
    const lamp = new Mesh(
      new IcosahedronGeometry(0.016, 1),
      new MeshBasicMaterial({ color: device.online ? '#43ffda' : '#deb573' }),
    )
    const halo = new Mesh(
      new IcosahedronGeometry(0.029, 1),
      new MeshBasicMaterial({ color: lamp.material.color, transparent: true, opacity: 0.32, depthWrite: false }),
    )
    const angle = (2 * Math.PI * i) / data.devices.length + 0.82
    const radius = Math.min(scale * 0.25, clearance(center, ring) * 0.86)
    pole.position.set(center[0] + Math.cos(angle) * radius, 0.043 * scale, center[1] + Math.sin(angle) * radius)
    pole.position.y += terrain.sampleTerrainHeight(pole.position.x, pole.position.z)
    pole.scale.setScalar(scale)
    lamp.position.y = 0.05
    lamp.add(halo)
    pole.add(lamp)
    beacons.add(pole)
    return lamp
  })

  return {
    zone,
    group,
    ground,
    tint,
    wall,
    glow,
    line,
    sheep,
    beacons,
    lamps,
    shed,
    contact: cluster?.contact,
    anchor: new Vector3(center[0], terrain.sampleTerrainHeight(...center), center[1]),
  }
}

export function buildScene(
  projection: Projection,
  zones: Zone[],
  overlays: Record<string, ZoneOverlayData>,
  survey: Survey | null,
) {
  const { radius } = projection
  const terrain = makeTerrain(projection, survey)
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
  const plots = zones
    .filter((zone) => projection.rings.has(zone.id))
    .map((zone) => buildPlot(zone, projection, terrain, overlays[zone.id]))
  for (const plot of plots) scene.add(plot.group)
  const routes = new Group()
  scene.add(routes)
  const anchors = new Map(plots.map((plot) => [plot.zone.id, plot.anchor]))
  const particles: { path: QuadraticBezierCurve3; dot: Mesh }[] = []
  function showTransfers(edges: MapTransferEdge[], active: Set<string>) {
    disposeTree(routes)
    particles.length = 0
    for (const edge of edges) {
      const start = anchors.get(edge.fromZoneId),
        end = anchors.get(edge.toZoneId)
      if (!start || !end || !active.has(edge.fromZoneId) || !active.has(edge.toZoneId) || start.equals(end))
        continue
      const apex = start.clone().lerp(end, 0.5)
      apex.y += radius * (0.31 + 0.095 * edge.curveIndex)
      const path = new QuadraticBezierCurve3(start, apex, end)
      // 二次曲线控制点对高度的贡献为 2t(1-t)，越过沿途山脊。
      for (let i = 1; i < 32; i++) {
        const t = i / 32,
          point = path.getPoint(t)
        const delta = terrain.sampleTerrainHeight(point.x, point.z) - point.y
        if (delta > 0) apex.y += delta / (2 * t * (1 - t)) + radius * 0.02
      }
      const color = edge.isCamera ? '#74fee1' : '#ffcb73'
      const material = new MeshBasicMaterial({ color, toneMapped: false })
      const arc = new Mesh(new TubeGeometry(path, 48, radius * 0.002, 5, false), material)
      const halo = new Mesh(
        new TubeGeometry(path, 48, radius * 0.008, 5, false),
        new MeshBasicMaterial({
          color,
          transparent: true,
          opacity: 0.15,
          blending: AdditiveBlending,
          depthWrite: false,
          toneMapped: false,
        }),
      )
      const arrow = new Mesh(new ConeGeometry(radius * 0.013, radius * 0.038, 8), material)
      arrow.position.copy(path.getPoint(0.54))
      arrow.quaternion.setFromUnitVectors(new Vector3(0, 1, 0), path.getTangent(0.54))
      const dot = new Mesh(
        new IcosahedronGeometry(radius * 0.008, 1),
        new MeshBasicMaterial({ color: 0xffffff, toneMapped: false }),
      )
      particles.push({ path, dot })
      routes.add(arc, arrow, halo, dot)
    }
  }
  const targets = plots.flatMap(({ ground, sheep }) => (sheep ? [ground, sheep] : [ground]))
  const hits = new Map<Object3D, { zone: Zone; flock: boolean }>()
  for (const { ground, sheep, zone } of plots) {
    hits.set(ground, { zone, flock: false })
    sheep?.traverse((part) => hits.set(part, { zone, flock: true }))
  }

  let night = false

  function light(mode: LightingMode) {
    const preset = skies[mode]
    night = mode === 'night'
    const uniforms = dome.material.uniforms
    uniforms.zenith.value.set(preset.sky)
    uniforms.horizon.value.set(preset.fog)
    uniforms.stars.value = night ? 1 : 0
    scene.fog = new FogExp2(preset.fog, (night ? 0.15 : 0.115) / radius)
    sun.color.set(preset.sun)
    sun.position.set(-2 * radius, radius * 2 * preset.elevation, radius)
    sun.intensity = preset.power
    sun.shadow.needsUpdate = true
    sky.color.set(night ? '#6684cd' : mode === 'day' ? '#deedff' : '#ffd4bc')
    sky.groundColor.set(night ? '#364566' : '#bd9d71')
    sky.intensity = preset.fill
    for (const { lamps, shed, sheep } of plots) {
      for (const lamp of lamps) lamp.scale.setScalar(night ? 1.4 : 1)
      if (shed) {
        shed.windowLight.emissive.set(mode === 'day' ? 0x000000 : 0xffb855)
        shed.roof.emissive.set(night ? 0x31405b : 0x000000)
      }
      if (sheep) sheep.material.emissive.set(night ? 0x656a77 : 0x363536)
    }
  }
  function style(
    colors: Record<string, string>,
    active: Set<string>,
    devices: boolean,
    selected: string | null,
    hover: string | null,
  ) {
    for (const { zone, tint, line, glow, beacons, wall, sheep, contact } of plots) {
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
      if (contact) contact.visible = !dim
      if (sheep && sheep.visible === dim) {
        sheep.visible = !dim
        sun.shadow.needsUpdate = true
      }
      beacons.visible = devices && !dim
    }
  }
  function animate(time: number) {
    for (const { wall } of plots) if (wall) wall.material.opacity = 0.82 + 0.17 * Math.sin(time * 0.0027)
    for (const { path, dot } of particles) path.getPoint((time * 0.00029) % 1, dot.position)
  }
  function dispose() {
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
    animate,
    dispose,
    sampleTerrainHeight: terrain.sampleTerrainHeight,
  }
}
