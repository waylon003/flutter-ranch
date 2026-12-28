<script setup lang="ts">
import { computed, onMounted, onUnmounted } from 'vue'
import { NButton, NInput, NModal, NSelect } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { inputTestAttrs } from '../../components/ui'
import IconGlyph from '../IconGlyph.vue'
import WithholdingBadge from '../WithholdingBadge.vue'
import { formatDisplayDate } from '../date'
import type { Zone } from '../workspace'
import type { MapSummaryFlock } from './types'

const props = defineProps<{
  show: boolean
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
  confirm: []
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
  return props.sourceFlocks.find(f => f.id === props.flockId) ?? props.sourceFlocks[0]
})

const canConfirm = computed(() => !props.busy && Boolean(props.flockId) && Boolean(props.toZoneId))

function handleKeydown(e: KeyboardEvent) {
  if (!props.show || e.isComposing) return
  if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) {
    if (canConfirm.value) {
      e.preventDefault()
      emit('confirm')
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
    if (!isEditable && !isSelectOpen && canConfirm.value) {
      e.preventDefault()
      emit('confirm')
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
      v-if="show"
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
        <!-- Route Header: Origin -> Target -->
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
              :options="targetZoneOptions"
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
            :options="flockOptions"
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

        <!-- Withholding Period Compliance Warning -->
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

        <!-- Notes Input -->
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
            @click="emit('confirm')"
          >
            {{ t('mapTransferConfirmBtn') }}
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
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  box-shadow: 0 24px 60px rgba(15, 23, 42, 0.22);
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
.tcm__body {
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
  border: 1px solid rgba(194, 53, 43, 0.34);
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
