<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import {
  ACESFilmicToneMapping,
  PerspectiveCamera,
  Raycaster,
  Vector2,
  Vector3,
  PCFShadowMap,
  type WebGLRenderer,
} from 'three'
import { OrbitControls } from 'three/addons/controls/OrbitControls.js'
import IconGlyph from '../IconGlyph.vue'
import type { Point, Zone } from '../workspace'
import { pinStyles, type MapPin } from '../map/types'
import type { MapTransferEdge, ZoneOverlayData } from '../map/types'
import ZoneTaskBadge from '../map/ZoneTaskBadge.vue'
import { cameraDistance, createProjection, fieldOfView } from './projection'
import { buildScene } from './sceneBuilder'
import { lightingPresets, ranchClock, transitionLighting, type LightingSelection } from './lighting'
import { loadSurvey, type Survey } from './terrain'
import { pointInPolygon } from '../zoneColors'

const props = defineProps<{
  zones: Zone[]
  zoneColors: Record<string, string>
  zoneOverlays: Record<string, ZoneOverlayData>
  canReadTasks: boolean
  selectedZoneId: string | null
  showDevices: boolean
  pins: MapPin[]
  showTransfers: boolean
  home: Point
  filteredZoneIds: Set<string>
  lightingMode: LightingSelection
  timeZone: string
  screenAction: 'fullscreen' | 'exitFullscreen'
  transfers?: MapTransferEdge[]
}>()
const emit = defineEmits<{
  'choose-zone': [zone: Zone]
  'open-tasks': [zone: Zone]
  'open-flocks': [zone: Zone]
  'open-transfer': [id: string]
  'blank-click': []
  'update:lightingMode': [mode: LightingSelection]
  'update:showDevices': [show: boolean]
  'toggle-fullscreen': []
  'switch-map': []
  'update:showTransfers': [show: boolean]
  fallback: []
}>()
const { t } = useI18n()
const modes = ['auto', 'day', 'dusk', 'night'] as const
const canvas = ref<HTMLCanvasElement>()
const failed = ref(false)
const ready = ref(false)
const terrainMode = ref<'loading' | 'satellite' | 'offline'>('loading')
let request: AbortController | undefined
let survey: Survey | null = null
const now = ref(new Date())
const clock = computed(() => ranchClock(props.timeZone, now.value))
const effectiveMode = computed(() => props.lightingMode === 'auto' ? clock.value.mode : props.lightingMode)
const clockHint = computed(() => t(clock.value.local ? 'map3dLocalTime' : 'map3dFarmTime', {
  time: clock.value.time,
  mode: t('map3d_' + clock.value.mode),
}))
function refreshClock() {
  now.value = new Date()
}
watch(
  () => props.lightingMode === 'auto' && !failed.value,
  (automatic, _, onCleanup) => {
    if (!automatic) return
    refreshClock()
    const timer = window.setInterval(refreshClock, 60_000)
    onCleanup(() => window.clearInterval(timer))
  },
  { immediate: true },
)
let lighting = lightingPresets[effectiveMode.value]
let transition: ReturnType<typeof transitionLighting> | undefined
const flying = ref(false)
const hover = ref<string | null>(null)
const hoveredRoute = ref<string | null>(null)
const transferCard = computed(() => props.transfers?.find((edge) => edge.id === hoveredRoute.value))
const card = computed(() => (hover.value ? props.zoneOverlays[hover.value] : null))
const cardPosition = ref({ left: '0px', top: '0px' })
const projection = computed(() => createProjection(props.zones, props.home))
const visibleTransfers = computed(() =>
  (props.transfers ?? []).filter(
    (edge) =>
      projection.value.rings.has(edge.fromZoneId) &&
      projection.value.rings.has(edge.toZoneId) &&
      props.filteredZoneIds.has(edge.fromZoneId) &&
      props.filteredZoneIds.has(edge.toZoneId),
  ),
)
const immersive = computed(() => props.screenAction === 'exitFullscreen')
const showLabels = ref(true)
const showPins = ref(true)
const orbit = ref(false)
let lastFrame = 0
watch(immersive, () => { orbit.value = false })
function toggleOrbit() {
  orbit.value = !orbit.value
  if (orbit.value) fitAll()
}
const pinLabels = new Map<string, HTMLElement>()
function bindPin(id: string, el: unknown) {
  labelsDirty = true
  if (el instanceof HTMLElement) pinLabels.set(id, el)
  else pinLabels.delete(id)
}
const labels = new Map<string, HTMLElement>()
const transferLabels = new Map<string, HTMLElement>()
let labelsDirty = true
function bindLabel(id: string, el: unknown) {
  labelsDirty = true
  if (el instanceof HTMLElement) labels.set(id, el)
  else labels.delete(id)
}
function bindTransferLabel(id: string, el: unknown) {
  labelsDirty = true
  if (el instanceof HTMLElement) transferLabels.set(id, el)
  else transferLabels.delete(id)
}
function isTransferDimmed(edge: MapTransferEdge) {
  if (hoveredRoute.value) return hoveredRoute.value !== edge.id
  if (props.selectedZoneId)
    return edge.fromZoneId !== props.selectedZoneId && edge.toZoneId !== props.selectedZoneId
  return false
}
function enterTransferBadge(id: string, e: MouseEvent) {
  if (flight) return
  hover.value = null
  hoveredRoute.value = id
  const sandboxRect = canvas.value?.getBoundingClientRect()
  if (sandboxRect) {
    cardPosition.value = {
      left: Math.max(4, Math.min(width - 220, e.clientX - sandboxRect.left + 14)) + 'px',
      top: Math.max(4, Math.min(height - 134, e.clientY - sandboxRect.top + 14)) + 'px',
    }
  }
}
function leaveTransferBadge(id: string) {
  if (hoveredRoute.value === id) hoveredRoute.value = null
}
const camera = new PerspectiveCamera(fieldOfView)
const ray = new Raycaster()
const pointer = new Vector2()
let renderer: WebGLRenderer | undefined
let controls: OrbitControls | undefined
let world: ReturnType<typeof buildScene> | undefined
let observer: ResizeObserver | undefined
let frame = 0
let width = 0,
  height = 0
