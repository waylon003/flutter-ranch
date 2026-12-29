<script setup lang="ts">
import { computed, reactive, ref } from 'vue'
import { NButton, NCheckbox, NDatePicker, NForm, NFormItem, NTag, useMessage } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import Choice from '../../Choice.vue'
import { MFormDrawer } from '../../components/ui'
import { datePickerFormat } from '../date'
import { formatMoney, saveCsv, type ExportBatch } from '../finance'
import { query, useAction, useRanch, type Enterprise, type Page } from '../workspace'

const props = defineProps<{ enterprises: Enterprise[]; canOperate: boolean; canSeeSensitive: boolean }>()
const emit = defineEmits<{ changed: [] }>()
const { t, locale } = useI18n()
const { api, download } = useRanch()
const { busy, error, run } = useAction()
const toast = useMessage()
const visible = ref(false)
const historyOpen = ref(false)
const batches = ref<ExportBatch[]>([])
const next = ref<string | null>(null)
const defaults = () => ({
  format: 'GENERAL_CSV',
  date_from: null as string | null,
  date_to: null as string | null,
  enterprise_id: '',
  confirmed: true,
  only_unexported: true,
  mark_exported: props.canOperate,
})
const form = reactive(defaults())
const badDates = computed(() => !!(form.date_from && form.date_to && form.date_from > form.date_to))

function open(enterprise: string) {
  Object.assign(form, defaults(), { enterprise_id: enterprise })
  historyOpen.value = false
  error.value = ''
  visible.value = true
}

async function loadHistory(cursor = '') {
  const page = await api<Page<ExportBatch>>(query('/finance/export-batches', { cursor, limit: '10' }))
  batches.value = cursor ? batches.value.concat(page.items) : page.items
  next.value = page.next_cursor
}

function toggleHistory() {
  historyOpen.value = !historyOpen.value
  if (historyOpen.value) {
    batches.value = []
    next.value = null
    void run(() => loadHistory())
  }
}

function submit() {
  if (badDates.value) return
  void run(async () => {
    saveCsv(await download('/finance/exports/transactions', undefined, {
      format: form.format,
      date_from: form.date_from || undefined,
      date_to: form.date_to || undefined,
      enterprise_id: form.enterprise_id || undefined,
      status: form.confirmed ? 'CONFIRMED' : 'ALL',
      only_unexported: form.only_unexported,
      mark_exported: props.canOperate && form.mark_exported,
    }))
    visible.value = false
    emit('changed')
  })
}

function revert(batch: ExportBatch) {
  void run(async () => {
    const result = await api<ExportBatch>('/finance/export-batches/' + batch.id + '/revert', 'POST')
    batch.reverted_at = result.reverted_at
    toast.success(t('financeReverted'))
    emit('changed')
  })
}

defineExpose({ open })
</script>

