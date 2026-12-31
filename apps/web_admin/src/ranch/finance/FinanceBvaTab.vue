<script setup lang="ts">
import { computed, h, ref, watch } from 'vue'
import { NButton, NSkeleton, NSwitch, NTag, useThemeVars, type DataTableColumns, type DataTableCreateSummary } from 'naive-ui'
import type { EChartsCoreOption } from 'echarts/core'
import { useI18n } from 'vue-i18n'
import { useThemeMode } from '../../styles/themeMode'
import { token } from '../../styles/theme'
import Choice from '../../Choice.vue'
import { MDataTable, renderNumCell } from '../../components/ui'
import IconGlyph from '../IconGlyph.vue'
import WorkspaceChart from '../WorkspaceChart.vue'
import {
  ALL_SECTIONS,
  NON_SENSITIVE_SECTIONS,
  formatMoney,
  formatMonthLabel,
  formatSignedMoney,
  roundHalfUp2,
  sectionVariance,
  saveCsv,
  toNumber,
  type BudgetPlan,
  type FinanceSection,
  type OperatingBvaReport,
} from '../finance'
import { query, useAction, useRanch, type Enterprise } from '../workspace'

interface BvaRow {
  section: FinanceSection
  budget: number
  actual: number
  variance: number
  ratio: number
  favourable: boolean
}

const props = defineProps<{
  plans: BudgetPlan[]
  enterprises: Enterprise[]
  selectedPlanId: string
  hasAccounts: boolean
  canOperate: boolean
  canSeeSensitive: boolean
}>()

const emit = defineEmits<{
  'update:selectedPlanId': [id: string]
  createPlan: []
}>()

const { t, locale } = useI18n()
const themeVars = useThemeVars()
const { isDark, accentPreset } = useThemeMode()
const { api, download } = useRanch()
const exportAction = useAction()
const { busy, error, run } = useAction()

const enterpriseFilter = ref('')
const cashOnly = ref(false)
const report = ref<OperatingBvaReport | null>(null)

const activePlan = computed(() => props.plans.find(p => p.id === props.selectedPlanId) ?? props.plans[0] ?? null)
const currency = computed(() => activePlan.value?.currency || 'AUD')
const visibleSections = computed<readonly FinanceSection[]>(() =>
  props.canSeeSensitive ? ALL_SECTIONS : NON_SENSITIVE_SECTIONS,
)
const activeEnterprises = computed(() => props.enterprises.filter(e => e.is_active))
const planOptions = computed(() => props.plans.map(p => ({ id: p.id, name: p.name })))

const filters = computed(() => ({
  plan_id: activePlan.value?.id ?? '',
  enterprise_id: enterpriseFilter.value,
  cash_only: cashOnly.value ? 'true' : '',
}))

async function loadReport() {
  if (busy.value) return
  const current = filters.value
  if (!current.plan_id) {
    report.value = null
    return
  }
  await run(async () => {
    const result = await api<OperatingBvaReport>(query('/finance/reports/operating-bva', current))
    if (current === filters.value) report.value = result
  })
  if (current !== filters.value) void loadReport()
}

function exportBva() {
  void exportAction.run(async () => {
    saveCsv(await download(query('/finance/exports/bva', filters.value)))
  })
}

watch(
  [() => activePlan.value?.id, enterpriseFilter, cashOnly],
  () => {
    void loadReport()
  },
  { immediate: true },
)

const rows = computed<BvaRow[]>(() => {
  if (!report.value) return []
  return visibleSections.value.map(section => {
    const budget = roundHalfUp2(toNumber(report.value!.budget?.[section]))
    const actual = roundHalfUp2(toNumber(report.value!.actual?.[section]))
    const variance = sectionVariance(section, budget, actual)
    const ratio = budget > 0 ? Math.round((actual / budget) * 100) : actual > 0 ? 100 : 0
    return {
      section,
      budget,
      actual,
      variance,
      ratio,
      favourable: variance >= 0,
    }
  })
})

