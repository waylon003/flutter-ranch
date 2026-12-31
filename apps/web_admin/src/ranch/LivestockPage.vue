<script setup lang="ts">
import { computed, h, onMounted, ref, watch } from 'vue'
import {
  NButton,
  NCheckbox,
  NDatePicker,
  NForm,
  NFormItem,
  NInput,
  NInputNumber,
  NSelect,
  NSkeleton,
  NTag,
  useMessage,
  type DataTableColumns,
} from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { RouterLink, useRoute, useRouter } from 'vue-router'
import { breeds, livestockClasses, presetLabel, filterPreset, selectOptions } from './formPresets'
import Choice from '../Choice.vue'
import EmptyState from '../EmptyState.vue'
import RowActions from '../RowActions.vue'
import IconGlyph from './IconGlyph.vue'
import ZoneBadge from './ZoneBadge.vue'
import {
  MConfirmModal,
  MDataTable,
  MFormDrawer,
  MPageShell,
  MStatusTag,
  inputTestAttrs,
  renderCellStack,
  renderNumCell,
  type PageKpiItem,
} from '../components/ui'
import { area } from './geometry'
import LivestockReconciliationTab from './LivestockReconciliationTab.vue'
import MlaMarketTicker from './MlaMarketTicker.vue'
import TablePager from './TablePager.vue'
import WithholdingBadge from './WithholdingBadge.vue'
import SaleWithholdingWarning from './SaleWithholdingWarning.vue'
import { useMovementSubmission } from './useMovementSubmission'
import { datePickerFormat, endOfTodayTimestamp, formatDisplayDate, todayIso } from './date'
import { hexAlpha, zoneColorMap } from './zoneColors'
import {
  byId,
  query,
  useAction,
  usePage,
  useRanch,
  type Enterprise,
  type Flock,
  type Zone,
} from './workspace'

interface Sheep {
  sources: number[]
  test_count: number
  id: string
  animal_id: string
  flock_id: string | null
  version: number
  first_seen_at: string
  last_seen_at: string
}

interface Movement {
  id: string
  event_type: string
  event_date: string
  headcount_delta: number
  notes: string
  source_ref_type: string
  source_ref_id: string | null
  source_ref_key: string | null
  total_amount: number | null
  created_at: string
}

interface PaddockMovement extends Movement {
  flockName: string
  flockNumber: string
}

interface PaddockCard {
  id: string
  zone: Zone | null
  name: string
  color: string
  landUse: string | null
  areaHa: number | null
  flocks: Flock[]
  totalHead: number
  totalDse: number
  hasDse: boolean
  stockingLabel: string
  loadPercent: number
  loadTone: 'normal' | 'warning' | 'danger'
  attentionCount: number
}

const { t, locale } = useI18n()
const { api, maintain, date, canReadAssets, canOperateAssets } = useRanch()
const { busy, error, run } = useAction()
const toast = useMessage()
const route = useRoute()
const router = useRouter()

const zones = ref<Zone[]>([])
const enterprises = ref<Enterprise[]>([])
const flocks = ref<Flock[]>([])
const tab = ref<'flocks' | 'sheep' | 'reconciliation'>('flocks')
const viewMode = ref<'cards' | 'table'>('cards')
const reconciliationRef = ref<InstanceType<typeof LivestockReconciliationTab>>()

const today = ref(todayIso())
const asOfDate = ref(today.value)
const isHistoricalSnapshot = computed(() => Boolean(asOfDate.value && asOfDate.value !== today.value))
const isFutureDate = (ts: number) => ts > endOfTodayTimestamp()

const q = ref('')
const zone = ref('')
const statusFilter = ref('')
const attentionOnly = ref(false)
const flockId = ref('')
const animal = ref('')
const unassigned = ref(false)
const selected = ref<string[]>([])

const types = ['mixed', 'breeding', 'lambs', 'wethers', 'rams']
const zoneColors = computed(() => zoneColorMap(zones.value))

const hasFlockFilters = computed(() => !!(q.value.trim() || zone.value || statusFilter.value || attentionOnly.value))

const filtered = computed(() =>
  flocks.value.filter(f => {
    if (zone.value && f.zone_id !== zone.value) return false
    if (statusFilter.value && f.status !== statusFilter.value) return false
    if (attentionOnly.value && !['attention', 'quarantine'].includes(f.health_status)) return false
    const term = q.value.trim().toLowerCase()
    if (!term) return true
    return [f.number, f.name, f.breed, presetLabel(f.breed, locale.value, breeds[f.species ?? ''])].some(v => v.toLowerCase().includes(term))
  }),
)

const {
  total,
  rows,
  page,
  next,
  busy: loading,
  error: listError,
  refresh: refreshRows,
  load,
  forward,
  back,
} = usePage<Sheep>(api)

const flockOptions = computed(() => flocks.value.map(f => ({ ...f, name: f.name + ' · ' + f.number })))
watch(rows, () => {
  selected.value = []
})

const modal = ref('')
const movements = ref<Movement[]>([])
const movementFlock = ref<Flock>()
const movementForm = ref({
  event_type: 'BIRTH',
  event_date: todayIso(),
  headcount_delta: 1,
  notes: '',
  unit_price: null as number | null,
  total_amount: null as number | null,
})
const { withholding, confirmOpen, resetMovement, submitMovement } = useMovementSubmission(api, () => ({
  flockId: movementFlock.value?.id,
  eventType: movementForm.value.event_type,
  eventDate: movementForm.value.event_date,
  inWithholding: movementFlock.value?.in_withholding,
  until: movementFlock.value?.withholding_until,
}))
const isCountLocked = ref(false)

const selectedPaddockId = ref<string | null>(null)
const paddockMovements = ref<PaddockMovement[]>([])
const paddockMovementsLoading = ref(false)

const assigned = ref<string | null>(null)
const moving = ref<Sheep[]>([])

const blank = (): Flock => ({
  id: '',
  number: '',
  name: '',
  zone_id: null,
  breed: '',
  flock_type: 'mixed',
  quantity: null,
  health_status: 'unknown',
  status: 'active',
  version: 1,
  species: 'SHEEP',
  livestock_class: '',
  enterprise_id: null,
  dse_per_head: null,
  book_value_per_head: null,
})
const form = ref<Flock>(blank())

function zoneAreaHa(z: Zone): number | null {
  if (z.area_ha != null && z.area_ha > 0) return z.area_ha
  if (z.boundary_geojson?.coordinates[0]?.length) {
    const computedHa = area(z.boundary_geojson.coordinates[0]) / 10000
    return computedHa > 0 ? computedHa : null
  }
  return null
}

function formatNum(value: number, maxFractionDigits = 1) {
  return value.toLocaleString(locale.value, { maximumFractionDigits: maxFractionDigits })
}

