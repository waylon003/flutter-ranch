<script setup lang="ts">
import { computed, h, reactive, ref } from 'vue'
import {
  NButton,
  NDatePicker,
  NForm,
  NFormItem,
  NInput,
  NInputNumber,
  NSwitch,
  NTag,
  useMessage,
  type DataTableColumns,
} from 'naive-ui'
import { useI18n } from 'vue-i18n'
import Choice from '../../Choice.vue'
import {
  MDataTable,
  MFormDrawer,
  MStatusTag,
  inputTestAttrs,
  renderCellStack,
  renderNumCell,
} from '../../components/ui'
import { datePickerFormat, formatDisplayDate } from '../date'
import {
  formatMoney,
  toNumber,
  type FinanceAccount,
  type FinanceTransaction,
  type ReceiptSignature,
  type TxDirection,
  type TxStatus,
} from '../finance'
import { useAction, useRanch, type Enterprise } from '../workspace'

const props = defineProps<{
  transactions: FinanceTransaction[]
  accounts: FinanceAccount[]
  enterprises: Enterprise[]
  loading: boolean
  canOperate: boolean
  canSeeSensitive: boolean
}>()

const emit = defineEmits<{
  changed: []
}>()

const { t, locale } = useI18n()
const { apiV2 } = useRanch()
const toast = useMessage()
const saveAction = useAction()
const receiptAction = useAction()

const statusFilter = ref<TxStatus | ''>('')
const directionFilter = ref<TxDirection | ''>('')
const sourceFilter = ref('')
const enterpriseFilter = ref('')
const q = ref('')

const activeAccounts = computed(() =>
  props.accounts.filter(a => a.is_active && (props.canSeeSensitive || a.section !== 'LABOUR')),
)
const activeEnterprises = computed(() => props.enterprises.filter(e => e.is_active))
const accountMap = computed(() => new Map(props.accounts.map(a => [a.id, a])))
const enterpriseMap = computed(() => new Map(props.enterprises.map(e => [e.id, e])))
const accountOptions = computed(() =>
  activeAccounts.value.map(a => ({ id: a.id, name: `${a.account_code} · ${a.name}` })),
)

const hasFilters = computed(
  () => !!(q.value.trim() || statusFilter.value || directionFilter.value || sourceFilter.value || enterpriseFilter.value),
)

const filtered = computed(() =>
  props.transactions.filter(tx => {
    if (statusFilter.value && tx.status !== statusFilter.value) return false
    if (directionFilter.value && tx.direction !== directionFilter.value) return false
    if (sourceFilter.value && tx.source_type !== sourceFilter.value) return false
    if (enterpriseFilter.value && tx.enterprise_id !== enterpriseFilter.value) return false
    const term = q.value.trim().toLowerCase()
    if (!term) return true
    return [tx.description, tx.counterparty, tx.invoice_no].some(v => (v ?? '').toLowerCase().includes(term))
  }),
)

const counts = computed(() => ({
  all: props.transactions.length,
  pending: props.transactions.filter(tx => tx.status === 'PENDING_REVIEW').length,
  confirmed: props.transactions.filter(tx => tx.status === 'CONFIRMED').length,
  voided: props.transactions.filter(tx => tx.status === 'VOID').length,
}))

function toggleStatusKpi(next: TxStatus | '') {
  statusFilter.value = statusFilter.value === next ? '' : next
}

function clearFilters() {
  q.value = ''
  statusFilter.value = ''
  directionFilter.value = ''
  sourceFilter.value = ''
  enterpriseFilter.value = ''
}

// Create manual transaction drawer
const createOpen = ref(false)
const createForm = reactive({
  tx_date: new Date().toISOString().slice(0, 10),
  direction: 'OUT' as TxDirection,
  amount: null as number | null,
  account_id: null as string | null,
  enterprise_id: null as string | null,
  is_cash: true,
  counterparty: '',
  invoice_no: '',
  description: '',
})

function openCreate() {
  saveAction.error.value = ''
  createForm.tx_date = new Date().toISOString().slice(0, 10)
  createForm.direction = 'OUT'
  createForm.amount = null
  createForm.account_id = null
  createForm.enterprise_id = null
  createForm.is_cash = true
  createForm.counterparty = ''
  createForm.invoice_no = ''
  createForm.description = ''
  createOpen.value = true
}

