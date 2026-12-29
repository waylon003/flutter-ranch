<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, reactive, ref, watch } from 'vue'
import { NButton, NInput, NInputNumber, NTooltip } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { formatDisplayDate } from './date'
import IconGlyph from './IconGlyph.vue'
import { area, boundaryIssue, distance, project, unproject } from './geometry'
import { configured, geocode, loadMaps, observeFailure } from './maps'
import { flockFrame, flockPoints, interpolate, sharedGate } from './map/replay'
import type { MapSummaryTransfer, MapTransferEdge, ZoneOverlayData } from './map/types'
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
  lockedTransferId?: string | null
  canDragTransfer?: boolean
  rightInset?: number
  showDseLabels?: boolean
  showDevices?: boolean
}>()

const emit = defineEmits<{
  pin: [point: Point]
  choose: [zone: Zone]
  'choose-device': [zone: Zone]
  'open-flocks': [zone: Zone]
  change: [points: Point[], continuing?: boolean]
  'drop-transfer': [payload: { fromZoneId: string; toZoneId: string }]
  'drag-transfer-start': []
  'hover-transfer': [id: string | null]
  'select-transfer': [transfer: MapTransferEdge]
  'open-transfer-detail': [transfer: MapSummaryTransfer]
  'replay-transfer': [transfer: MapTransferEdge]
  'clear-transfer-lock': []
  'blank-click': []
  'update:show-devices': [value: boolean]
  'drawing-closed-change': [closed: boolean]
  'vertex-reopened': []
}>()

const { t, locale } = useI18n()

function flockBubbleTitle(name: string, overlay: ZoneOverlayData): string {
  const base = props.canDragTransfer
    ? t('mapFlockBadgeClickHint', { name, head: overlay.totalHead })
    : t('mapFlockBadgeClickOnly', { name, head: overlay.totalHead })
  if (!overlay.hasWithholding) return base
  const whpSummary = overlay.withholdingFlocks
    .map(wf => `${wf.name}: ${t('whpUntil', { date: formatDisplayDate(wf.withholdingUntil, locale.value) })}`)
    .join('; ')
  return `${base} · W ${whpSummary}`
}
const fullscreen = ref(false)
const layerOpen = ref(false)
const deviceLayer = ref(Boolean(props.showDevices))
watch(() => props.showDevices, val => {
  if (val !== undefined) deviceLayer.value = val
})
function toggleDeviceLayer() {
  const next = !deviceLayer.value
  deviceLayer.value = next
  emit('update:show-devices', next)
  layerOpen.value = false
}
const topbar = ref<HTMLElement>()
const screenAction = computed<'fullscreen' | 'exitFullscreen'>(() => fullscreen.value ? 'exitFullscreen' : 'fullscreen')
function toggleFullscreen() {
  fullscreen.value = !fullscreen.value
}
const dock = ref<HTMLElement>()

// Live drawing preview & closure state
const hoverGeo = ref<Point | null>(null)
const drawingClosed = ref(false)
let lastAddAt = 0

watch(
  () => [props.editing, props.selectedZone?.id] as const,
  ([editing]) => {
    hoverGeo.value = null
    drawingClosed.value = editing && props.points.length >= 3
  },
  { immediate: true },
)

watch(
  () => props.points.length,
  len => {
    if (len < 3 && drawingClosed.value) {
      drawingClosed.value = false
    }
  },
)

watch(drawingClosed, closed => {
  emit('drawing-closed-change', closed)
}, { immediate: true })

const hoveredZoneId = ref<string | null>(null)

function handleKeydown(e: KeyboardEvent) {
  if (e.isComposing) return
  const active = document.activeElement
  const isEditable =
    active instanceof HTMLInputElement ||
    active instanceof HTMLTextAreaElement ||
    active instanceof HTMLSelectElement ||
    (active instanceof HTMLElement && active.isContentEditable)

  if (props.editing && vertex.value >= 0 && (e.key === 'Delete' || e.key === 'Backspace')) {
    if (isEditable) return
    e.preventDefault()
    remove(vertex.value)
    return
  }
  // In commandMode, ZonesPage owns the unified Escape priority stack
  if (props.commandMode || e.key !== 'Escape') return
  if (dragState.active) {
    cancelBubbleDrag()
    return
  }
  if (layerOpen.value) layerOpen.value = false
  else if (vertex.value !== -1) vertex.value = -1
  else fullscreen.value = false
}

