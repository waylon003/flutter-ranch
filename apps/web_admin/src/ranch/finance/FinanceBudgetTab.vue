<script setup lang="ts">
import { cloneVNode, computed, h, reactive, ref, watch, type VNode } from 'vue'
import {
  NButton,
  NCheckbox,
  NDatePicker,
  NForm,
  NFormItem,
  NInput,
  NInputNumber,
  NSelect,
  NSwitch,
  NTag,
  useMessage,
  type DataTableColumns,
  type SelectOption,
} from 'naive-ui'
import { useI18n } from 'vue-i18n'
import Choice from '../../Choice.vue'
import {
  MDataTable,
  MFormDrawer,
  inputTestAttrs,
  renderCellStack,
  renderNumCell,
} from '../../components/ui'
import IconGlyph from '../IconGlyph.vue'
import { datePickerFormat } from '../date'
import {
  DRIVER_PARAM_SPECS,
  DRIVER_TYPES,
  buildPlanMonths,
  cleanDriverParams,
  defaultAuFiscalYear,
  defaultDriverParams,
  formatMoney,
  formatMonthLabel,
  normalizeDate,
  previewDriverAmount,
  spreadAmountAcrossMonths,
  type BudgetLine,
  type BudgetPlan,
  type CalcMode,
  type DriverType,
  type FinanceAccount,
  type FinanceTemplate,
} from '../finance'
import { useAction, useRanch, type Enterprise } from '../workspace'

const props = defineProps<{
  accounts: FinanceAccount[]
  plans: BudgetPlan[]
  enterprises: Enterprise[]
  selectedPlanId: string
  canOperate: boolean
  canAdmin: boolean
  canSeeSensitive: boolean
}>()

const emit = defineEmits<{
  'update:selectedPlanId': [id: string]
  planCreated: [plan: BudgetPlan]
  templateApplied: []
  linesSaved: []
}>()

const { t, locale } = useI18n()
const { api } = useRanch()
const toast = useMessage()
const readAction = useAction()
const saveAction = useAction()
const templateAction = useAction()

const lines = ref<BudgetLine[]>([])
const enterpriseFilter = ref('')
const monthFilter = ref('')

const activePlan = computed(() => props.plans.find(p => p.id === props.selectedPlanId) ?? props.plans[0] ?? null)
const currency = computed(() => activePlan.value?.currency || 'AUD')
const planMonths = computed(() =>
  activePlan.value ? buildPlanMonths(activePlan.value.fiscal_year_start, activePlan.value.fiscal_year_end) : [],
)
const activeEnterprises = computed(() => props.enterprises.filter(e => e.is_active))
const selectableAccounts = computed(() =>
  props.accounts.filter(a => a.is_active && (props.canSeeSensitive || a.section !== 'LABOUR')),
)

const accountMap = computed(() => new Map(props.accounts.map(a => [a.id, a])))
const enterpriseMap = computed(() => new Map(props.enterprises.map(e => [e.id, e])))

const planOptions = computed(() => props.plans.map(p => ({ id: p.id, name: p.name })))
const monthOptions = computed(() => planMonths.value.map(m => ({ id: m, name: formatMonthLabel(m) })))
const accountOptions = computed(() =>
  selectableAccounts.value.map(a => ({
    id: a.id,
    name: `${a.account_code} · ${a.name}`,
  })),
)

const filteredLines = computed(() =>
  lines.value.filter(l => {
    if (enterpriseFilter.value && l.enterprise_id !== enterpriseFilter.value) return false
    if (monthFilter.value && normalizeDate(l.month_date) !== monthFilter.value) return false
    return true
  }),
)

async function loadLines() {
  const planId = activePlan.value?.id
  if (!planId) {
    lines.value = []
    return
  }
  await readAction.run(async () => {
    lines.value = await api<BudgetLine[]>(`/finance/plans/${planId}/lines`)
  })
}

watch(() => activePlan.value?.id, () => void loadLines(), { immediate: true })

// Apply AU template
async function applyTemplate(template: FinanceTemplate) {
  await templateAction.run(async () => {
    await api('/finance/templates/apply', 'POST', { template })
    toast.success(t('saved'))
    emit('templateApplied')
  })
}