function submitCreate() {
  if (createForm.amount === null || createForm.amount < 0 || !createForm.tx_date) return
  void saveAction.run(async () => {
    const body: Record<string, unknown> = {
      client_uuid: crypto.randomUUID(),
      tx_date: createForm.tx_date,
      direction: createForm.direction,
      amount: Number(createForm.amount),
      is_cash: createForm.is_cash,
      counterparty: createForm.counterparty.trim(),
      invoice_no: createForm.invoice_no.trim(),
      description: createForm.description.trim(),
      receipt_photos: [],
    }
    if (createForm.account_id) body.account_id = createForm.account_id
    if (createForm.enterprise_id) body.enterprise_id = createForm.enterprise_id
    await apiV2('/finance/transactions', 'POST', body)
    createOpen.value = false
    toast.success(t('saved'))
    emit('changed')
  })
}

// Review & Detail drawer
const reviewOpen = ref(false)
const activeTx = ref<FinanceTransaction | null>(null)
const reviewAccountId = ref<string | null>(null)
const reviewEnterpriseId = ref<string | null>(null)
const reviewError = ref('')
const signedReceipts = ref<Record<string, ReceiptSignature>>({})

function openReview(tx: FinanceTransaction) {
  activeTx.value = tx
  reviewAccountId.value = tx.account_id
  reviewEnterpriseId.value = tx.enterprise_id
  reviewError.value = ''
  saveAction.error.value = ''
  receiptAction.error.value = ''
  signedReceipts.value = {}
  reviewOpen.value = true
}

function receiptKeys(tx: FinanceTransaction): string[] {
  if (!Array.isArray(tx.receipt_photos)) return []
  return tx.receipt_photos
    .map(item => {
      if (typeof item === 'string') return item
      if (item && typeof item === 'object') {
        const rec = item as Record<string, unknown>
        if (typeof rec.object_key === 'string') return rec.object_key
        if (typeof rec.url === 'string') return rec.url
      }
      return ''
    })
    .filter(Boolean)
}

async function signReceipt(objectKey: string) {
  await receiptAction.run(async () => {
    const res = await apiV2<ReceiptSignature>('/finance/receipts/sign-download', 'POST', {
      object_key: objectKey,
    })
    signedReceipts.value = { ...signedReceipts.value, [objectKey]: res }
  })
}

function submitReview(nextStatus: 'CONFIRMED' | 'VOID') {
  if (!activeTx.value) return
  reviewError.value = ''
  if (nextStatus === 'CONFIRMED' && !reviewAccountId.value) {
    reviewError.value = 'financeConfirmNeedsAccount'
    return
  }
  void saveAction.run(async () => {
    const body: Record<string, unknown> = { status: nextStatus }
    if (reviewAccountId.value) body.account_id = reviewAccountId.value
    if (reviewEnterpriseId.value) body.enterprise_id = reviewEnterpriseId.value
    await apiV2(`/finance/transactions/${activeTx.value!.id}/review`, 'POST', body)
    reviewOpen.value = false
    toast.success(t('saved'))
    emit('changed')
  })
}

