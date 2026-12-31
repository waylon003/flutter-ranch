<script setup lang="ts">
import { cloneVNode, computed, h, onMounted, ref, watch, type VNode } from 'vue'
import {
  NButton,
  NDatePicker,
  NForm,
  NFormItem,
  NInput,
  NInputNumber,
  NSelect,
  NSwitch,
  NTag,
  useMessage,
  type DataTableColumns,
  type SelectOption,
} from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { useRoute, useRouter } from 'vue-router'
import { changeInventoryCategory, inventoryCategories as CATEGORIES, inventoryUnits, type InventoryCategory, filterPreset, selectOptions } from './formPresets'
import Choice from '../Choice.vue'
import RowActions from '../RowActions.vue'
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
import { ApiError } from '../session'
import { addDaysIso, datePickerFormat, formatDisplayDate, normalizeIsoDate, todayIso } from './date'
import IconGlyph from './IconGlyph.vue'
import { roundHalfUp2 } from './finance'
import { byId, errorKey, useAction, useRanch, type Flock, type Zone } from './workspace'

type StockAlertFilter = '' | 'ADEQUATE' | 'LOW_STOCK' | 'EXPIRING'
type TargetType = 'FLOCK' | 'ZONE'

interface FarmInventory {
  id: string
  ranch_id: string
  category: InventoryCategory
  name: string
  batch_no: string | null
  expiry_date: string | null
  container_size: number | string | null
  unit: string
  remaining_qty: number | string
  low_stock_threshold: number | string | null
  cost_per_unit?: number | string | null
  total_value?: number | string | null
  meat_whp_days: number
  esi_days: number
  is_active: boolean
  created_at: string
  updated_at: string
}

interface InventoryRestock {
  id: string
  restock_date: string
  quantity_added: number
  unit_cost?: number
  total_cost?: number
  batch_no: string | null
  expiry_date: string | null
  counterparty: string
  invoice_no: string
  notes: string | null
}

interface InventoryApplication {
  id: string
  ranch_id: string
  inventory_id: string
  client_uuid: string | null
  target_type: TargetType
  target_id: string
  applied_date: string
  quantity_used: number | string
  total_cost?: number | string | null
  whp_expires_at: string | null
  esi_expires_at: string | null
  synced_tx_id: string | null
  notes: string | null
  created_by: string
  created_at: string
}

interface InventoryFormState {
  category: InventoryCategory
  name: string
  batch_no: string
  expiry_date: string | null
  container_size: number | null
  unit: string
  remaining_qty: number | null
  low_stock_threshold: number | null
  cost_per_unit: number | null
  meat_whp_days: number
  esi_days: number
  is_active: boolean
}

interface ApplyFormState {
  target_type: TargetType
  target_id: string | null
  applied_date: string
  quantity_used: number | null
  notes: string
}

const { t, locale } = useI18n()
const route = useRoute()
const router = useRouter()
const toast = useMessage()
const {
  ranch,
  api,
  canReadAssets,
  canOperateAssets,
  canAdminAssets,
  canReadFinance,
  canSeeFinanceSensitive,
} = useRanch()

function mapInventoryError(err: unknown): string {
  if (err instanceof ApiError) {
    if (err.code === 'INSUFFICIENT_STOCK') return 'insufficientStock'
    if (err.code === 'RESOURCE_IN_USE') return 'invInUse'
  }
  return errorKey(err)
}

const { busy, error, run } = useAction(mapInventoryError)
const historyAction = useAction(mapInventoryError)

const inventories = ref<FarmInventory[]>([])
const flocks = ref<Flock[]>([])
const zones = ref<Zone[]>([])
const applications = ref<InventoryApplication[]>([])
const restocks = ref<InventoryRestock[]>([])

const categoryTabs = ['ALL', ...CATEGORIES] as const
type CategoryTab = typeof categoryTabs[number]
const activeCategory = ref<CategoryTab>('LIVESTOCK_TREATMENT')
const initialStock = route.query.stock
const stockFilter = ref<StockAlertFilter>(initialStock === 'LOW_STOCK' || initialStock === 'EXPIRING' ? initialStock : '')
const searchQuery = ref('')

const modal = ref<'' | 'create' | 'edit' | 'apply' | 'restock' | 'history' | 'delete'>('')
const selected = ref<FarmInventory | null>(null)
const applyClientUuid = ref('')

watch(
  () => route.query.category,
  raw => {
    const candidate = String(raw || '') as CategoryTab
    if (categoryTabs.includes(candidate)) {
      activeCategory.value = candidate
    }
  },
  { immediate: true },
)

function selectCategory(cat: CategoryTab) {
  activeCategory.value = cat
  stockFilter.value = ''
  void router.replace({ query: { ...route.query, category: cat, stock: undefined } })
}

// 总览按数据库的 UTC 日期统计，全分类视图与其保持一致。
const today = computed(() => todayIso(activeCategory.value === 'ALL' ? 'UTC' : ranch.time_zone))
const expiryCutoff = computed(() => addDaysIso(today.value, 30))

const canEditCost = computed(() => canReadFinance && canSeeFinanceSensitive)

// Automatically hide cost columns when the user lacks finance sensitivity/read permissions OR when API redacts keys
const apiRedactedInventoryCosts = computed(
  () =>
    inventories.value.length > 0 &&
    inventories.value.every(
      item => !Object.prototype.hasOwnProperty.call(item, 'cost_per_unit') && !Object.prototype.hasOwnProperty.call(item, 'total_value'),
    ),
)
const showInventoryCosts = computed(() => canEditCost.value && !apiRedactedInventoryCosts.value)

const apiRedactedApplicationCosts = computed(
  () =>
    applications.value.length > 0 &&
    applications.value.every(item => !Object.prototype.hasOwnProperty.call(item, 'total_cost')),
)
const showApplicationCosts = computed(() => canEditCost.value && !apiRedactedApplicationCosts.value)

function numOrNull(value: number | string | null | undefined): number | null {
  if (value === null || value === undefined || value === '') return null
  const n = Number(value)
  return Number.isFinite(n) ? n : null
}

function formatQty(value: number | string | null | undefined): string {
  const n = numOrNull(value)
  if (n === null) return '—'
  return n.toLocaleString(locale.value, { maximumFractionDigits: 4 })
}

function formatNullableCurrency(value: number | string | null | undefined, maxDecimals = 2): string {
  const n = numOrNull(value)
  if (n === null) return '—'
  return n.toLocaleString(locale.value, {
    style: 'currency',
    currency: 'AUD',
    minimumFractionDigits: 2,
    maximumFractionDigits: maxDecimals,
  })
}

