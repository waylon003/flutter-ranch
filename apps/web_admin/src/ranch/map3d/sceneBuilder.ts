import {
  AdditiveBlending,
  AmbientLight,
  BufferGeometry,
  CanvasTexture,
  ConeGeometry,
  CylinderGeometry,
  DirectionalLight,
  DoubleSide,
  ExtrudeGeometry,
  Float32BufferAttribute,
  Fog,
  Group,
  HemisphereLight,
  IcosahedronGeometry,
  InstancedMesh,
  LineBasicMaterial,
  LineLoop,
  Mesh,
  MeshBasicMaterial,
  MeshStandardMaterial,
  Object3D,
  QuadraticBezierCurve3,
  RepeatWrapping,
  Scene,
  Shape,
  SRGBColorSpace,
  TubeGeometry,
  Vector3,
} from 'three'
import type { MapTransferEdge, ZoneOverlayData } from '../map/types'
import type { Point, Zone } from '../workspace'
import { pointInPolygon } from '../zoneColors'
import type { createProjection } from './projection'

export type LightingMode = 'day' | 'dusk' | 'night'
type Projection = ReturnType<typeof createProjection>

const skies = {
  day: { sky: '#85c8ed', fog: '#d6effb', sun: '#fff2ce', power: 2.25, elevation: 1.35, fill: 1.65 },
  dusk: { sky: '#bf8393', fog: '#ffcc91', sun: '#ffae53', power: 3.6, elevation: 0.44, fill: 1.05 },
  night: { sky: '#07122c', fog: '#1e3860', sun: '#9abaff', power: 1.12, elevation: 1, fill: 0.62 },
}

function randomSource() {
  let seed = 137
  return () => (seed = (Math.imul(1664525, seed) + 1013904223) >>> 0) / 4294967296
}

function texture(size: number, draw: (ctx: CanvasRenderingContext2D) => void) {
  const canvas = document.createElement('canvas')
  canvas.width = canvas.height = size
  draw(canvas.getContext('2d')!)
  const map = new CanvasTexture(canvas)
  map.colorSpace = SRGBColorSpace
  return map
}

function skyTexture(mode: LightingMode) {
  const { sky, fog } = skies[mode]
  return texture(1024, (ctx) => {
    const gradient = ctx.createRadialGradient(500, 580, 110, 500, 580, 720)
    gradient.addColorStop(0, fog)
    gradient.addColorStop(1, sky)
    ctx.fillStyle = gradient
    ctx.fillRect(0, 0, 1024, 1024)
    if (mode === 'night') {
      const random = randomSource()
      ctx.fillStyle = 'white'
      for (let i = 0; i < 780; i++) {
        ctx.globalAlpha = 0.25 + random() * 0.75
        const size = random() * 1.9
        ctx.fillRect(random() * 1024, random() * 1024, size, size)
      }
    }
  })
}

function pastureTexture(grid: boolean) {
  const map = texture(512, (ctx) => {
    const random = randomSource()
    ctx.fillStyle = grid ? '#91ac6c' : '#ffffff'
    ctx.fillRect(0, 0, 512, 512)
    for (let i = 0; i < 30000; i++) {
      ctx.fillStyle = random() > 0.45 ? '#29380b13' : '#fffee424'
      ctx.fillRect(random() * 512, random() * 512, 1 + random() * 3, 1 + random() * 5)
    }
    if (grid) {
      ctx.fillStyle = '#ebf8c749'
      for (let i = 0; i < 512; i += 128) {
        ctx.fillRect(i, 0, 1, 512)
        ctx.fillRect(0, i, 512, 1)
        for (let j = 0; j < 512; j += 128) {
          ctx.fillRect(i - 4, j, 9, 2)
          ctx.fillRect(i, j - 4, 2, 9)
        }
      }
    }
  })
  map.wrapS = map.wrapT = RepeatWrapping
  return map
}

function fence(ring: Point[], height: number) {
  const points = ring.map(([x, z]) => new Vector3(x, height, z))
  return new LineLoop(new BufferGeometry().setFromPoints(points), new LineBasicMaterial())
}

