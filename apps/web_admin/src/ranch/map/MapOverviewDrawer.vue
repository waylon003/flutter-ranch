<script setup lang="ts">
import { computed, ref } from 'vue'
import { NButton, NInput, NTabPane, NTabs, NTag } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { MStatusTag, inputTestAttrs } from '../../components/ui'
import IconGlyph from '../IconGlyph.vue'
import WithholdingBadge from '../WithholdingBadge.vue'
import { byId, type Device, type Flock, type Zone } from '../workspace'
import { effectiveDsePerHa, effectiveZoneAreaHa } from './coloring'
import type { MapSummaryTransfer, MapSummaryZone, MapTaskItem } from './types'

const props = defineProps<{
  open: boolean
  zones: Zone[]
  filteredZoneIds: Set<string>
  summaryByZone: Record<string, MapSummaryZone>
  zoneColors: Record<string, string>
  flocks: Flock[]
  devices: Device[]
  lockedTransferId: string | null
  tasks: MapTaskItem[]
  recentTransfers: MapSummaryTransfer[]
  selectedZoneId?: string
  canReadTasks: boolean
}>()

const emit = defineEmits<{
  close: []
  'focus-zone': [zone: Zone]
  'hover-transfer': [id: string | null]
  'select-transfer': [transfer: MapSummaryTransfer]
}>()

const { t, te, locale } = useI18n()
const tab = ref<'zones' | 'flocks' | 'devices' | 'tasks'>('zones')
const search = ref('')

const term = computed(() => search.value.trim().toLowerCase())

const totalHead = computed(() =>
  Object.values(props.summaryByZone).reduce((sum, item) => sum + Number(item.total_head || 0), 0),
)

const visibleZones = computed(() =>
  props.zones.filter(z => {
    if (!props.filteredZoneIds.has(z.id)) return false
    if (!term.value) return true
    return z.name.toLowerCase().includes(term.value)
  }),
)

const visibleFlocks = computed(() =>
  props.flocks.filter(f => {
    if (f.status !== 'active') return false
    if (!term.value) return true
    return [f.name, f.number, f.breed].some(v => (v ?? '').toLowerCase().includes(term.value))
  }),
)

const visibleDevices = computed(() =>
  props.devices.filter(d => {
    if (d.status !== 'active') return false
    if (!term.value) return true
    return [d.name, d.device_sn].some(v => (v ?? '').toLowerCase().includes(term.value))
  }),
)

const visibleTasks = computed(() =>
  props.tasks.filter(task => {
    if (task.status === 'CANCELLED') return false
    if (!term.value) return true
    return [task.title, task.activity_code, task.notes].some(v => (v ?? '').toLowerCase().includes(term.value))
  }),
)

function formatNum(value: number, maxFractionDigits = 1) {
  return value.toLocaleString(locale.value, { maximumFractionDigits: maxFractionDigits })
}

function zoneAreaText(z: Zone): string {
  const ha = effectiveZoneAreaHa(z, props.summaryByZone[z.id])
  return ha != null ? `${formatNum(ha, 1)} ha` : t('noBoundary')
}

function zoneDseText(z: Zone): string | null {
  const dse = effectiveDsePerHa(z, props.summaryByZone[z.id])
  return dse != null ? `${formatNum(dse, 1)} DSE/ha` : null
}

function zoneWithholdingUntil(zoneId: string): string | null {
  const summary = props.summaryByZone[zoneId]
  const whpFlocks = (summary?.flocks ?? []).filter(f => f.in_withholding)
  if (!whpFlocks.length) return null
  return whpFlocks
    .map(f => f.withholding_until)
    .filter((v): v is string => Boolean(v))
    .sort()
    .at(-1) ?? ''
}

function focusZoneById(zoneId: string | null) {
  if (!zoneId) return
  const target = props.zones.find(z => z.id === zoneId)
  if (target) emit('focus-zone', target)
}