function isLowStock(item: FarmInventory): boolean {
  const threshold = numOrNull(item.low_stock_threshold)
  const remaining = numOrNull(item.remaining_qty)
  if (threshold === null || remaining === null) return false
  return remaining <= threshold
}

function isExpired(item: FarmInventory): boolean {
  const iso = normalizeIsoDate(item.expiry_date)
  return Boolean(iso && iso < today.value)
}

function isExpiringSoon(item: FarmInventory): boolean {
  const iso = normalizeIsoDate(item.expiry_date)
  return Boolean(iso && iso >= today.value && iso <= expiryCutoff.value)
}

function isExpiringOrExpired(item: FarmInventory): boolean {
  const iso = normalizeIsoDate(item.expiry_date)
  return Boolean(iso && iso <= expiryCutoff.value)
}

function isAdequate(item: FarmInventory): boolean {
  const remaining = numOrNull(item.remaining_qty) ?? 0
  return remaining > 0 && !isLowStock(item) && !isExpiringOrExpired(item)
}

function itemsForCategory(cat: CategoryTab) {
  return inventories.value.filter(item => cat === 'ALL' ? item.is_active : item.category === cat)
}

const categoryItems = computed(() => itemsForCategory(activeCategory.value))

const hasFilters = computed(() => Boolean(searchQuery.value.trim() || stockFilter.value))

const filteredItems = computed(() => {
  const term = searchQuery.value.trim().toLowerCase()
  return categoryItems.value.filter(item => {
    if (stockFilter.value === 'ADEQUATE' && !isAdequate(item)) return false
    if (stockFilter.value === 'LOW_STOCK' && !isLowStock(item)) return false
    if (stockFilter.value === 'EXPIRING' && !isExpiringOrExpired(item)) return false
    if (!term) return true
    return [item.name, item.batch_no ?? ''].some(val => val.toLowerCase().includes(term))
  })
})

const kpis = computed<PageKpiItem[]>(() => {
  const list = categoryItems.value
  const adequateCount = list.filter(isAdequate).length
  const lowCount = list.filter(isLowStock).length
  const expiringCount = list.filter(isExpiringOrExpired).length
  return [
    {
      key: 'ALL',
      label: t('invKpiAll'),
      value: list.length,
      tone: 'default',
      active: !stockFilter.value,
      testId: 'inventory-kpi-all',
    },
    {
      key: 'ADEQUATE',
      label: t('invKpiAdequate'),
      value: adequateCount,
      tone: 'success',
      active: stockFilter.value === 'ADEQUATE',
      testId: 'inventory-kpi-adequate',
    },
    {
      key: 'LOW_STOCK',
      label: t('invKpiLowStock'),
      value: lowCount,
      tone: lowCount > 0 ? 'warning' : 'default',
      active: stockFilter.value === 'LOW_STOCK',
      testId: 'inventory-kpi-low-stock',
    },
    {
      key: 'EXPIRING',
      label: t('invKpiExpiring'),
      value: expiringCount,
      hint: t('invKpiExpiringHint'),
      tone: expiringCount > 0 ? 'danger' : 'default',
      active: stockFilter.value === 'EXPIRING',
      testId: 'inventory-kpi-expiring',
    },
  ]
})

function handleKpiClick(item: PageKpiItem) {
  if (item.key === 'ALL') {
    stockFilter.value = ''
    return
  }
  const next = item.key as Exclude<StockAlertFilter, ''>
  stockFilter.value = stockFilter.value === next ? '' : next
}

function clearFilters() {
  searchQuery.value = ''
  stockFilter.value = ''
}

function blankForm(): InventoryFormState {
  const category = activeCategory.value === 'ALL' ? 'LIVESTOCK_TREATMENT' : activeCategory.value
  return {
    category,
    name: '',
    batch_no: '',
    expiry_date: null,
    container_size: null,
    unit: inventoryUnits[category][0],
    remaining_qty: 0,
    low_stock_threshold: null,
    cost_per_unit: null,
    meat_whp_days: 0,
    esi_days: 0,
    is_active: true,
  }
}

const form = ref<InventoryFormState>(blankForm())
const applyForm = ref<ApplyFormState>({
  target_type: 'FLOCK',
  target_id: null,
  applied_date: todayIso(ranch.time_zone),
  quantity_used: null,
  notes: '',
})

const activeFlockOptions = computed(() =>
  flocks.value
    .filter(f => f.status === 'active')
    .map(f => ({
      label: `${f.name} · ${f.number}${f.quantity != null ? ` (${f.quantity} ${t('headUnit')})` : ''}`,
      value: f.id,
    })),
)

const activeZoneOptions = computed(() =>
  zones.value.map(z => ({
    label: z.name,
    value: z.id,
  })),
)

const applyTargetOptions = computed(() =>
  applyForm.value.target_type === 'FLOCK' ? activeFlockOptions.value : activeZoneOptions.value,
)

function renderApplyTargetOption({ node, option }: { node: VNode; option: SelectOption }) {
  return cloneVNode(node, { 'data-testid': 'inventory-apply-target-option-' + String(option.value) })
}

function handleApplyTargetTypeChange(nextType: string) {
  const typed = (nextType === 'ZONE' ? 'ZONE' : 'FLOCK') as TargetType
  applyForm.value.target_type = typed
  const opts = typed === 'FLOCK' ? activeFlockOptions.value : activeZoneOptions.value
  applyForm.value.target_id = opts[0]?.value ?? null
}

// Live preview calculations for Apply drawer
const applyProjectedRemaining = computed<number | null>(() => {
  if (!selected.value) return null
  const current = numOrNull(selected.value.remaining_qty)
  if (current === null) return null
  const used = numOrNull(applyForm.value.quantity_used) ?? 0
  return Math.round((current - used) * 10000) / 10000
})

const applyExceedsStock = computed(
  () => applyProjectedRemaining.value !== null && applyProjectedRemaining.value < 0,
)

const applyPreviewWhpDate = computed<string | null>(() => {
  if (!selected.value || selected.value.meat_whp_days <= 0) return null
  const base = normalizeIsoDate(applyForm.value.applied_date)
  return base ? addDaysIso(base, selected.value.meat_whp_days) : null
})

const applyPreviewEsiDate = computed<string | null>(() => {
  if (!selected.value || selected.value.esi_days <= 0) return null
  const base = normalizeIsoDate(applyForm.value.applied_date)
  return base ? addDaysIso(base, selected.value.esi_days) : null
})

