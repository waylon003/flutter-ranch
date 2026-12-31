<script setup lang="ts">
import { cloneVNode, computed, h, onMounted, reactive, ref, type VNode } from 'vue'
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
  type DataTableColumns,
  type SelectOption,
} from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { RouterLink, useRoute } from 'vue-router'
import PhotoField from './PhotoField.vue'
import TaskInventoryDrawer, { type InventoryItem } from './TaskInventoryDrawer.vue'
import TaskPresetSelect from './TaskPresetSelect.vue'
import TaskTemplatePicker from './TaskTemplatePicker.vue'
import { applyTaskTemplate, taskCategories, activityLabel, type TaskTargetType as TargetType } from './taskTemplates'
import { createPhotoStore } from './ossPhoto'
import { taskUnits, presetLabel } from './formPresets'
import Choice from '../Choice.vue'
import EmptyState from '../EmptyState.vue'
import {
  MConfirmModal,
  MDataTable,
  MFormDrawer,
  MPageShell,
  MStatusTag,
  inputTestAttrs,
  renderCellStack,
  type PageKpiItem,
} from '../components/ui'
import { ApiError, useSession } from '../session'
import { datePickerFormat, formatDisplayDate } from './date'
import { useRanchToday } from './useRanchToday'
import IconGlyph from './IconGlyph.vue'
import ZoneBadge from './ZoneBadge.vue'
import { indexTaskTargets, isTaskOverdue, resolveTaskZoneId } from './map/zoneTasks'
import { zoneColorMap } from './zoneColors'
import {
  byId,
  pages,
  errorKey,
  useAction,
  useRanch,
  type Device,
  type Enterprise,
  type Flock,
  type ModuleLevel,
  type Zone,
} from './workspace'

type TaskStatus = 'TODO' | 'IN_PROGRESS' | 'DONE' | 'CANCELLED'

interface TaskApplication {
  client_uuid: string
  inventory_id: string | null
  quantity_used: number | null
  target_type: 'FLOCK' | 'ZONE'
  target_id: string | null
  applied_date: string
  notes: string
}

interface CostItem {
  id?: string
  item_name: string
  quantity: number | null
  unit: string
  unit_cost: number | null
  total_cost: number | null
}

interface FarmTask {
  id: string
  ranch_id: string
  client_uuid?: string | null
  enterprise_id: string | null
  task_category: string
  activity_code: string
  title: string
  target_type: TargetType
  target_id: string | null
  assignee_user_id: string | null
  planned_date: string | null
  completed_at?: string | null
  status: TaskStatus
  planned_qty: number | null
  to_zone_id: string | null
  camera_source_ref_id: string | null
  camera_source_ref_key: string | null
  actual_qty: number | null
  qty_unit: string
  weather_sensitive: boolean
  photos: string[]
  notes: string
  version: number
  cost_items: CostItem[]
}

interface Member {
  id: string
  user_id: string | null
  display_name: string
  identifier_hint?: string
  role: string
  status: 'active' | 'invited'
}

interface Asset {
  id: string
  name: string
  zone_id: string | null
  deleted_at?: string | null
}

const { t, locale } = useI18n()
const route = useRoute()
const { api, maintain, effectivePerms, ranch, canReadAssets, canOperateAssets, canAdminAssets } = useRanch()
const localToday = useRanchToday(ranch.time_zone)
const store = createPhotoStore(api, 'tasks', ranch.id)
const editField = ref<InstanceType<typeof PhotoField>>()
const completeField = ref<InstanceType<typeof PhotoField>>()
const savedWithPending = ref(false)
const session = useSession()

const level = (effectivePerms?.task?.level ?? 'none') as ModuleLevel
const scope = effectivePerms?.task?.scope ?? 'all'
const canOperate = ['operate', 'admin'].includes(level)
const canAdmin = level === 'admin'
const canCreate = canAdmin && scope !== 'assigned_only'

const rows = ref<FarmTask[]>([])
const members = ref<Member[]>([])
const zones = ref<Zone[]>([])
const flocks = ref<Flock[]>([])
const assets = ref<Asset[]>([])
const devices = ref<Device[]>([])
const enterprises = ref<Enterprise[]>([])

const busy = ref(false)
const loaded = ref(false)
const loadError = ref('')
const action = useAction(error => {
  if (error instanceof ApiError && error.code === 'INSUFFICIENT_STOCK') return 'insufficientStock'
  if (error instanceof ApiError && error.code === 'TASK_ALREADY_DONE') return 'taskAlreadyDone'
  return errorKey(error)
})
const currentUserId = ref('')

const q = ref('')
const initialStatus = route.query.status
const statusFilter = ref<string>(initialStatus === 'PENDING' || initialStatus === 'OVERDUE' ? initialStatus : '')
const categoryFilter = ref('')
const dateFilter = ref('')
const viewMode = ref<'kanban' | 'table'>('kanban')

const dialog = ref<'edit' | 'detail' | ''>('')
const selected = ref<FarmTask>()
const showCancel = ref(false)
const canUploadPhotos = computed(() => !!selected.value && canAct(selected.value)
  && ['TODO', 'IN_PROGRESS'].includes(selected.value.status))
const targetTypes: TargetType[] = ['ZONE', 'FLOCK', 'FIXED_ASSET', 'DEVICE', 'NONE']

const blank = () => ({
  title: '',
  enterprise_id: null as string | null,
  task_category: 'GENERAL',
  activity_code: '',
  target_type: 'NONE' as TargetType,
  target_id: null as string | null,
  to_zone_id: null as string | null,
  assignee_user_id: null as string | null,
  planned_date: '',
  planned_qty: null as number | null,
  qty_unit: '',
  weather_sensitive: false,
  notes: '',
})
const form = reactive(blank())
const actualQty = ref<number | null>(null)
const costs = ref<CostItem[]>([])
const applications = ref<TaskApplication[]>([])
const quickInventory = ref<{ row?: TaskApplication }>()
const inventory = ref<InventoryItem[]>([])
const inventoryAction = useAction()
const inventoryOptions = computed(() =>
  inventory.value.filter(item => item.is_active).map(item => ({
    id: item.id,
    name: [item.name, item.batch_no, `${item.remaining_qty} ${item.unit}`].filter(Boolean).join(' · '),
  })),
)
const activeFlocks = computed(() => flocks.value.filter(flock => flock.status === 'active'))
const applicationsIncomplete = computed(() =>
  applications.value.some(item =>
    !item.inventory_id || !item.target_id || !item.applied_date || (item.quantity_used ?? 0) <= 0,
  ),
)

function addApplication(inventoryId: string | null = null) {
  const task = selected.value!
  applications.value.push({
    client_uuid: crypto.randomUUID(),
    inventory_id: inventoryId,
    quantity_used: null,
    target_type: task.target_type === 'ZONE' ? 'ZONE' : 'FLOCK',
    target_id: ['FLOCK', 'ZONE'].includes(task.target_type) ? task.target_id : null,
    applied_date: localToday.value,
    notes: '',
  })
}

function loadInventory() {
  return inventoryAction.run(async () => {
    inventory.value = await api<InventoryItem[]>('/inventories')
  })
}

function onInventoryCreated(item: InventoryItem) {
  const row = quickInventory.value?.row
  if (row) row.inventory_id = item.id
  else addApplication(item.id)
  quickInventory.value = undefined
  // 即使刷新失败，也保留已创建的选项，避免用户重复入库。
  inventory.value.push(item)
  void loadInventory()
}