function focusTask(task: MapTaskItem) {
  if (task.target_type === 'ZONE' && task.target_id) {
    focusZoneById(task.target_id)
    return
  }
  if (task.target_type === 'FLOCK' && task.target_id) {
    const f = props.flocks.find(item => item.id === task.target_id)
    if (f?.zone_id) focusZoneById(f.zone_id)
    return
  }
  if (task.target_type === 'DEVICE' && task.target_id) {
    const d = props.devices.find(item => item.id === task.target_id)
    if (d?.zone_id) focusZoneById(d.zone_id)
  }
}
</script>

<template>
  <aside v-if="open" class="overview-drawer float-panel" data-testid="map-overview-drawer">
    <header class="overview-drawer__head">
      <div class="overview-drawer__heading">
        <h2>{{ t('mapOverviewList') }}</h2>
        <small class="tabular">
          {{ visibleZones.length }} {{ t('mapOverviewTab_zones') }} · {{ formatNum(totalHead, 0) }} {{ t('headUnit') }}
        </small>
      </div>
      <NButton
        quaternary
        circle
        size="small"
        data-testid="map-overview-close-btn"
        :aria-label="t('collapse')"
        @click="emit('close')"
      >
        <template #icon><IconGlyph name="close" :size="15" /></template>
      </NButton>
    </header>

    <div class="overview-drawer__search">
      <NInput
        v-model:value="search"
        clearable
        size="small"
        :placeholder="t('mapOverviewSearch')"
        :input-props="inputTestAttrs('map-overview-search-input', { type: 'search', 'aria-label': t('mapOverviewSearch') })"
      />
    </div>

    <div v-if="recentTransfers.length" class="overview-transfers-strip">
      <div class="overview-transfers-strip__label">
        {{ t('mapOverviewTransfers72h', { n: recentTransfers.length }) }}
      </div>
      <div class="overview-transfers-strip__chips">
        <button
          v-for="tr in recentTransfers"
          :key="tr.id"
          type="button"
          class="transfer-mini-chip"
          :aria-pressed="lockedTransferId === tr.id"
          :class="{ 'is-camera': tr.source_ref_type === 'CAMERA_SESSION' }"
          :data-testid="'overview-transfer-' + tr.id"
          @mouseenter="emit('hover-transfer', tr.id)"
          @mouseleave="emit('hover-transfer', null)"
          @focus="emit('hover-transfer', tr.id)"
          @blur="emit('hover-transfer', null)"
          @click="emit('select-transfer', tr)"
        >
          <span>{{ tr.flock_name }}</span>
          <span class="muted transfer-mini-dest"><IconGlyph name="arrowRight" :size="12" /><span>{{ byId(zones, tr.to_zone_id) }}</span></span>
        </button>
      </div>
    </div>

    <NTabs v-model:value="tab" type="segment" size="small" class="overview-tabs" data-testid="map-overview-tabs">
      <NTabPane name="zones" :tab="`${t('mapOverviewTab_zones')} (${visibleZones.length})`" />
      <NTabPane name="flocks" :tab="`${t('mapOverviewTab_flocks')} (${visibleFlocks.length})`" />
      <NTabPane name="devices" :tab="`${t('mapOverviewTab_devices')} (${visibleDevices.length})`" />
      <NTabPane v-if="canReadTasks" name="tasks" :tab="`${t('mapOverviewTab_tasks')} (${visibleTasks.length})`" />
    </NTabs>

    <div class="overview-drawer__list">
      <!-- Zones Tab -->
      <template v-if="tab === 'zones'">
        <button
          v-for="z in visibleZones"
          :key="z.id"
          type="button"
          class="overview-row"
          :class="{ 'is-selected': z.id === selectedZoneId }"
          :data-testid="'overview-zone-item-' + z.id"
          @click="emit('focus-zone', z)"
        >
          <div class="overview-row__top">
            <span class="overview-row__name">
              <span class="zone-dot" :style="{ background: zoneColors[z.id] ?? '#F39A50' }" />
              <b>{{ z.name }}</b>
              <WithholdingBadge
                v-if="zoneWithholdingUntil(z.id) !== null"
                compact
                :until="zoneWithholdingUntil(z.id) || null"
              />
            </span>
            <NTag v-if="(summaryByZone[z.id]?.total_head ?? 0) > 0" size="tiny" round :bordered="false" type="primary">
              {{ summaryByZone[z.id]?.total_head }} {{ t('headUnit') }}
            </NTag>
          </div>
          <div class="overview-row__sub tabular">
            <span>{{ zoneAreaText(z) }}</span>
            <span v-if="zoneDseText(z)">· {{ zoneDseText(z) }}</span>
          </div>
        </button>
        <p v-if="!visibleZones.length" class="overview-empty">{{ t('noResults') }}</p>
      </template>

      <!-- Flocks Tab -->
      <template v-else-if="tab === 'flocks'">
        <button
          v-for="f in visibleFlocks"
          :key="f.id"
          type="button"
          class="overview-row"
          :disabled="!f.zone_id"
          :data-testid="'overview-flock-item-' + f.id"
          @click="focusZoneById(f.zone_id)"
        >
          <div class="overview-row__top">
            <span class="overview-row__name">
              <b>{{ f.name }}</b>
              <small class="mono">{{ f.number }}</small>
              <WithholdingBadge v-if="f.in_withholding" compact :until="f.withholding_until" />
            </span>
            <span class="tabular overview-row__metric">
              {{ f.quantity != null ? `${f.quantity} ${t('headUnit')}` : t('undeclared') }}
            </span>
          </div>
          <div class="overview-row__sub">
            <span v-if="f.zone_id" class="zone-dot" :style="{ background: zoneColors[f.zone_id] ?? '#F39A50' }" />
            <span>{{ f.zone_id ? byId(zones, f.zone_id) : t('unassignedPaddock') }}</span>
          </div>
        </button>
        <p v-if="!visibleFlocks.length" class="overview-empty">{{ t('noResults') }}</p>
      </template>

      <!-- Devices Tab -->
      <template v-else-if="tab === 'devices'">
        <button
          v-for="d in visibleDevices"
          :key="d.id"
          type="button"
          class="overview-row"
          :disabled="!d.zone_id"
          :data-testid="'overview-device-item-' + d.id"
          @click="focusZoneById(d.zone_id)"
        >
          <div class="overview-row__top">
            <span class="overview-row__name">
              <b>{{ d.name }}</b>
            </span>
            <NTag
              size="tiny"
              round
              :bordered="false"
              :type="d.product_type === 'ai_camera' ? 'info' : d.product_type === 'wool_analyzer' ? 'warning' : 'default'"
            >
              {{ d.product_type === 'ai_camera' ? t('mapCameraDevice') : d.product_type === 'wool_analyzer' ? t('mapWoolDevice') : te(d.product_type) ? t(d.product_type) : t('unknownDevice') }}
            </NTag>
          </div>
          <div class="overview-row__sub">
            <span class="mono">{{ d.device_sn }}</span>
            <span>· {{ d.zone_id ? byId(zones, d.zone_id) : t('unassigned') }}</span>
          </div>
        </button>
        <p v-if="!visibleDevices.length" class="overview-empty">{{ t('noResults') }}</p>
      </template>

      <!-- Tasks Tab -->
      <template v-else-if="tab === 'tasks'">
        <button
          v-for="task in visibleTasks"
          :key="task.id"
          type="button"
          class="overview-row"
          :data-testid="'overview-task-item-' + task.id"
          @click="focusTask(task)"
        >
          <div class="overview-row__top">
            <span class="overview-row__name"><b>{{ task.title }}</b></span>
            <MStatusTag :status="task.status" domain="task" size="tiny" />
          </div>
          <div class="overview-row__sub tabular">
            <span>{{ t('taskCategory_' + task.task_category) }}</span>
            <span v-if="task.planned_date">· {{ task.planned_date }}</span>
          </div>
        </button>
        <p v-if="!visibleTasks.length" class="overview-empty">{{ t('noResults') }}</p>
      </template>
    </div>
  </aside>