<template>
  <MFormDrawer :show="visible" :title="t('financeExport')" wide :busy="busy" :error="error"
    :dirty="false" :disabled="badDates" action="download" submit-test-id="finance-export-submit-btn"
    close-test-id="finance-export-close-btn" cancel-test-id="finance-export-cancel-btn"
    @cancel="visible = false" @submit="submit">
    <div class="export-stack">
      <p v-if="!canSeeSensitive" class="notice" data-testid="finance-export-privacy">{{ t('financeExportPrivate') }}</p>
      <NForm label-placement="top" :show-feedback="false" class="m-form-grid" @submit.prevent="submit">
        <NFormItem :label="t('financeExportFormat')">
          <Choice v-model="form.format" :items="['GENERAL_CSV', 'XERO_CSV']" prefix="financeFormat_" data-testid="finance-export-format-select" />
        </NFormItem>
        <NFormItem :label="t('enterprise')">
          <Choice v-model="form.enterprise_id" :items="enterprises" empty="financeAllEnterprises" data-testid="finance-export-enterprise-select" />
        </NFormItem>
        <NFormItem :label="t('financeExportFrom')">
          <NDatePicker v-model:formatted-value="form.date_from" type="date" clearable value-format="yyyy-MM-dd"
            :format="datePickerFormat(locale)" data-testid="finance-export-from-input" />
        </NFormItem>
        <NFormItem :label="t('financeExportTo')">
          <NDatePicker v-model:formatted-value="form.date_to" type="date" clearable value-format="yyyy-MM-dd"
            :format="datePickerFormat(locale)" data-testid="finance-export-to-input" />
        </NFormItem>
      </NForm>
      <p v-if="badDates" role="alert" class="alert">{{ t('financeExportBadDates') }}</p>
      <p v-if="form.format === 'XERO_CSV'" class="notice">{{ t('financeExportXeroNote') }}</p>
      <div class="checks">
        <NCheckbox v-model:checked="form.confirmed" data-testid="finance-export-confirmed">{{ t('financeExportConfirmed') }}</NCheckbox>
        <NCheckbox v-model:checked="form.only_unexported" data-testid="finance-export-new">{{ t('financeExportNew') }}</NCheckbox>
        <NCheckbox v-model:checked="form.mark_exported" :disabled="!canOperate" data-testid="finance-export-mark">{{ t('financeExportMark') }}</NCheckbox>
      </div>
      <p v-if="!form.only_unexported" class="notice">{{ t('financeExportWarning') }}</p>
      <p v-if="!form.confirmed && form.mark_exported" class="notice">{{ t('financeExportLocked') }}</p>
      <NButton :disabled="busy" data-testid="finance-export-history-btn" :aria-expanded="historyOpen" @click="toggleHistory">
        {{ t('financeExportHistory') }} {{ historyOpen ? '▴' : '▾' }}
      </NButton>
      <section v-if="historyOpen" data-testid="finance-export-history">
        <p v-if="!busy && !batches.length" class="muted">{{ t('noResults') }}</p>
        <p v-if="canOperate && batches.length" class="muted">{{ t('financeRevertHint') }}</p>
        <div v-for="batch in batches" :key="batch.id" class="batch" :data-testid="'finance-batch-row-' + batch.id">
          <div>
            <strong>{{ t('financeFormat_' + batch.format) }} · {{ t('financeBatchRows', { count: batch.row_count }) }}</strong>
            <div class="muted">{{ new Date(batch.created_at).toLocaleString(locale) }} · {{ t('financeBatchLabel') }} <span :title="batch.id">#{{ batch.id.slice(0, 8) }}</span></div>
            <div v-if="batch.format !== 'BVA_CSV'">
              {{ t('financeGross') }} {{ formatMoney(batch.total_gross, 'AUD', locale) }} · GST {{ formatMoney(batch.total_gst, 'AUD', locale) }}
            </div>
          </div>
          <NButton v-if="canOperate && batch.marked_exported && !batch.reverted_at" size="small" :disabled="busy"
            :data-testid="'finance-batch-revert-' + batch.id" @click="revert(batch)">{{ t('financeRevert') }}</NButton>
          <NTag v-else size="small">{{ t(batch.reverted_at ? 'financeReverted' : batch.marked_exported ? 'financeExport_exported' : 'financeUnmarked') }}</NTag>
        </div>
        <NButton v-if="next" :disabled="busy" data-testid="finance-batch-more-btn" @click="run(() => loadHistory(next || ''))">{{ t('loadMore') }}</NButton>
      </section>
    </div>
  </MFormDrawer>
</template>

<style scoped>
.export-stack { display: grid; gap: 18px; }
.checks, .batch { display: flex; align-items: center; flex-wrap: wrap; gap: 12px; }
.batch { justify-content: space-between; border-top: 1px solid var(--border-hairline); padding: 14px 0; font-variant-numeric: tabular-nums; }
.notice { border-left: 3px solid var(--warning); padding-left: 12px; margin: 0; }
.muted { color: var(--text-muted); font-size: 13px; line-height: 1.6; }
</style>