const paddockCards = computed<PaddockCard[]>(() => {
  const activeFlocksSource = filtered.value
  const totalRanchHead = Math.max(
    1,
    flocks.value.reduce((sum, f) => sum + (f.quantity ?? 0), 0),
  )

  const rawZones = zones.value.map(z => {
    const zFlocks = activeFlocksSource.filter(f => f.zone_id === z.id)
    const areaHa = zoneAreaHa(z)
    const totalHead = zFlocks.reduce((sum, f) => sum + (f.quantity ?? 0), 0)
    const hasDse = zFlocks.some(
      f => (f.total_dse != null && Number(f.total_dse) > 0) || (f.dse_per_head != null && f.dse_per_head > 0),
    )
    const totalDse = zFlocks.reduce((sum, f) => {
      if (f.total_dse != null) return sum + Number(f.total_dse)
      return sum + (f.quantity ?? 0) * (f.dse_per_head ?? 1)
    }, 0)
    const rate = areaHa && areaHa > 0 ? (hasDse ? totalDse / areaHa : totalHead / areaHa) : null
    return { z, zFlocks, areaHa, totalHead, totalDse, hasDse, rate }
  })

  const maxRate = Math.max(
    10,
    ...rawZones.map(item => item.rate ?? 0),
  )

  const cards: PaddockCard[] = []
  for (const item of rawZones) {
    if (zone.value && item.z.id !== zone.value) continue
    if ((q.value.trim() || statusFilter.value || attentionOnly.value) && !item.zFlocks.length) continue

    let loadPercent = 0
    let stockingLabel = t('areaPending')
    let loadTone: 'normal' | 'warning' | 'danger' = 'normal'

    if (item.areaHa && item.areaHa > 0 && item.rate != null) {
      loadPercent = Math.min(100, Math.round((item.rate / maxRate) * 100))
      if (item.rate >= maxRate) loadTone = 'danger'
      else if (item.rate >= maxRate * 0.8) loadTone = 'warning'
      stockingLabel = item.hasDse
        ? t('stockingDsePerHa', { n: formatNum(item.rate, 1) })
        : t('stockingHeadPerHa', { n: formatNum(item.rate, 1) })
    } else if (item.totalHead > 0) {
      loadPercent = Math.min(100, Math.round((item.totalHead / totalRanchHead) * 100))
      stockingLabel = `${formatNum(item.totalHead, 0)} ${t('headUnit')}`
    }

    cards.push({
      id: item.z.id,
      zone: item.z,
      name: item.z.name,
      color: zoneColors.value[item.z.id] ?? '#F39A50',
      landUse: item.z.land_use ?? null,
      areaHa: item.areaHa,
      flocks: item.zFlocks,
      totalHead: item.totalHead,
      totalDse: item.totalDse,
      hasDse: item.hasDse,
      stockingLabel,
      loadPercent,
      loadTone,
      attentionCount: item.zFlocks.filter(f => ['attention', 'quarantine'].includes(f.health_status)).length,
    })
  }

  if (!zone.value) {
    const unassignedFlocks = activeFlocksSource.filter(f => !f.zone_id)
    if (unassignedFlocks.length) {
      const totalHead = unassignedFlocks.reduce((sum, f) => sum + (f.quantity ?? 0), 0)
      const totalDse = unassignedFlocks.reduce((sum, f) => sum + (f.quantity ?? 0) * (f.dse_per_head ?? 1), 0)
      cards.push({
        id: '__unassigned__',
        zone: null,
        name: t('unassignedPaddock'),
        color: '#A8A29E',
        landUse: null,
        areaHa: null,
        flocks: unassignedFlocks,
        totalHead,
        totalDse,
        hasDse: unassignedFlocks.some(f => f.dse_per_head != null && f.dse_per_head > 0),
        stockingLabel: `${formatNum(totalHead, 0)} ${t('headUnit')}`,
        loadPercent: Math.min(100, Math.round((totalHead / totalRanchHead) * 100)),
        loadTone: 'normal',
        attentionCount: unassignedFlocks.filter(f => ['attention', 'quarantine'].includes(f.health_status)).length,
      })
    }
  }

  return cards
})

const activePaddock = computed(() =>
  selectedPaddockId.value ? paddockCards.value.find(c => c.id === selectedPaddockId.value) ?? null : null,
)

const kpis = computed<PageKpiItem[]>(() => {
  if (tab.value !== 'flocks') return []
  const activeCount = flocks.value.filter(f => f.status === 'active').length
  const totalStock = flocks.value.reduce((sum, f) => sum + (f.quantity ?? 0), 0)
  const attnCount = flocks.value.filter(f => ['attention', 'quarantine'].includes(f.health_status)).length
  return [
    {
      key: 'paddocks',
      label: t('paddockTotal'),
      value: zones.value.length,
      tone: 'default',
      active: !statusFilter.value && !attentionOnly.value && !zone.value,
      testId: 'livestock-kpi-paddocks',
    },
    {
      key: 'active',
      label: t('activeFlocks'),
      value: activeCount,
      tone: 'success',
      active: statusFilter.value === 'active' && !attentionOnly.value,
      testId: 'livestock-kpi-active',
    },
    {
      key: 'stock',
      label: t('declaredStockTotal'),
      value: formatNum(totalStock, 0),
      tone: 'accent',
      clickable: false,
      testId: 'livestock-kpi-stock',
    },
    {
      key: 'attention',
      label: t('attentionFlocks'),
      value: attnCount,
      tone: attnCount > 0 ? 'warning' : 'default',
      active: attentionOnly.value,
      testId: 'livestock-kpi-attention',
    },
  ]
})

function handleKpiClick(item: PageKpiItem) {
  if (item.key === 'paddocks') {
    zone.value = ''
    statusFilter.value = ''
    attentionOnly.value = false
  } else if (item.key === 'active') {
    attentionOnly.value = false
    statusFilter.value = statusFilter.value === 'active' ? '' : 'active'
  } else if (item.key === 'attention') {
    statusFilter.value = ''
    attentionOnly.value = !attentionOnly.value
  }
}

function clearFlockFilters() {
  q.value = ''
  zone.value = ''
  statusFilter.value = ''
  attentionOnly.value = false
}

async function openPaddock(card: PaddockCard) {
  selectedPaddockId.value = card.id
  modal.value = 'paddockDetail'
  paddockMovements.value = []
  if (!canReadAssets || !card.flocks.length) return
  paddockMovementsLoading.value = true
  try {
    const lists = await Promise.all(
      card.flocks.slice(0, 6).map(async f => {
        const items = await api<Movement[]>('/flocks/' + f.id + '/movements').catch(() => [])
        return items.map(item => ({ ...item, flockName: f.name, flockNumber: f.number }))
      }),
    )
    paddockMovements.value = lists
      .flat()
      .sort((a, b) => (b.event_date + b.created_at).localeCompare(a.event_date + a.created_at))
      .slice(0, 10)
  } finally {
    paddockMovementsLoading.value = false
  }
}

watch([q, zone, statusFilter], () => {
  if (tab.value === 'flocks') {
    void router.replace({
      query: {
        tab: 'flocks',
        q: q.value || undefined,
        zone_id: zone.value || undefined,
        status: statusFilter.value || undefined,
      },
    })
  }
})

watch(
  () => route.query,
  params => {
    if (params.tab === 'reconciliation' && canReadAssets) {
      tab.value = 'reconciliation'
    } else if (params.tab === 'sheep' || params.animal_id) {
      tab.value = 'sheep'
    } else {
      tab.value = 'flocks'
    }
    zone.value = String(params.zone_id || '')
    q.value = String(params.q || '')
    statusFilter.value = String(params.status || '')
    unassigned.value = params.unassigned === 'true'
    animal.value = String(params.animal_id || '')
    flockId.value = String(params.flock_id || '')
    if (tab.value === 'sheep') void fetchRows()
  },
  { immediate: true },
)

async function search() {
  if (
    await router.push({
      query: {
        tab: 'sheep',
        animal_id: animal.value.trim() || undefined,
        flock_id: unassigned.value ? undefined : flockId.value || undefined,
        unassigned: unassigned.value ? 'true' : undefined,
      },
    })
  ) {
    await fetchRows()
  }
}

function fetchRows() {
  return load(
    query('/sheep', {
      flock_id: unassigned.value ? '' : flockId.value,
      unassigned: unassigned.value ? 'true' : '',
      animal_id: animal.value.trim(),
    }),
  )
}

function showSheep(id = '') {
  unassigned.value = false
  tab.value = 'sheep'
  flockId.value = id
  animal.value = ''
  void search()
}

async function open(f?: Flock, presetZoneId?: string | null) {
  if (isHistoricalSnapshot.value) return
  error.value = ''
  form.value = f ? { ...f } : { ...blank(), zone_id: presetZoneId ?? null }
  isCountLocked.value =
    !!f &&
    (await api<Movement[]>('/flocks/' + f.id + '/movements')
      .then(v => v.length > 0)
      .catch(() => false))
  modal.value = f ? 'editFlock' : 'addFlock'
}

async function showMovements(f: Flock) {
  movementFlock.value = f
  modal.value = 'movements'
  await run(async () => {
    movements.value = await api<Movement[]>('/flocks/' + f.id + '/movements')
  })
}

function openMovement(f?: Flock) {
  if (isHistoricalSnapshot.value) return
  if (f) movementFlock.value = f
  resetMovement()
  error.value = ''
  movementForm.value = {
    event_type: 'BIRTH',
    event_date: todayIso(),
    headcount_delta: 1,
    notes: '',
    unit_price: null,
    total_amount: null,
  }
  modal.value = 'newMovement'
}

async function saveMovement(confirmed = false) {
  const signed = ['SALE', 'DEATH'].includes(movementForm.value.event_type)
    ? -Math.abs(movementForm.value.headcount_delta)
    : Math.abs(movementForm.value.headcount_delta)
  await run(async () => {
    const saved = await submitMovement({ ...movementForm.value, headcount_delta: signed }, confirmed)
    if (!saved) return
    modal.value = ''
    await refresh()
  })
}

