import {
  BufferGeometry,
  CanvasTexture,
  Float32BufferAttribute,
  Mesh,
  MeshStandardMaterial,
  RepeatWrapping,
  SRGBColorSpace,
  Vector2,
  MathUtils,
} from 'three'
import { ProjMCT, TileSource } from 'three-tile'
import { decode, load, type LercData } from 'lerc'
import wasmUrl from 'lerc/lerc-wasm.wasm?url'
import type { Point, Zone } from '../workspace'
import type { createProjection } from './projection'

type Projection = ReturnType<typeof createProjection>
type Sample = (x: number, z: number) => number
export type Terrain = ReturnType<typeof makeTerrain>
export type Survey = { image: HTMLCanvasElement; distant: HTMLCanvasElement; elevation: Sample }
const mercator = new ProjMCT()
const imagery = new TileSource({
  url: 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
})
const elevation = new TileSource({
  url: 'https://elevation3d.arcgis.com/arcgis/rest/services/WorldElevation3D/Terrain3D/ImageServer/tile/{z}/{y}/{x}',
})
const coverage = 2.3
const horizon = 13
const metresPerDegree = (Math.PI * 6371008.8) / 180

// 将牧场局部坐标转换为连续瓦片坐标。南北方向使用墨卡托投影，避免高纬度偏移。
function tileGrid({ origin, radius }: Projection, tileRadius: number, maxLevel: number) {
  const world = Math.cos((origin.z * Math.PI) / 180) * 360 * metresPerDegree
  const level = MathUtils.clamp(Math.floor(Math.log2(world / (radius * tileRadius))), 1, maxLevel)
  const tiles = 2 ** level
  const at = (x: number, z: number): Point => {
    const p = mercator.project(origin.x + (x / world) * 360, origin.z - z / metresPerDegree)
    return [(p.x / mercator.mapWidth + 0.5) * tiles, (0.5 - p.y / mercator.mapHeight) * tiles]
  }
  return { at, level }
}

async function readTiles(
  grid: ReturnType<typeof tileGrid>,
  source: TileSource,
  extent: number,
  signal: AbortSignal,
  add: (response: Response, x: number, y: number) => Promise<void>,
) {
  const [left, top] = grid.at(-extent, -extent)
  const [right, bottom] = grid.at(extent, extent)
  const pending: Point[] = []
  for (let y = Math.floor(top); y <= bottom; y++)
    for (let x = Math.floor(left); x <= right; x++) pending.push([x, y])
  if (pending.length > 144) throw new Error('Tile extent')
  async function worker() {
    while (pending.length) {
      signal.throwIfAborted()
      const [x, y] = pending.pop()!
      const url = source.getUrl(x, y, grid.level)
      if (!url) throw new Error('Tile level')
      const response = await fetch(url, { signal, referrerPolicy: 'no-referrer' })
      if (!response.ok) throw new Error(String(response.status))
      await add(response, x, y)
    }
  }
  await Promise.all(Array.from({ length: 6 }, worker))
}

function surface(size: number) {
  const canvas = document.createElement('canvas')
  canvas.width = canvas.height = size
  return canvas.getContext('2d')!
}

async function mosaic(
  ctx: CanvasRenderingContext2D,
  p: Projection,
  signal: AbortSignal,
  span: number,
  scale: number,
  sampleSpan = span,
) {
  const size = ctx.canvas.width
  const extent = p.radius * span
  const grid = tileGrid(p, scale, imagery.maxLevel)
  const [left, top] = grid.at(-extent, -extent)
  const [right, bottom] = grid.at(extent, extent)
  const px = (x: number) => Math.round(((x - left) * size) / (right - left))
  const py = (y: number) => Math.round(((y - top) * size) / (bottom - top))
  await readTiles(grid, imagery, p.radius * sampleSpan, signal, async (res, x, y) => {
    const bitmap = await createImageBitmap(await res.blob())
    try {
      if (bitmap.width !== 256 || bitmap.height !== 256) throw new Error('Imagery tile')
      ctx.drawImage(bitmap, px(x), py(y), px(x + 1) - px(x), py(y + 1) - py(y))
    } finally {
      bitmap.close()
    }
  })
}

