<script setup lang="ts">
import { computed, h, ref, watch } from 'vue'
import { NButton, NDatePicker, NSelect, NTag, useMessage, type DataTableColumns, type DataTableCreateSummary } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { MDataTable, renderNumCell } from '../components/ui'
import IconGlyph from './IconGlyph.vue'
import {
  auFiscalYearRange,
  currentMonthRange,
  currentQuarterRange,
  datePickerFormat,
  formatDisplayDateRange,
  todayIso,
} from './date'
import { query, useAction, useRead, useRanch, type Enterprise } from './workspace'

type RangePreset = 'fy' | 'quarter' | 'month' | 'custom'

export interface ReconciliationRow {
  id: string
  name: string
  opening_head: number
  births: number
  purchases: number
  transfers_in: number
  sales: number
  deaths: number
  transfers_out: number
  adjustments: number
  closing_head: number
  check_difference: number
}

const props = defineProps<{
  enterprises: Enterprise[]
}>()

const { t, locale } = useI18n()
const { apiV2, downloadV2 } = useRanch()
const toast = useMessage()
const readState = useRead()
const exportAction = useAction()

const PRESETS: readonly RangePreset[] = ['fy', 'quarter', 'month', 'custom']

const initialFy = auFiscalYearRange(todayIso())
const preset = ref<RangePreset>('fy')
const fromDate = ref(initialFy.from)
const toDate = ref(initialFy.to)
const enterpriseId = ref<string | null>(null)
const rows = ref<ReconciliationRow[]>([])

const activeEnterprises = computed(() => props.enterprises.filter(e => e.is_active))
const enterpriseOptions = computed(() => activeEnterprises.value.map(e => ({ label: e.name, value: e.id })))
const rangeInvalid = computed(() => Boolean(fromDate.value && toDate.value && fromDate.value > toDate.value))
const canQuery = computed(() => Boolean(fromDate.value && toDate.value && !rangeInvalid.value))

function applyPreset(next: RangePreset) {
  preset.value = next
  const today = todayIso()
  if (next === 'fy') {
    const fy = auFiscalYearRange(today)
    fromDate.value = fy.from
    toDate.value = fy.to
  } else if (next === 'quarter') {
    const q = currentQuarterRange(today)
    fromDate.value = q.from
    toDate.value = q.to
  } else if (next === 'month') {
    const m = currentMonthRange(today)
    fromDate.value = m.from
    toDate.value = m.to
  }
}

function updateFromDate(val: string | null) {
  preset.value = 'custom'
  fromDate.value = val ?? ''
}

function updateToDate(val: string | null) {
  preset.value = 'custom'
  toDate.value = val ?? ''
}

function formatInt(value: number): string {
  return value.toLocaleString(locale.value, { maximumFractionDigits: 0 })
}

function formatSignedInt(value: number): string {
  if (value > 0) return `+${formatInt(value)}`
  return formatInt(value)
}

async function reload() {
  if (!canQuery.value) {
    rows.value = []
    return
  }
  const path = query('/reports/livestock-reconciliation', {
    from: fromDate.value,
    to: toDate.value,
    enterprise_id: enterpriseId.value || '',
    format: 'json',
  })
  await readState.run(async signal => {
    const result = await apiV2<ReconciliationRow[]>(path, 'GET', undefined, signal)
    if (signal.aborted) return
    rows.value = result.map(item => ({
      id: item.id,
      name: item.name,
      opening_head: Number(item.opening_head ?? 0),
      births: Number(item.births ?? 0),
      purchases: Number(item.purchases ?? 0),
      transfers_in: Number(item.transfers_in ?? 0),
      sales: Number(item.sales ?? 0),
      deaths: Number(item.deaths ?? 0),
      transfers_out: Number(item.transfers_out ?? 0),
      adjustments: Number(item.adjustments ?? 0),
      closing_head: Number(item.closing_head ?? 0),
      check_difference: Number(item.check_difference ?? 0),
    }))
  })
}

watch([fromDate, toDate, enterpriseId], () => {
  void reload()
}, { immediate: true })

const totals = computed(() => {
  const acc = {
    opening_head: 0,
    births: 0,
    purchases: 0,
    transfers_in: 0,
    sales: 0,
    deaths: 0,
    transfers_out: 0,
    adjustments: 0,
    closing_head: 0,
    check_difference: 0,
  }
  for (const row of rows.value) {
    acc.opening_head += row.opening_head
    acc.births += row.births
    acc.purchases += row.purchases
    acc.transfers_in += row.transfers_in
    acc.sales += row.sales
    acc.deaths += row.deaths
    acc.transfers_out += row.transfers_out
    acc.adjustments += row.adjustments
    acc.closing_head += row.closing_head
    acc.check_difference += row.check_difference
  }
  return acc
})