const columns = computed<DataTableColumns<FinanceTransaction>>(() => [
  {
    key: 'desc',
    title: t('financeDescription'),
    minWidth: 230,
    render: tx => {
      const primary = tx.description || tx.counterparty || t('financeSource_' + tx.source_type)
      const secondary = [
        tx.counterparty && tx.description ? tx.counterparty : '',
        tx.invoice_no ? `#${tx.invoice_no}` : '',
        t('financeSource_' + tx.source_type),
      ]
        .filter(Boolean)
        .join(' · ')
      return renderCellStack(primary, secondary, {
        onClick: () => openReview(tx),
        testId: 'finance-tx-open-' + tx.id,
      })
    },
  },
  {
    key: 'date',
    title: t('financeTxDate'),
    width: 118,
    render: tx => h('span', { class: 'm-cell-num' }, formatDisplayDate(tx.tx_date, locale.value)),
  },
  {
    key: 'account',
    title: `${t('financeAccountName')} / ${t('enterprise')}`,
    minWidth: 190,
    render: tx => {
      const acc = tx.account_id ? accountMap.value.get(tx.account_id) : undefined
      const ent = tx.enterprise_id ? enterpriseMap.value.get(tx.enterprise_id) : undefined
      return h('div', { class: 'm-cell-stack' }, [
        acc
          ? h('span', { class: 'm-cell-primary' }, `${acc.account_code} · ${acc.name}`)
          : h('span', { class: 'tx-missing-account' }, t('financeUnassignedAccount')),
        ent ? h('span', { class: 'm-cell-secondary' }, ent.name) : null,
      ])
    },
  },
  {
    key: 'amount',
    title: t('financeTxAmount'),
    align: 'right',
    width: 146,
    render: tx => {
      const num = toNumber(tx.amount)
      const prefix = tx.direction === 'IN' ? '+' : '-'
      return h('div', { class: 'tx-amount-cell' }, [
        renderNumCell(`${prefix}${formatMoney(num, 'AUD', locale.value)}`, {
          tone: tx.direction === 'IN' ? 'success' : 'default',
        }),
        h('span', { class: 'tx-cash-caption' }, t(tx.is_cash ? 'financeCashTag' : 'financeNonCashTag')),
      ])
    },
  },
  {
    key: 'status',
    title: t('status'),
    width: 120,
    render: tx => h(MStatusTag, { status: tx.status, dot: true }),
  },
  {
    key: 'actions',
    title: t('actions'),
    align: 'right',
    width: 116,
    render: tx =>
      h(
        'button',
        {
          type: 'button',
          class: 'text-btn',
          'data-testid': 'finance-tx-review-' + tx.id,
          onClick: () => openReview(tx),
        },
        tx.status === 'PENDING_REVIEW' && props.canOperate ? t('financeReviewTx') : t('viewDetail'),
      ),
  },
])

defineExpose({ openCreate })
</script>

