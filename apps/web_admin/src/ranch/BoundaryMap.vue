<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, reactive, ref, watch } from 'vue'
import { NButton, NInput, NInputNumber, NTooltip } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { formatDisplayDate } from './date'
import IconGlyph from './IconGlyph.vue'
import { boundaryIssue, distance, project, unproject } from './geometry'
import { configured, geocode, loadMaps, observeFailure } from './maps'
import { flockFrame, flockPoints, interpolate, sharedGate } from './map/replay'
import type { MapTransferEdge, ZoneOverlayData } from './map/types'
import { ZONE_PALETTE, hexAlpha, pointInPolygon, visualCenter, zoneColor } from './zoneColors'
import type { Point, Zone } from './workspace'

const props = defineProps<{
  home: Point
  initialZoom: number
  points: Point[]
  others: Zone[]
  editing: boolean
  canvas?: boolean
  drawer?: boolean
  pin?: Point
  locator?: boolean
  movable?: boolean
  selectedZone?: Zone
  zoneColors?: Record<string, string>
  deviceCounts?: Record<string, number>
  commandMode?: boolean
  allZones?: Zone[]
  zoneOverlays?: Record<string, ZoneOverlayData>
  transfers?: MapTransferEdge[]
  hoveredTransfer?: string | null
  canDragTransfer?: boolean
  rightInset?: number
  showDseLabels?: boolean
}>()

const emit = defineEmits<{
  pin: [point: Point]
  choose: [zone: Zone]
  change: [points: Point[], continuing?: boolean]
  'drop-transfer': [payload: { fromZoneId: string; toZoneId: string }]
  'hover-transfer': [id: string | null]
  'select-transfer': [transfer: MapTransferEdge]
}>()

const { t, locale } = useI18n()

function flockBubbleTitle(name: string, overlay: ZoneOverlayData): string {
  const base = props.canDragTransfer
    ? t('mapFlockBadgeTitle', { name, head: overlay.totalHead })
    : `${name} · ${overlay.totalHead} ${t('headUnit')}`
  if (!overlay.hasWithholding) return base
  const whpSummary = overlay.withholdingFlocks
    .map(wf => `${wf.name}: ${t('whpUntil', { date: formatDisplayDate(wf.withholdingUntil, locale.value) })}`)
    .join('; ')
  return `${base} · W ${whpSummary}`
}
const fullscreen = ref(false)
const layerOpen = ref(false)
const screenAction = computed(() => (fullscreen.value ? 'exitFullscreen' : 'fullscreen'))
const dock = ref<HTMLElement>()

function handleKeydown(e: KeyboardEvent) {
  if (e.key !== 'Escape') return
  if (dragState.active) {
    cancelBubbleDrag()
    return
  }
  if (layerOpen.value) layerOpen.value = false
  else if (vertex.value !== -1) vertex.value = -1
  else fullscreen.value = false
}

const view = ref<HTMLDivElement>()
const tile = ref<HTMLDivElement>()
const width = ref(1)
const height = ref(1)
const center = ref<Point>(props.home)
const zoom = ref(15)
const scale = computed(() => 256 * 2 ** zoom.value)
const origin = computed(() => project(center.value))
const grid = ref(!configured)
type MapFailure = 'auth' | 'load' | 'script-timeout' | 'tiles-timeout'
const failure = ref<MapFailure>()
const loading = ref(configured)
const invalid = computed(() => props.points.length >= 3 && !!boundaryIssue(props.points))
const layer = ref('satellite')
const address = ref('')
const locationError = ref(false)
const vertex = ref(-1)
const coords = ref<[number | '', number | '']>(['', ''])

const tacticalReadOnly = computed(() => !!props.commandMode && !props.editing)

const tacticalZones = computed(() => {
  if (!tacticalReadOnly.value) return []
  return props.allZones ?? [...props.others, ...(props.selectedZone ? [props.selectedZone] : [])]
})

const allZoneIds = computed(() => {
  if (props.allZones?.length) return props.allZones.map(z => z.id)
  return [...props.others.map(z => z.id), ...(props.selectedZone ? [props.selectedZone.id] : [])]
})

function colorFor(zoneId?: string): string {
  if (!zoneId) return ZONE_PALETTE[props.others.length % ZONE_PALETTE.length]
  return props.zoneColors?.[zoneId] ?? zoneColor(zoneId, allZoneIds.value)
}

const currentColor = computed(() => colorFor(props.selectedZone?.id))

const legacyZones = computed(() => {
  if (tacticalReadOnly.value) return []
  return props.others.flatMap(z => {
    const ring = z.boundary_geojson?.coordinates[0].slice(0, -1)
    if (!ring?.length) return []
    const count = props.deviceCounts?.[z.id] ?? 0
    return [{
      z,
      at: screen(visualCenter(ring)),
      color: colorFor(z.id),
      count,
      badgeText: count > 99 ? '99+' : String(count),
    }]
  })
})

const selectedBadge = computed(() => {
  if (tacticalReadOnly.value || props.editing || !props.selectedZone || props.points.length < 3) return null
  const count = props.deviceCounts?.[props.selectedZone.id] ?? 0
  return {
    z: props.selectedZone,
    at: screen(visualCenter(props.points)),
    color: currentColor.value,
    count,
    badgeText: count > 99 ? '99+' : String(count),
  }
})

interface Playback {
  edge: MapTransferEdge
  gate: Point
  shared: boolean
  start: Point[]
  end: Point[]
  fromHead: number
  toHead: number
}

const playback = ref<Playback | null>(null)
const progress = ref(0)
let frameId = 0
function stopReplay() {
  cancelAnimationFrame(frameId)
  playback.value = null
}
function replay(edge: MapTransferEdge) {
  stopReplay()
  const ring = (id: string) => tacticalZones.value.find(z => z.id === id)?.boundary_geojson?.coordinates[0]
  const from = ring(edge.fromZoneId)
  const to = ring(edge.toZoneId)
  if (!from || !to || !tacticalReadOnly.value) return
  fitPoints([...from, ...to])
  const shared = sharedGate(from, to)
  const gate = shared ?? interpolate(edge.fromPoint, edge.toPoint, 0.5)
  const count = Math.min(40, Math.max(1, edge.displayHeadcount ?? 12))
  playback.value = {
    edge, gate, shared: !!shared,
    start: flockPoints(edge.fromPoint, gate, from, count),
    end: flockPoints(edge.toPoint, gate, to, count),
    fromHead: props.zoneOverlays?.[edge.fromZoneId]?.totalHead ?? 0,
    toHead: props.zoneOverlays?.[edge.toZoneId]?.totalHead ?? 0,
  }
  emit('hover-transfer', null)
  progress.value = 0
  const start = performance.now()
  function tick(now: number) {
    progress.value = Math.min(1, Math.max(0, (now - start) / 2500))
    if (progress.value === 1) stopReplay()
    else frameId = requestAnimationFrame(tick)
  }
  frameId = requestAnimationFrame(tick)
}

watch(tacticalReadOnly, enabled => {
  if (!enabled) stopReplay()
})
const focusEdge = computed(() => playback.value?.edge ?? props.transfers?.find(e => e.id === props.hoveredTransfer))
const replayFrame = computed(() => {
  const state = playback.value
  if (!state) return null
  const { dots, fraction } = flockFrame(state.start, state.end, state.gate, progress.value)
  const size = state.edge.displayHeadcount
  const counts: Record<string, number> = {}
  if (size != null) {
    const moved = Math.round(size * fraction)
    counts[state.edge.fromZoneId] = state.fromHead + size - moved
    counts[state.edge.toZoneId] = Math.max(0, state.toHead - size) + moved
  }
  return { counts, dots: dots.map(screen), gate: screen(state.gate), shared: state.shared }
})

