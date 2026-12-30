import {
  type AnimationAction,
  AnimationMixer,
  Box3,
  type BufferGeometry,
  CanvasTexture,
  DoubleSide,
  Float32BufferAttribute,
  Group,
  MathUtils,
  Mesh,
  MeshStandardMaterial,
  SkinnedMesh,
  Vector3,
} from 'three'
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js'
import * as SkeletonUtils from 'three/addons/utils/SkeletonUtils.js'

export type Species = 'yang' | 'niu'
export type ModelName = Species | 'yangmaopeng' | 'tree'
export type ModelPart = Mesh<BufferGeometry, MeshStandardMaterial>
const loader = new GLTFLoader()
const cache = new Map<ModelName, Promise<ModelPart[] | null>>()

export type Behaviour = 'Idle' | 'Graze' | 'Walk'
export const strideSpeed = { yang: 0.278, niu: 0.224 } // 正常播放时每秒前进的体长

async function loadAnimated(name: Species) {
  const { scene, animations } = await loader.loadAsync('/models/' + name + '_animated.glb')
  function clip(name: Behaviour) {
    const found = animations.find((a) => a.name === name)
    if (!found?.tracks.length || !(found.duration > 0)) throw new Error('缺少动画 ' + name)
    return found
  }
  const clips = { Idle: clip('Idle'), Walk: clip('Walk'), Graze: clip('Graze') }
  const skin = scene.getObjectByProperty('isSkinnedMesh', true)
  if (!(skin instanceof SkinnedMesh) || !(skin.material instanceof MeshStandardMaterial))
    throw new Error('无效的牲畜蒙皮模型')
  skin.material.roughness = Math.max(0.85, skin.material.roughness)
  skin.material.metalness = 0
  scene.updateMatrixWorld(true)
  const box = new Box3().setFromObject(scene, true)
  const length = box.max.z - box.min.z
  if (!(length > 0 && Number.isFinite(length))) throw new Error('无效的牲畜体长')
  // 两份资源均为 +Z 朝前。仅变换绑定层级外的容器，保留骨骼及吃草校正形态键。
  const root = new Group()
  root.add(scene)
  root.scale.setScalar(1 / length)
  box
    .getCenter(root.position)
    .setY(box.min.y)
    .multiplyScalar(-1 / length)
  // 同一物种共享包围球，避免每只首次渲染时遍历所有蒙皮顶点。
  skin.computeBoundingSphere()
  skin.boundingSphere!.radius *= 1.3
  return { root, clips }
}

export type AnimatedModel = Awaited<ReturnType<typeof loadAnimated>>
const animated = new Map<Species, Promise<AnimatedModel | null>>()

export function loadAnimatedModel(name: Species) {
  let pending = animated.get(name)
  if (!pending) {
    pending = loadAnimated(name).catch(() => {
      animated.delete(name)
      return null
    })
    animated.set(name, pending)
  }
  return pending
}

export class AnimatedAnimal extends Group {
  readonly mixer = new AnimationMixer(this)
  readonly material: MeshStandardMaterial
  private current?: AnimationAction
  private pending = 0

  constructor(
    private readonly model: AnimatedModel,
    transfer = false,
  ) {
    super()
    const clone = SkeletonUtils.clone(model.root)
    const skin = clone.getObjectByProperty('isSkinnedMesh', true) as SkinnedMesh
    this.material = (skin.material as MeshStandardMaterial).clone()
    this.material.transparent = transfer
    skin.material = this.material
    skin.receiveShadow = true
    skin.castShadow = !transfer
    // 透明转场个体排在路线之后，避免半透明指示带盖住蹄子。
    if (transfer) skin.renderOrder = 3
    this.add(clone)
  }

  play(state: Behaviour) {
    const clip = this.model.clips[state]
    if (this.current?.getClip() === clip) return this.current
    const action = this.mixer.clipAction(clip)
    action.reset().play()
    action.time = Math.random() * clip.duration
    this.current?.crossFadeTo(action, 0.42, false)
    this.current = action
    return action
  }

  advance(delta: number, distant: boolean) {
    this.pending += delta
    if (distant && this.pending < 1 / 15) return
    this.mixer.update(this.pending)
    this.pending = 0
  }

  dispose() {
    this.mixer.stopAllAction()
    this.mixer.uncacheRoot(this)
  }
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

// 静态回退模型预计算低头形态，运行时只改变实例权重。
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