function feather(ctx: CanvasRenderingContext2D, background: HTMLCanvasElement, ratio: number) {
  const size = ctx.canvas.width
  const gradient = ctx.createRadialGradient(size / 2, size / 2, size * 0.37, size / 2, size / 2, size * 0.495)
  gradient.addColorStop(0, 'white')
  gradient.addColorStop(1, 'transparent')
  ctx.globalCompositeOperation = 'destination-in'
  ctx.fillStyle = gradient
  ctx.fillRect(0, 0, size, size)
  ctx.globalCompositeOperation = 'destination-over'
  const offset = ((1 - ratio) * size) / 2
  ctx.drawImage(background, offset, offset, size * ratio, size * ratio)
  ctx.globalCompositeOperation = 'source-over'
}

async function satellite(p: Projection, signal: AbortSignal, size: number) {
  // 远景、牧场周边与分区核心分三级取样，在重叠带羽化，避免分辨率突变。
  const far = surface(1024)
  await mosaic(far, p, signal, horizon, 6)
  const ctx = surface(size)
  await mosaic(ctx, p, signal, coverage, 0.6)
  feather(ctx, far.canvas, horizon / coverage)
  // 在主画布中心直接拼入高清瓦片，避免中间画布重采样。最外瓦片仅在渐变带内可见。
  const focus = 1.3
  const half = size / 2
  const fade = ctx.createRadialGradient(half, half, half / coverage, half, half, (half * focus) / coverage)
  fade.addColorStop(0, 'white')
  fade.addColorStop(1, 'transparent')
  ctx.globalCompositeOperation = 'destination-out'
  ctx.fillStyle = fade
  ctx.fillRect(0, 0, size, size)
  ctx.globalCompositeOperation = 'destination-over'
  await mosaic(ctx, p, signal, coverage, 0.25, focus)
  ctx.globalCompositeOperation = 'source-over'
  return { image: ctx.canvas, distant: far.canvas }
}

async function heights(p: Projection, signal: AbortSignal, span: number, scale: number): Promise<Sample> {
  const grid = tileGrid(p, scale, 13)
  const data = new Map<string, LercData>()
  await readTiles(grid, elevation, p.radius * span, signal, async (res, x, y) => {
    const tile = decode(await res.arrayBuffer())
    if (tile.validPixelCount === 0) throw new Error('Empty DEM')
    data.set(x + ',' + y, tile)
  })
  function height(x: number, z: number) {
    const [u, v] = grid.at(x, z)
    const ix = Math.floor(u),
      iy = Math.floor(v)
    const tile = data.get(ix + ',' + iy)
    if (!tile) throw new Error('DEM extent')
    const sx = (u - ix) * (tile.width - 1),
      sy = (v - iy) * (tile.height - 1)
    const a = Math.floor(sx),
      b = Math.floor(sy)
    function row(n: number) {
      const i = n * tile!.width + a
      const values = tile!.pixels[0]
      if (tile!.mask && (!tile!.mask[i] || !tile!.mask[i + 1])) throw new Error('DEM void')
      return MathUtils.lerp(values[i], values[i + 1], sx - a)
    }
    return MathUtils.lerp(row(b), row(b + 1), sy - b)
  }
  return height
}

async function dem(p: Projection, signal: AbortSignal): Promise<Sample> {
  await load({ locateFile: () => wasmUrl })
  const local = await heights(p, signal, coverage, 1.6)
  const far = await heights(p, signal, horizon, 8)
  const zero = local(0, 0)
  return (x, z) => {
    const blend = MathUtils.smoothstep(Math.hypot(x, z) / p.radius, 1.6, coverage)
    const y = blend === 0 ? local(x, z) : blend === 1 ? far(x, z) : MathUtils.lerp(local(x, z), far(x, z), blend)
    return (y - zero) * 1.4
  }
}