const tacticalPolygons = computed(() => {
  if (!tacticalReadOnly.value) return []
  return tacticalZones.value.flatMap(z => {
    const ring = z.boundary_geojson?.coordinates[0]?.slice(0, -1)
    if (!ring || ring.length < 3) return []
    const overlay = props.zoneOverlays?.[z.id]
    const at = screen(visualCenter(ring))
    const color = colorFor(z.id)
    const focused = focusEdge.value
    const endpoint = focused?.fromZoneId === z.id || focused?.toZoneId === z.id
    const isSelected = focused ? endpoint : props.selectedZone?.id === z.id
    const isDropTarget = dragState.active && dragState.moved && dragState.hoverZoneId === z.id
    const isDragSource = dragState.active && dragState.moved && dragState.fromZoneId === z.id
    const dimmed = !!overlay?.dimmed && !isSelected && !isDropTarget
    const inView = at[0] >= -180 && at[0] <= width.value + 180 && at[1] >= -140 && at[1] <= height.value + 140
    return [{
      z,
      ring,
      svgPoints: path(z.boundary_geojson?.coordinates[0] ?? []),
      at,
      color,
      overlay,
      isSelected,
      endpoint,
      isDropTarget,
      isDragSource,
      dimmed,
      inView,
    }]
  })
})

interface RenderedTransfer {
  edge: MapTransferEdge
  d: string
  midX: number
  midY: number
  heading: number
  headText: string
  inView: boolean
}

const renderedTransfers = computed<RenderedTransfer[]>(() => {
  if (playback.value || !tacticalReadOnly.value || !props.transfers?.length) return []
  const out: RenderedTransfer[] = []
  for (const edge of props.transfers) {
    const p0 = screen(edge.fromPoint)
    const p1 = screen(edge.toPoint)
    const dx = p1[0] - p0[0]
    const dy = p1[1] - p0[1]
    const len = Math.hypot(dx, dy)
    if (len < 16) continue

    const ux = dx / len
    const uy = dy / len
    const labelClearance = 36 + 24 * Math.abs(ux)
    const startTrim = Math.min(labelClearance, len * 0.22)
    const endTrim = Math.min(labelClearance, len * 0.22)
    const sx = p0[0] + ux * startTrim
    const sy = p0[1] + uy * startTrim
    const ex = p1[0] - ux * endTrim
    const ey = p1[1] - uy * endTrim

    // Normal perpendicular vector to curve arrows cleanly & fan parallel edges
    const nx = -uy
    const ny = ux
    const baseOffset = Math.min(58, Math.max(22, len * 0.2))
    const gap = Math.min(64, Math.max(18, height.value / Math.max(1, edge.curveTotal)))
    const fanOffset = (edge.curveIndex - (edge.curveTotal - 1) / 2) * gap
    const curveOffset = edge.curveTotal === 1 ? baseOffset : fanOffset
    const cx = (sx + ex) / 2 + nx * curveOffset
    const cy = (sy + ey) / 2 + ny * curveOffset

    // Exact midpoint of quadratic Bezier at t = 0.5
    const midX = 0.25 * sx + 0.5 * cx + 0.25 * ex
    const midY = 0.25 * sy + 0.5 * cy + 0.25 * ey
    const inView = midX >= -160 && midX <= width.value + 160 && midY >= -100 && midY <= height.value + 100
    const headText = edge.displayHeadcount != null
      ? t('mapTransferCount', { n: edge.displayHeadcount })
      : edge.transfer.flock_name

    out.push({
      edge,
      d: `M ${sx.toFixed(1)} ${sy.toFixed(1)} Q ${cx.toFixed(1)} ${cy.toFixed(1)} ${ex.toFixed(1)} ${ey.toFixed(1)}`,
      midX,
      midY,
      heading: Math.atan2(dy, dx),
      headText,
      inView,
    })
  }
  return out
})

const edges = computed(() =>
  props.points.slice(0, props.points.length === 2 ? 1 : undefined).flatMap((p, i) => {
    if (props.points.length < 2) return []
    const b = props.points[(i + 1) % props.points.length]
    const a1 = screen(p)
    const b1 = screen(b)
    return [{ x: (a1[0] + b1[0]) / 2, y: (a1[1] + b1[1]) / 2, label: distance(p, b) }]
  }),
)

function toggleCoordinate() {
  vertex.value = vertex.value === -2 ? -1 : -2
  coords.value = ['', '']
}

function adjust() {
  const [x, y] = coords.value
  if (x === '' || y === '' || Math.abs(x) > 180 || Math.abs(y) > 90) return
  if (vertex.value === -2) {
    add([x, y])
    void nextTick(fit)
  } else {
    const next = [...props.points]
    next[vertex.value] = [x, y]
    emit('change', next)
  }
  vertex.value = -1
}

function setLayer(value: string) {
  layerOpen.value = false
  grid.value = value === 'gridMap'
  layer.value = value
  if (!grid.value) map?.setMapTypeId(value)
}

async function locate() {
  locationError.value = false
  const pair = address.value.split(/[,，]/).map(v => (v.trim() ? Number(v) : NaN))
  if (pair.length === 2 && Math.abs(pair[0]) <= 180 && Math.abs(pair[1]) <= 90) {
    navigate([pair[0], pair[1]], 15)
    return
  }
  try {
    navigate(await geocode(address.value), 15)
  } catch {
    locationError.value = true
  }
}

watch(
  () => props.points,
  () => {
    vertex.value = -1
  },
)

let map: google.maps.Map | undefined
let observer: ResizeObserver
let disposed = false
let timeout = 0
const dragging = ref(-1)
let start: Point = [0, 0]
let moved = false
const mapsEvents: google.maps.MapsEventListener[] = []

// Pointer-capture drag-and-drop state for transferring flock bubbles between paddocks
const dragState = reactive({
  active: false,
  moved: false,
  pointerId: -1,
  fromZoneId: '',
  fromZoneName: '',
  fromCenter: [0, 0] as Point,
  headText: '',
  startClientX: 0,
  startClientY: 0,
  localX: 0,
  localY: 0,
  hoverZoneId: null as string | null,
  hoverZoneName: '',
})

function hitTestZone(point: Point, excludeZoneId: string): Zone | null {
  for (const item of tacticalPolygons.value) {
    if (item.z.id === excludeZoneId) continue
    if (pointInPolygon(point, item.ring)) return item.z
  }
  return null
}

function startBubbleDrag(e: PointerEvent, zone: Zone, at: Point, headText: string) {
  if (e.button !== 0 || !e.isPrimary) return
  if (playback.value || !tacticalReadOnly.value || !props.canDragTransfer) return
  const rect = view.value?.getBoundingClientRect()
  if (!rect) return
  dragState.active = true
  dragState.moved = false
  dragState.pointerId = e.pointerId
  dragState.fromZoneId = zone.id
  dragState.fromZoneName = zone.name
  dragState.fromCenter = at
  dragState.headText = headText
  dragState.startClientX = e.clientX
  dragState.startClientY = e.clientY
  dragState.localX = e.clientX - rect.left
  dragState.localY = e.clientY - rect.top
  dragState.hoverZoneId = null
  dragState.hoverZoneName = ''
  ;(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId)
}

function moveBubbleDrag(e: PointerEvent) {
  if (!dragState.active || e.pointerId !== dragState.pointerId) return
  const rect = view.value?.getBoundingClientRect()
  if (!rect) return
  if (!dragState.moved && Math.hypot(e.clientX - dragState.startClientX, e.clientY - dragState.startClientY) < 6) {
    return
  }
  dragState.moved = true
  dragState.localX = e.clientX - rect.left
  dragState.localY = e.clientY - rect.top
  const target = hitTestZone(geo(e), dragState.fromZoneId)
  dragState.hoverZoneId = target?.id ?? null
  dragState.hoverZoneName = target?.name ?? ''
}

function endBubbleDrag(e: PointerEvent, zone: Zone) {
  if (!dragState.active || e.pointerId !== dragState.pointerId) return
  const didMove = dragState.moved
  const fromZoneId = dragState.fromZoneId
  const toZoneId = dragState.hoverZoneId
  cancelBubbleDrag()
  if (!didMove) {
    emit('choose', zone)
    return
  }
  if (toZoneId && toZoneId !== fromZoneId) {
    emit('drop-transfer', { fromZoneId, toZoneId })
  }
}