const zoneColors = computed(() => zoneColorMap(zones.value))
const taskTargets = computed(() => indexTaskTargets(flocks.value, assets.value, devices.value))
const selectedZone = computed(() => {
  if (!selected.value) return
  const id = resolveTaskZoneId(selected.value, taskTargets.value)
  return zones.value.find(zone => zone.id === id)
})
const hasFilters = computed(() => !!(q.value.trim() || statusFilter.value || categoryFilter.value || dateFilter.value))

const filtered = computed(() => {
  const status = statusFilter.value
  const overdueBefore = status === 'OVERDUE' ? localToday.value : null
  const term = q.value.trim().toLowerCase()
  return rows.value.filter(item => {
    if (status === 'PENDING' || status === 'OVERDUE') {
      if (item.status !== 'TODO' && item.status !== 'IN_PROGRESS') return false
      if (overdueBefore && !isTaskOverdue(item, overdueBefore)) return false
    } else if (status && item.status !== status) return false
    if (categoryFilter.value && item.task_category !== categoryFilter.value) return false
    if (dateFilter.value && item.planned_date !== dateFilter.value) return false
    if (!term) return true
    return [item.title, item.activity_code, activityLabel(item.activity_code, t), item.notes].some(v => (v ?? '').toLowerCase().includes(term))
  })
})

const targetItems = computed(() => {
  if (form.target_type === 'ZONE') return zones.value
  if (form.target_type === 'FLOCK') return flocks.value
  if (form.target_type === 'FIXED_ASSET') return assets.value.filter(item => !item.deleted_at)
  if (form.target_type === 'DEVICE') return devices.value
  return []
})

const activeMembers = computed(() => members.value.filter(item => item.status === 'active' && item.user_id))
const assigneeOptions = computed(() =>
  activeMembers.value.map(member => ({
    label: member.display_name || member.identifier_hint || t('role_' + member.role),
    value: member.user_id!,
  })),
)
const targetSelectOptions = computed(() => targetItems.value.map(item => ({ label: item.name, value: item.id })))
function renderCountOption({ node, option }: { node: VNode; option: SelectOption }) {
  return cloneVNode(node, { 'data-testid': 'task-count-option-' + String(option.value) })
}

function renderTargetOption({ node, option }: { node: VNode; option: SelectOption }) {
  return cloneVNode(node, { 'data-testid': 'task-target-option-' + String(option.value) })
}

const titleText = computed(() => t(dialog.value === 'detail' ? 'taskDetail' : selected.value ? 'taskEdit' : 'taskCreate'))

const kpis = computed<PageKpiItem[]>(() => [
  {
    key: 'ALL',
    label: t('taskAllTotal'),
    value: rows.value.length,
    tone: 'default',
    active: !statusFilter.value,
    testId: 'task-kpi-all',
  },
  {
    key: 'TODO',
    label: t('taskStatus_TODO'),
    value: rows.value.filter(r => r.status === 'TODO').length,
    tone: 'warning',
    active: statusFilter.value === 'TODO',
    testId: 'task-kpi-todo',
  },
  {
    key: 'IN_PROGRESS',
    label: t('taskStatus_IN_PROGRESS'),
    value: rows.value.filter(r => r.status === 'IN_PROGRESS').length,
    tone: 'info',
    active: statusFilter.value === 'IN_PROGRESS',
    testId: 'task-kpi-in-progress',
  },
  {
    key: 'DONE',
    label: t('taskStatus_DONE'),
    value: rows.value.filter(r => r.status === 'DONE').length,
    tone: 'success',
    active: statusFilter.value === 'DONE',
    testId: 'task-kpi-done',
  },
])

function handleKpiClick(item: PageKpiItem) {
  if (item.key === 'ALL') statusFilter.value = ''
  else statusFilter.value = statusFilter.value === item.key ? '' : item.key
}

function clearFilters() {
  q.value = ''
  statusFilter.value = ''
  categoryFilter.value = ''
  dateFilter.value = ''
}

const kanbanStatuses = computed<TaskStatus[]>(() => {
  const hasCancelled = rows.value.some(r => r.status === 'CANCELLED') || statusFilter.value === 'CANCELLED'
  return hasCancelled ? ['TODO', 'IN_PROGRESS', 'DONE', 'CANCELLED'] : ['TODO', 'IN_PROGRESS', 'DONE']
})

const kanbanColumns = computed(() =>
  kanbanStatuses.value.map(status => ({
    status,
    items: filtered.value.filter(item => item.status === status),
  })),
)

const costSubtotal = computed(() =>
  costs.value.reduce((sum, item) => sum + (Number.isFinite(Number(item.total_cost)) ? Number(item.total_cost) : 0), 0),
)
const costsIncomplete = computed(() =>
  costs.value.some(cost => !cost.item_name.trim() || cost.quantity == null || cost.unit_cost == null || cost.total_cost == null),
)

function targetName(item: FarmTask) {
  const values: Record<TargetType, { id: string; name: string }[]> = {
    ZONE: zones.value,
    FLOCK: flocks.value,
    FIXED_ASSET: assets.value,
    DEVICE: devices.value,
    NONE: [],
  }
  return item.target_type === 'NONE' ? t('taskNoTarget') : byId(values[item.target_type], item.target_id)
}

function memberName(id: string | null) {
  const item = activeMembers.value.find(member => member.user_id === id)
  return item
    ? item.display_name || item.identifier_hint || t('role_' + item.role)
    : id === currentUserId.value
      ? t('taskMe')
      : id
        ? id.slice(0, 8)
        : t('taskUnassigned')
}

function canAct(item: FarmTask) {
  return canOperate && (scope !== 'assigned_only' || item.assignee_user_id === currentUserId.value)
}

function canEditTask(item: FarmTask) {
  return canAdmin && (scope !== 'assigned_only' || item.assignee_user_id === currentUserId.value)
}

function canCancelTask(item: FarmTask) {
  return canEditTask(item) && (item.status === 'TODO' || item.status === 'IN_PROGRESS')
}

async function refresh() {
  busy.value = true
  loadError.value = ''
  try {
    const core = await Promise.allSettled([
      api<FarmTask[]>('/tasks'),
      maintain ? api<Member[]>('/members') : [],
      session.api<{ id: string }>('ranch', '/me'),
    ])
    if (core[1].status === 'fulfilled') members.value = core[1].value
    if (core[2].status === 'fulfilled') currentUserId.value = core[2].value.id
    if (core[0].status === 'rejected') throw core[0].reason
    rows.value = core[0].value
    if (core[1].status === 'rejected' && canAdmin) throw core[1].reason
    ;[zones.value, flocks.value, assets.value, devices.value, enterprises.value] = await Promise.all([
      api<Zone[]>('/zones').catch(() => []),
      api<Flock[]>('/flocks').catch(() => []),
      canReadAssets ? api<Asset[]>('/fixed-assets').catch(() => []) : [],
      api<Device[]>('/devices').catch(() => []),
      api<Enterprise[]>('/enterprises').catch(() => []),
    ])
    if (selected.value) {
      const updated = rows.value.find(item => item.id === selected.value!.id)
      if (updated) selected.value = updated
    } else if (route.query.task_id) {
      const target = rows.value.find(item => item.id === String(route.query.task_id))
      if (target) openDetail(target)
    }
  } catch {
    loadError.value = 'loadError'
  } finally {
    busy.value = false
    loaded.value = true
  }
}