// Create / Edit Budget Plan drawer
const planDrawerOpen = ref(false)
const editingPlan = ref<BudgetPlan | null>(null)
const planForm = reactive({
  name: '',
  fiscal_year_start: '',
  fiscal_year_end: '',
  currency: 'AUD' as 'AUD' | 'NZD',
})

const currencyOptions = computed<SelectOption[]>(() => [
  { value: 'AUD', label: t('financeCurrency_AUD') },
  { value: 'NZD', label: t('financeCurrency_NZD') },
])

function renderCurrencyOption({ node, option }: { node: VNode; option: SelectOption }) {
  return cloneVNode(node, { 'data-testid': `finance-plan-currency-select-option-${String(option.value)}` })
}

function openCreatePlan() {
  if (!props.accounts.length) return
  saveAction.error.value = ''
  editingPlan.value = null
  const def = defaultAuFiscalYear()
  planForm.name = def.name
  planForm.fiscal_year_start = def.start
  planForm.fiscal_year_end = def.end
  planForm.currency = 'AUD'
  planDrawerOpen.value = true
}

function openEditPlan(plan: BudgetPlan) {
  saveAction.error.value = ''
  editingPlan.value = plan
  planForm.name = plan.name
  planForm.fiscal_year_start = normalizeDate(plan.fiscal_year_start)
  planForm.fiscal_year_end = normalizeDate(plan.fiscal_year_end)
  planForm.currency = plan.currency === 'NZD' ? 'NZD' : 'AUD'
  planDrawerOpen.value = true
}

function submitPlan() {
  void saveAction.run(async () => {
    const payload = {
      name: planForm.name.trim(),
      fiscal_year_start: planForm.fiscal_year_start,
      fiscal_year_end: planForm.fiscal_year_end,
      currency: planForm.currency === 'NZD' ? 'NZD' : 'AUD',
    }
    const saved = editingPlan.value
      ? await api<BudgetPlan>(`/finance/plans/${editingPlan.value.id}`, 'PATCH', payload)
      : await api<BudgetPlan>('/finance/plans', 'POST', payload)
    planDrawerOpen.value = false
    editingPlan.value = null
    emit('planCreated', saved)
    emit('update:selectedPlanId', saved.id)
    toast.success(t('saved'))
  })
}

// Line editor drawer (FIXED + 4 DRIVER formulas + spread helper)
const lineDrawerOpen = ref(false)
const editingLine = ref<BudgetLine | null>(null)
const spreadAcrossPlan = ref(false)
const lineForm = reactive<{
  enterprise_id: string
  account_id: string
  month_date: string
  calc_mode: CalcMode
  driver_type: DriverType
  driver_params: Record<string, number | null>
  budget_amount: number | null
  is_cash: boolean
  notes: string
}>({
  enterprise_id: '',
  account_id: '',
  month_date: '',
  calc_mode: 'FIXED',
  driver_type: 'PER_HEAD_TREATMENT',
  driver_params: defaultDriverParams('PER_HEAD_TREATMENT'),
  budget_amount: null,
  is_cash: true,
  notes: '',
})

function openLineDrawer(line?: BudgetLine) {
  saveAction.error.value = ''
  editingLine.value = line ?? null
  spreadAcrossPlan.value = false
  if (line) {
    const dt: DriverType = line.driver_type ?? 'PER_HEAD_TREATMENT'
    const params = defaultDriverParams(dt)
    for (const [k, v] of Object.entries(line.driver_params ?? {})) {
      params[k] = Number(v)
    }
    lineForm.enterprise_id = line.enterprise_id
    lineForm.account_id = line.account_id
    lineForm.month_date = normalizeDate(line.month_date)
    lineForm.calc_mode = line.calc_mode
    lineForm.driver_type = dt
    lineForm.driver_params = params
    lineForm.budget_amount = Number(line.budget_amount)
    lineForm.is_cash = line.is_cash
    lineForm.notes = line.notes || ''
  } else {
    const defaultAccount = selectableAccounts.value[0]
    lineForm.enterprise_id = enterpriseFilter.value || activeEnterprises.value[0]?.id || ''
    lineForm.account_id = defaultAccount?.id || ''
    lineForm.month_date = monthFilter.value || planMonths.value[0] || ''
    lineForm.calc_mode = 'FIXED'
    lineForm.driver_type = 'PER_HEAD_TREATMENT'
    lineForm.driver_params = defaultDriverParams('PER_HEAD_TREATMENT')
    lineForm.budget_amount = null
    lineForm.is_cash = defaultAccount?.default_is_cash ?? true
    lineForm.notes = ''
  }
  lineDrawerOpen.value = true
}