const netChange = computed(() => totals.value.closing_head - totals.value.opening_head)

async function exportCsv() {
  if (!canQuery.value) return
  await exportAction.run(async () => {
    const path = query('/reports/livestock-reconciliation', {
      from: fromDate.value,
      to: toDate.value,
      enterprise_id: enterpriseId.value || '',
      format: 'csv',
    })
    const { blob, filename } = await downloadV2(path)
    const url = URL.createObjectURL(blob)
    try {
      const link = document.createElement('a')
      link.href = url
      link.download = filename || `livestock-reconciliation-${fromDate.value}_${toDate.value}.csv`
      document.body.appendChild(link)
      link.click()
      link.remove()
    } finally {
      URL.revokeObjectURL(url)
    }
    toast.success(t('reconciliationExportSuccess'))
  })
}

const columns = computed<DataTableColumns<ReconciliationRow>>(() => [
  {
    key: 'name',
    title: t('flockName'),
    minWidth: 180,
    fixed: 'left',
    render: row => h('span', { class: 'm-cell-primary' }, row.name),
  },
  {
    key: 'opening_head',
    title: t('reconciliationOpening'),
    align: 'right',
    width: 96,
    render: row => renderNumCell(formatInt(row.opening_head)),
  },
  {
    key: 'births',
    title: t('reconciliationBirths'),
    align: 'right',
    width: 88,
    render: row =>
      renderNumCell(formatInt(row.births), {
        tone: row.births > 0 ? 'success' : 'muted',
      }),
  },
  {
    key: 'purchases',
    title: t('reconciliationPurchases'),
    align: 'right',
    width: 88,
    render: row =>
      renderNumCell(formatInt(row.purchases), {
        tone: row.purchases > 0 ? 'success' : 'muted',
      }),
  },
  {
    key: 'transfers_in',
    title: t('reconciliationTransfersIn'),
    align: 'right',
    width: 88,
    render: row =>
      renderNumCell(formatInt(row.transfers_in), {
        tone: row.transfers_in > 0 ? 'success' : 'muted',
      }),
  },
  {
    key: 'sales',
    title: t('reconciliationSales'),
    align: 'right',
    width: 88,
    render: row =>
      renderNumCell(formatInt(row.sales), {
        tone: row.sales > 0 ? 'danger' : 'muted',
      }),
  },
  {
    key: 'deaths',
    title: t('reconciliationDeaths'),
    align: 'right',
    width: 88,
    render: row =>
      renderNumCell(formatInt(row.deaths), {
        tone: row.deaths > 0 ? 'danger' : 'muted',
      }),
  },
  {
    key: 'transfers_out',
    title: t('reconciliationTransfersOut'),
    align: 'right',
    width: 88,
    render: row =>
      renderNumCell(formatInt(row.transfers_out), {
        tone: row.transfers_out > 0 ? 'danger' : 'muted',
      }),
  },
  {
    key: 'adjustments',
    title: t('reconciliationAdjustments'),
    align: 'right',
    width: 100,
    render: row =>
      renderNumCell(formatSignedInt(row.adjustments), {
        tone: row.adjustments > 0 ? 'success' : row.adjustments < 0 ? 'danger' : 'muted',
      }),
  },
  {
    key: 'closing_head',
    title: t('reconciliationClosing'),
    align: 'right',
    width: 100,
    render: row => h('strong', { class: 'm-cell-num' }, formatInt(row.closing_head)),
  },
  {
    key: 'check_difference',
    title: t('reconciliationCheckDiff'),
    align: 'right',
    width: 82,
    render: row =>
      renderNumCell(formatInt(row.check_difference), {
        tone: row.check_difference === 0 ? 'muted' : 'danger',
      }),
  },
])

