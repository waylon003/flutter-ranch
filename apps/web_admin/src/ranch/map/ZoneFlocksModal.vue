<script setup lang="ts">
import { computed, nextTick, onUnmounted, reactive, ref, watch } from 'vue'
import {
  NButton,
  NDatePicker,
  NForm,
  NFormItem,
  NInput,
  NInputNumber,
  NModal,
  NSelect,
  NSkeleton,
  useMessage,
} from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { RouterLink, useRouter } from 'vue-router'
import { MFormDrawer, MStatusTag, inputTestAttrs } from '../../components/ui'
import { ApiError } from '../../session'
import IconGlyph from '../IconGlyph.vue'
import WithholdingBadge from '../WithholdingBadge.vue'
import { addDaysIso, datePickerFormat, formatDisplayDate, normalizeIsoDate, todayIso } from '../date'
import { byId, errorKey, useAction, useRanch, type Enterprise, type Flock, type Zone } from '../workspace'
import { effectiveDsePerHa, effectiveZoneAreaHa, stockingLimits, stockingTierTone } from './coloring'
import type { MapMovementItem, MapSummaryTransfer, MapSummaryZone } from './types'

interface VetInventoryItem {
  id: string
  category: string
  name: string
  batch_no: string | null
  unit: string
  remaining_qty: number | string
  meat_whp_days: number
  esi_days: number
  is_active: boolean
}

const props = defineProps<{
  show: boolean
  zone: Zone | null
  summary: MapSummaryZone | null
  zones: Zone[]
  flocks: Flock[]
  enterprises: Enterprise[]
  recentTransfers: MapSummaryTransfer[]
  zoneColors: Record<string, string>
  highlightFlockId?: string | null
}>()

const emit = defineEmits<{
  'update:show': [value: boolean]
  'open-drawer': [zone: Zone]
  'quick-transfer': [payload: { fromZoneId: string; flockId: string }]
  'quick-count': [payload: { zone: Zone; flock: Flock }]
  mutated: []
}>()

const { t, te, locale } = useI18n()
const router = useRouter()
const toast = useMessage()
const { api, ranch, canReadAssets, canOperateAssets } = useRanch()

const today = computed(() => todayIso(ranch.time_zone))

// Soft 2.5s highlight when jumping directly to a searched flock
const highlightedFlockId = ref<string | null>(null)
let highlightTimer: number | null = null

function clearHighlightTimer() {
  if (highlightTimer !== null) {
    window.clearTimeout(highlightTimer)
    highlightTimer = null
  }
}

watch(
  () => [props.show, props.highlightFlockId] as const,
  ([visible, targetId]) => {
    clearHighlightTimer()
    if (!visible || !targetId) {
      highlightedFlockId.value = null
      return
    }
    highlightedFlockId.value = targetId
    void nextTick(() => {
      document
        .querySelector(`[data-testid="zone-modal-flock-row-${targetId}"]`)
        ?.scrollIntoView({ block: 'nearest', behavior: 'smooth' })
    })
    highlightTimer = window.setTimeout(() => {
      highlightedFlockId.value = null
      highlightTimer = null
    }, 2500)
  },
  { immediate: true },
)

onUnmounted(() => {
  clearHighlightTimer()
})

function formatNum(value: number, maxFractionDigits = 1) {
  return value.toLocaleString(locale.value, { maximumFractionDigits: maxFractionDigits })
}

const zoneFlocks = computed<Flock[]>(() => {
  if (!props.zone) return []
  return props.flocks.filter(f => f.zone_id === props.zone!.id && f.status === 'active')
})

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

function flockWithholding(flock: Flock): { inWithholding: boolean; until: string | null } {
  const fromSummary = props.summary?.flocks.find(f => f.id === flock.id)
  const inWithholding = Boolean(flock.in_withholding || fromSummary?.in_withholding)
  const until = flock.withholding_until || fromSummary?.withholding_until || null
  return { inWithholding, until }
}