function changeStatus(f: Flock) {
  if (isHistoricalSnapshot.value) return
  error.value = ''
  const deactivate = f.status === 'active'
  form.value = { ...f, status: deactivate ? 'inactive' : 'active' }
  modal.value = deactivate ? 'deactivateFlock' : 'restoreFlock'
}

function flockName(id: string | null) {
  return id ? byId(flockOptions.value, id) : t('noFlock')
}

function bulk() {
  moving.value = rows.value.filter(s => selected.value.includes(s.id))
  modal.value = 'bulkMove'
  assigned.value = null
  error.value = ''
}

async function submitBulk() {
  const items = moving.value.map(({ id, version }) => ({ id, version }))
  const { updated } = await api<{ updated: number }>('/sheep', 'PATCH', { flock_id: assigned.value, items })
  modal.value = ''
  toast.success(t('moveProgress', { done: updated, total: items.length, ok: updated, failed: 0 }))
  await refresh()
}

function move(s: Sheep) {
  error.value = ''
  moving.value = [s]
  assigned.value = s.flock_id
  modal.value = 'changeFlock'
}

const flockSubmitDisabled = computed(() =>
  modal.value === 'changeFlock' || modal.value === 'bulkMove'
    ? moving.value.every(s => s.flock_id === assigned.value)
    : !form.value.breed.trim(),
)

function save() {
  if ((modal.value === 'addFlock' || modal.value === 'editFlock') && flockSubmitDisabled.value) return
  void run(async () => {
    if (modal.value === 'bulkMove') {
      await submitBulk()
      return
    }
    if (modal.value === 'changeFlock') {
      const s = moving.value[0]!
      await api('/sheep/' + s.id, 'PATCH', { flock_id: assigned.value, version: s.version })
      modal.value = ''
      await refresh()
      return
    }
    const {
      id,
      version,
      number,
      name,
      breed,
      flock_type,
      zone_id,
      quantity,
      health_status,
      status,
      species,
      livestock_class,
      enterprise_id,
      dse_per_head,
      book_value_per_head,
    } = form.value
    await api<Flock>(id ? '/flocks/' + id : '/flocks', id ? 'PUT' : 'POST', {
      number: number.trim(),
      name: name.trim(),
      breed: breed.trim(),
      flock_type,
      zone_id,
      quantity: isCountLocked.value ? form.value.quantity : quantity === null ? null : quantity,
      health_status,
      status,
      species,
      livestock_class: (livestock_class ?? '').trim(),
      enterprise_id,
      dse_per_head,
      book_value_per_head,
      version: id ? version : undefined,
    })
    await refresh()
    modal.value = ''
  })
}

const flockColumns = computed<DataTableColumns<Flock>>(() => [
  {
    key: 'name',
    title: t('flockName'),
    minWidth: 230,
    render: f =>
      renderCellStack(
        f.name,
        [f.number, types.includes(f.flock_type) ? t(f.flock_type) : f.flock_type, presetLabel(f.breed, locale.value, breeds[f.species ?? ''])].filter(Boolean).join(' · '),
        {
          badge: h('span', { class: 'ledger-type-icons' }, [
            h(IconGlyph, { name: f.species || 'SHEEP', size: 16 }),
            ...(f.in_withholding ? [h(WithholdingBadge, {
              until: f.withholding_until,
              testId: 'flock-whp-badge-' + f.id,
            })] : []),
          ]),
          onClick: () => {
            form.value = f
            modal.value = 'flockDetails'
          },
          testId: 'flock-detail-' + f.id,
        },
      ),
  },
  {
    key: 'zone',
    title: t('paddockLabel'),
    minWidth: 140,
    render: f => {
      return h(ZoneBadge, { zoneId: f.zone_id, label: byId(zones.value, f.zone_id), color: f.zone_id ? zoneColors.value[f.zone_id] : undefined })
    },
  },
  {
    key: 'quantity',
    title: t('quantity'),
    align: 'right',
    width: 120,
    render: f => renderNumCell(f.quantity, { empty: t('undeclared') }),
  },
  {
    key: 'metrics',
    title: `${t('currentTags')} / ${t('testTimes')}`,
    align: 'right',
    width: 132,
    render: f =>
      h('div', { class: 'flock-dual-num' }, [
        h('span', { class: 'm-cell-num' }, String(f.tag_count ?? 0)),
        h('span', { class: 'm-cell-secondary' }, ` / ${f.test_count ?? 0}`),
      ]),
  },
  {
    key: 'status',
    title: t('health'),
    width: 156,
    render: f =>
      h('div', { class: 'flock-status-stack' }, [
        h(MStatusTag, { status: f.health_status, domain: 'health', size: 'tiny' }),
        h(MStatusTag, { status: f.status, size: 'tiny' }),
      ]),
  },
  {
    key: 'actions',
    title: t('actions'),
    align: 'right',
    width: 210,
    render: f =>
      h('div', { class: 'flock-actions-cell' }, [
        h(
          'button',
          {
            type: 'button',
            class: 'text-btn',
            disabled: loading.value,
            'data-testid': 'flock-sheep-' + f.id,
            onClick: () => showSheep(f.id),
          },
          t('taggedSheep'),
        ),
        canReadAssets
          ? h(
              'button',
              {
                type: 'button',
                class: 'text-btn',
                'data-testid': 'flock-movement-audit-' + f.id,
                disabled: loading.value,
                onClick: () => void showMovements(f),
              },
              t('movementAudit'),
            )
          : null,
        maintain
          ? h(RowActions, {
              disabled: busy.value || isHistoricalSnapshot.value,
              testId: 'flock-actions-' + f.id,
              items: ['edit', f.status === 'active' ? 'deactivateFlock' : 'restoreFlock'],
              danger: ['deactivateFlock'],
              onSelect: (key: string) => (key === 'edit' ? void open(f) : changeStatus(f)),
            })
          : null,
      ]),
  },
])

const sheepColumns = computed<DataTableColumns<Sheep>>(() => {
  const cols: DataTableColumns<Sheep> = []
  if (maintain) {
    cols.push({
      type: 'selection',
      cellProps: row => ({ 'data-testid': 'sheep-select-' + row.id, class: 'sheep-selection' }),
      disabled: () => loading.value || !!listError.value,
    })
  }
  cols.push(
    {
      key: 'animal',
      title: t('animal'),
      minWidth: 180,
      render: s =>
        renderCellStack(
          s.animal_id,
          s.sources.map(v => t(v === 0 ? 'scanTag' : 'manualTag')).join(' · '),
          { mono: true },
        ),
    },
    {
      key: 'flock',
      title: t('currentFlock'),
      minWidth: 160,
      render: s => h('span', flockName(s.flock_id)),
    },
    {
      key: 'seen',
      title: `${t('firstSeen')} / ${t('lastSeen')}`,
      minWidth: 170,
      render: s => renderCellStack(date(s.last_seen_at), date(s.first_seen_at)),
    },
    {
      key: 'tests',
      title: t('testTimes'),
      align: 'right',
      width: 100,
      render: s => renderNumCell(s.test_count),
    },
    {
      key: 'actions',
      title: t('actions'),
      align: 'right',
      width: 140,
      render: s =>
        h('div', { class: 'flock-actions-cell' }, [
          h(
            RouterLink,
            {
              class: 'text-btn',
              to: { path: '/ranch/wool', query: { tab: 'records', identity: 'tagged', animal_id: s.animal_id } },
            },
            { default: () => t('records') },
          ),
          maintain
            ? h(RowActions, {
                testId: 'sheep-actions-' + s.id,
                items: ['changeFlock'],
                disabled: loading.value,
                onSelect: () => move(s),
              })
            : null,
        ]),
    },
  )
  return cols
})

const movementColumns = computed<DataTableColumns<Movement>>(() => [
  {
    key: 'type',
    title: t('movementType'),
    width: 120,
    render: item => h('span', { class: 'm-cell-primary' }, t('movement_' + item.event_type)),
  },
  {
    key: 'date',
    title: t('eventDate'),
    width: 118,
    render: item => h('span', { class: 'm-cell-num' }, formatDisplayDate(item.event_date, locale.value)),
  },
  {
    key: 'delta',
    title: t('headcountDelta'),
    align: 'right',
    width: 100,
    render: item =>
      renderNumCell(`${item.headcount_delta > 0 ? '+' : ''}${item.headcount_delta}`, {
        tone: item.headcount_delta > 0 ? 'success' : item.headcount_delta < 0 ? 'danger' : 'default',
      }),
  },
  {
    key: 'notes',
    title: t('notes'),
    render: item => h('span', { class: 'm-cell-secondary' }, item.notes || '—'),
  },
])