function openEdit(item?: FarmTask) {
  savedWithPending.value = false
  action.error.value = ''
  selected.value = item
  Object.assign(
    form,
    item
      ? {
          title: item.title,
          enterprise_id: item.enterprise_id,
          task_category: item.task_category,
          activity_code: item.activity_code,
          target_type: item.target_type,
          target_id: item.target_id,
          to_zone_id: item.to_zone_id,
          assignee_user_id: item.assignee_user_id,
          planned_date: item.planned_date ?? '',
          planned_qty: item.planned_qty,
          qty_unit: item.qty_unit,
          weather_sensitive: item.weather_sensitive,
          notes: item.notes,
        }
      : blank(),
  )
  dialog.value = 'edit'
}

interface CountSession { id: string; session_id: number; total: number | null; started_at_ms: number }
const countOptions = ref<{ label: string; value: string; total: number; device: string }[]>([])
const countKey = ref<string | null>(null)
const completionNotes = ref('')
const book = computed(() => flocks.value.find(f => f.id === selected.value?.target_id)?.quantity)
const differs = computed(() => !!selected.value?.to_zone_id && book.value != null &&
  actualQty.value != null && actualQty.value !== book.value)
const loadingCounts = ref(false)
const loadingBook = ref(false)
const transferInvalid = computed(() => selected.value?.to_zone_id != null &&
  (loadingBook.value || actualQty.value == null || (differs.value && !completionNotes.value.trim())))
async function refreshBook(task: FarmTask) {
  loadingBook.value = true
  try {
    const current = await api<Flock>('/flocks/' + task.target_id)
    if (selected.value !== task) return
    const index = flocks.value.findIndex(f => f.id === current.id)
    if (index < 0) flocks.value.push(current)
    else flocks.value[index] = current
    if (!countKey.value) actualQty.value = current.quantity
  } catch (e) {
    if (selected.value === task) {
      if (!countKey.value) actualQty.value = null
      action.error.value = errorKey(e)
    }
  } finally {
    if (selected.value === task) loadingBook.value = false
  }
}
async function loadCounts(task: FarmTask) {
  loadingCounts.value = true
  try {
    for (const d of devices.value.filter(d => d.product_type === 'ai_camera' && d.status === 'active')) {
      for await (const batch of pages<CountSession>(api, '/devices/' + d.id + '/camera-sessions')) {
        if (selected.value !== task) return
        for (const s of batch) {
          if (s.total == null) continue
          const time = new Date(s.started_at_ms).toLocaleString(locale.value, { timeZone: ranch.time_zone })
          countOptions.value.push({ value: s.id, device: d.id, total: s.total,
            label: `${d.name} · #${s.session_id} · ${time} · ${s.total} ${t('headUnit')}` })
        }
      }
    }
  } catch (e) {
    if (selected.value === task) action.error.value = errorKey(e)
  } finally {
    if (selected.value === task) loadingCounts.value = false
  }
}

function chooseCount(key: string | null) {
  countKey.value = key
  actualQty.value = countOptions.value.find(s => s.value === key)?.total ?? book.value ?? null
}

function openDetail(item: FarmTask) {
  action.error.value = ''
  selected.value = item
  loadingBook.value = false
  loadingCounts.value = false
  countOptions.value = []
  completionNotes.value = ''
  countKey.value = item.camera_source_ref_key
  actualQty.value = item.actual_qty
  if (item.to_zone_id && canAct(item) && ['TODO', 'IN_PROGRESS'].includes(item.status)) {
    if (!item.camera_source_ref_id) actualQty.value = book.value ?? null
    if (canReadAssets) void refreshBook(selected.value)
    if (effectivePerms?.iot.level !== 'none') void loadCounts(selected.value)
  }
  costs.value = item.cost_items.map(cost => ({ ...cost }))
  applications.value = []
  if (canOperateAssets && canAct(item) && ['TODO', 'IN_PROGRESS'].includes(item.status)) {
    void loadInventory()
  }
  dialog.value = 'detail'
}

function changeTargetType() {
  form.target_id = null
  form.to_zone_id = null
}

const showDestination = computed(() => form.target_type === 'FLOCK' &&
  (form.activity_code === 'ROTATIONAL_MOVE' || !!selected.value?.to_zone_id))
const saveDisabled = computed(() => !form.title.trim() || form.title.length > 120 || form.qty_unit.length > 16 || (form.target_type !== 'NONE' && !form.target_id))

function save() {
  if (saveDisabled.value) return
  void action.run(async () => {
    const body: Record<string, unknown> = {
      ...form,
      title: form.title.trim(),
      activity_code: form.activity_code.trim(),
      qty_unit: form.qty_unit.trim(),
    }
    if (!showDestination.value) body.to_zone_id = null
    for (const key of ['enterprise_id', 'target_id', 'to_zone_id', 'assignee_user_id', 'planned_date', 'planned_qty']) {
      if (body[key] !== null && body[key] !== '') continue
      if (selected.value) body[key] = null
      else delete body[key]
    }
    const task = selected.value
      ? await api<FarmTask>('/tasks/' + selected.value.id, 'PATCH', { ...body, version: selected.value.version })
      : await api<FarmTask>('/tasks', 'POST', { ...body, client_uuid: crypto.randomUUID() })
    selected.value = task
    try {
      await editField.value?.upload(task.id, key => {
        if (!selected.value!.photos.includes(key)) selected.value!.photos.push(key)
      })
    } catch (error) {
      // 照片确认会递增任务版本号，重新读取以便重试时使用最新版本。
      savedWithPending.value = true
      await refresh()
      throw error
    }
    dialog.value = ''
    await refresh()
  })
}

function addCost() {
  costs.value.push({ item_name: '', quantity: 1, unit: '', unit_cost: 0, total_cost: 0 })
}

function updateCost(cost: CostItem, key: 'quantity' | 'unit_cost', value: number | null) {
  cost[key] = value
  // 数量和单价均以万分之一存储，用整数相乘后四舍五入到分。
  const quantity = BigInt(Math.round((cost.quantity ?? 0) * 10000))
  const unitCost = BigInt(Math.round((cost.unit_cost ?? 0) * 10000))
  cost.total_cost = Number((quantity * unitCost + 500000n) / 1000000n) / 100
}

function complete() {
  if (!selected.value || transferInvalid.value) return
  void action.run(async () => {
    const cost_items = costs.value.map(({ item_name, quantity, unit, unit_cost, total_cost }) => ({
      item_name: item_name.trim(),
      quantity,
      unit,
      unit_cost,
      total_cost,
    }))
    await completeField.value?.upload(selected.value!.id, key => {
      const task = selected.value!
      if (!task.photos.includes(key)) task.photos.push(key)
    })
    const count = countOptions.value.find(s => s.value === countKey.value)
    if (selected.value!.to_zone_id && count && count.value !== selected.value!.camera_source_ref_key) {
      selected.value = await api<FarmTask>('/tasks/' + selected.value!.id + '/apply-camera-count', 'POST', {
        source_ref_id: count.device, source_ref_key: count.value,
      })
    }
    const completed = await api<FarmTask>('/tasks/' + selected.value!.id + '/complete', 'POST', {
      notes: completionNotes.value.trim() || undefined,
      actual_qty: actualQty.value ?? undefined,
      cost_items,
      inventory_applications: applications.value.length ? applications.value : undefined,
    })
    selected.value = completed
    actualQty.value = completed.actual_qty
    costs.value = completed.cost_items
    await refresh()
  })
}

function cancelTask() {
  const item = selected.value
  if (!item || !canCancelTask(item)) return
  void action.run(async () => {
    selected.value = await api<FarmTask>('/tasks/' + item.id + '/cancel', 'POST', {})
    showCancel.value = false
    dialog.value = ''
    await refresh()
  })
}