function handleBlankMapClick() {
  if (!tacticalReadOnly.value) return
  if (layerOpen.value) {
    layerOpen.value = false
    return
  }
  emit('blank-click')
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
const focusEdge = computed(() => playback.value?.edge ?? props.transfers?.find(e => e.id === (props.lockedTransferId ?? props.hoveredTransfer)))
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
    const isHovered = !dragState.active && hoveredZoneId.value === z.id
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
      isHovered,
      hasStock: !!overlay && (overlay.totalHead > 0 || overlay.hasWithholding || replayFrame.value?.counts[z.id] != null),
      expandDevices: deviceLayer.value && !focused,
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
    // 短路线让中点胶囊避开两端的分区汇总。
    const baseOffset = len < 240 ? 132 : Math.min(58, Math.max(22, len * 0.2))
    const gap = Math.min(104, Math.max(28, height.value / Math.max(1, edge.curveTotal)))
    const fanOffset = (edge.curveIndex - (edge.curveTotal - 1) / 2) * gap
    const curveOffset = edge.curveTotal === 1 ? baseOffset
      : len < 240 ? fanOffset + (fanOffset >= 0 ? 112 : -112) : fanOffset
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

const closeToFirst = computed(() => {
  if (!props.editing || drawingClosed.value || props.points.length < 3 || !hoverGeo.value || dragging.value >= 0) {
    return false
  }
  const first = screen(props.points[0])
  const cur = screen(hoverGeo.value)
  return Math.hypot(cur[0] - first[0], cur[1] - first[1]) <= 22
})

const drawPreview = computed(() => {
  if (!props.editing || drawingClosed.value || !props.points.length || !hoverGeo.value || dragging.value >= 0) {
    return null
  }
  const snappedPoint = closeToFirst.value ? props.points[0] : hoverGeo.value
  const lastPt = props.points[props.points.length - 1]
  const firstPt = props.points[0]
  const lastScreen = screen(lastPt)
  const targetScreen = screen(snappedPoint)
  const firstScreen = screen(firstPt)
  const previewPts = closeToFirst.value ? props.points : [...props.points, snappedPoint]
  const previewAreaHa = previewPts.length >= 3 ? Math.round((area(previewPts) / 10000) * 100) / 100 : null
  return {
    from: lastScreen,
    to: targetScreen,
    first: firstScreen,
    edgeLabel: distance(lastPt, snappedPoint),
    edgeMid: [(lastScreen[0] + targetScreen[0]) / 2, (lastScreen[1] + targetScreen[1]) / 2] as Point,
    polygonPoints: previewPts.length >= 3 ? path(previewPts) : '',
    showClosingEdge: !closeToFirst.value && props.points.length >= 2,
    areaHa: previewAreaHa,
    areaAt: [targetScreen[0], Math.max(24, targetScreen[1] - 28)] as Point,
  }
})

const dragLiveArea = computed(() => {
  if (!props.editing || dragging.value < 0 || props.points.length < 3) return null
  const pt = props.points[dragging.value]
  if (!pt) return null
  const at = screen(pt)
  return {
    ha: Math.round((area(props.points) / 10000) * 100) / 100,
    at: [at[0], Math.max(28, at[1] - 34)] as Point,
  }
})

const firstVertexScreen = computed(() => (props.points.length ? screen(props.points[0]) : null))

function updateHoverFromMouse(e: MouseEvent | PointerEvent) {
  if (!props.editing || drawingClosed.value || dragging.value >= 0) return
  hoverGeo.value = geo(e)
}

function clearHover() {
  hoverGeo.value = null
}

function closeDrawingPolygon() {
  if (!props.editing || props.points.length < 3) return
  drawingClosed.value = true
  hoverGeo.value = null
}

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
  hoverStatus: 'origin' as 'target' | 'origin' | 'empty',
})

