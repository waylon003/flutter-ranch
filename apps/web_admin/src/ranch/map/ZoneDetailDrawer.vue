<script setup lang="ts">
import { computed, reactive, ref, watch } from 'vue'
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
  NTabPane,
  NTabs,
  NTag,
  useMessage,
} from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { RouterLink } from 'vue-router'
import Choice from '../../Choice.vue'
import { MConfirmModal, MFormDrawer, MStatusTag, inputTestAttrs } from '../../components/ui'
import IconGlyph from '../IconGlyph.vue'
import WithholdingBadge from '../WithholdingBadge.vue'
import { datePickerFormat, formatDisplayDate } from '../date'
import { byId, useAction, useRanch, type Device, type Enterprise, type Flock, type Zone } from '../workspace'
import { effectiveDsePerHa, effectiveZoneAreaHa, stockingTierTone } from './coloring'
import type { MapFixedAsset, MapMemberItem, MapMovementItem, MapSummaryDevice, MapSummaryTransfer, MapSummaryZone, MapTaskItem } from './types'

const props = defineProps<{
  show: boolean
  zone: Zone | null
  summary: MapSummaryZone | null
  zones: Zone[]
  flocks: Flock[]
  devices: Device[]
  fixedAssets: MapFixedAsset[]
  width: number
  lockedTransferId: string | null
  summaryDevices: MapSummaryDevice[]
  enterprises: Enterprise[]
  tasks: MapTaskItem[]
  members: MapMemberItem[]
  recentTransfers: MapSummaryTransfer[]
  zoneColors: Record<string, string>
}>()

const emit = defineEmits<{
  'update:show': [value: boolean]
  'edit-map': [zone: Zone]
  'fit-zone': [zone: Zone]
  'hover-transfer': [id: string | null]
  'select-transfer': [transfer: MapSummaryTransfer]
  'quick-transfer': [payload: { fromZoneId: string; flockId: string }]
  'mutated': []
  'task-created': []
}>()

const { t, locale } = useI18n()
const { api, maintain, ranch, date, canReadAssets, canOperateAssets, canReadTasks, canCreateTasks } = useRanch()
const toast = useMessage()

const activeTab = ref<'flocks' | 'tasks' | 'activity'>('flocks')
const movements = ref<MapMovementItem[]>([])
const movementsLoading = ref(false)

function localToday(): string {
  try {
    return new Intl.DateTimeFormat('en-CA', { timeZone: ranch.time_zone }).format(new Date())
  } catch {
    return new Date().toISOString().slice(0, 10)
  }
}

function formatNum(value: number, maxFractionDigits = 1) {
  return value.toLocaleString(locale.value, { maximumFractionDigits: maxFractionDigits })
}

const zoneFlocks = computed<Flock[]>(() => {
  if (!props.zone) return []
  return props.flocks.filter(f => f.zone_id === props.zone!.id && f.status === 'active')
})

function flockWithholding(flock: Flock): { inWithholding: boolean; until: string | null } {
  const fromSummary = props.summary?.flocks.find(f => f.id === flock.id)
  const inWithholding = Boolean(flock.in_withholding || fromSummary?.in_withholding)
  const until = flock.withholding_until || fromSummary?.withholding_until || null
  return { inWithholding, until }
}

const zoneDevices = computed<MapSummaryDevice[]>(() => {
  if (!props.zone) return []
  if (props.summaryDevices.length) {
    return props.summaryDevices.filter(d => d.zone_id === props.zone!.id)
  }
  return props.devices
    .filter(d => d.zone_id === props.zone!.id && d.status === 'active')
    .map(d => ({
      id: d.id,
      name: d.name,
      product_type: d.product_type,
      status: d.status,
      zone_id: d.zone_id,
      online: d.status === 'active',
    }))
})
const zoneAssets = computed(() => props.fixedAssets.filter(asset => asset.zone_id === props.zone?.id))

const areaHa = computed(() => (props.zone ? effectiveZoneAreaHa(props.zone, props.summary ?? undefined) : null))
const totalHead = computed(() => {
  if (props.summary) return Number(props.summary.total_head || 0)
  return zoneFlocks.value.reduce((sum, f) => sum + (f.quantity ?? 0), 0)
})
const totalDse = computed(() => {
  if (props.summary) return Number(props.summary.total_dse || 0)
  return zoneFlocks.value.reduce((sum, f) => sum + (f.quantity ?? 0) * (f.dse_per_head ?? 0), 0)
})
const dsePerHa = computed(() => (props.zone ? effectiveDsePerHa(props.zone, props.summary ?? undefined) : null))
const dseTone = computed(() => stockingTierTone(dsePerHa.value))

const enterpriseName = computed(() => {
  if (!props.zone?.enterprise_id) return t('unassigned')
  return byId(props.enterprises, props.zone.enterprise_id)
})

const drawerSubtitle = computed(() => {
  if (!props.zone) return ''
  const parts: string[] = []
  parts.push(areaHa.value != null ? `${formatNum(areaHa.value, 2)} ha` : t('areaPending'))
  parts.push(t('landUse_' + (props.zone.land_use || 'PASTURE')))
  if (props.zone.enterprise_id) parts.push(enterpriseName.value)
  return parts.join(' · ')
})

const linkedTasks = computed<MapTaskItem[]>(() => {
  if (!props.zone) return []
  const zId = props.zone.id
  const flockIds = new Set(zoneFlocks.value.map(f => f.id))
  const deviceIds = new Set(zoneDevices.value.map(d => d.id))
  return props.tasks.filter(
    task =>
      (task.target_type === 'ZONE' && task.target_id === zId) ||
      (task.target_type === 'FLOCK' && !!task.target_id && flockIds.has(task.target_id)) ||
      (task.target_type === 'DEVICE' && !!task.target_id && deviceIds.has(task.target_id)),
  )
})