function startTask(item: FarmTask) {
  void action.run(async () => {
    await api('/tasks/sync-batch', 'POST', { items: [{ id: item.id, status: 'IN_PROGRESS' }] })
    await refresh()
  })
}

const tableColumns = computed<DataTableColumns<FarmTask>>(() => [
  {
    key: 'title',
    title: t('taskTitle'),
    minWidth: 220,
    render: item =>
      renderCellStack(
        item.title,
        [t('taskCategory_' + item.task_category), activityLabel(item.activity_code, t)].filter(Boolean).join(' · '),
        {
          onClick: () => openDetail(item),
          badge: item.weather_sensitive
            ? h(NTag, { size: 'tiny', round: true, bordered: false, type: 'warning' }, { default: () => t('taskWeatherSensitive') })
            : undefined,
        },
      ),
  },
  {
    key: 'planned_date',
    title: t('plannedDate'),
    width: 118,
    render: item => h('span', { class: 'm-cell-num' }, formatDisplayDate(item.planned_date, locale.value)),
  },
  {
    key: 'target',
    title: t('taskTarget'),
    minWidth: 160,
    render: item =>
      h('div', { class: 'm-cell-stack' }, [
        h('span', { class: 'zone-label-inline' }, [
          item.target_type === 'ZONE' && item.target_id
            ? h('span', { class: 'zone-dot', style: { background: zoneColors.value[item.target_id] ?? '#F39A50' } })
            : null,
          h('span', targetName(item)),
        ]),
        item.enterprise_id
          ? h('span', { class: 'm-cell-secondary' }, byId(enterprises.value, item.enterprise_id))
          : null,
      ]),
  },
  {
    key: 'assignee',
    title: t('taskAssignee'),
    minWidth: 136,
    render: item => h('span', memberName(item.assignee_user_id)),
  },
  {
    key: 'status',
    title: t('taskStatus'),
    width: 112,
    render: item => h(MStatusTag, { status: item.status, domain: 'task', dot: true }),
  },
  {
    key: 'actions',
    title: t('actions'),
    align: 'right',
    width: 210,
    render: item =>
      h('div', { class: 'task-row-actions' }, [
        h(
          'button',
          {
            type: 'button',
            class: 'text-btn',
            'data-testid': 'task-detail-' + item.id,
            onClick: () => openDetail(item),
          },
          t('taskDetail'),
        ),
        canEditTask(item)
          ? h(
              'button',
              {
                type: 'button',
                class: 'text-btn',
                'data-testid': 'task-edit-' + item.id,
                onClick: () => openEdit(item),
              },
              t('edit'),
            )
          : null,
        canAct(item) && item.status === 'TODO'
          ? h(
              'button',
              {
                type: 'button',
                class: 'text-btn',
                'data-testid': 'task-start-' + item.id,
                disabled: action.busy.value,
                onClick: () => startTask(item),
              },
              t('taskStart'),
            )
          : null,
      ]),
  },
])

onMounted(refresh)
</script>