const { busy: initial, run: read, error: readError } = useAction()
const loadFlocks = () =>
  isHistoricalSnapshot.value
    ? api<Flock[]>(query('/flocks', { as_of: asOfDate.value }))
    : api<Flock[]>('/flocks')

const refresh = () =>
  read(async () => {
    ;[flocks.value, zones.value] = await Promise.all([loadFlocks(), api<Zone[]>('/zones')])
    enterprises.value = await api<Enterprise[]>('/enterprises').catch(() => [])
    if (tab.value === 'sheep') await (listError.value ? fetchRows() : refreshRows())
    if (tab.value === 'reconciliation') await reconciliationRef.value?.reload()
  })

function handleAsOfChange(val: string | null) {
  today.value = todayIso()
  asOfDate.value = val || today.value
  void read(async () => {
    flocks.value = await loadFlocks()
  })
}

function resetAsOfToday() {
  today.value = todayIso()
  if (asOfDate.value === today.value) return
  asOfDate.value = today.value
  void read(async () => {
    flocks.value = await loadFlocks()
  })
}

function openReconciliationTab() {
  void router.push({ query: { tab: 'reconciliation' } })
}

onMounted(refresh)
</script>

<template>
  <MPageShell
    :busy="initial || busy"
    :error="!modal ? (error || readError) : ''"
    :kpis="kpis"
    :frameless="(tab === 'flocks' && viewMode === 'cards') || tab === 'reconciliation'"
    refresh-test-id="livestock-refresh-btn"
    @refresh="refresh"
    @kpi-click="handleKpiClick"
  >
    <template #actions>
      <NButton
        v-if="maintain && tab === 'flocks'"
        type="primary"
        data-testid="livestock-add-flock-btn"
        :disabled="busy || isHistoricalSnapshot"
        @click="open()"
      >
        <template #icon><IconGlyph name="plus" /></template>
        {{ t('addFlock') }}
      </NButton>
    </template>

    <template #tabs>
      <div class="tabs livestock-tabs">
        <button
          type="button"
          data-testid="livestock-tab-flocks"
          :aria-pressed="tab === 'flocks'"
          @click="router.push({ query: { tab: 'flocks' } })"
        >
          {{ t('flocks') }} · {{ flocks.length }}
        </button>
        <button
          type="button"
          data-testid="livestock-tab-sheep"
          :aria-pressed="tab === 'sheep'"
          :disabled="loading"
          @click="showSheep()"
        >
          {{ t('taggedSheep') }}
        </button>
        <button
          v-if="canReadAssets"
          type="button"
          data-testid="livestock-tab-reconciliation"
          :aria-pressed="tab === 'reconciliation'"
          @click="openReconciliationTab"
        >
          {{ t('livestockTabReconciliation') }}
        </button>
      </div>
    </template>

    <template v-if="tab === 'flocks'" #filters>
      <NInput
        v-model:value="q"
        clearable
        class="livestock-search"
        :placeholder="t('flockName') + ' / ' + t('number')"
        :input-props="inputTestAttrs('livestock-search-input', { type: 'search', 'aria-label': t('flockName') })"
      />
      <Choice
        v-model="zone"
        :items="zones"
        empty="allZones"
        data-testid="livestock-zone-filter"
        :aria-label="t('zones')"
      />
      <Choice
        v-model="statusFilter"
        :items="['active', 'inactive']"
        empty="allStatus"
        data-testid="livestock-status-filter"
        :aria-label="t('status')"
      />
      <div class="as-of-group">
        <NDatePicker
          :key="'as-of-' + locale"
          :formatted-value="asOfDate || null"
          type="date"
          value-format="yyyy-MM-dd"
          :format="datePickerFormat(locale)"
          :is-date-disabled="isFutureDate"
          class="as-of-picker"
          :placeholder="t('livestockAsOfDate')"
          data-testid="livestock-as-of-picker"
          @update:formatted-value="handleAsOfChange"
        />
        <NButton
          size="small"
          :type="isHistoricalSnapshot ? 'primary' : 'default'"
          :ghost="isHistoricalSnapshot"
          :disabled="initial || busy"
          data-testid="livestock-as-of-today-btn"
          @click="resetAsOfToday"
        >
          {{ t('livestockBackToToday') }}
        </NButton>
      </div>
    </template>

    <template v-if="tab === 'flocks'" #toolbar-end>
      <NButton
        v-if="hasFlockFilters"
        size="small"
        quaternary
        data-testid="livestock-clear-filters-btn"
        @click="clearFlockFilters"
      >
        {{ t('clearFilters') }}
      </NButton>
      <div class="view-toggle" role="group" :aria-label="t('viewPaddockCards')">
        <button
          type="button"
          class="view-toggle__btn"
          :class="{ 'is-active': viewMode === 'cards' }"
          :aria-pressed="viewMode === 'cards'"
          data-testid="livestock-view-cards-btn"
          @click="viewMode = 'cards'"
        >
          {{ t('viewPaddockCards') }}
        </button>
        <button
          type="button"
          class="view-toggle__btn"
          :class="{ 'is-active': viewMode === 'table' }"
          :aria-pressed="viewMode === 'table'"
          data-testid="livestock-view-table-btn"
          @click="viewMode = 'table'"
        >
          {{ t('viewCompactTable') }}
        </button>
      </div>
    </template>

    <!-- Compact AU MLA Market Ticker (auto-hides when available=false) -->
    <MlaMarketTicker
      :class="{ 'livestock-mla-gap': !(tab === 'flocks' && viewMode === 'cards') && tab !== 'reconciliation' }"
    />

    <!-- TAB 1: Flocks & Paddocks -->
    <template v-if="tab === 'flocks'">
      <!-- Historical Snapshot Read-Only Banner -->
      <div
        v-if="isHistoricalSnapshot"
        class="snapshot-banner"
        role="status"
        data-testid="livestock-snapshot-banner"
      >
        <div class="snapshot-banner__main">
          <span class="snapshot-banner__icon" aria-hidden="true">
            <IconGlyph name="history" />
          </span>
          <div class="snapshot-banner__text">
            <strong data-testid="livestock-snapshot-banner-title">
              {{ t('livestockSnapshotBannerTitle') }} · {{ formatDisplayDate(asOfDate, locale) }}
            </strong>
            <span>{{ t('livestockSnapshotBannerDesc', { date: formatDisplayDate(asOfDate, locale) }) }}</span>
          </div>
        </div>
        <NButton
          size="small"
          data-testid="livestock-snapshot-exit-btn"
          @click="resetAsOfToday"
        >
          {{ t('livestockBackToToday') }}
        </NButton>
      </div>

      <!-- 8-Color Paddock Card Grid -->
      <template v-if="viewMode === 'cards'">
        <div v-if="initial && !paddockCards.length" class="paddock-grid">
          <div v-for="idx in 4" :key="idx" class="paddock-card paddock-card--skeleton">
            <NSkeleton height="18px" width="52%" :sharp="false" />
            <NSkeleton height="32px" width="100%" :sharp="false" />
            <NSkeleton height="8px" width="100%" round />
          </div>
        </div>

        <div v-else-if="paddockCards.length" class="paddock-grid">
          <article
            v-for="card in paddockCards"
            :key="card.id"
            class="paddock-card"
            :style="{ '--paddock-color': card.color, '--paddock-tint': hexAlpha(card.color, 0.14) }"
            :data-testid="'paddock-card-' + card.id"
            tabindex="0"
            role="button"
            @click="openPaddock(card)"
            @keydown.enter.prevent="openPaddock(card)"
            @keydown.space.prevent="openPaddock(card)"
          >
            <span class="paddock-card__bar" aria-hidden="true" />
            <div class="paddock-card__body">
              <header class="paddock-card__head">
                <div class="paddock-card__title-wrap">
                  <h3><ZoneBadge :zone-id="card.zone?.id" :label="card.name" :color="card.color" /></h3>
                  <span v-if="card.landUse" class="paddock-card__use">{{ t('landUse_' + card.landUse) }}</span>
                </div>
                <span v-if="card.attentionCount > 0" class="paddock-card__alert-dot" :title="t('attentionFlocks')" />
              </header>

              <!-- Strictly max 3 core metrics per card -->
              <dl class="paddock-metrics">
                <div>
                  <dt>{{ t('areaHa') }}</dt>
                  <dd>{{ card.areaHa != null ? formatNum(card.areaHa, 1) + ' ha' : '—' }}</dd>
                </div>
                <div>
                  <dt>{{ t('quantity') }}</dt>
                  <dd>{{ formatNum(card.totalHead, 0) }} <small>{{ t('headUnit') }}</small></dd>
                </div>
                <div>
                  <dt>{{ t('flocks') }}</dt>
                  <dd>{{ t('flockCountUnit', { n: card.flocks.length }) }}</dd>
                </div>
              </dl>

              <!-- Stocking rate progress bar -->
              <div class="paddock-load">
                <div class="paddock-load__head">
                  <span>{{ t('stockingRate') }}</span>
                  <strong class="paddock-load__val" :class="'is-' + card.loadTone">{{ card.stockingLabel }}</strong>
                </div>
                <div class="paddock-load__track" role="progressbar" :aria-valuenow="card.loadPercent" aria-valuemin="0" aria-valuemax="100">
                  <span
                    class="paddock-load__fill"
                    :class="'is-' + card.loadTone"
                    :style="{ width: card.loadPercent + '%' }"
                  />
                </div>
              </div>

              <!-- Compact flock preview chips -->
              <div v-if="card.flocks.length" class="paddock-chips">
                <span v-for="f in card.flocks.slice(0, 3)" :key="f.id" class="paddock-chip">
                  <IconGlyph :name="f.species || 'SHEEP'" :size="16" /><span>{{ f.name }}</span>
                  <WithholdingBadge
                    v-if="f.in_withholding"
                    compact
                    :until="f.withholding_until"
                    :test-id="'paddock-chip-whp-' + f.id"
                  />
                </span>
                <span v-if="card.flocks.length > 3" class="paddock-chip paddock-chip--more">
                  +{{ card.flocks.length - 3 }}
                </span>
              </div>
              <p v-else class="paddock-empty-hint">{{ t('noFlocksInPaddock') }}</p>
            </div>
          </article>
        </div>

        <section v-else class="m-surface-card">
          <EmptyState :filtered="hasFlockFilters" :busy="initial" icon="flocks" @clear="clearFlockFilters">
            <NButton v-if="maintain" size="small" type="primary" :disabled="isHistoricalSnapshot" @click="open()">{{ t('addFlock') }}</NButton>
          </EmptyState>
        </section>

        <p class="paddock-footnote">{{ t('flockHint') }}</p>
      </template>

      <!-- Compact Table View -->
      <template v-else>
        <MDataTable
          :columns="flockColumns"
          :data="filtered"
          :row-key="row => row.id"
          :row-props="row => ({ 'data-testid': 'flock-row-' + row.id })"
          :loading="initial || loading"
          :filtered="hasFlockFilters"
          empty-icon="flocks"
          :scroll-x="760"
          @clear="clearFlockFilters"
        >
          <template #empty-action>
            <NButton v-if="maintain" size="small" type="primary" :disabled="isHistoricalSnapshot" @click="open()">{{ t('addFlock') }}</NButton>
          </template>
        </MDataTable>
        <p class="paddock-footnote">{{ t('flockHint') }}</p>
      </template>
    </template>

    <!-- TAB 2: Tagged Sheep -->
    <template v-else-if="tab === 'sheep'">
      <form class="sheep-toolbar" @submit.prevent="search">
        <NInput
          v-model:value="animal"
          clearable
          class="livestock-search"
          :placeholder="t('tagExact')"
          :input-props="inputTestAttrs('sheep-search-input', { type: 'search', maxlength: 64, 'aria-label': t('tagExact') })"
        />
        <Choice
          v-model="flockId"
          :disabled="unassigned"
          :items="flockOptions"
          empty="allFlocks"
          :aria-label="t('flocks')"
        />
        <NCheckbox v-model:checked="unassigned" data-testid="sheep-unassigned-checkbox">
          {{ t('noFlock') }}
        </NCheckbox>
        <NButton data-testid="sheep-search-btn" attr-type="submit" :disabled="loading">{{ t('search') }}</NButton>
        <NButton type="default" quaternary :disabled="loading" data-testid="sheep-reset-btn" @click="showSheep()">{{ t('reset') }}</NButton>
      </form>

      <div v-if="maintain && selected.length && !loading && !listError" class="bulk-bar">
        <b>{{ t('pickSheep', { n: selected.length }) }}</b>
        <NButton type="primary" size="small" :disabled="busy" data-testid="sheep-bulk-btn" @click="bulk">{{ t('bulkMove') }}</NButton>
      </div>

      <p v-if="!listError" class="sheep-count muted">
        {{ loading ? t('loading') : t('matchesSheep', { n: total }) }}
      </p>
      <p v-if="listError" class="alert" role="alert">{{ t(listError) }}</p>

      <MDataTable
        :columns="sheepColumns"
        :data="listError || loading ? [] : rows"
        :row-key="row => row.id"
        :row-props="row => ({ 'data-testid': 'sheep-row-' + row.id })"
        :checked-row-keys="selected"
        :loading="initial || loading"
        empty-icon="sheep"
        empty-label="noTags"
        :scroll-x="720"
        @update:checked-row-keys="keys => { selected = keys.map(String) }"
      >
        <template #empty-action>
          <RouterLink class="text-btn" to="/ranch/wool?tab=records">{{ t('viewTests') }}</RouterLink>
        </template>
      </MDataTable>

      <TablePager :page="page" :busy="loading" :next="next" @back="back" @forward="forward" />
    </template>

    <!-- TAB 3: Livestock Reconciliation Report -->
    <LivestockReconciliationTab
      v-else
      ref="reconciliationRef"
      :enterprises="enterprises"
    />
  </MPageShell>

  <!-- Paddock Detail Right Drawer -->
  <MFormDrawer
    :show="modal === 'paddockDetail' && !!activePaddock"
    :title="activePaddock?.name || t('paddockDetail')"
    :subtitle="activePaddock?.landUse ? t('landUse_' + activePaddock.landUse) : t('paddockDetail')"
    wide
    @cancel="modal = ''"
  >
    <template v-if="activePaddock" #header-extra>
      <span class="paddock-drawer-dot" :style="{ background: activePaddock.color }" />
      <NTag size="small" round :bordered="false">
        {{ activePaddock.areaHa != null ? formatNum(activePaddock.areaHa, 1) + ' ha' : t('areaPending') }}
      </NTag>
    </template>

    <div v-if="activePaddock" class="paddock-drawer-body">
      <div class="paddock-drawer-summary">
        <div>
          <span>{{ t('quantity') }}</span>
          <strong>{{ formatNum(activePaddock.totalHead, 0) }} {{ t('headUnit') }}</strong>
        </div>
        <div>
          <span>{{ t('flocks') }}</span>
          <strong>{{ activePaddock.flocks.length }}</strong>
        </div>
        <div>
          <span>{{ t('stockingRate') }}</span>
          <strong>{{ activePaddock.stockingLabel }}</strong>
        </div>
      </div>

      <section class="drawer-section">
        <div class="drawer-section__head">
          <h3>{{ t('paddockFlocks') }}</h3>
          <NButton
            v-if="maintain"
            size="small"
            :disabled="busy || isHistoricalSnapshot"
            data-testid="paddock-drawer-add-flock-btn"
            @click="open(undefined, activePaddock.zone?.id ?? null)"
          >
            {{ t('addFlockHere') }}
          </NButton>
        </div>

        <div v-if="activePaddock.flocks.length" class="paddock-flock-list">
          <div
            v-for="f in activePaddock.flocks"
            :key="f.id"
            class="paddock-flock-item"
            :data-testid="'paddock-drawer-flock-' + f.id"
          >
            <div class="paddock-flock-item__top">
              <div class="m-cell-stack">
                <button type="button" class="m-cell-link" :data-testid="'paddock-flock-detail-' + f.id" @click="form = f; modal = 'flockDetails'">
                  <IconGlyph :name="f.species || 'SHEEP'" :size="16" /> {{ f.name }}
                </button>
                <span class="m-cell-secondary">
                  {{ [f.number, types.includes(f.flock_type) ? t(f.flock_type) : f.flock_type, presetLabel(f.breed, locale, breeds[f.species ?? ''])].filter(Boolean).join(' · ') }}
                </span>
              </div>
              <div class="flock-status-stack">
                <WithholdingBadge
                  v-if="f.in_withholding"
                  :until="f.withholding_until"
                  :test-id="'paddock-flock-whp-' + f.id"
                />
                <MStatusTag :status="f.health_status" domain="health" size="tiny" />
                <MStatusTag :status="f.status" size="tiny" />
              </div>
            </div>

            <div class="paddock-flock-item__stats">
              <span>{{ t('quantity') }} <b>{{ f.quantity ?? t('undeclared') }}</b></span>
              <span>{{ t('currentTags') }} <b>{{ f.tag_count ?? 0 }}</b></span>
              <span>{{ t('testTimes') }} <b>{{ f.test_count ?? 0 }}</b></span>
            </div>

            <div class="paddock-flock-item__actions">
              <button type="button" class="text-btn" @click="modal = ''; showSheep(f.id)">{{ t('taggedSheep') }}</button>
              <button v-if="canReadAssets" type="button" class="text-btn" @click="showMovements(f)">{{ t('movementAudit') }}</button>
              <button
                v-if="canOperateAssets"
                type="button"
                class="text-btn"
                :disabled="busy || isHistoricalSnapshot"
                data-testid="paddock-drawer-new-movement-btn"
                @click="openMovement(f)"
              >
                {{ t('newMovement') }}
              </button>
              <button
                v-if="maintain"
                type="button"
                class="text-btn"
                :disabled="busy || isHistoricalSnapshot"
                @click="open(f)"
              >
                {{ t('edit') }}
              </button>
            </div>
          </div>
        </div>
        <p v-else class="muted">{{ t('noFlocksInPaddock') }}</p>
      </section>

      <section v-if="canReadAssets" class="drawer-section">
        <div class="drawer-section__head">
          <h3>{{ t('recentMovements') }}</h3>
        </div>
        <NSkeleton v-if="paddockMovementsLoading" height="32px" :repeat="3" />
        <div v-else-if="paddockMovements.length" class="movement-timeline">
          <div v-for="item in paddockMovements" :key="item.id" class="movement-item">
            <div class="m-cell-stack">
              <span class="m-cell-primary">
                {{ t('movement_' + item.event_type) }} · {{ item.flockName }}
              </span>
              <span class="m-cell-secondary">
                {{ formatDisplayDate(item.event_date, locale) }}{{ item.notes ? ' · ' + item.notes : '' }}
              </span>
            </div>
            <span
              class="m-cell-num"
              :class="item.headcount_delta > 0 ? 'is-success' : item.headcount_delta < 0 ? 'is-danger' : ''"
            >
              {{ item.headcount_delta > 0 ? '+' : '' }}{{ item.headcount_delta }}
            </span>
          </div>
        </div>
        <p v-else class="muted">{{ t('noMovements') }}</p>
      </section>
    </div>

    <template #footer>
      <RouterLink v-if="activePaddock?.zone" v-slot="{ navigate, href }" custom to="/ranch/zones">
        <NButton tag="a" :href="href" data-testid="flock-detail-records-btn" @click="navigate">{{ t('openZoneMap') }}</NButton>
      </RouterLink>
      <NButton @click="modal = ''">{{ t('close') }}</NButton>
    </template>
  </MFormDrawer>

  <!-- Flock Detail Drawer -->
  <MFormDrawer
    :show="modal === 'flockDetails'"
    :title="t('flockDetails')"
    :subtitle="`${form.name} · ${form.number}`"
    @cancel="modal = ''"
  >
    <template #header-extra>
      <IconGlyph :name="form.species || 'SHEEP'" />
      <WithholdingBadge
        v-if="form.in_withholding"
        :until="form.withholding_until"
        :test-id="'flock-detail-whp-' + form.id"
      />
      <MStatusTag :status="form.health_status" domain="health" size="small" />
      <MStatusTag :status="form.status" size="small" />
    </template>

    <div class="detail-kv-grid">
      <div><span>{{ t('paddockLabel') }}</span><b><ZoneBadge :zone-id="form.zone_id" :label="byId(zones, form.zone_id)" :color="form.zone_id ? zoneColors[form.zone_id] : undefined" /></b></div>
      <div><span>{{ t('breed') }}</span><b>{{ presetLabel(form.breed, locale, breeds[form.species ?? '']) || '—' }}</b></div>
      <div><span>{{ t('quantity') }}</span><b class="m-cell-num">{{ form.quantity ?? t('undeclared') }}</b></div>
      <div><span>{{ t('currentTags') }}</span><b class="m-cell-num">{{ form.tag_count ?? 0 }}</b></div>
      <div><span>{{ t('testTimes') }}</span><b class="m-cell-num">{{ form.test_count ?? 0 }}</b></div>
      <div><span>{{ t('dsePerHead') }}</span><b class="m-cell-num">{{ form.dse_per_head ?? '—' }}</b></div>
    </div>
    <p class="paddock-footnote">{{ t('flockHint') }}</p>

    <template #footer>
      <NButton @click="modal = ''; showSheep(form.id)">{{ t('taggedSheep') }}</NButton>
      <RouterLink
        v-slot="{ navigate, href }"
        custom
        :to="{ path: '/ranch/wool', query: { tab: 'records', flock_id: form.id } }"
      >
        <NButton type="primary" tag="a" :href="href" data-testid="flock-detail-records-btn" @click="navigate">
          {{ t('viewTests') }}
        </NButton>
      </RouterLink>
    </template>
  </MFormDrawer>

  <!-- Deactivate / Restore Flock Confirm Modal -->
  <MConfirmModal
    :show="modal === 'deactivateFlock' || modal === 'restoreFlock'"
    :title="modal ? t(modal) : ''"
    :subject="`${form.name} · ${form.number}`"
    :description="t(modal === 'deactivateFlock' ? 'deactivationHint' : 'restoreHint')"
    :action="modal || 'save'"
    confirm-test-id="flock-status-confirm-btn"
    :danger="modal === 'deactivateFlock'"
    :busy="busy"
    :error="error"
    @cancel="modal = ''; error = ''"
    @confirm="save"
  />

  <!-- Create / Edit Flock & Move Sheep Drawer -->
  <MFormDrawer
    :show="['changeFlock', 'bulkMove', 'addFlock', 'editFlock'].includes(modal)"
    :title="modal ? t(modal) : ''"
    wide
    :busy="busy"
    :error="error"
    action="save"
    submit-test-id="flock-drawer-submit-btn"
    :disabled="flockSubmitDisabled"
    @cancel="modal = ''; error = ''"
    @submit="save"
  >
    <NForm
      v-if="modal === 'changeFlock' || modal === 'bulkMove'"
      label-placement="top"
      :show-feedback="false"
      class="m-form-grid"
      @submit.prevent="save"
    >
      <b v-if="modal === 'bulkMove'" class="span-all">{{ t('pickSheep', { n: selected.length }) }}</b>
      <b v-else class="span-all">{{ t('animal') }} · {{ moving[0]?.animal_id }}</b>
      <NFormItem :label="t('targetFlock')" class="span-all">
        <Choice
          v-model="assigned"
          :disabled="busy"
          :items="flockOptions.filter(f => f.status === 'active')"
          nullable
          empty="unassigned"
          data-testid="sheep-target-flock-select"
        />
      </NFormItem>
      <div class="span-all move-preview">
        <p v-for="s in moving" :key="s.id">
          <span class="mono">{{ s.animal_id }}</span> · {{ flockName(s.flock_id) }} → <b>{{ flockName(assigned) }}</b>
        </p>
      </div>
      <small class="span-all muted">{{ t('moveHint') }}</small>
    </NForm>

    <NForm
      v-else
      label-placement="top"
      :show-feedback="false"
      class="m-form-grid"
      @submit.prevent="save"
    >
      <NFormItem :label="t('number')" required>
        <NInput
          v-model:value="form.number"
          clearable
          :maxlength="64"
          :input-props="inputTestAttrs('flock-number-input', { required: true, 'aria-label': t('number') })"
        />
      </NFormItem>
      <NFormItem :label="t('flockName')" required>
        <NInput
          v-model:value="form.name"
          clearable
          :maxlength="120"
          :input-props="inputTestAttrs('flock-name-input', { required: true, 'aria-label': t('flockName') })"
        />
      </NFormItem>
      <NFormItem :label="t('flockType')">
        <Choice v-model="form.flock_type" :items="types" tag data-testid="flock-type-select" />
      </NFormItem>
      <NFormItem :label="t('breed')" required>
        <NSelect
          :value="form.breed || null"
          filterable tag
          :filter="filterPreset"
          :options="selectOptions(breeds[form.species ?? ''], locale)"
          :placeholder="t('breedExample')"
          data-testid="flock-breed-select"
          :node-props="option => ({ 'data-testid': 'flock-breed-option-' + option.value })"
          :input-props="inputTestAttrs('flock-breed-input', { maxlength: 80, 'aria-label': t('breed'), 'aria-required': true, required: !form.breed })"
          @update:value="value => { form.breed = value ?? '' }"
        />
      </NFormItem>
      <NFormItem :label="t('paddockLabel')">
        <Choice v-model="form.zone_id" :items="zones" empty="unassigned" nullable data-testid="flock-zone-select" />
      </NFormItem>
      <NFormItem :label="t('species')">
        <Choice v-model="form.species" :items="['SHEEP', 'CATTLE', 'OTHER']" prefix="species_" data-testid="flock-species-select" />
      </NFormItem>
      <NFormItem :label="t('livestockClass')">
        <NSelect
          :value="form.livestock_class || null"
          filterable tag clearable
          :filter="filterPreset"
          :options="selectOptions(livestockClasses[form.species ?? ''], locale)"
          data-testid="flock-class-select"
          :node-props="option => ({ 'data-testid': 'flock-class-option-' + option.value })"
          :input-props="inputTestAttrs('flock-class-input', { maxlength: 40, 'aria-label': t('livestockClass') })"
          @update:value="value => { form.livestock_class = value ?? '' }"
        />
      </NFormItem>
      <NFormItem :label="t('enterprise')">
        <Choice
          v-model="form.enterprise_id"
          :items="enterprises.filter(v => v.is_active).map(v => ({ ...v, name: v.name }))"
          empty="unassigned"
          nullable
          data-testid="flock-enterprise-select"
        />
      </NFormItem>
      <NFormItem :label="t('dsePerHead')">
        <NInputNumber
          v-model:value="form.dse_per_head"
          :show-button="false"
          :min="0"
          :step="0.01"
          :input-props="inputTestAttrs('flock-dse-input', { 'aria-label': t('dsePerHead') })"
        />
      </NFormItem>
      <NFormItem :label="t('bookValuePerHead')">
        <NInputNumber
          v-model:value="form.book_value_per_head"
          :show-button="false"
          :min="0"
          :step="0.01"
          :input-props="inputTestAttrs('flock-book-value-input', { 'aria-label': t('bookValuePerHead') })"
        />
      </NFormItem>
      <NFormItem :label="t('quantity')">
        <NInputNumber
          v-model:value="form.quantity"
          :show-button="false"
          :min="0"
          :max="9007199254740991"
          :precision="0"
          :placeholder="t('undeclared')"
          :disabled="isCountLocked"
          :input-props="inputTestAttrs('flock-quantity-input', { 'aria-label': t('quantity') })"
        />
      </NFormItem>
      <small v-if="isCountLocked" class="span-all hint">{{ t('movementRequiredHint') }}</small>
      <NFormItem :label="t('health')">
        <Choice
          v-model="form.health_status"
          :items="['healthy', 'unknown', 'attention', 'quarantine']"
          prefix="health_"
          data-testid="flock-health-select"
        />
      </NFormItem>
      <NFormItem :label="t('status')">
        <Choice v-model="form.status" :items="['active', 'inactive']" data-testid="flock-status-select" />
      </NFormItem>
      <small class="span-all muted">{{ t('flockHint') }}</small>
    </NForm>
  </MFormDrawer>

  <!-- Movement Audit Drawer -->
  <MFormDrawer
    :show="modal === 'movements'"
    :title="t('movementAudit')"
    :subtitle="movementFlock ? `${movementFlock.name} · ${t('quantity')} ${movementFlock.quantity ?? t('undeclared')}` : undefined"
    wide
    :busy="busy"
    @cancel="modal = ''; error = ''"
  >
    <template v-if="canOperateAssets || movementFlock?.in_withholding" #header-extra>
      <WithholdingBadge
        v-if="movementFlock?.in_withholding"
        :until="movementFlock.withholding_until"
      />
      <NButton
        v-if="canOperateAssets"
        type="primary"
        size="small"
        :disabled="busy || isHistoricalSnapshot"
        data-testid="flock-new-movement-btn"
        @click="openMovement()"
      >
        {{ t('newMovement') }}
      </NButton>
    </template>

    <MDataTable
      :columns="movementColumns"
      :data="movements"
      :row-key="row => row.id"
      :loading="busy"
      empty-label="noMovements"
      size="small"
    />
  </MFormDrawer>

  <!-- Record New Movement Drawer -->
  <MFormDrawer
    :show="modal === 'newMovement'"
    :title="t('newMovement')"
    :subtitle="movementFlock?.name"
    :busy="busy"
    :error="error"
    action="save"
    submit-test-id="movement-submit-btn"
    @cancel="modal = ''; error = ''"
    @submit="saveMovement()"
  >
    <NForm label-placement="top" :show-feedback="false" class="m-form-grid" @submit.prevent="saveMovement()">
      <NFormItem :label="t('movementType')">
        <Choice
          v-model="movementForm.event_type"
          :items="['BIRTH', 'PURCHASE', 'SALE', 'DEATH', 'RECLASS', 'COUNT_ADJUST']"
          prefix="movement_"
          data-testid="movement-type-select"
        />
      </NFormItem>
      <NFormItem :label="t('eventDate')" required>
        <NDatePicker
          :key="'movement-date-' + locale"
          :formatted-value="movementForm.event_date || null"
          type="date"
          value-format="yyyy-MM-dd"
          :format="datePickerFormat(locale)"
          data-testid="movement-date-input"
          @update:formatted-value="v => { movementForm.event_date = v ?? '' }"
        />
      </NFormItem>
      <NFormItem :label="t('headcountDelta')" required>
        <NInputNumber
          v-model:value="movementForm.headcount_delta"
          :show-button="false"
          :precision="0"
          :input-props="inputTestAttrs('movement-delta-input', { required: true, 'aria-label': t('headcountDelta') })"
        />
      </NFormItem>
      <NFormItem :label="t('unitPrice')">
        <NInputNumber
          v-model:value="movementForm.unit_price"
          :show-button="false"
          :min="0"
          :step="0.01"
          :input-props="inputTestAttrs('movement-unit-price-input', { 'aria-label': t('unitPrice') })"
        />
      </NFormItem>
      <NFormItem :label="t('totalAmount')">
        <NInputNumber
          v-model:value="movementForm.total_amount"
          :show-button="false"
          :min="0"
          :step="0.01"
          :input-props="inputTestAttrs('movement-total-amount-input', { 'aria-label': t('totalAmount') })"
        />
      </NFormItem>
      <NFormItem :label="t('notes')" class="span-all">
        <NInput
          v-model:value="movementForm.notes"
          type="textarea"
          :rows="3"
          :maxlength="2000"
          :input-props="inputTestAttrs('movement-notes-input', { 'aria-label': t('notes') })"
        />
      </NFormItem>
      <SaleWithholdingWarning
        v-if="withholding.warn"
        v-model:notes="movementForm.notes"
        prefix="livestock"
        :flock="movementFlock"
        :until="withholding.until"
        :show="confirmOpen"
        :busy="busy"
        :error="error"
        @cancel="confirmOpen = false"
        @confirm="saveMovement(true)"
      />
    </NForm>
  </MFormDrawer>