function cancelBubbleDrag() {
  dragState.active = false
  dragState.moved = false
  dragState.pointerId = -1
  dragState.fromZoneId = ''
  dragState.fromZoneName = ''
  dragState.hoverZoneId = null
  dragState.hoverZoneName = ''
}

function screen(p: Point): Point {
  const [x, y] = project(p)
  return [
    (x - origin.value[0]) * scale.value + width.value / 2,
    (y - origin.value[1]) * scale.value + height.value / 2,
  ]
}

function geo(event: MouseEvent | PointerEvent): Point {
  const rect = view.value!.getBoundingClientRect()
  const point = unproject([
    origin.value[0] + (event.clientX - rect.left - width.value / 2) / scale.value,
    origin.value[1] + (event.clientY - rect.top - height.value / 2) / scale.value,
  ])
  return [Number(point[0].toFixed(8)), Number(point[1].toFixed(8))]
}

function path(points: Point[]) {
  return points.map(p => screen(p).join(',')).join(' ')
}

function add(point: Point) {
  if (props.movable) {
    emit('pin', point)
    return
  }
  if (!props.editing || props.points.length >= 999) return
  emit('change', [...props.points, point])
}

function dragStart(e: PointerEvent, i: number) {
  if ((!props.editing && !props.movable) || e.button !== 0 || !e.isPrimary) return
  vertex.value = -1
  start = [e.clientX, e.clientY]
  moved = false
  dragging.value = i
  ;(e.currentTarget as SVGCircleElement).setPointerCapture(e.pointerId)
}

function move(e: PointerEvent) {
  if (dragging.value < 0 || !e.isPrimary) return
  if (!moved && Math.hypot(e.clientX - start[0], e.clientY - start[1]) < 4) return
  if (props.movable) emit('pin', geo(e))
  else if (props.editing) {
    const next = [...props.points]
    next[dragging.value] = geo(e)
    emit('change', next, moved)
  }
  moved = true
}

function endDrag(e: PointerEvent) {
  if (!e.isPrimary) return
  if (!moved && props.editing && dragging.value >= 0) {
    vertex.value = dragging.value
    coords.value = [...props.points[vertex.value]]
  }
  dragging.value = -1
}

function remove(i: number) {
  if (props.editing) emit('change', props.points.filter((_, index) => index !== i))
}

function insert(i: number) {
  if (!props.editing || props.points.length >= 999) return
  const next = [...props.points]
  const a = next[i]
  const b = next[(i + 1) % next.length]
  next.splice(i + 1, 0, [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2])
  emit('change', next)
}

function navigate(position: Point, level: number) {
  center.value = position
  zoom.value = Math.max(3, Math.min(21, level))
  map?.setCenter({ lat: position[1], lng: position[0] })
  map?.setZoom(zoom.value)
}

function fitPoints(points: Point[]) {
  if (!points.length) {
    navigate(props.home, props.initialZoom)
    return
  }
  const xy = points.map(project)
  const xs = xy.map(p => p[0])
  const ys = xy.map(p => p[1])
  const left = Math.min(...xs)
  const right = Math.max(...xs)
  const top = Math.min(...ys)
  const bottom = Math.max(...ys)
  const west = !props.commandMode && props.drawer && width.value >= 680 ? 292 : 24
  const east = 64 + (props.rightInset ?? 0)
  const north = props.locator ? 0 : 78
  const south = (dock.value?.offsetHeight ?? 0) + 42
  const w = Math.max(100, width.value - west - east)
  const h = Math.max(80, height.value - north - south)
  const spanX = Math.max(1e-7, right - left)
  const spanY = Math.max(1e-7, bottom - top)
  const level =
    points.length === 1
      ? 16
      : Math.min(18, Math.log2((Math.min(w / spanX, h / spanY) * 0.84) / 256))
  const pixels = 256 * 2 ** Math.max(3, level)
  navigate(
    unproject([
      (left + right) / 2 + (east - west) / (2 * pixels),
      (top + bottom) / 2 + (south - north) / (2 * pixels),
    ]),
    level,
  )
}

let pendingFit = false
function fit() {
  if (width.value <= 1 || height.value <= 1) {
    pendingFit = true
    return
  }
  pendingFit = false
  const pts = props.points.length
    ? [...props.points]
    : (props.allZones?.length ? props.allZones : props.others).flatMap(z => z.boundary_geojson?.coordinates[0] ?? [])
  if (props.pin) pts.push(props.pin)
  fitPoints(pts)
}

function fitZone(zone: Zone) {
  if (width.value <= 1 || height.value <= 1) return
  const ring = zone.boundary_geojson?.coordinates[0]
  if (!ring?.length) {
    navigate(props.home, props.initialZoom)
    return
  }
  fitPoints(ring)
}

watch(
  () => props.points,
  () => {
    if (!props.editing && !props.locator && !props.commandMode) fit()
  },
  { flush: 'post' },
)
watch(
  () => props.drawer,
  () => {
    if (!props.commandMode) fit()
  },
  { flush: 'post' },
)

defineExpose({ fit, fitZone, navigate, replay })

function fail(reason: MapFailure) {
  if (disposed || failure.value) return
  window.clearTimeout(timeout)
  loading.value = false
  failure.value = reason
  grid.value = true
}

const unsubscribe = observeFailure(() => fail('auth'))

onMounted(async () => {
  window.addEventListener('keydown', handleKeydown)
  const updateSize = () => {
    const previousWidth = width.value
    width.value = view.value!.clientWidth
    height.value = view.value!.clientHeight
    if (width.value <= 1 || height.value <= 1) pendingFit = true
    else if (pendingFit || (!props.editing && !props.commandMode) || (width.value !== previousWidth && props.points.length >= 2)) {
      fit()
    }
  }
  observer = new ResizeObserver(updateSize)
  observer.observe(view.value!)
  updateSize()
  fit()
  if (!configured) return
  timeout = window.setTimeout(() => fail(map ? 'tiles-timeout' : 'script-timeout'), 18000)
  try {
    const { Map } = await loadMaps()
    if (disposed || failure.value) return
    map = new Map(tile.value!, {
      center: { lng: center.value[0], lat: center.value[1] },
      zoom: zoom.value,
      mapTypeId: layer.value === 'hybrid' ? 'hybrid' : 'satellite',
      tilt: 0,
      heading: 0,
      disableDefaultUI: true,
      gestureHandling: 'greedy',
      disableDoubleClickZoom: true,
      isFractionalZoomEnabled: true,
      clickableIcons: false,
    })
    mapsEvents.push(
      map.addListener('bounds_changed', () => {
        const c = map?.getCenter()
        if (c && !grid.value) {
          center.value = [c.lng(), c.lat()]
          zoom.value = map?.getZoom() ?? zoom.value
        }
      }),
      map.addListener('tilesloaded', () => {
        window.clearTimeout(timeout)
        loading.value = false
      }),
      map.addListener('click', (event: google.maps.MapMouseEvent) => {
        if (event.latLng) add([event.latLng.lng(), event.latLng.lat()])
      }),
    )
  } catch {
    fail('load')
  }
})

watch(grid, () => navigate(center.value, zoom.value))

onUnmounted(() => {
  stopReplay()
  window.removeEventListener('keydown', handleKeydown)
  disposed = true
  window.clearTimeout(timeout)
  observer.disconnect()
  unsubscribe()
  mapsEvents.forEach(listener => listener.remove())
})
</script>

