<script setup lang="ts">
import { cloneVNode, computed, defineAsyncComponent, h, nextTick, onMounted, onUnmounted, reactive, ref, watch, type VNode } from 'vue'
import {
  NButton,
  NCheckbox,
  NInput,
  NInputNumber,
  NPopover,
  NSelect,
  NTooltip,
  useMessage,
  useNotification,
} from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { useRoute } from 'vue-router'
import Choice from '../Choice.vue'
import { MConfirmModal, inputTestAttrs } from '../components/ui'
import { useDirty } from '../guard'
import MapPinDialog from './map/MapPinDialog.vue'
import type { MapPin } from './map/types'
import BoundaryMap from './BoundaryMap.vue'
import type { LightingSelection } from './map3d/lighting'
import { area, boundaryIssue } from './geometry'
import IconGlyph from './IconGlyph.vue'
import RanchWeatherBar from './RanchWeatherBar.vue'
import MapOverviewDrawer from './map/MapOverviewDrawer.vue'
import TransferConfirmModal from './map/TransferConfirmModal.vue'
import TransferDetailModal from './map/TransferDetailModal.vue'
import ZoneDetailDrawer, { type ZoneDrawerTab } from './map/ZoneDetailDrawer.vue'
import { indexTaskTargets, matchesZoneFilters, summarizeZoneTasks } from './map/zoneTasks'
import { useRanchToday } from './useRanchToday'
import ZoneFlocksModal from './map/ZoneFlocksModal.vue'
import {
  buildColorLegend,
  computeZoneColors,
  effectiveDsePerHa,
  effectiveZoneAreaHa,
  pressureColor,
  restDays,
  stockingLimits,
} from './map/coloring'
import type {
  MapColorMode,
  MapFilters,
  MapFixedAsset,
  MapMemberItem,
  MapSummaryDevice,
  MapSummaryFlock,
  MapSummaryTransfer,
  MapSummaryZone,
  MapTaskItem,
  MapTransferEdge,
  ZoneMapSummary,
  ZoneOverlayData,
} from './map/types'
import { visualCenter, pointInPolygon } from './zoneColors'
import {
  byId,
  useAction,
  useRanch,
  type Device,
  type Enterprise,
  type Flock,
  type Point,
  type Zone,
} from './workspace'

const POLL_INTERVAL_MS = 20_000
const RanchSandbox3D = defineAsyncComponent(() => import('./map3d/RanchSandbox3D.vue'))

const { t, locale } = useI18n()
const route = useRoute()
const {
  api,
  maintain,
  ranch,
  canReadAssets,
  canOperateAssets,
  canReadTasks,
  canCreateTasks,
} = useRanch()
const { run, busy, error } = useAction()
const toast = useMessage()
const notification = useNotification()

const zones = ref<Zone[]>([])
const devices = ref<Device[]>([])
const fixedAssets = ref<MapFixedAsset[]>([])
const activeAssets = computed(() => fixedAssets.value.filter(asset => asset.status !== 'DISPOSED'))
const flocks = ref<Flock[]>([])
const enterprises = ref<Enterprise[]>([])
const tasks = ref<MapTaskItem[]>([])
const members = ref<MapMemberItem[]>([])
const mapSummary = ref<ZoneMapSummary | null>(null)

// Tactical read-only state (default on entry)
const editMode = ref(false)
const overviewOpen = ref(false)
const detailOpen = ref(false)
const flocksModalOpen = ref(false)
const highlightFlockId = ref<string | null>(null)
const selectedZoneId = ref<string | null>(null)
const colorMode = ref<MapColorMode>('zone')
const filterOpen = ref(false)
const marking = ref(false)
const pinDraft = ref<MapPin>()
function markPin(point: Point) {
  const zone = zones.value.find(z => z.boundary_geojson && pointInPolygon(point, z.boundary_geojson.coordinates[0]))
  pinDraft.value = { id: '', zone_id: zone?.id ?? null, pin_type: 'GATE', status: 'ACTIVE',
    name: '', notes: '', lng: point[0], lat: point[1] }
  marking.value = false
}
const showDevicesLayer = ref(false)
const searchQuery = ref('')
const searchFocused = ref(false)
const activeTransferDetail = ref<MapSummaryTransfer | null>(null)

const filters = reactive<MapFilters>({
  enterpriseId: '',
  landUse: '',
  hasFlocksOnly: false,
  hasDevicesOnly: false,
  hasTasksOnly: false,
  showTransfers: true,
})

watch(
  () => filters.hasDevicesOnly,
  only => {
    if (only) showDevicesLayer.value = true
  },
)

// Edit mode state
const editingZone = ref<Zone | undefined>(undefined)
const removing = ref(false)
const name = ref('')
const targetDse = ref<number | null>(null)
const areaHa = ref<number | null>(null)
const areaManuallyEdited = ref(false)
const landUse = ref('PASTURE')
const enterpriseId = ref<string | null>(null)
const points = ref<Point[]>([])
const history = ref<Point[][]>([])
const redo = ref<Point[][]>([])
const moreAttrsOpen = ref(false)
const drawingClosed = ref(false)

// Drag-and-drop / quick transfer confirmation bar state
interface PendingTransfer {
  fromZoneId: string
  toZoneId: string | null
  flockId: string | null
  notes: string
}
const pendingTransfer = ref<PendingTransfer | null>(null)
const transferAction = useAction()

const map = ref<InstanceType<typeof BoundaryMap>>()
const sandbox = ref<InstanceType<typeof RanchSandbox3D>>()
const viewMode = ref<'2d' | '3d'>('2d')
const lightingMode = ref<LightingSelection>('auto')
function switchView(mode: '2d' | '3d') {
  map.value?.closeLayer()
  clearTransferLock()
  if (viewMode.value === '3d' && mode === '2d' && detailOpen.value && selectedZone.value) {
    map.value?.fitZone(selectedZone.value)
  }
  marking.value = false
  viewMode.value = mode
}
function fitZone(zone: Zone) {
  if (viewMode.value === '3d') sandbox.value?.fitZone(zone)
  else map.value?.fitZone(zone)
}
const detailDrawerRef = ref<InstanceType<typeof ZoneDetailDrawer>>()

const home: Point = [ranch.longitude ?? 133.7751, ranch.latitude ?? -25.2744]
const number = (n: number, maxDigits = 3) => n.toLocaleString(locale.value, { maximumFractionDigits: maxDigits })

const localToday = useRanchToday(ranch.time_zone)

const selectedZone = computed<Zone | null>(() =>
  selectedZoneId.value ? zones.value.find(z => z.id === selectedZoneId.value) ?? null : null,
)

const others = computed(() => zones.value.filter(z => z.id !== editingZone.value?.id))
const issue = computed(() => boundaryIssue(points.value))
const sqm = computed(() => area(points.value))

const originalPoints = () => editingZone.value?.boundary_geojson?.coordinates[0].slice(0, -1) ?? []

const checkDirty = useDirty(
  () =>
    editMode.value &&
    (name.value !== (editingZone.value?.name ?? '') ||
      targetDse.value !== (editingZone.value?.target_dse_per_ha ?? null) ||
      areaHa.value !== (editingZone.value?.area_ha ?? null) ||
      landUse.value !== (editingZone.value?.land_use ?? 'PASTURE') ||
      enterpriseId.value !== (editingZone.value?.enterprise_id ?? null) ||
      JSON.stringify(points.value) !== JSON.stringify(originalPoints())),
)

// Synthesize summary fallback when asset:read is unavailable
const effectiveSummary = computed<ZoneMapSummary>(() => {
  if (mapSummary.value) return mapSummary.value
  const zoneSummaries: MapSummaryZone[] = zones.value.map(z => {
    const zFlocks = flocks.value.filter(f => f.zone_id === z.id && f.status === 'active')
    const totalHead = zFlocks.reduce((sum, f) => sum + (f.quantity ?? 0), 0)
    const totalDse = zFlocks.reduce((sum, f) => sum + (f.quantity ?? 0) * (f.dse_per_head ?? 0), 0)
    const ha = z.area_ha != null && z.area_ha > 0 ? z.area_ha : null
    return {
      id: z.id,
      name: z.name,
      target_dse_per_ha: z.target_dse_per_ha ?? null,
      last_grazed_at: null,
      zone_withholding_until: null,
      area_ha: z.area_ha ?? null,
      total_head: totalHead,
      total_dse: totalDse,
      dse_per_ha: ha ? totalDse / ha : null,
      flocks: zFlocks.map(f => ({
        id: f.id,
        name: f.name,
        quantity: f.quantity,
        dse_per_head: f.dse_per_head ?? null,
        in_withholding: f.in_withholding ?? false,
        withholding_until: f.withholding_until ?? null,
      })),
    }
  })
  const activeDevices: MapSummaryDevice[] = devices.value
    .filter(d => d.status === 'active' && d.zone_id)
    .map(d => ({
      id: d.id,
      name: d.name,
      product_type: d.product_type,
      status: d.status,
      zone_id: d.zone_id,
      online: true,
    }))
  return { zones: zoneSummaries, devices: activeDevices, recent_transfers: [], pins: [], pending_transfer_tasks: [] }
})

const summaryByZone = computed<Record<string, MapSummaryZone>>(() => {
  const out: Record<string, MapSummaryZone> = {}
  for (const item of effectiveSummary.value.zones) {
    out[item.id] = item
  }
  return out
})