// 顶点透明度从围栏向两侧衰减，不需要全屏辉光后处理。
function fenceGlow(ring: Point[], height: number, width: number) {
  const vertices: number[] = []
  const colors: number[] = []
  const indices: number[] = []
  for (let i = 0; i < ring.length; i++) {
    const [x, z] = ring[i],
      [u, v] = ring[(i + 1) % ring.length]
    const length = Math.hypot(u - x, v - z)
    if (!length) continue
    const start = vertices.length / 3
    for (const k of [-1, 0, 1]) {
      const dx = ((z - v) * width * k) / length,
        dz = ((u - x) * width * k) / length
      vertices.push(x + dx, height, z + dz, u + dx, height, v + dz)
      const alpha = k === 0 ? 0.65 : 0
      colors.push(1, 1, 1, alpha, 1, 1, 1, alpha)
    }
    for (const a of [start, start + 2]) indices.push(a, a + 1, a + 2, a + 1, a + 2, a + 3)
  }
  const geometry = new BufferGeometry()
  geometry.setIndex(indices)
  geometry.setAttribute('position', new Float32BufferAttribute(vertices, 3))
  geometry.setAttribute('color', new Float32BufferAttribute(colors, 4))
  return new Mesh(
    geometry,
    new MeshBasicMaterial({
      vertexColors: true,
      side: DoubleSide,
      transparent: true,
      depthWrite: false,
      blending: AdditiveBlending,
    }),
  )
}

function warningWall(ring: Point[], height: number) {
  const positions: number[] = []
  for (let i = 0; i < ring.length; i++) {
    const [x, z] = ring[i],
      [u, v] = ring[(i + 1) % ring.length]
    positions.push(x, 0, z, u, 0, v, u, height, v, x, 0, z, u, height, v, x, height, z)
  }
  const geo = new BufferGeometry()
  geo.setAttribute('position', new Float32BufferAttribute(positions, 3))
  const wall = new Mesh(
    geo,
    new MeshBasicMaterial({
      color: '#ff203c',
      transparent: true,
      side: DoubleSide,
      depthWrite: false,
    }),
  )
  const rim = fence(ring, height)
  rim.material.color.set('#ff4354')
  wall.add(rim)
  return wall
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

function flock(ring: Point[], center: Point, size: number, count: number) {
  const wool = new InstancedMesh(
    new IcosahedronGeometry(1, 1),
    new MeshStandardMaterial({ color: '#fffbea', flatShading: true, emissive: '#363536' }),
    count,
  )
  const heads = new InstancedMesh(
    new IcosahedronGeometry(1),
    new MeshStandardMaterial({ color: '#413837' }),
    count,
  )
  const legs = new InstancedMesh(new CylinderGeometry(0.12, 0.09, 0.65, 5), heads.material, count * 4)
  const random = randomSource()
  const dummy = new Object3D()
  const space = clearance(center, ring)
  const unit = Math.min(size, space / 7)
  const positions: Point[] = []
  for (let attempt = 0; attempt < count * 35 && positions.length < count; attempt++) {
    const x = center[0] + (random() - 0.5) * unit * 15
    const z = center[1] + (random() - 0.5) * unit * 11 + space * 0.42
    if (!pointInPolygon([x, z], ring) || clearance([x, z], ring) < unit * 1.3) continue
    if (positions.some(([a, b]) => (a - x) ** 2 + (b - z) ** 2 < 4 * unit * unit)) continue
    const i = positions.push([x, z]) - 1
    const angle = random() * Math.PI * 2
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
        y * unit,
        z + unit * (dz * Math.cos(angle) - dx * Math.sin(angle)),
      )
      dummy.rotation.y = angle
      dummy.scale.set(w * unit, h * unit, d * unit)
      dummy.updateMatrix()
      mesh.setMatrixAt(index, dummy.matrix)
    }
    place(wool, i, 0, 0.83, 0, 0.8, 0.6, 0.56)
    place(heads, i, 0.83, 0.88, 0, 0.36, 0.38, 0.37)
    for (let j = 0; j < 4; j++) place(legs, i * 4 + j, j < 2 ? -0.42 : 0.42, 0.33, j % 2 ? -0.27 : 0.27, 1, 1, 1)
  }
  wool.count = heads.count = positions.length
  legs.count = positions.length * 4
  wool.castShadow = true
  wool.add(heads, legs)
  return wool
}