interface ActivityEntry {
  id: string
  transfer?: MapSummaryTransfer
  kind: 'movement' | 'transfer' | 'task'
  sortKey: string
  dateText: string
  title: string
  subtitle: string
  badgeStatus?: string
  deltaText?: string
  deltaTone?: 'success' | 'danger' | 'neutral'
  isCamera?: boolean
  cameraLink?: { path: string; query: Record<string, string> }
}

const activityTimeline = computed<ActivityEntry[]>(() => {
  if (!props.zone) return []
  const zId = props.zone.id
  const entries: ActivityEntry[] = []
  const transfers = new Map(props.recentTransfers.map(tr => [tr.id, tr]))
  const seenMovementIds = new Set<string>()

  for (const m of movements.value) {
    seenMovementIds.add(m.id)
    const isCamera = m.source_ref_type === 'CAMERA_SESSION'
    const routeText =
      m.event_type === 'TRANSFER' && m.to_zone_id
        ? `${m.from_zone_id ? byId(props.zones, m.from_zone_id) : t('unassigned')} → ${byId(props.zones, m.to_zone_id)}`
        : ''
    const subtitleParts = [m.flock_name, routeText, m.notes].filter(Boolean)
    entries.push({
      id: 'mov-' + m.id,
      transfer: transfers.get(m.id),
      kind: 'movement',
      sortKey: `${m.event_date}T${m.created_at}`,
      dateText: formatDisplayDate(m.event_date, locale.value),
      title: t('movement_' + m.event_type),
      subtitle: subtitleParts.join(' · '),
      deltaText:
        m.event_type === 'TRANSFER' && m.headcount_delta === 0
          ? t('mapTransferFlock')
          : `${m.headcount_delta > 0 ? '+' : ''}${m.headcount_delta}`,
      deltaTone: m.headcount_delta > 0 ? 'success' : m.headcount_delta < 0 ? 'danger' : 'neutral',
      isCamera,
      cameraLink:
        isCamera && m.source_ref_id && m.source_ref_key
          ? { path: '/ranch/camera', query: { device_id: m.source_ref_id, session_id: m.source_ref_key } }
          : undefined,
    })
  }

  for (const tr of props.recentTransfers) {
    if (seenMovementIds.has(tr.id)) continue
    if (tr.from_zone_id !== zId && tr.to_zone_id !== zId) continue
    const isCamera = tr.source_ref_type === 'CAMERA_SESSION'
    const routeText = `${tr.from_zone_id ? byId(props.zones, tr.from_zone_id) : t('unassigned')} → ${byId(props.zones, tr.to_zone_id)}`
    entries.push({
      id: 'tr-' + tr.id,
      transfer: tr,
      kind: 'transfer',
      sortKey: `${tr.event_date}T${tr.created_at}`,
      dateText: formatDisplayDate(tr.event_date, locale.value),
      title: t('movement_TRANSFER'),
      subtitle: `${tr.flock_name} · ${routeText}`,
      deltaText:
        tr.headcount_delta === 0
          ? t('mapTransferFlock')
          : `${tr.headcount_delta > 0 ? '+' : ''}${tr.headcount_delta}`,
      deltaTone: tr.headcount_delta > 0 ? 'success' : tr.headcount_delta < 0 ? 'danger' : 'neutral',
      isCamera,
      cameraLink:
        isCamera && tr.source_ref_id && tr.source_ref_key
          ? { path: '/ranch/camera', query: { device_id: tr.source_ref_id, session_id: tr.source_ref_key } }
          : undefined,
    })
  }

  for (const task of linkedTasks.value.slice(0, 8)) {
    const taskDate = task.completed_at ? task.completed_at.slice(0, 10) : task.planned_date || ''
    entries.push({
      id: 'task-' + task.id,
      kind: 'task',
      sortKey: `${taskDate || '0000-00-00'}T${task.completed_at || ''}`,
      dateText: formatDisplayDate(taskDate, locale.value),
      title: task.title,
      subtitle: `${t('taskCategory_' + task.task_category)} · ${memberName(task.assignee_user_id)}`,
      badgeStatus: task.status,
    })
  }

  return entries.sort((a, b) => b.sortKey.localeCompare(a.sortKey)).slice(0, 20)
})

function memberName(userId: string | null): string {
  if (!userId) return t('taskUnassigned')
  const m = props.members.find(item => item.user_id === userId)
  return m ? m.display_name || m.identifier_hint || t('role_' + m.role) : userId.slice(0, 8)
}

async function loadMovements() {
  if (!props.show || !props.zone || !canReadAssets) {
    movements.value = []
    return
  }
  const targetFlocks = zoneFlocks.value.slice(0, 8)
  if (!targetFlocks.length) {
    movements.value = []
    return
  }
  movementsLoading.value = true
  try {
    const lists = await Promise.all(
      targetFlocks.map(async f => {
        const items = await api<MapMovementItem[]>(`/flocks/${f.id}/movements`).catch(() => [])
        return items.map(item => ({ ...item, flock_name: f.name, flock_number: f.number }))
      }),
    )
    movements.value = lists
      .flat()
      .sort((a, b) => `${b.event_date}T${b.created_at}`.localeCompare(`${a.event_date}T${a.created_at}`))
      .slice(0, 16)
  } finally {
    movementsLoading.value = false
  }
}

watch(
  () => [props.show, props.zone?.id, zoneFlocks.value.map(f => `${f.id}:${f.quantity}`).join(',')],
  () => {
    if (props.show && props.zone) void loadMovements()
  },
  { immediate: true },
)

watch(
  () => props.zone?.id,
  () => {
    activeTab.value = 'flocks'
  },
)

// --- Quick Movement Drawer ---
const movementModal = ref(false)
const saleWhpConfirmOpen = ref(false)
const movementAction = useAction()
const movementForm = reactive({
  flock_id: null as string | null,
  event_type: 'BIRTH',
  event_date: localToday(),
  headcount_delta: 1,
  to_zone_id: null as string | null,
  unit_price: null as number | null,
  total_amount: null as number | null,
  notes: '',
})