<template>
  <MPageShell
    :subtitle="scope === 'assigned_only' ? t('taskScopeHint') : undefined"
    :busy="busy || action.busy.value"
    :error="loadError || (!dialog ? action.error.value : '')"
    :kpis="kpis"
    :frameless="viewMode === 'kanban'"
    refresh-test-id="task-refresh-btn"
    @refresh="refresh"
    @kpi-click="handleKpiClick"
  >
    <template #actions>
      <NButton
        v-if="canCreate"
        type="primary"
        data-testid="task-create-btn"
        :disabled="!loaded || busy || action.busy.value"
        @click="openEdit()"
      >
        <template #icon><IconGlyph name="plus" /></template>
        {{ t('taskCreate') }}
      </NButton>
    </template>

    <template #filters>
      <NInput
        v-model:value="q"
        clearable
        class="task-search"
        :placeholder="t('taskSearchPlaceholder')"
        :input-props="inputTestAttrs('task-search-input', { type: 'search', 'aria-label': t('taskTitle') })"
      />
      <Choice
        v-model="statusFilter"
        data-testid="task-status-filter"
        :items="['PENDING', 'OVERDUE', 'TODO', 'IN_PROGRESS', 'DONE', 'CANCELLED']"
        prefix="taskStatus_"
        empty="allStatus"
        :aria-label="t('taskStatus')"
      />
      <Choice
        v-model="categoryFilter"
        data-testid="task-category-filter"
        :items="taskCategories"
        prefix="taskCategory_"
        empty="taskAllCategories"
        :aria-label="t('taskCategory')"
      />
      <NDatePicker
        :key="'task-filter-date-' + locale"
        :formatted-value="dateFilter || null"
        type="date"
        value-format="yyyy-MM-dd"
        :format="datePickerFormat(locale)"
        clearable
        class="task-date-filter"
        :placeholder="t('plannedDate')"
        data-testid="task-date-filter"
        @update:formatted-value="v => { dateFilter = v ?? '' }"
      />
    </template>

    <template #toolbar-end>
      <NButton
        v-if="hasFilters"
        size="small"
        quaternary
        data-testid="task-clear-filters-btn"
        @click="clearFilters"
      >
        {{ t('clearFilters') }}
      </NButton>
      <div class="view-toggle" role="group" :aria-label="t('viewKanban')">
        <button
          type="button"
          class="view-toggle__btn"
          :class="{ 'is-active': viewMode === 'kanban' }"
          :aria-pressed="viewMode === 'kanban'"
          data-testid="task-view-kanban-btn"
          @click="viewMode = 'kanban'"
        >
          {{ t('viewKanban') }}
        </button>
        <button
          type="button"
          class="view-toggle__btn"
          :class="{ 'is-active': viewMode === 'table' }"
          :aria-pressed="viewMode === 'table'"
          data-testid="task-view-table-btn"
          @click="viewMode = 'table'"
        >
          {{ t('viewList') }}
        </button>
      </div>
    </template>

    <!-- Kanban Board View (Default per Section 3.2) -->
    <template v-if="viewMode === 'kanban'">
      <div v-if="busy && !rows.length" class="kanban-grid" :style="{ '--kanban-cols': kanbanColumns.length }">
        <div v-for="col in kanbanColumns" :key="col.status" class="kanban-col">
          <div class="kanban-col__head">
            <NSkeleton height="18px" width="55%" :sharp="false" />
          </div>
          <NSkeleton height="92px" :repeat="2" :sharp="false" />
        </div>
      </div>

      <div
        v-else-if="filtered.length"
        class="kanban-grid"
        :style="{ '--kanban-cols': kanbanColumns.length }"
      >
        <section
          v-for="col in kanbanColumns"
          :key="col.status"
          class="kanban-col"
          :data-testid="'task-kanban-col-' + col.status"
        >
          <header class="kanban-col__head">
            <div class="kanban-col__title">
              <span class="kanban-dot" :class="'is-' + col.status.toLowerCase()" />
              <h2>{{ t('taskStatus_' + col.status) }}</h2>
            </div>
            <span class="kanban-col__count">{{ col.items.length }}</span>
          </header>

          <div v-if="col.items.length" class="kanban-cards">
            <article
              v-for="item in col.items"
              :key="item.id"
              class="kanban-card"
              data-testid="task-row"
            >
              <!-- Line 1: Title + Weather icon + Status badge -->
              <div class="kanban-card__line1">
                <button type="button" class="m-cell-link kanban-card__title" :data-testid="'task-title-' + item.id" @click="openDetail(item)">
                  {{ item.title }}
                </button>
                <div class="kanban-card__badges">
                  <span
                    v-if="item.weather_sensitive"
                    class="weather-pill"
                    :title="t('taskWeatherSensitive')"
                    :aria-label="t('taskWeatherSensitive')"
                  >
                    <svg viewBox="0 0 16 16" width="13" height="13" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                      <path d="M4.5 11.5h7a2.5 2.5 0 0 0 .4-4.96A3.8 3.8 0 0 0 4.6 5.4a2.7 2.7 0 0 0-.1 6.1Z" />
                    </svg>
                  </span>
                  <MStatusTag :status="item.status" domain="task" size="tiny" />
                </div>
              </div>

              <!-- Line 2: Target · Assignee · Planned Date -->
              <div class="kanban-card__line2">
                <span class="zone-label-inline">
                  <span
                    v-if="item.target_type === 'ZONE' && item.target_id"
                    class="zone-dot"
                    :style="{ background: zoneColors[item.target_id] ?? '#F39A50' }"
                  />
                  <span>{{ targetName(item) }}</span>
                </span>
                <span>· {{ memberName(item.assignee_user_id) }}</span>
                <span v-if="item.planned_date" class="m-cell-num">· {{ formatDisplayDate(item.planned_date, locale) }}</span>
              </div>

              <!-- Line 3: Compact Actions & 1-Click Progression -->
              <div class="kanban-card__line3">
                <button
                  type="button"
                  class="text-btn"
                  :data-testid="'task-detail-' + item.id"
                  @click="openDetail(item)"
                >
                  {{ t('taskDetail') }}
                </button>
                <div class="kanban-card__actions-right">
                  <button
                    v-if="canEditTask(item)"
                    type="button"
                    class="text-btn"
                    :data-testid="'task-edit-' + item.id"
                    @click="openEdit(item)"
                  >
                    {{ t('edit') }}
                  </button>
                  <button
                    v-if="canAct(item) && item.status === 'TODO'"
                    type="button"
                    class="kanban-advance-btn"
                    :data-testid="'task-start-' + item.id"
                    :disabled="action.busy.value"
                    @click="startTask(item)"
                  >
                    {{ t('taskStart') }}
                  </button>
                  <button
                    v-else-if="canAct(item) && item.status === 'IN_PROGRESS'"
                    type="button"
                    class="kanban-advance-btn"
                    :data-testid="'task-complete-' + item.id"
                    :disabled="action.busy.value"
                    @click="openDetail(item)"
                  >
                    {{ t('taskQuickComplete') }}
                  </button>
                </div>
              </div>
            </article>
          </div>
          <p v-else class="kanban-empty">{{ t('taskColumnEmpty') }}</p>
        </section>
      </div>

      <section v-else class="m-surface-card">
        <EmptyState :busy="busy" :filtered="hasFilters" @clear="clearFilters">
          <NButton v-if="canCreate" size="small" type="primary" data-testid="task-empty-create-btn" @click="openEdit()">{{ t('taskCreate') }}</NButton>
        </EmptyState>
      </section>
    </template>

    <!-- Compact List View -->
    <template v-else>
      <MDataTable
        :columns="tableColumns"
        :data="filtered"
        :row-key="row => row.id"
        :row-props="() => ({ 'data-testid': 'task-row' })"
        :loading="busy"
        :filtered="hasFilters"
        :scroll-x="860"
        @clear="clearFilters"
      >
        <template #empty-action>
          <NButton v-if="canCreate" size="small" type="primary" data-testid="task-empty-create-btn" @click="openEdit()">{{ t('taskCreate') }}</NButton>
        </template>
      </MDataTable>
    </template>
  </MPageShell>

  <!-- Create / Edit Task Drawer -->
  <MFormDrawer
    :show="dialog === 'edit'"
    :title="titleText"
    wide
    :busy="action.busy.value"
    :error="action.error.value"
    action="save"
    submit-test-id="task-dialog-save-btn"
    :disabled="saveDisabled"
    @cancel="dialog = ''"
    @submit="save"
  >
    <NForm label-placement="top" :show-feedback="false" class="m-form-grid" @submit.prevent="save">
      <TaskTemplatePicker v-if="canAdmin" :draft="form" @apply="applyTaskTemplate(form, $event, t, 'tasks')" />
      <p v-if="form.title.length > 120" role="alert" class="alert span-all">{{ t('taskTemplateLongTitle') }}</p>
      <NFormItem :label="t('taskTitle')" class="span-all" required>
        <NInput
          v-model:value="form.title"
          clearable
          :maxlength="120"
          :input-props="inputTestAttrs('task-title-input', { required: true, 'aria-label': t('taskTitle') })"
        />
      </NFormItem>
      <NFormItem :label="t('enterprise')" data-testid="task-enterprise-field">
        <Choice
          v-model="form.enterprise_id"
          data-testid="task-enterprise-select"
          :items="enterprises.filter(item => item.is_active)"
          empty="unassigned"
          nullable
        />
      </NFormItem>
      <NFormItem :label="t('taskCategory')">
        <Choice
          v-model="form.task_category"
          data-testid="task-category-select"
          :items="taskCategories"
          prefix="taskCategory_"
        />
      </NFormItem>
      <NFormItem :label="t('taskActivityCode')">
        <TaskPresetSelect v-model="form.activity_code" field="activity" test-id="task-activity-code" />
      </NFormItem>
      <NFormItem :label="t('taskTargetType')">
        <Choice
          v-model="form.target_type"
          data-testid="task-target-type-select"
          :items="targetTypes"
          prefix="taskTargetType_"
          @change="changeTargetType"
        />
      </NFormItem>
      <NFormItem v-if="form.target_type !== 'NONE'" :label="t('taskTarget')" required>
        <NSelect
          v-model:value="form.target_id"
          filterable
          clearable
          :options="targetSelectOptions"
          :render-option="renderTargetOption"
          :placeholder="t('taskSelectTarget')"
          data-testid="task-target-select"
        />
      </NFormItem>
      <NFormItem v-if="showDestination"
        :label="t('mapTransferTargetZone')">
        <Choice v-model="form.to_zone_id" :items="zones" nullable empty="unassigned" data-testid="task-to-zone-select" />
      </NFormItem>
      <NFormItem :label="t('taskAssignee')">
        <NSelect
          v-model:value="form.assignee_user_id"
          filterable
          clearable
          :options="assigneeOptions"
          :placeholder="t('taskUnassigned')"
          data-testid="task-assignee-select"
        />
      </NFormItem>
      <NFormItem :label="t('plannedDate')">
        <NDatePicker
          :key="'task-planned-date-' + locale"
          :formatted-value="form.planned_date || null"
          type="date"
          value-format="yyyy-MM-dd"
          :format="datePickerFormat(locale)"
          clearable
          data-testid="task-planned-date-input"
          @update:formatted-value="v => { form.planned_date = v ?? '' }"
        />
      </NFormItem>
      <NFormItem :label="t('plannedQuantity')">
        <NInputNumber
          v-model:value="form.planned_qty"
          :show-button="false"
          :min="0"
          :step="0.01"
          :input-props="inputTestAttrs('task-planned-qty-input', { 'aria-label': t('plannedQuantity') })"
        />
      </NFormItem>
      <NFormItem :label="t('quantityUnit')">
        <TaskPresetSelect v-model="form.qty_unit" field="unit" test-id="task-qty-unit" />
      </NFormItem>
      <NFormItem :label="t('notes')" class="span-all">
        <NInput
          v-model:value="form.notes"
          type="textarea"
          :rows="3"
          :input-props="inputTestAttrs('task-notes-input', { 'aria-label': t('notes') })"
        />
      </NFormItem>
      <NFormItem v-if="!selected || canCancelTask(selected)" class="span-all" :label="t('taskPhotos')">
        <PhotoField ref="editField" prefix="task-edit-photo" :store="store" :owner="selected?.id"
          :photos="selected?.photos" :busy="action.busy.value" :label="t('taskPhotos')" />
      </NFormItem>
      <p v-if="savedWithPending" class="span-all" role="status">{{ t('taskPhotoRetry') }}</p>
      <div class="span-all check-card">
        <NCheckbox v-model:checked="form.weather_sensitive" data-testid="task-weather-sensitive-checkbox">
          {{ t('taskWeatherSensitive') }}
        </NCheckbox>
      </div>
    </NForm>
  </MFormDrawer>

  <!-- Task Detail & Completion Costs Drawer -->
  <MFormDrawer
    :show="dialog === 'detail' && !!selected"
    :title="titleText"
    :subtitle="selected?.title"
    wide
    :close-on-esc="!showCancel && !quickInventory"
    :busy="action.busy.value"
    :error="showCancel ? '' : action.error.value"
    @cancel="dialog = ''"
  >
    <template v-if="selected" #header-extra>
      <MStatusTag :status="selected.status" domain="task" dot />
    </template>

    <div v-if="selected" class="task-detail-body">
      <div class="detail-kv-grid">
        <div><span>{{ t('taskCategory') }}</span><b>{{ t('taskCategory_' + selected.task_category) }}</b></div>
        <div v-if="selected.activity_code" data-testid="task-detail-activity"><span>{{ t('taskActivityCode') }}</span><b>{{ activityLabel(selected.activity_code, t) }}</b></div>
        <div><span>{{ t('plannedDate') }}</span><b class="m-cell-num">{{ formatDisplayDate(selected.planned_date, locale) }}</b></div>
        <div>
          <span>{{ t('taskTarget') }}</span>
          <b v-if="selected.target_type !== 'ZONE' || !selectedZone">{{ targetName(selected) }}</b>
          <div v-if="selectedZone" class="task-map-links">
            <ZoneBadge :zone-id="selectedZone.id" :label="selectedZone.name" :color="zoneColors[selectedZone.id]" tab="activity" />
            <RouterLink
              class="accent inline-link"
              data-testid="task-locate-3d"
              :to="{ path: '/ranch/zones', query: { zone_id: selectedZone.id, view: '3d', tab: 'activity' } }"
            >
              {{ t('taskLocate3d') }} <IconGlyph name="arrowUpRight" :size="14" />
            </RouterLink>
          </div>
        </div>
        <div><span>{{ t('taskAssignee') }}</span><b>{{ memberName(selected.assignee_user_id) }}</b></div>
        <div v-if="selected.enterprise_id"><span>{{ t('enterprise') }}</span><b>{{ byId(enterprises, selected.enterprise_id) }}</b></div>
        <div v-if="selected.planned_qty != null">
          <span>{{ t('plannedQuantity') }}</span>
          <b class="m-cell-num">{{ selected.planned_qty }} {{ presetLabel(selected.qty_unit, locale, taskUnits) }}</b>
        </div>
      </div>

      <section v-if="selected.notes?.trim()" class="task-notes" data-testid="task-detail-notes">
        <h3>{{ t('notes') }}</h3>
        <p>{{ selected.notes }}</p>
      </section>
      <section v-if="selected.photos?.length || canUploadPhotos" class="task-photos" data-testid="task-detail-photos">
        <h3>{{ t('taskPhotos') }}</h3>
        <PhotoField ref="completeField" prefix="task-complete-photo" :store="store" :owner="selected.id"
          :photos="selected.photos" :readonly="!canUploadPhotos" :busy="action.busy.value" :label="t('taskPhotos')" />
      </section>
      <p v-if="selected.status === 'DONE'" class="task-notice is-done">{{ t('taskAlreadyDone') }}</p>
      <p v-else-if="selected.status === 'CANCELLED'" class="alert">{{ t('taskCancelled') }}</p>

      <NForm v-if="selected.status !== 'CANCELLED'" label-placement="top" :show-feedback="false" class="task-detail-form">
        <section v-if="selected.to_zone_id" class="span-all transfer-count" data-testid="task-transfer">
          <strong>{{ t('mapTransferTargetZone') }} · {{ byId(zones, selected.to_zone_id) }}</strong>
          <template v-if="selected.status !== 'DONE' && canAct(selected)">
            <NSelect v-if="countOptions.length || loadingCounts || countKey" :value="countKey"
              :clearable="!selected.camera_source_ref_key" :loading="loadingCounts" :options="countOptions" filterable
              :render-option="renderCountOption"
              :placeholder="t('mapCountSession')" data-testid="task-count-select" @update:value="chooseCount" />
            <div v-if="differs" class="count-alert" data-testid="task-count-difference">
              {{ t('mapCountDelta', { book, actual: actualQty, delta: actualQty! - book! }) }}
            </div>
            <label class="transfer-note">{{ t(differs ? 'mapCountReason' : 'notes') }}</label>
            <NInput v-model:value="completionNotes" :placeholder="t(differs ? 'mapCountReason' : 'mapTransferNotesPlaceholder')"
              :input-props="inputTestAttrs('task-transfer-notes', { 'aria-label': t('notes') })" />
          </template>
        </section>
        <NFormItem :label="`${t('actualQuantity')}${selected.qty_unit ? ` (${presetLabel(selected.qty_unit, locale, taskUnits)})` : ''}`">
          <NInputNumber
            v-model:value="actualQty"
            :show-button="false"
            :min="0"
            :step="selected.to_zone_id ? 1 : 0.01"
            :precision="selected.to_zone_id ? 0 : undefined"
            :disabled="loadingBook || !!(selected.to_zone_id && countKey) || selected.status === 'DONE' || !canAct(selected)"
            :input-props="inputTestAttrs('task-actual-qty-input', { 'aria-label': t('actualQuantity') })"
          />
        </NFormItem>

        <section
          v-if="canOperateAssets && selected.status !== 'DONE' && canAct(selected)"
          class="cost-section task-inventory"
          data-testid="task-inventory-section"
        >
          <div class="cost-section__head">
            <h3>{{ t('taskInventory') }}</h3>
            <NButton
              v-if="canAdminAssets && !applications.length"
              size="small" type="primary" secondary
              data-testid="task-quick-inventory-btn"
              :disabled="inventoryAction.busy.value || action.busy.value"
              @click="quickInventory = {}"
            >
              + {{ t('taskQuickInventory') }}
            </NButton>
            <NButton
              size="small"
              data-testid="task-add-inventory-btn"
              :loading="inventoryAction.busy.value"
              :disabled="!inventoryOptions.length || !!inventoryAction.error.value"
              @click="addApplication()"
            >
              + {{ t('taskAddInventory') }}
            </NButton>
          </div>
          <div v-if="inventoryAction.error.value" class="alert" role="alert">
            {{ t(inventoryAction.error.value) }}
            <NButton text data-testid="task-inventory-retry-btn" @click="loadInventory">{{ t('refresh') }}</NButton>
          </div>
          <small v-else-if="!inventoryAction.busy.value" class="muted">
            {{ t(inventoryOptions.length ? 'taskInventoryHint' : 'taskNoInventory') }}
          </small>
          <div
            v-for="(item, index) in applications" :key="item.client_uuid"
            class="cost-card" :data-testid="'task-inventory-row-' + index"
          >
            <div class="m-form-grid">
              <NFormItem :label="t('invNameLabel')" class="span-all" required>
                <div class="inventory-picker">
                  <Choice
                    v-model="item.inventory_id"
                    :items="inventoryOptions"
                    :data-testid="'task-inventory-select-' + index"
                  />
                  <NButton
                    v-if="canAdminAssets"
                    secondary type="primary" size="small"
                    :data-testid="'task-quick-inventory-btn-' + index"
                    :disabled="inventoryAction.busy.value || action.busy.value"
                    @click="quickInventory = { row: item }"
                  >
                    + {{ t('taskQuickInventory') }}
                  </NButton>
                </div>
              </NFormItem>
              <NFormItem :label="t('invQuantityUsed')" required>
                <NInputNumber
                  v-model:value="item.quantity_used"
                  :min="0.0001" :precision="4" :show-button="false"
                  :input-props="inputTestAttrs('task-inventory-qty-' + index, { required: true })"
                />
              </NFormItem>
              <NFormItem :label="t('invAppliedDate')" required>
                <NDatePicker
                  v-model:formatted-value="item.applied_date"
                  type="date" value-format="yyyy-MM-dd" :format="datePickerFormat(locale)"
                  :data-testid="'task-inventory-date-' + index"
                />
              </NFormItem>
              <NFormItem :label="t('invTargetType')" required>
                <Choice
                  v-model="item.target_type"
                  :items="['FLOCK', 'ZONE']"
                  prefix="invTargetType_"
                  :data-testid="'task-inventory-target-type-' + index"
                  @change="item.target_id = null"
                />
              </NFormItem>
              <NFormItem :label="t('invTarget')" required>
                <Choice
                  v-model="item.target_id"
                  :items="item.target_type === 'ZONE' ? zones : activeFlocks"
                  :data-testid="'task-inventory-target-' + index"
                />
              </NFormItem>
              <NFormItem :label="t('notes')" class="span-all">
                <NInput v-model:value="item.notes" :maxlength="255"
                  :input-props="inputTestAttrs('task-inventory-notes-' + index)" />
              </NFormItem>
            </div>
            <div class="cost-card__foot">
              <NButton text type="error" size="small" :data-testid="'task-inventory-remove-' + index"
                @click="applications.splice(index, 1)">
                {{ t('remove') }}
              </NButton>
            </div>
          </div>
        </section>

        <section class="cost-section">
          <div class="cost-section__head">
            <h3>{{ t('taskCostItems') }}</h3>
            <NButton
              v-if="selected.status !== 'DONE' && canAct(selected)"
              size="small"
              data-testid="task-add-cost-btn"
              @click="addCost"
            >
              + {{ t('taskAddCost') }}
            </NButton>
          </div>

          <div v-if="costs.length" class="cost-list">
            <div v-for="(cost, index) in costs" :key="cost.id || index" class="cost-card" data-testid="task-cost-row">
              <div class="m-form-grid">
                <NFormItem :label="t('taskItemName')" class="span-all">
                  <NInput
                    v-model:value="cost.item_name"
                    clearable
                    :disabled="selected.status === 'DONE' || !canAct(selected)"
                    :input-props="inputTestAttrs('task-cost-name-' + index, { 'aria-label': t('taskItemName') })"
                  />
                </NFormItem>
                <NFormItem :label="t('quantity')">
                  <NInputNumber
                    :value="cost.quantity"
                    :max="99999999.9999"
                    @update:value="value => updateCost(cost, 'quantity', value)"
                    :show-button="false"
                    :min="0"
                    :step="0.0001"
                    :disabled="selected.status === 'DONE' || !canAct(selected)"
                    :input-props="inputTestAttrs('task-cost-qty-' + index, { 'aria-label': t('quantity') })"
                  />
                </NFormItem>
                <NFormItem :label="t('quantityUnit')">
                  <NInput
                    v-model:value="cost.unit"
                    clearable
                    :maxlength="16"
                    :disabled="selected.status === 'DONE' || !canAct(selected)"
                    :input-props="inputTestAttrs('task-cost-unit-' + index, { 'aria-label': t('quantityUnit') })"
                  />
                </NFormItem>
                <NFormItem :label="t('taskUnitCost')">
                  <NInputNumber
                    :value="cost.unit_cost"
                    :max="99999999.9999"
                    @update:value="value => updateCost(cost, 'unit_cost', value)"
                    :show-button="false"
                    :min="0"
                    :step="0.0001"
                    :disabled="selected.status === 'DONE' || !canAct(selected)"
                    :input-props="inputTestAttrs('task-cost-unit-cost-' + index, { 'aria-label': t('taskUnitCost') })"
                  />
                </NFormItem>
                <NFormItem :label="t('taskTotalCost')">
                  <NInputNumber
                    v-model:value="cost.total_cost"
                    :show-button="false"
                    :min="0"
                    :step="0.01"
                    :disabled="selected.status === 'DONE' || !canAct(selected)"
                    :input-props="inputTestAttrs('task-cost-total-' + index, { 'aria-label': t('taskTotalCost') })"
                  />
                </NFormItem>
              </div>
              <div v-if="selected.status !== 'DONE' && canAct(selected)" class="cost-card__foot">
                <NButton
                  text
                  type="error"
                  size="small"
                  :data-testid="'task-cost-remove-' + index"
                  @click="costs.splice(index, 1)"
                >
                  {{ t('remove') }}
                </NButton>
              </div>
            </div>

            <div class="cost-subtotal">
              <span>{{ t('taskTotalCost') }}</span>
              <strong>{{ costSubtotal.toLocaleString(locale, { style: 'currency', currency: 'AUD' }) }}</strong>
            </div>
          </div>

          <p v-else class="muted">{{ t('taskNoCosts') }}</p>
        </section>
      </NForm>
    </div>

    <template v-if="selected" #footer>
      <div class="task-detail-actions">
        <NButton
          v-if="canCancelTask(selected)"
          type="error"
          text
          class="task-cancel"
          data-testid="task-cancel-btn"
          :disabled="action.busy.value"
          @click="action.error.value = ''; showCancel = true"
        >
          {{ t('taskCancel') }}
        </NButton>
        <NButton data-testid="task-detail-close-btn" :disabled="action.busy.value" @click="dialog = ''">
          {{ t('close') }}
        </NButton>
        <NButton
          v-if="selected.status === 'TODO' && canAct(selected)"
          :loading="action.busy.value"
          data-testid="task-detail-start-btn"
          @click="startTask(selected)"
        >
          {{ t('taskStart') }}
        </NButton>
        <NButton
          v-if="selected.status !== 'DONE' && selected.status !== 'CANCELLED' && canAct(selected)"
          type="primary"
          :loading="action.busy.value"
          data-testid="task-complete-btn"
          :disabled="costsIncomplete || applicationsIncomplete || transferInvalid"
          @click="complete"
        >
          {{ t('taskComplete') }}
        </NButton>
      </div>
    </template>
  </MFormDrawer>

  <TaskInventoryDrawer
    v-if="quickInventory && canAdminAssets"
    @cancel="quickInventory = undefined"
    @created="onInventoryCreated"
  />

  <MConfirmModal
    v-model:show="showCancel"
    :title="t('taskCancel')"
    :subject="selected?.title"
    :description="t('taskCancelConfirm')"
    action="taskCancel"
    danger
    :busy="action.busy.value"
    :error="action.error.value"
    confirm-test-id="task-cancel-confirm-btn"
    cancel-test-id="task-cancel-dismiss-btn"
    @confirm="cancelTask"
  />