function flockBreedClass(flock: Flock): string {
  const parts: string[] = []
  if (flock.breed) parts.push(flock.breed)
  if (flock.livestock_class) parts.push(flock.livestock_class)
  else if (flock.flock_type) parts.push(te(flock.flock_type) ? t(flock.flock_type) : flock.flock_type)
  return parts.join(' · ') || '—'
}

// Entry date / grazing days per flock derived from transfer history (zero backend changes needed)
const entryDates = ref<Record<string, string>>({})
const loadingDates = ref(false)

async function loadEntryDates() {
  if (!props.show || !props.zone) return
  const zId = props.zone.id
  const seeded: Record<string, string> = {}
  for (const tr of props.recentTransfers) {
    if (tr.to_zone_id !== zId) continue
    const iso = normalizeIsoDate(tr.event_date)
    if (iso && (!seeded[tr.flock_id] || iso > seeded[tr.flock_id])) {
      seeded[tr.flock_id] = iso
    }
  }
  entryDates.value = seeded
  if (!canReadAssets || !zoneFlocks.value.length) return
  loadingDates.value = true
  try {
    const results = await Promise.all(
      zoneFlocks.value.slice(0, 12).map(async f => {
        const items = await api<MapMovementItem[]>(`/flocks/${f.id}/movements`).catch(() => [] as MapMovementItem[])
        const latestIn = items
          .filter(m => m.event_type === 'TRANSFER' && m.to_zone_id === zId && m.event_date)
          .map(m => normalizeIsoDate(m.event_date))
          .filter((v): v is string => Boolean(v))
          .sort()
          .at(-1)
        if (latestIn) return [f.id, latestIn] as const
        const earliest = items
          .map(m => normalizeIsoDate(m.event_date))
          .filter((v): v is string => Boolean(v))
          .sort()
          .at(0)
        return [f.id, earliest ?? ''] as const
      }),
    )
    const next = { ...seeded }
    for (const [flockId, iso] of results) {
      if (iso && (!next[flockId] || iso > next[flockId])) {
        next[flockId] = iso
      }
    }
    entryDates.value = next
  } finally {
    loadingDates.value = false
  }
}

watch(
  () => [props.show, props.zone?.id, zoneFlocks.value.map(f => f.id).join(',')] as const,
  ([visible]) => {
    if (visible && props.zone) {
      void loadEntryDates()
    }
  },
  { immediate: true },
)

function grazingInfo(flockId: string): { daysLabel: string; dateLabel: string } {
  const iso = entryDates.value[flockId]
  if (!iso) return { daysLabel: '—', dateLabel: '' }
  const nowMs = Date.parse(today.value)
  const startMs = Date.parse(iso)
  if (!Number.isFinite(nowMs) || !Number.isFinite(startMs)) {
    return { daysLabel: '—', dateLabel: formatDisplayDate(iso, locale.value) }
  }
  const diffDays = Math.max(0, Math.floor((nowMs - startMs) / 86_400_000))
  return {
    daysLabel: diffDays === 0 ? t('mapGrazingToday') : t('mapGrazingDays', { n: diffDays }),
    dateLabel: formatDisplayDate(iso, locale.value),
  }
}

function handleTransfer(flock: Flock) {
  if (!props.zone) return
  emit('update:show', false)
  emit('quick-transfer', { fromZoneId: props.zone.id, flockId: flock.id })
}

function handleCount(flock: Flock) {
  if (!props.zone) return
  emit('update:show', false)
  emit('quick-count', { zone: props.zone, flock })
}

// --- In-Place Quick Treatment / Medication Sub-Drawer ---
function mapTreatmentError(err: unknown): string {
  if (err instanceof ApiError && err.code === 'INSUFFICIENT_STOCK') return 'insufficientStock'
  return errorKey(err)
}

const treatDrawerOpen = ref(false)
const treatFlock = ref<Flock | null>(null)
const treatInventories = ref<VetInventoryItem[]>([])
const treatLoadingInv = ref(false)
const treatAction = useAction(mapTreatmentError)
const treatClientUuid = ref('')

const treatForm = reactive({
  inventory_id: null as string | null,
  applied_date: todayIso(ranch.time_zone),
  quantity_used: null as number | null,
  notes: '',
})

