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
import { MFormDrawer, MStatusTag, inputTestAttrs } from '../../components/ui'
import IconGlyph from '../IconGlyph.vue'
import TaskPresetSelect from '../TaskPresetSelect.vue'
import TaskTemplatePicker from '../TaskTemplatePicker.vue'
import { applyTaskTemplate, taskCategories } from '../taskTemplates'
import WithholdingBadge from '../WithholdingBadge.vue'
import SaleWithholdingWarning from '../SaleWithholdingWarning.vue'
import { useMovementSubmission } from '../useMovementSubmission'
import { datePickerFormat, formatDisplayDate } from '../date'
import { byId, useAction, useRanch, type Device, type Enterprise, type Flock, type Zone } from '../workspace'
import { effectiveDsePerHa, effectiveZoneAreaHa, stockingLimits, stockingTierTone } from './coloring'
import type { MapFixedAsset, MapMemberItem, MapMovementItem, MapSummaryDevice, MapSummaryTransfer, MapSummaryZone, MapTaskItem, ZoneTaskCounts } from './types'

export type ZoneDrawerTab = 'flocks' | 'devices' | 'assets' | 'activity'

const props = defineProps<{
  show: boolean
  zone: Zone | null
  summary: MapSummaryZone | null
  restDays?: number | null
  zones: Zone[]
  flocks: Flock[]
  devices: Device[]
  fixedAssets: MapFixedAsset[]
  width: number
  lockedTransferId: string | null
  summaryDevices: MapSummaryDevice[]
  enterprises: Enterprise[]
  tasks: MapTaskItem[]
  taskCounts?: ZoneTaskCounts
  members: MapMemberItem[]
  recentTransfers: MapSummaryTransfer[]
  zoneColors: Record<string, string>
}>()

const emit = defineEmits<{
  'update:show': [value: boolean]
  'edit-map': [zone: Zone]
  'fit-zone': [zone: Zone]
  'open-flock-table': [zone: Zone]
  'hover-transfer': [id: string | null]
  'select-transfer': [transfer: MapSummaryTransfer]
  'quick-transfer': [payload: { fromZoneId: string; flockId: string }]
  mutated: []
  'task-created': []
}>()

const { t, te, locale } = useI18n()
const { api, maintain, ranch, canReadAssets, canOperateAssets, canReadTasks, canCreateTasks } = useRanch()
const toast = useMessage()

const activeTab = ref<ZoneDrawerTab>('flocks')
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
const limits = computed(() => stockingLimits(props.summary?.target_dse_per_ha, ranch.state_code))
const dseTone = computed(() => stockingTierTone(dsePerHa.value, limits.value))

const enterpriseName = computed(() => {
  if (!props.zone?.enterprise_id) return ''
  return byId(props.enterprises, props.zone.enterprise_id)
})

const drawerSubtitle = computed(() => {
  if (!props.zone) return ''
  const parts = [t('landUse_' + (props.zone.land_use || 'PASTURE'))]
  if (enterpriseName.value) parts.push(enterpriseName.value)
  return parts.join(' · ')
})

const linkedTasks = computed(() => canReadTasks && props.zone ? props.tasks : [])

interface ActivityEntry {
  id: string
  transfer?: MapSummaryTransfer
  taskId?: string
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

  for (const task of linkedTasks.value) {
    const taskDate = task.completed_at ? task.completed_at.slice(0, 10) : task.planned_date || ''
    entries.push({
      id: 'task-' + task.id,
      taskId: task.id,
      kind: 'task',
      sortKey: `${taskDate || '0000-00-00'}T${task.completed_at || ''}`,
      dateText: formatDisplayDate(taskDate, locale.value),
      title: task.title,
      subtitle: `${t('taskCategory_' + task.task_category)} · ${memberName(task.assignee_user_id)}`,
      badgeStatus: task.status,
    })
  }