function changeDriverType(next: string) {
  const dt = next as DriverType
  lineForm.driver_type = dt
  lineForm.driver_params = defaultDriverParams(dt)
}

function handleAccountPicked(accountId: string) {
  lineForm.account_id = accountId
  if (!editingLine.value) {
    const acc = accountMap.value.get(accountId)
    if (acc) lineForm.is_cash = acc.default_is_cash
  }
}

const currentDriverSpecs = computed(() => DRIVER_PARAM_SPECS[lineForm.driver_type])
const driverPreview = computed(() =>
  lineForm.calc_mode === 'DRIVER'
    ? previewDriverAmount(lineForm.driver_type, lineForm.driver_params)
    : null,
)

const canSubmitLine = computed(() => {
  if (!activePlan.value || !lineForm.enterprise_id || !lineForm.account_id) return false
  if (!spreadAcrossPlan.value && !lineForm.month_date) return false
  if (lineForm.calc_mode === 'FIXED') {
    return lineForm.budget_amount !== null && Number.isFinite(lineForm.budget_amount) && lineForm.budget_amount >= 0
  }
  return driverPreview.value !== null
})

function submitLine() {
  if (!activePlan.value || !canSubmitLine.value) return
  void saveAction.run(async () => {
    const payloadLines: Record<string, unknown>[] = []
    if (lineForm.calc_mode === 'FIXED' && spreadAcrossPlan.value && planMonths.value.length) {
      const amounts = spreadAmountAcrossMonths(lineForm.budget_amount!, planMonths.value)
      planMonths.value.forEach((monthDate, idx) => {
        payloadLines.push({
          enterprise_id: lineForm.enterprise_id,
          account_id: lineForm.account_id,
          month_date: monthDate,
          calc_mode: 'FIXED',
          driver_params: {},
          budget_amount: amounts[idx],
          is_cash: lineForm.is_cash,
          notes: lineForm.notes.trim(),
        })
      })
    } else if (lineForm.calc_mode === 'FIXED') {
      payloadLines.push({
        enterprise_id: lineForm.enterprise_id,
        account_id: lineForm.account_id,
        month_date: lineForm.month_date,
        calc_mode: 'FIXED',
        driver_params: {},
        budget_amount: Number(lineForm.budget_amount),
        is_cash: lineForm.is_cash,
        notes: lineForm.notes.trim(),
      })
    } else {
      payloadLines.push({
        enterprise_id: lineForm.enterprise_id,
        account_id: lineForm.account_id,
        month_date: lineForm.month_date,
        calc_mode: 'DRIVER',
        driver_type: lineForm.driver_type,
        driver_params: cleanDriverParams(lineForm.driver_type, lineForm.driver_params),
        is_cash: lineForm.is_cash,
        notes: lineForm.notes.trim(),
      })
    }

    await api(`/finance/plans/${activePlan.value!.id}/lines`, 'PUT', { lines: payloadLines })
    lineDrawerOpen.value = false
    toast.success(t('saved'))
    await loadLines()
    emit('linesSaved')
  })
}

function summarizeDriver(line: BudgetLine): string {
  if (line.calc_mode === 'FIXED') return t('financeMode_FIXED')
  const dt = line.driver_type
  const p = line.driver_params ?? {}
  if (dt === 'PER_HEAD_TREATMENT') return `${p.headcount ?? 0} × ${p.times ?? 1} × ${p.ratio ?? 1} × ${p.unit_price ?? 0}`
  if (dt === 'PER_HA_INPUT') return `${p.area_ha ?? 0} ha × (${p.rate_per_ha ?? 0} × ${p.unit_price ?? 0})`
  if (dt === 'LABOUR_HOURS') return `${p.hours ?? 0} h × ${p.hourly_rate ?? 0} × (1 + ${p.on_cost_rate ?? 0})`
  if (dt === 'PERCENT_OF_BASE') return `${p.base_amount ?? 0} × ${p.rate ?? 0}`
  return ''
}