const devicesByZone = computed<Record<string, MapSummaryDevice[]>>(() => {
  const out: Record<string, MapSummaryDevice[]> = {}
  for (const d of effectiveSummary.value.devices) {
    if (!d.zone_id) continue
    ;(out[d.zone_id] ??= []).push(d)
  }
  return out
})

const deviceCounts = computed(() => {
  const counts: Record<string, number> = {}
  for (const [zId, list] of Object.entries(devicesByZone.value)) {
    counts[zId] = list.length
  }
  return counts
})

const mapLoadedZoneCount = computed(() =>
  zones.value.length > 0 ? zones.value.length : effectiveSummary.value.zones.length,
)

const hasSecondaryAttrOverride = computed(
  () => targetDse.value !== null || landUse.value !== 'PASTURE' || enterpriseId.value !== null,
)

const taskTargets = computed(() => indexTaskTargets(flocks.value, fixedAssets.value, devices.value))
const zoneTasks = computed(() => summarizeZoneTasks(canReadTasks ? tasks.value : [], taskTargets.value, localToday.value))
const selectedTaskGroup = computed(() => selectedZoneId.value ? zoneTasks.value.get(selectedZoneId.value) : undefined)

const activeFilterCount = computed(() => {
  let count = 0
  if (filters.enterpriseId) count += 1
  if (filters.landUse) count += 1
  if (filters.hasFlocksOnly) count += 1
  if (filters.hasDevicesOnly) count += 1
  if (filters.hasTasksOnly) count += 1
  if (!filters.showTransfers) count += 1
  return count
})

const filteredZoneIds = computed<Set<string>>(() => {
  const ids = new Set<string>()
  for (const z of zones.value) {
    if (matchesZoneFilters(
      z, filters, summaryByZone.value[z.id]?.flocks.length ?? 0,
      devicesByZone.value[z.id]?.length ?? 0, zoneTasks.value.get(z.id)?.counts.openTaskCount ?? 0,
    )) ids.add(z.id)
  }
  return ids
})

const zoneColors = computed(() =>
  computeZoneColors(colorMode.value, zones.value, enterprises.value, summaryByZone.value, ranch.state_code),
)

const colorLegend = computed(() =>
  buildColorLegend(colorMode.value, enterprises.value, zones.value, t),
)

const colorModeOptions = computed(() => [
  { label: t('mapColor_zone'), value: 'zone' },
  { label: t('mapColor_enterprise'), value: 'enterprise' },
  { label: t('mapColor_land_use'), value: 'land_use' },
  { label: t('mapColor_stocking'), value: 'stocking' },
])

function renderColorModeOption({ node, option }: { node: VNode; option: { value?: string | number } }) {
  return cloneVNode(node, { 'data-testid': 'map-color-mode-select-option-' + String(option.value ?? '') })
}

const zoneOverlays = computed<Record<string, ZoneOverlayData>>(() => {
  const out: Record<string, ZoneOverlayData> = {}
  const activeIds = filteredZoneIds.value
  const assetCounts = new Map<string, number>()
  for (const asset of activeAssets.value) {
    if (asset.zone_id) assetCounts.set(asset.zone_id, (assetCounts.get(asset.zone_id) ?? 0) + 1)
  }
  const rotation = colorMode.value === 'zone' || colorMode.value === 'stocking'
  for (const z of zones.value) {
    const summary = summaryByZone.value[z.id]
    const areaHaVal = effectiveZoneAreaHa(z, summary)
    const dseVal = effectiveDsePerHa(z, summary)
    const zDevices = devicesByZone.value[z.id] ?? []
    const summaryFlocks = summary?.flocks ?? []
    const withholdingFlocks = summaryFlocks
      .filter(f => Boolean(f.in_withholding))
      .map(f => ({ id: f.id, name: f.name, withholdingUntil: f.withholding_until ?? null }))
    const maxWithholdingUntil =
      withholdingFlocks
        .map(f => f.withholdingUntil)
        .filter((v): v is string => Boolean(v))
        .sort()
        .at(-1) ?? null
    out[z.id] = {
      zoneId: z.id,
      name: z.name,
      areaHa: areaHaVal,
      areaText: areaHaVal != null ? `${number(areaHaVal, 1)} ha` : '',
      totalHead: Number(summary?.total_head ?? 0),
      totalDse: Number(summary?.total_dse ?? 0),
      dsePerHa: dseVal,
      pendingZones: effectiveSummary.value.pending_transfer_tasks
        .filter(task => summaryFlocks.some(f => f.id === task.flock_id)).map(task => byId(zones.value, task.to_zone_id)),
      restDays: summary?.total_head === 0 ? restDays(summary.last_grazed_at, localToday.value) : null,
      pressureColor: rotation ? pressureColor(dseVal, stockingLimits(summary?.target_dse_per_ha, ranch.state_code)) : null,
      dseText: dseVal != null ? `${number(dseVal, 1)} DSE/ha` : '',
      flockCount: summaryFlocks.length,
      flocks: summaryFlocks.map(f => {
        const full = flockById.value[f.id]
        return { ...f, species: full?.species ?? f.species, breed: full?.breed ?? f.breed }
      }),
      hasWithholding: withholdingFlocks.length > 0,
      withholdingFlocks,
      maxWithholdingUntil,
      devices: zDevices,
      assetCount: assetCounts.get(z.id) ?? 0,
      ...(zoneTasks.value.get(z.id)?.counts ?? { openTaskCount: 0, overdueTaskCount: 0, inProgressTaskCount: 0 }),
      dimmed: !activeIds.has(z.id),
    }
  }
  return out
})

const flockById = computed<Record<string, Flock>>(() => {
  const out: Record<string, Flock> = {}
  for (const f of flocks.value) out[f.id] = f
  return out
})

const summaryFlockById = computed<Record<string, MapSummaryFlock>>(() => {
  const out: Record<string, MapSummaryFlock> = {}
  for (const z of effectiveSummary.value.zones) {
    for (const f of z.flocks) out[f.id] = f
  }
  return out
})

const transferEdges = computed<MapTransferEdge[]>(() => {
  const centers = new Map<string, Point>()
  const names = new Map<string, string>()
  for (const z of zones.value) {
    names.set(z.id, z.name)
    const ring = z.boundary_geojson?.coordinates[0]?.slice(0, -1)
    if (ring && ring.length >= 3) {
      centers.set(z.id, visualCenter(ring))
    }
  }
  const eligible = effectiveSummary.value.recent_transfers.filter(
    tr =>
      tr.from_zone_id &&
      tr.to_zone_id &&
      tr.from_zone_id !== tr.to_zone_id &&
      (!filters.hasTasksOnly || (filteredZoneIds.value.has(tr.from_zone_id) && filteredZoneIds.value.has(tr.to_zone_id))) &&
      centers.has(tr.from_zone_id) &&
      centers.has(tr.to_zone_id),
  )
  // 同一对分区共用一组偏移，双向路线也分开排列。
  const pairGroups = new Map<string, MapSummaryTransfer[]>()
  for (const tr of eligible) {
    const key = [tr.from_zone_id, tr.to_zone_id].sort().join('|')
    const list = pairGroups.get(key) ?? []
    list.push(tr)
    pairGroups.set(key, list)
  }
  const out: MapTransferEdge[] = []
  for (const tr of eligible) {
    const key = [tr.from_zone_id, tr.to_zone_id].sort().join('|')
    const group = pairGroups.get(key) ?? [tr]
    const curveIndex = group.indexOf(tr)
    // headcount_delta 是畜群自身的数量修正，不能作为实际转移量。
    const flockQty = summaryFlockById.value[tr.flock_id]?.quantity ?? flockById.value[tr.flock_id]?.quantity ?? null
    out.push({
      id: tr.id,
      transfer: tr,
      flock: flockById.value[tr.flock_id],
      fromZoneId: tr.from_zone_id!,
      toZoneId: tr.to_zone_id,
      fromPoint: centers.get(tr.from_zone_id!)!,
      toPoint: centers.get(tr.to_zone_id)!,
      fromZoneName: names.get(tr.from_zone_id!) ?? tr.from_zone_id!.slice(0, 8),
      toZoneName: names.get(tr.to_zone_id) ?? tr.to_zone_id.slice(0, 8),
      displayHeadcount: flockQty,
      isCamera: tr.source_ref_type === 'CAMERA_SESSION',
      curveIndex: tr.from_zone_id! < tr.to_zone_id ? curveIndex : group.length - 1 - curveIndex,
      curveTotal: group.length,
    })
  }
  return out
})

const hoveredTransfer = ref<string | null>(null)
const lockedTransferId = ref<string | null>(null)

const lockedEdge = computed(() => transferEdges.value.find(edge => edge.id === lockedTransferId.value))

function clearTransferLock() {
  hoveredTransfer.value = null
  lockedTransferId.value = null
}

watch([editMode, () => filters.showTransfers], clearTransferLock)
watch(transferEdges, () => {
  if (!lockedEdge.value) clearTransferLock()
})

async function toggleTransferLock(id: string, fit = true) {
  const edge = transferEdges.value.find(item => item.id === id)
  if (!edge || viewMode.value === '3d') {
    activeTransferDetail.value = effectiveSummary.value.recent_transfers.find(tr => tr.id === id) ?? null
    return
  }
  const unlock = lockedTransferId.value === id
  clearTransferLock()
  if (unlock) return
  filters.showTransfers = true
  await nextTick()
  lockedTransferId.value = id
  if (fit) map.value?.fitTransfer(edge)
}

type RanchSearchMatch = {
  id: string
  kind: 'zone' | 'flock' | 'device'
  icon: string
  title: string
  detail: string
  zone: Zone
  flockId?: string
  deviceId?: string
}