let focusZone: Zone | undefined
let flight: { start: number; from: Vector3; to: Vector3; origin: Vector3; target: Vector3 } | undefined

function fly(zone?: Zone, instant = false) {
  clearHover()
  focusZone = zone
  if (!controls || !width) return
  const p = projection.value
  const box = zone ? p.getZoneBounds(zone) : p.extent
  const target = new Vector3(box.x, world?.sampleTerrainHeight(box.x, box.z) ?? 0, box.z)
  const distance = Math.max(controls.minDistance, cameraDistance(box, camera.aspect))
  const to = target.clone().add(new Vector3(0, 1, 1).multiplyScalar(Math.SQRT1_2 * distance))
  flight = undefined
  flying.value = !instant
  if (instant) {
    controls.target.copy(target)
    camera.position.copy(to)
    controls.update()
  } else {
    flight = {
      start: performance.now(),
      from: camera.position.clone(),
      to,
      origin: controls.target.clone(),
      target,
    }
  }
}

function fitZone(zone: Zone) {
  fly(zone)
}
function fitAll() {
  fly()
}
defineExpose({ fitZone, fitAll })

let lastScreenAction = props.screenAction
function resize() {
  if (!canvas.value || !controls || !renderer) return
  width = canvas.value.clientWidth
  height = canvas.value.clientHeight
  labelsDirty = true
  if (!width || !height) return
  renderer.setSize(width, height, false)
  camera.aspect = width / height
  const { radius, extent } = projection.value
  controls.minDistance = radius * 0.12
  controls.maxDistance = Math.max(radius * 5, cameraDistance(extent, camera.aspect) * 1.15)
  controls.maxTargetRadius = radius * 1.05
  camera.near = radius * 0.001
  camera.far = controls.maxDistance + radius * 28
  camera.updateProjectionMatrix()
  // 切换全屏只更新投影，保留手动旋转、缩放和平移后的观察位置。
  const toggled = lastScreenAction !== props.screenAction
  lastScreenAction = props.screenAction
  if (toggled && !flight) clearHover()
  else fly(focusZone, !flight)
}

