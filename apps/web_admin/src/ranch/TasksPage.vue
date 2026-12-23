<script setup lang="ts">
import { computed, onMounted, reactive, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import Choice from '../Choice.vue'
import EmptyState from '../EmptyState.vue'
import PageActions from '../PageActions.vue'
import { useSession } from '../session'
import PanelDialog from './PanelDialog.vue'
import { byId, useAction, useRanch, type Device, type Enterprise, type Flock, type ModuleLevel, type Zone } from './workspace'

type TargetType = 'ZONE' | 'FLOCK' | 'FIXED_ASSET' | 'DEVICE' | 'NONE'
interface CostItem { id?: string; item_name: string; quantity: number; unit: string; unit_cost: number; total_cost: number }
interface FarmTask {
  id: string; ranch_id: string; client_uuid?: string | null; enterprise_id: string | null; task_category: string; activity_code: string
  title: string; target_type: TargetType; target_id: string | null; assignee_user_id: string | null; planned_date: string | null
  completed_at?: string | null; status: 'TODO' | 'IN_PROGRESS' | 'DONE' | 'CANCELLED'; planned_qty: number | null; actual_qty: number | null
  qty_unit: string; weather_sensitive: boolean; photos: string[]; notes: string; version: number; cost_items: CostItem[]
}
interface Member { id: string; user_id: string | null; display_name: string; identifier_hint?: string; role: string; status: 'active' | 'invited' }
interface Asset { id: string; name: string; deleted_at?: string | null }

const { t } = useI18n()
const { api, apiV2, effectivePerms } = useRanch()
const session = useSession()
const level = (effectivePerms?.task?.level ?? 'none') as ModuleLevel
const scope = effectivePerms?.task?.scope ?? 'all'
const canOperate = ['operate', 'admin'].includes(level)
const canAdmin = level === 'admin'
const canCreate = canAdmin && scope !== 'assigned_only'
const rows = ref<FarmTask[]>([]), members = ref<Member[]>([]), zones = ref<Zone[]>([]), flocks = ref<Flock[]>([])
const assets = ref<Asset[]>([]), devices = ref<Device[]>([]), enterprises = ref<Enterprise[]>([])
const busy = ref(false), loaded = ref(false), loadError = ref(''), action = useAction()
const currentUserId = ref('')
const statusFilter = ref(''), categoryFilter = ref(''), dateFilter = ref('')
const dialog = ref<'edit' | 'detail' | ''>('')
const selected = ref<FarmTask>()
const categories = ['LIVESTOCK', 'PADDOCK', 'MAINTENANCE', 'GENERAL']
const targetTypes: TargetType[] = ['ZONE', 'FLOCK', 'FIXED_ASSET', 'DEVICE', 'NONE']
const blank = () => ({ title: '', enterprise_id: null as string | null, task_category: 'GENERAL', activity_code: '', target_type: 'NONE' as TargetType,
  target_id: null as string | null, assignee_user_id: null as string | null, planned_date: '', planned_qty: null as number | null,
  qty_unit: '', weather_sensitive: false, notes: '' })
const form = reactive(blank())
const actualQty = ref<number | null>(null)
const costs = ref<CostItem[]>([])
const filtered = computed(() => rows.value.filter(item => (!statusFilter.value || item.status === statusFilter.value)
  && (!categoryFilter.value || item.task_category === categoryFilter.value)
  && (!dateFilter.value || item.planned_date === dateFilter.value)))
const targetItems = computed(() => {
  if (form.target_type === 'ZONE') return zones.value
  if (form.target_type === 'FLOCK') return flocks.value
  if (form.target_type === 'FIXED_ASSET') return assets.value.filter(item => !item.deleted_at)
  if (form.target_type === 'DEVICE') return devices.value
  return []
})
const activeMembers = computed(() => members.value.filter(item => item.status === 'active' && item.user_id))
const titleText = computed(() => t(dialog.value === 'detail' ? 'taskDetail' : selected.value ? 'taskEdit' : 'taskCreate'))
function targetName(item: FarmTask) {
  const values: Record<TargetType, { id: string; name: string }[]> = { ZONE: zones.value, FLOCK: flocks.value, FIXED_ASSET: assets.value, DEVICE: devices.value, NONE: [] }
  return item.target_type === 'NONE' ? t('taskNoTarget') : byId(values[item.target_type], item.target_id)
}
function memberName(id: string | null) { const item = activeMembers.value.find(member => member.user_id === id); return item ? item.display_name || item.identifier_hint || t('role_' + item.role) : id === currentUserId.value ? t('taskMe') : id ? id.slice(0, 8) : t('taskUnassigned') }
function canAct(item: FarmTask) { return canOperate && (scope !== 'assigned_only' || item.assignee_user_id === currentUserId.value) }
function canEditTask(item: FarmTask) { return canAdmin && (scope !== 'assigned_only' || item.assignee_user_id === currentUserId.value) }
async function refresh() {
  busy.value = true; loadError.value = ''
  try {
    const core = await Promise.allSettled([apiV2<FarmTask[]>('/tasks'), api<Member[]>('/members'), session.api<{ id: string }>('ranch', '/me')])
    if (core[1].status === 'fulfilled') members.value = core[1].value
    if (core[2].status === 'fulfilled') currentUserId.value = core[2].value.id
    if (core[0].status === 'rejected') throw core[0].reason
    rows.value = core[0].value
    if (core[1].status === 'rejected' && canAdmin) throw core[1].reason
    ;[zones.value, flocks.value, assets.value, devices.value, enterprises.value] = await Promise.all([
      api<Zone[]>('/zones').catch(() => []), api<Flock[]>('/flocks').catch(() => []),
      apiV2<Asset[]>('/fixed-assets').catch(() => []), api<Device[]>('/devices').catch(() => []), apiV2<Enterprise[]>('/enterprises').catch(() => []),
    ])
  } catch { loadError.value = 'loadError' }
  finally { busy.value = false; loaded.value = true }
}
function openEdit(item?: FarmTask) {
  selected.value = item
  Object.assign(form, item ? { title: item.title, enterprise_id: item.enterprise_id, task_category: item.task_category, activity_code: item.activity_code,
    target_type: item.target_type, target_id: item.target_id, assignee_user_id: item.assignee_user_id, planned_date: item.planned_date ?? '',
    planned_qty: item.planned_qty, qty_unit: item.qty_unit, weather_sensitive: item.weather_sensitive, notes: item.notes } : blank())
  dialog.value = 'edit'
}
function openDetail(item: FarmTask) {
  selected.value = item; actualQty.value = item.actual_qty; costs.value = item.cost_items.map(cost => ({ ...cost })); dialog.value = 'detail'
}
function changeTargetType() { form.target_id = null }
function save() {
  void action.run(async () => {
    const body: Record<string, unknown> = { ...form }
    for (const key of ['enterprise_id', 'target_id', 'assignee_user_id', 'planned_date', 'planned_qty']) {
      if (body[key] === null || body[key] === '') delete body[key]
    }
    if (selected.value) await apiV2('/tasks/' + selected.value.id, 'PATCH', { ...body, version: selected.value.version })
    else await apiV2('/tasks', 'POST', { ...body, client_uuid: crypto.randomUUID() })
    dialog.value = ''; await refresh()
  })
}
function addCost() { costs.value.push({ item_name: '', quantity: 1, unit: '', unit_cost: 0, total_cost: 0 }) }
function complete() {
  if (!selected.value) return
  void action.run(async () => {
    const cost_items = costs.value.map(({ item_name, quantity, unit, unit_cost, total_cost }) => ({ item_name: item_name.trim(), quantity, unit, unit_cost, total_cost }))
    const completed = await apiV2<FarmTask>('/tasks/' + selected.value!.id + '/complete', 'POST', { actual_qty: actualQty.value, cost_items })
    selected.value = completed; actualQty.value = completed.actual_qty; costs.value = completed.cost_items; await refresh()
  })
}
function startTask(item: FarmTask) {
  void action.run(async () => { await apiV2('/tasks/sync-batch', 'POST', { items: [{ id: item.id, status: 'IN_PROGRESS' }] }); await refresh() })
}
onMounted(refresh)
</script>

<template>
  <PageActions :busy="busy || action.busy.value" refresh-test-id="task-refresh-btn" @refresh="refresh">
    <button v-if="canCreate" data-testid="task-create-btn" class="btn primary" :disabled="!loaded || busy || action.busy.value" @click="openEdit()">{{ t('taskCreate') }}</button>
  </PageActions>
  <section class="card">
    <div class="toolbar">
      <label>{{ t('taskStatus') }}<Choice v-model="statusFilter" data-testid="task-status-filter" :items="['TODO','IN_PROGRESS','DONE','CANCELLED']" empty="allStatus" /></label>
      <label>{{ t('taskCategory') }}<Choice v-model="categoryFilter" data-testid="task-category-filter" :items="categories" empty="taskAllCategories" /></label>
      <label>{{ t('plannedDate') }}<input v-model="dateFilter" class="field" type="date" :aria-label="t('plannedDate')"></label>
    </div>
    <p v-if="loadError || action.error.value" role="alert" class="alert">{{ t(loadError || action.error.value) }}</p>
    <div class="table-wrap" :aria-busy="busy">
      <table>
        <thead><tr><th>{{ t('taskTitle') }}</th><th>{{ t('taskCategory') }}</th><th>{{ t('plannedDate') }}</th><th>{{ t('taskTarget') }}</th><th>{{ t('taskAssignee') }}</th><th>{{ t('taskStatus') }}</th><th>{{ t('actions') }}</th></tr></thead>
        <tbody><tr v-for="item in filtered" :key="item.id" data-testid="task-row">
          <td><b>{{ item.title }}</b><small v-if="item.weather_sensitive" class="task-weather">{{ t('taskWeatherSensitive') }}</small></td>
          <td>{{ t('taskCategory_' + item.task_category) }}</td><td>{{ item.planned_date || '—' }}</td><td>{{ targetName(item) }}</td>
          <td>{{ memberName(item.assignee_user_id) }}</td><td><span class="badge" :class="item.status.toLowerCase()">{{ t('taskStatus_' + item.status) }}</span></td>
          <td class="task-row-actions"><button class="text-btn" :data-testid="'task-detail-' + item.id" @click="openDetail(item)">{{ t('taskDetail') }}</button>
            <button v-if="canEditTask(item)" class="text-btn" :data-testid="'task-edit-' + item.id" @click="openEdit(item)">{{ t('edit') }}</button>
            <button v-if="canAct(item) && item.status === 'TODO'" class="text-btn" :data-testid="'task-start-' + item.id" :disabled="action.busy.value" @click="startTask(item)">{{ t('taskStart') }}</button></td>
        </tr></tbody>
      </table>
    </div>
    <EmptyState v-if="!filtered.length" :busy="busy" :filtered="!!(statusFilter || categoryFilter || dateFilter)" @clear="statusFilter=categoryFilter=dateFilter=''" />
  </section>

  <PanelDialog v-if="dialog === 'edit'" :title="titleText" :busy="action.busy.value" :error="action.error.value" action="save" submit-test-id="task-dialog-save-btn"
    :disabled="!form.title.trim() || (form.target_type !== 'NONE' && !form.target_id)" @cancel="dialog=''" @submit="save">
    <div class="fields">
      <label class="span-all">{{ t('taskTitle') }}<input v-model.trim="form.title" data-testid="task-title-input" class="field" maxlength="120" required></label>
      <label data-testid="task-enterprise-field">{{ t('enterprise') }}<Choice v-model="form.enterprise_id" data-testid="task-enterprise-select" :items="enterprises.filter(item => item.is_active)" empty="unassigned" nullable /></label>
      <label>{{ t('taskCategory') }}<select v-model="form.task_category" data-testid="task-category-select" class="field"><option v-for="value in categories" :key="value" :value="value">{{ t('taskCategory_' + value) }}</option></select></label>
      <label>{{ t('taskActivityCode') }}<input v-model.trim="form.activity_code" data-testid="task-activity-code-input" class="field" maxlength="40"></label>
      <label>{{ t('taskTargetType') }}<select v-model="form.target_type" data-testid="task-target-type-select" class="field" @change="changeTargetType"><option v-for="value in targetTypes" :key="value" :value="value">{{ t('taskTargetType_' + value) }}</option></select></label>
      <label v-if="form.target_type !== 'NONE'">{{ t('taskTarget') }}<select v-model="form.target_id" data-testid="task-target-select" class="field"><option value="">{{ t('taskSelectTarget') }}</option><option v-for="item in targetItems" :key="item.id" :value="item.id">{{ item.name }}</option></select></label>
      <label>{{ t('taskAssignee') }}<select v-model="form.assignee_user_id" data-testid="task-assignee-select" class="field"><option :value="null">{{ t('taskUnassigned') }}</option><option v-for="member in activeMembers" :key="member.user_id!" :value="member.user_id">{{ member.display_name || member.identifier_hint || t('role_' + member.role) }}</option></select></label>
      <label>{{ t('plannedDate') }}<input v-model="form.planned_date" data-testid="task-planned-date-input" class="field" type="date"></label>
      <label>{{ t('plannedQuantity') }}<input v-model.number="form.planned_qty" data-testid="task-planned-qty-input" class="field" type="number" min="0" step="0.01"></label>
      <label>{{ t('quantityUnit') }}<input v-model.trim="form.qty_unit" data-testid="task-qty-unit-input" class="field" maxlength="16"></label>
      <label class="span-all"><input v-model="form.weather_sensitive" data-testid="task-weather-sensitive-checkbox" type="checkbox"> {{ t('taskWeatherSensitive') }}</label>
    </div>
  </PanelDialog>

  <PanelDialog v-if="dialog === 'detail' && selected" :title="titleText" :busy="action.busy.value" :error="action.error.value" wide @cancel="dialog=''">
    <p class="task-detail-title"><b>{{ selected.title }}</b><span class="badge">{{ t('taskStatus_' + selected.status) }}</span></p>
    <p>{{ t('taskCategory_' + selected.task_category) }} · {{ selected.planned_date || '—' }} · {{ targetName(selected) }}</p>
    <p>{{ t('taskAssignee') }} · {{ memberName(selected.assignee_user_id) }}<span v-if="selected.enterprise_id"> · {{ byId(enterprises, selected.enterprise_id) }}</span></p>
    <p v-if="selected.status === 'DONE'" class="alert">{{ t('taskAlreadyDone') }}</p>
    <p v-else-if="selected.status === 'CANCELLED'" class="alert">{{ t('taskCancelled') }}</p>
    <template v-if="selected.status !== 'CANCELLED'">
      <label>{{ t('actualQuantity') }}<input v-model.number="actualQty" data-testid="task-actual-qty-input" class="field" type="number" min="0" step="0.01" :disabled="selected.status === 'DONE' || !canAct(selected)"></label>
      <div class="split task-cost-heading"><h3>{{ t('taskCostItems') }}</h3><button v-if="selected.status !== 'DONE' && canAct(selected)" data-testid="task-add-cost-btn" class="btn" @click="addCost">{{ t('taskAddCost') }}</button></div>
      <div v-if="costs.length" class="task-cost-list">
        <div v-for="(cost, index) in costs" :key="cost.id || index" class="task-cost-row" data-testid="task-cost-row">
          <label>{{ t('taskItemName') }}<input v-model.trim="cost.item_name" :data-testid="'task-cost-name-' + index" class="field" :disabled="selected.status === 'DONE' || !canAct(selected)"></label>
          <label>{{ t('quantity') }}<input v-model.number="cost.quantity" :data-testid="'task-cost-qty-' + index" class="field" type="number" min="0" step="0.0001" :disabled="selected.status === 'DONE' || !canAct(selected)"></label>
          <label>{{ t('quantityUnit') }}<input v-model.trim="cost.unit" :data-testid="'task-cost-unit-' + index" class="field" maxlength="16" :disabled="selected.status === 'DONE' || !canAct(selected)"></label>
          <label>{{ t('taskUnitCost') }}<input v-model.number="cost.unit_cost" :data-testid="'task-cost-unit-cost-' + index" class="field" type="number" min="0" step="0.0001" :disabled="selected.status === 'DONE' || !canAct(selected)"></label>
          <label>{{ t('taskTotalCost') }}<input v-model.number="cost.total_cost" :data-testid="'task-cost-total-' + index" class="field" type="number" min="0" step="0.01" :disabled="selected.status === 'DONE' || !canAct(selected)"></label>
          <button v-if="selected.status !== 'DONE' && canAct(selected)" :data-testid="'task-cost-remove-' + index" class="text-btn" @click="costs.splice(index,1)">{{ t('remove') }}</button>
        </div>
      </div>
      <p v-else class="muted">{{ t('taskNoCosts') }}</p>
    </template>
    <template #footer>
      <button data-testid="task-detail-close-btn" class="btn" :disabled="action.busy.value" @click="dialog=''">{{ t('close') }}</button>
      <button v-if="selected.status !== 'DONE' && selected.status !== 'CANCELLED' && canAct(selected)" data-testid="task-complete-btn" class="btn primary" :disabled="action.busy.value" @click="complete">{{ t('taskComplete') }}</button>
    </template>
  </PanelDialog>
</template>