<template>
  <div
    class="geo-view"
    :class="{ fullscreen, canvas, locator, 'has-drawer': !commandMode && drawer, 'command-mode': commandMode }"
    :style="{ '--right-inset': `${rightInset ?? 0}px` }"
  >
    <div v-if="!locator && !commandMode" class="map-search float-panel">
      <NInput
        v-model:value="address"
        clearable
        :bordered="false"
        class="map-search-input"
        :placeholder="t('mapSearch')"
        :input-props="{ type: 'search', 'aria-label': t('mapSearch') }"
        @keydown.enter.prevent="locate"
        @update:value="locationError = false"
      />
      <NButton quaternary circle size="small" :aria-label="t('locate')" :title="t('locate')" :disabled="!address.trim()" @click="locate">
        <template #icon><IconGlyph name="search" /></template>
      </NButton>
      <NButton quaternary circle size="small" :aria-label="t('homeMap')" :title="t('homeMap')" @click="navigate(home, initialZoom)">
        <template #icon><IconGlyph name="home" /></template>
      </NButton>
      <span v-if="locationError" class="alert">{{ t('notFound') }}</span>
    </div>

    <div v-if="commandMode && $slots.topbar" class="map-topbar-wrap">
      <slot name="topbar" />
    </div>

    <slot name="drawer" />

    <div
      ref="view"
      class="map-view"
      :class="{ gridmap: grid, 'is-dragging-transfer': dragState.active && dragState.moved }"
      :data-source="grid ? 'grid' : layer"
      :aria-busy="!grid && loading"
      :data-map-error="failure"
    >
      <div v-show="!grid" ref="tile" class="tiles"></div>
      <div v-if="grid" class="gridpad" @click="add(geo($event))"></div>

      <svg class="map-paths" width="100%" height="100%" aria-hidden="true">
        <defs>
          <marker id="moxton-arrow-camera" viewBox="0 0 12 12" refX="9" refY="6" markerWidth="8" markerHeight="8" orient="auto">
            <path d="M 1 1.5 L 10.5 6 L 1 10.5 L 3.2 6 Z" fill="#2DD4BF" stroke="#111827" stroke-width="0.9" stroke-linejoin="round" />
          </marker>
          <marker id="moxton-arrow-manual" viewBox="0 0 12 12" refX="9" refY="6" markerWidth="8" markerHeight="8" orient="auto">
            <path d="M 1 1.5 L 10.5 6 L 1 10.5 L 3.2 6 Z" fill="#F59E0B" stroke="#1C1917" stroke-width="0.9" stroke-linejoin="round" />
          </marker>
        </defs>

        <!-- Tactical read-only polygons -->
        <template v-if="tacticalReadOnly">
          <polygon
            v-for="item in tacticalPolygons"
            :key="item.z.id"
            :points="item.svgPoints"
            :data-testid="'map-zone-polygon-' + item.z.id"
            :stroke="item.isDropTarget || item.endpoint ? '#FFFFFF' : item.overlay?.pressureColor ?? item.color"
            :stroke-width="item.endpoint ? 4 : item.isDropTarget || item.overlay?.pressureColor ? 3.5 : item.isSelected ? 3 : 2"
            :stroke-dasharray="item.dimmed ? '5 4' : item.isDropTarget ? '8 4' : undefined"
            :stroke-opacity="item.dimmed ? 0.36 : 0.96"
            :fill="item.isDropTarget ? hexAlpha(item.color, 0.42) : item.isSelected ? hexAlpha(item.color, 0.32) : item.dimmed ? hexAlpha(item.color, 0.06) : hexAlpha(item.color, 0.21)"
            class="pick tactical-polygon"
            :class="{ 'drop-target': item.isDropTarget, 'drag-source': item.isDragSource, 'route-endpoint': item.endpoint, 'under-pressure': item.overlay?.pressureColor }"
            @click.stop="emit('choose', item.z)"
          />

          <!-- 72h recent transfers dashed flow arrows -->
          <g
            v-for="rt in renderedTransfers"
            :key="'flow-' + rt.edge.id"
            class="transfer-flow-group"
            :class="{ 'route-muted': focusEdge && focusEdge.id !== rt.edge.id, 'route-active': focusEdge?.id === rt.edge.id }"
            @mouseenter="emit('hover-transfer', rt.edge.id)"
            @mouseleave="emit('hover-transfer', null)"
          >
            <path
              :d="rt.d"
              fill="none"
              stroke="rgba(17, 24, 39, 0.72)"
              stroke-width="5.2"
              stroke-linecap="round"
            />
            <path
              :d="rt.d"
              fill="none"
              :stroke="rt.edge.isCamera ? '#2DD4BF' : '#F59E0B'"
              stroke-width="2.6"
              stroke-dasharray="8 5"
              stroke-linecap="round"
              :marker-end="rt.edge.isCamera ? 'url(#moxton-arrow-camera)' : 'url(#moxton-arrow-manual)'"
              class="transfer-flow-line"
            />
            <path
              :d="rt.d"
              fill="none"
              stroke="transparent"
              stroke-width="18"
              class="transfer-flow-hit"
              :data-testid="'map-transfer-line-' + rt.edge.id"
              @click.stop="emit('select-transfer', rt.edge)"
            />
          </g>

          <g v-if="replayFrame" class="replay-flock" data-testid="map-replay-flock">
            <circle v-if="replayFrame.shared" :cx="replayFrame.gate[0]" :cy="replayFrame.gate[1]" r="8" fill="#182329" stroke="#ffc969" stroke-width="2" />
            <circle
              v-for="(dot, i) in replayFrame.dots"
              :key="i"
              :cx="dot[0]"
              :cy="dot[1]"
              r="3.1"
              fill="#fff9df"
              stroke="#292524"
              stroke-width="1.1"
            />
          </g>

          <!-- Live drag-to-transfer guide line -->
          <g v-if="dragState.active && dragState.moved">
            <line
              :x1="dragState.fromCenter[0]"
              :y1="dragState.fromCenter[1]"
              :x2="dragState.localX"
              :y2="dragState.localY"
              stroke="rgba(17, 24, 39, 0.75)"
              stroke-width="4.5"
              stroke-linecap="round"
            />
            <line
              :x1="dragState.fromCenter[0]"
              :y1="dragState.fromCenter[1]"
              :x2="dragState.localX"
              :y2="dragState.localY"
              :stroke="dragState.hoverZoneId ? '#4ADE80' : '#F59E0B'"
              stroke-width="2.2"
              stroke-dasharray="6 4"
              stroke-linecap="round"
            />
            <circle
              :cx="dragState.localX"
              :cy="dragState.localY"
              r="5"
              :fill="dragState.hoverZoneId ? '#4ADE80' : '#F59E0B'"
              stroke="#141416"
              stroke-width="1.5"
            />
          </g>
        </template>

        <!-- Legacy / Edit mode polygons -->
        <template v-else>
          <polygon
            v-for="zone in others"
            :key="zone.id"
            :points="path(zone.boundary_geojson?.coordinates[0] ?? [])"
            :stroke="colorFor(zone.id)"
            stroke-width="2"
            stroke-dasharray="6 3"
            :fill="hexAlpha(colorFor(zone.id), 0.14)"
            :class="{ pick: !editing && !locator }"
            @click.stop="!editing && emit('choose', zone)"
          />
          <polygon
            class="boundary"
            :points="path(points)"
            :stroke="invalid ? 'var(--danger)' : currentColor"
            stroke-width="2.5"
            :fill="invalid ? 'rgba(214,76,62,0.22)' : hexAlpha(currentColor, 0.24)"
          />
          <g
            v-for="o in legacyZones"
            :key="'badge-' + o.z.id"
            :transform="`translate(${o.at[0]}, ${o.at[1]})`"
            :class="{ pick: !editing && !locator }"
            @click.stop="!editing && emit('choose', o.z)"
          >
            <title>{{ o.z.name }}{{ o.count > 0 ? ' · ' + t('zoneDeviceBadge', { n: o.count }) : '' }}</title>
            <template v-if="o.count > 0">
              <rect x="-17" y="-17" width="34" height="34" rx="10" fill="rgba(23,25,31,0.92)" :stroke="o.color" stroke-width="2" />
              <g fill="none" stroke="#F4F5F7" stroke-width="1.6" stroke-linecap="round">
                <circle cx="0" cy="0" r="2.2" fill="#F4F5F7" stroke="none" />
                <path d="M-5.5 -4.2 A 6.8 6.8 0 0 0 -5.5 4.2 M5.5 -4.2 A 6.8 6.8 0 0 1 5.5 4.2" />
                <path d="M-9 -6.8 A 11 11 0 0 0 -9 6.8 M9 -6.8 A 11 11 0 0 1 9 6.8" opacity="0.72" />
              </g>
              <rect :x="o.badgeText.length > 2 ? 4 : 7" y="-23" :width="o.badgeText.length > 2 ? 26 : o.badgeText.length > 1 ? 22 : 18" height="17" rx="8.5" :fill="o.color" stroke="#141519" stroke-width="1.5" />
              <text class="badge-count" :x="o.badgeText.length > 2 ? 17 : o.badgeText.length > 1 ? 18 : 16" y="-11">{{ o.badgeText }}</text>
              <text y="30">{{ o.z.name }}</text>
            </template>
            <text v-else y="4">{{ o.z.name }}</text>
          </g>
          <g v-if="selectedBadge" :transform="`translate(${selectedBadge.at[0]}, ${selectedBadge.at[1]})`">
            <title>{{ selectedBadge.z.name }}{{ selectedBadge.count > 0 ? ' · ' + t('zoneDeviceBadge', { n: selectedBadge.count }) : '' }}</title>
            <template v-if="selectedBadge.count > 0">
              <rect x="-18" y="-18" width="36" height="36" rx="11" fill="rgba(23,25,31,0.96)" :stroke="selectedBadge.color" stroke-width="2.5" />
              <g fill="none" stroke="#F4F5F7" stroke-width="1.7" stroke-linecap="round">
                <circle cx="0" cy="0" r="2.3" fill="#F4F5F7" stroke="none" />
                <path d="M-5.5 -4.2 A 6.8 6.8 0 0 0 -5.5 4.2 M5.5 -4.2 A 6.8 6.8 0 0 1 5.5 4.2" />
                <path d="M-9 -6.8 A 11 11 0 0 0 -9 6.8 M9 -6.8 A 11 11 0 0 1 9 6.8" opacity="0.78" />
              </g>
              <rect :x="selectedBadge.badgeText.length > 2 ? 4 : 7" y="-24" :width="selectedBadge.badgeText.length > 2 ? 26 : selectedBadge.badgeText.length > 1 ? 22 : 18" height="17" rx="8.5" :fill="selectedBadge.color" stroke="#141519" stroke-width="1.5" />
              <text class="badge-count" :x="selectedBadge.badgeText.length > 2 ? 17 : selectedBadge.badgeText.length > 1 ? 18 : 16" y="-12">{{ selectedBadge.badgeText }}</text>
              <text y="32">{{ selectedBadge.z.name }}</text>
            </template>
            <text v-else y="4">{{ selectedBadge.z.name }}</text>
          </g>
          <text v-for="(edge, i) in edges" :key="i" :x="edge.x" :y="edge.y - 12">{{ edge.label }}</text>
          <g v-if="editing && points.length >= 3 && points.length < 999">
            <g v-for="(edge, i) in edges" :key="i" :transform="`translate(${edge.x}, ${edge.y})`">
              <circle r="5" class="midpoint" />
              <circle r="20" fill="transparent" class="hit insert" @click.stop="insert(i)" />
            </g>
          </g>
          <g v-for="(pt, i) in points" :key="i" :transform="`translate(${screen(pt)})`">
            <circle r="7" class="vertex" :class="{ active: vertex === i || dragging === i }" />
            <circle
              v-if="editing"
              r="20"
              fill="transparent"
              class="hit handle"
              @pointerdown.stop="dragStart($event, i)"
              @pointermove="move"
              @pointerup="endDrag"
              @pointercancel="dragging = -1"
              @click.stop
              @contextmenu.prevent="remove(i)"
            />
          </g>
        </template>

        <g v-if="pin" :transform="`translate(${screen(pin)})`" class="centre-pin">
          <path fill="var(--brand-accent)" stroke="white" stroke-width="2" d="M0 0Q-14 -14 -14 -22a14 14 0 1 1 28 0Q14 -14 0 0Z" />
          <circle cy="-22" r="5" fill="white" />
          <circle
            v-if="movable"
            class="hit"
            cy="-17"
            r="24"
            fill="transparent"
            @pointerdown.stop="dragStart($event, 0)"
            @pointermove="move"
            @pointerup="endDrag"
            @pointercancel="dragging = -1"
          />
        </g>
      </svg>

      <!-- Tactical HTML Overlays: Paddock labels, draggable flock bubbles, device badges & transfer midpoint badges -->
      <div v-if="tacticalReadOnly" class="map-overlays">
        <span v-if="replayFrame" class="replay-caption" data-testid="map-replay-caption">
          {{ t(replayFrame.shared ? 'mapReplayShared' : 'mapReplayIndirect') }}
        </span>
        <template v-for="item in tacticalPolygons" :key="'ov-' + item.z.id">
          <div
            v-if="item.inView && !item.dimmed"
            class="paddock-overlay"
            :class="{ 'is-selected': item.isSelected, 'is-drop-target': item.isDropTarget, 'route-endpoint': item.endpoint, 'is-replaying': playback && item.endpoint }"
            :style="{ left: `${item.at[0]}px`, top: `${item.at[1]}px` }"
          >
            <button
              type="button"
              class="paddock-label"
              :data-testid="'map-zone-label-' + item.z.id"
              @mousedown.stop
              @click.stop="emit('choose', item.z)"
            >
              <span class="paddock-label__name">{{ item.z.name }}</span>
              <span v-if="item.overlay?.areaText" class="paddock-label__area">· {{ item.overlay.areaText }}</span>
            </button>

            <span
              v-if="item.overlay?.restDays != null && !(playback && item.endpoint)"
              class="rest-chip"
              :data-testid="'map-rest-' + item.z.id"
            >
              {{ t('mapRestDays', { n: item.overlay.restDays }) }}
            </span>
            <span v-if="showDseLabels && item.overlay?.dseText" class="paddock-dse-chip">
              {{ item.overlay.dseText }}
            </span>

            <div
              v-if="item.overlay && (replayFrame?.counts[item.z.id] != null || item.overlay.flockCount > 0 || item.overlay.cameraDevices.length > 0 || item.overlay.woolDevices.length > 0 || item.overlay.otherDevices.length > 0)"
              class="paddock-badges"
            >
              <!-- Dark rounded livestock headcount bubble (draggable to target paddock) -->
              <NTooltip
                v-if="item.overlay.flockCount > 0 || replayFrame?.counts[item.z.id] != null"
                trigger="hover"
                placement="bottom"
                :keep-alive-on-hover="false"
                :style="{ pointerEvents: 'none' }"
                :disabled="!item.overlay.hasWithholding || dragState.active"
              >
                <template #trigger>
                  <div
                    role="button"
                    tabindex="0"
                    class="flock-bubble"
                    :class="{
                      'is-draggable': canDragTransfer,
                      'is-dragging': dragState.active && dragState.moved && dragState.fromZoneId === item.z.id,
                      'is-withholding': item.overlay.hasWithholding,
                    }"
                    :data-testid="'map-flock-bubble-' + item.z.id"
                    :title="flockBubbleTitle(item.z.name, item.overlay)"
                    @mousedown.stop
                    @click.stop="!canDragTransfer && emit('choose', item.z)"
                    @pointerdown.stop="startBubbleDrag($event, item.z, item.at, `${item.overlay.totalHead} ${t('headUnit')}`)"
                    @pointermove="moveBubbleDrag"
                    @pointerup="endBubbleDrag($event, item.z)"
                    @pointercancel="cancelBubbleDrag"
                    @keydown.enter.prevent="emit('choose', item.z)"
                  >
                    <svg class="flock-bubble__icon" viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                      <path d="M6 10Q2 10 3 6Q5 4 7 6C8 1 16 1 17 6Q20 4 21 6Q22 10 18 10L16 18Q12 23 8 18Z M9 11v1 M15 11v1 M11 16h2" />
                    </svg>
                    <span class="flock-bubble__count">{{ replayFrame?.counts[item.z.id] ?? item.overlay.totalHead }}</span>
                    <span v-if="item.overlay.flockCount > 1" class="flock-bubble__multi">×{{ item.overlay.flockCount }}</span>
                    <span
                      v-if="item.overlay.hasWithholding"
                      class="flock-bubble__whp"
                      :data-testid="'map-flock-whp-badge-' + item.z.id"
                      :aria-label="t('whpMapTooltipTitle')"
                    >
                      W
                    </span>
                  </div>
                </template>
                <div class="whp-map-tooltip" :data-testid="'map-flock-whp-tooltip-' + item.z.id">
                  <div class="whp-map-tooltip__head">
                    <span class="whp-map-tooltip__mark">W</span>
                    <strong>{{ t('whpMapTooltipTitle') }}</strong>
                  </div>
                  <div
                    v-for="wf in item.overlay.withholdingFlocks"
                    :key="wf.id"
                    class="whp-map-tooltip__row"
                  >
                    <span>{{ wf.name }}</span>
                    <span class="whp-map-tooltip__date">{{ t('whpUntil', { date: formatDisplayDate(wf.withholdingUntil, locale) }) }}</span>
                  </div>
                </div>
              </NTooltip>

              <!-- AI Camera (数羊仪) online badge -->
              <button
                v-if="item.overlay.cameraDevices.length > 0"
                type="button"
                class="device-badge is-camera"
                :data-testid="'map-zone-camera-badge-' + item.z.id"
                :title="`${t('mapCameraDevice')}: ${item.overlay.cameraDevices.map(d => d.name).join(', ')}`"
                @mousedown.stop
                @click.stop="emit('choose', item.z)"
              >
                <span class="device-badge__dot" />
                <svg viewBox="0 0 24 24" width="12" height="12" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                  <path d="M3 5h12v14H3z M15 10l6-4v12l-6-4" />
                </svg>
                <span v-if="item.overlay.cameraDevices.length > 1" class="device-badge__num">{{ item.overlay.cameraDevices.length }}</span>
              </button>

              <!-- Wool Analyzer (测毛仪) online badge -->
              <button
                v-if="item.overlay.woolDevices.length > 0"
                type="button"
                class="device-badge is-wool"
                :data-testid="'map-zone-wool-badge-' + item.z.id"
                :title="`${t('mapWoolDevice')}: ${item.overlay.woolDevices.map(d => d.name).join(', ')}`"
                @mousedown.stop
                @click.stop="emit('choose', item.z)"
              >
                <span class="device-badge__dot" />
                <svg viewBox="0 0 24 24" width="12" height="12" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                  <path d="M3 20h18 M5 16v-5 M10 16V4 M15 16V7 M20 16v-3" />
                </svg>
                <span v-if="item.overlay.woolDevices.length > 1" class="device-badge__num">{{ item.overlay.woolDevices.length }}</span>
              </button>

              <!-- Other active devices badge -->
              <button
                v-if="item.overlay.otherDevices.length > 0"
                type="button"
                class="device-badge is-other"
                :title="item.overlay.otherDevices.map(d => d.name).join(', ')"
                @mousedown.stop
                @click.stop="emit('choose', item.z)"
              >
                <span class="device-badge__dot" />
                <svg viewBox="0 0 24 24" width="12" height="12" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                  <path d="M6 4h12v16H6z M9 8h6 M11 16h2" />
                </svg>
                <span v-if="item.overlay.otherDevices.length > 1" class="device-badge__num">{{ item.overlay.otherDevices.length }}</span>
              </button>
            </div>
          </div>
        </template>

        <!-- 72h Recent Transfer Midpoint Badges -->
        <template v-for="rt in renderedTransfers" :key="'pill-' + rt.edge.id">
          <button
            v-if="rt.inView"
            type="button"
            class="transfer-pill"
            :class="{ 'is-camera': rt.edge.isCamera, 'route-muted': focusEdge && focusEdge.id !== rt.edge.id, 'route-active': focusEdge?.id === rt.edge.id }"
            @mouseenter="emit('hover-transfer', rt.edge.id)"
            @mouseleave="emit('hover-transfer', null)"
            @focus="emit('hover-transfer', rt.edge.id)"
            @blur="emit('hover-transfer', null)"
            :data-testid="'map-transfer-arrow-' + rt.edge.id"
            :style="{ left: `${rt.midX}px`, top: `${rt.midY}px` }"
            :title="`${rt.edge.fromZoneName} → ${rt.edge.toZoneName} · ${rt.edge.transfer.flock_name}`"
            @mousedown.stop
            @click.stop="emit('select-transfer', rt.edge)"
          >
            <span class="transfer-pill__arrow" :style="{ transform: `rotate(${rt.heading}rad)` }"><IconGlyph name="arrowRight" :size="12" /></span>
            <span class="transfer-pill__head">{{ rt.headText }}</span>
            <span v-if="rt.edge.isCamera" class="transfer-pill__camera" :data-testid="'map-transfer-camera-badge-' + rt.edge.id">
              {{ t('mapCameraVerified') }}
            </span>
          </button>
        </template>

        <!-- Floating Drag Ghost -->
        <div
          v-if="dragState.active && dragState.moved"
          class="drag-ghost"
          :class="{ 'has-target': !!dragState.hoverZoneId }"
          :style="{ left: `${dragState.localX}px`, top: `${dragState.localY - 34}px` }"
        >
          <span class="drag-ghost__mob">{{ dragState.fromZoneName }} · {{ dragState.headText }}</span>
          <span class="drag-ghost__hint">
            {{ dragState.hoverZoneId ? t('mapTransferDropInto', { name: dragState.hoverZoneName }) : t('mapTransferDragHint') }}
          </span>
        </div>
      </div>

      <!-- Map Controls -->
      <div class="map-controls">
        <NButton
          v-if="!locator"
          quaternary
          size="small"
          class="map-ctrl-btn"
          data-testid="map-fullscreen-btn"
          :aria-label="t(screenAction)"
          :title="t(screenAction)"
          @click="fullscreen = !fullscreen"
        >
          <template #icon><IconGlyph :name="screenAction" /></template>
        </NButton>
        <NButton
          v-if="!locator"
          quaternary
          size="small"
          class="map-ctrl-btn"
          data-testid="map-basemap-btn"
          :title="t('layers')"
          :aria-label="t('layers')"
          :aria-expanded="layerOpen"
          @click="layerOpen = !layerOpen"
        >
          <template #icon><IconGlyph name="layers" /></template>
        </NButton>
        <div v-if="layerOpen" class="layer-panel">
          <NButton
            v-for="item in ['satellite', 'hybrid', 'gridMap']"
            :key="item"
            quaternary
            size="small"
            class="layer-choice-btn"
            :data-testid="'map-basemap-' + item"
            :aria-pressed="(grid ? 'gridMap' : layer) === item"
            :disabled="item !== 'gridMap' && (!configured || !!failure)"
            @click="setLayer(item)"
          >
            {{ t(item) }}
          </NButton>
        </div>
        <NButton
          quaternary
          size="small"
          class="map-ctrl-btn"
          data-testid="map-fit-btn"
          :aria-label="t('fit')"
          :title="t('fit')"
          @click="fit"
        >
          <template #icon><IconGlyph name="fit" /></template>
        </NButton>
        <NButton
          quaternary
          size="small"
          class="map-ctrl-btn"
          data-testid="map-zoom-in-btn"
          :aria-label="t('zoomIn')"
          @click="navigate(center, zoom + 1)"
        >
          <template #icon><IconGlyph name="plus" :size="16" /></template>
        </NButton>
        <NButton
          quaternary
          size="small"
          class="map-ctrl-btn"
          data-testid="map-zoom-out-btn"
          :aria-label="t('zoomOut')"
          @click="navigate(center, zoom - 1)"
        >
          <template #icon><IconGlyph name="minus" :size="16" /></template>
        </NButton>
      </div>
    </div>

    <div v-if="$slots.default" ref="dock" class="dock-stack">
      <form v-if="editing && vertex !== -1" class="float-panel vertex-edit" @submit.prevent="adjust">
        <NInputNumber
          v-for="(key, i) in ['longitude', 'latitude']"
          :key="key"
          :value="coords[i] === '' ? null : Number(coords[i])"
          size="small"
          :show-button="false"
          :min="i ? -90 : -180"
          :max="i ? 90 : 180"
          :placeholder="t(key)"
          :input-props="{ 'aria-label': t(key), required: true }"
          @update:value="v => { coords[i] = v ?? '' }"
        />
        <NButton attr-type="submit" type="primary" size="small">{{ t(vertex === -2 ? 'addPoint' : 'fineTune') }}</NButton>
        <NButton v-if="vertex >= 0" type="error" ghost size="small" @click="remove(vertex)">{{ t('deletePoint') }}</NButton>
        <NButton quaternary circle size="small" :aria-label="t('close')" @click="vertex = -1">
          <template #icon><IconGlyph name="close" :size="14" /></template>
        </NButton>
      </form>
      <slot :toggle-coordinate="toggleCoordinate" :adding="vertex === -2" />
    </div>

    <div class="map-footer">
      <span>{{ t(failure ? 'mapFailed' : grid ? 'gridMap' : loading ? 'loading' : layer) }}</span>
      <span v-if="!locator">WGS84 {{ center[0].toFixed(6) }}, {{ center[1].toFixed(6) }}</span>
    </div>
  </div>