</template>

<style scoped>
.livestock-tabs {
  margin-bottom: 0;
}
.livestock-search {
  width: min(250px, 100%);
}
.as-of-group {
  display: inline-flex;
  align-items: center;
  gap: 8px;
}
.as-of-picker {
  width: 152px;
}
.snapshot-banner {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 14px;
  flex-wrap: wrap;
  padding: 12px 16px;
  border-radius: var(--radius-card);
  background: var(--warning-bg);
  border: 1px solid var(--warning-border);
  color: var(--warning);
}
.m-surface-card > .snapshot-banner {
  margin-bottom: 14px;
}
.snapshot-banner__main {
  display: flex;
  align-items: center;
  gap: 12px;
  min-width: 0;
  flex: 1;
}
.snapshot-banner__icon {
  width: 34px;
  height: 34px;
  border-radius: 9px;
  background: var(--warning-bg);
  border: 1px solid var(--warning-border);
  color: var(--warning);
  display: grid;
  place-items: center;
  flex: none;
}
.snapshot-banner__text {
  display: flex;
  flex-direction: column;
  gap: 2px;
  min-width: 0;
}
.snapshot-banner__text strong {
  font-size: 13.5px;
  font-weight: 650;
  color: var(--warning);
  font-variant-numeric: tabular-nums;
}
.snapshot-banner__text span {
  font-size: 12.5px;
  color: var(--text-secondary);
  line-height: 1.45;
}
.view-toggle {
  display: inline-flex;
  padding: 3px;
  border-radius: 9px;
  background: var(--bg-subtle);
  border: 1px solid var(--border-hairline);
}
.view-toggle__btn {
  border: 0;
  background: transparent;
  color: var(--text-secondary);
  font-size: 13px;
  font-weight: 550;
  padding: 6px 12px;
  border-radius: 6px;
  transition: background-color 0.14s ease, color 0.14s ease;
}
.view-toggle__btn.is-active {
  background: var(--bg-surface);
  color: var(--ink);
  box-shadow: var(--shadow-control);
}

