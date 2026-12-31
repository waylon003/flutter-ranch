<script setup lang="ts">
import { cloneVNode, ref, watch, type VNode, computed, onMounted, onUnmounted } from 'vue'
import { NButton, NDatePicker, NInput, NModal, NSelect } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { inputTestAttrs } from '../../components/ui'
import IconGlyph from '../IconGlyph.vue'
import WithholdingBadge from '../WithholdingBadge.vue'
import { datePickerFormat, formatDisplayDate } from '../date'
import type { Zone } from '../workspace'
import { effectiveZoneAreaHa, restDays, stockingLimits, stockingTierTone } from './coloring'
import type { MapMemberItem, ZoneMapSummary, MapSummaryFlock } from './types'

const props = defineProps<{
  show: boolean
  canDispatch: boolean
  summary: ZoneMapSummary
  state?: string
  today: string
  members: MapMemberItem[]
  fromZone: Zone | null
  toZoneId: string | null
  flockId: string | null
  notes: string
  sourceFlocks: MapSummaryFlock[]
  targetZones: Zone[]
  zoneColors: Record<string, string>
  busy: boolean
  error: string
}>()

const emit = defineEmits<{
  'update:toZoneId': [value: string | null]
  'update:flockId': [value: string | null]
  'update:notes': [value: string]
  cancel: []
  confirm: [dispatch: { assignee_user_id: string; planned_date: string } | null]
}>()

const { t, locale } = useI18n()

const targetZoneOptions = computed(() =>
  props.targetZones.map(z => ({ label: z.name, value: z.id })),
)

const flockOptions = computed(() =>
  props.sourceFlocks.map(f => ({
    label: `${f.name}${f.quantity != null ? ` (${f.quantity} ${t('headUnit')})` : ` (${t('undeclared')})`}`,
    value: f.id,
  })),
)

const selectedFlock = computed<MapSummaryFlock | null>(() => {
  if (!props.sourceFlocks.length) return null
  if (!props.flockId) return props.sourceFlocks[0]
  return props.sourceFlocks.find(f => f.id === props.flockId) ?? null
})

const dispatch = ref(false)
const assignee = ref<string | null>(null)
const planned = ref('')
watch(() => props.show, () => {
  dispatch.value = false
  assignee.value = null
  planned.value = props.today
})
const people = computed(() => props.members.flatMap(m =>
  m.user_id && m.status === 'active' ? [{ label: m.display_name || m.identifier_hint || m.user_id, value: m.user_id }] : [],
))
function optionId({ node, option }: { node: VNode; option: { value?: string | number } }) {
  return cloneVNode(node, { 'data-testid': 'map-move-option-' + option.value })
}
const pending = computed(() => props.summary.pending_transfer_tasks.filter(m => m.flock_id === props.flockId)
  .map(m => props.summary.zones.find(z => z.id === m.to_zone_id)?.name).join('、'))
const assessment = computed(() => {
  const zone = props.targetZones.find(z => z.id === props.toZoneId)
  const summary = props.summary.zones.find(z => z.id === props.toZoneId)
  const flock = selectedFlock.value
  if (!zone || !summary || !flock) return null
  const ha = effectiveZoneAreaHa(zone, summary)
  const limits = stockingLimits(summary.target_dse_per_ha, props.state)
  const current = ha ? summary.total_dse / ha : null
  const projected = ha && flock.quantity != null && flock.dse_per_head != null
    ? (summary.total_dse + flock.quantity * flock.dse_per_head) / ha : null
  return {
    summary, limits, current, projected, days: restDays(summary.last_grazed_at, props.today),
    tone: stockingTierTone(projected, limits),
  }
})
const canConfirm = computed(() => !props.busy && !!selectedFlock.value && !!props.flockId && !!props.toZoneId &&
  (!dispatch.value || (!!assignee.value && !!planned.value)))