</template>

<style scoped>
.map-paths text {
  fill: white;
  stroke: var(--glass);
  stroke-width: 4px;
  paint-order: stroke;
  text-anchor: middle;
  font-size: 12px;
  font-weight: 600;
  stroke-linejoin: round;
}
.map-paths text.badge-count {
  fill: #141519;
  stroke: none;
  font-size: 10.5px;
  font-weight: 700;
  font-variant-numeric: tabular-nums;
}
.pick {
  pointer-events: all;
  cursor: pointer;
}
.tactical-polygon {
  transition: fill 0.14s ease, stroke-width 0.14s ease;
}
.transfer-flow-line {
  animation: transferFlowDash 5s linear infinite;
}
@media (prefers-reduced-motion: reduce) {
  .transfer-flow-line { animation: none; }
}
.under-pressure, .tactical-polygon.route-endpoint, .route-active .transfer-flow-line {
  filter: drop-shadow(0 1px 1.5px #111827);
}
.route-active .transfer-flow-line { stroke-width: 3.6; }
.transfer-flow-group { transition: opacity 150ms; }
.route-muted { opacity: 0.15; }
.route-muted .transfer-flow-line { animation-play-state: paused; }
.transfer-pill.route-active, .paddock-overlay.route-endpoint {
  z-index: 3;
  outline: 2px solid #fff;
  outline-offset: 2px;
  border-radius: 14px;
}
.paddock-overlay.is-replaying { transform: translate(-50%, -145%); pointer-events: none; }
.paddock-overlay.is-replaying .flock-bubble { pointer-events: none; }
.replay-flock { pointer-events: none; }
.rest-chip, .replay-caption {
  background: #132f31;
  color: #b7f7df;
  font-size: 12px;
  font-weight: 650;
  font-variant-numeric: tabular-nums;
  border-radius: 20px;
  padding: 3px 9px;
  white-space: nowrap;
}
.replay-caption {
  position: absolute;
  bottom: 42px;
  left: 50%;
  transform: translateX(-50%);
  background: #201e1a;
  color: #fff4d5;
  padding: 6px 12px;
}
.transfer-flow-hit {
  pointer-events: stroke;
  cursor: pointer;
}
@keyframes transferFlowDash {
  from {
    stroke-dashoffset: 26;
  }
  to {
    stroke-dashoffset: 0;
  }
}
.geo-view {
  position: relative;
  min-width: 0;
  isolation: isolate;
  container-type: inline-size;
}
.canvas,
.canvas .map-view,
.fullscreen .map-view {
  height: 100%;
  border-radius: 0;
}
.geo-view.fullscreen {
  position: fixed;
  inset: 0;
  z-index: 20;
  height: 100dvh;
}
.locator .map-view {
  height: 300px;
}
.map-view.is-dragging-transfer {
  cursor: grabbing;
}
.hit {
  pointer-events: all;
  touch-action: none;
  cursor: grab;
}
.hit:active {
  cursor: grabbing;
}
.insert {
  cursor: copy;
}
.vertex.active {
  fill: var(--boundary);
  stroke: white;
  stroke-width: 4px;
}
.midpoint {
  fill: var(--brand-accent-soft);
  stroke: var(--ink);
  stroke-width: 1.5px;
}
.map-search {
  position: absolute;
  top: 12px;
  left: 50%;
  transform: translateX(-50%);
  width: min(366px, calc(100% - 140px));
  display: flex;
  align-items: center;
  gap: 2px;
  z-index: 2;
  padding: 3px 6px;
}
.has-drawer .map-search {
  left: max(304px, 50% - 183px);
  transform: none;
  width: min(366px, calc(100% - 382px));
}
.map-search .map-search-input {
  flex: 1;
  min-width: 0;
}
.map-search .alert {
  position: absolute;
  top: 100%;
}
.map-topbar-wrap {
  position: absolute;
  top: 12px;
  left: 12px;
  right: calc(12px + var(--right-inset, 0px));
  z-index: 5;
  pointer-events: none;
  transition: right 0.2s ease;
}
.map-topbar-wrap :deep(> *) {
  pointer-events: auto;
}
.map-overlays {
  position: absolute;
  inset: 0;
  z-index: 2;
  pointer-events: none;
  overflow: hidden;
}
.paddock-overlay {
  position: absolute;
  transform: translate(-50%, -50%);
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 4px;
  pointer-events: none;
  user-select: none;
}
.paddock-label {
  pointer-events: auto;
  border: none;
  background: rgba(20, 20, 22, 0.56);
  backdrop-filter: blur(4px);
  color: #ffffff;
  border-radius: 999px;
  padding: 2px 9px;
  font-size: 12px;
  line-height: 1.35;
  font-weight: 650;
  white-space: nowrap;
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  gap: 4px;
  text-shadow: 0 1px 2px rgba(0, 0, 0, 0.55);
  box-shadow: 0 1px 6px rgba(0, 0, 0, 0.24);
  transition: background 0.14s ease, transform 0.14s ease;
}
.paddock-label:hover,
.paddock-overlay.is-selected .paddock-label {
  background: rgba(20, 20, 22, 0.84);
}
.paddock-label__area {
  font-weight: 500;
  color: rgba(255, 255, 255, 0.88);
  font-variant-numeric: tabular-nums;
}
.paddock-dse-chip {
  font-size: 10.5px;
  font-weight: 700;
  font-variant-numeric: tabular-nums;
  padding: 1px 6px;
  border-radius: 999px;
  background: rgba(20, 20, 22, 0.78);
  color: #fef3c7;
  white-space: nowrap;
}
.paddock-badges {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 5px;
  pointer-events: none;
}
.flock-bubble {
  pointer-events: auto;
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 4px 10px;
  border-radius: 999px;
  background: rgba(20, 20, 22, 0.92);
  color: #faf9f7;
  border: 1.5px solid rgba(255, 255, 255, 0.28);
  box-shadow: 0 3px 12px rgba(0, 0, 0, 0.36);
  font-size: 12.5px;
  font-weight: 700;
  font-variant-numeric: tabular-nums;
  line-height: 1.2;
  cursor: pointer;
  touch-action: none;
  transition: transform 0.14s ease, border-color 0.14s ease, box-shadow 0.14s ease;
}
.flock-bubble.is-draggable {
  cursor: grab;
}
.flock-bubble.is-draggable:hover {
  transform: translateY(-1px) scale(1.03);
  border-color: #f39a50;
  box-shadow: 0 5px 16px rgba(0, 0, 0, 0.44);
}
.flock-bubble.is-dragging {
  opacity: 0.48;
  cursor: grabbing;
}
.flock-bubble__icon {
  color: #f39a50;
  flex: none;
}
.flock-bubble__multi {
  font-size: 10px;
  font-weight: 600;
  padding: 0 4px;
  border-radius: 999px;
  background: rgba(243, 154, 80, 0.24);
  color: #fbd3a8;
}
.flock-bubble.is-withholding {
  border-color: #f87171;
  box-shadow: 0 3px 14px rgba(220, 38, 38, 0.42);
}
.flock-bubble__whp {
  display: inline-grid;
  place-items: center;
  width: 18px;
  height: 18px;
  border-radius: 999px;
  background: #dc2626;
  color: #ffffff;
  border: 1.5px solid #fecaca;
  font-size: 10.5px;
  font-weight: 800;
  line-height: 1;
  flex: none;
}
.whp-map-tooltip {
  display: flex;
  flex-direction: column;
  gap: 5px;
  min-width: 180px;
  font-variant-numeric: tabular-nums;
}
.whp-map-tooltip__head {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 12px;
}
.whp-map-tooltip__mark {
  display: inline-grid;
  place-items: center;
  width: 16px;
  height: 16px;
  border-radius: 999px;
  background: #dc2626;
  color: #ffffff;
  font-size: 10px;
  font-weight: 800;
  flex: none;
}
.whp-map-tooltip__row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  font-size: 12px;
}
.whp-map-tooltip__date {
  color: #fecaca;
  font-weight: 600;
}
.device-badge {
  pointer-events: auto;
  display: inline-flex;
  align-items: center;
  gap: 3px;
  height: 24px;
  padding: 0 7px;
  border-radius: 999px;
  background: rgba(20, 20, 22, 0.9);
  color: #f4f5f7;
  border: 1.5px solid rgba(255, 255, 255, 0.22);
  box-shadow: 0 2px 8px rgba(0, 0, 0, 0.32);
  font-size: 11px;
  font-weight: 700;
  font-variant-numeric: tabular-nums;
  cursor: pointer;
  transition: transform 0.14s ease, border-color 0.14s ease;
}
.device-badge:hover {
  transform: translateY(-1px);
}
.device-badge.is-camera {
  border-color: rgba(45, 212, 191, 0.72);
  color: #ccfbf1;
}
.device-badge.is-wool {
  border-color: rgba(243, 154, 80, 0.75);
  color: #ffedd5;
}
.device-badge__dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: #4ade80;
  box-shadow: 0 0 0 2px rgba(74, 222, 128, 0.24);
  flex: none;
}
.transfer-pill {
  position: absolute;
  transform: translate(-50%, -50%);
  pointer-events: auto;
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 3px 9px;
  border-radius: 999px;
  background: rgba(20, 20, 22, 0.92);
  border: 1.5px solid #f59e0b;
  color: #fffbeb;
  font-size: 11.5px;
  font-weight: 650;
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
  cursor: pointer;
  box-shadow: 0 4px 14px rgba(0, 0, 0, 0.36);
  transition: transform 0.14s ease, box-shadow 0.14s ease;
}
.transfer-pill:hover {
  transform: translate(-50%, -50%) scale(1.05);
  box-shadow: 0 6px 18px rgba(0, 0, 0, 0.45);
}
.transfer-pill.is-camera {
  border-color: #2dd4bf;
  color: #f0fdfa;
}
.transfer-pill__arrow {
  display: inline-flex;
  align-items: center;
  font-weight: 800;
  color: #f59e0b;
}
.transfer-pill.is-camera .transfer-pill__arrow {
  color: #2dd4bf;
}
.transfer-pill__camera {
  font-size: 10px;
  font-weight: 700;
  padding: 1px 6px;
  border-radius: 999px;
  background: rgba(45, 212, 191, 0.2);
  color: #5eead4;
  border: 1px solid rgba(45, 212, 191, 0.4);
}
.drag-ghost {
  position: absolute;
  transform: translate(-50%, -100%);
  pointer-events: none;
  z-index: 12;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 2px;
  padding: 6px 12px;
  border-radius: 10px;
  background: rgba(20, 20, 22, 0.94);
  border: 1.5px solid #f59e0b;
  color: #ffffff;
  white-space: nowrap;
  box-shadow: 0 10px 28px rgba(0, 0, 0, 0.42);
}
.drag-ghost.has-target {
  border-color: #4ade80;
}
.drag-ghost__mob {
  font-size: 12px;
  font-weight: 700;
}
.drag-ghost__hint {
  font-size: 11px;
  color: #d6d3d1;
}
.drag-ghost.has-target .drag-ghost__hint {
  color: #86efac;
  font-weight: 600;
}
.map-controls,
.layer-panel {
  position: absolute;
  display: grid;
  gap: 2px;
  background: var(--glass);
  color: white;
  backdrop-filter: blur(10px);
  border-radius: 13px;
  padding: 4px;
  top: 12px;
  right: 12px;
  z-index: 4;
  transition: right 0.2s ease;
}
.command-mode .map-controls {
  top: 72px;
  right: calc(12px + var(--right-inset, 0px));
}
.layer-panel {
  right: calc(100% + 6px);
  top: 0;
}
.map-controls :deep(.map-ctrl-btn),
.layer-panel :deep(.layer-choice-btn) {
  color: #ffffff;
  min-width: 36px;
  height: 36px;
  border: none;
  background: transparent;
}
.map-controls :deep(.map-ctrl-btn:hover:not(:disabled)),
.layer-panel :deep(.layer-choice-btn:hover:not(:disabled)),
.layer-panel :deep(.layer-choice-btn[aria-pressed='true']) {
  color: var(--boundary);
  background: var(--ops-current);
}
.map-footer {
  position: absolute;
  bottom: 3px;
  right: calc(6px + var(--right-inset, 0px));
  z-index: 3;
  color: white;
  background: var(--glass);
  padding: 2px 8px;
  border-radius: 5px;
  font: 11px/1.45 system-ui, sans-serif;
  font-variant-numeric: tabular-nums;
  display: flex;
  align-items: center;
  gap: 12px;
  white-space: nowrap;
  pointer-events: none;
  max-width: 95%;
  transition: right 0.2s ease;
}
.dock-stack {
  position: absolute;
  bottom: 26px;
  left: 10px;
  right: calc(10px + var(--right-inset, 0px));
  z-index: 5;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 8px;
  pointer-events: none;
  transition: right 0.2s ease;
}
/* 为卫星图与混合图底部的地图来源及操作链接留出空间。 */
.map-view:not(.gridmap) ~ .map-footer {
  bottom: 22px;
}
.map-view:not(.gridmap) ~ .dock-stack {
  bottom: 46px;
}
.dock-stack > *,
.dock-stack :deep(.float-panel) {
  pointer-events: auto;
}
.vertex-edit {
  padding: 8px;
  display: flex;
  align-items: center;
  gap: 6px;
  max-width: 100%;
}
@container (width < 680px) {
  .map-search,
  .has-drawer .map-search {
    left: 10px;
    transform: none;
    width: calc(100% - 82px);
  }
  .command-mode .map-controls {
    top: 120px;
    right: 10px;
  }
  .vertex-edit {
    display: grid;
    grid-template-columns: 1fr 1fr auto;
  }
}
</style>
<style>
.float-panel {
  background: rgba(255, 254, 251, 0.96);
  backdrop-filter: blur(16px);
  border: 1px solid #fff9;
  border-radius: 14px;
  box-shadow: 0 3px 18px #15120f2b;
  color: var(--ink);
}
body:has(.geo-view.fullscreen) {
  overflow: hidden;
}
</style>