.paddock-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(292px, 1fr));
  gap: 16px;
}
.paddock-card {
  position: relative;
  display: flex;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
  overflow: hidden;
  cursor: pointer;
  transition: border-color 150ms var(--ease-ui), transform 150ms var(--ease-ui), box-shadow 150ms var(--ease-ui);
}
.paddock-card:hover,
.paddock-card:focus-visible {
  border-color: var(--paddock-color, var(--brand-accent));
  transform: translateY(-1px);
  box-shadow: var(--shadow-card);
  outline: none;
}
.paddock-card--skeleton {
  display: grid;
  gap: 12px;
  padding: 20px;
  cursor: default;
}
.paddock-card__bar {
  width: 5px;
  flex: none;
  background: var(--paddock-color, var(--brand-accent));
}
.paddock-card__body {
  flex: 1;
  min-width: 0;
  padding: 16px 18px;
  display: grid;
  gap: 14px;
}
.paddock-card__head {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 10px;
}
.paddock-card__title-wrap {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
  min-width: 0;
}
.paddock-card__title-wrap h3 {
  margin: 0;
  font-size: 16px;
  font-weight: 650;
  color: var(--ink);
  overflow-wrap: anywhere;
}
.paddock-card__use {
  padding: 2px 8px;
  border-radius: 999px;
  font-size: 11.5px;
  font-weight: 550;
  background: var(--paddock-tint, var(--bg-subtle));
  color: var(--ink);
}
.paddock-card__alert-dot {
  width: 9px;
  height: 9px;
  border-radius: 50%;
  background: var(--warning);
  box-shadow: 0 0 0 3px var(--warning-bg);
  flex: none;
  margin-top: 5px;
}