</template>

<style scoped>
.transfer-count { display: grid; gap: 10px; min-width: 0; margin-bottom: 16px; }
.transfer-note { font-size: 13px; color: var(--text-secondary); }
.count-alert { background: var(--warning-bg); color: var(--warning); border-radius: 8px; padding: 8px 12px; }
.task-search {
  width: min(250px, 100%);
}
.task-date-filter {
  width: 162px;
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
}
.view-toggle__btn.is-active {
  background: var(--bg-surface);
  color: var(--ink);
  box-shadow: var(--shadow-control);
}

.kanban-grid {
  display: grid;
  grid-template-columns: repeat(var(--kanban-cols, 3), minmax(0, 1fr));
  gap: 14px;
  align-items: start;
}
.kanban-col {
  display: grid;
  gap: 10px;
  padding: 14px;
  border-radius: var(--radius-card);
  background: var(--nav);
  border: 1px solid var(--border-hairline);
  min-width: 0;
}
.kanban-col__head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 2px 4px 6px;
}
.kanban-col__title {
  display: inline-flex;
  align-items: center;
  gap: 8px;
}
.kanban-col__title h2 {
  margin: 0;
  font-size: 14.5px;
  font-weight: 650;
  color: var(--ink);
}
.kanban-dot {
  width: 8px;
  height: 8px;
  border-radius: 50%;
  background: var(--border-strong);
}
.kanban-dot.is-todo { background: var(--warning); }
.kanban-dot.is-in_progress { background: var(--info); }
.kanban-dot.is-done { background: var(--success); }
.kanban-dot.is-cancelled { background: var(--text-muted); }
.kanban-col__count {
  font-size: 12px;
  font-weight: 650;
  color: var(--text-secondary);
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  padding: 1px 8px;
  border-radius: 999px;
  font-variant-numeric: tabular-nums;
}

