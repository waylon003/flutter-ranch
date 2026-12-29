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
import type { MapTransferEdge, ZoneOverlayData } from '../map/types'
import { cameraDistance, createProjection, fieldOfView } from './projection'
import { buildScene, type LightingMode } from './sceneBuilder'
import { loadSurvey, type Survey } from './terrain'
import { pointInPolygon } from '../zoneColors'

const props = defineProps<{
  zones: Zone[]
  zoneColors: Record<string, string>
  zoneOverlays: Record<string, ZoneOverlayData>
  selectedZoneId: string | null
  showDevices: boolean
  home: Point
  filteredZoneIds: Set<string>
  lightingMode: LightingMode
  screenAction: 'fullscreen' | 'exitFullscreen'
  transfers?: MapTransferEdge[]
}>()
const emit = defineEmits<{
  'choose-zone': [zone: Zone]
  'open-flocks': [zone: Zone]
  'open-transfer': [id: string]
  'blank-click': []
  'update:lightingMode': [mode: LightingMode]
  'update:showDevices': [show: boolean]
  'toggle-fullscreen': []
  fallback: []
}>()
const { t } = useI18n()
const modes = ['day', 'dusk', 'night'] as const
const canvas = ref<HTMLCanvasElement>()
const failed = ref(false)
const ready = ref(false)
const terrainMode = ref<'loading' | 'satellite' | 'offline'>('loading')
let request: AbortController | undefined
let survey: Survey | null = null
const exposure = { day: 1.05, dusk: 1.12, night: 0.95 }
const flying = ref(false)
const hover = ref<string | null>(null)
const hoveredRoute = ref<string | null>(null)
const transferCard = computed(() => props.transfers?.find((edge) => edge.id === hoveredRoute.value))
const card = computed(() => (hover.value ? props.zoneOverlays[hover.value] : null))
const cardPosition = ref({ left: '0px', top: '0px' })
const projection = computed(() => createProjection(props.zones, props.home))
const labels = new Map<string, HTMLElement>()
let labelsDirty = true
function bindLabel(id: string, el: unknown) {
  labelsDirty = true
  if (el instanceof HTMLElement) labels.set(id, el)
  else labels.delete(id)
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
  )
  world?.dispose()
  world = next
  labelsDirty = true
  renderer.toneMappingExposure = exposure[props.lightingMode]
  world.light(props.lightingMode)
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
    props.zones.map(({ id }) => {
      const data = props.zoneOverlays[id]
      return [
        id,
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
watch(
  () => props.lightingMode,
  (mode) => {
    if (renderer) renderer.toneMappingExposure = exposure[mode]
    world?.light(mode)
    stylePlots()
  },
)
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
function projectLabels() {
  if (!world) return
  const occupied: { x: number; y: number; w: number }[] = []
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
      occupied.push({ x, y, w })
      el.style.transform = 'translate3d(' + Math.round(x - w) + 'px,' + Math.round(y - 20) + 'px,0)'
    }
  }
}

function draw(time: number) {
  if (!renderer || !controls || !world) return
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
  const moved = controls.update()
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
  if (hover.value || hoveredRoute.value)
    cardPosition.value = {
      left: Math.max(4, Math.min(width - 212, e.offsetX + 15)) + 'px',
      top: Math.max(4, Math.min(height - 126, e.offsetY + 15)) + 'px',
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
  <section class="sandbox" data-testid="map3d-view" :data-lighting="lightingMode">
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
        @pointermove="move"
        @pointerup="end"
        @pointercancel="down = undefined"
        @pointerleave="clearHover"
        @webglcontextlost.prevent="fallback"
      />
      <template v-for="zone in zones" :key="zone.id">
        <div
          v-if="projection.rings.has(zone.id) && (filteredZoneIds.has(zone.id) || zone.id === selectedZoneId)"
          :ref="(el) => bindLabel(zone.id, el)"
          class="tag"
          :class="{ chosen: zone.id === selectedZoneId }"
          :style="{ '--tone': zoneColors[zone.id] }"
          :data-testid="'map3d-label-' + zone.id"
        >
          <button type="button" :data-testid="'map3d-zone-' + zone.id" @click="emit('choose-zone', zone)">
            <span>{{ zone.name }}</span>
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
        </div>
      </template>
      <aside v-if="transferCard" class="tip float-panel" :style="cardPosition" data-testid="map3d-transfer-hover">
        <strong>{{ transferCard.transfer.flock_name }}</strong>
        <span>{{ transferCard.fromZoneName }} → {{ transferCard.toZoneName }}</span>
      </aside>
      <aside v-else-if="card" class="tip float-panel" :style="cardPosition" data-testid="map3d-hover">
        <strong>{{ card.name }}</strong>
        <span
          >{{ card.areaText || t('areaPending') }} ·
          {{
            card.restDays != null ? t('mapRestDays', { n: card.restDays }) : card.totalHead + ' ' + t('headUnit')
          }}</span
        >
        <span v-if="card.hasWithholding"
          ><b>{{ t('map3dWarning') }}</b> {{ t('mapFlockColWhp') }}</span
        >
      </aside>
      <small class="credits" data-testid="map3d-source">{{ t('map3dSource_' + terrainMode) }}</small>
      <div class="tools float-panel">
        <div role="group" data-testid="map3d-lighting-toggle" :aria-label="t('map3dLighting')">
          <button
            v-for="mode in modes"
            :key="mode"
            type="button"
            :data-testid="'map3d-lighting-' + mode"
            :aria-pressed="lightingMode === mode"
            @click="emit('update:lightingMode', mode)"
          >
            {{ t('map3d_' + mode) }}
          </button>
        </div>
        <button
          type="button"
          data-testid="map3d-devices-btn"
          :title="t('mapDeviceLayerOff')"
          :aria-label="t('mapDeviceLayerOff')"
          :aria-pressed="showDevices"
          @click="emit('update:showDevices', !showDevices)"
        >
          <IconGlyph name="devices" :size="18" />
        </button>
        <button
          type="button"
          data-testid="map3d-reset-btn"
          :title="t('map3dReset')"
          :aria-label="t('map3dReset')"
          @click="fitAll"
        >
          <IconGlyph name="home" :size="18" />
        </button>
        <button
          type="button"
          data-testid="map3d-fullscreen-btn"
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
  background: #c4dfea;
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
.tools > div,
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
.tools > div {
  border-right: 1px solid var(--border-default);
  padding-right: 4px;
}
button:hover {
  background: var(--brand-accent-soft);
}
.tools [aria-pressed='true'],
.unavailable button {
  background: #135d50;
  color: white;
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
  max-width: 200px;
  overflow-wrap: anywhere;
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