const selectedVetItem = computed<VetInventoryItem | null>(() =>
  treatForm.inventory_id ? treatInventories.value.find(i => i.id === treatForm.inventory_id) ?? null : null,
)

const vetOptions = computed(() =>
  treatInventories.value.map(item => {
    const qty = Number(item.remaining_qty ?? 0)
    const whpParts: string[] = []
    if (item.meat_whp_days > 0) whpParts.push(t('invWhpDuration', { days: item.meat_whp_days }))
    if (item.esi_days > 0) whpParts.push(t('invEsiDuration', { days: item.esi_days }))
    const suffix = whpParts.length ? ` · ${whpParts.join(' / ')}` : ''
    return {
      label: `${item.name} (${formatNum(qty, 2)} ${item.unit}${suffix})`,
      value: item.id,
    }
  }),
)

const treatProjectedRemaining = computed<number | null>(() => {
  if (!selectedVetItem.value) return null
  const current = Number(selectedVetItem.value.remaining_qty)
  if (!Number.isFinite(current)) return null
  const used = treatForm.quantity_used ?? 0
  return Math.round((current - used) * 10000) / 10000
})

const treatExceedsStock = computed(
  () => treatProjectedRemaining.value !== null && treatProjectedRemaining.value < 0,
)

const treatPreviewEffectiveWhp = computed<string | null>(() => {
  if (!selectedVetItem.value) return null
  const base = normalizeIsoDate(treatForm.applied_date)
  if (!base) return null
  const candidates: string[] = []
  if (selectedVetItem.value.meat_whp_days > 0) {
    candidates.push(addDaysIso(base, selectedVetItem.value.meat_whp_days))
  }
  if (selectedVetItem.value.esi_days > 0) {
    candidates.push(addDaysIso(base, selectedVetItem.value.esi_days))
  }
  return candidates.length ? candidates.sort().at(-1)! : null
})

const treatSubmitDisabled = computed(() => {
  if (!treatFlock.value || !treatForm.inventory_id || !normalizeIsoDate(treatForm.applied_date)) return true
  if (treatForm.quantity_used == null || treatForm.quantity_used <= 0 || treatExceedsStock.value) return true
  return false
})

async function openQuickTreatment(flock: Flock) {
  treatFlock.value = flock
  treatAction.error.value = ''
  treatClientUuid.value = crypto.randomUUID()
  treatForm.applied_date = today.value
  treatForm.quantity_used = null
  treatForm.notes = ''
  treatDrawerOpen.value = true
  treatLoadingInv.value = true
  try {
    const all = await api<VetInventoryItem[]>('/inventories').catch(() => [] as VetInventoryItem[])
    treatInventories.value = all.filter(item => item.category === 'LIVESTOCK_TREATMENT' && item.is_active)
    treatForm.inventory_id = treatInventories.value[0]?.id ?? null
  } finally {
    treatLoadingInv.value = false
  }
}

function submitQuickTreatment() {
  if (treatSubmitDisabled.value || !treatFlock.value || !treatForm.inventory_id) return
  void treatAction.run(async () => {
    await api(`/inventories/${treatForm.inventory_id}/apply`, 'POST', {
      client_uuid: treatClientUuid.value || crypto.randomUUID(),
      target_type: 'FLOCK',
      target_id: treatFlock.value!.id,
      applied_date: treatForm.applied_date,
      quantity_used: treatForm.quantity_used,
      notes: treatForm.notes.trim() || null,
    })
    treatDrawerOpen.value = false
    toast.success(t('invApplySaved'))
    emit('mutated')
  })
}

function gotoInventoryTreatments() {
  treatDrawerOpen.value = false
  emit('update:show', false)
  void router.push({ path: '/ranch/inventory', query: { category: 'LIVESTOCK_TREATMENT' } })
}
</script>