function confirm() {
  if (!canConfirm.value) return
  emit('confirm', dispatch.value ? { assignee_user_id: assignee.value!, planned_date: planned.value } : null)
}

function handleKeydown(e: KeyboardEvent) {
  if (!props.show || e.isComposing) return
  if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) {
    if (canConfirm.value) {
      e.preventDefault()
      confirm()
    }
    return
  }
  if (e.key === 'Enter' && !e.shiftKey && !e.altKey) {
    const active = document.activeElement
    const isEditable =
      active instanceof HTMLInputElement ||
      active instanceof HTMLTextAreaElement ||
      active instanceof HTMLSelectElement ||
      (active instanceof HTMLElement && active.isContentEditable)
    const isSelectOpen = Boolean(document.querySelector('.n-select-menu:not([style*="display: none"])'))
    if (!isEditable && !(active instanceof HTMLButtonElement) && !isSelectOpen && canConfirm.value) {
      e.preventDefault()
      confirm()
    }
  }
}

onMounted(() => {
  window.addEventListener('keydown', handleKeydown)
})

onUnmounted(() => {
  window.removeEventListener('keydown', handleKeydown)
})
</script>

<template>
  <NModal
    :show="show"
    mask-closable
    :close-on-esc="false"
    @update:show="v => { if (!v && !busy) emit('cancel') }"
  >
    <div
      role="dialog"
      aria-modal="true"
      class="panel-dialog transfer-confirm-modal"
      :style="{ width: 'min(480px, 92vw)', maxWidth: '92vw' }"
      data-testid="map-transfer-confirm-modal"
      :aria-label="t('mapTransferConfirmTitle')"
    >
      <header class="tcm__head">
        <h2>{{ t('mapTransferConfirmTitle') }}</h2>
        <NButton
          quaternary
          circle
          size="small"
          class="tcm__close-btn"
          :disabled="busy"
          data-testid="map-transfer-close-btn"
          :aria-label="t('close')"
          @click="emit('cancel')"
        >
          <template #icon><IconGlyph name="close" :size="16" /></template>
        </NButton>
      </header>

      <div class="tcm__body">
        <div v-if="pending" class="advisory" data-testid="map-move-pending">{{ t('mapMoveDuplicate', { zone: pending }) }}</div>
        <div v-if="canDispatch" class="tcm__actions">
          <NButton v-for="mode in [false, true]" :key="String(mode)" :disabled="busy" :aria-pressed="dispatch === mode"
            :type="dispatch === mode ? 'primary' : 'default'" :data-testid="mode ? 'map-move-dispatch' : 'map-move-now'"
            @click="dispatch = mode">{{ t(mode ? 'mapMoveDispatch' : 'mapMoveNow') }}</NButton>
        </div>
        <div class="tcm__route">
          <div class="tcm__origin" data-testid="map-transfer-origin-zone">
            <span
              v-if="fromZone"
              class="zone-dot"
              :style="{ background: zoneColors[fromZone.id] ?? '#F39A50' }"
            />
            <strong>{{ fromZone?.name ?? '—' }}</strong>
          </div>
          <span class="tcm__arrow" aria-hidden="true">
            <IconGlyph name="arrowRight" :size="16" />
          </span>
          <div class="tcm__target">
            <NSelect
              :value="toZoneId"
              size="medium"
              filterable
              :options="targetZoneOptions" :render-option="optionId"
              :placeholder="t('mapTransferSelectZone')"
              :disabled="busy"
              data-testid="map-transfer-target-select"
              @update:value="v => emit('update:toZoneId', v)"
            />
          </div>
        </div>

        <!-- Flock Selector / Single Read-only Display -->
        <div class="tcm__field">
          <label class="tcm__label">{{ t('mapTransferFlockLabel') }}</label>
          <NSelect
            v-if="flockOptions.length > 1"
            :value="flockId"
            size="medium"
            filterable
            :options="flockOptions" :render-option="optionId"
            :disabled="busy"
            data-testid="map-transfer-flock-select"
            @update:value="v => emit('update:flockId', v)"
          />
          <div
            v-else-if="flockOptions.length === 1"
            class="tcm__single-flock"
            data-testid="map-transfer-single-flock"
          >
            <IconGlyph name="sheep" :size="16" class="tcm__sheep-icon" />
            <span>{{ flockOptions[0].label }}</span>
          </div>
        </div>

        <section v-if="assessment" class="assessment" data-testid="map-move-assessment">
          <strong>{{ t('mapAssess') }}</strong>
          <div :class="{ advisory: ['warning','danger'].includes(assessment.tone) }" data-testid="map-move-density">
            {{ assessment.current?.toFixed(1) ?? '—' }} → {{ assessment.projected?.toFixed(1) ?? '—' }} DSE/ha
            · {{ t('mapLimit', { n: assessment.limits.max }) }}
            <b v-if="assessment.tone === 'danger'">{{ t('mapHighDensity') }}</b>
          </div>
          <small v-if="!assessment.summary.target_dse_per_ha">{{ t('mapLimitHint') }}</small>
          <span>{{ assessment.summary.total_head > 0 ? t('mapGrazing', { n: assessment.summary.total_head })
            : assessment.days == null ? t('mapRestUnknown') : t('mapRestDays', { n: assessment.days }) }}</span>
          <div v-if="assessment.summary.zone_withholding_until" class="advisory" data-testid="map-zone-whp">
            {{ t('mapZoneWhp', { date: assessment.summary.zone_withholding_until }) }}
          </div>
          <div v-if="selectedFlock?.in_withholding && assessment.summary.flocks.length" class="advisory" data-testid="map-mixing">
            {{ t('mapMixing') }}
          </div>
        </section>
        <div
          v-if="selectedFlock?.in_withholding"
          class="tcm__whp-warning"
          role="alert"
          data-testid="map-transfer-whp-warning"
        >
          <WithholdingBadge :until="selectedFlock.withholding_until ?? null" />
          <span>
            {{
              t('mapTransferWhpWarning', {
                date: formatDisplayDate(selectedFlock.withholding_until ?? null, locale),
              })
            }}
          </span>
        </div>

        <div v-if="dispatch" class="schedule">
          <div class="tcm__field">
            <label class="tcm__label">{{ t('taskAssignee') }}</label>
            <NSelect v-model:value="assignee" :options="people" :render-option="optionId" :disabled="busy" data-testid="map-move-assignee" />
          </div>
          <div class="tcm__field">
            <label class="tcm__label">{{ t('plannedDate') }}</label>
            <NDatePicker v-model:formatted-value="planned" type="date" value-format="yyyy-MM-dd" :format="datePickerFormat(locale)"
              :disabled="busy" data-testid="map-move-date" />
          </div>
        </div>
        <div class="tcm__field">
          <label class="tcm__label">{{ t('notes') }}</label>
          <NInput
            :value="notes"
            type="textarea"
            :rows="2"
            clearable
            :maxlength="200"
            :disabled="busy"
            :placeholder="t('mapTransferNotesPlaceholder')"
            :input-props="inputTestAttrs('map-transfer-notes-input', { 'aria-label': t('notes') })"
            @update:value="v => emit('update:notes', v)"
          />
        </div>

        <!-- Error Banner -->
        <p v-if="error" role="alert" class="alert tcm__error" data-testid="map-transfer-error">
          {{ t(error) }}
        </p>
      </div>

      <footer class="tcm__foot">
        <span class="tcm__shortcut">{{ t('mapTransferShortcutHint') }}</span>
        <div class="tcm__actions">
          <NButton
            class="tcm__action-btn"
            :disabled="busy"
            data-testid="map-transfer-cancel-btn"
            @click="emit('cancel')"
          >
            {{ t('cancel') }}
          </NButton>
          <NButton
            type="primary"
            class="tcm__action-btn"
            :loading="busy"
            :disabled="!canConfirm"
            data-testid="map-transfer-confirm-btn"
            @click="confirm()"
          >
            {{ t(dispatch ? 'mapMoveDispatch' : 'mapTransferConfirmBtn') }}
          </NButton>
        </div>
      </footer>
    </div>
  </NModal>