const columns = computed<DataTableColumns<BudgetLine>>(() => {
  const cols: DataTableColumns<BudgetLine> = [
    {
      key: 'account',
      title: t('financeAccountName'),
      minWidth: 210,
      render: row => {
        const acc = accountMap.value.get(row.account_id)
        return renderCellStack(
          acc ? acc.name : row.account_id.slice(0, 8),
          acc ? `${acc.account_code} · ${t('financeSection_' + acc.section)}` : undefined,
        )
      },
    },
    {
      key: 'enterprise',
      title: `${t('enterprise')} / ${t('financeMonth')}`,
      minWidth: 170,
      render: row => {
        const ent = enterpriseMap.value.get(row.enterprise_id)
        return renderCellStack(ent ? ent.name : row.enterprise_id.slice(0, 8), formatMonthLabel(row.month_date))
      },
    },
    {
      key: 'mode',
      title: t('financeCalcMode'),
      minWidth: 190,
      render: row =>
        renderCellStack(
          row.calc_mode === 'DRIVER' && row.driver_type
            ? t('financeDriver_' + row.driver_type)
            : t('financeMode_FIXED'),
          row.calc_mode === 'DRIVER' ? summarizeDriver(row) : row.notes || undefined,
        ),
    },
    {
      key: 'cash',
      title: t('financeCashOnly'),
      width: 96,
      render: row =>
        h(
          NTag,
          { size: 'tiny', round: true, bordered: false, type: row.is_cash ? 'info' : 'default' },
          { default: () => t(row.is_cash ? 'financeCashTag' : 'financeNonCashTag') },
        ),
    },
    {
      key: 'amount',
      title: t('financeBudgetAmount'),
      align: 'right',
      width: 146,
      render: row => renderNumCell(formatMoney(row.budget_amount, currency.value, locale.value)),
    },
  ]
  if (props.canOperate) {
    cols.push({
      key: 'actions',
      title: t('actions'),
      align: 'right',
      width: 96,
      render: row =>
        h(
          'button',
          {
            type: 'button',
            class: 'text-btn',
            'data-testid': 'finance-line-edit-' + row.id,
            onClick: () => openLineDrawer(row),
          },
          t('edit'),
        ),
    })
  }
  return cols
})

defineExpose({ openCreatePlan, reload: loadLines })
</script>