const applyPreviewEffectiveWhp = computed<string | null>(() => {
  if (applyForm.value.target_type !== 'FLOCK') return null
  const candidates = [applyPreviewWhpDate.value, applyPreviewEsiDate.value].filter((v): v is string => Boolean(v))
  return candidates.length ? candidates.sort().at(-1)! : null
})

const applyPreviewEstimatedCost = computed<number | null>(() => {
  if (!showInventoryCosts.value || !selected.value) return null
  const unitCost = numOrNull(selected.value.cost_per_unit)
  const qty = numOrNull(applyForm.value.quantity_used)
  if (unitCost === null || qty === null || qty <= 0) return null
  return roundHalfUp2(unitCost * qty)
})

const formSubmitDisabled = computed(() => {
  if (!form.value.name.trim() || !form.value.unit.trim() || form.value.unit.length > 16) return true
  if (form.value.remaining_qty === null || form.value.remaining_qty < 0) return true
  return false
})

const applySubmitDisabled = computed(() => {
  if (!applyForm.value.target_id || !normalizeIsoDate(applyForm.value.applied_date)) return true
  if (applyForm.value.quantity_used === null || applyForm.value.quantity_used <= 0) return true
  return false
})

async function loadData() {
  const [invList, flockList, zoneList] = await Promise.all([
    api<FarmInventory[]>('/inventories'),
    api<Flock[]>('/flocks').catch(() => [] as Flock[]),
    api<Zone[]>('/zones').catch(() => [] as Zone[]),
  ])
  inventories.value = invList
  flocks.value = flockList
  zones.value = zoneList
  if (selected.value) {
    selected.value = invList.find(item => item.id === selected.value!.id) ?? null
  }
}

async function refresh() {
  if (!canReadAssets) return
  await run(loadData)
}

function openCreateOrEdit(item?: FarmInventory) {
  selected.value = item ?? null
  error.value = ''
  if (item) {
    form.value = {
      category: item.category,
      name: item.name,
      batch_no: item.batch_no ?? '',
      expiry_date: normalizeIsoDate(item.expiry_date) || null,
      container_size: numOrNull(item.container_size),
      unit: item.unit,
      remaining_qty: numOrNull(item.remaining_qty) ?? 0,
      low_stock_threshold: numOrNull(item.low_stock_threshold),
      cost_per_unit: canEditCost.value ? numOrNull(item.cost_per_unit) : null,
      meat_whp_days: item.meat_whp_days ?? 0,
      esi_days: item.esi_days ?? 0,
      is_active: item.is_active,
    }
    modal.value = 'edit'
  } else {
    form.value = blankForm()
    modal.value = 'create'
  }
}

async function saveInventory() {
  if (formSubmitDisabled.value) return
  const payload: Record<string, unknown> = {
    category: form.value.category,
    name: form.value.name.trim(),
    batch_no: form.value.batch_no.trim() || null,
    expiry_date: normalizeIsoDate(form.value.expiry_date) || null,
    container_size: form.value.container_size,
    unit: form.value.unit.trim(),
    remaining_qty: form.value.remaining_qty ?? 0,
    low_stock_threshold: form.value.low_stock_threshold,
    meat_whp_days: Math.max(0, Math.trunc(form.value.meat_whp_days || 0)),
    esi_days: Math.max(0, Math.trunc(form.value.esi_days || 0)),
    is_active: form.value.is_active,
  }
  if (canEditCost.value) {
    payload.cost_per_unit = form.value.cost_per_unit
  }
  await run(async () => {
    if (modal.value === 'edit' && selected.value) {
      await api(`/inventories/${selected.value.id}`, 'PATCH', payload)
    } else {
      await api('/inventories', 'POST', payload)
    }
    activeCategory.value = form.value.category
    await loadData()
    modal.value = ''
    toast.success(t('invSaved'))
  })
}

function openDelete(item: FarmInventory) {
  selected.value = item
  error.value = ''
  modal.value = 'delete'
}

async function confirmDelete() {
  if (!selected.value) return
  await run(async () => {
    await api(`/inventories/${selected.value!.id}`, 'DELETE')
    await loadData()
    modal.value = ''
    selected.value = null
    toast.success(t('invDeleted'))
  })
}

function blankRestock() {
  return {
    client_uuid: crypto.randomUUID(),
    restock_date: todayIso(ranch.time_zone),
    quantity_added: null as number | null,
    unit_cost: null as number | null,
    total_cost: null as number | null,
    batch_no: '',
    expiry_date: null as string | null,
    counterparty: '',
    invoice_no: '',
    notes: '',
  }
}

const restockForm = ref(blankRestock())
const restockDisabled = computed(() =>
  !restockForm.value.restock_date || (restockForm.value.quantity_added ?? 0) <= 0,
)

function openRestock(item: FarmInventory) {
  selected.value = item
  error.value = ''
  restockForm.value = blankRestock()
  modal.value = 'restock'
}

async function submitRestock() {
  if (!selected.value || restockDisabled.value || busy.value) return
  const path = `/inventories/${selected.value.id}/restock`
  const { unit_cost, total_cost, ...input } = restockForm.value
  await run(async () => {
    await api(path, 'POST', {
      ...input,
      batch_no: input.batch_no.trim() || null,
      counterparty: input.counterparty.trim(),
      invoice_no: input.invoice_no.trim(),
      notes: input.notes.trim() || null,
      ...(canEditCost.value ? { unit_cost, total_cost } : {}),
    })
    await loadData()
    modal.value = ''
    toast.success(t('invRestockSaved'))
  })
}

function openApply(item: FarmInventory) {
  selected.value = item
  error.value = ''
  applyClientUuid.value = crypto.randomUUID()
  const defaultType: TargetType = item.category === 'PADDOCK_INPUT' ? 'ZONE' : 'FLOCK'
  const opts = defaultType === 'FLOCK' ? activeFlockOptions.value : activeZoneOptions.value
  applyForm.value = {
    target_type: defaultType,
    target_id: opts[0]?.value ?? null,
    applied_date: todayIso(ranch.time_zone),
    quantity_used: null,
    notes: '',
  }
  modal.value = 'apply'
}

async function submitApply() {
  if (!selected.value || applySubmitDisabled.value) return
  const payload = {
    client_uuid: applyClientUuid.value || crypto.randomUUID(),
    target_type: applyForm.value.target_type,
    target_id: applyForm.value.target_id,
    applied_date: applyForm.value.applied_date,
    quantity_used: applyForm.value.quantity_used,
    notes: applyForm.value.notes.trim() || null,
  }
  await run(async () => {
    await api(`/inventories/${selected.value!.id}/apply`, 'POST', payload)
    await loadData()
    modal.value = ''
    toast.success(t('invApplySaved'))
  })
}