function stylePlots() {
  world?.style(props.zoneColors, props.filteredZoneIds, props.showDevices, props.selectedZoneId, hover.value)
}
function updateRoutes() {
  const hovered = props.transfers?.find((edge) => edge.id === hoveredRoute.value)
  if (!hovered || !props.filteredZoneIds.has(hovered.fromZoneId) || !props.filteredZoneIds.has(hovered.toZoneId)) {
    hoveredRoute.value = null
  }
  world?.showTransfers(props.transfers ?? [], props.filteredZoneIds)
  labelsDirty = true
  stylePlots()
  focusRoutes()
}
function focusRoutes() {
  world?.focusRoutes(props.selectedZoneId, hoveredRoute.value)
}
watch([() => props.selectedZoneId, hoveredRoute], focusRoutes)
watch([() => props.transfers, () => props.filteredZoneIds], updateRoutes)
function build() {
  if (!renderer) return
  const first = !world
  const next = buildScene(
    projection.value,
    props.zones,
    props.zoneOverlays,
    survey,
    Math.min(16, renderer.capabilities.getMaxAnisotropy()),
    props.transfers ?? [],
  )
  world?.dispose()
  world = next
  labelsDirty = true
  renderer.toneMappingExposure = lighting.exposure
  world.light(lighting)
  updateRoutes()
  if (first) resize()
}
async function loadTerrain() {
  if (!renderer) return
  request?.abort()
  const current = new AbortController()
  request = current
  terrainMode.value = 'loading'
  survey = null
  build()
  const result = await loadSurvey(projection.value, current, Math.min(4096, renderer.capabilities.maxTextureSize))
  if (current !== request || !renderer) return
  if (result) {
    survey = result
    try {
      build()
      if (controls) {
        const { x, z } = controls.target
        const delta = world!.sampleTerrainHeight(x, z) - controls.target.y
        controls.target.y += delta
        camera.position.y += delta
        if (flight) fly(focusZone)
      }
      terrainMode.value = 'satellite'
      return
    } catch {
      survey = null
    }
  }
  terrainMode.value = 'offline'
}
// 仅当实体发生变化时重建，轮询、筛选和着色不会反复分配几何体。
const entities = computed(() =>
  JSON.stringify(
    props.zones.map(({ id, land_use }) => {
      const data = props.zoneOverlays[id]
      return [
        id,
        land_use ?? 'PASTURE',
        data.totalHead,
        data.flockCount,
        data.hasWithholding,
        data.flocks.map(({ species, breed, quantity }) => [species, breed, quantity]),
        data.devices.map(({ product_type, online }) => [product_type, online]),
      ]
    }),
  ),
)
watch([projection, entities], ([next], [previous]) => {
  if (!renderer) return
  if (next !== previous) {
    void loadTerrain()
    resize()
  } else build()
})
watch(effectiveMode, (mode) => {
  const target = lightingPresets[mode]
  if (!world) lighting = target
  else transition = transitionLighting(lighting, target, performance.now())
})
watch(
  [
    () => props.zoneColors,
    () => props.filteredZoneIds,
    () => props.showDevices,
    () => props.selectedZoneId,
    hover,
  ],
  stylePlots,
)

const projected = new Vector3()
const projectedAhead = new Vector3()
const transferOffsets: ReadonlyArray<readonly [number, number]> = [
  [0, -28],
  [0, 26],
  [0, -50],
  [52, -24],
  [-52, -24],
  [0, 48],
  [56, 24],
  [-56, 24],
]
function projectLabels() {
  if (!world) return
  const occupied: { x: number; y: number; w: number; h: number }[] = []
  for (const pin of props.pins) {
    const el = pinLabels.get(pin.id)
    if (!el) continue
    const [x, z] = projection.value.project([pin.lng, pin.lat])
    projected.set(x, world.sampleTerrainHeight(x, z), z).project(camera)
    const left = (projected.x + 1) * width / 2
    const top = (1 - projected.y) * height / 2
    el.style.visibility = Math.abs(projected.z) <= 1 ? 'visible' : 'hidden'
    el.style.transform = `translate3d(${left - 14}px,${top - 34}px,0)`
  }
  const ordered = world.plots
    .slice()
    .sort(
      (a, b) =>
        Number(b.zone.id === props.selectedZoneId) - Number(a.zone.id === props.selectedZoneId) ||
        Number(!!b.boundary.wall) - Number(!!a.boundary.wall),
    )
  for (const { zone, anchor, group } of ordered) {
    const el = labels.get(zone.id)
    if (!el) continue
    projected.copy(anchor).add(group.position).project(camera)
    const x = ((projected.x + 1) * width) / 2,
      y = ((1 - projected.y) * height) / 2 - (zone.land_use === 'YARD' ? 40 : 23)
    const w = el.offsetWidth / 2
    const hidden =
      Math.abs(projected.z) > 1 ||
      x < w ||
      x > width - w ||
      y < 25 ||
      y > height - 25 ||
      occupied.some((rect) => Math.abs(x - rect.x) < w + rect.w + 5 && Math.abs(y - rect.y) < 45)
    el.style.visibility = hidden ? 'hidden' : 'visible'
    if (!hidden) {
      occupied.push({ x, y, w, h: 20 })
      el.style.transform = 'translate3d(' + Math.round(x - w) + 'px,' + Math.round(y - 20) + 'px,0)'
    }
  }
  const orderedTransfers = world.transferAnchors
    .slice()
    .sort((a, b) => Number(b.edge.id === hoveredRoute.value) - Number(a.edge.id === hoveredRoute.value))
  for (const { edge, anchor, ahead } of orderedTransfers) {
    const el = transferLabels.get(edge.id)
    if (!el) continue
    projected.copy(anchor).project(camera)
    projectedAhead.copy(ahead).project(camera)
    const ax = ((projected.x + 1) * width) / 2,
      ay = ((1 - projected.y) * height) / 2
    const bx = ((projectedAhead.x + 1) * width) / 2,
      by = ((1 - projectedAhead.y) * height) / 2
    const w = Math.max(44, el.offsetWidth / 2)
    const h = 15
    if (Math.abs(projected.z) > 1) {
      el.style.visibility = 'hidden'
      continue
    }
    let placed: [number, number] | null = null
    for (const [ox, oy] of transferOffsets) {
      const cx = ax + ox,
        cy = ay + oy
      if (cx < w + 8 || cx > width - w - 8 || cy < 22 || cy > height - 64) continue
      const collides = occupied.some(
        (rect) => Math.abs(cx - rect.x) < w + rect.w + 6 && Math.abs(cy - rect.y) < h + rect.h + 4,
      )
      if (!collides) {
        placed = [cx, cy]
        break
      }
    }
    if (!placed) {
      el.style.visibility = 'hidden'
      continue
    }
    occupied.push({ x: placed[0], y: placed[1], w, h })
    const heading = Math.atan2(by - ay, bx - ax)
    el.style.visibility = 'visible'
    el.style.setProperty('--heading', heading.toFixed(3) + 'rad')
    el.style.transform = 'translate3d(' + Math.round(placed[0] - w) + 'px,' + Math.round(placed[1] - h) + 'px,0)'
  }
}