<template>
  <div class="tx-root">
    <!-- Top Clickable Status KPI Strip -->
    <section class="tx-kpi-strip" aria-label="Transaction status summary">
      <button
        type="button"
        class="tx-kpi"
        :class="{ 'is-active': !statusFilter }"
        data-testid="finance-tx-kpi-all"
        @click="statusFilter = ''"
      >
        <span class="tx-kpi__top"><span class="tx-kpi__dot" />{{ t('financeAllTx') }}</span>
        <strong>{{ counts.all }}</strong>
      </button>
      <button
        type="button"
        class="tx-kpi is-warning"
        :class="{ 'is-active': statusFilter === 'PENDING_REVIEW' }"
        data-testid="finance-tx-kpi-pending"
        @click="toggleStatusKpi('PENDING_REVIEW')"
      >
        <span class="tx-kpi__top"><span class="tx-kpi__dot" />{{ t('status_PENDING_REVIEW') }}</span>
        <strong>{{ counts.pending }}</strong>
      </button>
      <button
        type="button"
        class="tx-kpi is-success"
        :class="{ 'is-active': statusFilter === 'CONFIRMED' }"
        data-testid="finance-tx-kpi-confirmed"
        @click="toggleStatusKpi('CONFIRMED')"
      >
        <span class="tx-kpi__top"><span class="tx-kpi__dot" />{{ t('status_CONFIRMED') }}</span>
        <strong>{{ counts.confirmed }}</strong>
      </button>
      <button
        type="button"
        class="tx-kpi is-danger"
        :class="{ 'is-active': statusFilter === 'VOID' }"
        data-testid="finance-tx-kpi-void"
        @click="toggleStatusKpi('VOID')"
      >
        <span class="tx-kpi__top"><span class="tx-kpi__dot" />{{ t('status_VOID') }}</span>
        <strong>{{ counts.voided }}</strong>
      </button>
    </section>

    <section class="m-surface-card">
      <div class="tx-toolbar">
        <div class="tx-filters">
          <NInput
            v-model:value="q"
            clearable
            class="tx-search"
            :placeholder="t('financeSearchTx')"
            :input-props="inputTestAttrs('finance-tx-search-input', { type: 'search', 'aria-label': t('financeSearchTx') })"
          />
          <Choice
            v-model="directionFilter"
            :items="['IN', 'OUT']"
            prefix="financeDir_"
            empty="financeAllDirections"
            data-testid="finance-tx-direction-filter"
          />
          <Choice
            v-model="sourceFilter"
            :items="['MANUAL', 'FARM_TASK', 'LIVESTOCK_MOVEMENT', 'CSV_IMPORT']"
            prefix="financeSource_"
            empty="financeAllSources"
            data-testid="finance-tx-source-filter"
          />
          <Choice
            v-model="enterpriseFilter"
            :items="activeEnterprises"
            empty="financeAllEnterprises"
            data-testid="finance-tx-enterprise-filter"
          />
        </div>
        <NButton
          v-if="hasFilters"
          size="small"
          quaternary
          data-testid="finance-tx-clear-filters-btn"
          @click="clearFilters"
        >
          {{ t('clearFilters') }}
        </NButton>
      </div>

      <MDataTable
        :columns="columns"
        :data="filtered"
        :row-key="row => row.id"
        :row-props="row => ({ 'data-testid': 'finance-tx-row-' + row.id })"
        :loading="loading"
        :filtered="hasFilters"
        :scroll-x="820"
        @clear="clearFilters"
      >
        <template #empty-action>
          <NButton v-if="canOperate" size="small" type="primary" @click="openCreate">
            {{ t('financeAddTx') }}
          </NButton>
        </template>
      </MDataTable>
    </section>

    <!-- Manual Transaction Entry Drawer -->
    <MFormDrawer
      :show="createOpen"
      :title="t('financeAddTx')"
      wide
      :busy="saveAction.busy.value"
      :error="saveAction.error.value"
      action="save"
      :disabled="createForm.amount === null || createForm.amount < 0 || !createForm.tx_date"
      submit-test-id="finance-tx-create-submit-btn"
      @cancel="createOpen = false"
      @submit="submitCreate"
    >
      <NForm label-placement="top" :show-feedback="false" class="drawer-stack" @submit.prevent="submitCreate">
        <div class="m-form-grid">
          <NFormItem :label="t('financeTxDate')" required>
            <NDatePicker
              :key="'tx-date-' + locale"
              :formatted-value="createForm.tx_date || null"
              type="date"
              value-format="yyyy-MM-dd"
              :format="datePickerFormat(locale)"
              data-testid="finance-tx-date-input"
              @update:formatted-value="v => { createForm.tx_date = v ?? '' }"
            />
          </NFormItem>
          <NFormItem :label="t('financeTxDirection')" required>
            <Choice
              v-model="createForm.direction"
              :items="['IN', 'OUT']"
              prefix="financeDir_"
              data-testid="finance-tx-direction-select"
            />
          </NFormItem>
          <NFormItem :label="t('financeTxAmount')" required>
            <NInputNumber
              v-model:value="createForm.amount"
              :show-button="false"
              :min="0"
              :step="0.01"
              :input-props="inputTestAttrs('finance-tx-amount-input', { required: true, 'aria-label': t('financeTxAmount') })"
            />
          </NFormItem>
          <NFormItem :label="t('financeInvoiceNo')">
            <NInput
              v-model:value="createForm.invoice_no"
              clearable
              :maxlength="64"
              :input-props="inputTestAttrs('finance-tx-invoice-input', { 'aria-label': t('financeInvoiceNo') })"
            />
          </NFormItem>
          <NFormItem :label="t('financeAccountName')">
            <Choice
              v-model="createForm.account_id"
              :items="accountOptions"
              empty="unassigned"
              nullable
              data-testid="finance-tx-account-select"
            />
          </NFormItem>
          <NFormItem :label="t('enterprise')">
            <Choice
              v-model="createForm.enterprise_id"
              :items="activeEnterprises"
              empty="unassigned"
              nullable
              data-testid="finance-tx-enterprise-select"
            />
          </NFormItem>
          <NFormItem :label="t('financeCounterparty')" class="span-all">
            <NInput
              v-model:value="createForm.counterparty"
              clearable
              :maxlength="100"
              :input-props="inputTestAttrs('finance-tx-counterparty-input', { 'aria-label': t('financeCounterparty') })"
            />
          </NFormItem>
          <NFormItem :label="t('financeDescription')" class="span-all">
            <NInput
              v-model:value="createForm.description"
              clearable
              :maxlength="255"
              :input-props="inputTestAttrs('finance-tx-description-input', { 'aria-label': t('financeDescription') })"
            />
          </NFormItem>
        </div>

        <div class="check-card">
          <NSwitch v-model:value="createForm.is_cash" data-testid="finance-tx-cash-checkbox" />
          <span>{{ t('financeCashItem') }}</span>
        </div>
      </NForm>
    </MFormDrawer>

    <!-- Review & Detail Drawer -->
    <MFormDrawer
      :show="reviewOpen && !!activeTx"
      :title="activeTx?.status === 'PENDING_REVIEW' && canOperate ? t('financeReviewTx') : t('financeTxDetail')"
      :subtitle="activeTx ? `${formatDisplayDate(activeTx.tx_date, locale)} · ${t('financeSource_' + activeTx.source_type)}` : undefined"
      wide
      :busy="saveAction.busy.value"
      :error="reviewError || saveAction.error.value"
      @cancel="reviewOpen = false"
    >
      <template v-if="activeTx" #header-extra>
        <MStatusTag :status="activeTx.status" dot />
      </template>

      <div v-if="activeTx" class="drawer-stack">
        <div class="review-hero">
          <div class="m-cell-stack">
            <span class="review-hero__dir">{{ t('financeDir_' + activeTx.direction) }}</span>
            <strong
              class="review-hero__amount"
              :class="activeTx.direction === 'IN' ? 'is-success' : ''"
            >
              {{ activeTx.direction === 'IN' ? '+' : '-' }}{{ formatMoney(activeTx.amount, 'AUD', locale) }}
            </strong>
          </div>
          <NTag size="small" round :bordered="false" :type="activeTx.is_cash ? 'info' : 'default'">
            {{ t(activeTx.is_cash ? 'financeCashTag' : 'financeNonCashTag') }}
          </NTag>
        </div>

        <div class="detail-kv-grid">
          <div><span>{{ t('financeCounterparty') }}</span><b>{{ activeTx.counterparty || '—' }}</b></div>
          <div><span>{{ t('financeInvoiceNo') }}</span><b class="mono">{{ activeTx.invoice_no || '—' }}</b></div>
          <div class="span-all"><span>{{ t('financeDescription') }}</span><b>{{ activeTx.description || '—' }}</b></div>
        </div>

        <!-- Account & Enterprise assignment -->
        <section class="review-box">
          <h3>{{ t('financeAccountName') }} &amp; {{ t('enterprise') }}</h3>
          <NForm v-if="activeTx.status === 'PENDING_REVIEW' && canOperate" label-placement="top" :show-feedback="false" class="m-form-grid">
            <NFormItem :label="t('financeAccountName')" required>
              <Choice
                v-model="reviewAccountId"
                :items="accountOptions"
                empty="financeUnassignedAccount"
                nullable
                data-testid="finance-review-account-select"
              />
            </NFormItem>
            <NFormItem :label="t('enterprise')">
              <Choice
                v-model="reviewEnterpriseId"
                :items="activeEnterprises"
                empty="unassigned"
                nullable
                data-testid="finance-review-enterprise-select"
              />
            </NFormItem>
          </NForm>
          <div v-else class="detail-kv-grid">
            <div>
              <span>{{ t('financeAccountName') }}</span>
              <b>{{ activeTx.account_id ? (accountMap.get(activeTx.account_id)?.name ?? activeTx.account_id.slice(0, 8)) : '—' }}</b>
            </div>
            <div>
              <span>{{ t('enterprise') }}</span>
              <b>{{ activeTx.enterprise_id ? (enterpriseMap.get(activeTx.enterprise_id)?.name ?? activeTx.enterprise_id.slice(0, 8)) : '—' }}</b>
            </div>
          </div>
        </section>

        <!-- Receipts section -->
        <section class="review-box" data-testid="finance-review-receipts">
          <h3>{{ t('financeReceiptSection') }}</h3>
          <p v-if="receiptAction.error.value" class="alert" role="alert">{{ t(receiptAction.error.value) }}</p>
          <div v-if="receiptKeys(activeTx).length" class="receipt-list">
            <div v-for="key in receiptKeys(activeTx)" :key="key" class="receipt-row">
              <div class="m-cell-stack">
                <span class="mono receipt-key">{{ key }}</span>
                <span v-if="signedReceipts[key]" class="m-cell-secondary">
                  {{ t('financeReceiptSignedHint') }}
                </span>
              </div>
              <NButton
                size="tiny"
                :loading="receiptAction.busy.value"
                :data-testid="'finance-receipt-sign-' + key"
                @click="signReceipt(key)"
              >
                {{ t('financeSignDownload') }}
              </NButton>
            </div>
          </div>
          <p v-else class="muted">{{ t('financeNoReceipts') }}</p>
        </section>
      </div>

      <template v-if="activeTx" #footer>
        <NButton :disabled="saveAction.busy.value" @click="reviewOpen = false">{{ t('close') }}</NButton>
        <template v-if="activeTx.status === 'PENDING_REVIEW' && canOperate">
          <NButton
            type="error"
            ghost
            :loading="saveAction.busy.value"
            data-testid="finance-review-void-btn"
            @click="submitReview('VOID')"
          >
            {{ t('financeVoidTx') }}
          </NButton>
          <NButton
            type="primary"
            :loading="saveAction.busy.value"
            data-testid="finance-review-confirm-btn"
            @click="submitReview('CONFIRMED')"
          >
            {{ t('financeConfirmTx') }}
          </NButton>
        </template>
      </template>
    </MFormDrawer>
  </div>