// 整套瓦片就绪再替换场景，避免部分缺图或网格更新期间局部悬空。
export async function loadSurvey(
  p: Projection,
  controller: AbortController,
  size: number,
): Promise<Survey | null> {
  const timeout = window.setTimeout(() => controller.abort(), 30000)
  try {
    // 分批共用六个下载槽，避免高分辨率影像与高程同时抢占带宽。
    const elevation = await dem(p, controller.signal)
    const images = await satellite(p, controller.signal, size)
    return { ...images, elevation }
  } catch {
    controller.abort()
    return null
  } finally {
    window.clearTimeout(timeout)
  }
}

function grass(normal: boolean) {
  const ctx = surface(512)
  const pixels = ctx.createImageData(512, 512)
  let seed = 173
  const random = () => (seed = (Math.imul(1664525, seed) + 1013904223) >>> 0) / 4294967296 - 0.5
  for (let i = 0; i < pixels.data.length; i += 4) {
    const x = (i / 4) % 512,
      z = Math.floor(i / 2048)
    const grain =
      random() * 37 + Math.sin(x * 0.06136 + Math.sin(z * 0.03682) * 2) * 7 + 8 * Math.sin((x + z) * 0.02454)
    pixels.data[i] = normal ? 128 + random() * 108 : 142 + grain
    pixels.data[i + 1] = normal ? 128 + random() * 108 : 148 + grain
    pixels.data[i + 2] = normal ? 242 : 103 + grain
    pixels.data[i + 3] = 255
  }
  ctx.putImageData(pixels, 0, 0)
  const texture = new CanvasTexture(ctx.canvas)
  texture.wrapS = texture.wrapT = RepeatWrapping
  texture.repeat.set(normal ? 22 : 6, normal ? 22 : 6)
  return texture
}