<template>
  <NModal
    :show="show && !!zone"
    mask-closable
    :close-on-esc="false"
    @update:show="emit('update:show', $event)"
  >
    <div
      v-if="zone"
      role="dialog"
      aria-modal="true"
      class="panel-dialog wide flocks-modal"
      :style="{ width: 'min(920px, 95vw)', maxWidth: '95vw' }"
      data-testid="zone-flocks-modal"
      :aria-label="t('mapZoneFlocksModalTitle', { name: zone.name })"
    >
      <header class="flocks-modal__head">
        <div class="flocks-modal__title-wrap">
          <div class="flocks-modal__title-row">
            <span
              class="zone-dot flocks-modal__dot"
              :style="{ background: zoneColors[zone.id] ?? '#F39A50' }"
            />
            <h2>{{ t('mapZoneFlocksModalTitle', { name: zone.name }) }}</h2>
            <MStatusTag
              :status="dseTone"
              :label="dsePerHa != null ? t('stockingDsePerHa', { n: formatNum(dsePerHa, 1) }) : t('areaPending')"
              size="small"
              dot
            />
          </div>
          <div class="flocks-modal__meta tabular">
            <span>{{ t('flockCountUnit', { n: zoneFlocks.length }) }}</span>
            <span>·</span>
            <b>{{ formatNum(totalHead, 0) }} {{ t('headUnit') }}</b>
            <span>·</span>
            <span>{{ formatNum(totalDse, 1) }} DSE</span>
            <template v-if="areaHa != null">
              <span>·</span>
              <span>{{ formatNum(areaHa, 2) }} ha</span>
            </template>
          </div>
        </div>

        <div class="flocks-modal__head-actions">
          <NButton
            size="small"
            quaternary
            data-testid="zone-flocks-modal-open-drawer-btn"
            @click="emit('update:show', false); emit('open-drawer', zone)"
          >
            <template #icon><IconGlyph name="list" :size="15" /></template>
            {{ t('mapZoneOpenDrawer') }}
          </NButton>
          <NButton
            quaternary
            circle
            size="small"
            data-testid="zone-flocks-modal-close-btn"
            :aria-label="t('close')"
            @click="emit('update:show', false)"
          >
            <template #icon><IconGlyph name="close" :size="16" /></template>
          </NButton>
        </div>
      </header>

      <div class="flocks-modal__body">
        <div v-if="zoneFlocks.length" class="flocks-table-wrap">
          <table class="flocks-table" data-testid="zone-flocks-modal-table">
            <thead>
              <tr>
                <th>{{ t('mapFlockColIdentity') }}</th>
                <th>{{ t('mapFlockColBreedClass') }}</th>
                <th class="col-num">{{ t('mapFlockColHead') }}</th>
                <th>{{ t('mapFlockColEnterprise') }}</th>
                <th>{{ t('mapFlockColGrazingDays') }}</th>
                <th>{{ t('mapFlockColWhp') }}</th>
                <th v-if="canOperateAssets" class="col-actions">{{ t('mapFlockColActions') }}</th>
              </tr>
            </thead>
            <tbody>
              <tr
                v-for="flock in zoneFlocks"
                :key="flock.id"
                :class="{ 'is-highlighted': highlightedFlockId === flock.id }"
                :data-highlighted="highlightedFlockId === flock.id ? 'true' : undefined"
                :data-testid="'zone-modal-flock-row-' + flock.id"
              >
                <td>
                  <div class="flock-cell-id">
                    <IconGlyph :name="flock.species || 'SHEEP'" :size="17" class="flock-cell-id__icon" />
                    <div class="flock-cell-id__text">
                      <div class="flock-cell-id__name-row">
                        <strong>{{ flock.name }}</strong>
                        <MStatusTag :status="flock.health_status" domain="health" size="tiny" />
                      </div>
                      <span class="mono muted">{{ flock.number }}</span>
                    </div>
                  </div>
                </td>
                <td>
                  <span class="cell-secondary">{{ flockBreedClass(flock) }}</span>
                </td>
                <td class="col-num tabular">
                  <strong class="cell-head-val">
                    {{ flock.quantity != null ? `${formatNum(flock.quantity, 0)} ${t('headUnit')}` : t('undeclared') }}
                  </strong>
                  <div v-if="flock.dse_per_head != null && flock.quantity != null" class="cell-sub">
                    {{ formatNum(flock.quantity * flock.dse_per_head, 1) }} DSE
                  </div>
                </td>
                <td>
                  <span>{{ flock.enterprise_id ? byId(enterprises, flock.enterprise_id) : t('unassigned') }}</span>
                </td>
                <td class="tabular">
                  <NSkeleton v-if="loadingDates && !entryDates[flock.id]" width="64px" text />
                  <template v-else>
                    <div class="cell-primary">{{ grazingInfo(flock.id).daysLabel }}</div>
                    <div v-if="grazingInfo(flock.id).dateLabel" class="cell-sub">
                      {{ grazingInfo(flock.id).dateLabel }}
                    </div>
                  </template>
                </td>
                <td>
                  <WithholdingBadge
                    v-if="flockWithholding(flock).inWithholding"
                    :until="flockWithholding(flock).until"
                    :test-id="'zone-modal-flock-whp-' + flock.id"
                  />
                  <span v-else class="whp-clear">{{ t('mapWhpClear') }}</span>
                </td>
                <td v-if="canOperateAssets" class="col-actions">
                  <div class="row-action-group">
                    <NButton
                      size="tiny"
                      :disabled="zones.length <= 1"
                      :data-testid="'zone-modal-flock-transfer-' + flock.id"
                      @click="handleTransfer(flock)"
                    >
                      <template #icon><IconGlyph name="transfer" :size="13" /></template>
                      {{ t('mapActionTransfer') }}
                    </NButton>
                    <NButton
                      size="tiny"
                      :data-testid="'zone-modal-flock-count-' + flock.id"
                      @click="handleCount(flock)"
                    >
                      {{ t('mapActionCount') }}
                    </NButton>
                    <NButton
                      size="tiny"
                      type="primary"
                      ghost
                      :data-testid="'zone-modal-flock-treat-' + flock.id"
                      @click="openQuickTreatment(flock)"
                    >
                      <template #icon><IconGlyph name="treatment" :size="13" /></template>
                      {{ t('mapActionTreat') }}
                    </NButton>
                  </div>
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <div v-else class="flocks-modal__empty">
          <p>{{ t('mapNoFlocksModalHint') }}</p>
          <RouterLink
            :to="{ path: '/ranch/livestock', query: { zone_id: zone.id } }"
            class="accent inline-link"
            @click="emit('update:show', false)"
          >
            <span>{{ t('nav_livestock') }}</span>
            <IconGlyph name="arrowUpRight" :size="14" />
          </RouterLink>
        </div>
      </div>

      <footer class="flocks-modal__foot">
        <RouterLink
          :to="{ path: '/ranch/livestock', query: { zone_id: zone.id } }"
          class="accent inline-link"
          data-testid="zone-flocks-modal-livestock-link"
          @click="emit('update:show', false)"
        >
          <span>{{ t('nav_livestock') }} · {{ zoneFlocks.length }}</span>
          <IconGlyph name="arrowUpRight" :size="14" />
        </RouterLink>
        <NButton
          size="small"
          data-testid="zone-flocks-modal-done-btn"
          @click="emit('update:show', false)"
        >
          {{ t('close') }}
        </NButton>
      </footer>
    </div>
  </NModal>

  <!-- In-Place Quick Treatment Sub-Drawer -->
  <MFormDrawer
    :show="treatDrawerOpen"
    :title="t('mapQuickTreatTitle')"
    :subtitle="treatFlock ? `${treatFlock.name} · ${treatFlock.number}` : ''"
    :busy="treatAction.busy.value"
    :error="treatAction.error.value"
    :action="treatInventories.length ? 'save' : undefined"
    submit-test-id="quick-treatment-submit-btn"
    cancel-test-id="quick-treatment-cancel-btn"
    :disabled="treatSubmitDisabled"
    @update:show="treatDrawerOpen = $event"
    @cancel="treatDrawerOpen = false"
    @submit="submitQuickTreatment"
  >
    <div data-testid="zone-quick-treatment-drawer">
      <NSkeleton v-if="treatLoadingInv" :repeat="3" height="44px" />
      <div v-else-if="!treatInventories.length" class="treat-empty">
        <p>{{ t('mapQuickTreatNoStock') }}</p>
        <NButton
          type="primary"
          size="small"
          data-testid="quick-treatment-goto-inventory-btn"
          @click="gotoInventoryTreatments"
        >
          {{ t('mapQuickTreatGotoInventory') }}
        </NButton>
      </div>
      <NForm v-else label-placement="top" :show-feedback="false" class="m-form-grid" @submit.prevent="submitQuickTreatment">
        <NFormItem :label="t('mapQuickTreatProduct')" class="span-all" required>
          <NSelect
            v-model:value="treatForm.inventory_id"
            :options="vetOptions"
            filterable
            data-testid="quick-treatment-inventory-select"
          />
        </NFormItem>
        <NFormItem :label="t('invAppliedDate')" required>
          <NDatePicker
            :key="'treat-date-' + locale"
            :formatted-value="treatForm.applied_date || null"
            type="date"
            value-format="yyyy-MM-dd"
            :format="datePickerFormat(locale)"
            data-testid="quick-treatment-date-input"
            @update:formatted-value="v => { treatForm.applied_date = v ?? '' }"
          />
        </NFormItem>
        <NFormItem :label="`${t('invQuantityUsed')}${selectedVetItem ? ` (${selectedVetItem.unit})` : ''}`" required>
          <NInputNumber
            v-model:value="treatForm.quantity_used"
            :min="0.0001"
            :step="1"
            :show-button="false"
            :input-props="inputTestAttrs('quick-treatment-qty-input', { 'aria-label': t('invQuantityUsed') })"
          />
        </NFormItem>
        <div v-if="selectedVetItem" class="treat-preview span-all">
          <div class="treat-preview__row">
            <span>{{ t('invPreviewRemaining') }}</span>
            <strong :class="{ 'is-danger': treatExceedsStock }" class="tabular">
              {{ treatProjectedRemaining != null ? `${formatNum(treatProjectedRemaining, 2)} ${selectedVetItem.unit}` : '—' }}
            </strong>
          </div>
          <div v-if="treatPreviewEffectiveWhp" class="treat-preview__row">
            <span>{{ t('invPreviewEffectiveWhp') }}</span>
            <WithholdingBadge :until="treatPreviewEffectiveWhp" />
          </div>
          <p v-if="treatExceedsStock" class="treat-preview__warn" role="alert">{{ t('invPreviewExceedsStock') }}</p>
        </div>
        <NFormItem :label="t('notes')" class="span-all">
          <NInput
            v-model:value="treatForm.notes"
            type="textarea"
            :rows="2"
            :maxlength="255"
            :input-props="inputTestAttrs('quick-treatment-notes-input', { 'aria-label': t('notes') })"
          />
        </NFormItem>
      </NForm>
    </div>
  </MFormDrawer>