<template>
  <div class="budget-root">
    <!-- Empty accounts AU template onboarding -->
    <section
      v-if="!accounts.length"
      class="template-banner"
      data-testid="finance-template-onboarding"
    >
      <div class="template-banner__head">
        <h2>{{ t('financeTemplateTitle') }}</h2>
        <p>{{ t('financeTemplateSubtitle') }}</p>
      </div>
      <p v-if="templateAction.error.value" class="alert" role="alert">{{ t(templateAction.error.value) }}</p>
      <div class="template-grid">
        <article class="template-card">
          <h3>{{ t('financeTemplateLivestock') }}</h3>
          <p>{{ t('financeTemplateLivestockDesc') }}</p>
          <NButton
            v-if="canAdmin"
            type="primary"
            :loading="templateAction.busy.value"
            data-testid="finance-apply-livestock-template-btn"
            @click="applyTemplate('AU_LIVESTOCK_ONLY')"
          >
            {{ t('financeApplyTemplate') }}
          </NButton>
        </article>
        <article class="template-card">
          <h3>{{ t('financeTemplateMixed') }}</h3>
          <p>{{ t('financeTemplateMixedDesc') }}</p>
          <NButton
            v-if="canAdmin"
            type="primary"
            :loading="templateAction.busy.value"
            data-testid="finance-apply-mixed-template-btn"
            @click="applyTemplate('AU_MIXED_FARM')"
          >
            {{ t('financeApplyTemplate') }}
          </NButton>
        </article>
      </div>
      <p v-if="!canAdmin" class="muted">{{ t('financeTemplateAdminOnly') }}</p>
    </section>

    <section class="m-surface-card">
      <div class="budget-toolbar">
        <div class="budget-filters">
          <Choice
            :model-value="activePlan?.id || ''"
            :items="planOptions"
            :disabled="!plans.length"
            empty="financeSelectPlan"
            data-testid="finance-budget-plan-select"
            :aria-label="t('financeSelectPlan')"
            @update:model-value="v => emit('update:selectedPlanId', v)"
          />
          <Choice
            v-model="enterpriseFilter"
            :items="activeEnterprises"
            empty="financeAllEnterprises"
            data-testid="finance-budget-enterprise-select"
            :aria-label="t('enterprise')"
          />
          <Choice
            v-model="monthFilter"
            :items="monthOptions"
            :disabled="!planMonths.length"
            empty="financeAllMonths"
            data-testid="finance-budget-month-select"
            :aria-label="t('financeMonth')"
          />
        </div>
        <div class="budget-toolbar-end">
          <NButton
            v-if="canOperate && activePlan"
            size="small"
            quaternary
            data-testid="finance-edit-plan-btn"
            @click="openEditPlan(activePlan)"
          >
            <template #icon><IconGlyph name="edit" :size="15" /></template>
            {{ t('financeEditPlan') }}
          </NButton>
          <NButton
            v-if="canOperate && activePlan && selectableAccounts.length && activeEnterprises.length"
            type="primary"
            data-testid="finance-budget-add-line-btn"
            @click="openLineDrawer()"
          >
            <template #icon><IconGlyph name="plus" /></template>
            {{ t('financeAddLine') }}
          </NButton>
        </div>
      </div>

      <p v-if="readAction.error.value" class="alert" role="alert">{{ t(readAction.error.value) }}</p>

      <div v-if="!plans.length" class="budget-empty">
        <p v-if="!accounts.length" class="budget-locked-hint" data-testid="finance-budget-step2-locked">
          <IconGlyph name="lock" :size="15" />
          <span>{{ t('financeStep2LockedHint') }}</span>
        </p>
        <p v-else class="muted">{{ t('financeNoPlans') }}</p>
        <NButton
          v-if="canOperate"
          :disabled="!accounts.length"
          data-testid="finance-plan-create-empty-btn"
          @click="openCreatePlan"
        >
          <template v-if="!accounts.length" #icon><IconGlyph name="lock" :size="14" /></template>
          {{ t('financeCreatePlan') }}
        </NButton>
      </div>

      <MDataTable
        v-else
        :columns="columns"
        :data="filteredLines"
        :row-key="row => row.id"
        :row-props="row => ({ 'data-testid': 'finance-line-row-' + row.id })"
        :loading="readAction.busy.value"
        :filtered="!!(enterpriseFilter || monthFilter)"
        empty-label="financeNoLines"
        :scroll-x="820"
        @clear="enterpriseFilter = monthFilter = ''"
      >
        <template #empty-action>
          <NButton
            v-if="canOperate && selectableAccounts.length && activeEnterprises.length"
            size="small"
            type="primary"
            @click="openLineDrawer()"
          >
            {{ t('financeAddLine') }}
          </NButton>
        </template>
      </MDataTable>
    </section>

    <!-- Create / Edit Budget Plan Drawer -->
    <MFormDrawer
      :show="planDrawerOpen"
      :title="t(editingPlan ? 'financeEditPlan' : 'financeCreatePlan')"
      :busy="saveAction.busy.value"
      :error="saveAction.error.value"
      action="save"
      :disabled="!planForm.name.trim() || !planForm.fiscal_year_start || !planForm.fiscal_year_end"
      submit-test-id="finance-plan-submit-btn"
      @cancel="planDrawerOpen = false"
      @submit="submitPlan"
    >
      <NForm label-placement="top" :show-feedback="false" class="drawer-stack" @submit.prevent="submitPlan">
        <NFormItem :label="t('financePlanName')" required>
          <NInput
            v-model:value="planForm.name"
            clearable
            :maxlength="100"
            :input-props="inputTestAttrs('finance-plan-name-input', { required: true, 'aria-label': t('financePlanName') })"
          />
        </NFormItem>
        <div class="m-form-grid">
          <NFormItem :label="t('financeFiscalStart')" required>
            <NDatePicker
              :key="'plan-start-' + locale"
              :formatted-value="planForm.fiscal_year_start || null"
              type="date"
              value-format="yyyy-MM-dd"
              :format="datePickerFormat(locale)"
              data-testid="finance-plan-start-input"
              @update:formatted-value="v => { planForm.fiscal_year_start = v ?? '' }"
            />
          </NFormItem>
          <NFormItem :label="t('financeFiscalEnd')" required>
            <NDatePicker
              :key="'plan-end-' + locale"
              :formatted-value="planForm.fiscal_year_end || null"
              type="date"
              value-format="yyyy-MM-dd"
              :format="datePickerFormat(locale)"
              data-testid="finance-plan-end-input"
              @update:formatted-value="v => { planForm.fiscal_year_end = v ?? '' }"
            />
          </NFormItem>
        </div>
        <NFormItem :label="t('financeCurrency')" required>
          <NSelect
            v-model:value="planForm.currency"
            :options="currencyOptions"
            :render-option="renderCurrencyOption"
            :filterable="false"
            :clearable="false"
            data-testid="finance-plan-currency-select"
            :aria-label="t('financeCurrency')"
          />
        </NFormItem>
      </NForm>
    </MFormDrawer>

    <!-- Budget Line Editor Drawer (FIXED + 4 DRIVER formulas) -->
    <MFormDrawer
      :show="lineDrawerOpen"
      :title="t(editingLine ? 'financeEditLine' : 'financeAddLine')"
      :subtitle="activePlan?.name"
      wide
      :busy="saveAction.busy.value"
      :error="saveAction.error.value"
      action="save"
      :disabled="!canSubmitLine"
      submit-test-id="finance-line-submit-btn"
      @cancel="lineDrawerOpen = false"
      @submit="submitLine"
    >
      <NForm label-placement="top" :show-feedback="false" class="drawer-stack" @submit.prevent="submitLine">
        <div class="m-form-grid">
          <NFormItem :label="t('enterprise')" required>
            <Choice
              v-model="lineForm.enterprise_id"
              :items="activeEnterprises"
              data-testid="finance-line-enterprise-select"
            />
          </NFormItem>
          <NFormItem :label="t('financeAccountName')" required>
            <Choice
              :model-value="lineForm.account_id"
              :items="accountOptions"
              data-testid="finance-line-account-select"
              @update:model-value="handleAccountPicked"
            />
          </NFormItem>
        </div>

        <NFormItem v-if="!spreadAcrossPlan" :label="t('financeMonth')" required>
          <Choice
            v-model="lineForm.month_date"
            :items="monthOptions"
            data-testid="finance-line-month-select"
          />
        </NFormItem>

        <!-- Mode segmented toggle -->
        <NFormItem :label="t('financeCalcMode')">
          <div class="mode-toggle" role="group">
            <button
              type="button"
              class="mode-toggle__btn"
              :class="{ 'is-active': lineForm.calc_mode === 'FIXED' }"
              data-testid="finance-line-mode-fixed"
              @click="lineForm.calc_mode = 'FIXED'"
            >
              {{ t('financeMode_FIXED') }}
            </button>
            <button
              type="button"
              class="mode-toggle__btn"
              :class="{ 'is-active': lineForm.calc_mode === 'DRIVER' }"
              data-testid="finance-line-mode-driver"
              @click="lineForm.calc_mode = 'DRIVER'; spreadAcrossPlan = false"
            >
              {{ t('financeMode_DRIVER') }}
            </button>
          </div>
        </NFormItem>

        <!-- FIXED mode -->
        <template v-if="lineForm.calc_mode === 'FIXED'">
          <NFormItem :label="`${t('financeBudgetAmount')} (${currency})`" required>
            <NInputNumber
              v-model:value="lineForm.budget_amount"
              :show-button="false"
              :min="0"
              :step="0.01"
              :input-props="inputTestAttrs('finance-line-amount-input', { required: true, 'aria-label': t('financeBudgetAmount') })"
            />
          </NFormItem>
          <div v-if="!editingLine && planMonths.length > 1" class="check-card">
            <NCheckbox v-model:checked="spreadAcrossPlan" data-testid="finance-line-spread-checkbox">
              {{ t('financeSpreadYearly') }}
            </NCheckbox>
          </div>
        </template>

        <!-- DRIVER mode -->
        <template v-else>
          <NFormItem :label="t('financeDriverType')">
            <Choice
              :model-value="lineForm.driver_type"
              :items="DRIVER_TYPES"
              prefix="financeDriver_"
              data-testid="finance-line-driver-select"
              @update:model-value="changeDriverType"
            />
          </NFormItem>

          <div class="driver-box">
            <div class="m-form-grid">
              <NFormItem
                v-for="param in currentDriverSpecs"
                :key="param.key"
                :label="t('financeParam_' + param.key)"
                :required="param.required"
              >
                <NInputNumber
                  v-model:value="lineForm.driver_params[param.key]"
                  :show-button="false"
                  :min="param.min"
                  :max="param.max"
                  :step="param.step"
                  :input-props="inputTestAttrs('finance-driver-param-' + param.key, { required: param.required, 'aria-label': t('financeParam_' + param.key) })"
                />
              </NFormItem>
            </div>

            <div class="driver-preview" data-testid="finance-driver-preview-amount">
              <span>{{ t('financePreviewResult') }}</span>
              <strong>{{ driverPreview === null ? '—' : formatMoney(driverPreview, currency, locale) }}</strong>
            </div>
          </div>
        </template>

        <div class="check-card">
          <NSwitch v-model:value="lineForm.is_cash" data-testid="finance-line-cash-checkbox" />
          <span>{{ t('financeCashItem') }}</span>
        </div>

        <NFormItem :label="t('notes')">
          <NInput
            v-model:value="lineForm.notes"
            clearable
            :maxlength="255"
            :input-props="inputTestAttrs('finance-line-notes-input', { 'aria-label': t('notes') })"
          />
        </NFormItem>
      </NForm>
    </MFormDrawer>
  </div>