</template>

<style scoped>
.panel-dialog.transfer-confirm-modal {
  width: min(480px, 92vw);
  max-width: 92vw;
  border-radius: var(--radius-card);
  background: var(--bg-elevated);
  border: 1px solid var(--border-default);
  box-shadow: var(--shadow-modal);
  overflow: hidden;
}
.tcm__head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 16px 20px 14px;
  border-bottom: 1px solid var(--border-hairline);
}
.tcm__head h2 {
  margin: 0;
  font-size: 16.5px;
  font-weight: 700;
  color: var(--ink);
}
.tcm__close-btn {
  min-width: 40px;
  min-height: 40px;
}
.schedule { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 10px; }
.assessment { display: grid; gap: 5px; font-size: 13px; padding: 12px; border-radius: var(--radius-card); background: var(--nav); }
.assessment small { color: var(--text-secondary); }
.advisory { background: var(--warning-bg); color: var(--warning); border-radius: 6px; padding: 5px 8px; font-size: 13px; }
.tcm__body {
  max-height: calc(95dvh - 148px);
  overflow: auto;
  padding: 18px 20px;
  display: flex;
  flex-direction: column;
  gap: 14px;
}
.tcm__route {
  display: grid;
  grid-template-columns: minmax(0, 1fr) auto minmax(0, 1.25fr);
  align-items: center;
  gap: 10px;
  padding: 10px 12px;
  border-radius: 10px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
}
.tcm__origin {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  min-width: 0;
  font-size: 14px;
  color: var(--ink);
}
.tcm__origin strong {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.tcm__arrow {
  display: inline-flex;
  align-items: center;
  color: var(--brand-accent);
}
.tcm__target {
  min-width: 0;
}
.tcm__field {
  display: flex;
  flex-direction: column;
  gap: 6px;
}
.tcm__label {
  font-size: 12.5px;
  font-weight: 600;
  color: var(--text-secondary);
}
.tcm__single-flock {
  display: flex;
  align-items: center;
  gap: 8px;
  min-height: 40px;
  padding: 8px 12px;
  border-radius: 8px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
  font-size: 13.5px;
  font-weight: 600;
  color: var(--ink);
}
.tcm__sheep-icon {
  color: var(--brand-accent);
  flex: none;
}
.tcm__whp-warning {
  display: flex;
  align-items: flex-start;
  flex-wrap: wrap;
  gap: 8px;
  padding: 10px 12px;
  border-radius: 9px;
  background: var(--danger-bg);
  border: 1px solid var(--danger-border);
  color: var(--danger);
  font-size: 12.5px;
  line-height: 1.5;
}
.tcm__error {
  margin: 0;
  padding: 8px 10px;
  font-size: 12.5px;
}
.tcm__foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 10px;
  padding: 12px 20px;
  border-top: 1px solid var(--border-hairline);
  background: var(--nav);
}
.tcm__shortcut {
  font-size: 11.5px;
  color: var(--text-muted);
}
.tcm__actions {
  display: flex;
  align-items: center;
  gap: 8px;
  margin-left: auto;
}
.tcm__action-btn {
  min-height: 40px;
  min-width: 72px;
}
@media (pointer: coarse), (max-width: 1180px) {
  .tcm__action-btn,
  .tcm__close-btn {
    min-height: 44px;
  }
}
@media (max-width: 480px) {
  .tcm__route {
    grid-template-columns: minmax(0, 1fr);
  }
  .tcm__arrow {
    justify-content: center;
    transform: rotate(90deg);
  }
}
</style>