async function openHistory(item: FarmInventory) {
  selected.value = item
  applications.value = []
  restocks.value = []
  historyAction.error.value = ''
  modal.value = 'history'
  await historyAction.run(async () => {
    ;[applications.value, restocks.value] = await Promise.all([
      api<InventoryApplication[]>(`/inventories/${item.id}/applications`),
      api<InventoryRestock[]>(`/inventories/${item.id}/restocks`),
    ])
  })
}

function resolveTargetName(app: InventoryApplication): string {
  if (app.target_type === 'FLOCK') {
    const f = flocks.value.find(item => item.id === app.target_id)
    return f ? `${f.name} · ${f.number}` : app.target_id.slice(0, 8)
  }
  return byId(zones.value, app.target_id)
}

watch(
  () => applyForm.value.quantity_used,
  () => {
    if (modal.value === 'apply' && error.value) error.value = ''
  },
)

const columns = computed<DataTableColumns<FarmInventory>>(() => {
  const cols: DataTableColumns<FarmInventory> = [
    {
      key: 'name',
      title: t('invName'),
      minWidth: 192,
      render: item => {
        const badgeNode = !item.is_active
          ? h(MStatusTag, { status: 'inactive', size: 'tiny' })
          : isLowStock(item)
            ? h(MStatusTag, { status: 'warning', label: t('invStatus_LOW_STOCK'), size: 'tiny', dot: true })
            : undefined
        return renderCellStack(
          item.name,
          item.batch_no ? `${t('invBatchNo')}: ${item.batch_no}` : t('invNoBatch'),
          {
            badge: badgeNode,
            onClick: () => void openHistory(item),
            testId: 'inventory-name-link-' + item.id,
          },
        )
      },
    },
    {
      key: 'stock',
      title: t('invStockSpec'),
      minWidth: 148,
      render: item => {
        const secondaryParts: string[] = []
        const sizeVal = numOrNull(item.container_size)
        const thresholdVal = numOrNull(item.low_stock_threshold)
        if (sizeVal !== null) {
          secondaryParts.push(t('invSpecText', { size: formatQty(sizeVal), unit: item.unit }))
        }
        if (thresholdVal !== null) {
          secondaryParts.push(t('invThresholdText', { threshold: formatQty(thresholdVal), unit: item.unit }))
        }
        const qtyVal = numOrNull(item.remaining_qty) ?? 0
        const tone = isLowStock(item) || qtyVal <= 0 ? 'danger' : 'default'
        return h('div', { class: 'm-cell-stack' }, [
          renderNumCell(formatQty(item.remaining_qty), { suffix: item.unit, tone }),
          secondaryParts.length
            ? h('div', { class: 'm-cell-secondary' }, secondaryParts.join(' · '))
            : null,
        ])
      },
    },
    {
      key: 'expiry',
      title: t('invExpiryDate'),
      width: 128,
      render: item => {
        const display = formatDisplayDate(item.expiry_date, locale.value)
        const expired = isExpired(item)
        const soon = isExpiringSoon(item)
        return h('div', { class: 'm-cell-stack inv-expiry-cell' }, [
          h(
            'span',
            {
              class: ['m-cell-num', expired ? 'is-danger' : !item.expiry_date ? 'is-muted' : ''],
              'data-testid': 'inventory-expiry-' + item.id,
            },
            display,
          ),
          expired
            ? h(MStatusTag, { status: 'danger', label: t('invStatus_EXPIRED'), size: 'tiny' })
            : soon
              ? h(MStatusTag, { status: 'warning', label: t('invStatus_EXPIRING'), size: 'tiny' })
              : null,
        ])
      },
    },
    {
      key: 'whp',
      title: t('invWhpEsi'),
      width: 118,
      render: item => {
        if (!item.meat_whp_days && !item.esi_days) {
          return h('span', { class: 'm-cell-secondary' }, t('invNoWhp'))
        }
        return renderCellStack(
          t('invWhpDuration', { days: item.meat_whp_days }),
          t('invEsiDuration', { days: item.esi_days }),
        )
      },
    },
  ]

  if (showInventoryCosts.value) {
    cols.push(
      {
        key: 'cost_per_unit',
        title: t('invCostPerUnit'),
        align: 'right',
        width: 96,
        render: item =>
          h(
            'span',
            {
              class: ['m-cell-num', numOrNull(item.cost_per_unit) === null ? 'is-muted' : ''],
              'data-testid': 'inventory-unit-cost-' + item.id,
            },
            formatNullableCurrency(item.cost_per_unit, 4),
          ),
      },
      {
        key: 'total_value',
        title: t('invTotalValue'),
        align: 'right',
        width: 94,
        render: item =>
          h(
            'span',
            {
              class: ['m-cell-num', numOrNull(item.total_value) === null ? 'is-muted' : ''],
              'data-testid': 'inventory-total-value-' + item.id,
            },
            formatNullableCurrency(item.total_value, 2),
          ),
      },
    )
  }

  cols.push({
    key: 'actions',
    title: t('actions'),
    align: 'right',
    width: canAdminAssets ? 286 : 190,
    render: item =>
      h('div', { class: 'inv-actions-cell' }, [
        canAdminAssets
          ? h(
              NButton,
              {
                size: 'tiny',
                disabled: busy.value || !item.is_active,
                'data-testid': 'inventory-restock-' + item.id,
                onClick: () => openRestock(item),
              },
              { default: () => t('invRestock') },
            )
          : null,
        canOperateAssets
          ? h(
              NButton,
              {
                size: 'tiny',
                type: 'primary',
                ghost: true,
                disabled: busy.value || !item.is_active,
                'data-testid': 'inventory-apply-' + item.id,
                onClick: () => openApply(item),
              },
              { default: () => t('invApplyAction') },
            )
          : null,
        h(
          NButton,
          {
            size: 'tiny',
            quaternary: true,
            disabled: busy.value,
            'data-testid': 'inventory-history-' + item.id,
            onClick: () => void openHistory(item),
          },
          { default: () => t('invHistoryAction') },
        ),
        canAdminAssets
          ? h(RowActions, {
              testId: 'inventory-actions-' + item.id,
              items: ['edit', 'remove'],
              danger: ['remove'],
              disabled: busy.value,
              onSelect: (key: string) => (key === 'edit' ? openCreateOrEdit(item) : openDelete(item)),
            })
          : null,
      ]),
  })

  return cols
})

