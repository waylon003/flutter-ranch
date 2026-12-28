import {
  Box3,
  type BufferGeometry,
  CanvasTexture,
  DoubleSide,
  Float32BufferAttribute,
  MathUtils,
  Mesh,
  MeshStandardMaterial,
  Vector3,
} from 'three'
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js'

export type ModelName = 'yang' | 'niu' | 'yangmaopeng' | 'tree'
export type ModelPart = Mesh<BufferGeometry, MeshStandardMaterial>
const loader = new GLTFLoader()
const cache = new Map<ModelName, Promise<ModelPart[] | null>>()

const runners = new WeakMap<ModelPart, ModelPart>()

// 仅订阅现有草场请求。独立的步态几何体在各队间共享，不改变草场的低头形态。
export async function cachedRunner(name: 'yang' | 'niu') {
  const parts = await cache.get(name)
  if (!parts) return
  const source = parts[0]
  const ready = runners.get(source)
  if (ready) return ready
  const geometry = source.geometry.clone()
  const p = geometry.getAttribute('position')
  const stride = new Float32BufferAttribute(new Float32Array(p.count * 3), 3)
  for (let i = 0; i < p.count; i++) {
    const x = p.getX(i),
      y = p.getY(i),
      z = p.getZ(i)
    const leg = 1 - MathUtils.smoothstep(y, 0, name === 'niu' ? 0.22 : 0.28)
    const step = (x * z > 0 ? 1 : -1) * 0.075 * leg
    p.setZ(i, z - step)
    stride.setXYZ(i, x, y, z + step)
  }
  geometry.morphAttributes.position = [stride]
  geometry.computeBoundingSphere()
  const runner = new Mesh(geometry, source.material)
  runners.set(source, runner)
  return runner
}

// tree.glb 的叶片贴图是黑底 JPEG，缺失原始透明通道。仅在解码时恢复一次遮罩。
function prepareLeaves(material: MeshStandardMaterial) {
  material.transparent = false
  material.depthWrite = true
  material.alphaTest = 0.45
  material.side = DoubleSide
  const map = material.map
  if (!map) return
  const canvas = document.createElement('canvas')
  const image = map.image as ImageBitmap
  canvas.width = image.width
  canvas.height = image.height
  const ctx = canvas.getContext('2d')
  if (!ctx) return
  ctx.drawImage(image, 0, 0)
  const pixels = ctx.getImageData(0, 0, image.width, image.height)
  const rgba = pixels.data
  for (let i = 0; i < rgba.length; i += 4) {
    const brightness = Math.max(rgba[i], rgba[i + 1])
    // 背景权重保持在裁切阈值以下，缩小合并多个纹素后仍能保留细叶。
    rgba[i + 3] = Math.min(rgba[i + 3], 94 + Math.max(0, brightness - 6) * 6)
    // 填充裁切区的底色，防止远处缩小采样时混入黑色。
    if (brightness < 20) {
      rgba[i] = 68
      rgba[i + 1] = 82
      rgba[i + 2] = 32
    }
  }
  ctx.putImageData(pixels, 0, 0)
  const leaves = new CanvasTexture(canvas)
  leaves.flipY = map.flipY
  leaves.colorSpace = map.colorSpace
  leaves.wrapS = map.wrapS
  leaves.wrapT = map.wrapT
  material.map = leaves
  material.color.multiplyScalar(2.1)
}

// 两个牲畜模型均面向 +Z，且没有骨骼。预计算颈部弯曲形态，运行时只改变实例权重。
function grazingPose(geometry: BufferGeometry, height: number) {
  const position = geometry.getAttribute('position')
  const pose = new Float32BufferAttribute(new Float32Array(position.count * 3), 3)
  for (let i = 0; i < position.count; i++) {
    const y = position.getY(i),
      z = position.getZ(i)
    const neck = MathUtils.smoothstep(z, 0.08, 0.32) * MathUtils.smoothstep(y / height, 0.32, 0.57)
    const angle = neck * 1.23
    const c = Math.cos(angle),
      s = Math.sin(angle)
    const dy = y - height * 0.55,
      dz = z - 0.12
    pose.setXYZ(i, position.getX(i), Math.max(0, y + (c - 1) * dy - s * dz), z + s * dy + (c - 1) * dz)
  }
  geometry.morphAttributes.position = [pose]
  geometry.computeBoundingSphere()
}

async function load(name: ModelName) {
  const { scene } = await loader.loadAsync('/models/' + name + '.glb')
  const box = new Box3().setFromObject(scene, true)
  const size = box.getSize(new Vector3())
  const length = Math.max(size.x, size.z)
  if (!(length > 0 && size.y > 0)) return null
  const origin = box.getCenter(new Vector3())
  origin.y = box.min.y
  const parts: ModelPart[] = []
  scene.traverse((node) => {
    if (!(node instanceof Mesh) || !(node.material instanceof MeshStandardMaterial)) return
    const material = node.material
    const geometry = node.geometry.clone().applyMatrix4(node.matrixWorld)
    geometry.translate(-origin.x, -origin.y, -origin.z).scale(1 / length, 1 / length, 1 / length)
    if (name === 'yang' || name === 'niu') {
      material.roughness = Math.max(0.85, material.roughness)
      material.metalness = 0
      grazingPose(geometry, size.y / length)
    }
    if (name === 'tree' && /leaves/i.test(material.name)) prepareLeaves(material)
    parts.push(new Mesh(geometry, material))
  })
  if (name === 'tree') {
    // 树冠偏向一侧，接地点取树干根部。
    const base = new Box3()
    const vertex = new Vector3()
    for (const part of parts) {
      const p = part.geometry.getAttribute('position')
      for (let i = 0; i < p.count; i++) {
        if (p.getY(i) < 0.01) base.expandByPoint(vertex.fromBufferAttribute(p, i))
      }
    }
    base.getCenter(vertex)
    for (const part of parts) part.geometry.translate(-vertex.x, 0, -vertex.z)
  }
  return parts.length ? parts : null
}

// 缓存进行中的请求与解析结果。失败只影响当前资源，下次进入沙盘可重试。
export function loadModel(name: ModelName) {
  let pending = cache.get(name)
  if (!pending) {
    pending = load(name).catch(() => {
      cache.delete(name)
      return null
    })
    cache.set(name, pending)
  }
  return pending
}