const selectedMovementFlock = computed<Flock | null>(() =>
  movementForm.flock_id ? zoneFlocks.value.find(f => f.id === movementForm.flock_id) ?? null : null,
)

const selectedMovementWithholding = computed(() =>
  selectedMovementFlock.value
    ? flockWithholding(selectedMovementFlock.value)
    : { inWithholding: false, until: null },
)

const isSaleWithholdingRisk = computed(
  () => movementForm.event_type === 'SALE' && selectedMovementWithholding.value.inWithholding,
)

const movementFlockOptions = computed(() =>
  zoneFlocks.value.map(f => ({
    label: `${f.name} · ${f.number}${f.quantity != null ? ` (${f.quantity} ${t('headUnit')})` : ''}`,
    value: f.id,
  })),
)

const transferTargetZoneOptions = computed(() =>
  props.zones
    .filter(z => z.id !== props.zone?.id)
    .map(z => ({ label: z.name, value: z.id })),
)

function openQuickMovement(flock?: Flock, presetType = 'BIRTH') {
  movementAction.error.value = ''
  saleWhpConfirmOpen.value = false
  const chosen = flock ?? zoneFlocks.value[0]
  movementForm.flock_id = chosen?.id ?? null
  movementForm.event_type = presetType
  movementForm.event_date = localToday()
  movementForm.headcount_delta = 1
  movementForm.to_zone_id = transferTargetZoneOptions.value[0]?.value ?? null
  movementForm.unit_price = null
  movementForm.total_amount = null
  movementForm.notes = ''
  movementModal.value = true
}

const movementSubmitDisabled = computed(() => {
  if (!movementForm.flock_id || !movementForm.event_date) return true
  if (movementForm.event_type === 'TRANSFER') return !movementForm.to_zone_id
  if (movementForm.headcount_delta == null) return true
  if (movementForm.event_type !== 'COUNT_ADJUST' && movementForm.headcount_delta === 0) {
    return true
  }
  return false
})

function executeQuickMovement() {
  if (movementSubmitDisabled.value || !movementForm.flock_id) return
  void movementAction.run(async () => {
    const body: Record<string, unknown> = {
      event_type: movementForm.event_type,
      event_date: movementForm.event_date,
      source_ref_type: 'MANUAL',
      client_uuid: crypto.randomUUID(),
      notes: movementForm.notes.trim(),
    }
    if (movementForm.event_type === 'TRANSFER') {
      body.to_zone_id = movementForm.to_zone_id
      if (props.zone?.id) body.from_zone_id = props.zone.id
    } else {
      const signed = ['SALE', 'DEATH'].includes(movementForm.event_type)
        ? -Math.abs(movementForm.headcount_delta)
        : movementForm.event_type === 'BIRTH' || movementForm.event_type === 'PURCHASE'
          ? Math.abs(movementForm.headcount_delta)
          : movementForm.headcount_delta
      body.headcount_delta = signed
      if (['PURCHASE', 'SALE'].includes(movementForm.event_type)) {
        if (movementForm.unit_price != null) body.unit_price = movementForm.unit_price
        if (movementForm.total_amount != null) body.total_amount = movementForm.total_amount
      }
    }
    await api(`/flocks/${movementForm.flock_id}/movements`, 'POST', body)
    saleWhpConfirmOpen.value = false
    movementModal.value = false
    toast.success(t('mapQuickMovementSaved'))
    emit('mutated')
    await loadMovements()
  })
}

function submitQuickMovement() {
  if (movementSubmitDisabled.value || !movementForm.flock_id) return
  if (isSaleWithholdingRisk.value) {
    saleWhpConfirmOpen.value = true
    return
  }
  executeQuickMovement()
}

// --- Quick Task Dispatch Drawer ---
const taskModal = ref(false)
const taskAction = useAction()
const taskForm = reactive({
  title: '',
  task_category: 'PADDOCK',
  target_type: 'ZONE' as 'ZONE' | 'FLOCK',
  target_id: null as string | null,
  enterprise_id: null as string | null,
  assignee_user_id: null as string | null,
  planned_date: localToday(),
  weather_sensitive: false,
  notes: '',
})

const activeMemberOptions = computed(() =>
  props.members
    .filter(m => m.status === 'active' && m.user_id)
    .map(m => ({
      label: m.display_name || m.identifier_hint || t('role_' + m.role),
      value: m.user_id!,
    })),
)

function openQuickTask() {
  if (!props.zone) return
  taskAction.error.value = ''
  taskForm.title = ''
  taskForm.task_category = 'PADDOCK'
  taskForm.target_type = 'ZONE'
  taskForm.target_id = props.zone.id
  taskForm.enterprise_id = props.zone.enterprise_id ?? null
  taskForm.assignee_user_id = null
  taskForm.planned_date = localToday()
  taskForm.weather_sensitive = false
  taskForm.notes = ''
  taskModal.value = true
}

function handleTaskTargetTypeChange(nextType: string) {
  if (nextType === 'ZONE') {
    taskForm.target_id = props.zone?.id ?? null
  } else if (nextType === 'FLOCK') {
    taskForm.target_id = zoneFlocks.value[0]?.id ?? null
  }
}

function submitQuickTask() {
  if (!taskForm.title.trim() || !taskForm.target_id) return
  void taskAction.run(async () => {
    const body: Record<string, unknown> = {
      title: taskForm.title.trim(),
      task_category: taskForm.task_category,
      target_type: taskForm.target_type,
      target_id: taskForm.target_id,
      weather_sensitive: taskForm.weather_sensitive,
      notes: taskForm.notes.trim(),
      client_uuid: crypto.randomUUID(),
    }
    if (taskForm.enterprise_id) body.enterprise_id = taskForm.enterprise_id
    if (taskForm.assignee_user_id) body.assignee_user_id = taskForm.assignee_user_id
    if (taskForm.planned_date) body.planned_date = taskForm.planned_date
    await api('/tasks', 'POST', body)
    const createdTitle = taskForm.title.trim()
    taskModal.value = false
    toast.success(t('mapQuickTaskSaved', { title: createdTitle }))
    emit('task-created')
  })
}