function hitTestZoneAll(point: Point): Zone | null {
  for (const item of tacticalPolygons.value) {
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
  dragState.hoverStatus = 'origin'
  try {
    ;(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId)
  } catch {
    // Fallback cleanly when synthetic pointer events do not support capture
  }
}

function moveBubbleDrag(e: PointerEvent) {
  if (!dragState.active || e.pointerId !== dragState.pointerId) return
  const rect = view.value?.getBoundingClientRect()
  if (!rect) return
  if (!dragState.moved && Math.hypot(e.clientX - dragState.startClientX, e.clientY - dragState.startClientY) < 10) {
    return
  }
  if (!dragState.moved) {
    dragState.moved = true
    layerOpen.value = false
    emit('drag-transfer-start')
  }
  dragState.localX = e.clientX - rect.left
  dragState.localY = e.clientY - rect.top
  const hit = hitTestZoneAll(geo(e))
  if (hit && hit.id !== dragState.fromZoneId) {
    dragState.hoverZoneId = hit.id
    dragState.hoverZoneName = hit.name
    dragState.hoverStatus = 'target'
  } else if (hit && hit.id === dragState.fromZoneId) {
    dragState.hoverZoneId = null
    dragState.hoverZoneName = ''
    dragState.hoverStatus = 'origin'
  } else {
    dragState.hoverZoneId = null
    dragState.hoverZoneName = ''
    dragState.hoverStatus = 'empty'
  }
}

function endBubbleDrag(e: PointerEvent, zone: Zone) {
  if (!dragState.active || e.pointerId !== dragState.pointerId) return
  const didMove = dragState.moved
  const fromZoneId = dragState.fromZoneId
  const toZoneId = dragState.hoverZoneId
  cancelBubbleDrag()
  if (!didMove) {
    emit('open-flocks', zone)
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
  dragState.hoverStatus = 'origin'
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
  if (!props.editing || props.points.length >= 999 || drawingClosed.value) return
  const now = performance.now()
  if (props.points.length >= 3) {
    const first = screen(props.points[0])
    const incoming = screen(point)
    if (Math.hypot(incoming[0] - first[0], incoming[1] - first[1]) <= 18) {
      closeDrawingPolygon()
      return
    }
  }
  if (props.points.length >= 1) {
    const prev = screen(props.points[props.points.length - 1])
    const incoming = screen(point)
    if (now - lastAddAt < 320 && Math.hypot(incoming[0] - prev[0], incoming[1] - prev[1]) <= 6) {
      if (props.points.length >= 3) closeDrawingPolygon()
      return
    }
  }
  lastAddAt = now
  emit('change', [...props.points, point])
}

function dragStart(e: PointerEvent, i: number) {
  if ((!props.editing && !props.movable) || e.button !== 0 || !e.isPrimary) return
  vertex.value = -1
  hoverGeo.value = null
  start = [e.clientX, e.clientY]
  moved = false
  dragging.value = i
  try {
    ;(e.currentTarget as SVGCircleElement).setPointerCapture(e.pointerId)
  } catch {
    // Ignore when pointer capture is unavailable
  }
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
  const idx = dragging.value
  dragging.value = -1
  if (!moved && props.editing && idx >= 0) {
    if (idx === 0 && !drawingClosed.value && props.points.length >= 3) {
      closeDrawingPolygon()
      return
    }
    vertex.value = idx
    coords.value = [...props.points[vertex.value]]
  }
}

function remove(i: number) {
  if (!props.editing) return
  const reopened = props.points.length <= 3 && drawingClosed.value
  if (reopened) {
    drawingClosed.value = false
    emit('vertex-reopened')
  }
  vertex.value = -1
  emit('change', props.points.filter((_, index) => index !== i))
}

function midpointDown(e: PointerEvent, i: number) {
  if (!props.editing || props.points.length >= 999 || e.button !== 0 || !e.isPrimary) return
  vertex.value = -1
  hoverGeo.value = null
  const next = [...props.points]
  const a = next[i]
  const b = next[(i + 1) % next.length]
  next.splice(i + 1, 0, [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2])
  emit('change', next, false)
  start = [e.clientX, e.clientY]
  moved = true
  dragging.value = i + 1
  try {
    ;(e.currentTarget as SVGCircleElement).setPointerCapture(e.pointerId)
  } catch {
    // Ignore when pointer capture is unavailable
  }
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
  const north = props.locator ? 0 : Math.max(78, (topbar.value?.offsetHeight ?? 0) + 24)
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

function fitTransfer(edge: MapTransferEdge) {
  const endpoints = tacticalZones.value.filter(z => z.id === edge.fromZoneId || z.id === edge.toZoneId)
  fitPoints(endpoints.flatMap(z => z.boundary_geojson?.coordinates[0] ?? []))
}

defineExpose({
  fit,
  fitZone,
  fitTransfer,
  navigate,
  replay,
  isLayerOpen: () => layerOpen.value,
  closeLayer: () => {
    layerOpen.value = false
  },
  isDraggingBubble: () => dragState.active,
  cancelDrag: cancelBubbleDrag,
  hasActiveVertex: () => vertex.value !== -1,
  clearVertex: () => {
    vertex.value = -1
  },
  isFullscreen: () => fullscreen.value,
  exitFullscreen: () => {
    fullscreen.value = false
  },
  getZoom: () => zoom.value,
})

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
    if (topbar.value) view.value?.style.setProperty('--controls-top', `${topbar.value.offsetHeight + 20}px`)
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
  if (topbar.value) observer.observe(topbar.value)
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
        if (tacticalReadOnly.value) {
          handleBlankMapClick()
          return
        }
        if (event.latLng) add([event.latLng.lng(), event.latLng.lat()])
      }),
      map.addListener('dblclick', () => {
        if (props.editing && !drawingClosed.value && props.points.length >= 3) {
          closeDrawingPolygon()
        }
      }),
      map.addListener('mousemove', (event: google.maps.MapMouseEvent) => {
        if (!props.editing || drawingClosed.value || dragging.value >= 0 || !event.latLng) return
        hoverGeo.value = [Number(event.latLng.lng().toFixed(8)), Number(event.latLng.lat().toFixed(8))]
      }),
      map.addListener('mouseout', () => {
        clearHover()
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

    <div v-if="commandMode && $slots.topbar" ref="topbar" class="map-topbar-wrap">
      <slot name="topbar" />
    </div>

    <slot name="drawer" />
    <slot name="sandbox" :screen-action="screenAction" :toggle-fullscreen="toggleFullscreen" />

    <div
      ref="view"
      class="map-view"
      :inert="!!$slots.sandbox"
      :style="{ visibility: $slots.sandbox ? 'hidden' : undefined }"
      :class="{
        gridmap: grid,
        'is-dragging-transfer': dragState.active && dragState.moved,
        'is-drawing-open': editing && !drawingClosed,
      }"
      :data-source="grid ? 'grid' : layer"
      :aria-busy="!grid && loading"
      :data-map-error="failure"
      @pointerleave="clearHover"
    >
      <div v-show="!grid" ref="tile" class="tiles"></div>
      <div
        v-if="grid"
        class="gridpad"
        data-testid="map-grid-background"
        @click="tacticalReadOnly ? handleBlankMapClick() : add(geo($event))"
        @dblclick.prevent="closeDrawingPolygon"
        @pointermove="updateHoverFromMouse"
      ></div>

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
            :stroke-width="item.endpoint ? 4 : item.isDropTarget || item.overlay?.pressureColor ? 3.5 : item.isHovered ? 3.2 : item.isSelected ? 3 : 2"
            :stroke-dasharray="item.dimmed ? '5 4' : item.isDropTarget ? '8 4' : undefined"
            :stroke-opacity="item.dimmed ? 0.36 : 0.96"
            :fill="item.isDropTarget ? hexAlpha(item.color, 0.42) : item.isSelected ? hexAlpha(item.color, 0.32) : item.isHovered ? hexAlpha(item.color, 0.33) : item.dimmed ? hexAlpha(item.color, 0.06) : hexAlpha(item.color, 0.21)"
            class="pick tactical-polygon"
            :class="{
              'drop-target': item.isDropTarget,
              'drag-source': item.isDragSource,
              'route-endpoint': item.endpoint,
              'under-pressure': item.overlay?.pressureColor,
              'is-hovered': item.isHovered,
            }"
            @mouseenter="hoveredZoneId = item.z.id"
            @mouseleave="hoveredZoneId === item.z.id && (hoveredZoneId = null)"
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
              :stroke="dragState.hoverStatus === 'target' ? '#4ADE80' : '#94A3B8'"
              stroke-width="2.2"
              stroke-dasharray="6 4"
              stroke-linecap="round"
            />
            <circle
              :cx="dragState.localX"
              :cy="dragState.localY"
              r="5"
              :fill="dragState.hoverStatus === 'target' ? '#4ADE80' : '#94A3B8'"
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
          <!-- Live rubber-band drawing preview -->
          <g v-if="drawPreview" class="draw-preview">
            <polygon
              v-if="drawPreview.polygonPoints"
              :points="drawPreview.polygonPoints"
              :fill="hexAlpha(currentColor, 0.14)"
              stroke="none"
            />
            <line
              v-if="drawPreview.showClosingEdge"
              :x1="drawPreview.to[0]"
              :y1="drawPreview.to[1]"
              :x2="drawPreview.first[0]"
              :y2="drawPreview.first[1]"
              stroke="rgba(255, 255, 255, 0.7)"
              stroke-width="1.6"
              stroke-dasharray="4 4"
            />
            <line
              :x1="drawPreview.from[0]"
              :y1="drawPreview.from[1]"
              :x2="drawPreview.to[0]"
              :y2="drawPreview.to[1]"
              :stroke="closeToFirst ? '#4ADE80' : '#FFFFFF'"
              stroke-width="2.2"
              stroke-dasharray="6 4"
            />
            <text :x="drawPreview.edgeMid[0]" :y="drawPreview.edgeMid[1] - 10">{{ drawPreview.edgeLabel }}</text>
          </g>
          <g
            v-for="o in legacyZones"
            :key="'badge-' + o.z.id"
            :transform="`translate(${o.at[0]}, ${o.at[1]})`"
            :class="{ pick: !editing && !locator }"
            @click.stop="!editing && emit('choose', o.z)"
          >
            <title>{{ o.z.name }}{{ !editing && o.count > 0 ? ' · ' + t('zoneDeviceBadge', { n: o.count }) : '' }}</title>
            <template v-if="!editing && o.count > 0">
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
              <circle r="9" class="midpoint-handle" />
              <path d="M-3.5 0 H3.5 M0 -3.5 V3.5" class="midpoint-plus" />
              <circle
                r="20"
                fill="transparent"
                class="hit insert"
                :data-testid="'map-edge-midpoint-' + i"
                @pointerdown.stop="midpointDown($event, i)"
                @pointermove="move"
                @pointerup="endDrag"
                @pointercancel="dragging = -1"
                @click.stop
              >
                <title>{{ t('mapInsertMidpointHint') }}</title>
              </circle>
            </g>
          </g>
          <g v-for="(pt, i) in points" :key="i" :transform="`translate(${screen(pt)})`">
            <circle
              v-if="editing && i === 0 && !drawingClosed && points.length >= 3"
              :r="closeToFirst ? 15 : 12"
              class="vertex-close-ring"
              :class="{ 'is-ready': closeToFirst }"
            />
            <circle
              :r="editing && i === 0 && !drawingClosed ? 8 : 7"
              class="vertex"
              :class="{
                active: vertex === i || dragging === i,
                'is-start': editing && i === 0 && !drawingClosed,
                'is-close-ready': editing && i === 0 && closeToFirst,
              }"
            />
            <circle
              v-if="editing"
              r="20"
              fill="transparent"
              class="hit handle"
              :data-testid="'map-vertex-' + i"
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

      <!-- Live drawing area / close-polygon floating hints -->
      <div v-if="editing && (drawPreview?.areaHa != null || dragLiveArea || (closeToFirst && firstVertexScreen))" class="map-overlays">
        <div
          v-if="closeToFirst && firstVertexScreen"
          class="draw-floating-pill draw-floating-pill--close"
          data-testid="map-close-polygon-hint"
          :style="{ left: `${firstVertexScreen[0]}px`, top: `${Math.max(24, firstVertexScreen[1] - 28)}px` }"
        >
          {{ t('mapCloseFirstVertexHint') }}
        </div>
        <div
          v-else-if="drawPreview?.areaHa != null"
          class="draw-floating-pill"
          data-testid="map-preview-area-badge"
          :style="{ left: `${drawPreview.areaAt[0]}px`, top: `${drawPreview.areaAt[1]}px` }"
        >
          {{ drawPreview.areaHa.toLocaleString(locale, { maximumFractionDigits: 2 }) }} ha
        </div>
        <div
          v-if="dragLiveArea"
          class="draw-floating-pill draw-floating-pill--drag"
          data-testid="map-drag-area-badge"
          :style="{ left: `${dragLiveArea.at[0]}px`, top: `${dragLiveArea.at[1]}px` }"
        >
          {{ dragLiveArea.ha.toLocaleString(locale, { maximumFractionDigits: 2 }) }} ha
        </div>
      </div>

      <!-- Tactical HTML Overlays: Ground-stroked paddock names, standalone prominent flock badges, optional device pins & transfer badges -->
      <div v-if="tacticalReadOnly" class="map-overlays">
        <span v-if="replayFrame" class="replay-caption" data-testid="map-replay-caption">
          {{ t(replayFrame.shared ? 'mapReplayShared' : 'mapReplayIndirect') }}
        </span>
        <template v-for="item in tacticalPolygons" :key="'ov-' + item.z.id">
          <div
            v-if="item.inView && !item.dimmed"
            class="paddock-overlay"
            :class="{
              'is-selected': item.isSelected,
              'is-drop-target': item.isDropTarget,
              'route-endpoint': item.endpoint,
              'is-replaying': playback && item.endpoint,
            }"
            :style="{ left: `${item.at[0]}px`, top: `${item.at[1]}px` }"
          >
            <!-- Standalone Prominent Flock Badge (Visual Hero) -->
            <NTooltip
              v-if="item.overlay && item.hasStock"
              placement="top"
              :keep-alive-on-hover="false"
              :style="{ pointerEvents: 'none' }"
              :disabled="!item.overlay.hasWithholding || dragState.active"
            >
              <template #trigger>
                <button
                  type="button"
                  class="flock-badge"
                  :class="{
                    'is-draggable': canDragTransfer,
                    'is-dragging': item.isDragSource,
                    'is-withholding': item.overlay.hasWithholding,
                    'is-selected': item.isSelected,
                  }"
                  :style="{ '--zone-accent': item.color }"
                  :data-testid="'map-flock-bubble-' + item.z.id"
                  :title="flockBubbleTitle(item.z.name, item.overlay)"
                  @mousedown.stop
                  @click.stop="(!canDragTransfer || $event.detail === 0) && emit('open-flocks', item.z)"
                  @pointerdown.stop="startBubbleDrag($event, item.z, item.at, `${item.overlay.totalHead} ${t('headUnit')}`)"
                  @pointermove="moveBubbleDrag"
                  @pointerup="endBubbleDrag($event, item.z)"
                  @pointercancel="cancelBubbleDrag"
                >
                  <IconGlyph name="sheep" :size="16" class="flock-badge__icon" />
                  <span class="flock-badge__count">{{ replayFrame?.counts[item.z.id] ?? item.overlay.totalHead }}</span>
                  <span
                    v-if="item.overlay.hasWithholding"
                    class="flock-badge__whp"
                    :data-testid="'map-flock-whp-badge-' + item.z.id"
                    :aria-label="t('whpMapTooltipTitle')"
                  >
                    W
                  </span>
                </button>
              </template>
              <div class="whp-map-tooltip" :data-testid="'map-flock-whp-tooltip-' + item.z.id">
                <div class="whp-map-tooltip__head">
                  <span class="whp-map-tooltip__mark">{{ t('map3dWarning') }}</span>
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

            <!-- Ground-Stroked Paddock Name (No dark pill background) -->
            <button
              type="button"
              class="zone-ground-label"
              :class="{ 'is-selected': item.isSelected, 'is-hovered': item.isHovered }"
              :data-testid="'map-zone-label-' + item.z.id"
              :title="item.z.name"
              @mouseenter="hoveredZoneId = item.z.id"
              @mouseleave="hoveredZoneId === item.z.id && (hoveredZoneId = null)"
              @mousedown.stop
              @click.stop="emit('choose', item.z)"
            >
              <span class="zone-ground-label__name">{{ item.z.name }}</span>
              <span
                v-if="item.overlay?.restDays != null && !item.hasStock && !item.endpoint"
                class="zone-ground-label__rest"
                :data-testid="'map-rest-' + item.z.id"
              >
                {{ t('mapRestDays', { n: item.overlay.restDays }) }}
              </span>
              <span v-if="showDseLabels && item.overlay?.dseText" class="zone-ground-label__dse">
                {{ item.overlay.dseText }}
              </span>
            </button>

            <!-- Independent Device Pin Markers (Only when Device Layer toggle is ON) -->
            <div v-if="item.expandDevices && item.overlay?.devices.length" class="zone-device-pins">
              <button
                v-for="dev in item.overlay.devices"
                :key="dev.id"
                type="button"
                class="device-pin"
                :data-testid="'map-device-' + dev.id"
                :title="`${dev.name} (${t(dev.product_type)})`"
                @mousedown.stop
                @click.stop="emit('choose-device', item.z)"
              >
                <span class="device-pin__dot" :class="{ 'is-online': dev.online }" />
                <IconGlyph :name="dev.product_type" :size="14" />
                <span class="device-pin__name">{{ dev.name }}</span>
              </button>
            </div>
          </div>
        </template>

        <!-- 72h Recent Transfer Midpoint Badges with In-Place Locked Actions -->
        <template v-for="rt in renderedTransfers" :key="'pill-' + rt.edge.id">
          <div
            v-if="rt.inView"
            class="transfer-pill-wrap"
            :class="{
              'is-locked': lockedTransferId === rt.edge.id,
              'route-muted': focusEdge && focusEdge.id !== rt.edge.id,
              'route-active': focusEdge?.id === rt.edge.id,
            }"
            :style="{ left: `${rt.midX}px`, top: `${rt.midY}px` }"
            @mouseenter="emit('hover-transfer', rt.edge.id)"
            @mouseleave="emit('hover-transfer', null)"
          >
            <button
              type="button"
              class="transfer-pill"
              :aria-pressed="lockedTransferId === rt.edge.id"
              :class="{ 'is-camera': rt.edge.isCamera, 'is-locked': lockedTransferId === rt.edge.id }"
              @focus="emit('hover-transfer', rt.edge.id)"
              @blur="emit('hover-transfer', null)"
              :data-testid="'map-transfer-arrow-' + rt.edge.id"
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
            <div
              v-if="lockedTransferId === rt.edge.id"
              class="transfer-pill-actions"
              data-testid="map-transfer-inline-actions"
              @mousedown.stop
              @click.stop
            >
              <button
                type="button"
                class="transfer-inline-btn"
                data-testid="map-transfer-details-btn"
                @click="emit('open-transfer-detail', rt.edge.transfer)"
              >
                {{ t('viewDetail') }}
              </button>
              <button
                type="button"
                class="transfer-inline-btn is-replay"
                data-testid="map-transfer-replay-btn"
                @click="emit('replay-transfer', rt.edge)"
              >
                {{ t('mapTransferReplay') }}
              </button>
              <button
                type="button"
                class="transfer-inline-btn is-close"
                data-testid="map-transfer-unlock-btn"
                :aria-label="t('close')"
                :title="t('close')"
                @click="emit('clear-transfer-lock')"
              >
                <IconGlyph name="close" :size="14" />
              </button>
            </div>
          </div>
        </template>

        <!-- Floating Drag Ghost -->
        <div
          v-if="dragState.active && dragState.moved"
          class="drag-ghost"
          :class="{
            'has-target': dragState.hoverStatus === 'target',
            'is-invalid': dragState.hoverStatus !== 'target',
          }"
          :data-drop-status="dragState.hoverStatus"
          data-testid="map-drag-ghost"
          :style="{ left: `${dragState.localX}px`, top: `${dragState.localY - 34}px` }"
        >
          <span class="drag-ghost__mob">{{ dragState.fromZoneName }} · {{ dragState.headText }}</span>
          <span class="drag-ghost__hint">
            {{
              dragState.hoverStatus === 'target'
                ? t('mapTransferDropInto', { name: dragState.hoverZoneName })
                : dragState.hoverStatus === 'origin'
                  ? t('mapTransferDropSameZone', { name: dragState.fromZoneName })
                  : t('mapTransferDropInvalid')
            }}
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
          @click="toggleFullscreen"
        >
          <template #icon><IconGlyph :name="screenAction" /></template>
        </NButton>
        <NButton
          v-if="!locator"
          quaternary
          size="small"
          class="map-ctrl-btn"
          :class="{ 'has-active-layer': tacticalReadOnly && deviceLayer }"
          data-testid="map-basemap-btn"
          :title="t('layers')"
          :aria-label="t('layers')"
          :aria-expanded="layerOpen"
          @click="layerOpen = !layerOpen"
        >
          <template #icon><IconGlyph name="layers" /></template>
        </NButton>
        <div v-if="layerOpen" class="layer-panel" data-testid="map-layer-panel">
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
          <div v-if="tacticalReadOnly" class="layer-divider" />
          <NButton
            v-if="tacticalReadOnly"
            quaternary
            size="small"
            class="layer-choice-btn"
            data-testid="map-device-layer"
            :aria-pressed="deviceLayer"
            @click="toggleDeviceLayer"
          >
            <template #icon><IconGlyph name="devices" /></template>
            {{ deviceLayer ? t('mapDeviceLayerOn') : t('mapDeviceLayerOff') }}
          </NButton>
        </div>
        <div v-if="!locator" class="map-controls-divider" />
        <NButton
          quaternary
          size="small"
          class="map-ctrl-btn"
          data-testid="map-fit-all-btn"
          :aria-label="t('mapFitAll')"
          :title="t('mapFitAll')"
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
          :title="t('zoomIn')"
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
          :title="t('zoomOut')"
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

    <div v-if="!$slots.sandbox" class="map-footer">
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
  transition: fill 0.14s ease, stroke-width 0.14s ease, filter 0.14s ease;
}
.tactical-polygon.is-hovered {
  filter: drop-shadow(0 0 4px rgba(255, 255, 255, 0.48));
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
.transfer-pill.route-active {
  z-index: 3;
  outline: 2px solid #fff;
  outline-offset: 2px;
  border-radius: 14px;
}
.paddock-overlay.is-replaying { transform: translate(-50%, -145%); pointer-events: none; }
.paddock-overlay.is-replaying .flock-badge,
.paddock-overlay.is-replaying .zone-ground-label { pointer-events: none; }
.replay-flock { pointer-events: none; }
.replay-caption {
  position: absolute;
  bottom: 42px;
  left: 50%;
  transform: translateX(-50%);
  background: #201e1a;
  color: #fff4d5;
  font-size: 12px;
  font-weight: 650;
  font-variant-numeric: tabular-nums;
  border-radius: 20px;
  padding: 6px 12px;
  white-space: nowrap;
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
.map-view.is-drawing-open .gridpad,
.map-view.is-drawing-open .tiles {
  cursor: crosshair;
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
.vertex.is-start {
  fill: #ffffff;
  stroke: #16a34a;
  stroke-width: 3px;
}
.vertex.is-close-ready {
  fill: #4ade80;
  stroke: #ffffff;
  stroke-width: 3px;
}
.vertex-close-ring {
  fill: rgba(74, 222, 128, 0.22);
  stroke: #4ade80;
  stroke-width: 2px;
  pointer-events: none;
  transition: r 0.12s ease;
}
.vertex-close-ring.is-ready {
  fill: rgba(74, 222, 128, 0.36);
  stroke-width: 2.5px;
}
.draw-preview {
  pointer-events: none;
}
.draw-floating-pill {
  position: absolute;
  transform: translate(-50%, -100%);
  pointer-events: none;
  padding: 4px 10px;
  border-radius: 999px;
  background: rgba(15, 23, 42, 0.88);
  color: #f8fafc;
  border: 1px solid rgba(255, 255, 255, 0.28);
  font-size: 12px;
  font-weight: 700;
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
  box-shadow: 0 4px 12px rgba(0, 0, 0, 0.32);
}
.draw-floating-pill--close {
  background: #14532d;
  border-color: #4ade80;
  color: #dcfce7;
}
.draw-floating-pill--drag {
  background: rgba(24, 24, 27, 0.92);
  border-color: #f39a50;
  color: #ffedd5;
}
.midpoint-handle {
  fill: rgba(255, 255, 255, 0.84);
  stroke: rgba(15, 23, 42, 0.78);
  stroke-width: 1.5px;
  pointer-events: none;
  transition: fill 0.12s ease, transform 0.12s ease;
}
.midpoint-plus {
  stroke: #0f172a;
  stroke-width: 1.8px;
  stroke-linecap: round;
  pointer-events: none;
}
g:has(> .insert:hover) > .midpoint-handle {
  fill: #ffffff;
  stroke: var(--brand-accent);
  stroke-width: 2px;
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
  gap: 5px;
  pointer-events: none;
  user-select: none;
}
/* Ground-stroked paddock label (Google Maps style, no opaque pill) */
.zone-ground-label {
  pointer-events: auto;
  background: transparent;
  border: none;
  padding: 2px 4px;
  margin: 0;
  display: inline-flex;
  flex-direction: column;
  align-items: center;
  gap: 1px;
  cursor: pointer;
  touch-action: manipulation;
  max-width: 136px;
  transition: transform 0.14s ease;
}
.zone-ground-label:hover {
  transform: scale(1.04);
}
.zone-ground-label__name {
  max-width: 132px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  color: #ffffff;
  font-size: 13px;
  font-weight: 700;
  letter-spacing: 0.015em;
  line-height: 1.25;
  -webkit-text-stroke: 3.4px rgba(15, 23, 42, 0.92);
  paint-order: stroke fill;
  text-shadow: 0 1px 3px rgba(0, 0, 0, 0.92), 0 0 8px rgba(0, 0, 0, 0.55);
}
.zone-ground-label.is-selected .zone-ground-label__name {
  color: #fef08a;
}
.zone-ground-label__rest {
  color: #a7f3d0;
  font-size: 11px;
  font-weight: 700;
  font-variant-numeric: tabular-nums;
  line-height: 1.2;
  white-space: nowrap;
  -webkit-text-stroke: 2.6px rgba(15, 23, 42, 0.92);
  paint-order: stroke fill;
  text-shadow: 0 1px 2px rgba(0, 0, 0, 0.88);
}
.zone-ground-label__dse {
  color: #fde68a;
  font-size: 11px;
  font-weight: 700;
  font-variant-numeric: tabular-nums;
  line-height: 1.2;
  white-space: nowrap;
  -webkit-text-stroke: 2.6px rgba(15, 23, 42, 0.92);
  paint-order: stroke fill;
  text-shadow: 0 1px 2px rgba(0, 0, 0, 0.88);
}
/* Standalone prominent flock badge (Visual Hero) */
.flock-badge {
  position: relative;
  pointer-events: auto;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  min-height: 40px;
  min-width: 58px;
  padding: 6px 13px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.97);
  color: #18181b;
  border: 2px solid var(--zone-accent, #f39a50);
  box-shadow: 0 4px 14px rgba(15, 23, 42, 0.36), 0 1px 3px rgba(0, 0, 0, 0.28);
  font-size: 14.5px;
  font-weight: 800;
  font-variant-numeric: tabular-nums;
  line-height: 1;
  cursor: pointer;
  touch-action: manipulation;
  transition: transform 0.14s ease, border-color 0.14s ease, box-shadow 0.14s ease;
}
.flock-badge__icon {
  color: #d97706;
  flex: none;
}
.flock-badge__count {
  color: #18181b;
  letter-spacing: -0.01em;
}
.flock-badge.is-draggable {
  touch-action: none;
  cursor: grab;
}
.flock-badge:hover {
  transform: translateY(-1px) scale(1.04);
  box-shadow: 0 6px 18px rgba(15, 23, 42, 0.44);
}
.flock-badge.is-selected {
  outline: 2.5px solid #ffffff;
  outline-offset: 2px;
}
.flock-badge.is-dragging {
  opacity: 0.48;
  cursor: grabbing;
}
.flock-badge.is-withholding {
  border-color: #dc2626;
  box-shadow: 0 4px 16px rgba(220, 38, 38, 0.36), 0 1px 3px rgba(0, 0, 0, 0.25);
}
.flock-badge__whp {
  position: absolute;
  top: -7px;
  right: -7px;
  display: inline-grid;
  place-items: center;
  width: 20px;
  height: 20px;
  border-radius: 999px;
  background: #dc2626;
  color: #ffffff;
  border: 2px solid #ffffff;
  box-shadow: 0 2px 6px rgba(220, 38, 38, 0.5);
  font-size: 10.5px;
  font-weight: 850;
  line-height: 1;
}
/* Independent device pins (only visible when device layer is toggled ON) */
.zone-device-pins {
  pointer-events: auto;
  display: flex;
  flex-wrap: wrap;
  justify-content: center;
  gap: 4px;
  max-width: 196px;
  margin-top: 2px;
}
.device-pin {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 4px 9px;
  border-radius: 999px;
  background: rgba(15, 23, 42, 0.92);
  color: #f1f5f9;
  border: 1.5px solid rgba(56, 189, 248, 0.72);
  box-shadow: 0 3px 10px rgba(0, 0, 0, 0.34);
  font-size: 11.5px;
  font-weight: 600;
  cursor: pointer;
  max-width: 152px;
  transition: transform 0.12s ease, border-color 0.12s ease;
}
.device-pin:hover {
  transform: translateY(-1px);
  border-color: #7dd3fc;
}
.device-pin__dot {
  width: 6px;
  height: 6px;
  border-radius: 999px;
  background: #94a3b8;
  flex: none;
}
.device-pin__dot.is-online {
  background: #4ade80;
}
.device-pin__name {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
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
.transfer-pill-wrap {
  position: absolute;
  transform: translate(-50%, -50%);
  pointer-events: auto;
  display: inline-flex;
  align-items: center;
  gap: 6px;
  z-index: 2;
  transition: opacity 0.15s ease;
}
.transfer-pill-wrap.route-active,
.transfer-pill-wrap.is-locked {
  z-index: 4;
}
.transfer-pill {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  min-height: 36px;
  padding: 5px 11px;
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
  transform: scale(1.04);
  box-shadow: 0 6px 18px rgba(0, 0, 0, 0.45);
}
.transfer-pill.is-locked {
  outline: 2px solid #ffffff;
  outline-offset: 2px;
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
.transfer-pill-actions {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  padding: 3px;
  border-radius: 999px;
  background: rgba(15, 23, 42, 0.94);
  border: 1px solid rgba(255, 255, 255, 0.26);
  box-shadow: 0 6px 20px rgba(0, 0, 0, 0.42);
}
.transfer-inline-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-height: 40px;
  padding: 0 11px;
  border: none;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.12);
  color: #f8fafc;
  font-size: 12px;
  font-weight: 650;
  white-space: nowrap;
  cursor: pointer;
  transition: background-color 0.14s ease, color 0.14s ease;
}
.transfer-inline-btn:hover {
  background: rgba(255, 255, 255, 0.24);
}
.transfer-inline-btn.is-replay {
  background: rgba(243, 154, 80, 0.24);
  color: #fed7aa;
}
.transfer-inline-btn.is-replay:hover {
  background: rgba(243, 154, 80, 0.4);
  color: #ffffff;
}
.transfer-inline-btn.is-close {
  min-width: 40px;
  padding: 0;
  background: transparent;
  color: #cbd5e1;
}
.transfer-inline-btn.is-close:hover {
  background: rgba(255, 255, 255, 0.16);
  color: #ffffff;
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
  padding: 7px 12px;
  border-radius: 10px;
  background: rgba(20, 20, 22, 0.94);
  border: 1.5px solid #94a3b8;
  color: #ffffff;
  white-space: nowrap;
  box-shadow: 0 10px 28px rgba(0, 0, 0, 0.42);
  transition: border-color 0.12s ease, background-color 0.12s ease;
}
.drag-ghost.has-target {
  border-color: #4ade80;
  background: rgba(15, 39, 25, 0.95);
}
.drag-ghost.is-invalid {
  border-color: rgba(148, 163, 184, 0.72);
  background: rgba(30, 41, 59, 0.92);
}
.drag-ghost__mob {
  font-size: 12px;
  font-weight: 700;
}
.drag-ghost__hint {
  font-size: 11px;
  color: #cbd5e1;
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
  top: var(--controls-top, 72px);
  right: calc(12px + var(--right-inset, 0px));
}
.layer-panel {
  right: calc(100% + 6px);
  top: 0;
}
.layer-divider,
.map-controls-divider {
  height: 1px;
  background: rgba(255, 255, 255, 0.18);
  margin: 2px 4px;
}
.map-ctrl-btn.has-active-layer {
  position: relative;
}
.map-ctrl-btn.has-active-layer::after {
  content: '';
  position: absolute;
  top: 5px;
  right: 5px;
  width: 7px;
  height: 7px;
  border-radius: 999px;
  background: #38bdf8;
  box-shadow: 0 0 0 1.5px rgba(15, 23, 42, 0.85);
}
.map-controls :deep(.map-ctrl-btn),
.layer-panel :deep(.layer-choice-btn) {
  color: #ffffff;
  min-width: 40px;
  height: 40px;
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

  .vertex-edit {
    display: grid;
    grid-template-columns: 1fr 1fr auto;
  }
}
@media (pointer: coarse), (max-width: 1180px) {
  .map-controls :deep(.map-ctrl-btn), .layer-panel :deep(.layer-choice-btn),
  .transfer-pill, .flock-badge, .device-pin, .vertex-edit :deep(.n-button) {
    min-width: 44px;
    min-height: 44px;
  }
  .flock-badge {
    min-width: 62px;
    padding: 8px 14px;
    font-size: 15px;
  }
  .zone-ground-label {
    min-height: 40px;
    justify-content: center;
    padding: 4px 8px;
  }
  .transfer-pill { justify-content: center; }
  .layer-panel :deep(.layer-choice-btn) { width: auto; padding-inline: 12px; }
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