const searchMatches = computed<RanchSearchMatch[]>(() => {
  const q = searchQuery.value.trim().toLowerCase()
  const matches: RanchSearchMatch[] = []
  const byZone = new Map(zones.value.map(z => [z.id, z]))
  for (const zone of zones.value) {
    if (!q || zone.name.toLowerCase().includes(q)) {
      matches.push({
        id: zone.id,
        kind: 'zone',
        icon: 'fence',
        title: zone.name,
        detail: [t('mapSearchZoneType'), zoneOverlays.value[zone.id]?.areaText || t('noBoundary')].join(' · '),
        zone,
      })
    }
  }
  if (q) {
    for (const flock of flocks.value) {
      if (!flock.zone_id || ![flock.name, flock.number].some(value => value.toLowerCase().includes(q))) continue
      const zone = byZone.get(flock.zone_id)
      if (zone) {
        matches.push({
          id: `flock-${flock.id}`,
          kind: 'flock',
          icon: flock.species || 'SHEEP',
          title: flock.name,
          detail: `${t('mapSearchFlockType')} · ${flock.number} · ${zone.name}`,
          zone,
          flockId: flock.id,
        })
      }
    }
    for (const device of devices.value) {
      if (!device.zone_id || ![device.name, device.device_sn].some(value => value.toLowerCase().includes(q))) continue
      const zone = byZone.get(device.zone_id)
      if (zone) {
        matches.push({
          id: `device-${device.id}`,
          kind: 'device',
          icon: device.product_type,
          title: device.name,
          detail: `${t('mapSearchDeviceType')} · ${device.device_sn} · ${zone.name}`,
          zone,
          deviceId: device.id,
        })
      }
    }
  }
  return q ? matches : matches.slice(0, 8)
})

const viewport = ref(window.innerWidth)
function updateViewport() { viewport.value = window.innerWidth }
const detailWidth = computed(() => Math.min(460, Math.max(340, viewport.value * 0.38), viewport.value - 48))
const rightInset = computed(() => editMode.value ? 0 : detailOpen.value ? detailWidth.value : overviewOpen.value ? 348 : 0)

const editZoneOptions = computed(() =>
  zones.value.map(z => ({ label: z.name, value: z.id })),
)

const saveDisabledReason = computed<string>(() => {
  if (busy.value) return ''
  if (!name.value.trim()) return t('mapSaveDisabledNoName')
  if (issue.value === 'threePoints') return t('threePoints')
  if (issue.value === 'intersection') return t('intersection')
  if (issue.value) return t(issue.value)
  return ''
})

// Pending transfer options (enriched with WHP status from both summary & flocks)
const pendingFromZone = computed(() =>
  pendingTransfer.value ? zones.value.find(z => z.id === pendingTransfer.value!.fromZoneId) ?? null : null,
)
const pendingSourceFlocks = computed<MapSummaryFlock[]>(() => {
  if (!pendingTransfer.value) return []
  const fromSummary = summaryByZone.value[pendingTransfer.value.fromZoneId]?.flocks ?? []
  if (fromSummary.length) {
    return fromSummary.map(sf => {
      const full = flockById.value[sf.id]
      return {
        ...sf,
        in_withholding: Boolean(sf.in_withholding || full?.in_withholding),
        withholding_until: sf.withholding_until || full?.withholding_until || null,
      }
    })
  }
  return flocks.value
    .filter(f => f.zone_id === pendingTransfer.value!.fromZoneId && f.status === 'active')
    .map(f => ({
      id: f.id,
      name: f.name,
      quantity: f.quantity,
      dse_per_head: f.dse_per_head ?? null,
      in_withholding: Boolean(f.in_withholding),
      withholding_until: f.withholding_until ?? null,
    }))
})
const pendingTargetZones = computed(() =>
  zones.value.filter(z => z.id !== pendingTransfer.value?.fromZoneId),
)

// --- Search & Navigation ---
function selectZoneFromMap(zone: Zone, tab: ZoneDrawerTab = 'flocks') {
  if (editMode.value) return
  clearTransferLock()
  overviewOpen.value = false
  flocksModalOpen.value = false
  highlightFlockId.value = null
  selectedZoneId.value = zone.id
  detailOpen.value = true
  void nextTick(() => detailDrawerRef.value?.setActiveTab(tab))
}

function openZoneDevicesFromMap(zone: Zone) {
  selectZoneFromMap(zone, 'devices')
}

function openZoneTasks(zone: Zone) {
  if (canReadTasks && !editMode.value) focusAndOpenZone(zone, 'activity')
}

function openFlocksModalFromMap(zone: Zone, targetFlockId: string | null = null) {
  if (editMode.value) return
  clearTransferLock()
  overviewOpen.value = false
  detailOpen.value = false
  selectedZoneId.value = zone.id
  highlightFlockId.value = targetFlockId
  flocksModalOpen.value = true
}

function handleDragTransferStart() {
  detailOpen.value = false
  overviewOpen.value = false
  filterOpen.value = false
  searchFocused.value = false
}

function handleBlankMapClick() {
  if (editMode.value) return
  filterOpen.value = false
  searchFocused.value = false
  if (lockedTransferId.value) {
    clearTransferLock()
    return
  }
  if (detailOpen.value || overviewOpen.value || selectedZoneId.value) {
    detailOpen.value = false
    overviewOpen.value = false
    selectedZoneId.value = null
  }
}

function handleQuickCountFromModal(payload: { zone: Zone; flock: Flock }) {
  if (!canOperateAssets) return
  selectedZoneId.value = payload.zone.id
  detailDrawerRef.value?.openQuickMovement(payload.flock, 'COUNT_ADJUST', payload.zone)
}

function focusAndOpenZone(zone: Zone, tab: ZoneDrawerTab = 'flocks') {
  searchFocused.value = false
  searchQuery.value = ''
  if (!editMode.value) {
    selectZoneFromMap(zone, tab)
    void nextTick(() => fitZone(zone))
  } else {
    void loadZoneIntoEditor(zone)
  }
}

function handleSearchSelect(match: RanchSearchMatch) {
  searchFocused.value = false
  searchQuery.value = ''
  if (document.activeElement instanceof HTMLElement) {
    document.activeElement.blur()
  }
  if (editMode.value) {
    void loadZoneIntoEditor(match.zone)
    return
  }
  if (match.kind === 'flock') {
    openFlocksModalFromMap(match.zone, match.flockId ?? null)
    void nextTick(() => fitZone(match.zone))
    return
  }
  if (match.kind === 'device') {
    showDevicesLayer.value = true
    openZoneDevicesFromMap(match.zone)
    void nextTick(() => fitZone(match.zone))
    return
  }
  selectZoneFromMap(match.zone)
  void nextTick(() => fitZone(match.zone))
}

function leaveSearch(event: FocusEvent) {
  if (!(event.currentTarget as HTMLElement).contains(event.relatedTarget as Node | null)) searchFocused.value = false
}

function dismissSearch(event: KeyboardEvent) {
  if (event.isComposing) return
  searchFocused.value = false
  // 全屏搜索收起后移出输入框，让下一次 Esc 回到地图的关闭栈。
  if (map.value?.isFullscreen() && event.target instanceof HTMLInputElement) event.target.blur()
}

function handleSearchEnter() {
  const raw = searchQuery.value.trim()
  if (!raw) return
  const pair = raw.split(/[,，]/).map(v => (v.trim() ? Number(v) : NaN))
  if (pair.length === 2 && Number.isFinite(pair[0]) && Number.isFinite(pair[1]) && Math.abs(pair[0]) <= 180 && Math.abs(pair[1]) <= 90) {
    searchFocused.value = false
    if (viewMode.value === '3d') switchView('2d')
    map.value?.navigate([pair[0], pair[1]], 15)
    return
  }
  const first = searchMatches.value[0]
  if (first) {
    handleSearchSelect(first)
  }
}

function clearFilters() {
  filters.enterpriseId = ''
  filters.landUse = ''
  filters.hasFlocksOnly = false
  filters.hasDevicesOnly = false
  filters.hasTasksOnly = false
  filters.showTransfers = true
}

// --- Edit Mode Workflow ---
function syncAutoAreaFromPoints(pts: Point[]) {
  if (areaManuallyEdited.value) return
  if (pts.length >= 3) {
    const computedSqm = area(pts)
    areaHa.value = Math.round((computedSqm / 10000) * 100) / 100
  } else {
    areaHa.value = null
  }
}

function handleAreaUpdate(val: number | null) {
  if (val === areaHa.value) return
  areaHa.value = val
  areaManuallyEdited.value = true
}

function hydrateEditor(zone?: Zone) {
  error.value = ''
  editingZone.value = zone
  name.value = zone?.name ?? ''
  targetDse.value = zone?.target_dse_per_ha ?? null
  areaHa.value = zone?.area_ha ?? null
  areaManuallyEdited.value = false
  landUse.value = zone?.land_use ?? 'PASTURE'
  enterpriseId.value = zone?.enterprise_id ?? null
  points.value = zone?.boundary_geojson?.coordinates[0].slice(0, -1) ?? []
  history.value = []
  redo.value = []
  moreAttrsOpen.value = false
  drawingClosed.value = points.value.length >= 3
  void nextTick(() => {
    if (zone?.boundary_geojson) map.value?.fitZone(zone)
    else map.value?.fit()
  })
}