const summary: DataTableCreateSummary<ReconciliationRow> = () => ({
  name: {
    value: h('strong', { 'data-testid': 'reconciliation-summary-label' }, t('reconciliationTotal')),
  },
  opening_head: {
    value: h('strong', { class: 'm-cell-num', 'data-testid': 'reconciliation-summary-opening' }, formatInt(totals.value.opening_head)),
  },
  births: {
    value: h('strong', { class: 'm-cell-num', 'data-testid': 'reconciliation-summary-births' }, formatInt(totals.value.births)),
  },
  purchases: {
    value: h('strong', { class: 'm-cell-num', 'data-testid': 'reconciliation-summary-purchases' }, formatInt(totals.value.purchases)),
  },
  transfers_in: {
    value: h('strong', { class: 'm-cell-num', 'data-testid': 'reconciliation-summary-transfers-in' }, formatInt(totals.value.transfers_in)),
  },
  sales: {
    value: h('strong', { class: 'm-cell-num', 'data-testid': 'reconciliation-summary-sales' }, formatInt(totals.value.sales)),
  },
  deaths: {
    value: h('strong', { class: 'm-cell-num', 'data-testid': 'reconciliation-summary-deaths' }, formatInt(totals.value.deaths)),
  },
  transfers_out: {
    value: h('strong', { class: 'm-cell-num', 'data-testid': 'reconciliation-summary-transfers-out' }, formatInt(totals.value.transfers_out)),
  },
  adjustments: {
    value: h('strong', { class: 'm-cell-num', 'data-testid': 'reconciliation-summary-adjustments' }, formatSignedInt(totals.value.adjustments)),
  },
  closing_head: {
    value: h('strong', { class: 'm-cell-num', 'data-testid': 'reconciliation-summary-closing' }, formatInt(totals.value.closing_head)),
  },
  check_difference: {
    value: h('strong', { class: 'm-cell-num', 'data-testid': 'reconciliation-summary-check' }, formatInt(totals.value.check_difference)),
  },
})

defineExpose({ reload })
</script>

<template>
  <div class="recon-root" data-testid="livestock-reconciliation-panel">
    <!-- Top Summary Strip -->
    <section class="recon-kpi-strip" aria-label="Reconciliation summary">
      <div class="recon-kpi" data-testid="reconciliation-kpi-opening">
        <span>{{ t('reconciliationOpeningTotal') }}</span>
        <strong>{{ formatInt(totals.opening_head) }}</strong>
      </div>
      <div class="recon-kpi" data-testid="reconciliation-kpi-net">
        <span>{{ t('reconciliationNetChange') }}</span>
        <strong :class="netChange > 0 ? 'is-success' : netChange < 0 ? 'is-danger' : ''">
          {{ formatSignedInt(netChange) }}
        </strong>
      </div>
      <div class="recon-kpi" data-testid="reconciliation-kpi-closing">
        <span>{{ t('reconciliationClosingTotal') }}</span>
        <strong>{{ formatInt(totals.closing_head) }}</strong>
      </div>
      <div class="recon-kpi" data-testid="reconciliation-kpi-check">
        <span>{{ t('reconciliationCheckStatus') }}</span>
        <NTag
          size="small"
          round
          :bordered="false"
          :type="totals.check_difference === 0 ? 'success' : 'error'"
        >
          {{
            totals.check_difference === 0
              ? t('reconciliationBalanced')
              : t('reconciliationImbalanced', { n: totals.check_difference })
          }}
        </NTag>
      </div>
    </section>

    <section class="m-surface-card recon-card">
      <div class="recon-toolbar">
        <div class="recon-controls">
          <div class="preset-toggle" role="group" :aria-label="t('reconciliationPreset_fy')">
            <button
              v-for="item in PRESETS"
              :key="item"
              type="button"
              class="preset-toggle__btn"
              :class="{ 'is-active': preset === item }"
              :aria-pressed="preset === item"
              :data-testid="'reconciliation-preset-' + item"
              @click="applyPreset(item)"
            >
              {{ t('reconciliationPreset_' + item) }}
            </button>
          </div>

          <div class="recon-dates">
            <NDatePicker
              :key="'recon-from-' + locale"
              :formatted-value="fromDate || null"
              type="date"
              value-format="yyyy-MM-dd"
              :format="datePickerFormat(locale)"
              class="recon-date-picker"
              :placeholder="t('reconciliationFrom')"
              data-testid="reconciliation-from-picker"
              @update:formatted-value="updateFromDate"
            />
            <span class="recon-date-sep" aria-hidden="true">–</span>
            <NDatePicker
              :key="'recon-to-' + locale"
              :formatted-value="toDate || null"
              type="date"
              value-format="yyyy-MM-dd"
              :format="datePickerFormat(locale)"
              class="recon-date-picker"
              :placeholder="t('reconciliationTo')"
              data-testid="reconciliation-to-picker"
              @update:formatted-value="updateToDate"
            />
          </div>

          <NSelect
            v-model:value="enterpriseId"
            clearable
            filterable
            :options="enterpriseOptions"
            :placeholder="t('financeAllEnterprises')"
            data-testid="reconciliation-enterprise-filter"
            :aria-label="t('enterprise')"
          />
        </div>

        <div class="recon-toolbar-end">
          <NButton
            type="primary"
            :loading="exportAction.busy.value"
            :disabled="!canQuery || readState.busy.value"
            data-testid="reconciliation-export-csv-btn"
            @click="exportCsv"
          >
            <template #icon><IconGlyph name="download" /></template>
            {{ t('reconciliationExportCsv') }}
          </NButton>
        </div>
      </div>

      <div class="recon-period-meta">
        <span class="recon-range-pill" data-testid="reconciliation-range-display">
          {{ formatDisplayDateRange(fromDate, toDate, locale) }}
        </span>
        <span v-if="rangeInvalid" class="recon-range-error" role="alert" data-testid="reconciliation-range-error">
          {{ t('reconciliationInvalidRange') }}
        </span>
      </div>

      <p v-if="readState.error.value || exportAction.error.value" class="alert recon-alert" role="alert">
        {{ t(readState.error.value || exportAction.error.value) }}
      </p>

      <MDataTable
        :columns="columns"
        :data="rows"
        :row-key="row => row.id"
        :row-props="row => ({ 'data-testid': 'reconciliation-row-' + row.id })"
        :loading="readState.busy.value"
        :filtered="!!enterpriseId"
        empty-label="reconciliationEmpty"
        empty-icon="flocks"
        :summary="summary"
        summary-placement="bottom"
        :scroll-x="1040"
        size="small"
        @clear="enterpriseId = null"
      />

      <p class="recon-footnote">{{ t('reconciliationFormulaNote') }}</p>
    </section>
  </div>