</template>

<style scoped>
.tx-root {
  display: grid;
  gap: 16px;
}
.tx-kpi-strip {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  gap: 12px;
}
.tx-kpi {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: 6px;
  padding: 14px 18px;
  text-align: left;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
  cursor: pointer;
  transition: border-color 0.16s ease, background-color 0.16s ease, transform 0.16s ease;
}
.tx-kpi:hover {
  border-color: var(--border-strong);
  transform: translateY(-1px);
}
.tx-kpi.is-active {
  border-color: var(--brand-accent);
  background: var(--brand-accent-soft);
}
.tx-kpi__top {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  font-size: 12.5px;
  font-weight: 550;
  color: var(--text-secondary);
}
.tx-kpi__dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: var(--border-strong);
}
.tx-kpi.is-warning .tx-kpi__dot { background: var(--warning); }
.tx-kpi.is-success .tx-kpi__dot { background: var(--success); }
.tx-kpi.is-danger .tx-kpi__dot { background: var(--danger); }
.tx-kpi strong {
  font-size: 24px;
  line-height: 1.2;
  font-weight: 700;
  color: var(--ink);
  font-variant-numeric: tabular-nums;
}
.tx-kpi.is-active strong {
  color: var(--accent-text);
}

.m-surface-card {
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
  padding: 20px 22px;
}
.tx-toolbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-wrap: wrap;
  margin-bottom: 16px;
}
.tx-filters {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}
.tx-search {
  width: min(250px, 100%);
}
.tx-filters :deep(.n-select) {
  width: 158px;
  max-width: 100%;
}