const incomeRow = computed(() => rows.value.find(r => r.section === 'INCOME'))
const costRows = computed(() => rows.value.filter(r => r.section !== 'INCOME'))
const totalCostBudget = computed(() => roundHalfUp2(costRows.value.reduce((s, r) => s + r.budget, 0)))
const totalCostActual = computed(() => roundHalfUp2(costRows.value.reduce((s, r) => s + r.actual, 0)))
const totalCostVariance = computed(() => roundHalfUp2(totalCostBudget.value - totalCostActual.value))
const totalNetVariance = computed(() => roundHalfUp2(rows.value.reduce((s, r) => s + r.variance, 0)))
const hasOperatingNet = computed(
  () => props.canSeeSensitive && report.value !== null && report.value.operating_net !== undefined,
)
const operatingNet = computed(() => roundHalfUp2(toNumber(report.value?.operating_net)))
const budgetNet = computed(() =>
  roundHalfUp2((incomeRow.value?.budget ?? 0) - totalCostBudget.value),
)

const chartOption = computed<EChartsCoreOption>(() => {
  void isDark.value
  void accentPreset.value
  const tv = themeVars.value
  const months = report.value?.months ?? []
  const labels = months.map(m => formatMonthLabel(m.month_date))
  const costSections = visibleSections.value.filter(s => s !== 'INCOME')
  const budgetOut = months.map(m =>
    roundHalfUp2(costSections.reduce((sum, sec) => sum + toNumber(m.budget?.[sec]), 0)),
  )
  const actualOut = months.map(m =>
    roundHalfUp2(costSections.reduce((sum, sec) => sum + toNumber(m.actual?.[sec]), 0)),
  )
  const actualIn = months.map(m => roundHalfUp2(toNumber(m.actual?.INCOME)))
  const netSeries = props.canSeeSensitive
    ? months.map(m => roundHalfUp2(toNumber(m.operating_net)))
    : []

  const series: Record<string, unknown>[] = [
    {
      name: t('financeChartBudgetOut'),
      type: 'bar',
      barMaxWidth: 18,
      itemStyle: { color: isDark.value ? '#3F3F46' : '#D4D4D8', borderRadius: [4, 4, 0, 0] },
      data: budgetOut,
    },
    {
      name: t('financeChartActualOut'),
      type: 'bar',
      barMaxWidth: 18,
      itemStyle: { color: tv.primaryColorSuppl, borderRadius: [4, 4, 0, 0] },
      data: actualOut,
    },
    {
      name: t('financeChartActualIn'),
      type: 'line',
      smooth: 0.2,
      symbol: 'circle',
      symbolSize: 6,
      lineStyle: { color: tv.successColor, width: 2 },
      itemStyle: { color: tv.successColor },
      data: actualIn,
    },
  ]

  if (props.canSeeSensitive) {
    series.push({
      name: t('financeChartNet'),
      type: 'line',
      smooth: 0.2,
      symbol: 'circle',
      symbolSize: 5,
      lineStyle: { color: tv.textColor1, width: 2, type: 'dashed' },
      itemStyle: { color: tv.textColor1 },
      data: netSeries,
    })
  }

  return {
    backgroundColor: 'transparent',
    tooltip: {
      trigger: 'axis',
      backgroundColor: tv.popoverColor,
      borderColor: tv.borderColor,
      borderWidth: 1,
      textStyle: { color: tv.textColor1, fontSize: 12 },
      valueFormatter: (value: unknown) => formatMoney(Number(value ?? 0), currency.value, locale.value),
    },
    legend: {
      top: 0,
      left: 0,
      itemWidth: 12,
      itemHeight: 8,
      textStyle: { color: tv.textColor2, fontSize: 12 },
    },
    grid: { left: 12, right: 16, top: 40, bottom: 10, containLabel: true },
    xAxis: {
      type: 'category',
      data: labels,
      axisLine: { lineStyle: { color: tv.dividerColor } },
      axisTick: { show: false },
      axisLabel: { color: tv.textColor3, fontSize: 12 },
    },
    yAxis: {
      type: 'value',
      splitLine: { lineStyle: { color: token('chart-grid', tv.dividerColor) } },
      axisLabel: {
        color: tv.textColor3,
        fontSize: 11.5,
        formatter: (val: number) =>
          Math.abs(val) >= 1000 ? `${(val / 1000).toFixed(0)}k` : String(val),
      },
    },
    series,
  }
})