</template>

<style scoped>
.recon-root {
  display: grid;
  gap: 16px;
}
.recon-kpi-strip {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  gap: 12px;
}
.recon-kpi {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: 6px;
  padding: 14px 18px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
}
.recon-kpi span {
  font-size: 12.5px;
  font-weight: 550;
  color: var(--text-secondary);
}
.recon-kpi strong {
  font-size: 24px;
  line-height: 1.2;
  font-weight: 700;
  color: var(--ink);
  font-variant-numeric: tabular-nums;
}
.recon-kpi strong.is-success { color: var(--success); }
.recon-kpi strong.is-danger { color: var(--danger); }

.recon-card {
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
  padding: 20px 22px;
  display: grid;
  gap: 14px;
  min-width: 0;
}
.recon-toolbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-wrap: wrap;
}
.recon-controls {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
  flex: 1;
  min-width: 0;
}
.recon-controls :deep(.n-select) {
  width: 176px;
  max-width: 100%;
}
.preset-toggle {
  display: inline-flex;
  padding: 3px;
  border-radius: 9px;
  background: var(--bg-subtle);
  border: 1px solid var(--border-hairline);
  flex-wrap: wrap;
}
.preset-toggle__btn {
  border: 0;
  background: transparent;
  color: var(--text-secondary);
  font-size: 12.5px;
  font-weight: 550;
  padding: 5px 11px;
  border-radius: 6px;
  cursor: pointer;
  transition: background-color 0.14s ease, color 0.14s ease;
}
.preset-toggle__btn.is-active {
  background: var(--bg-surface);
  color: var(--ink);
  box-shadow: 0 1px 2px rgba(28, 25, 23, 0.08);
}
.recon-dates {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}
.recon-date-picker {
  width: 144px;
}
.recon-date-sep {
  color: var(--text-muted);
}
.recon-toolbar-end {
  display: flex;
  align-items: center;
  gap: 8px;
}
.recon-period-meta {
  display: flex;
  align-items: center;
  gap: 12px;
  flex-wrap: wrap;
}
.recon-range-pill {
  display: inline-flex;
  align-items: center;
  padding: 3px 10px;
  border-radius: 999px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
  font-size: 12.5px;
  font-weight: 600;
  color: var(--text-secondary);
  font-variant-numeric: tabular-nums;
}
.recon-range-error {
  font-size: 12.5px;
  color: var(--danger);
  font-weight: 550;
}
.recon-alert {
  margin: 0;
}
.recon-footnote {
  margin: 0;
  font-size: 12.5px;
  color: var(--text-muted);
}

@media (max-width: 960px) {
  .recon-kpi-strip {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}
@media (max-width: 640px) {
  .recon-card {
    padding: 16px;
  }
  .recon-date-picker {
    width: 130px;
  }
}
</style>