defineExpose({ reloadMovements: loadMovements })
</script>

<template>
  <MFormDrawer
    :show="show && !!zone"
    :title="zone?.name ?? ''"
    :subtitle="drawerSubtitle"
    modeless
    :width="width"
    close-test-id="zone-detail-close-btn"
    @update:show="emit('update:show', $event)"
  >
    <template #header-extra>
      <span
        v-if="zone"
        class="zone-dot detail-title-dot"
        :style="{ background: zoneColors[zone.id] ?? '#F39A50' }"
      />
      <NButton
        v-if="zone && zone.boundary_geojson"
        size="tiny"
        quaternary
        data-testid="zone-detail-fit-btn"
        @click="emit('fit-zone', zone)"
      >
        <template #icon><IconGlyph name="fit" /></template>
        {{ t('fit') }}
      </NButton>
      <NButton
        v-if="zone && maintain"
        size="tiny"
        data-testid="zone-detail-edit-map-btn"
        @click="emit('edit-map', zone)"
      >
        <template #icon><IconGlyph name="edit" /></template>
        {{ t('mapEditBoundary') }}
      </NButton>
    </template>

    <div v-if="zone" class="zone-detail-body" data-testid="zone-detail-drawer">
      <!-- Dual Overview Cards -->
      <div class="dual-cards">
        <!-- Card 1: Basic Attributes -->
        <section class="detail-card" data-testid="zone-detail-attr-card">
          <header class="detail-card__head">
            <h3>{{ t('mapAttrCard') }}</h3>
            <NTag size="tiny" round :bordered="false">
              {{ t('landUse_' + (zone.land_use || 'PASTURE')) }}
            </NTag>
          </header>
          <dl class="attr-grid">
            <div>
              <dt>{{ t('areaHa') }}</dt>
              <dd class="tabular">
                <template v-if="areaHa != null">
                  <b>{{ formatNum(areaHa, 2) }} ha</b>
                  <small> · {{ formatNum(areaHa * (locale === 'zh-CN' ? 15 : 2.471054), 1) }} {{ t('areaOther') }}</small>
                </template>
                <span v-else class="muted">{{ t('areaPending') }}</span>
              </dd>
            </div>
            <div>
              <dt>{{ t('enterprise') }}</dt>
              <dd>{{ enterpriseName }}</dd>
            </div>
          </dl>
        </section>

        <!-- Card 2: Stocking & DSE Summary -->
        <section class="detail-card detail-card--stock" data-testid="zone-detail-stock-card">
          <header class="detail-card__head">
            <h3>{{ t('mapStockCard') }}</h3>
            <MStatusTag
              :status="dseTone"
              :label="dsePerHa != null ? t('stockingDsePerHa', { n: formatNum(dsePerHa, 1) }) : t('areaPending')"
              size="tiny"
              dot
            />
          </header>
          <div class="stock-kpis">
            <div class="stock-kpi" data-testid="zone-detail-total-head">
              <span class="stock-kpi__label">{{ t('mapTotalHead') }}</span>
              <strong class="stock-kpi__value">{{ formatNum(totalHead, 0) }}</strong>
              <small>{{ t('flockCountUnit', { n: zoneFlocks.length }) }}</small>
            </div>
            <div class="stock-kpi" data-testid="zone-detail-total-dse">
              <span class="stock-kpi__label">{{ t('mapTotalDse') }}</span>
              <strong class="stock-kpi__value">{{ formatNum(totalDse, 1) }}</strong>
              <small>DSE</small>
            </div>
            <div class="stock-kpi" data-testid="zone-detail-dse-per-ha">
              <span class="stock-kpi__label">{{ t('mapDsePerHa') }}</span>
              <strong class="stock-kpi__value">{{ dsePerHa != null ? formatNum(dsePerHa, 1) : '—' }}</strong>
              <small>DSE/ha</small>
            </div>
          </div>
          <div class="quick-actions-row">
            <NButton
              v-if="canOperateAssets && zoneFlocks.length"
              size="small"
              type="primary"
              data-testid="zone-quick-movement-btn"
              @click="openQuickMovement()"
            >
              <template #icon><IconGlyph name="plus" /></template>
              {{ t('mapQuickMovement') }}
            </NButton>
            <NButton
              v-if="canCreateTasks"
              size="small"
              data-testid="zone-quick-task-btn"
              @click="openQuickTask()"
            >
              <template #icon><IconGlyph name="tasks" /></template>
              {{ t('mapQuickTask') }}
            </NButton>
          </div>
        </section>
      </div>

      <!-- 3 Detail Tabs -->
      <NTabs v-model:value="activeTab" type="line" animated data-testid="zone-detail-tabs">
        <!-- Tab 1: Current Flocks -->
        <NTabPane name="flocks">
          <template #tab><span data-testid="zone-ledgers-tab">{{ t('mapLedgerGroups') }}</span></template>
          <div class="tab-content" data-testid="zone-tab-flocks">
            <section class="zone-ledger-group">
              <h3><IconGlyph name="flocks" :size="17" /> {{ t('mapLedgerFlocks') }} <span>{{ zoneFlocks.length }}</span></h3>
              <div v-if="zoneFlocks.length" class="item-list">
                <article
                  v-for="flock in zoneFlocks"
                  :key="flock.id"
                  class="item-card"
                  :data-testid="'zone-detail-flock-' + flock.id"
                >
                  <div class="item-card__main">
                    <div class="item-card__title-row">
                      <IconGlyph :name="flock.species || 'SHEEP'" :size="16" />
                      <strong>{{ flock.name }}</strong>
                      <span class="muted mono">{{ flock.number }}</span>
                      <MStatusTag :status="flock.health_status" domain="health" size="tiny" />
                      <WithholdingBadge
                        v-if="flockWithholding(flock).inWithholding"
                        :until="flockWithholding(flock).until"
                        :test-id="'zone-detail-flock-whp-' + flock.id"
                      />
                    </div>
                    <div class="item-card__meta">
                      <span>{{ flock.breed || '—' }}</span>
                      <span>·</span>
                      <span class="tabular">
                        {{ flock.quantity != null ? `${formatNum(flock.quantity, 0)} ${t('headUnit')}` : t('undeclared') }}
                      </span>
                      <template v-if="flock.dse_per_head != null && flock.quantity != null">
                        <span>·</span>
                        <span class="tabular">{{ formatNum(flock.quantity * flock.dse_per_head, 1) }} DSE</span>
                      </template>
                    </div>
                  </div>
                  <div class="item-card__actions">
                    <NButton
                      v-if="canOperateAssets"
                      size="tiny"
                      :data-testid="'zone-flock-movement-btn-' + flock.id"
                      @click="openQuickMovement(flock, 'BIRTH')"
                    >
                      {{ t('newMovement') }}
                    </NButton>
                    <NButton
                      v-if="canOperateAssets && zones.length > 1"
                      size="tiny"
                      quaternary
                      :data-testid="'zone-flock-transfer-btn-' + flock.id"
                      @click="emit('quick-transfer', { fromZoneId: zone.id, flockId: flock.id })"
                    >
                      <template #icon><IconGlyph name="transfer" /></template>
                      {{ t('mapTransferFlock') }}
                    </NButton>
                  </div>
                </article>
              </div>
              <div v-else class="tab-empty">
                <p>{{ t('noFlocksInPaddock') }}</p>
                <RouterLink :to="{ path: '/ranch/livestock', query: { zone_id: zone.id } }" class="accent inline-link">
                  <span>{{ t('nav_livestock') }}</span>
                  <IconGlyph name="arrowUpRight" :size="13" />
                </RouterLink>
              </div>
            </section>
            <div class="zone-ledger-groups">
              <article class="zone-ledger-group">
                <h3><IconGlyph name="devices" :size="17" /> {{ t('mapLedgerDevices') }} <span>{{ zoneDevices.length }}</span></h3>
                <p v-if="!zoneDevices.length" class="muted">{{ t('mapLedgerEmpty') }}</p>
                <div v-for="device in zoneDevices" :key="device.id" class="zone-ledger-group__row" :data-testid="'zone-detail-device-' + device.id">
                  <IconGlyph :name="device.product_type" :size="15" />
                  <span>{{ device.name }}</span>
                  <small>{{ devices.find(d => d.id === device.id)?.device_sn || t(device.product_type) }}</small>
                </div>
              </article>
              <article v-if="canReadAssets" class="zone-ledger-group">
                <h3><IconGlyph name="assets" :size="17" /> {{ t('mapLedgerAssets') }} <span>{{ zoneAssets.length }}</span></h3>
                <p v-if="!zoneAssets.length" class="muted">{{ t('mapLedgerEmpty') }}</p>
                <div v-for="asset in zoneAssets" :key="asset.id" class="zone-ledger-group__row" :data-testid="'zone-detail-asset-' + asset.id">
                  <IconGlyph :name="asset.asset_group" :size="15" />
                  <span>{{ asset.name }}</span>
                  <small>{{ asset.identifier || t('assetGroup_' + asset.asset_group) }}</small>
                </div>
              </article>
            </div>
          </div>
        </NTabPane>

        <!-- Tab 2: Linked Tasks -->
        <NTabPane name="tasks" :tab="`${t('mapTabTasks')} (${linkedTasks.length})`">
          <div class="tab-content" data-testid="zone-tab-tasks">
            <p v-if="!canReadTasks" class="muted">{{ t('mapTaskPermissionHint') }}</p>
            <template v-else>
              <div v-if="linkedTasks.length" class="item-list">
                <article
                  v-for="task in linkedTasks"
                  :key="task.id"
                  class="item-card"
                  :data-testid="'zone-detail-task-' + task.id"
                >
                  <div class="item-card__main">
                    <div class="item-card__title-row">
                      <strong>{{ task.title }}</strong>
                      <MStatusTag :status="task.status" domain="task" size="tiny" dot />
                    </div>
                    <div class="item-card__meta">
                      <span>{{ t('taskCategory_' + task.task_category) }}</span>
                      <span>·</span>
                      <span>{{ memberName(task.assignee_user_id) }}</span>
                      <span v-if="task.planned_date" class="tabular">· {{ formatDisplayDate(task.planned_date, locale) }}</span>
                    </div>
                  </div>
                  <div class="item-card__actions">
                    <RouterLink to="/ranch/tasks" class="accent inline-link">
                      <span>{{ t('taskDetail') }}</span>
                      <IconGlyph name="arrowUpRight" :size="13" />
                    </RouterLink>
                  </div>
                </article>
              </div>
              <div v-else class="tab-empty">
                <p>{{ t('mapNoTasksInZone') }}</p>
                <NButton
                  v-if="canCreateTasks"
                  size="small"
                  type="primary"
                  data-testid="zone-tab-quick-task-btn"
                  @click="openQuickTask()"
                >
                  <template #icon><IconGlyph name="plus" /></template>
                  {{ t('mapQuickTask') }}
                </NButton>
              </div>
            </template>
          </div>
        </NTabPane>

        <!-- Tab 3: Recent Activity -->
        <NTabPane name="activity">
          <template #tab>
            <span data-testid="zone-activity-tab">{{ t('mapTabActivity') }} ({{ activityTimeline.length }})</span>
          </template>
          <div class="tab-content" data-testid="zone-tab-activity">
            <NSkeleton v-if="movementsLoading" :repeat="3" height="52px" :sharp="false" />
            <div v-else-if="activityTimeline.length" class="timeline-list">
              <article
                v-for="entry in activityTimeline"
                :key="entry.id"
                class="timeline-row"
                :class="{ 'is-locked': entry.transfer?.id === lockedTransferId, 'is-transfer': !!entry.transfer }"
                @click="entry.transfer && emit('select-transfer', entry.transfer)"
                :data-testid="'zone-activity-' + entry.id"
                @mouseenter="emit('hover-transfer', entry.transfer?.id ?? null)"
                @mouseleave="emit('hover-transfer', null)"
                @focusin="entry.transfer && emit('hover-transfer', entry.transfer.id)"
                @focusout="emit('hover-transfer', null)"
              >
                <div class="timeline-row__head">
                  <div class="timeline-row__title">
                    <NButton
                      v-if="entry.transfer"
                      text
                      type="primary"
                      :data-testid="'zone-transfer-' + entry.transfer.id"
                      :aria-pressed="lockedTransferId === entry.transfer.id"
                    >
                      {{ entry.title }}
                    </NButton>
                    <strong v-else>{{ entry.title }}</strong>
                    <NTag v-if="entry.isCamera" size="tiny" round type="info" :bordered="false">
                      {{ t('mapCameraVerified') }}
                    </NTag>
                    <MStatusTag v-if="entry.badgeStatus" :status="entry.badgeStatus" domain="task" size="tiny" />
                  </div>
                  <span
                    v-if="entry.deltaText"
                    class="timeline-row__delta tabular"
                    :class="'is-' + (entry.deltaTone || 'neutral')"
                  >
                    {{ entry.deltaText }}
                  </span>
                </div>
                <div class="timeline-row__meta">
                  <span class="tabular">{{ entry.dateText }}</span>
                  <span v-if="entry.subtitle">· {{ entry.subtitle }}</span>
                  <RouterLink v-if="entry.cameraLink" @click.stop :to="entry.cameraLink" class="accent timeline-row__link inline-link">
                    <span>{{ t('mapTransferViewCamera') }}</span>
                    <IconGlyph name="arrowUpRight" :size="13" />
                  </RouterLink>
                </div>
              </article>
            </div>
            <p v-else class="tab-empty">{{ t('mapNoActivityInZone') }}</p>
          </div>
        </NTabPane>
      </NTabs>

      <footer class="detail-links">
        <RouterLink :to="{ path: '/ranch/livestock', query: { zone_id: zone.id } }" class="accent inline-link">
          <span>{{ t('nav_livestock') }} · {{ zoneFlocks.length }}</span>
          <IconGlyph name="arrowUpRight" :size="13" />
        </RouterLink>
        <RouterLink :to="{ path: '/ranch/devices', query: { zone_id: zone.id } }" class="accent inline-link">
          <span>{{ t('nav_devices') }} · {{ zoneDevices.length }}</span>
          <IconGlyph name="arrowUpRight" :size="13" />
        </RouterLink>
        <RouterLink v-if="canReadTasks" to="/ranch/tasks" class="accent inline-link">
          <span>{{ t('nav_tasks') }} · {{ linkedTasks.length }}</span>
          <IconGlyph name="arrowUpRight" :size="13" />
        </RouterLink>
        <span class="muted push tabular">{{ date(Date.now()) }}</span>
      </footer>
    </div>
  </MFormDrawer>

  <!-- Quick Movement Sub-Drawer -->
  <MFormDrawer
    :show="movementModal"
    :title="t('mapQuickMovement')"
    :subtitle="zone?.name"
    :busy="movementAction.busy.value"
    :error="movementAction.error.value"
    action="save"
    submit-test-id="quick-movement-submit-btn"
    cancel-test-id="quick-movement-cancel-btn"
    :disabled="movementSubmitDisabled"
    @update:show="movementModal = $event"
    @cancel="movementModal = false"
    @submit="submitQuickMovement"
  >
    <NForm label-placement="top" :show-feedback="false" class="m-form-grid" data-testid="zone-quick-movement-drawer" @submit.prevent="submitQuickMovement">
      <NFormItem :label="t('flocks')" class="span-all" required>
        <NSelect
          v-model:value="movementForm.flock_id"
          :options="movementFlockOptions"
          filterable
          data-testid="quick-movement-flock-select"
        />
      </NFormItem>
      <NFormItem :label="t('movementType')" required>
        <Choice
          v-model="movementForm.event_type"
          :items="['BIRTH', 'PURCHASE', 'SALE', 'DEATH', 'RECLASS', 'COUNT_ADJUST', 'TRANSFER']"
          prefix="movement_"
          data-testid="quick-movement-type-select"
        />
      </NFormItem>
      <NFormItem :label="t('eventDate')" required>
        <NDatePicker
          :key="'zone-move-date-' + locale"
          :formatted-value="movementForm.event_date || null"
          type="date"
          value-format="yyyy-MM-dd"
          :format="datePickerFormat(locale)"
          data-testid="quick-movement-date-input"
          @update:formatted-value="v => { movementForm.event_date = v ?? '' }"
        />
      </NFormItem>

      <template v-if="movementForm.event_type === 'TRANSFER'">
        <NFormItem :label="t('mapTransferTargetZone')" class="span-all" required>
          <NSelect
            v-model:value="movementForm.to_zone_id"
            :options="transferTargetZoneOptions"
            :placeholder="t('mapTransferSelectZone')"
            filterable
            data-testid="quick-movement-to-zone-select"
          />
        </NFormItem>
        <p class="hint span-all">{{ t('mapMoveWholeFlock') }}</p>
      </template>

      <template v-else>
        <NFormItem :label="t('headcountDelta')" class="span-all" required>
          <NInputNumber
            v-model:value="movementForm.headcount_delta"
            :min="['BIRTH', 'PURCHASE', 'SALE', 'DEATH'].includes(movementForm.event_type) ? 1 : undefined"
            :step="1"
            :input-props="inputTestAttrs('quick-movement-delta-input', { 'aria-label': t('headcountDelta') })"
          />
        </NFormItem>
        <template v-if="['PURCHASE', 'SALE'].includes(movementForm.event_type)">
          <NFormItem :label="t('unitPrice')">
            <NInputNumber
              v-model:value="movementForm.unit_price"
              :min="0"
              :precision="2"
              :show-button="false"
              :input-props="inputTestAttrs('quick-movement-unit-price-input', { 'aria-label': t('unitPrice') })"
            />
          </NFormItem>
          <NFormItem :label="t('totalAmount')">
            <NInputNumber
              v-model:value="movementForm.total_amount"
              :min="0"
              :precision="2"
              :show-button="false"
              :input-props="inputTestAttrs('quick-movement-total-amount-input', { 'aria-label': t('totalAmount') })"
            />
          </NFormItem>
        </template>
      </template>

      <NFormItem :label="t('notes')" class="span-all">
        <NInput
          v-model:value="movementForm.notes"
          type="textarea"
          :rows="2"
          :maxlength="255"
          :input-props="inputTestAttrs('quick-movement-notes-input', { 'aria-label': t('notes') })"
        />
      </NFormItem>

      <div
        v-if="isSaleWithholdingRisk"
        class="whp-inline-warning span-all"
        role="alert"
        data-testid="quick-movement-whp-banner"
      >
        <WithholdingBadge :until="selectedMovementWithholding.until" />
        <span>{{ t('whpSaleWarnInline', { date: formatDisplayDate(selectedMovementWithholding.until, locale) }) }}</span>
      </div>
    </NForm>
  </MFormDrawer>

  <!-- SALE Withholding Compliance Warning Modal -->
  <MConfirmModal
    :show="saleWhpConfirmOpen"
    :title="t('whpSaleWarnTitle')"
    :subject="selectedMovementFlock ? `${selectedMovementFlock.name} · ${selectedMovementFlock.number}` : ''"
    :description="t('whpSaleWarnDesc', { date: formatDisplayDate(selectedMovementWithholding.until, locale) })"
    action="whpSaleConfirmAction"
    danger
    :busy="movementAction.busy.value"
    :error="movementAction.error.value"
    confirm-test-id="zone-sale-whp-confirm-btn"
    cancel-test-id="zone-sale-whp-cancel-btn"
    @cancel="saleWhpConfirmOpen = false"
    @confirm="executeQuickMovement"
  >
    <div class="whp-modal-callout" data-testid="zone-sale-whp-modal">
      <WithholdingBadge :until="selectedMovementWithholding.until" />
    </div>
  </MConfirmModal>

  <!-- Quick Task Dispatch Sub-Drawer -->
  <MFormDrawer
    :show="taskModal"
    :title="t('mapQuickTask')"
    :subtitle="zone?.name"
    :busy="taskAction.busy.value"
    :error="taskAction.error.value"
    action="save"
    submit-test-id="quick-task-submit-btn"
    cancel-test-id="quick-task-cancel-btn"
    :disabled="!taskForm.title.trim() || !taskForm.target_id"
    @update:show="taskModal = $event"
    @cancel="taskModal = false"
    @submit="submitQuickTask"
  >
    <NForm label-placement="top" :show-feedback="false" class="m-form-grid" data-testid="zone-quick-task-drawer" @submit.prevent="submitQuickTask">
      <NFormItem :label="t('taskTitle')" class="span-all" required>
        <NInput
          v-model:value="taskForm.title"
          clearable
          :maxlength="120"
          :input-props="inputTestAttrs('quick-task-title-input', { required: true, 'aria-label': t('taskTitle') })"
        />
      </NFormItem>
      <NFormItem :label="t('taskCategory')">
        <Choice
          v-model="taskForm.task_category"
          :items="['PADDOCK', 'LIVESTOCK', 'MAINTENANCE', 'GENERAL']"
          prefix="taskCategory_"
          data-testid="quick-task-category-select"
        />
      </NFormItem>
      <NFormItem :label="t('plannedDate')">
        <NDatePicker
          :key="'zone-task-date-' + locale"
          :formatted-value="taskForm.planned_date || null"
          type="date"
          value-format="yyyy-MM-dd"
          :format="datePickerFormat(locale)"
          clearable
          data-testid="quick-task-date-input"
          @update:formatted-value="v => { taskForm.planned_date = v ?? '' }"
        />
      </NFormItem>
      <NFormItem :label="t('taskTargetType')">
        <Choice
          v-model="taskForm.target_type"
          :items="zoneFlocks.length ? ['ZONE', 'FLOCK'] : ['ZONE']"
          prefix="taskTargetType_"
          data-testid="quick-task-target-type-select"
          @change="handleTaskTargetTypeChange"
        />
      </NFormItem>
      <NFormItem v-if="taskForm.target_type === 'FLOCK'" :label="t('taskTarget')" required>
        <NSelect
          v-model:value="taskForm.target_id"
          :options="movementFlockOptions"
          data-testid="quick-task-target-select"
        />
      </NFormItem>
      <NFormItem v-else :label="t('taskTarget')">
        <NInput :value="zone?.name ?? ''" disabled />
      </NFormItem>
      <NFormItem :label="t('taskAssignee')">
        <NSelect
          v-model:value="taskForm.assignee_user_id"
          :options="activeMemberOptions"
          clearable
          filterable
          :placeholder="t('taskUnassigned')"
          data-testid="quick-task-assignee-select"
        />
      </NFormItem>
      <NFormItem :label="t('enterprise')">
        <Choice
          v-model="taskForm.enterprise_id"
          :items="enterprises.filter(e => e.is_active)"
          empty="unassigned"
          nullable
          data-testid="quick-task-enterprise-select"
        />
      </NFormItem>
      <NFormItem class="span-all">
        <NCheckbox v-model:checked="taskForm.weather_sensitive" data-testid="quick-task-weather-checkbox">
          {{ t('taskWeatherSensitive') }}
        </NCheckbox>
      </NFormItem>
      <NFormItem :label="t('notes')" class="span-all">
        <NInput
          v-model:value="taskForm.notes"
          type="textarea"
          :rows="2"
          :maxlength="500"
          :input-props="inputTestAttrs('quick-task-notes-input', { 'aria-label': t('notes') })"
        />
      </NFormItem>
    </NForm>
  </MFormDrawer>