function draw(time: number) {
  if (!renderer || !controls || !world) return
  if (transition) {
    lighting = transition(time)
    world.light(lighting)
    renderer.toneMappingExposure = lighting.exposure
    if (lighting === lightingPresets[effectiveMode.value]) transition = undefined
  }
  if (flight) {
    const f = flight
    const progress = Math.min(1, (time - f.start) / 650)
    const ease = progress * progress * (3 - 2 * progress)
    camera.position.lerpVectors(f.from, f.to, ease)
    controls.target.lerpVectors(f.origin, f.target, ease)
    if (progress >= 1) {
      flight = undefined
      flying.value = false
    }
  }
  controls.autoRotate = orbit.value && !flight
  const moved = controls.update(Math.min(0.1, (time - lastFrame) / 1000))
  lastFrame = time
  const floor = world.sampleTerrainHeight(camera.position.x, camera.position.z) + projection.value.radius * 0.015
  if (camera.position.y < floor) {
    camera.position.y = floor
    camera.lookAt(controls.target)
    labelsDirty = true
  }
  world.animate(time, width, height, camera.position.distanceTo(controls.target))
  renderer.render(world.scene, camera)
  if (moved || labelsDirty) {
    projectLabels()
    labelsDirty = false
  }
  ready.value = true
  frame = requestAnimationFrame(draw)
}