.kanban-cards {
  display: grid;
  gap: 10px;
}
.kanban-card {
  display: grid;
  gap: 9px;
  padding: 14px 15px;
  border-radius: 10px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  transition: border-color 150ms var(--ease-ui), background-color 150ms var(--ease-ui), box-shadow 150ms var(--ease-ui);
}
.kanban-card:hover {
  border-color: var(--border-strong);
  box-shadow: var(--shadow-card);
}
.kanban-card__line1 {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 8px;
}
.kanban-card__title {
  font-size: 14.5px;
  font-weight: 650;
  color: var(--ink);
  text-align: left;
  padding: 0;
  border: 0;
  background: transparent;
  cursor: pointer;
  line-height: 1.4;
  transition: color 150ms var(--ease-ui);
}
.kanban-card__title:hover {
  color: var(--accent-text);
  text-decoration: none;
}
.kanban-card__badges {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  flex: none;
}
.weather-pill {
  display: inline-grid;
  place-items: center;
  width: 22px;
  height: 22px;
  border-radius: 999px;
  background: var(--warning-bg);
  color: var(--warning);
}
.kanban-card__line2 {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  font-size: 12.5px;
  color: var(--text-secondary);
  line-height: 1.4;
}
.kanban-card__line3 {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding-top: 8px;
  border-top: 1px solid var(--border-hairline);
}
.kanban-card__line3 .text-btn {
  margin-left: 0;
  font-size: 12.5px;
}
.kanban-card__line3 > .text-btn:first-child {
  margin-left: -10px;
}
.kanban-card__actions-right {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}
.kanban-advance-btn {
  border: 1px solid var(--border-default);
  background: var(--bg-subtle);
  color: var(--ink);
  font-size: 12px;
  font-weight: 600;
  padding: 4px 10px;
  border-radius: 6px;
  transition: background-color 150ms var(--ease-ui), border-color 150ms var(--ease-ui), color 150ms var(--ease-ui);
}
.kanban-advance-btn:hover:not(:disabled) {
  border-color: var(--brand-accent-border);
  background: var(--brand-accent-soft);
  color: var(--accent-text);
}
.kanban-empty {
  margin: 0;
  padding: 20px 8px;
  text-align: center;
  font-size: 12.5px;
  color: var(--text-muted);
}