const SECTION_DOT: Record<FinanceSection, string> = {
  INCOME: 'var(--success)',
  DIRECT_COST: 'var(--brand-accent)',
  LABOUR: 'var(--warning)',
  OVERHEAD: 'var(--text-secondary)',
}

const columns = computed<DataTableColumns<BvaRow>>(() => [
  {
    key: 'section',
    title: t('financeAccountSection'),
    fixed: 'left',
    minWidth: 210,
    render: row =>
      h('div', { class: 'm-cell-stack' }, [
        h('div', { class: 'm-cell-head' }, [
          h('span', { class: 'bva-sec-dot', style: { backgroundColor: SECTION_DOT[row.section] } }),
          h('span', { class: 'm-cell-primary' }, t('financeSection_' + row.section)),
        ]),
        h('div', { class: 'm-cell-secondary' }, t('financeSectionHint_' + row.section)),
      ]),
  },
  {
    key: 'budget',
    title: t('financeBudgetAmount'),
    align: 'right',
    width: 150,
    render: row => renderNumCell(formatMoney(row.budget, currency.value, locale.value)),
  },
  {
    key: 'actual',
    title: t('financeActualAmount') + ' (Ex-GST)',
    align: 'right',
    width: 150,
    render: row => renderNumCell(formatMoney(row.actual, currency.value, locale.value)),
  },
  {
    key: 'variance',
    title: t('financeVarianceAmount'),
    align: 'right',
    width: 156,
    render: row =>
      renderNumCell(formatSignedMoney(row.variance, currency.value, locale.value), {
        tone: row.variance > 0.004 ? 'success' : row.variance < -0.004 ? 'danger' : 'muted',
      }),
  },
  {
    key: 'execution',
    title: t('financeExecutionBar'),
    minWidth: 200,
    render: row => {
      const clamped = Math.min(100, Math.max(0, row.ratio))
      const toneClass =
        row.variance < -0.004 ? 'is-danger' : row.variance > 0.004 ? 'is-success' : 'is-neutral'
      return h('div', { class: 'bva-bar-cell' }, [
        h('div', { class: 'bva-bar-track' }, [
          h('span', { class: ['bva-bar-fill', toneClass], style: { width: `${clamped}%` } }),
        ]),
        h('span', { class: ['bva-bar-pct', toneClass] }, `${row.ratio}%`),
      ])
    },
  },
])

const summary: DataTableCreateSummary<BvaRow> = () => {
  if (hasOperatingNet.value) {
    const netVariance = roundHalfUp2(operatingNet.value - budgetNet.value)
    return {
      section: {
        value: h('span', { class: 'bva-summary-label', 'data-testid': 'finance-bva-summary-net' }, [
          t('financeOperatingNet'),
          h('small', { class: 'bva-summary-sub' }, ` · ${t('financeExcludesValuation')}`),
        ]),
      },
      budget: {
        value: h('span', { class: 'm-cell-num' }, formatMoney(budgetNet.value, currency.value, locale.value)),
      },
      actual: {
        value: h(
          'span',
          { class: ['m-cell-num', operatingNet.value < 0 ? 'is-danger' : 'is-success'] },
          formatMoney(operatingNet.value, currency.value, locale.value),
        ),
      },
      variance: {
        value: h(
          'span',
          { class: ['m-cell-num', netVariance >= 0 ? 'is-success' : 'is-danger'] },
          formatSignedMoney(netVariance, currency.value, locale.value),
        ),
      },
      execution: {
        value: h('span', { class: 'm-cell-secondary' }, netVariance >= 0 ? t('financeFavourable') : t('financeUnfavourable')),
      },
    }
  }
  return {
    section: {
      value: h('span', { class: 'bva-summary-label', 'data-testid': 'finance-bva-summary-visible-costs' }, t('financeVisibleCostSubtotal')),
    },
    budget: {
      value: h('span', { class: 'm-cell-num' }, formatMoney(totalCostBudget.value, currency.value, locale.value)),
    },
    actual: {
      value: h('span', { class: 'm-cell-num' }, formatMoney(totalCostActual.value, currency.value, locale.value)),
    },
    variance: {
      value: h(
        'span',
        { class: ['m-cell-num', totalCostVariance.value >= 0 ? 'is-success' : 'is-danger'] },
        formatSignedMoney(totalCostVariance.value, currency.value, locale.value),
      ),
    },
    execution: {
      value: h('span', { class: 'm-cell-secondary' }, totalCostVariance.value >= 0 ? t('financeFavourable') : t('financeUnfavourable')),
    },
  }
}