:deep(.tx-missing-account) {
  font-size: 13px;
  font-weight: 600;
  color: var(--warning);
}
:deep(.tx-amount-cell) {
  display: flex;
  flex-direction: column;
  align-items: flex-end;
  gap: 2px;
}
:deep(.tx-cash-caption) {
  font-size: 11.5px;
  color: var(--text-muted);
}

.drawer-stack {
  display: grid;
  gap: 18px;
}
.review-hero {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 16px 18px;
  border-radius: 10px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
}
.review-hero__dir {
  font-size: 12px;
  color: var(--text-muted);
}
.review-hero__amount {
  font-size: 26px;
  font-weight: 700;
  color: var(--ink);
  font-variant-numeric: tabular-nums;
}
.review-hero__amount.is-success {
  color: var(--success);
}
.detail-kv-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px;
}
.detail-kv-grid > div {
  padding: 11px 14px;
  border-radius: 9px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
}
.detail-kv-grid span {
  display: block;
  font-size: 12px;
  color: var(--text-muted);
  margin-bottom: 4px;
}
.detail-kv-grid b {
  font-size: 14px;
  color: var(--ink);
}
.review-box {
  display: grid;
  gap: 12px;
  padding: 16px;
  border-radius: 10px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
}
.review-box h3 {
  margin: 0;
  font-size: 14px;
  font-weight: 650;
  color: var(--ink);
}
.receipt-list {
  display: grid;
  gap: 8px;
}
.receipt-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 10px 12px;
  border-radius: 8px;
  background: var(--nav);
}
.receipt-key {
  font-size: 12.5px;
  color: var(--ink);
  overflow-wrap: anywhere;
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

@media (max-width: 900px) {
  .tx-kpi-strip {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}
</style>