:deep(.zone-label-inline) {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}
:deep(.task-row-actions) {
  display: inline-flex;
  align-items: center;
  justify-content: flex-end;
  gap: 10px;
}
:deep(.task-row-actions .text-btn) {
  margin-left: 0;
}

.native-select {
  width: 100%;
  height: 39px;
}
.check-card {
  display: flex !important;
  align-items: center;
  gap: 9px;
  padding: 11px 14px;
  border-radius: 9px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
  font-weight: 550 !important;
  cursor: pointer;
}
.check-card input {
  width: 16px;
  height: 16px;
  flex: none;
}

.task-detail-body {
  display: grid;
  gap: 18px;
}
.task-map-links {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 0 8px;
}
.task-detail-actions {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: flex-end;
  gap: 10px;
  width: 100%;
}
.task-cancel {
  margin-right: auto;
}
.task-notes h3, .task-photos h3 {
  font-size: 14.5px;
  margin: 0 0 8px;
}
.task-notes p {
  margin: 0;
  white-space: pre-wrap;
  overflow-wrap: anywhere;
}
.detail-kv-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px;
}
.detail-kv-grid > div {
  padding: 11px 14px;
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
  font-size: 14px;
  color: var(--ink);
}
.task-notice.is-done {
  margin: 0;
  padding: 11px 14px;
  border-radius: 8px;
  background: var(--success-bg);
  color: var(--success);
  font-size: 13.5px;
  font-weight: 550;
}
.drawer-field {
  display: grid;
  gap: 7px;
  font-size: 13.5px;
  font-weight: 600;
  color: var(--ink);
}

.task-inventory {
  margin: 20px 0;
}
.task-inventory .cost-section__head {
  flex-wrap: wrap;
}
.task-inventory .cost-section__head h3 {
  margin-right: auto;
}
.inventory-picker {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  width: 100%;
  gap: 8px;
}
.inventory-picker .n-select {
  flex: 1 1 200px;
  min-width: 0;
}
.cost-section {
  display: grid;
  gap: 12px;
}
.cost-section__head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
}
.cost-section__head h3 {
  margin: 0;
  font-size: 14.5px;
  font-weight: 650;
}
.cost-list {
  display: grid;
  gap: 10px;
}
.cost-card {
  padding: 14px;
  border-radius: 10px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
  display: grid;
  gap: 10px;
}
.cost-card__grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px;
}
.cost-card__name {
  grid-column: 1 / -1;
}
.cost-card__grid label {
  display: grid;
  gap: 5px;
  font-size: 12.5px;
  font-weight: 550;
  color: var(--text-secondary);
}
.cost-card__grid .field {
  width: 100%;
}
.cost-card__foot {
  display: flex;
  justify-content: flex-end;
}
.cost-subtotal {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 12px 14px;
  border-radius: 9px;
  background: var(--bg-subtle);
  font-size: 13.5px;
  color: var(--text-secondary);
}
.cost-subtotal strong {
  font-size: 16px;
  font-weight: 700;
  color: var(--ink);
  font-variant-numeric: tabular-nums;
}

@media (max-width: 1024px) {
  .kanban-grid {
    grid-template-columns: minmax(0, 1fr);
  }
}
@media (max-width: 600px) {
  .detail-kv-grid,
  .cost-card__grid {
    grid-template-columns: minmax(0, 1fr);
  }
}
</style>
