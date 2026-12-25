<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import { NButton, NTag } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { useRoute, useRouter } from 'vue-router'
import { MPageShell } from '../components/ui'
import FinanceAccountsTab from './finance/FinanceAccountsTab.vue'
import FinanceBudgetTab from './finance/FinanceBudgetTab.vue'
import FinanceBvaTab from './finance/FinanceBvaTab.vue'
import FinanceTransactionsTab from './finance/FinanceTransactionsTab.vue'
import IconGlyph from './IconGlyph.vue'
import MlaMarketTicker from './MlaMarketTicker.vue'
import type { BudgetPlan, FinanceAccount, FinanceTransaction } from './finance'
import { useAction, useRanch, type Enterprise } from './workspace'

type FinanceTab = 'bva' | 'budget' | 'transactions' | 'accounts'
const VALID_TABS: readonly FinanceTab[] = ['bva', 'budget', 'transactions', 'accounts']

const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const {
  apiV2,
  canReadFinance,
  canOperateFinance,
  canAdminFinance,
  canSeeFinanceSensitive,
} = useRanch()
const { busy, error, run } = useAction()

const tab = ref<FinanceTab>('bva')
const accounts = ref<FinanceAccount[]>([])
const plans = ref<BudgetPlan[]>([])
const enterprises = ref<Enterprise[]>([])
const transactions = ref<FinanceTransaction[]>([])
const selectedPlanId = ref('')

const bvaRef = ref<InstanceType<typeof FinanceBvaTab>>()
const budgetRef = ref<InstanceType<typeof FinanceBudgetTab>>()
const txRef = ref<InstanceType<typeof FinanceTransactionsTab>>()
const accRef = ref<InstanceType<typeof FinanceAccountsTab>>()

watch(
  () => route.query.tab,
  raw => {
    const candidate = String(raw || 'bva') as FinanceTab
    tab.value = VALID_TABS.includes(candidate) ? candidate : 'bva'
  },
  { immediate: true },
)

function selectTab(next: FinanceTab) {
  tab.value = next
  void router.replace({ query: { ...route.query, tab: next } })
}

const pendingReviewCount = computed(
  () => transactions.value.filter(tx => tx.status === 'PENDING_REVIEW').length,
)

async function refresh() {
  if (!canReadFinance) return
  await run(async () => {
    const [accList, planList, txList, entList] = await Promise.all([
      apiV2<FinanceAccount[]>('/finance/accounts'),
      apiV2<BudgetPlan[]>('/finance/plans'),
      apiV2<FinanceTransaction[]>('/finance/transactions'),
      apiV2<Enterprise[]>('/enterprises').catch(() => [] as Enterprise[]),
    ])
    accounts.value = accList
    plans.value = planList
    transactions.value = txList
    enterprises.value = entList
    if (!selectedPlanId.value || !planList.some(p => p.id === selectedPlanId.value)) {
      selectedPlanId.value = planList[0]?.id ?? ''
    }
  })
  if (tab.value === 'bva') void bvaRef.value?.reload()
  if (tab.value === 'budget') void budgetRef.value?.reload()
}

function handlePlanCreated(created: BudgetPlan) {
  plans.value = [created, ...plans.value.filter(p => p.id !== created.id)]
  selectedPlanId.value = created.id
}

function openCreatePlanFromBva() {
  selectTab('budget')
  requestAnimationFrame(() => budgetRef.value?.openCreatePlan())
}

onMounted(refresh)
</script>

<template>
  <MPageShell
    v-if="canReadFinance"
    :subtitle="t('financeGuide')"
    :busy="busy"
    :error="error"
    frameless
    refresh-test-id="finance-refresh-btn"
    @refresh="refresh"
  >
    <template #actions>
      <NButton
        v-if="tab === 'budget' && canOperateFinance"
        type="primary"
        data-testid="finance-create-plan-btn"
        :disabled="busy"
        @click="budgetRef?.openCreatePlan()"
      >
        <template #icon><IconGlyph name="plus" /></template>
        {{ t('financeCreatePlan') }}
      </NButton>
      <NButton
        v-else-if="tab === 'transactions' && canOperateFinance"
        type="primary"
        data-testid="finance-create-tx-btn"
        :disabled="busy"
        @click="txRef?.openCreate()"
      >
        <template #icon><IconGlyph name="plus" /></template>
        {{ t('financeAddTx') }}
      </NButton>
      <NButton
        v-else-if="tab === 'accounts' && canAdminFinance"
        type="primary"
        data-testid="finance-create-account-btn"
        :disabled="busy"
        @click="accRef?.openDrawer()"
      >
        <template #icon><IconGlyph name="plus" /></template>
        {{ t('financeAddAccount') }}
      </NButton>
    </template>

    <template #tabs>
      <div class="finance-tabs-bar">
        <div class="tabs finance-tabs">
          <button
            v-for="item in VALID_TABS"
            :key="item"
            type="button"
            :data-testid="'finance-tab-' + item"
            :aria-pressed="tab === item"
            @click="selectTab(item)"
          >
            <span>{{ t('financeTab_' + item) }}</span>
            <NTag
              v-if="item === 'transactions' && pendingReviewCount > 0"
              class="finance-tab-badge"
              size="tiny"
              round
              :bordered="false"
              type="warning"
            >
              {{ pendingReviewCount }}
            </NTag>
          </button>
        </div>
      </div>
    </template>

    <!-- Compact AU MLA Market Ticker (auto-hides when available=false) -->
    <MlaMarketTicker />

    <FinanceBvaTab
      v-if="tab === 'bva'"
      ref="bvaRef"
      v-model:selected-plan-id="selectedPlanId"
      :plans="plans"
      :enterprises="enterprises"
      :can-operate="canOperateFinance"
      :can-see-sensitive="canSeeFinanceSensitive"
      @create-plan="openCreatePlanFromBva"
    />

    <FinanceBudgetTab
      v-else-if="tab === 'budget'"
      ref="budgetRef"
      v-model:selected-plan-id="selectedPlanId"
      :accounts="accounts"
      :plans="plans"
      :enterprises="enterprises"
      :can-operate="canOperateFinance"
      :can-admin="canAdminFinance"
      :can-see-sensitive="canSeeFinanceSensitive"
      @plan-created="handlePlanCreated"
      @template-applied="refresh"
      @lines-saved="bvaRef?.reload()"
    />

    <FinanceTransactionsTab
      v-else-if="tab === 'transactions'"
      ref="txRef"
      :transactions="transactions"
      :accounts="accounts"
      :enterprises="enterprises"
      :loading="busy"
      :can-operate="canOperateFinance"
      :can-see-sensitive="canSeeFinanceSensitive"
      @changed="refresh"
    />

    <FinanceAccountsTab
      v-else
      ref="accRef"
      :accounts="accounts"
      :loading="busy"
      :can-admin="canAdminFinance"
      :can-see-sensitive="canSeeFinanceSensitive"
      @changed="refresh"
    />
  </MPageShell>

  <p v-else class="hint" data-testid="finance-denied-hint">{{ t('denied') }}</p>
</template>

<style scoped>
.finance-tabs-bar {
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
  padding: 4px 18px 0;
}
.finance-tabs {
  margin: 0;
  border-bottom: none;
}
.finance-tabs button {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}
.finance-tab-badge {
  font-variant-numeric: tabular-nums;
}
</style>