function pick(e: PointerEvent) {
  if (!canvas.value || !world || !width || !height) return
  const rect = canvas.value.getBoundingClientRect()
  pointer.set(((e.clientX - rect.left) / width) * 2 - 1, 1 - ((e.clientY - rect.top) / height) * 2)
  ray.setFromCamera(pointer, camera)
  for (const hit of ray.intersectObjects(world.targets, true)) {
    // 牛羊模型异步替换，拾取始终绑定到稳定的畜群容器。
    let target = world.hits.get(hit.object)
    for (let parent = hit.object.parent; !target && parent; parent = parent.parent) {
      target = world.hits.get(parent)
    }
    if (!target) continue
    if (
      target.flock
        ? props.filteredZoneIds.has(target.zone.id)
        : pointInPolygon([hit.point.x, hit.point.z], projection.value.rings.get(target.zone.id)!)
    )
      return target
  }
}
let down: { id: number; x: number; y: number } | undefined
function clearHover() {
  hover.value = null
  hoveredRoute.value = null
}
function begin(e: PointerEvent) {
  down = e.isPrimary && e.button === 0 ? { id: e.pointerId, x: e.clientX, y: e.clientY } : undefined
  clearHover()
}
function move(e: PointerEvent) {
  if (down && Math.hypot(e.clientX - down.x, e.clientY - down.y) > 6) down = undefined
  if (e.pointerType !== 'mouse' || e.buttons || flight) return
  const target = pick(e)
  hoveredRoute.value = world?.routeAt(camera, pointer.x, pointer.y, !target?.flock) ?? null
  hover.value = hoveredRoute.value ? null : (target?.zone.id ?? null)
  if (hover.value || hoveredRoute.value) positionCard(e)
}
function positionCard(e: PointerEvent, zoneId?: string) {
  if (!canvas.value || flight) return
  if (zoneId) {
    hover.value = zoneId
    hoveredRoute.value = null
  }
  const rect = canvas.value.getBoundingClientRect()
  cardPosition.value = {
    left: Math.max(4, Math.min(width - 220, e.clientX - rect.left + 15)) + 'px',
    top: Math.max(4, Math.min(height - 140, e.clientY - rect.top + 15)) + 'px',
  }
}
function end(e: PointerEvent) {
  if (!down || down.id !== e.pointerId) return
  down = undefined
  const target = pick(e)
  const route = world?.routeAt(camera, pointer.x, pointer.y, !target?.flock)
  if (route) emit('open-transfer', route)
  else if (!target) emit('blank-click')
  else if (target.flock) emit('open-flocks', target.zone)
  else emit('choose-zone', target.zone)
}
function interrupt() {
  orbit.value = false
  flight = undefined
  flying.value = false
  focusZone = undefined
  clearHover()
}
function dispose() {
  request?.abort()
  request = undefined
  survey = null
  cancelAnimationFrame(frame)
  observer?.disconnect()
  controls?.removeEventListener('start', interrupt)
  controls?.dispose()
  world?.dispose()
  renderer?.dispose()
  if (renderer && !renderer.getContext().isContextLost()) renderer.forceContextLoss()
  renderer = world = controls = undefined
  labels.clear()
  transferLabels.clear()
}
function fallback() {
  failed.value = true
  dispose()
}
onMounted(async () => {
  const { WebGLRenderer } = await import('three')
  const el = canvas.value
  if (!el) return
  try {
    const context = el.getContext('webgl2', { antialias: true, alpha: false })
    if (!context || context.isContextLost()) return fallback()
    renderer = new WebGLRenderer({ canvas: el, context, antialias: true })
    renderer.toneMapping = ACESFilmicToneMapping
    renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2))
    renderer.shadowMap.enabled = true
    renderer.shadowMap.type = PCFShadowMap
    controls = new OrbitControls(camera, el)
    controls.autoRotateSpeed = 0.55
    controls.enableDamping = true
    controls.screenSpacePanning = false
    controls.maxPolarAngle = Math.PI * 0.445
    controls.minPolarAngle = 0.08
    controls.addEventListener('start', interrupt)
    focusZone = props.zones.find((zone) => zone.id === props.selectedZoneId)
    void loadTerrain()
    observer = new ResizeObserver(resize)
    observer.observe(el)
    draw(performance.now())
  } catch (error) {
    console.warn(error)
    fallback()
  }
})
onUnmounted(dispose)
</script>