  return entries.sort((a, b) => b.sortKey.localeCompare(a.sortKey))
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

function setActiveTab(tab: ZoneDrawerTab) {
  activeTab.value = tab
}

// --- Quick Movement Sub-Drawer ---
const movementModal = ref(false)
const movementAction = useAction()
const movementContextZone = ref<Zone | null>(null)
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

const effectiveMovementZone = computed<Zone | null>(() => movementContextZone.value ?? props.zone)

const movementPoolFlocks = computed<Flock[]>(() => {
  const z = effectiveMovementZone.value
  if (!z) return props.flocks.filter(f => f.status === 'active')
  return props.flocks.filter(f => f.zone_id === z.id && f.status === 'active')
})

const selectedMovementFlock = computed<Flock | null>(() =>
  movementForm.flock_id
    ? movementPoolFlocks.value.find(f => f.id === movementForm.flock_id) ??
      props.flocks.find(f => f.id === movementForm.flock_id) ??
      null
    : null,
)

const { withholding, confirmOpen, resetMovement, submitMovement } = useMovementSubmission(api, () => ({
  flockId: movementForm.flock_id,
  eventType: movementForm.event_type,
  eventDate: movementForm.event_date,
  ...(selectedMovementFlock.value && flockWithholding(selectedMovementFlock.value)),
}))

const movementFlockOptions = computed(() =>
  movementPoolFlocks.value.map(f => ({
    label: `${f.name} · ${f.number}${f.quantity != null ? ` (${f.quantity} ${t('headUnit')})` : ''}`,
    value: f.id,
  })),
)

const transferTargetZoneOptions = computed(() =>
  props.zones
    .filter(z => z.id !== effectiveMovementZone.value?.id)
    .map(z => ({ label: z.name, value: z.id })),
)

function openQuickMovement(flock?: Flock, presetType = 'BIRTH', zoneOverride?: Zone) {
  movementAction.error.value = ''
  resetMovement()
  movementContextZone.value = zoneOverride ?? props.zone
  const pool = movementContextZone.value
    ? props.flocks.filter(f => f.zone_id === movementContextZone.value!.id && f.status === 'active')
    : zoneFlocks.value
  const chosen = flock ?? pool[0]
  movementForm.flock_id = chosen?.id ?? null
  movementForm.event_type = presetType
  movementForm.event_date = localToday()
  movementForm.headcount_delta = presetType === 'COUNT_ADJUST' ? 0 : 1
  movementForm.to_zone_id =
    props.zones.find(z => z.id !== movementContextZone.value?.id)?.id ?? null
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

function submitQuickMovement(confirmed = false) {
  if (movementSubmitDisabled.value || !movementForm.flock_id) return
  void movementAction.run(async () => {
    const body: Record<string, unknown> = {
      event_type: movementForm.event_type,
      event_date: movementForm.event_date,
      notes: movementForm.notes.trim(),
    }
    if (movementForm.event_type === 'TRANSFER') {
      body.to_zone_id = movementForm.to_zone_id
      if (effectiveMovementZone.value?.id) body.from_zone_id = effectiveMovementZone.value.id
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
    if (!await submitMovement(body, confirmed)) return
    movementModal.value = false
    toast.success(t('mapQuickMovementSaved'))
    emit('mutated')
    await loadMovements()
  })
}

// --- Quick Task Dispatch Sub-Drawer ---
const taskModal = ref(false)
const taskAction = useAction()
const taskForm = reactive({
  title: '',
  task_category: 'PADDOCK',
  activity_code: '',
  qty_unit: '',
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
  if (!canCreateTasks || !props.zone) return
  taskAction.error.value = ''
  taskForm.title = ''
  taskForm.task_category = 'PADDOCK'
  taskForm.activity_code = ''
  taskForm.qty_unit = ''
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
  if (!canCreateTasks || !taskForm.title.trim() || taskForm.title.length > 120 || !taskForm.target_id) return
  void taskAction.run(async () => {
    const body: Record<string, unknown> = {
      title: taskForm.title.trim(),
      task_category: taskForm.task_category,
      activity_code: taskForm.activity_code.trim(),
      qty_unit: taskForm.qty_unit.trim(),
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

defineExpose({
  reloadMovements: loadMovements,
  openQuickMovement,
  setActiveTab,
})
</script>

<template>
  <MFormDrawer
    :show="show && !!zone"
    :title="zone?.name ?? ''"
    :subtitle="drawerSubtitle"
    modeless
    :close-on-esc="false"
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
        <template #icon><IconGlyph name="fit" :size="15" /></template>
        {{ t('fit') }}
      </NButton>
      <NButton
        v-if="zone && maintain"
        size="tiny"
        data-testid="zone-detail-edit-map-btn"
        @click="emit('edit-map', zone)"
      >
        <template #icon><IconGlyph name="edit" :size="14" /></template>
        {{ t('mapEditBoundary') }}
      </NButton>
    </template>

    <div v-if="zone" class="zone-detail-body" data-testid="zone-detail-drawer">
      <!-- Pinned Compact Core Metrics Strip (Single Line) -->
      <div class="metrics-strip tabular" data-testid="zone-detail-metrics-strip">
        <div class="metric-chip">
          <span class="metric-chip__label">{{ t('areaHa') }}</span>
          <strong>{{ areaHa != null ? `${formatNum(areaHa, 2)} ha` : t('areaPending') }}</strong>
        </div>

        <span class="metric-sep" aria-hidden="true" />

        <div v-if="restDays != null && totalHead === 0" class="metric-chip" data-testid="zone-detail-rest-days">
          <NTag size="tiny" round :bordered="false" type="success">
            {{ t('mapRestDays', { n: restDays }) }}
          </NTag>
        </div>
        <div v-else class="metric-chip" data-testid="zone-detail-total-head">
          <span class="metric-chip__label">{{ t('mapTotalHead') }}</span>
          <strong>{{ formatNum(totalHead, 0) }} {{ t('headUnit') }}</strong>
        </div>

        <span class="metric-sep" aria-hidden="true" />

        <div class="metric-chip" data-testid="zone-detail-dse-per-ha" :title="summary?.target_dse_per_ha ? undefined : t('mapLimitHint')">
          <MStatusTag
            :status="dseTone"
            :label="dsePerHa != null ? t('stockingDsePerHa', { n: formatNum(dsePerHa, 1) }) : t('areaPending')"
            size="tiny"
            dot
          />
          <small>{{ t('mapLimit', { n: limits.max }) }}</small>
        </div>

        <span v-if="totalDse > 0" class="metric-dse-sub" data-testid="zone-detail-total-dse">
          {{ formatNum(totalDse, 1) }} DSE
        </span>
      </div>

      <!-- 4 Compact Horizontal Tabs: Flocks / Devices / Assets / Activity -->
      <NTabs
        v-model:value="activeTab"
        type="line"
        size="small"
        class="detail-tabs"
        data-testid="zone-detail-tabs"
      >
        <!-- Tab 1: Flocks -->
        <NTabPane name="flocks">
          <template #tab>
            <span data-testid="zone-tab-btn-flocks">{{ t('mapTabFlocksShort') }} ({{ zoneFlocks.length }})</span>
          </template>
          <div class="tab-panel" data-testid="zone-tab-flocks">
            <div class="tab-toolbar">
              <NButton
                size="tiny"
                type="primary"
                ghost
                data-testid="zone-expand-flock-table-btn"
                @click="emit('open-flock-table', zone)"
              >
                <template #icon><IconGlyph name="table" :size="14" /></template>
                {{ t('mapExpandWideTable') }}
              </NButton>
              <NButton
                v-if="canOperateAssets && zoneFlocks.length"
                size="tiny"
                data-testid="zone-quick-movement-btn"
                @click="openQuickMovement()"
              >
                <template #icon><IconGlyph name="plus" :size="13" /></template>
                {{ t('mapQuickMovement') }}
              </NButton>
              <NButton
                v-if="canCreateTasks"
                size="tiny"
                quaternary
                data-testid="zone-quick-task-btn"
                @click="openQuickTask()"
              >
                <template #icon><IconGlyph name="tasks" :size="13" /></template>
                {{ t('mapQuickTask') }}
              </NButton>
            </div>

            <div v-if="zoneFlocks.length" class="compact-list">
              <article
                v-for="flock in zoneFlocks"
                :key="flock.id"
                class="compact-row"
                :data-testid="'zone-detail-flock-' + flock.id"
              >
                <div class="compact-row__main">
                  <div class="compact-row__title">
                    <IconGlyph :name="flock.species || 'SHEEP'" :size="15" class="row-icon" />
                    <strong>{{ flock.name }}</strong>
                    <span class="muted mono">{{ flock.number }}</span>
                    <WithholdingBadge
                      v-if="flockWithholding(flock).inWithholding"
                      :until="flockWithholding(flock).until"
                      :test-id="'zone-detail-flock-whp-' + flock.id"
                    />
                  </div>
                  <div class="compact-row__sub tabular">
                    <span>{{ flock.quantity != null ? `${formatNum(flock.quantity, 0)} ${t('headUnit')}` : t('undeclared') }}</span>
                    <template v-if="flock.breed">
                      <span>·</span>
                      <span>{{ flock.breed }}</span>
                    </template>
                    <template v-if="flock.dse_per_head != null && flock.quantity != null">
                      <span>·</span>
                      <span>{{ formatNum(flock.quantity * flock.dse_per_head, 1) }} DSE</span>
                    </template>
                  </div>
                </div>
                <div v-if="canOperateAssets" class="compact-row__actions">
                  <NButton
                    v-if="zones.length > 1"
                    size="tiny"
                    :data-testid="'zone-flock-transfer-btn-' + flock.id"
                    @click="emit('quick-transfer', { fromZoneId: zone.id, flockId: flock.id })"
                  >
                    <template #icon><IconGlyph name="transfer" :size="13" /></template>
                    {{ t('mapTransferFlock') }}
                  </NButton>
                  <NButton
                    size="tiny"
                    quaternary
                    :data-testid="'zone-flock-movement-btn-' + flock.id"
                    @click="openQuickMovement(flock, 'BIRTH')"
                  >
                    {{ t('newMovement') }}
                  </NButton>
                </div>
              </article>
            </div>

            <div v-else class="tab-empty">
              <p>{{ t('noFlocksInPaddock') }}</p>
            </div>

            <div class="tab-footer-link">
              <RouterLink :to="{ path: '/ranch/livestock', query: { zone_id: zone.id } }" class="accent inline-link">
                <span>{{ t('nav_livestock') }} · {{ zoneFlocks.length }}</span>
                <IconGlyph name="arrowUpRight" :size="13" />
              </RouterLink>
            </div>
          </div>
        </NTabPane>

        <!-- Tab 2: Devices -->
        <NTabPane name="devices">
          <template #tab>
            <span data-testid="zone-tab-btn-devices">{{ t('mapTabDevicesShort') }} ({{ zoneDevices.length }})</span>
          </template>
          <div class="tab-panel" data-testid="zone-tab-devices">
            <div v-if="zoneDevices.length" class="compact-list">
              <article
                v-for="device in zoneDevices"
                :key="device.id"
                class="compact-row"
                :data-testid="'zone-detail-device-' + device.id"
              >
                <div class="compact-row__main">
                  <div class="compact-row__title">
                    <span class="online-dot" :class="{ 'is-online': device.online }" />
                    <IconGlyph :name="device.product_type" :size="15" />
                    <strong>{{ device.name }}</strong>
                  </div>
                  <div class="compact-row__sub">
                    <span class="mono">{{ devices.find(d => d.id === device.id)?.device_sn || '—' }}</span>
                    <span>·</span>
                    <span>{{ t(device.product_type) }}</span>
                  </div>
                </div>
                <NTag
                  size="tiny"
                  round
                  :bordered="false"
                  :type="device.product_type === 'ai_camera' ? 'info' : device.product_type === 'wool_analyzer' ? 'warning' : 'default'"
                >
                  {{ device.product_type === 'ai_camera' ? t('mapCameraDevice') : device.product_type === 'wool_analyzer' ? t('mapWoolDevice') : te(device.product_type) ? t(device.product_type) : t('unknownDevice') }}
                </NTag>
              </article>
            </div>
            <div v-else class="tab-empty">
              <p>{{ t('mapNoDevicesInZone') }}</p>
            </div>
            <div class="tab-footer-link">
              <RouterLink :to="{ path: '/ranch/devices', query: { zone_id: zone.id } }" class="accent inline-link">
                <span>{{ t('nav_devices') }} · {{ zoneDevices.length }}</span>
                <IconGlyph name="arrowUpRight" :size="13" />
              </RouterLink>
            </div>
          </div>
        </NTabPane>

        <!-- Tab 3: Fixed Assets -->
        <NTabPane name="assets">
          <template #tab>
            <span data-testid="zone-tab-btn-assets">{{ t('mapTabAssetsShort') }} ({{ zoneAssets.length }})</span>
          </template>
          <div class="tab-panel" data-testid="zone-tab-assets">
            <p v-if="!canReadAssets" class="tab-empty">{{ t('mapAssetPermissionHint') }}</p>
            <template v-else>
              <div v-if="zoneAssets.length" class="compact-list">
                <article
                  v-for="asset in zoneAssets"
                  :key="asset.id"
                  class="compact-row"
                  :data-testid="'zone-detail-asset-' + asset.id"
                >
                  <div class="compact-row__main">
                    <div class="compact-row__title">
                      <IconGlyph :name="asset.asset_group" :size="15" />
                      <strong>{{ asset.name }}</strong>
                      <MStatusTag :status="asset.status" domain="asset" size="tiny" />
                    </div>
                    <div class="compact-row__sub">
                      <span>{{ t('assetGroup_' + asset.asset_group) }}</span>
                      <template v-if="asset.identifier">
                        <span>·</span>
                        <span class="mono">{{ asset.identifier }}</span>
                      </template>
                    </div>
                  </div>
                </article>
              </div>
              <div v-else class="tab-empty">
                <p>{{ t('mapNoAssetsInZone') }}</p>
              </div>
              <div class="tab-footer-link">
                <RouterLink to="/ranch/assets" class="accent inline-link">
                  <span>{{ t('nav_assets') }} · {{ zoneAssets.length }}</span>
                  <IconGlyph name="arrowUpRight" :size="13" />
                </RouterLink>
              </div>
            </template>
          </div>
        </NTabPane>

        <!-- Tab 4: Activity (Movements + Transfers + Linked Tasks) -->
        <NTabPane name="activity">
          <template #tab>
            <span data-testid="zone-activity-tab">{{ t('mapTabActivityShort') }} ({{ activityTimeline.length }})</span>
          </template>
          <div class="tab-panel" data-testid="zone-tab-activity">
            <div v-if="canReadTasks && (taskCounts?.openTaskCount || canCreateTasks)" class="tab-toolbar">
              <span v-if="taskCounts?.openTaskCount" class="tabular" data-testid="zone-activity-task-summary">
                {{ t('mapTaskSummary', { open: taskCounts.openTaskCount, overdue: taskCounts.overdueTaskCount }) }}
                · {{ t('mapTaskInProgress', { n: taskCounts.inProgressTaskCount }) }}
              </span>
              <NButton
                v-if="canCreateTasks"
                size="tiny"
                data-testid="zone-tab-quick-task-btn"
                @click="openQuickTask()"
              >
                <template #icon><IconGlyph name="plus" :size="13" /></template>
                {{ t('mapQuickTask') }}
              </NButton>
            </div>
            <NSkeleton v-if="movementsLoading" :repeat="3" height="46px" :sharp="false" />
            <div v-else-if="activityTimeline.length" class="timeline-list">
              <component
                v-for="entry in activityTimeline"
                :is="entry.taskId ? RouterLink : 'article'"
                :to="entry.taskId ? { path: '/ranch/tasks', query: { task_id: entry.taskId } } : undefined"
                :key="entry.id"
                class="timeline-row"
                :class="{ 'is-locked': entry.transfer?.id === lockedTransferId, 'is-transfer': !!entry.transfer }"
                :data-testid="'zone-activity-' + entry.id"
                @click="entry.transfer && emit('select-transfer', entry.transfer)"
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
                  <RouterLink
                    v-if="entry.cameraLink"
                    :to="entry.cameraLink"
                    class="accent timeline-row__link inline-link"
                    @click.stop
                  >
                    <span>{{ t('mapTransferViewCamera') }}</span>
                    <IconGlyph name="arrowUpRight" :size="13" />
                  </RouterLink>
                </div>
              </component>
            </div>
            <p v-else class="tab-empty">{{ t('mapNoActivityInZone') }}</p>
            <div v-if="canReadTasks" class="tab-footer-link">
              <RouterLink to="/ranch/tasks" class="accent inline-link" data-testid="zone-all-tasks">
                <span>{{ t('nav_tasks') }} · {{ linkedTasks.length }}</span>
                <IconGlyph name="arrowUpRight" :size="13" />
              </RouterLink>
            </div>
          </div>
        </NTabPane>
      </NTabs>
    </div>
  </MFormDrawer>

  <!-- Quick Movement Sub-Drawer -->
  <MFormDrawer
    :show="movementModal"
    :title="t('mapQuickMovement')"
    :subtitle="effectiveMovementZone?.name"
    :busy="movementAction.busy.value"
    :error="movementAction.error.value"
    action="save"
    submit-test-id="quick-movement-submit-btn"
    cancel-test-id="quick-movement-cancel-btn"
    :disabled="movementSubmitDisabled"
    @update:show="movementModal = $event"
    @cancel="movementModal = false"
    @submit="submitQuickMovement()"
  >
    <NForm label-placement="top" :show-feedback="false" class="m-form-grid" data-testid="zone-quick-movement-drawer" @submit.prevent="submitQuickMovement()">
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

      <SaleWithholdingWarning
        v-if="withholding.warn"
        v-model:notes="movementForm.notes"
        prefix="zone"
        :flock="selectedMovementFlock"
        :until="withholding.until"
        :show="confirmOpen"
        :busy="movementAction.busy.value"
        :error="movementAction.error.value"
        @cancel="confirmOpen = false"
        @confirm="submitQuickMovement(true)"
      />
    </NForm>
  </MFormDrawer>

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
    :disabled="!taskForm.title.trim() || taskForm.title.length > 120 || !taskForm.target_id"
    @update:show="taskModal = $event"
    @cancel="taskModal = false"
    @submit="submitQuickTask"
  >
    <NForm label-placement="top" :show-feedback="false" class="m-form-grid" data-testid="zone-quick-task-drawer" @submit.prevent="submitQuickTask">
      <TaskTemplatePicker :draft="taskForm" @apply="applyTaskTemplate(taskForm, $event, t, 'zone')" />
      <p v-if="taskForm.title.length > 120" role="alert" class="alert span-all">{{ t('taskTemplateLongTitle') }}</p>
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
          :items="taskCategories"
          prefix="taskCategory_"
          data-testid="quick-task-category-select"
        />
      </NFormItem>
      <NFormItem :label="t('taskActivityCode')">
        <TaskPresetSelect v-model="taskForm.activity_code" field="activity" test-id="quick-task-activity-code" />
      </NFormItem>
      <NFormItem :label="t('quantityUnit')">
        <TaskPresetSelect v-model="taskForm.qty_unit" field="unit" test-id="quick-task-qty-unit" />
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
        <NInput :value="zone?.name ?? ''" disabled :input-props="inputTestAttrs('quick-task-zone-input')" />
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
  width: 10px;
  height: 10px;
  flex: none;
}
.zone-detail-body {
  display: flex;
  flex-direction: column;
  gap: 12px;
  min-height: 0;
}
/* Compact Pinned Single-Row Metrics Strip */
.metrics-strip {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px 10px;
  padding: 9px 12px;
  border-radius: 10px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
}
.metric-chip {
  display: inline-flex;
  align-items: baseline;
  gap: 5px;
  font-size: 13px;
  color: var(--ink);
}
.metric-chip__label {
  font-size: 11.5px;
  color: var(--text-muted);
}
.metric-chip strong {
  font-weight: 700;
}
.metric-sep {
  width: 1px;
  height: 14px;
  background: var(--border-hairline);
}
.metric-dse-sub {
  margin-left: auto;
  font-size: 11.5px;
  color: var(--text-secondary);
}
.detail-tabs :deep(.n-tabs-nav) {
  margin-bottom: 10px;
}
.tab-panel {
  display: flex;
  flex-direction: column;
  gap: 10px;
  min-height: 140px;
}
.tab-toolbar {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
}
.compact-list {
  display: flex;
  flex-direction: column;
  gap: 6px;
}
.compact-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 10px 12px;
  border-radius: 10px;
  border: 1px solid var(--border-hairline);
  background: var(--bg-surface);
}
.compact-row__main {
  min-width: 0;
  flex: 1;
  display: flex;
  flex-direction: column;
  gap: 3px;
}
.compact-row__title {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
  font-size: 13.5px;
  color: var(--ink);
}
.row-icon {
  color: var(--brand-accent);
  flex: none;
}
.compact-row__sub {
  display: flex;
  flex-wrap: wrap;
  gap: 5px;
  font-size: 12px;
  color: var(--text-secondary);
}
.compact-row__actions {
  display: flex;
  align-items: center;
  gap: 5px;
  flex: none;
}
.online-dot {
  width: 7px;
  height: 7px;
  border-radius: 999px;
  background: var(--text-muted);
  flex: none;
}
.online-dot.is-online {
  background: var(--success);
}
.timeline-list {
  display: flex;
  flex-direction: column;
}
.timeline-row {
  padding: 10px 4px;
  border-bottom: 1px solid var(--border-hairline);
  display: flex;
  flex-direction: column;
  gap: 3px;
}
.timeline-row.is-transfer {
  cursor: pointer;
}
a.timeline-row {
  color: inherit;
  text-decoration: none;
}
a.timeline-row:hover, a.timeline-row:focus-visible {
  background: var(--brand-accent-soft);
  color: var(--brand-accent);
}
.timeline-row.is-locked {
  background: var(--brand-accent-soft);
}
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
  font-size: 12.5px;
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
  font-size: 12px;
  color: var(--text-secondary);
}
.timeline-row__link {
  margin-left: 4px;
}
.tab-empty {
  padding: 24px 12px;
  text-align: center;
  color: var(--text-secondary);
  font-size: 13px;
}
.tab-empty p {
  margin: 0;
}
.tab-footer-link {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  padding-top: 8px;
  border-top: 1px solid var(--border-hairline);
  font-size: 12.5px;
}
.tabular {
  font-variant-numeric: tabular-nums;
}
@media (pointer: coarse), (max-width: 1180px) {
  .zone-detail-body :deep(.n-button),
  .zone-detail-body :deep(.n-tabs-tab),
  [data-testid="zone-detail-edit-map-btn"],
  [data-testid="zone-detail-fit-btn"] {
    min-height: 44px;
  }
  .timeline-row {
    min-height: 44px;
  }
  .timeline-row .timeline-row__title :deep(button) {
    min-height: 44px;
  }
}
@media (max-width: 520px) {
  .compact-row {
    flex-direction: column;
    align-items: flex-start;
  }
}
</style>