defineExpose({ reload: loadReport })
</script>

<template>
  <div class="bva-root">
    <!-- Filter bar -->
    <div class="bva-filter-card">
      <div class="bva-filters">
        <Choice
          :model-value="activePlan?.id || ''"
          :items="planOptions"
          :disabled="!plans.length"
          empty="financeSelectPlan"
          data-testid="finance-bva-plan-select"
          :aria-label="t('financeSelectPlan')"
          @update:model-value="v => emit('update:selectedPlanId', v)"
        />
        <Choice
          v-model="enterpriseFilter"
          :items="activeEnterprises"
          empty="financeAllEnterprises"
          data-testid="finance-bva-enterprise-select"
          :aria-label="t('enterprise')"
        />
        <label class="bva-cash-toggle">
          <NSwitch v-model:value="cashOnly" size="small" data-testid="finance-bva-cash-only-toggle" />
          <span>{{ t('financeCashOnly') }}</span>
        </label>
      </div>
      <div class="bva-scope-badges">
        <NTag size="small" round type="info" :bordered="false" data-testid="finance-bva-tax-basis">{{ t('financeExGst') }}</NTag>
        <NTag size="small" round :bordered="false" data-testid="finance-bva-excludes-valuation-badge">
          {{ t('financeExcludesValuation') }}
        </NTag>
        <NButton data-testid="finance-bva-export-btn" :loading="exportAction.busy.value"
          :disabled="busy || !activePlan || !!error" @click="exportBva">
          <template #icon><IconGlyph name="download" :size="15" /></template>
          {{ t('financeExportBva') }}
        </NButton>
      </div>
    </div>

    <p v-if="!canSeeSensitive" class="bva-privacy-banner" data-testid="finance-non-sensitive-notice">
      <IconGlyph name="lock" :size="15" />
      <span>{{ t('financeNonSensitiveNotice') }}</span>
    </p>

    <p v-if="exportAction.error.value" class="alert" role="alert">{{ t(exportAction.error.value) }}</p>
    <p v-if="error" class="alert" role="alert">{{ t(error) }}</p>

    <section v-if="!plans.length" class="m-surface-card bva-empty">
      <p v-if="!hasAccounts" class="bva-locked-hint" data-testid="finance-bva-step2-locked">
        <IconGlyph name="lock" :size="15" />
        <span>{{ t('financeStep2LockedHint') }}</span>
      </p>
      <p v-else class="muted">{{ t('financeNoPlans') }}</p>
      <NButton
        v-if="canOperate"
        :disabled="!hasAccounts"
        data-testid="finance-bva-create-plan-btn"
        @click="emit('createPlan')"
      >
        <template v-if="!hasAccounts" #icon><IconGlyph name="lock" :size="14" /></template>
        {{ t('financeCreatePlan') }}
      </NButton>
    </section>

    <template v-else>
      <!-- Bento KPI Strip -->
      <section
        class="bva-bento"
        :class="hasOperatingNet ? 'is-4col' : 'is-3col'"
        data-testid="finance-bva-kpis"
      >
        <div class="bva-kpi" data-testid="finance-kpi-income">
          <span class="bva-kpi__label">
            <span class="bva-kpi__dot is-success" />
            {{ t('financeActualIncome') }}
          </span>
          <NSkeleton v-if="busy && !report" height="32px" width="70%" :sharp="false" />
          <template v-else>
            <strong class="bva-kpi__value">{{ formatMoney(incomeRow?.actual ?? 0, currency, locale) }}</strong>
            <span class="bva-kpi__meta">
              {{ t('financeBudgetAmount') }} {{ formatMoney(incomeRow?.budget ?? 0, currency, locale) }}
            </span>
          </template>
        </div>

        <div class="bva-kpi" data-testid="finance-kpi-costs">
          <span class="bva-kpi__label">
            <span class="bva-kpi__dot is-accent" />
            {{ t(canSeeSensitive ? 'financeActualCosts' : 'financeVisibleCosts') }}
          </span>
          <NSkeleton v-if="busy && !report" height="32px" width="70%" :sharp="false" />
          <template v-else>
            <strong class="bva-kpi__value">{{ formatMoney(totalCostActual, currency, locale) }}</strong>
            <span class="bva-kpi__meta">
              {{ t('financeBudgetAmount') }} {{ formatMoney(totalCostBudget, currency, locale) }}
            </span>
          </template>
        </div>

        <div class="bva-kpi" data-testid="finance-kpi-variance">
          <span class="bva-kpi__label">
            <span class="bva-kpi__dot" :class="totalNetVariance >= 0 ? 'is-success' : 'is-danger'" />
            {{ t('financeTotalVariance') }}
          </span>
          <NSkeleton v-if="busy && !report" height="32px" width="70%" :sharp="false" />
          <template v-else>
            <strong
              class="bva-kpi__value"
              :class="totalNetVariance >= 0 ? 'is-success' : 'is-danger'"
            >
              {{ formatSignedMoney(totalNetVariance, currency, locale) }}
            </strong>
            <span class="bva-kpi__meta">
              {{ totalNetVariance >= 0 ? t('financeFavourable') : t('financeUnfavourable') }}
            </span>
          </template>
        </div>

        <div v-if="hasOperatingNet" class="bva-kpi bva-kpi--highlight" data-testid="finance-kpi-operating-net">
          <span class="bva-kpi__label">
            <span class="bva-kpi__dot is-ink" />
            {{ t('financeOperatingNet') }}
          </span>
          <NSkeleton v-if="busy && !report" height="32px" width="70%" :sharp="false" />
          <template v-else>
            <strong
              class="bva-kpi__value"
              :class="operatingNet < 0 ? 'is-danger' : 'is-success'"
            >
              {{ formatMoney(operatingNet, currency, locale) }}
            </strong>
            <span class="bva-kpi__meta">{{ t('financeExcludesValuation') }}</span>
          </template>
        </div>
      </section>

      <!-- Warm-Paper ECharts Actual vs Budget Monthly Chart -->
      <section class="m-surface-card bva-chart-card" data-testid="finance-bva-chart-card">
        <header class="bva-section-head">
          <div>
            <h2>{{ t('financeChartTitle') }}</h2>
            <p v-if="activePlan" class="bva-section-sub">
              {{ activePlan.name }} · {{ activePlan.fiscal_year_start.slice(0, 10) }} – {{ activePlan.fiscal_year_end.slice(0, 10) }}
            </p>
          </div>
        </header>
        <NSkeleton v-if="busy && !report" height="260px" :sharp="false" />
        <WorkspaceChart v-else :option="chartOption" :label="t('financeChartTitle')" />
      </section>

      <!-- Budget Execution Table with Inline Variance Bars -->
      <section class="m-surface-card bva-table-card" data-testid="finance-bva-table-card">
        <MDataTable
          :columns="columns"
          :data="rows"
          :row-key="row => row.section"
          :row-props="row => ({ 'data-testid': 'finance-bva-row-' + row.section })"
          :loading="busy"
          :summary="summary"
          :scroll-x="780"
        />
      </section>
    </template>
  </div>