<template>
  <section class="sandbox" :class="{ immersive }" data-testid="map3d-view" :data-lighting="effectiveMode">
    <div v-if="failed" class="unavailable float-panel" data-testid="map3d-unavailable" role="status">
      {{ t('map3dUnavailable') }}
      <button type="button" data-testid="map3d-fallback-btn" @click="emit('fallback')">
        {{ t('map3dBack') }}
      </button>
    </div>
    <template v-else>
      <canvas
        ref="canvas"
        data-testid="map3d-canvas"
        :data-ready="ready"
        :data-terrain="terrainMode"
        :data-hovered-route="hoveredRoute"
        :data-flying="flying"
        :aria-label="t('map3dView')"
        :class="{ pickable: hover || hoveredRoute }"
        @pointerdown="begin"
        @wheel="orbit = false"
        @pointermove="move"
        @pointerup="end"
        @pointercancel="down = undefined"
        @pointerleave="clearHover"
        @webglcontextlost.prevent="fallback"
      />
      <template v-for="zone in zones" :key="zone.id">
        <div
          v-if="showLabels && projection.rings.has(zone.id) && (filteredZoneIds.has(zone.id) || zone.id === selectedZoneId)"
          :ref="(el) => bindLabel(zone.id, el)"
          class="tag"
          :class="{ chosen: zone.id === selectedZoneId }"
          :style="{ '--tone': zoneColors[zone.id] }"
          :data-testid="'map3d-label-' + zone.id"
          @pointermove="positionCard($event, zone.id)"
          @pointerleave="clearHover"
        >
          <button type="button" :data-testid="'map3d-zone-' + zone.id" @click="emit('choose-zone', zone)">
            <span>{{ zone.name }}</span>
            <small v-if="zoneOverlays[zone.id].pendingZones.length">
              {{ t('mapPending', { zone: zoneOverlays[zone.id].pendingZones.join('、') }) }}
            </small>
            <b v-if="zoneOverlays[zone.id].hasWithholding" :title="t('whpMapTooltipTitle')">{{
              t('map3dWarning')
            }}</b>
          </button>
          <button
            v-if="zoneOverlays[zone.id].flockCount"
            type="button"
            class="heads"
            :data-testid="'map3d-flocks-' + zone.id"
            :aria-label="t('mapZoneFlocksModalTitle', { name: zone.name })"
            @click="emit('open-flocks', zone)"
          >
            {{ zoneOverlays[zone.id].totalHead.toLocaleString() }} {{ t('headUnit') }}
          </button>
          <ZoneTaskBadge
            v-if="canReadTasks && zoneOverlays[zone.id].openTaskCount > 0"
            :zone="zoneOverlays[zone.id]"
            :data-testid="'map3d-tasks-' + zone.id"
            @click.stop="emit('open-tasks', zone)"
          />
        </div>
      </template>
      <template v-for="edge in visibleTransfers" :key="'tr-' + edge.id">
        <button
          :ref="(el) => bindTransferLabel(edge.id, el)"
          type="button"
          class="transfer-tag"
          :class="{
            'is-camera': edge.isCamera,
            'is-active': hoveredRoute === edge.id,
            'is-dimmed': isTransferDimmed(edge),
          }"
          :data-testid="'map3d-transfer-label-' + edge.id"
          :title="
            t('map3dTransferTitle', {
              flock: edge.transfer.flock_name,
              from: edge.fromZoneName,
              to: edge.toZoneName,
            })
          "
          @mouseenter="enterTransferBadge(edge.id, $event)"
          @mouseleave="leaveTransferBadge(edge.id)"
          @focus="hoveredRoute = edge.id"
          @blur="leaveTransferBadge(edge.id)"
          @click.stop="emit('open-transfer', edge.id)"
        >
          <span class="transfer-dot" aria-hidden="true" />
          <span class="transfer-arrow" aria-hidden="true"><IconGlyph name="arrowRight" :size="11" /></span>
          <span class="transfer-text">{{
            edge.displayHeadcount != null
              ? t('map3dTransferBadge', { n: edge.displayHeadcount })
              : t('map3dTransferBadgeNoCount')
          }}</span>
        </button>
      </template>
      <aside v-if="transferCard" class="tip float-panel" :style="cardPosition" data-testid="map3d-transfer-hover">
        <strong>{{ transferCard.transfer.flock_name }}</strong>
        <span>{{ transferCard.fromZoneName }} → {{ transferCard.toZoneName }}</span>
        <span class="tip-meta">
          <template v-if="transferCard.displayHeadcount != null"
            >{{ t('mapTransferCount', { n: transferCard.displayHeadcount }) }} · </template
          >{{ t(transferCard.isCamera ? 'mapCameraVerified' : transferCard.transfer.source_ref_type === 'FARM_TASK' ? 'mapTaskMove' : 'mapManualTransfer') }}
        </span>
      </aside>
      <aside v-else-if="card" class="tip float-panel" :style="cardPosition" data-testid="map3d-hover">
        <strong>{{ card.name }}</strong>
        <span
          >{{ card.areaText || t('areaPending') }} ·
          {{
            card.restDays != null ? t('mapRestDays', { n: card.restDays }) : card.totalHead + ' ' + t('headUnit')
          }}</span
        >
        <span v-if="canReadTasks && card.openTaskCount > 0" :class="{ overdue: card.overdueTaskCount > 0 }">
          {{ t('mapTaskSummary', { open: card.openTaskCount, overdue: card.overdueTaskCount }) }}
        </span>
        <span v-if="card.hasWithholding"
          ><b>{{ t('map3dWarning') }}</b> {{ t('mapFlockColWhp') }}</span
        >
      </aside>
      <template v-if="showPins">
        <span v-for="pin in pins" :key="pin.id" :ref="el => bindPin(pin.id, el)" class="pin3d"
          :style="{ background: pinStyles[pin.pin_type].color }" :data-testid="'map3d-pin-' + pin.id"
          :title="t('mapPin_' + pin.pin_type) + ' · ' + pin.name">{{ pinStyles[pin.pin_type].symbol }}</span>
      </template>
      <small v-if="!immersive" class="credits" data-testid="map3d-source">{{ t('map3dSource_' + terrainMode) }}</small>
      <div
        class="tools lighting float-panel"
        role="group"
        data-testid="map3d-lighting-toggle"
        :aria-label="t('map3dLighting')"
        @mouseenter="refreshClock"
        @focusin="refreshClock"
      >
        <button v-if="immersive" type="button" data-testid="map3d-reset-btn" :title="t('map3dReset')" :aria-label="t('map3dReset')"
          @click="orbit = false; fitAll()"><IconGlyph name="home" :size="18" /></button>
        <button
          v-for="mode in modes"
          :key="mode"
          type="button"
          :data-testid="'map3d-lighting-' + mode"
          :aria-pressed="lightingMode === mode"
          :title="mode === 'auto' ? clockHint : undefined"
          @click="emit('update:lightingMode', mode)"
        >
          {{ t('map3d_' + mode) }}
        </button>
        <button v-if="immersive" type="button" data-testid="map3d-orbit" :aria-pressed="orbit" @click="toggleOrbit">
          {{ t('mapOrbit') }}
        </button>
      </div>
      <button v-if="immersive" class="hud-exit float-panel" type="button" data-testid="map3d-fullscreen-btn"
        aria-pressed="true" @click="emit('toggle-fullscreen')">{{ t('exitFullscreen') }} (Esc)</button>
      <div class="tools layers float-panel">
        <template v-if="immersive">
          <button type="button" data-testid="hud-2d" @click="emit('switch-map')">2D</button>
          <button type="button" data-testid="hud-3d" aria-pressed="true" disabled>3D</button>
          <button type="button" data-testid="map3d-labels" :aria-pressed="showLabels" @click="showLabels = !showLabels">
            {{ t('mapLabels') }}
          </button>
          <button type="button" data-testid="map3d-flows" :aria-pressed="showTransfers"
            @click="emit('update:showTransfers', !showTransfers)">{{ t('mapFlows') }}</button>
        </template>
        <button type="button" data-testid="map3d-pins" :aria-pressed="showPins" @click="showPins = !showPins">
          {{ t('mapPins') }}
        </button>
        <button
          type="button"
          data-testid="map3d-devices-btn"
          :title="t('mapDeviceLayerOff')"
          :aria-label="t('mapDeviceLayerOff')"
          :aria-pressed="showDevices"
          @click="emit('update:showDevices', !showDevices)"
        >
          <span v-if="immersive">{{ t('mapDeviceLayerOff') }}</span>
          <IconGlyph v-else name="devices" :size="18" />
        </button>
        <button
          type="button"
          v-if="!immersive" data-testid="map3d-reset-btn"
          :title="t('map3dReset')"
          :aria-label="t('map3dReset')"
          @click="fitAll"
        >
          <IconGlyph name="home" :size="18" />
        </button>
        <button
          type="button"
          v-if="!immersive" data-testid="map3d-fullscreen-btn"
          :title="t(screenAction)"
          :aria-label="t(screenAction)"
          :aria-pressed="screenAction === 'exitFullscreen'"
          @click="emit('toggle-fullscreen')"
        >
          <IconGlyph :name="screenAction" :size="18" />
        </button>
      </div>
    </template>
  </section>