</template>

<style scoped>
.budget-root {
  display: grid;
  gap: 16px;
}
.template-banner {
  padding: 22px 24px;
  border-radius: var(--radius-card);
  background: linear-gradient(180deg, #FFFBF6 0%, #FFFFFF 100%);
  border: 1px solid #F3D9BF;
  display: grid;
  gap: 16px;
}
.template-banner__head h2 {
  margin: 0;
  font-size: 18px;
  font-weight: 650;
  color: var(--ink);
}
.template-banner__head p {
  margin: 5px 0 0;
  font-size: 13.5px;
  color: var(--text-secondary);
}
.template-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 14px;
}
.template-card {
  padding: 18px 20px;
  border-radius: 10px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  display: flex;
  flex-direction: column;
  gap: 10px;
  align-items: flex-start;
}
.template-card h3 {
  margin: 0;
  font-size: 15.5px;
  font-weight: 650;
  color: var(--ink);
}
.template-card p {
  margin: 0;
  font-size: 13px;
  color: var(--text-secondary);
  line-height: 1.55;
  flex: 1;
}

.m-surface-card {
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
  padding: 20px 22px;
}
.budget-toolbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-wrap: wrap;
  margin-bottom: 16px;
}
.budget-filters {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}
.budget-filters :deep(.n-select) {
  width: 190px;
  max-width: 100%;
}
.budget-toolbar-end {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}
.budget-empty {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 12px;
  padding: 44px 16px;
  text-align: center;
}
.budget-locked-hint {
  margin: 0;
  display: inline-flex;
  align-items: center;
  gap: 7px;
  font-size: 13.5px;
  color: var(--text-secondary);
}