</template>

<style scoped>
.bva-root {
  display: grid;
  gap: 16px;
}
.bva-filter-card {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-wrap: wrap;
  padding: 14px 18px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
}
.bva-scope-badges,
.bva-filters {
  display: flex;
  align-items: center;
  gap: 12px;
  flex-wrap: wrap;
}
.bva-filters :deep(.n-select) {
  width: 210px;
  max-width: 100%;
}
.bva-cash-toggle {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  font-size: 13.5px;
  color: var(--text-secondary);
  cursor: pointer;
}
.bva-privacy-banner {
  margin: 0;
  display: flex;
  align-items: center;
  gap: 7px;
  padding: 10px 14px;
  border-radius: 9px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
  color: var(--text-secondary);
  font-size: 13px;
}
.bva-empty {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 12px;
  padding: 48px 16px;
  text-align: center;
}
.bva-locked-hint {
  margin: 0;
  display: inline-flex;
  align-items: center;
  gap: 7px;
  font-size: 13.5px;
  color: var(--text-secondary);
}
.bva-bento {
  display: grid;
  gap: 12px;
}
.bva-bento.is-4col {
  grid-template-columns: repeat(4, minmax(0, 1fr));
}
.bva-bento.is-3col {
  grid-template-columns: repeat(3, minmax(0, 1fr));
}
.bva-kpi {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding: 18px 20px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
}
.bva-kpi--highlight {
  background: var(--bg-elevated);
  border-color: var(--border-strong);
}
.bva-kpi__label {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  font-size: 12.5px;
  font-weight: 550;
  color: var(--text-secondary);
}
.bva-kpi__dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: var(--border-strong);
}
.bva-kpi__dot.is-success { background: var(--success); }
.bva-kpi__dot.is-accent { background: var(--brand-accent); }
.bva-kpi__dot.is-danger { background: var(--danger); }
.bva-kpi__dot.is-ink { background: var(--action-primary); }
.bva-kpi__value {
  font-size: 25px;
  line-height: 1.2;
  font-weight: 700;
  color: var(--ink);
  font-variant-numeric: tabular-nums;
  letter-spacing: -0.02em;
}
.bva-kpi__value.is-success { color: var(--success); }
.bva-kpi__value.is-danger { color: var(--danger); }
.bva-kpi__meta {
  font-size: 12px;
  color: var(--text-muted);
  font-variant-numeric: tabular-nums;
}