</template>

<style scoped>
.sandbox {
  position: absolute;
  inset: 0 var(--right-inset, 0px) 0 0;
  overflow: hidden;
  background: var(--bg-canvas);
  z-index: 1;
}
canvas {
  display: block;
  width: 100%;
  height: 100%;
  touch-action: none;
  cursor: grab;
}
canvas.pickable,
button {
  cursor: pointer;
}
canvas:active {
  cursor: grabbing;
}
button {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  min-width: 40px;
  min-height: 40px;
  padding: 0 9px;
  color: inherit;
  background: transparent;
  border: 0;
  border-radius: 8px;
  font: inherit;
  font-weight: 600;
}
.tools,
.tag {
  display: flex;
  align-items: center;
}
.tools,
.tip,
.unavailable {
  position: absolute;
  font-size: 13px;
  color: var(--ink);
}
.tools {
  right: 14px;
  bottom: 14px;
  padding: 4px;
  gap: 4px;
}
.tools.lighting {
  top: var(--controls-top, 72px);
  right: 12px;
  bottom: auto;
  gap: 0;
  z-index: 3;
}
.pin3d {
  position: absolute; top: 0; left: 0; visibility: hidden; width: 28px; height: 28px;
  display: grid; place-items: center; border: 2px solid white; border-radius: 50%;
  color: white; font: bold 19px/1 sans-serif; box-shadow: 0 2px 8px #0007; pointer-events: none;
}
.pin3d::after { content: ''; position: absolute; top: 100%; border: 6px solid transparent; border-top: 8px solid white; }
.immersive .tools, .hud-exit {
  background: color-mix(in srgb, var(--bg-elevated) 80%, transparent);
  backdrop-filter: blur(18px);
  border: 1px solid var(--border-default);
  border-radius: var(--radius-card);
  z-index: 4;
}
.hud-exit { position: absolute; right: 16px; top: 16px; padding: 4px 14px; color: var(--ink); font-size: 13px; min-height: 48px; }
.immersive .layers [aria-pressed='true'] { background: var(--brand-accent-soft); color: var(--brand-accent); opacity: 1; }
.immersive .layers { left: 16px; top: 16px; right: auto; bottom: auto; max-width: calc(100% - 190px); flex-wrap: wrap; }
.immersive .lighting { top: auto; right: auto; left: 50%; transform: translateX(-50%); bottom: 20px; white-space: nowrap; max-width: 96%; overflow: auto; }
button:hover {
  background: var(--brand-accent-soft);
}
.tools [aria-pressed='true'],
.unavailable button {
  background: var(--action-primary);
  color: var(--action-text);
}
.tag {
  position: absolute;
  top: 0;
  left: 0;
  visibility: hidden;
  height: 40px;
  font-size: 12px;
  color: white;
  isolation: isolate;
  white-space: nowrap;
}
.tag::before {
  content: '';
  position: absolute;
  inset: 6px 0;
  border-radius: 14px;
  z-index: -1;
  background: #162623b8;
  backdrop-filter: blur(8px);
  border: 1px solid #ffffff50;
  box-shadow: 0 2px 6px #1117;
}
.tag button {
  padding: 0 7px;
  gap: 4px;
  border-radius: 14px;
}
.tag button:hover {
  background: none;
}
.tag .zone-task-badge {
  padding: 0 3px 0 0;
}
.tip .overdue {
  color: var(--warning);
  font-weight: 600;
}
.credits {
  position: absolute;
  bottom: 0;
  left: 0;
  background: #141c1ca8;
  color: white;
  font-size: 10px;
  line-height: 15px;
  padding: 0 7px;
  pointer-events: none;
}
.tag span {
  max-width: 125px;
  overflow: hidden;
  text-overflow: ellipsis;
}
.tag button:first-child:before {
  content: '';
  width: 9px;
  height: 9px;
  background: var(--tone);
  border-radius: 3px;
}
.heads {
  padding-left: 0;
  font-variant-numeric: tabular-nums;
  color: #e3ffe5;
}
.chosen::before,
.tag:hover::before {
  outline: 1px solid white;
}
b {
  background: #be123c;
  color: white;
  border-radius: 5px;
  padding: 1px 4px;
}
.tip {
  display: grid;
  gap: 4px;
  pointer-events: none;
  padding: 11px 14px;
  max-width: 215px;
  overflow-wrap: anywhere;
  z-index: 4;
}
.tip-meta {
  font-size: 11px;
  opacity: 0.78;
}
.transfer-tag {
  position: absolute;
  top: 0;
  left: 0;
  visibility: hidden;
  min-width: 0;
  min-height: 28px;
  height: 28px;
  padding: 0 9px;
  gap: 5px;
  border-radius: 999px;
  font-size: 11px;
  font-weight: 700;
  line-height: 1;
  white-space: nowrap;
  color: #fef3c7;
  background: rgba(32, 22, 9, 0.86);
  backdrop-filter: blur(8px);
  border: 1px solid rgba(251, 191, 36, 0.78);
  box-shadow: 0 3px 10px rgba(0, 0, 0, 0.34);
  transition: opacity 0.16s ease, border-color 0.16s ease, box-shadow 0.16s ease;
  z-index: 2;
}
.transfer-tag:hover,
.transfer-tag.is-active {
  background: rgba(45, 30, 11, 0.94);
  border-color: #fde68a;
  box-shadow: 0 0 0 2px rgba(251, 191, 36, 0.35), 0 4px 12px rgba(0, 0, 0, 0.42);
  z-index: 3;
}
.transfer-tag.is-camera {
  color: #d1fae5;
  background: rgba(11, 32, 26, 0.88);
  border-color: rgba(52, 211, 153, 0.8);
}
.transfer-tag.is-camera:hover,
.transfer-tag.is-camera.is-active {
  background: rgba(13, 44, 35, 0.95);
  border-color: #a7f3d0;
  box-shadow: 0 0 0 2px rgba(52, 211, 153, 0.32), 0 4px 12px rgba(0, 0, 0, 0.42);
}
.transfer-tag.is-dimmed {
  opacity: 0.3;
}
.transfer-dot {
  width: 6px;
  height: 6px;
  border-radius: 999px;
  background: #fbbf24;
  box-shadow: 0 0 0 0 rgba(251, 191, 36, 0.7);
  animation: transfer-pulse 1.8s ease-out infinite;
  flex-shrink: 0;
}
.transfer-tag.is-camera .transfer-dot {
  background: #34d399;
  box-shadow: 0 0 0 0 rgba(52, 211, 153, 0.7);
}
.transfer-arrow {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  transform: rotate(var(--heading, 0rad));
  color: #fcd34d;
  flex-shrink: 0;
}
.transfer-tag.is-camera .transfer-arrow {
  color: #6ee7b7;
}
.transfer-text {
  font-variant-numeric: tabular-nums;
}
@keyframes transfer-pulse {
  0% {
    box-shadow: 0 0 0 0 rgba(251, 191, 36, 0.75);
  }
  70% {
    box-shadow: 0 0 0 6px rgba(251, 191, 36, 0);
  }
  100% {
    box-shadow: 0 0 0 0 rgba(251, 191, 36, 0);
  }
}
.unavailable {
  top: 50%;
  left: 50%;
  transform: translate(-50%, -50%);
  padding: 22px;
  display: grid;
  gap: 16px;
  text-align: center;
}
</style>