.paddock-metrics {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 10px;
  margin: 0;
  padding: 10px 12px;
  border-radius: 9px;
  background: var(--nav);
}
.paddock-metrics dt {
  font-size: 11.5px;
  color: var(--text-muted);
  margin-bottom: 3px;
}
.paddock-metrics dd {
  margin: 0;
  font-size: 15px;
  font-weight: 650;
  color: var(--ink);
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
}
.paddock-metrics dd small {
  font-size: 11.5px;
  font-weight: 500;
  color: var(--text-secondary);
}

.paddock-load {
  display: grid;
  gap: 6px;
}
.paddock-load__head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  font-size: 12px;
  color: var(--text-secondary);
}
.paddock-load__val {
  font-variant-numeric: tabular-nums;
  font-weight: 600;
  color: var(--ink);
}
.paddock-load__val.is-warning { color: var(--warning); }
.paddock-load__val.is-danger { color: var(--danger); }
.paddock-load__track {
  height: 6px;
  border-radius: 999px;
  background: var(--neutral-bg);
  overflow: hidden;
}
.paddock-load__fill {
  display: block;
  height: 100%;
  border-radius: 999px;
  background: var(--paddock-color, var(--brand-accent));
  transition: width 0.25s ease;
}
.paddock-load__fill.is-warning { background: var(--warning); }
.paddock-load__fill.is-danger { background: var(--danger); }