.m-surface-card {
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
  padding: 20px 22px;
}
.bva-section-head {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  margin-bottom: 14px;
}
.bva-section-head h2 {
  margin: 0;
  font-size: 16px;
  font-weight: 650;
  color: var(--ink);
}
.bva-section-sub {
  margin: 3px 0 0;
  font-size: 12.5px;
  color: var(--text-muted);
  font-variant-numeric: tabular-nums;
}
.bva-table-card {
  padding: 12px 14px;
}

:deep(.bva-sec-dot) {
  width: 8px;
  height: 8px;
  border-radius: 50%;
  flex: none;
}
:deep(.bva-bar-cell) {
  display: flex;
  align-items: center;
  gap: 10px;
}
:deep(.bva-bar-track) {
  flex: 1;
  height: 7px;
  border-radius: 999px;
  background: var(--neutral-bg);
  overflow: hidden;
  min-width: 80px;
}
:deep(.bva-bar-fill) {
  display: block;
  height: 100%;
  border-radius: 999px;
  transition: width 0.25s ease;
}
:deep(.bva-bar-fill.is-success) { background: var(--success); }
:deep(.bva-bar-fill.is-danger) { background: var(--danger); }
:deep(.bva-bar-fill.is-neutral) { background: var(--chart-slate); }
:deep(.bva-bar-pct) {
  width: 44px;
  text-align: right;
  font-size: 12.5px;
  font-weight: 600;
  font-variant-numeric: tabular-nums;
  color: var(--text-secondary);
}
:deep(.bva-bar-pct.is-success) { color: var(--success); }
:deep(.bva-bar-pct.is-danger) { color: var(--danger); }
:deep(.bva-summary-label) {
  font-weight: 650;
  color: var(--ink);
}
:deep(.bva-summary-sub) {
  font-weight: 400;
  color: var(--text-muted);
}

@media (max-width: 1080px) {
  .bva-bento.is-4col,
  .bva-bento.is-3col {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}
@media (max-width: 640px) {
  .bva-bento.is-4col,
  .bva-bento.is-3col {
    grid-template-columns: minmax(0, 1fr);
  }
}
</style>