</template>

<style scoped>
.panel-dialog.wide.flocks-modal {
  width: min(920px, 95vw);
  max-width: 95vw;
  max-height: min(86dvh, 760px);
  border-radius: var(--radius-card);
  background: var(--bg-elevated);
  border: 1px solid var(--border-default);
  box-shadow: var(--shadow-modal);
  display: flex;
  flex-direction: column;
  overflow: hidden;
}
.flocks-modal__head {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 14px;
  padding: 18px 22px 14px;
  border-bottom: 1px solid var(--border-hairline);
  background: var(--bg-surface);
  flex-shrink: 0;
}
.flocks-modal__title-wrap {
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 5px;
}
.flocks-modal__title-row {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 10px;
}
.flocks-modal__dot {
  width: 11px;
  height: 11px;
  flex: none;
}
.flocks-modal__title-row h2 {
  margin: 0;
  font-size: 17px;
  font-weight: 700;
  color: var(--ink);
  line-height: 1.3;
}
.flocks-modal__meta {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
  font-size: 13px;
  color: var(--text-secondary);
}
.flocks-modal__meta b {
  color: var(--ink);
}
.flocks-modal__head-actions {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-shrink: 0;
}
.flocks-modal__body {
  flex: 1;
  min-height: 0;
  overflow: auto;
  padding: 0;
}
.flocks-table-wrap {
  width: 100%;
  overflow-x: auto;
}
.flocks-table {
  width: 100%;
  min-width: 720px;
  border-collapse: collapse;
  font-size: 13px;
}
.flocks-table th {
  position: sticky;
  top: 0;
  z-index: 1;
  text-align: left;
  padding: 11px 14px;
  font-size: 11.5px;
  font-weight: 650;
  color: var(--text-muted);
  background: var(--nav);
  border-bottom: 1px solid var(--border-hairline);
  white-space: nowrap;
}
.flocks-table td {
  padding: 12px 14px;
  border-bottom: 1px solid var(--border-hairline);
  color: var(--ink);
  vertical-align: middle;
}
.flocks-table tbody tr:last-child td {
  border-bottom: none;
}
.flocks-table tbody tr:hover td {
  background: rgba(243, 154, 80, 0.05);
}
.flocks-table tbody tr td {
  transition: background-color 0.35s ease;
}
.flocks-table tbody tr.is-highlighted td {
  background: rgba(243, 154, 80, 0.22);
}
.flocks-table tbody tr.is-highlighted td:first-child {
  box-shadow: inset 3px 0 0 var(--brand-accent);
}
.flocks-table .col-num {
  text-align: right;
  white-space: nowrap;
}
.flocks-table .col-actions {
  text-align: right;
  white-space: nowrap;
}
.flock-cell-id {
  display: flex;
  align-items: center;
  gap: 9px;
}
.flock-cell-id__icon {
  color: var(--brand-accent);
  flex: none;
}
.flock-cell-id__text {
  display: flex;
  flex-direction: column;
  gap: 2px;
  min-width: 0;
}
.flock-cell-id__name-row {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: wrap;
}
.cell-primary {
  font-weight: 600;
  color: var(--ink);
  white-space: nowrap;
}
.cell-secondary {
  color: var(--text-secondary);
}
.cell-head-val {
  font-size: 14px;
  font-weight: 700;
  color: var(--ink);
}
.cell-sub {
  font-size: 11.5px;
  color: var(--text-muted);
  margin-top: 2px;
  white-space: nowrap;
}
.whp-clear {
  font-size: 12px;
  color: var(--text-muted);
}
.row-action-group {
  display: inline-flex;
  align-items: center;
  justify-content: flex-end;
  gap: 6px;
}
.flocks-modal__empty {
  padding: 40px 20px;
  text-align: center;
  color: var(--text-secondary);
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 10px;
}
.flocks-modal__empty p {
  margin: 0;
}
.flocks-modal__foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 12px 22px;
  border-top: 1px solid var(--border-hairline);
  background: var(--nav);
  flex-shrink: 0;
}
.treat-empty {
  padding: 24px 8px;
  text-align: center;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 12px;
  color: var(--text-secondary);
}
.treat-empty p {
  margin: 0;
}
.treat-preview {
  padding: 10px 12px;
  border-radius: 9px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
  display: flex;
  flex-direction: column;
  gap: 6px;
  font-size: 12.5px;
}
.treat-preview__row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
}
.treat-preview__row .is-danger {
  color: var(--danger);
}
.treat-preview__warn {
  margin: 2px 0 0;
  color: var(--danger);
  font-size: 12px;
  font-weight: 600;
}
.tabular {
  font-variant-numeric: tabular-nums;
}
@media (pointer: coarse), (max-width: 1180px) {
  .row-action-group :deep(.n-button),
  .flocks-modal__head-actions :deep(.n-button),
  .flocks-modal__foot :deep(.n-button) {
    min-height: 40px;
  }
}
@media (max-width: 680px) {
  .flocks-modal__head,
  .flocks-modal__foot {
    padding-inline: 14px;
  }
}
</style>