// 中心等距网格，外围逐级放大网格直到雾带之外。所有覆盖物共用地面三角形。
export function makeTerrain(p: Projection, survey: Survey | null, anisotropy: number) {
  const r = p.radius
  const step = r / 56
  const axis = Array.from({ length: 145 }, (_, i) => (i - 72) * step)
  for (let i = 1; i <= 34; i++) {
    const edge = axis.at(-1)! + step * 1.15 ** i
    axis.push(edge)
    axis.unshift(-edge)
  }
  const n = axis.length
  const mid = (n - 1) / 2
  const positions: number[] = [],
    uv: number[] = [],
    index: number[] = [],
    farIndex: number[] = []
  for (const z of axis)
    for (const x of axis) {
      const a = x / r,
        b = z / r
      const d = Math.hypot(a, b)
      const slope =
        (Math.sin(4 * a + 2 * b) * 0.023 +
          Math.sin(5 * b - a) * 0.017 +
          Math.sin(8 * a - 4 * b) * 0.006 +
          Math.sin(a * 1.7 - b) * 0.046) *
        r *
        (1 + Math.min(3, d * 0.5))
      const blend = MathUtils.smoothstep(d, horizon * 0.8, horizon)
      const h = survey && blend < 1 ? MathUtils.lerp(survey.elevation(x, z), slope, blend) : slope
      positions.push(x, h, z)
      uv.push(0.5 + a / (2 * coverage), 0.5 - b / (2 * coverage))
    }
  for (let j = 0; j < n - 1; j++)
    for (let i = 0; i < n - 1; i++) {
      const k = j * n + i
      const out =
        survey &&
        Math.max(Math.abs(axis[i]), Math.abs(axis[j]), Math.abs(axis[i + 1]), Math.abs(axis[j + 1])) > r * coverage
          ? farIndex
          : index
      out.push(k, k + n, k + 1, k + 1, k + n, k + n + 1)
    }
  const geo = new BufferGeometry()
  geo.setAttribute('position', new Float32BufferAttribute(positions, 3))
  geo.setAttribute('uv', new Float32BufferAttribute(uv, 2))
  geo.setIndex(index.concat(farIndex))
  geo.addGroup(0, index.length, 0)
  if (farIndex.length) geo.addGroup(index.length, farIndex.length, 1)
  geo.computeVertexNormals()
  const map = survey ? new CanvasTexture(survey.image) : grass(false)
  map.colorSpace = SRGBColorSpace
  map.anisotropy = anisotropy
  const normalMap = survey ? null : grass(true)
  const materials = [
    new MeshStandardMaterial({ map, normalMap, normalScale: new Vector2(0.18, 0.18), roughness: 1 }),
  ]
  if (survey) {
    const farMap = new CanvasTexture(survey.distant)
    farMap.colorSpace = SRGBColorSpace
    farMap.anisotropy = anisotropy
    farMap.repeat.setScalar(coverage / horizon)
    farMap.offset.setScalar((1 - coverage / horizon) / 2)
    materials.push(new MeshStandardMaterial({ map: farMap, roughness: 1 }))
  }
  const mesh = new Mesh(geo, materials)
  mesh.receiveShadow = true

  function cell(x: number) {
    if (x >= axis[n - 1]) return n - 2
    if (Math.abs(x) <= r * 1.27) return Math.floor(x / step) + mid
    return MathUtils.clamp(axis.findIndex((v) => v > x) - 1, 0, n - 2)
  }
  function sampleTerrainHeight(x: number, z: number) {
    const i = cell(x),
      j = cell(z)
    const u = (x - axis[i]) / (axis[i + 1] - axis[i]),
      v = (z - axis[j]) / (axis[j + 1] - axis[j])
    const a = 3 * (j * n + i) + 1,
      b = a + 3 * n
    return u + v <= 1
      ? positions[a] * (1 - u - v) + positions[a + 3] * u + positions[b] * v
      : positions[b + 3] * (u + v - 1) + positions[a + 3] * (1 - v) + positions[b] * (1 - u)
  }

  // 裁出分区包围盒内的原始三角形，使用独立遮罩精确裁切凹多边形。
  function drape(zone: Zone, ring: Point[]) {
    const range = p.getZoneBounds(zone)
    const left = range.x - range.width / 2,
      top = range.z - range.depth / 2
    const local: number[] = [],
      coords: number[] = [],
      faces: number[] = []
    const x0 = cell(left),
      z0 = cell(top),
      x1 = cell(left + range.width) + 1,
      z1 = cell(top + range.depth) + 1
    const stride = x1 - x0 + 1
    for (let j = z0; j <= z1; j++)
      for (let i = x0; i <= x1; i++) {
        const k = (j - z0) * stride + i - x0
        local.push(axis[i], positions[(j * n + i) * 3 + 1], axis[j])
        coords.push((axis[i] - left) / range.width, 1 - (axis[j] - top) / range.depth)
        if (i < x1 && j < z1) faces.push(k, k + stride, k + 1, k + 1, k + stride, k + stride + 1)
      }
    const geometry = new BufferGeometry()
    geometry.setAttribute('position', new Float32BufferAttribute(local, 3))
    geometry.setAttribute('uv', new Float32BufferAttribute(coords, 2))
    geometry.setIndex(faces)
    const size = 1024
    const mask = surface(size)
    mask.fillStyle = 'black'
    mask.fillRect(0, 0, size, size)
    mask.fillStyle = 'white'
    for (const [x, z] of ring)
      mask.lineTo(1 + ((size - 2) * (x - left)) / range.width, 1 + ((size - 2) * (z - top)) / range.depth)
    mask.fill()
    const alphaMap = new CanvasTexture(mask.canvas)
    alphaMap.anisotropy = anisotropy
    return { geometry, alphaMap }
  }
  return {
    mesh,
    step,
    sampleTerrainHeight,
    drape,
    dispose() {
      for (const material of materials) material.map?.dispose()
      normalMap?.dispose()
    },
  }
}