function exitEditMode(focusZone?: Zone) {
  editMode.value = false
  editingZone.value = undefined
  name.value = ''
  areaHa.value = null
  areaManuallyEdited.value = false
  targetDse.value = null
  landUse.value = 'PASTURE'
  enterpriseId.value = null
  points.value = []
  history.value = []
  redo.value = []
  error.value = ''
  moreAttrsOpen.value = false
  drawingClosed.value = false
  if (focusZone) {
    selectedZoneId.value = focusZone.id
  }
  void nextTick(() => {
    if (focusZone?.boundary_geojson) map.value?.fitZone(focusZone)
    else map.value?.fit()
  })
}

async function loadZoneIntoEditor(zone?: Zone) {
  if (editMode.value && !(await checkDirty())) return
  hydrateEditor(zone)
}

async function toggleEditMode(targetZone?: Zone) {
  marking.value = false
  if (!maintain) return
  if (editMode.value) {
    if (!(await checkDirty())) return
    exitEditMode()
    return
  }
  pendingTransfer.value = null
  detailOpen.value = false
  overviewOpen.value = false
  flocksModalOpen.value = false
  activeTransferDetail.value = null
  switchView('2d')
  editMode.value = true
  // 只有从分区抽屉点击「编辑边界」时才载入该分区；从顶栏进入默认空白新建态。
  hydrateEditor(targetZone)
}

function handleEditZoneChange(id: string | null) {
  const z = id ? zones.value.find(item => item.id === id) : undefined
  void loadZoneIntoEditor(z)
}

function undoChange(reverse = false) {
  if (!editMode.value || busy.value) return
  const source = reverse ? redo : history
  const target = reverse ? history : redo
  if (source.value.length) {
    target.value.push(points.value)
    points.value = source.value.pop()!
    if (points.value.length === 0) areaManuallyEdited.value = false
    syncAutoAreaFromPoints(points.value)
  }
}