const showRestockCosts = computed(() =>
  canEditCost.value && restocks.value.some(row => row.unit_cost != null || row.total_cost != null),
)
const restockColumns = computed<DataTableColumns<InventoryRestock>>(() => {
  const cols: DataTableColumns<InventoryRestock> = [
    {
      key: 'restock_date', title: t('invRestockDate'), minWidth: 120,
      render: row => renderCellStack(formatDisplayDate(row.restock_date, locale.value), row.notes || undefined),
    },
    {
      key: 'quantity_added', title: t('invAddedQty'), align: 'right', width: 108,
      render: row => renderNumCell(formatQty(row.quantity_added), { suffix: selected.value?.unit }),
    },
    {
      key: 'batch_no', title: t('invBatchNo') + ' / ' + t('invExpiryDate'), minWidth: 140,
      render: row => renderCellStack(row.batch_no || '—', formatDisplayDate(row.expiry_date, locale.value)),
    },
    {
      key: 'counterparty', title: t('invSupplier') + ' / ' + t('financeInvoiceNo'), minWidth: 155,
      render: row => renderCellStack(row.counterparty || '—', row.invoice_no || undefined),
    },
  ]
  if (showRestockCosts.value) {
    cols.push(
      {
        key: 'unit_cost', title: t('invCostPerUnit'), align: 'right', width: 112,
        render: row => formatNullableCurrency(row.unit_cost, 4),
      },
      {
        key: 'total_cost', title: t('invRestockTotal'), align: 'right', width: 112,
        render: row => formatNullableCurrency(row.total_cost),
      },
    )
  }
  return cols
})

const applicationColumns = computed<DataTableColumns<InventoryApplication>>(() => {
  const unit = selected.value?.unit ?? ''
  const cols: DataTableColumns<InventoryApplication> = [
    {
      key: 'applied_date',
      title: t('invAppliedDate'),
      width: 118,
      render: row =>
        h(
          'span',
          { class: 'm-cell-num', 'data-testid': 'inventory-app-date-' + row.id },
          formatDisplayDate(row.applied_date, locale.value),
        ),
    },
    {
      key: 'target',
      title: t('invTarget'),
      minWidth: 168,
      render: row =>
        renderCellStack(resolveTargetName(row), row.notes || undefined, {
          badge: h(
            NTag,
            { size: 'tiny', round: true, bordered: false, type: row.target_type === 'FLOCK' ? 'info' : 'success' },
            { default: () => t('invTargetType_' + row.target_type) },
          ),
        }),
    },
    {
      key: 'quantity_used',
      title: t('invQuantityUsed'),
      align: 'right',
      width: 112,
      render: row => renderNumCell(formatQty(row.quantity_used), { suffix: unit }),
    },
    {
      key: 'whp',
      title: t('invHistoryWhpCol'),
      width: 142,
      render: row => {
        if (!row.whp_expires_at && !row.esi_expires_at) {
          return h('span', { class: 'm-cell-secondary' }, '—')
        }
        return renderCellStack(
          row.whp_expires_at ? `WHP ${formatDisplayDate(row.whp_expires_at, locale.value)}` : 'WHP —',
          row.esi_expires_at ? `ESI ${formatDisplayDate(row.esi_expires_at, locale.value)}` : undefined,
        )
      },
    },
  ]

  if (showApplicationCosts.value) {
    cols.push({
      key: 'total_cost',
      title: t('invHistoryCost'),
      align: 'right',
      width: 116,
      render: row =>
        h(
          'span',
          {
            class: ['m-cell-num', numOrNull(row.total_cost) === null ? 'is-muted' : ''],
            'data-testid': 'inventory-app-cost-' + row.id,
          },
          formatNullableCurrency(row.total_cost, 2),
        ),
    })
  }

  return cols
})

onMounted(refresh)
</script>