function disposeTree(root: Object3D) {
  const materials = new Set<MeshStandardMaterial | MeshBasicMaterial | LineBasicMaterial>()
  root.traverse((obj) => {
    if (obj instanceof InstancedMesh) obj.dispose()
    if (obj instanceof Mesh || obj instanceof LineLoop) {
      obj.geometry.dispose()
      for (const material of [obj.material].flat()) materials.add(material)
    }
  })
  for (const material of materials) material.dispose()
  root.clear()
}

function buildPlot(zone: Zone, projection: Projection, grass: CanvasTexture, data: ZoneOverlayData) {
  const ring = projection.rings.get(zone.id)!
  const center = projection.getZoneCenter(zone)
  const scale = Math.min(projection.radius, projection.getZoneBounds(zone).radius * 3)
  const height = (data.flockCount ? 0.029 : 0.014) * scale
  const group = new Group()
  const shape = new Shape()
  ring.forEach(([x, z], i) => (i ? shape.lineTo(x, -z) : shape.moveTo(x, -z)))
  const geometry = new ExtrudeGeometry(shape, { depth: height, bevelEnabled: false })
  geometry.rotateX(-Math.PI / 2)
  const top = new MeshStandardMaterial({ map: grass })
  const side = new MeshStandardMaterial()
  const ground = new Mesh(geometry, [top, side])
  ground.castShadow = ground.receiveShadow = true
  const line = fence(ring, height + 0.001 * scale)
  const glow = fenceGlow(ring, height + 0.001 * scale, 0.018 * scale)
  line.add(glow)
  const surface = new Group()
  surface.position.y = height
  group.add(ground, line, surface)
  const wall = data.hasWithholding ? warningWall(ring, scale * 0.085) : null
  if (wall) surface.add(wall)
  const sheep = data.flockCount
    ? flock(
        ring,
        center,
        scale * 0.013,
        Math.min(40, Math.max(5, Math.round(Math.log10(data.totalHead + 1) * 11))),
      )
    : null
  if (sheep) surface.add(sheep)
  const beacons = new Group()
  surface.add(beacons)
  const lamps = data.devices.map((device, i) => {
    const pole = new Mesh(
      new CylinderGeometry(0.005, 0.01, 0.085, 7),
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
    top,
    side,
    line,
    glow,
    wall,
    sheep,
    beacons,
    lamps,
    scale,
    anchor: new Vector3(center[0], height, center[1]),
  }
}

export function buildScene(projection: Projection, zones: Zone[], overlays: Record<string, ZoneOverlayData>) {
  const { radius } = projection
  const scene = new Scene()
  const sun = new DirectionalLight()
  sun.castShadow = true
  sun.shadow.mapSize.set(1024, 1024)
  const span = radius * 1.4
  Object.assign(sun.shadow.camera, {
    left: -span,
    right: span,
    top: span,
    bottom: -span,
    near: 0.01 * radius,
    far: 8 * radius,
  })
  sun.shadow.camera.updateProjectionMatrix()
  sun.shadow.normalBias = radius * 0.001
  sun.shadow.bias = -0.0003
  const sky = new HemisphereLight(0xffffff, 0xb49a78)
  scene.add(sun, sky, new AmbientLight(0xffffff, 0.22))

  const grid = pastureTexture(true),
    grass = pastureTexture(false)
  grid.repeat.set(6, 6)
  grass.repeat.set(3 / radius, 3 / radius)
  const base = new Mesh(new CylinderGeometry(radius * 1.09, radius * 1.105, radius * 0.078, 120), [
    new MeshStandardMaterial({ color: '#735742' }),
    new MeshStandardMaterial({ map: grid }),
    new MeshStandardMaterial({ color: '#44342b' }),
  ])
  base.position.y = -radius * 0.04
  base.receiveShadow = true
  scene.add(base)
  const plots = zones
    .filter((zone) => projection.rings.has(zone.id))
    .map((zone) => buildPlot(zone, projection, grass, overlays[zone.id]))
  for (const plot of plots) scene.add(plot.group)
  const routes = new Group()
  scene.add(routes)
  const anchors = new Map(plots.map((plot) => [plot.zone.id, plot.anchor]))
  function showTransfers(edges: MapTransferEdge[], active: Set<string>) {
    disposeTree(routes)
    for (const edge of edges) {
      const start = anchors.get(edge.fromZoneId)
      const end = anchors.get(edge.toZoneId)
      if (!start || !end || !active.has(edge.fromZoneId) || !active.has(edge.toZoneId)) continue
      const apex = start.clone().lerp(end, 0.5)
      apex.y += radius * (0.27 + 0.08 * edge.curveIndex)
      const path = new QuadraticBezierCurve3(start, apex, end)
      const material = new MeshBasicMaterial({ color: edge.isCamera ? '#17dac5' : '#ffab2e' })
      const arc = new Mesh(new TubeGeometry(path, 28, radius * 0.0028, 5, false), material)
      const arrow = new Mesh(new ConeGeometry(radius * 0.019, radius * 0.054, 8), material)
      arrow.position.copy(path.getPoint(0.55))
      arrow.quaternion.setFromUnitVectors(new Vector3(0, 1, 0), path.getTangent(0.55))
      routes.add(arc, arrow)
    }
  }
  const targets = plots.flatMap(({ ground, sheep }) => (sheep ? [ground, sheep] : [ground]))
  const hits = new Map<Object3D, { zone: Zone; flock: boolean }>()
  for (const { ground, sheep, zone } of plots) {
    hits.set(ground, { zone, flock: false })
    sheep?.traverse((part) => hits.set(part, { zone, flock: true }))
  }

  let night = false
  let background: CanvasTexture | undefined
  function light(mode: LightingMode) {
    const preset = skies[mode]
    night = mode === 'night'
    background?.dispose()
    background = skyTexture(mode)
    scene.background = background
    scene.fog = new Fog(preset.fog, radius * 3.6, radius * 7)
    sun.color.set(preset.sun)
    sun.intensity = preset.power
    sun.position.set(-2 * radius, 2 * radius * preset.elevation, radius)
    sky.color.set(night ? '#668afa' : mode === 'day' ? '#f6fcff' : '#ffd4ca')
    sky.intensity = preset.fill
    for (const { lamps } of plots) for (const lamp of lamps) lamp.scale.setScalar(night ? 1.5 : 1)
  }

  function style(
    colors: Record<string, string>,
    active: Set<string>,
    devices: boolean,
    selected: string | null,
    hover: string | null,
  ) {
    for (const plot of plots) {
      const { zone, top, side, line, beacons, wall, sheep } = plot
      const highlighted = selected === zone.id || hover === zone.id
      const dim = !active.has(zone.id) && !highlighted
      top.color.set(dim ? '#849482' : colors[zone.id])
      top.emissive.copy(top.color).multiplyScalar(highlighted ? 0.42 : night ? 0.11 : 0)
      side.color.copy(top.color).multiplyScalar(0.52)
      line.material.color.set(highlighted ? '#ffffff' : night ? '#8af9ff' : '#e6ffce')
      plot.glow.visible = highlighted || (night && !dim)
      plot.glow.material.color.copy(line.material.color)
      if (wall) wall.visible = !dim
      if (sheep) sheep.visible = !dim
      beacons.visible = devices && !dim
    }
  }

  function animate(time: number, selected: string | null) {
    let lifting = false
    for (const { zone, group, wall, sheep, scale } of plots) {
      const lift = selected === zone.id ? scale * 0.039 : 0
      if (Math.abs(lift - group.position.y) > scale * 0.0001) {
        group.position.y += (lift - group.position.y) * 0.12
        lifting = true
      } else group.position.y = lift
      if (wall) wall.material.opacity = (night ? 0.63 : 0.46) + 0.16 * Math.sin(time * 0.0028)
      if (sheep) sheep.scale.y = 1 + 0.038 * Math.sin(time * 0.002 + scale)
    }
    return lifting
  }

  function dispose() {
    disposeTree(scene)
    sun.shadow.dispose()
    grid.dispose()
    grass.dispose()
    background?.dispose()
  }
  return { scene, plots, targets, hits, light, style, showTransfers, animate, dispose }
}