function handleGlobalKeydown(e: KeyboardEvent) {
  if (e.isComposing) return
  const active = document.activeElement
  const isEditable =
    active instanceof HTMLInputElement ||
    active instanceof HTMLTextAreaElement ||
    active instanceof HTMLSelectElement ||
    (active instanceof HTMLElement && active.isContentEditable)

  if (editMode.value && !isEditable && (e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'z') {
    e.preventDefault()
    undoChange(e.shiftKey)
    return
  }

  if (e.key !== 'Escape' || pinDraft.value) return
  if (marking.value) {
    marking.value = false
    return
  }
  if (isEditable) return
  // Let nested confirm/sub-drawers handle their own Escape
  if (removing.value) return
  if (
    document.querySelector(
      '[data-testid="zone-quick-movement-drawer"], [data-testid="zone-quick-task-drawer"], [data-testid="zone-quick-treatment-drawer"], [data-testid="zone-sale-whp-modal"], .n-dialog',
    )
  ) {
    return
  }

  if (map.value?.isDraggingBubble()) {
    map.value.cancelDrag()
    e.preventDefault()
    e.stopImmediatePropagation()
    return
  }

  // 1. Layer panel / filter popover / more attributes popover / search dropdown
  if (map.value?.isLayerOpen()) {
    map.value.closeLayer()
    e.preventDefault()
    e.stopImmediatePropagation()
    return
  }
  if (filterOpen.value) {
    filterOpen.value = false
    e.preventDefault()
    e.stopImmediatePropagation()
    return
  }
  if (moreAttrsOpen.value) {
    moreAttrsOpen.value = false
    e.preventDefault()
    e.stopImmediatePropagation()
    return
  }
  if (searchFocused.value) {
    searchFocused.value = false
    e.preventDefault()
    e.stopImmediatePropagation()
    return
  }

  // 2. Centered modals (TransferConfirmModal / ZoneFlocksModal / TransferDetailModal)
  if (pendingTransfer.value) {
    if (!transferAction.busy.value) {
      pendingTransfer.value = null
      transferAction.error.value = ''
    }
    e.preventDefault()
    e.stopImmediatePropagation()
    return
  }
  if (flocksModalOpen.value) {
    flocksModalOpen.value = false
    highlightFlockId.value = null
    e.preventDefault()
    e.stopImmediatePropagation()
    return
  }
  if (activeTransferDetail.value) {
    activeTransferDetail.value = null
    e.preventDefault()
    e.stopImmediatePropagation()
    return
  }

  // 3. Right drawers (ZoneDetailDrawer / MapOverviewDrawer)
  if (detailOpen.value) {
    detailOpen.value = false
    e.preventDefault()
    e.stopImmediatePropagation()
    return
  }
  if (overviewOpen.value) {
    overviewOpen.value = false
    e.preventDefault()
    e.stopImmediatePropagation()
    return
  }

  // 4. Transfer route lock
  if (lockedTransferId.value) {
    clearTransferLock()
    e.preventDefault()
    e.stopImmediatePropagation()
    return
  }

  // 5. Edit mode: active vertex -> undo last unclosed vertex -> cancelEdit (dirty check)
  if (editMode.value) {
    if (map.value?.hasActiveVertex()) {
      map.value.clearVertex()
      e.preventDefault()
      e.stopImmediatePropagation()
      return
    }
    if (!drawingClosed.value && points.value.length > 0) {
      changePoints(points.value.slice(0, -1))
      e.preventDefault()
      e.stopImmediatePropagation()
      return
    }
    e.preventDefault()
    e.stopImmediatePropagation()
    void cancelEdit()
    return
  }

  if (map.value?.isFullscreen()) {
    map.value.exitFullscreen()
    e.preventDefault()
    e.stopImmediatePropagation()
  }
}

function handleVertexReopened() {
  toast.info(t('mapVertexReopenedHint'))
}

function changePoints(next: Point[], continuing = false) {
  if (busy.value) return
  if (!continuing) {
    history.value.push(points.value)
    redo.value = []
  }
  if (next.length === 0) {
    areaManuallyEdited.value = false
  }
  points.value = next
  syncAutoAreaFromPoints(next)
}

async function cancelEdit() {
  if (!(await checkDirty())) return
  exitEditMode()
}

function saveZone() {
  if (!name.value.trim() || issue.value) return
  void run(async () => {
    const current = editingZone.value
    const body = {
      name: name.value.trim(),
      version: current?.version,
      target_dse_per_ha: targetDse.value,
      area_ha: areaHa.value,
      land_use: landUse.value,
      enterprise_id: enterpriseId.value,
      boundary_geojson:
        JSON.stringify(originalPoints()) === JSON.stringify(points.value)
          ? undefined
          : points.value.length
            ? { type: 'Polygon', coordinates: [[...points.value, points.value[0]]] }
            : null,
    }
    const saved = await api<Zone>(current ? '/zones/' + current.id : '/zones', current ? 'PATCH' : 'POST', body)
    zones.value = current ? zones.value.map(z => (z.id === saved.id ? saved : z)) : [...zones.value, saved]
    toast.success(t('saved'))
    exitEditMode(saved)
    await refreshSummaryAndFlocks(true)
  })
}

function removeZone() {
  if (!editingZone.value) return
  void run(async () => {
    const deletedId = editingZone.value!.id
    await api('/zones/' + deletedId, 'DELETE')
    zones.value = zones.value.filter(z => z.id !== deletedId)
    if (selectedZoneId.value === deletedId) selectedZoneId.value = null
    removing.value = false
    exitEditMode()
    await refreshSummaryAndFlocks(true)
  })
}

// --- Drag-to-Transfer & Quick Transfer ---
function openTransferConfirm(fromZoneId: string, toZoneId: string | null, preferredFlockId?: string) {
  transferAction.error.value = ''
  const sourceFlocks =
    summaryByZone.value[fromZoneId]?.flocks ??
    flocks.value
      .filter(f => f.zone_id === fromZoneId && f.status === 'active')
      .map(f => ({ id: f.id, name: f.name, quantity: f.quantity, dse_per_head: f.dse_per_head ?? null }))
  const chosenFlock =
    (preferredFlockId ? sourceFlocks.find(f => f.id === preferredFlockId) : null) ??
    sourceFlocks.find(f => f.quantity != null) ??
    sourceFlocks[0]
  if (!chosenFlock) return
  const fallbackTarget = toZoneId ?? zones.value.find(z => z.id !== fromZoneId)?.id ?? null
  pendingTransfer.value = {
    fromZoneId,
    toZoneId: fallbackTarget,
    flockId: chosenFlock.id,
    notes: '',
  }
}

function handleDropTransfer(payload: { fromZoneId: string; toZoneId: string }) {
  if (!canOperateAssets) return
  openTransferConfirm(payload.fromZoneId, payload.toZoneId)
}

function handleQuickTransferFromDrawer(payload: { fromZoneId: string; flockId: string }) {
  if (!canOperateAssets) return
  detailOpen.value = false
  openTransferConfirm(payload.fromZoneId, null, payload.flockId)
}

function confirmPendingTransfer(dispatch: { assignee_user_id: string; planned_date: string } | null) {
  const req = pendingTransfer.value
  if (!req || !req.flockId || !req.toZoneId) return
  void transferAction.run(async () => {
    const flock = pendingSourceFlocks.value.find(f => f.id === req.flockId)
    const zoneLabel = byId(zones.value, req.toZoneId)
    if (dispatch) {
      await api('/tasks', 'POST', {
        ...dispatch, title: t('mapMoveTitle', { flock: flock?.name, zone: zoneLabel }).slice(0, 120),
        activity_code: 'ROTATIONAL_MOVE', task_category: 'LIVESTOCK', target_type: 'FLOCK',
        target_id: req.flockId, to_zone_id: req.toZoneId, planned_qty: flock?.quantity ?? undefined,
        qty_unit: 'head', notes: req.notes.trim(), client_uuid: crypto.randomUUID(),
      })
      pendingTransfer.value = null
      await Promise.all([refreshSummaryAndFlocks(), refreshTasks()])
      toast.success(t('mapMoveSent'))
      return
    }
    await api(`/flocks/${req.flockId}/movements`, 'POST', {
      event_type: 'TRANSFER',
      event_date: localToday.value,
      from_zone_id: req.fromZoneId,
      to_zone_id: req.toZoneId,
      source_ref_type: 'MANUAL',
      client_uuid: crypto.randomUUID(),
      notes: req.notes.trim(),
    })
    const flockLabel = flock?.name ?? ''
    pendingTransfer.value = null
    await refreshSummaryAndFlocks(true)
    toast.success(t('mapTransferSuccess', { flock: flockLabel, zone: zoneLabel }))
  })
}

// --- Data Loading & 20s Visibility-Aware Silent Polling ---
let lastTransferIds = new Set<string>()
let lastFlockMap = new Map<string, { zoneId: string; quantity: number | null; name: string; inWithholding: boolean; withholdingUntil: string | null }>()
let hasSnapshot = false
let pollTimer: number | null = null
let pollInFlight = false
let pollAbort: AbortController | null = null

function captureSnapshot(summary: ZoneMapSummary) {
  lastTransferIds = new Set(summary.recent_transfers.map(tr => tr.id))
  const nextFlocks = new Map<string, { zoneId: string; quantity: number | null; name: string; inWithholding: boolean; withholdingUntil: string | null }>()
  for (const z of summary.zones) {
    for (const f of z.flocks) {
      nextFlocks.set(f.id, {
        zoneId: z.id,
        quantity: f.quantity,
        name: f.name,
        inWithholding: Boolean(f.in_withholding),
        withholdingUntil: f.withholding_until ?? null,
      })
    }
  }
  lastFlockMap = nextFlocks
  hasSnapshot = true
}

async function refreshSummaryAndFlocks(updateBaseline = true) {
  const [nextFlocks, nextSummary] = await Promise.all([
    api<Flock[]>('/flocks').catch(() => flocks.value),
    canReadAssets ? api<ZoneMapSummary>('/zones/map-summary').catch(() => mapSummary.value) : Promise.resolve(null),
  ])
  flocks.value = nextFlocks
  if (nextSummary) {
    mapSummary.value = nextSummary
    if (updateBaseline) captureSnapshot(nextSummary)
  }
}

async function refreshTasks() {
  if (!canReadTasks) return
  tasks.value = await api<MapTaskItem[]>('/tasks').catch(() => tasks.value)
}

function notifyLiveUpdate(messageText: string) {
  notification.info({
    title: t('mapLiveSyncTitle'),
    content: () => h('div', { 'data-testid': 'map-live-sync-toast' }, messageText),
    duration: 5000,
    keepAliveOnHover: true,
  })
}

async function pollMapSummary() {
  if (!canReadAssets || document.hidden || pollInFlight) return
  pollInFlight = true
  pollAbort?.abort()
  const controller = new AbortController()
  pollAbort = controller
  try {
    const next = await api<ZoneMapSummary>('/zones/map-summary', 'GET', undefined, controller.signal)
    if (controller.signal.aborted) return

    if (!hasSnapshot) {
      mapSummary.value = next
      captureSnapshot(next)
      return
    }

    const newTransfers = next.recent_transfers.filter(tr => !lastTransferIds.has(tr.id))
    const reportedFlockIds = new Set(newTransfers.map(tr => tr.flock_id))
    const changedFlocks: { name: string; quantity: number | null }[] = []
    let withholdingChanged = false

    for (const z of next.zones) {
      for (const f of z.flocks) {
        const prev = lastFlockMap.get(f.id)
        if (
          !prev ||
          prev.inWithholding !== Boolean(f.in_withholding) ||
          prev.withholdingUntil !== (f.withholding_until ?? null)
        ) {
          withholdingChanged = true
        }
        if (reportedFlockIds.has(f.id)) continue
        if (!prev || prev.quantity !== f.quantity || prev.zoneId !== z.id) {
          changedFlocks.push({ name: f.name, quantity: f.quantity })
        }
      }
    }

    mapSummary.value = next
    captureSnapshot(next)

    if (newTransfers.length > 0 || changedFlocks.length > 0 || withholdingChanged) {
      const latestFlocks = await api<Flock[]>('/flocks', 'GET', undefined, controller.signal).catch(() => null)
      if (latestFlocks && !controller.signal.aborted) {
        flocks.value = latestFlocks
      }
      if (detailOpen.value && (newTransfers.length > 0 || changedFlocks.length > 0)) {
        void detailDrawerRef.value?.reloadMovements()
      }
      if (newTransfers.length > 0) {
        const newest = newTransfers[0]
        const fromName = newest.from_zone_id ? byId(zones.value, newest.from_zone_id) : t('unassigned')
        const toName = byId(zones.value, newest.to_zone_id)
        const key = newest.source_ref_type === 'CAMERA_SESSION' ? 'mapLiveSyncCameraTransfer' : 'mapLiveSyncTransfer'
        notifyLiveUpdate(t(key, { flock: newest.flock_name, from: fromName, to: toName }))
      } else if (changedFlocks.length === 1) {
        notifyLiveUpdate(
          t('mapLiveSyncCount', {
            flock: changedFlocks[0].name,
            qty: changedFlocks[0].quantity ?? 0,
          }),
        )
      } else if (changedFlocks.length > 1) {
        notifyLiveUpdate(t('mapLiveSyncMultiCount', { n: changedFlocks.length }))
      }
    }
  } catch {
    // Silent background poll: keep current tactical state on transient network hiccups
  } finally {
    pollInFlight = false
  }
}

function stopPolling() {
  if (pollTimer !== null) {
    window.clearInterval(pollTimer)
    pollTimer = null
  }
  pollAbort?.abort()
  pollAbort = null
}

function startPolling() {
  if (pollTimer !== null) {
    window.clearInterval(pollTimer)
    pollTimer = null
  }
  if (!canReadAssets || document.hidden) return
  pollTimer = window.setInterval(() => {
    void pollMapSummary()
  }, POLL_INTERVAL_MS)
}

function handleVisibilityChange() {
  if (document.hidden) {
    stopPolling()
  } else {
    startPolling()
    void pollMapSummary()
  }
}

function handleFocusZoneById(zoneId: string) {
  const z = zones.value.find(item => item.id === zoneId)
  if (!z) return
  activeTransferDetail.value = null
  focusAndOpenZone(z)
}

function applyMapRoute() {
  if (editMode.value) return
  const { view, zone_id, tab } = route.query
  const mode = view === '3d' ? '3d' : '2d'
  if (mode !== viewMode.value) switchView(mode)
  const zone = zones.value.find(item => item.id === zone_id)
  if (zone) {
    activeTransferDetail.value = null
    focusAndOpenZone(zone, tab === 'activity' ? 'activity' : 'flocks')
  } else {
    map.value?.fit()
  }
}

watch([() => route.query.zone_id, () => route.query.view, () => route.query.tab], applyMapRoute)

onMounted(() => {
  window.addEventListener('resize', updateViewport)
  window.addEventListener('keydown', handleGlobalKeydown, true)
  document.addEventListener('visibilitychange', handleVisibilityChange)
  void run(async () => {
    const [zoneList, deviceList, flockList, entList, summaryData, taskList, memberList, assetList] = await Promise.all([
      api<Zone[]>('/zones'),
      api<Device[]>('/devices').catch(() => [] as Device[]),
      api<Flock[]>('/flocks').catch(() => [] as Flock[]),
      api<Enterprise[]>('/enterprises').catch(() => [] as Enterprise[]),
      canReadAssets ? api<ZoneMapSummary>('/zones/map-summary').catch(() => null) : Promise.resolve(null),
      canReadTasks ? api<MapTaskItem[]>('/tasks').catch(() => [] as MapTaskItem[]) : Promise.resolve([] as MapTaskItem[]),
      maintain ? api<MapMemberItem[]>('/members').catch(() => [] as MapMemberItem[]) : [],
      canReadAssets ? api<MapFixedAsset[]>('/fixed-assets').catch(() => [] as MapFixedAsset[]) : Promise.resolve([] as MapFixedAsset[]),
    ])
    zones.value = zoneList
    devices.value = deviceList
    flocks.value = flockList
    enterprises.value = entList
    tasks.value = taskList
    members.value = memberList
    fixedAssets.value = assetList
    if (summaryData) {
      mapSummary.value = summaryData
      captureSnapshot(summaryData)
    }

    await nextTick()
    applyMapRoute()
    startPolling()
  })
})

onUnmounted(() => {
  window.removeEventListener('resize', updateViewport)
  window.removeEventListener('keydown', handleGlobalKeydown, true)
  document.removeEventListener('visibilitychange', handleVisibilityChange)
  stopPolling()
})
</script>

<template>
  <BoundaryMap
    ref="map"
    v-model:marking="marking"
    :pins="editMode ? [] : effectiveSummary.pins"
    :can-mark="canOperateAssets && !editMode"
    @mark-pin="markPin"
    @open-pin="pinDraft = $event"
    canvas
    command-mode
    :all-zones="zones"
    :selected-zone="editMode ? editingZone : (selectedZone ?? undefined)"
    :zone-colors="zoneColors"
    :zone-overlays="zoneOverlays"
    :can-read-tasks="canReadTasks"
    :transfers="filters.showTransfers ? transferEdges : []"
    :hovered-transfer="hoveredTransfer"
    :locked-transfer-id="lockedTransferId"
    @hover-transfer="hoveredTransfer = $event"
    @clear-transfer-lock="clearTransferLock"
    :device-counts="deviceCounts"
    :points="editMode ? points : []"
    :others="editMode ? others : zones"
    :home="home"
    :initial-zoom="ranch.longitude != null && ranch.latitude != null ? 15 : 4"
    :editing="editMode && !busy"
    :can-drag-transfer="canOperateAssets && !editMode && !busy"
    :right-inset="rightInset"
    :show-dse-labels="colorMode === 'stocking'"
    :show-devices="showDevicesLayer"
    @update:show-devices="showDevicesLayer = $event"
    @drawing-closed-change="drawingClosed = $event"
    @vertex-reopened="handleVertexReopened"
    @change="changePoints"
    @choose="selectZoneFromMap"
    @choose-device="openZoneDevicesFromMap"
    @open-tasks="openZoneTasks"
    @open-flocks="z => openFlocksModalFromMap(z, null)"
    @drag-transfer-start="handleDragTransferStart"
    @drop-transfer="handleDropTransfer"
    @select-transfer="toggleTransferLock($event.id, false)"
    @open-transfer-detail="tr => { activeTransferDetail = tr }"
    @blank-click="handleBlankMapClick"
  >
    <template v-if="viewMode === '3d'" #sandbox="{ screenAction, toggleFullscreen }">
      <RanchSandbox3D
        ref="sandbox"
        :pins="effectiveSummary.pins"
        v-model:show-transfers="filters.showTransfers"
        @switch-map="switchView('2d')"
        :screen-action="screenAction"
        @toggle-fullscreen="toggleFullscreen"
        v-model:lighting-mode="lightingMode"
        :time-zone="ranch.time_zone"
        v-model:show-devices="showDevicesLayer"
        :zones="zones"
        :home="home"
        :zone-colors="zoneColors"
        :zone-overlays="zoneOverlays"
        :can-read-tasks="canReadTasks"
        :selected-zone-id="selectedZoneId"
        :filtered-zone-ids="filteredZoneIds"
        :transfers="filters.showTransfers ? transferEdges : []"
        @choose-zone="selectZoneFromMap"
        @open-tasks="openZoneTasks"
        @open-flocks="openFlocksModalFromMap"
        @open-transfer="toggleTransferLock($event)"
        @blank-click="handleBlankMapClick"
        @fallback="switchView('2d')"
      />
    </template>

    <!-- Single-row Top Command Toolbar -->
    <template #topbar>
      <header class="tactical-topbar float-panel" :class="{ compact: rightInset > 0 }" data-testid="map-topbar">
        <template v-if="!editMode">
          <div class="view-mode" role="group" data-testid="map-view-mode-toggle" :aria-label="t('mapViewMode')">
            <button v-for="mode in (['2d','3d'] as const)" :key="mode" type="button"
              :aria-pressed="viewMode === mode" :data-testid="'map-view-' + mode" @click="switchView(mode)">
              {{ t('mapView_' + mode) }}
            </button>
          </div>
          <!-- 1. Filter Popover -->
          <NPopover
            v-model:show="filterOpen"
            trigger="click"
            placement="bottom-start"
            :show-arrow="false"
          >
            <template #trigger>
              <NButton
                size="small"
                :type="activeFilterCount > 0 ? 'primary' : 'default'"
                :ghost="activeFilterCount > 0"
                data-testid="map-filter-btn"
              >
                <template #icon><IconGlyph name="filter" /></template>
                <span>{{ t('mapFilter') }}</span>
                <span v-if="activeFilterCount > 0" class="filter-count">{{ activeFilterCount }}</span>
              </NButton>
            </template>
            <div class="filter-popover" data-testid="map-filter-popover">
              <div class="filter-field">
                <span class="filter-field__label">{{ t('enterprise') }}</span>
                <Choice
                  v-model="filters.enterpriseId"
                  size="small"
                  :items="enterprises"
                  empty="allEnterprises"
                  data-testid="map-filter-enterprise"
                />
              </div>
              <div class="filter-field">
                <span class="filter-field__label">{{ t('landUse') }}</span>
                <Choice
                  v-model="filters.landUse"
                  size="small"
                  :items="['PASTURE', 'CROP', 'FODDER', 'YARD', 'OTHER']"
                  prefix="landUse_"
                  empty="mapFilterAllLandUses"
                  data-testid="map-filter-land-use"
                />
              </div>
              <div class="filter-checks">
                <NCheckbox v-model:checked="filters.hasFlocksOnly" data-testid="map-filter-has-flocks">
                  {{ t('mapFilterHasFlocks') }}
                </NCheckbox>
                <NCheckbox v-model:checked="filters.hasDevicesOnly" data-testid="map-filter-has-devices">
                  {{ t('mapFilterHasDevices') }}
                </NCheckbox>
                <NCheckbox v-if="canReadTasks" v-model:checked="filters.hasTasksOnly" data-testid="map-filter-has-tasks">
                  {{ t('mapFilterHasTasks') }}
                </NCheckbox>
                <NCheckbox v-model:checked="filters.showTransfers" data-testid="map-filter-show-transfers">
                  {{ t('mapFilterShowTransfers') }}
                </NCheckbox>
              </div>
              <div class="filter-actions">
                <NButton
                  size="tiny"
                  quaternary
                  :disabled="activeFilterCount === 0"
                  data-testid="map-filter-clear-btn"
                  @click="clearFilters"
                >
                  {{ t('clearFilters') }}
                </NButton>
              </div>
            </div>
          </NPopover>

          <!-- 2. 4-Mode Coloring Layer Switcher -->
          <NSelect
            v-model:value="colorMode"
            size="small"
            class="topbar-color-select"
            :consistent-menu-width="false"
            :menu-props="{ style: 'min-width: 195px' }"
            :options="colorModeOptions"
            :render-option="renderColorModeOption"
            :aria-label="t('mapColorMode')"
            data-testid="map-color-mode-select"
          />

          <!-- 3. Paddock Search -->
          <div class="topbar-search" @focusout="leaveSearch" @keydown.esc="dismissSearch">
            <NInput
              v-model:value="searchQuery"
              size="small"
              clearable
              :placeholder="t('mapSearchRanchAll')"
              :input-props="inputTestAttrs('map-paddock-search-input', { type: 'search', 'aria-label': t('mapSearchRanchAll') })"
              @focus="searchFocused = true"
              @click="searchFocused = true"
              @keydown.enter.prevent="handleSearchEnter"
            />
            <div v-if="searchFocused && (searchMatches.length || searchQuery.trim())" class="search-dropdown float-panel" data-testid="map-paddock-search-results">
              <button
                v-for="match in searchMatches"
                :key="match.id"
                type="button"
                class="search-item"
                :data-testid="'map-search-result-' + match.id"
                @mousedown.prevent
                @click="handleSearchSelect(match)"
              >
                <span class="search-item__left">
                  <IconGlyph :name="match.icon" :size="16" />
                  <b>{{ match.title }}</b>
                </span>
                <small class="tabular">{{ match.detail }}</small>
              </button>
              <p v-if="!searchMatches.length" class="search-empty">{{ t('noResults') }}</p>
            </div>
          </div>

          <div class="topbar-spacer" />

          <!-- Compact Ranch Weather Pill (auto-hides when available=false) -->
          <RanchWeatherBar variant="pill" />

          <!-- 4. Edit Map Mode Switch -->
          <NButton
            v-if="maintain"
            size="small"
            :disabled="busy"
            data-testid="map-edit-mode-btn"
            @click="toggleEditMode()"
          >
            <template #icon><IconGlyph name="edit" /></template>
            {{ t('mapEditMode') }}
          </NButton>

          <!-- 5. Right Overview List Drawer Toggle -->
          <NButton
            size="small"
            :type="overviewOpen ? 'primary' : 'default'"
            :data-zone-count="mapLoadedZoneCount"
            data-testid="map-overview-drawer-btn"
            @click="detailOpen = false; flocksModalOpen = false; overviewOpen = !overviewOpen"
          >
            <template #icon><IconGlyph name="list" /></template>
            <span data-testid="map-overview-count">{{ t('mapOverviewList') }} ({{ mapLoadedZoneCount }})</span>
          </NButton>
        </template>

        <!-- Edit Mode Single-Row Toolbar -->
        <template v-else>
          <NSelect
            :value="editingZone?.id ?? null"
            size="small"
            class="topbar-edit-select"
            :options="editZoneOptions"
            :placeholder="t('mapEditSelectZone')"
            clearable
            filterable
            :disabled="busy"
            data-testid="map-edit-zone-select"
            :node-props="option => ({ 'data-testid': 'map-edit-zone-option-' + option.value })"
            @update:value="handleEditZoneChange"
          />
          <NButton
            size="small"
            type="primary"
            :disabled="busy"
            data-testid="zone-add-btn"
            @click="loadZoneIntoEditor(undefined)"
          >
            <template #icon><IconGlyph name="plus" /></template>
            {{ t('addZone') }}
          </NButton>
          <NButton
            v-if="editingZone"
            size="small"
            type="error"
            ghost
            :disabled="busy"
            data-testid="zone-remove-btn"
            @click="error = ''; removing = true"
          >
            {{ t('remove') }}
          </NButton>
          <span v-else class="edit-new-hint">{{ t('mapEditNewZoneLabel') }}</span>

          <div class="topbar-spacer" />

          <NButton
            size="small"
            :disabled="busy"
            data-testid="map-edit-mode-btn"
            @click="toggleEditMode()"
          >
            {{ t('mapExitEditMode') }}
          </NButton>
        </template>
      </header>
    </template>

    <!-- Right Overview Drawer & Color Legend -->
    <template #drawer>
      <MapOverviewDrawer
        :open="overviewOpen && !editMode"
        :zones="zones"
        :filtered-zone-ids="filteredZoneIds"
        :summary-by-zone="summaryByZone"
        :zone-colors="zoneColors"
        :flocks="flocks"
        :devices="devices"
        :tasks="tasks"
        :task-targets="taskTargets"
        @open-tasks="openZoneTasks"
        :recent-transfers="effectiveSummary.recent_transfers"
        :locked-transfer-id="lockedTransferId"
        :selected-zone-id="selectedZoneId ?? undefined"
        :can-read-tasks="canReadTasks"
        @close="overviewOpen = false"
        @focus-zone="focusAndOpenZone"
        @hover-transfer="hoveredTransfer = $event"
        @select-transfer="toggleTransferLock($event.id)"
      />

      <div
        v-if="!editMode && !pendingTransfer && colorLegend.length"
        class="map-legend float-panel"
        :class="{ 'sandbox-legend': viewMode === '3d' }"
        data-testid="map-color-legend"
      >
        <span v-for="item in colorLegend" :key="item.key" class="legend-chip">
          <span
            class="legend-swatch"
            :class="{ 'is-dashed': item.dashed }"
            :style="{ background: item.color }"
          />
          <span>{{ item.label }}</span>
        </span>
      </div>
    </template>

    <!-- Bottom Floating Dock: Boundary Edit Dock (Edit Mode Only) -->
    <template #default="{ toggleCoordinate, adding }">
      <p v-if="error && !removing" role="alert" class="alert map-alert">{{ t(error) }}</p>

      <!-- Slimmed Boundary Drawing & Metadata Edit Dock (Edit Mode Only) -->
      <section v-if="editMode" class="float-panel edit-dock" data-testid="zone-edit-dock">
        <div class="dock-info">
          <NInput
            v-model:value="name"
            size="small"
            clearable
            class="dock-name-input"
            :maxlength="100"
            :disabled="busy"
            :placeholder="t('zoneName')"
            :input-props="inputTestAttrs('zone-name-input', { 'aria-label': t('zoneName') })"
          />
          <div class="dock-area-input-wrap">
            <NInputNumber
              :value="areaHa"
              size="small"
              class="dock-area-input"
              :show-button="false"
              :min="0"
              :step="0.01"
              :disabled="busy"
              :placeholder="t('areaHa')"
              :input-props="inputTestAttrs('zone-area-input', { 'aria-label': t('areaHa') })"
              @update:value="handleAreaUpdate"
            >
              <template #suffix>ha</template>
            </NInputNumber>
          </div>
          <div class="area-pill tabular" :class="{ risk: issue }" data-testid="zone-area-pill">
            <span v-if="issue" role="alert">{{ t(issue) }}</span>
            <template v-else>
              <b>{{ number(sqm / 10000, 2) }} ha</b> · {{ number((sqm / 10000) * 2.471054, 2) }} {{ t('mapAreaUnitAc') }}
            </template>
            · {{ t('vertices', { n: points.length }) }}
          </div>
          <NPopover
            v-model:show="moreAttrsOpen"
            trigger="click"
            placement="top-end"
            :show-arrow="false"
          >
            <template #trigger>
              <NButton
                size="small"
                :type="hasSecondaryAttrOverride ? 'primary' : 'default'"
                :ghost="hasSecondaryAttrOverride"
                :disabled="busy"
                data-testid="zone-more-attrs-btn"
              >
                <template #icon><IconGlyph name="sliders" :size="14" /></template>
                <span>{{ t('mapMoreAttrs') }}</span>
              </NButton>
            </template>
            <div class="more-attrs-popover" data-testid="zone-more-attrs-popover">
              <div class="more-attrs-field">
                <span>{{ t('mapLimitLabel') }}</span>
                <NInputNumber v-model:value="targetDse" :min="0.01" :max="999999.99" :precision="2"
                  clearable :show-button="false" :disabled="busy" :placeholder="t('mapLimitAuto')"
                  :input-props="inputTestAttrs('zone-target-dse-input', { 'aria-label': t('mapLimitLabel') })" />
              </div>
              <div class="more-attrs-field">
                <span>{{ t('landUse') }}</span>
                <Choice
                  v-model="landUse"
                  size="small"
                  :disabled="busy"
                  :items="['PASTURE', 'CROP', 'FODDER', 'YARD', 'OTHER']"
                  prefix="landUse_"
                  data-testid="zone-land-use-select"
                />
              </div>
              <div v-if="enterprises.length" class="more-attrs-field">
                <span>{{ t('enterprise') }}</span>
                <Choice
                  v-model="enterpriseId"
                  size="small"
                  :disabled="busy"
                  :items="enterprises.filter(v => v.is_active)"
                  empty="unassigned"
                  nullable
                  data-testid="zone-enterprise-select"
                />
              </div>
            </div>
          </NPopover>
        </div>
        <div class="dock-buttons">
          <NButton
            v-for="action in ['undo', 'redo', 'clearBoundary']"
            :key="action"
            size="small"
            quaternary
            :type="action === 'clearBoundary' ? 'error' : 'default'"
            :data-testid="'zone-edit-' + action + '-btn'"
            :aria-label="t(action)"
            :title="t(action)"
            :disabled="busy || !(action === 'undo' ? history : action === 'redo' ? redo : points).length"
            @click="action === 'clearBoundary' ? changePoints([]) : undoChange(action === 'redo')"
          >
            <template #icon><IconGlyph :name="action" /></template>
            <span class="dock-action-label">{{ t(action) }}</span>
          </NButton>
          <NButton
            size="small"
            :disabled="points.length >= 999 || busy"
            :type="adding ? 'warning' : 'default'"
            :aria-pressed="adding"
            data-testid="zone-edit-coordinate-btn"
            @click="toggleCoordinate"
          >
            <template #icon><IconGlyph name="plus" :size="14" /></template>
            {{ t('coordinate') }}
          </NButton>
          <span
            v-if="drawingClosed && points.length >= 3"
            class="dock-status-hint dock-status-hint--closed"
            data-testid="zone-edit-closed-badge"
          >
            {{ t('mapPolygonClosed') }}
          </span>
          <span v-else class="dock-status-hint">
            {{ points.length === 0 ? t('mapDrawStartHint') : t('mapDrawPreviewHint') }}
          </span>
          <NButton size="small" class="push" :disabled="busy" data-testid="zone-edit-cancel-btn" @click="cancelEdit">
            {{ t('cancel') }}
          </NButton>
          <NTooltip :disabled="!saveDisabledReason" placement="top">
            <template #trigger>
              <span class="save-btn-wrap" data-testid="zone-save-btn-wrap">
                <NButton
                  size="small"
                  type="primary"
                  :disabled="busy || !name.trim() || !!issue"
                  data-testid="zone-save-btn"
                  @click="saveZone"
                >
                  {{ t('save') }}
                </NButton>
              </span>
            </template>
            <span data-testid="zone-save-disabled-tooltip">{{ saveDisabledReason }}</span>
          </NTooltip>
        </div>
      </section>
    </template>
  </BoundaryMap>
  <MapPinDialog v-if="pinDraft" :pin="pinDraft" @close="pinDraft = undefined"
    @saved="pinDraft = undefined; refreshSummaryAndFlocks()" />

  <!-- Right Lightweight 4-Tab Zone Detail Drawer -->
  <ZoneDetailDrawer
    ref="detailDrawerRef"
    :show="detailOpen && !editMode"
    :zone="selectedZone"
    :summary="selectedZone ? summaryByZone[selectedZone.id] ?? null : null"
    :rest-days="selectedZone ? zoneOverlays[selectedZone.id]?.restDays ?? null : null"
    :zones="zones"
    :flocks="flocks"
    :devices="devices"
    :locked-transfer-id="lockedTransferId"
    :width="detailWidth"
    :summary-devices="effectiveSummary.devices"
    :fixed-assets="activeAssets"
    :enterprises="enterprises"
    :tasks="selectedTaskGroup?.tasks ?? []"
    :task-counts="selectedTaskGroup?.counts"
    :members="members"
    :recent-transfers="effectiveSummary.recent_transfers"
    :zone-colors="zoneColors"
    @hover-transfer="hoveredTransfer = $event"
    @select-transfer="toggleTransferLock($event.id)"
    @update:show="detailOpen = $event"
    @edit-map="z => { void toggleEditMode(z) }"
    @fit-zone="fitZone"
    @open-flock-table="openFlocksModalFromMap"
    @quick-transfer="handleQuickTransferFromDrawer"
    @mutated="() => { void refreshSummaryAndFlocks(true) }"
    @task-created="() => { void refreshTasks() }"
  />

  <!-- Centered AgriWebb-style Wide Flocks Table Modal -->
  <ZoneFlocksModal
    :show="flocksModalOpen && !editMode"
    :zone="selectedZone"
    :summary="selectedZone ? summaryByZone[selectedZone.id] ?? null : null"
    :zones="zones"
    :flocks="flocks"
    :enterprises="enterprises"
    :recent-transfers="effectiveSummary.recent_transfers"
    :zone-colors="zoneColors"
    :highlight-flock-id="highlightFlockId"
    @update:show="v => { flocksModalOpen = v; if (!v) highlightFlockId = null }"
    @open-drawer="viewMode === '3d' ? focusAndOpenZone($event) : selectZoneFromMap($event)"
    @quick-transfer="handleQuickTransferFromDrawer"
    @quick-count="handleQuickCountFromModal"
    @mutated="() => { void refreshSummaryAndFlocks(true) }"
  />

  <!-- Centered Paddock Transfer Confirmation Modal -->
  <TransferConfirmModal
    :summary="effectiveSummary"
    :members="members"
    :today="localToday"
    :state="ranch.state_code"
    :can-dispatch="canCreateTasks"
    :show="!editMode && !!pendingTransfer"
    :from-zone="pendingFromZone"
    :to-zone-id="pendingTransfer?.toZoneId ?? null"
    :flock-id="pendingTransfer?.flockId ?? null"
    :notes="pendingTransfer?.notes ?? ''"
    :source-flocks="pendingSourceFlocks"
    :target-zones="pendingTargetZones"
    :zone-colors="zoneColors"
    :busy="transferAction.busy.value"
    :error="transferAction.error.value"
    @update:to-zone-id="v => { if (pendingTransfer) pendingTransfer.toZoneId = v }"
    @update:flock-id="v => { if (pendingTransfer) pendingTransfer.flockId = v }"
    @update:notes="v => { if (pendingTransfer) pendingTransfer.notes = v }"
    @cancel="pendingTransfer = null; transferAction.error.value = ''"
    @confirm="confirmPendingTransfer"
  />

  <!-- 72h Transfer & Camera Session Detail Modal -->
  <TransferDetailModal
    :transfer="activeTransferDetail"
    :zones="zones"
    :flocks="flocks"
    :devices="devices"
    :zone-colors="zoneColors"
    @close="activeTransferDetail = null"
    @focus-zone="handleFocusZoneById"
  />

  <!-- Delete Zone Confirm Modal -->
  <MConfirmModal
    :show="removing"
    :title="t('deleteZone')"
    :subject="editingZone?.name"
    :description="t('confirmRemove', { name: editingZone?.name })"
    danger
    action="remove"
    :busy="busy"
    :error="error"
    confirm-test-id="zone-remove-confirm-btn"
    @update:show="v => { removing = v; if (!v) error = '' }"
    @cancel="removing = false; error = ''"
    @confirm="removeZone"
  />
</template>

<style scoped>
.tactical-topbar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
  padding: 6px 10px;
  width: 100%;
  min-height: 46px;
}
.view-mode {
  display: flex;
  background: var(--bg-subtle);
  border-radius: var(--radius-popover);
  box-shadow: inset 0 0 0 1px var(--border-default);
}
.view-mode button {
  min-width: 42px;
  min-height: 40px;
  border-radius: calc(var(--radius-control) + 1px);
  background: transparent;
  border: 0;
  color: var(--ink);
  font-weight: 650;
  cursor: pointer;
}
.view-mode button[aria-pressed=true] { background: var(--action-primary); color: var(--action-text); }
.topbar-search :deep(.n-input) { --n-height: 40px !important; }
.filter-popover :deep(.n-button), .filter-popover :deep(.n-base-selection-label),
.tactical-topbar :deep(.n-button), .tactical-topbar :deep(.n-base-selection-label),
.topbar-search :deep(.n-input-input__input), .search-item, .filter-checks :deep(.n-checkbox),
:global([data-testid^="map-color-mode-select-option-"]) { min-height: 40px; }
.topbar-color-select {
  width: 164px;
  flex: none;
}
.tactical-topbar.compact .topbar-color-select {
  width: 138px;
}
.topbar-edit-select {
  width: 210px;
  flex: none;
}
.topbar-search {
  position: relative;
  flex: 1 1 220px;
  max-width: 380px;
  min-width: 140px;
}
.tactical-topbar.compact .topbar-search {
  flex: 1 1 130px;
  min-width: 110px;
}
.topbar-spacer {
  flex: 1;
  min-width: 8px;
}
.filter-count {
  display: inline-grid;
  place-items: center;
  min-width: 17px;
  height: 17px;
  padding: 0 5px;
  margin-left: 4px;
  border-radius: 999px;
  font-size: 11px;
  font-weight: 700;
  background: var(--action-primary);
  color: var(--action-text);
}
.filter-popover {
  width: 276px;
  display: flex;
  flex-direction: column;
  gap: 12px;
  padding: 4px 2px;
}
.filter-field {
  display: flex;
  flex-direction: column;
  gap: 4px;
}
.filter-field__label {
  font-size: 12px;
  font-weight: 600;
  color: var(--text-secondary);
}
.filter-checks {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding-top: 4px;
  border-top: 1px solid var(--border-hairline);
}
.filter-actions {
  display: flex;
  justify-content: flex-end;
  padding-top: 2px;
}
.search-dropdown {
  position: absolute;
  top: calc(100% + 6px);
  left: 0;
  right: 0;
  z-index: 20;
  padding: 6px;
  max-height: 280px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 3px;
}
.search-item {
  flex: none;
  flex-wrap: wrap;
  min-height: 44px;
  overflow-wrap: anywhere;
  border: 1px solid transparent;
  background: transparent;
  border-radius: var(--radius-control);
  padding: 8px 10px;
  text-align: left;
  cursor: pointer;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  color: var(--ink);
  font-size: 13px;
}
.search-item:hover {
  background: var(--brand-accent-soft);
  border-color: var(--border-default);
}
.search-item__left {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  min-width: 0;
}
.search-item__left b {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.search-empty {
  margin: 0;
  padding: 10px 8px;
  font-size: 12.5px;
  color: var(--text-muted);
  text-align: center;
}
.edit-new-hint {
  font-size: 12.5px;
  color: var(--accent-text);
  font-weight: 550;
  white-space: nowrap;
}
.map-legend {
  position: absolute;
  left: 12px;
  bottom: 24px;
  z-index: 4;
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px 12px;
  padding: 6px 12px;
  max-width: min(560px, calc(100% - 24px));
  font-size: 12px;
  font-weight: 550;
  color: var(--ink);
}
.map-legend.sandbox-legend {
  bottom: 16px;
  max-width: min(540px, calc(100% - var(--right-inset, 0px) - 320px));
}
.legend-chip {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  white-space: nowrap;
}
.legend-swatch {
  width: 11px;
  height: 11px;
  border-radius: 3px;
  flex: none;
}
.legend-swatch.is-dashed {
  border: 1.5px dashed var(--text-secondary);
}
.map-alert {
  margin: 0;
}
.save-btn-wrap {
  display: inline-flex;
}
.edit-dock {
  padding: 8px 12px;
  display: grid;
  gap: 6px;
  width: min(760px, 100%);
}
.dock-buttons,
.dock-info {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: wrap;
}
.dock-info > .dock-name-input {
  flex: 1 1 150px;
  min-width: 130px;
}
.dock-area-input-wrap {
  width: 122px;
  flex: none;
}
.dock-area-input {
  width: 100%;
}
.area-pill {
  font-size: 12.5px;
  padding: 4px 10px;
  border-radius: 999px;
  background: var(--brand-accent-soft);
  color: var(--accent-text);
  white-space: nowrap;
}
.area-pill.risk {
  color: var(--danger);
  background: var(--danger-bg);
}
.more-attrs-popover {
  width: 248px;
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 2px;
}
.more-attrs-field {
  display: flex;
  flex-direction: column;
  gap: 4px;
  font-size: 12px;
  font-weight: 600;
  color: var(--text-secondary);
}
.dock-status-hint {
  font-size: 11.5px;
  color: var(--text-secondary);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
  max-width: 280px;
}
.dock-status-hint--closed {
  color: var(--success);
  font-weight: 600;
}
.tabular {
  font-variant-numeric: tabular-nums;
}
@container (width < 1120px) {
  .topbar-search { flex-basis: 145px; }
  .tactical-topbar :deep(.weather-cond) { display: none; }
}
@container (width < 880px) {
  .tactical-topbar {
    flex-wrap: wrap;
  }
  .topbar-spacer {
    display: none;
  }
  .topbar-search {
    flex: 1 1 180px;
    width: auto;
  }
  .dock-action-label,
  .dock-status-hint {
    display: none;
  }
}
@container (width < 680px) {
  .topbar-color-select,
  .topbar-edit-select {
    flex: 1 1 150px;
    width: auto;
  }
  .edit-dock {
    padding: 8px;
  }
  .dock-info {
    align-items: stretch;
  }
  .dock-area-input-wrap {
    flex: 1 1 110px;
  }
}
@container (width < 1080px) {
  .tactical-topbar.compact > :not(.topbar-search, .view-mode) { display: none; }
  .tactical-topbar.compact .topbar-search { flex: 1; max-width: none; }
}
@media (pointer: coarse), (max-width: 1180px) {
  .tactical-topbar :deep(.n-button), .dock-buttons :deep(.n-button),
  .filter-popover :deep(.n-button), .filter-checks :deep(.n-checkbox) {
    min-width: 44px;
    min-height: 44px;
    align-items: center;
  }
  .tactical-topbar :deep(.n-base-selection-label), .topbar-search :deep(.n-input-input__input),
  :global([data-testid^="map-color-mode-select-option-"]) { min-height: 44px; }
  .topbar-search { max-width: none; }
}
</style>