<template>
  <MPageShell
    v-if="canReadAssets"
    :subtitle="t('invGuide')"
    :busy="busy"
    :error="!modal ? error : ''"
    :kpis="kpis"
    refresh-test-id="inventory-refresh-btn"
    @refresh="refresh"
    @kpi-click="handleKpiClick"
  >
    <template #actions>
      <NButton
        v-if="canAdminAssets"
        type="primary"
        data-testid="inventory-create-btn"
        :disabled="busy"
        @click="openCreateOrEdit()"
      >
        <template #icon><IconGlyph name="plus" /></template>
        {{ t('invCreate') }}
      </NButton>
    </template>

    <template #tabs>
      <div class="tabs inv-tabs">
        <button
          v-for="cat in categoryTabs"
          :key="cat"
          type="button"
          :data-testid="'inventory-tab-' + cat"
          :aria-pressed="activeCategory === cat"
          @click="selectCategory(cat)"
        >
          <span>{{ t('invCategory_' + cat) }}</span>
          <span class="inv-tab-count">{{ itemsForCategory(cat).length }}</span>
        </button>
      </div>
    </template>

    <template #filters>
      <NInput
        v-model:value="searchQuery"
        clearable
        class="inv-search"
        :placeholder="t('invSearchPlaceholder')"
        :input-props="inputTestAttrs('inventory-search-input', { type: 'search', 'aria-label': t('invNameLabel') })"
      />
      <Choice
        v-model="stockFilter"
        :items="['ADEQUATE', 'LOW_STOCK', 'EXPIRING']"
        prefix="invStatus_"
        empty="invStatus_ALL"
        data-testid="inventory-status-filter"
        :aria-label="t('status')"
      />
    </template>

    <template #toolbar-end>
      <NButton
        v-if="hasFilters"
        size="small"
        quaternary
        data-testid="inventory-clear-filters-btn"
        @click="clearFilters"
      >
        {{ t('clearFilters') }}
      </NButton>
    </template>

    <MDataTable
      :columns="columns"
      :data="filteredItems"
      :row-key="row => row.id"
      :row-props="row => ({ 'data-testid': 'inventory-row-' + row.id })"
      :loading="busy"
      :filtered="hasFilters"
      empty-icon="inventory"
      :scroll-x="(showInventoryCosts ? 960 : 760) + (canAdminAssets ? 106 : 0)"
      @clear="clearFilters"
    >
      <template #empty-action>
        <NButton
          v-if="canAdminAssets"
          size="small"
          type="primary"
          data-testid="inventory-empty-create-btn"
          @click="openCreateOrEdit()"
        >
          {{ t('invCreate') }}
        </NButton>
      </template>
    </MDataTable>
  </MPageShell>

  <p v-else class="hint">{{ t('denied') }}</p>

  <!-- Create / Edit Inventory Drawer -->
  <MFormDrawer
    :show="modal === 'create' || modal === 'edit'"
    :title="t(modal === 'create' ? 'invCreate' : 'invEdit')"
    :subtitle="modal === 'edit' ? selected?.name : t('invCategory_' + form.category)"
    wide
    :busy="busy"
    :error="error"
    action="save"
    :disabled="formSubmitDisabled"
    submit-test-id="inventory-drawer-submit-btn"
    cancel-test-id="inventory-drawer-cancel-btn"
    @cancel="modal = ''; error = ''"
    @submit="saveInventory"
  >
    <NForm label-placement="top" :show-feedback="false" class="m-form-grid" @submit.prevent="saveInventory">
      <NFormItem :label="t('invNameLabel')" required>
        <NInput
          v-model:value="form.name"
          clearable
          :maxlength="120"
          :input-props="inputTestAttrs('inventory-name-input', { required: true, 'aria-label': t('invNameLabel') })"
        />
      </NFormItem>
      <NFormItem :label="t('enterpriseCategory')" required>
        <Choice
          :model-value="form.category"
          @update:model-value="changeInventoryCategory(form, $event)"
          :items="CATEGORIES"
          prefix="invCategory_"
          data-testid="inventory-category-select"
        />
      </NFormItem>
      <NFormItem :label="t('invBatchNo')">
        <NInput
          v-model:value="form.batch_no"
          clearable
          :maxlength="64"
          :input-props="inputTestAttrs('inventory-batch-input', { 'aria-label': t('invBatchNo') })"
        />
      </NFormItem>
      <NFormItem :label="t('invExpiryDate')">
        <NDatePicker
          :key="'inv-expiry-' + locale"
          v-model:formatted-value="form.expiry_date"
          type="date"
          value-format="yyyy-MM-dd"
          :format="datePickerFormat(locale)"
          clearable
          data-testid="inventory-expiry-input"
        />
      </NFormItem>
      <NFormItem :label="t('invRemainingQty')" required>
        <NInputNumber
          v-model:value="form.remaining_qty"
          :show-button="false"
          :min="0"
          :step="1"
          :input-props="inputTestAttrs('inventory-remaining-qty-input', { required: true, 'aria-label': t('invRemainingQty') })"
        />
      </NFormItem>
      <NFormItem :label="t('invUnit')" required>
        <NSelect
          :value="form.unit || null"
          filterable tag clearable
          :filter="filterPreset"
          :options="selectOptions(inventoryUnits[form.category], locale)"
          :placeholder="t('invUnitPlaceholder')"
          data-testid="inventory-unit-select"
          :node-props="option => ({ 'data-testid': 'inventory-unit-option-' + option.value })"
          :input-props="inputTestAttrs('inventory-unit-input', { maxlength: 16, 'aria-label': t('invUnit'), 'aria-required': true, required: !form.unit })"
          @update:value="value => { form.unit = value ?? '' }"
        />
      </NFormItem>
      <NFormItem :label="t('invContainerSize')">
        <NInputNumber
          v-model:value="form.container_size"
          :show-button="false"
          :min="0"
          :step="1"
          :input-props="inputTestAttrs('inventory-container-size-input', { 'aria-label': t('invContainerSize') })"
        />
      </NFormItem>
      <NFormItem :label="t('invLowStockThreshold')">
        <NInputNumber
          v-model:value="form.low_stock_threshold"
          :show-button="false"
          :min="0"
          :step="1"
          :input-props="inputTestAttrs('inventory-low-stock-input', { 'aria-label': t('invLowStockThreshold') })"
        />
      </NFormItem>
      <NFormItem :label="t('invMeatWhpDays')">
        <NInputNumber
          v-model:value="form.meat_whp_days"
          :show-button="false"
          :min="0"
          :precision="0"
          :input-props="inputTestAttrs('inventory-whp-days-input', { 'aria-label': t('invMeatWhpDays') })"
        />
      </NFormItem>
      <NFormItem :label="t('invEsiDays')">
        <NInputNumber
          v-model:value="form.esi_days"
          :show-button="false"
          :min="0"
          :precision="0"
          :input-props="inputTestAttrs('inventory-esi-days-input', { 'aria-label': t('invEsiDays') })"
        />
      </NFormItem>
      <NFormItem v-if="canEditCost" :label="t('invCostPerUnit')">
        <NInputNumber
          v-model:value="form.cost_per_unit"
          :show-button="false"
          :min="0"
          :step="0.01"
          :input-props="inputTestAttrs('inventory-cost-input', { 'aria-label': t('invCostPerUnit') })"
        />
      </NFormItem>
      <NFormItem v-if="modal === 'edit'" :label="t('invActive')">
        <NSwitch v-model:value="form.is_active" data-testid="inventory-active-switch" />
      </NFormItem>
    </NForm>
  </MFormDrawer>

  <MFormDrawer
    :show="modal === 'restock' && !!selected"
    :title="t('invRestock')"
    :subtitle="selected ? `${selected.name} · ${formatQty(selected.remaining_qty)} ${selected.unit}` : undefined"
    wide
    :busy="busy"
    :error="error"
    action="invRestock"
    :disabled="restockDisabled"
    submit-test-id="inventory-restock-submit-btn"
    cancel-test-id="inventory-restock-cancel-btn"
    @cancel="modal = ''; error = ''"
    @submit="submitRestock"
  >
    <NForm label-placement="top" :show-feedback="false" class="m-form-grid" @submit.prevent="submitRestock">
      <NFormItem :label="t('invRestockDate')" required>
        <NDatePicker
          v-model:formatted-value="restockForm.restock_date"
          type="date"
          value-format="yyyy-MM-dd"
          :format="datePickerFormat(locale)"
          data-testid="inventory-restock-date-input"
        />
      </NFormItem>
      <NFormItem :label="`${t('invAddedQty')} (${selected?.unit})`" required>
        <NInputNumber
          v-model:value="restockForm.quantity_added"
          :min="0.0001" :precision="4" :show-button="false"
          :input-props="inputTestAttrs('inventory-restock-qty-input', { required: true })"
        />
      </NFormItem>
      <template v-if="canEditCost">
        <NFormItem :label="t('invRestockTotal')">
          <NInputNumber
            v-model:value="restockForm.total_cost"
            :disabled="restockForm.unit_cost != null"
            :min="0" :precision="2" :show-button="false" clearable
            :input-props="inputTestAttrs('inventory-restock-total-input')"
          />
        </NFormItem>
        <NFormItem :label="t('invCostPerUnit')">
          <NInputNumber
            v-model:value="restockForm.unit_cost"
            :disabled="restockForm.total_cost != null"
            :min="0" :precision="4" :show-button="false" clearable
            :input-props="inputTestAttrs('inventory-restock-unit-cost-input')"
          />
        </NFormItem>
        <small class="span-all muted">{{ t('invRestockPriceHint') }}</small>
      </template>
      <NFormItem :label="t('invBatchNo')">
        <NInput v-model:value="restockForm.batch_no" :maxlength="64"
          :input-props="inputTestAttrs('inventory-restock-batch-input')" />
      </NFormItem>
      <NFormItem :label="t('invExpiryDate')">
        <NDatePicker
          v-model:formatted-value="restockForm.expiry_date"
          type="date" value-format="yyyy-MM-dd" :format="datePickerFormat(locale)"
          clearable data-testid="inventory-restock-expiry-input"
        />
      </NFormItem>
      <NFormItem :label="t('invSupplier')">
        <NInput v-model:value="restockForm.counterparty" :maxlength="100"
          :input-props="inputTestAttrs('inventory-restock-supplier-input')" />
      </NFormItem>
      <NFormItem :label="t('financeInvoiceNo')">
        <NInput v-model:value="restockForm.invoice_no" :maxlength="64"
          :input-props="inputTestAttrs('inventory-restock-invoice-input')" />
      </NFormItem>
      <NFormItem :label="t('notes')" class="span-all">
        <NInput v-model:value="restockForm.notes" type="textarea" :rows="2" :maxlength="255"
          :input-props="inputTestAttrs('inventory-restock-notes-input')" />
      </NFormItem>
    </NForm>
  </MFormDrawer>

  <!-- Apply Inventory Drawer -->
  <MFormDrawer
    :show="modal === 'apply' && !!selected"
    :title="t('invApplyTitle')"
    :subtitle="selected ? `${selected.name} · ${formatQty(selected.remaining_qty)} ${selected.unit}` : undefined"
    wide
    :busy="busy"
    :error="error"
    action="invApplyAction"
    :disabled="applySubmitDisabled"
    submit-test-id="inventory-apply-submit-btn"
    cancel-test-id="inventory-apply-cancel-btn"
    @cancel="modal = ''; error = ''"
    @submit="submitApply"
  >
    <div v-if="selected" class="inv-apply-body">
      <NForm label-placement="top" :show-feedback="false" class="m-form-grid" @submit.prevent="submitApply">
        <NFormItem :label="t('invTargetType')" required>
          <Choice
            v-model="applyForm.target_type"
            :items="['FLOCK', 'ZONE']"
            prefix="invTargetType_"
            data-testid="inventory-apply-target-type-select"
            @change="handleApplyTargetTypeChange"
          />
        </NFormItem>
        <NFormItem :label="t('invTarget')" required>
          <NSelect
            v-model:value="applyForm.target_id"
            :options="applyTargetOptions"
            :render-option="renderApplyTargetOption"
            filterable
            :placeholder="t(applyForm.target_type === 'FLOCK' ? 'invTargetPlaceholderFlock' : 'invTargetPlaceholderZone')"
            data-testid="inventory-apply-target-select"
          />
        </NFormItem>
        <NFormItem :label="t('invAppliedDate')" required>
          <NDatePicker
            :key="'inv-apply-date-' + locale"
            :formatted-value="applyForm.applied_date || null"
            type="date"
            value-format="yyyy-MM-dd"
            :format="datePickerFormat(locale)"
            data-testid="inventory-apply-date-input"
            @update:formatted-value="v => { applyForm.applied_date = v ?? '' }"
          />
        </NFormItem>
        <NFormItem :label="`${t('invQuantityUsed')} (${selected.unit})`" required>
          <NInputNumber
            v-model:value="applyForm.quantity_used"
            :show-button="false"
            :min="0.0001"
            :step="1"
            :input-props="inputTestAttrs('inventory-apply-qty-input', { required: true, 'aria-label': t('invQuantityUsed') })"
          />
        </NFormItem>
        <NFormItem :label="t('notes')" class="span-all">
          <NInput
            v-model:value="applyForm.notes"
            type="textarea"
            :rows="2"
            :maxlength="255"
            :input-props="inputTestAttrs('inventory-apply-notes-input', { 'aria-label': t('notes') })"
          />
        </NFormItem>
      </NForm>

      <!-- Real-time Stock & Withholding Preview Card -->
      <section
        class="apply-preview-card"
        :class="{ 'is-danger': applyExceedsStock }"
        data-testid="inventory-apply-preview"
      >
        <h3>{{ t('invApplyPreviewTitle') }}</h3>
        <div class="apply-preview-grid">
          <div class="apply-preview-item">
            <span>{{ t('invPreviewRemaining') }}</span>
            <strong
              class="m-cell-num"
              :class="{ 'is-danger': applyExceedsStock }"
              data-testid="inventory-apply-preview-remaining"
            >
              {{ applyProjectedRemaining !== null ? `${formatQty(applyProjectedRemaining)} ${selected.unit}` : '—' }}
            </strong>
            <small v-if="applyExceedsStock" class="danger">{{ t('invPreviewExceedsStock') }}</small>
          </div>

          <div class="apply-preview-item">
            <span>{{ t('invPreviewWhpUntil') }}</span>
            <strong class="m-cell-num" data-testid="inventory-apply-preview-whp">
              {{ applyPreviewWhpDate ? formatDisplayDate(applyPreviewWhpDate, locale) : t('invNoWhp') }}
            </strong>
          </div>

          <div class="apply-preview-item">
            <span>{{ t('invPreviewEsiUntil') }}</span>
            <strong class="m-cell-num" data-testid="inventory-apply-preview-esi">
              {{ applyPreviewEsiDate ? formatDisplayDate(applyPreviewEsiDate, locale) : t('invNoWhp') }}
            </strong>
          </div>

          <div v-if="applyPreviewEffectiveWhp" class="apply-preview-item is-whp-highlight">
            <span>{{ t('invPreviewEffectiveWhp') }}</span>
            <strong class="m-cell-num is-danger" data-testid="inventory-apply-preview-effective-whp">
              W · {{ formatDisplayDate(applyPreviewEffectiveWhp, locale) }}
            </strong>
          </div>

          <div v-if="showInventoryCosts && applyPreviewEstimatedCost !== null" class="apply-preview-item">
            <span>{{ t('invPreviewEstCost') }}</span>
            <strong class="m-cell-num" data-testid="inventory-apply-preview-cost">
              {{ formatNullableCurrency(applyPreviewEstimatedCost, 2) }}
            </strong>
          </div>
        </div>
      </section>
    </div>
  </MFormDrawer>

  <!-- Applications History Drawer -->
  <MFormDrawer
    :show="modal === 'history' && !!selected"
    :title="t('invHistoryTitle')"
    :subtitle="selected ? [selected.name, selected.batch_no ? `${t('invBatchNo')}: ${selected.batch_no}` : ''].filter(Boolean).join(' · ') : undefined"
    wide
    :busy="historyAction.busy.value"
    :error="historyAction.error.value"
    close-test-id="inventory-history-close-btn"
    @cancel="modal = ''; historyAction.error.value = ''"
  >
    <template v-if="selected" #header-extra>
      <NTag size="small" round :bordered="false">
        {{ t('invCategory_' + selected.category) }}
      </NTag>
    </template>

    <div v-if="selected" class="inv-history-body" data-testid="inventory-history-drawer">
      <div class="inv-history-summary">
        <div>
          <span>{{ t('invRemainingQty') }}</span>
          <strong class="m-cell-num">{{ formatQty(selected.remaining_qty) }} {{ selected.unit }}</strong>
        </div>
        <div>
          <span>{{ t('invExpiryDate') }}</span>
          <strong class="m-cell-num">{{ formatDisplayDate(selected.expiry_date, locale) }}</strong>
        </div>
        <div>
          <span>{{ t('invWhpEsi') }}</span>
          <strong class="m-cell-num">
            {{ selected.meat_whp_days || selected.esi_days ? [t('invWhpDuration', { days: selected.meat_whp_days }), t('invEsiDuration', { days: selected.esi_days })].join(' / ') : t('invNoWhp') }}
          </strong>
        </div>
      </div>

      <strong>{{ t('invRestockHistory') }}</strong>
      <MDataTable
        :columns="restockColumns"
        :data="restocks"
        :row-key="row => row.id"
        :row-props="row => ({ 'data-testid': 'inventory-restock-row-' + row.id })"
        :loading="historyAction.busy.value"
        empty-icon="inventory"
        empty-label="invRestockEmpty"
        size="small"
        :scroll-x="showRestockCosts ? 760 : 530"
      />
      <strong>{{ t('invApplyHistory') }}</strong>
      <MDataTable
        :columns="applicationColumns"
        :data="applications"
        :row-key="row => row.id"
        :row-props="row => ({ 'data-testid': 'inventory-application-row-' + row.id })"
        :loading="historyAction.busy.value"
        empty-icon="inventory"
        empty-label="invHistoryEmpty"
        size="small"
        :scroll-x="showApplicationCosts ? 660 : 540"
      />
    </div>

    <template v-if="selected" #footer>
      <NButton
        v-if="canOperateAssets && selected.is_active"
        type="primary"
        data-testid="inventory-history-apply-btn"
        @click="openApply(selected)"
      >
        {{ t('invApplyAction') }}
      </NButton>
      <NButton data-testid="inventory-history-done-btn" @click="modal = ''">
        {{ t('close') }}
      </NButton>
    </template>
  </MFormDrawer>

  <!-- Delete Inventory Confirm Modal -->
  <MConfirmModal
    :show="modal === 'delete' && !!selected"
    :title="t('invDeleteTitle')"
    :subject="selected?.name"
    :description="selected ? t('invDeleteHint', { name: selected.name }) : ''"
    action="remove"
    danger
    :busy="busy"
    :error="error"
    confirm-test-id="inventory-delete-confirm-btn"
    cancel-test-id="inventory-delete-cancel-btn"
    @cancel="modal = ''; error = ''"
    @confirm="confirmDelete"
  />