.drawer-stack {
  display: grid;
  gap: 16px;
}
.drawer-field {
  display: grid;
  gap: 7px;
  font-size: 13.5px;
  font-weight: 600;
  color: var(--ink);
}
.mode-toggle {
  display: inline-grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  padding: 3px;
  border-radius: 9px;
  background: var(--bg-subtle);
  border: 1px solid var(--border-hairline);
  width: 100%;
}
.mode-toggle__btn {
  border: 0;
  background: transparent;
  color: var(--text-secondary);
  font-size: 13.5px;
  font-weight: 550;
  padding: 8px 12px;
  border-radius: 7px;
}
.mode-toggle__btn.is-active {
  background: var(--bg-surface);
  color: var(--ink);
  box-shadow: 0 1px 2px rgba(28, 25, 23, 0.08);
}

.driver-box {
  display: grid;
  gap: 14px;
  padding: 16px;
  border-radius: 10px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
}
.driver-preview {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 12px 14px;
  border-radius: 8px;
  background: var(--brand-accent-soft);
  color: var(--accent-text);
  font-size: 13px;
}
.driver-preview strong {
  font-size: 18px;
  font-weight: 700;
  font-variant-numeric: tabular-nums;
}

.check-card {
  display: flex;
  align-items: center;
  gap: 9px;
  padding: 11px 14px;
  border-radius: 9px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
  font-size: 13.5px;
  color: var(--ink);
  cursor: pointer;
}
.check-card input {
  width: 16px;
  height: 16px;
  flex: none;
}

@media (max-width: 720px) {
  .template-grid {
    grid-template-columns: minmax(0, 1fr);
  }
}
</style>