.paddock-chips {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}
.paddock-chip {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 12px;
  padding: 2px 9px;
  border-radius: 6px;
  background: var(--bg-subtle);
  color: var(--text-secondary);
  max-width: 170px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.paddock-chip--more {
  font-weight: 600;
  color: var(--ink);
}
.paddock-empty-hint {
  margin: 0;
  font-size: 12.5px;
  color: var(--text-muted);
}
.paddock-footnote {
  margin: 4px 0 0;
  font-size: 12.5px;
  color: var(--text-muted);
}

.sheep-toolbar {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
  margin-bottom: 14px;
}
.sheep-toolbar :deep(.n-select) {
  width: 210px;
  max-width: 100%;
}
.sheep-unassigned-check {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  font-size: 13.5px;
  color: var(--text-secondary);
}
.bulk-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 10px 14px;
  border-radius: 9px;
  background: var(--brand-accent-soft);
  color: var(--accent-text);
  margin-bottom: 12px;
}
.sheep-count {
  margin: 0 0 10px;
}

:deep(.ledger-type-icons) { display: inline-flex; align-items: center; gap: 6px; }
:deep(.flock-dual-num) {
  white-space: nowrap;
  font-variant-numeric: tabular-nums;
}
:deep(.flock-status-stack) {
  display: inline-flex;
  flex-wrap: wrap;
  gap: 5px;
  align-items: center;
}
:deep(.flock-actions-cell) {
  display: inline-flex;
  align-items: center;
  justify-content: flex-end;
  gap: 8px;
}

.paddock-drawer-dot {
  width: 10px;
  height: 10px;
  border-radius: 50%;
  flex: none;
}
.paddock-drawer-body {
  display: grid;
  gap: 20px;
}
.paddock-drawer-summary {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 12px;
  padding: 14px 16px;
  border-radius: 10px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
}
.paddock-drawer-summary span {
  display: block;
  font-size: 12px;
  color: var(--text-muted);
  margin-bottom: 4px;
}
.paddock-drawer-summary strong {
  font-size: 18px;
  font-weight: 700;
  color: var(--ink);
  font-variant-numeric: tabular-nums;
}
.drawer-section {
  display: grid;
  gap: 12px;
}
.drawer-section__head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
}
.drawer-section__head h3 {
  margin: 0;
  font-size: 14.5px;
  font-weight: 650;
  color: var(--ink);
}
.paddock-flock-list {
  display: grid;
  gap: 10px;
}
.paddock-flock-item {
  display: grid;
  gap: 10px;
  padding: 14px 16px;
  border-radius: 10px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
}
.paddock-flock-item__top {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 12px;
}
.paddock-flock-item__stats {
  display: flex;
  flex-wrap: wrap;
  gap: 14px;
  font-size: 12.5px;
  color: var(--text-secondary);
}
.paddock-flock-item__stats b {
  color: var(--ink);
  font-variant-numeric: tabular-nums;
  margin-left: 4px;
}
.paddock-flock-item__actions {
  display: flex;
  flex-wrap: wrap;
  gap: 14px;
  padding-top: 8px;
  border-top: 1px solid var(--border-hairline);
}
.paddock-flock-item__actions .text-btn {
  margin-left: 0;
  font-size: 13px;
}

.movement-timeline {
  display: grid;
  border: 1px solid var(--border-hairline);
  border-radius: 10px;
  overflow: hidden;
}
.movement-item {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 11px 14px;
  background: var(--bg-surface);
  border-bottom: 1px solid var(--border-hairline);
}
.movement-item:last-child {
  border-bottom: none;
}

.detail-kv-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 12px;
  margin-bottom: 16px;
}
.detail-kv-grid > div {
  padding: 12px 14px;
  border-radius: 9px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
}
.detail-kv-grid span {
  display: block;
  font-size: 12px;
  color: var(--text-muted);
  margin-bottom: 4px;
}
.detail-kv-grid b {
  font-size: 15px;
  color: var(--ink);
}
.move-preview p {
  margin: 6px 0;
  font-size: 13.5px;
}
.drawer-textarea {
  width: 100%;
  min-height: 92px;
  padding: 10px 12px;
  font: inherit;
  border: 1px solid var(--border-strong);
  border-radius: 8px;
  background: var(--bg-surface);
  color: var(--ink);
  resize: vertical;
}
.drawer-textarea:focus {
  outline: none;
  border-color: var(--brand-accent);
  box-shadow: var(--focus);
}

.livestock-mla-gap {
  margin-bottom: 12px;
}

@media (max-width: 640px) {
  .paddock-drawer-summary,
  .detail-kv-grid {
    grid-template-columns: minmax(0, 1fr);
  }
}
</style>