</template>

<style scoped>
.inv-tabs {
  margin-bottom: 0;
}
.inv-tabs button {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}
.inv-tab-count {
  display: inline-grid;
  place-items: center;
  min-width: 20px;
  height: 18px;
  padding: 0 6px;
  border-radius: 999px;
  background: var(--bg-subtle);
  color: var(--text-secondary);
  font-size: 11.5px;
  font-weight: 600;
  font-variant-numeric: tabular-nums;
}
.inv-tabs button[aria-pressed='true'] .inv-tab-count {
  background: var(--brand-accent-soft);
  color: var(--accent-text);
}
.inv-search {
  width: min(260px, 100%);
}
.inv-actions-cell {
  display: inline-flex;
  align-items: center;
  justify-content: flex-end;
  gap: 4px;
}
.inv-actions-cell :deep(.row-more) {
  width: 28px;
  height: 28px;
  padding: 0;
  margin-left: 0;
}
:deep(.inv-expiry-cell) {
  align-items: flex-start;
}
.inv-apply-body {
  display: flex;
  flex-direction: column;
  gap: 18px;
}
.apply-preview-card {
  border-radius: var(--radius-card);
  border: 1px solid var(--border-hairline);
  background: var(--nav);
  padding: 14px 16px;
  display: flex;
  flex-direction: column;
  gap: 12px;
}
.apply-preview-card.is-danger {
  border-color: var(--danger-border);
  background: var(--danger-bg);
}
.apply-preview-card h3 {
  margin: 0;
  font-size: 13.5px;
  font-weight: 650;
  color: var(--ink);
}
.apply-preview-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 10px;
}
.apply-preview-item {
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: 9px;
  padding: 9px 11px;
  display: flex;
  flex-direction: column;
  gap: 3px;
}
.apply-preview-item.is-whp-highlight {
  border-color: var(--danger-border);
  background: var(--danger-bg);
}
.apply-preview-item span {
  font-size: 11.5px;
  color: var(--text-muted);
}
.apply-preview-item strong {
  font-size: 15px;
  font-weight: 700;
  color: var(--ink);
}
.apply-preview-item strong.is-danger {
  color: var(--danger);
}
.inv-history-body {
  display: flex;
  flex-direction: column;
  gap: 16px;
}
.inv-history-summary {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 10px;
  padding: 12px 14px;
  border-radius: var(--radius-card);
  background: var(--nav);
  border: 1px solid var(--border-hairline);
}
.inv-history-summary > div {
  display: flex;
  flex-direction: column;
  gap: 2px;
}
.inv-history-summary span {
  font-size: 11.5px;
  color: var(--text-muted);
}
.inv-history-summary strong {
  font-size: 14.5px;
  font-weight: 650;
  color: var(--ink);
}
@media (max-width: 640px) {
  .apply-preview-grid,
  .inv-history-summary {
    grid-template-columns: minmax(0, 1fr);
  }
}
</style>