</template>

<style scoped>
.detail-title-dot {
  width: 11px;
  height: 11px;
}
.zone-detail-body {
  display: flex;
  flex-direction: column;
  gap: 18px;
}
.dual-cards {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 14px;
}
.detail-card {
  background: var(--nav);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
  padding: 14px 16px;
  display: flex;
  flex-direction: column;
  gap: 12px;
}
.detail-card__head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}
.detail-card__head h3 {
  margin: 0;
  font-size: 13.5px;
  font-weight: 650;
  color: var(--ink);
}
.attr-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px 12px;
  margin: 0;
}
.attr-grid__full {
  grid-column: 1 / -1;
}
.attr-grid dt {
  font-size: 11.5px;
  color: var(--text-muted);
  margin-bottom: 2px;
}
.attr-grid dd {
  margin: 0;
  font-size: 13px;
  color: var(--ink);
}
.device-chip-row {
  display: flex;
  flex-wrap: wrap;
  gap: 5px;
}
.stock-kpis {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 8px;
}
.stock-kpi {
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: 9px;
  padding: 8px 10px;
  display: flex;
  flex-direction: column;
  gap: 2px;
}
.stock-kpi__label {
  font-size: 11px;
  color: var(--text-muted);
}
.stock-kpi__value {
  font-size: 20px;
  font-weight: 700;
  line-height: 1.2;
  color: var(--ink);
  font-variant-numeric: tabular-nums;
}
.stock-kpi small {
  font-size: 11px;
  color: var(--text-secondary);
}
.quick-actions-row {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}
.tab-content {
  min-height: 140px;
}
.item-list {
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.item-card {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 12px 14px;
  border-radius: 10px;
  border: 1px solid var(--border-hairline);
  background: var(--bg-surface);
}
.item-card__main {
  min-width: 0;
  flex: 1;
  display: flex;
  flex-direction: column;
  gap: 4px;
}
.item-card__title-row {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
}
.item-card__meta {
  display: flex;
  flex-wrap: wrap;
  gap: 5px;
  font-size: 12.5px;
  color: var(--text-secondary);
}
.item-card__actions {
  display: flex;
  align-items: center;
  gap: 6px;
  flex: none;
}
.timeline-list {
  display: flex;
  flex-direction: column;
}
.timeline-row {
  padding: 11px 4px;
  border-bottom: 1px solid var(--border-hairline);
  display: flex;
  flex-direction: column;
  gap: 4px;
}
.timeline-row.is-transfer { cursor: pointer; }
.timeline-row.is-locked { background: var(--brand-accent-soft); }
.timeline-row:last-child {
  border-bottom: none;
}
.timeline-row__head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}
.timeline-row__title {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
}
.timeline-row__delta {
  font-size: 13px;
  font-weight: 700;
}
.timeline-row__delta.is-success {
  color: var(--success);
}
.timeline-row__delta.is-danger {
  color: var(--danger);
}
.timeline-row__delta.is-neutral {
  color: var(--text-secondary);
}
.timeline-row__meta {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  font-size: 12.5px;
  color: var(--text-secondary);
}
.timeline-row__link {
  margin-left: 4px;
}
.tab-empty {
  padding: 28px 12px;
  text-align: center;
  color: var(--text-secondary);
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 8px;
}
.tab-empty p {
  margin: 0;
}
.detail-links {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 14px;
  padding-top: 12px;
  border-top: 1px solid var(--border-hairline);
  font-size: 12.5px;
}
.tabular {
  font-variant-numeric: tabular-nums;
}
.zone-ledger-groups {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(min(100%, 210px), 1fr));
  gap: 10px;
  margin: 14px 0;
}
.zone-ledger-group {
  min-width: 0;
  padding: 11px;
  border: 1px solid var(--border-hairline);
  border-radius: 10px;
  background: var(--bg-surface);
}
.zone-ledger-group h3 { display: flex; align-items: center; gap: 7px; margin: 0 0 8px; font-size: 13px; }
.zone-ledger-group h3 span { margin-left: auto; color: var(--text-secondary); }
.zone-ledger-group__row { display: flex; align-items: center; gap: 7px; min-height: 40px; border-top: 1px solid var(--border-hairline); }
.zone-ledger-group__row > span { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.zone-ledger-group__row small { max-width: 52%; overflow-wrap: anywhere; margin-left: auto; color: var(--text-secondary); }
.whp-inline-warning {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
  padding: 10px 12px;
  border-radius: 9px;
  background: var(--danger-bg);
  border: 1px solid rgba(194, 53, 43, 0.28);
  color: var(--danger);
  font-size: 12.5px;
  line-height: 1.45;
}
.whp-modal-callout {
  margin-top: 12px;
  display: flex;
  align-items: center;
}
@media (pointer: coarse), (max-width: 1180px) {
  .zone-detail-body :deep(.n-button), .zone-detail-body :deep(.n-tabs-tab),
  [data-testid="zone-detail-edit-map-btn"], [data-testid="zone-detail-fit-btn"] { min-height: 44px; }
  .timeline-row { min-height: 44px; }
  .timeline-row .timeline-row__title :deep(button) { min-height: 44px; }
}
.zone-detail-body { container-type: inline-size; }
@container (width < 490px) {
  .dual-cards { grid-template-columns: minmax(0, 1fr); }
  .item-card { flex-direction: column; align-items: stretch; }
  .item-card__actions { flex-wrap: wrap; }
}
@media (max-width: 640px) {
  .dual-cards {
    grid-template-columns: minmax(0, 1fr);
  }
  .item-card {
    flex-direction: column;
    align-items: flex-start;
  }
}
</style>