</template>

<style scoped>
.overview-drawer {
  position: absolute;
  top: 12px;
  right: 12px;
  bottom: 32px;
  width: min(336px, calc(100% - 24px));
  z-index: 6;
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 14px;
  overflow: hidden;
}
@media (pointer: coarse), (max-width: 1180px) {
  .overview-drawer {
    top: 56px;
    right: 10px;
    bottom: 14px;
    width: min(336px, calc(100% - 66px));
    padding: 12px;
  }
  .overview-drawer__head > :deep(button) { min-width: 44px; min-height: 44px; }
  .overview-drawer__head { gap: 6px; }
  .transfer-mini-chip { min-height: 44px; padding: 8px 10px; }
  .overview-row { min-height: 44px; }
}
.overview-drawer__head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}
.overview-drawer__heading h2 {
  margin: 0;
  font-size: 15px;
  font-weight: 650;
  color: var(--ink);
}
.overview-drawer__heading small {
  font-size: 12px;
  color: var(--text-secondary);
}
.overview-transfers-strip {
  background: var(--nav);
  border: 1px solid var(--border-hairline);
  border-radius: 10px;
  padding: 8px 10px;
  display: flex;
  flex-direction: column;
  gap: 6px;
}
.overview-transfers-strip__label {
  font-size: 11.5px;
  font-weight: 600;
  color: var(--text-secondary);
}
.overview-transfers-strip__chips {
  max-height: 108px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 4px;
}
.transfer-mini-chip {
  flex-shrink: 0;
  border: 1px solid var(--border-hairline);
  background: var(--bg-surface);
  border-radius: 7px;
  padding: 5px 8px;
  font-size: 12px;
  text-align: left;
  cursor: pointer;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  color: var(--ink);
}
.transfer-mini-chip.is-camera {
  border-color: rgba(45, 212, 191, 0.55);
}
.transfer-mini-chip[aria-pressed=true], .transfer-mini-chip:hover {
  background: var(--brand-accent-soft);
}
.transfer-mini-dest {
  display: inline-flex;
  align-items: center;
  gap: 4px;
}
.overview-tabs {
  flex: none;
}
.overview-drawer__list {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  overscroll-behavior: contain;
  display: flex;
  flex-direction: column;
  gap: 6px;
  padding-right: 2px;
}
.overview-row {
  width: 100%;
  text-align: left;
  border: 1px solid var(--border-hairline);
  background: var(--bg-surface);
  border-radius: 10px;
  padding: 10px 12px;
  display: flex;
  flex-direction: column;
  gap: 4px;
  cursor: pointer;
  transition: border-color 0.14s ease, background 0.14s ease;
}
.overview-row:hover:not(:disabled) {
  border-color: var(--brand-accent);
  background: var(--brand-accent-soft);
}
.overview-row.is-selected {
  border-color: var(--brand-accent);
  background: var(--brand-accent-soft);
}
.overview-row:disabled {
  opacity: 0.6;
  cursor: default;
}
.overview-row__top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}
.overview-row__name {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
  font-size: 13px;
  color: var(--ink);
}
.overview-row__name b {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.overview-row__metric {
  font-size: 12.5px;
  font-weight: 650;
  color: var(--ink);
  flex: none;
}
.overview-row__sub {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 5px;
  font-size: 12px;
  color: var(--text-secondary);
}
.overview-empty {
  text-align: center;
  padding: 28px 10px;
  color: var(--text-muted);
  margin: 0;
}
.tabular {
  font-variant-numeric: tabular-nums;
}
</style>
