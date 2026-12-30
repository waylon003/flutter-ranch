<script setup lang="ts">
import { NInput } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { MConfirmModal, inputTestAttrs } from '../components/ui'
import WithholdingBadge from './WithholdingBadge.vue'
import { formatDisplayDate } from './date'
import type { Flock } from './workspace'

defineProps<{
  prefix: 'livestock' | 'zone'
  flock?: Flock | null
  until?: string | null
  notes: string
  show: boolean
  busy: boolean
  error: string
}>()
const emit = defineEmits<{
  'update:notes': [value: string]
  cancel: []
  confirm: []
}>()
const { t, locale } = useI18n()
</script>

<template>
  <div
    class="whp-inline-warning span-all"
    role="alert"
    :data-testid="prefix === 'zone' ? 'quick-movement-whp-banner' : 'movement-whp-banner'"
  >
    <WithholdingBadge :until="until" />
    <span>{{ t('whpSaleWarnInline', { date: formatDisplayDate(until, locale) }) }}</span>
  </div>
  <MConfirmModal
    :show="show"
    :title="t('whpSaleWarnTitle')"
    :subject="flock ? `${flock.name} · ${flock.number}` : ''"
    :description="t('whpSaleWarnDesc', { date: formatDisplayDate(until, locale) })"
    action="whpSaleConfirmAction"
    danger
    :busy="busy"
    :disabled="!notes.trim()"
    :error="error"
    :confirm-test-id="prefix + '-sale-whp-confirm-btn'"
    :cancel-test-id="prefix + '-sale-whp-cancel-btn'"
    @cancel="emit('cancel')"
    @confirm="emit('confirm')"
  >
    <div class="whp-modal-callout" :data-testid="prefix + '-sale-whp-modal'">
      <WithholdingBadge :until="until" />
      <label :for="prefix + '-sale-whp-reason'">{{ t('whpSaleReason') }}</label>
      <NInput
        :value="notes"
        type="textarea"
        :rows="3"
        :maxlength="prefix === 'zone' ? 255 : 2000"
        :disabled="busy"
        :input-props="inputTestAttrs(prefix + '-sale-whp-reason-input', { id: prefix + '-sale-whp-reason', required: true })"
        @update:value="emit('update:notes', $event)"
      />
    </div>
  </MConfirmModal>
</template>

<style scoped>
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
  display: grid;
  justify-items: start;
  gap: 8px;
}
</style>
