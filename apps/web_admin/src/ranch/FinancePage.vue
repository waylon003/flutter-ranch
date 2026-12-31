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
  api,
  canReadFinance,
  canOperateFinance,
  canAdminFinance,
  canSeeFinanceSensitive,
} = useRanch()
const { busy, error, run } = useAction()

const tab = ref<FinanceTab>('bva')
const loaded = ref(false)
const accounts = ref<FinanceAccount[]>([])
const plans = ref<BudgetPlan[]>([])
const enterprises = ref<Enterprise[]>([])
const transactions = ref<FinanceTransaction[]>([])
const selectedPlanId = ref('')

const hasAccounts = computed(() => accounts.value.length > 0)
const hasPlans = computed(() => plans.value.length > 0)
const showOnboarding = computed(() => loaded.value && (!hasAccounts.value || !hasPlans.value))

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
      api<FinanceAccount[]>('/finance/accounts'),
      api<BudgetPlan[]>('/finance/plans'),
      api<FinanceTransaction[]>('/finance/transactions'),
      api<Enterprise[]>('/enterprises').catch(() => [] as Enterprise[]),
    ])
    accounts.value = accList
    plans.value = planList
    transactions.value = txList
    enterprises.value = entList
    if (!selectedPlanId.value || !planList.some(p => p.id === selectedPlanId.value)) {
      selectedPlanId.value = planList[0]?.id ?? ''
    }
    loaded.value = true
  })
  if (tab.value === 'bva') void bvaRef.value?.reload()
  if (tab.value === 'budget') void budgetRef.value?.reload()
}

function handlePlanCreated(created: BudgetPlan) {
  plans.value = [created, ...plans.value.filter(p => p.id !== created.id)]
  selectedPlanId.value = created.id
}

function openCreatePlanFromBva() {
  if (!hasAccounts.value) return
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
      <NButton v-if="tab === 'transactions'" data-testid="finance-tx-export-btn" :disabled="busy" @click="txRef?.openExport()">
        <template #icon><IconGlyph name="download" :size="15" /></template>
        {{ t('financeExport') }}
      </NButton>
      <NButton
        v-if="tab === 'budget' && canOperateFinance"
        :type="hasAccounts ? 'primary' : 'default'"
        data-testid="finance-create-plan-btn"
        :disabled="busy || !hasAccounts"
        :title="!hasAccounts ? t('financeStep2LockedHint') : undefined"
        @click="budgetRef?.openCreatePlan()"
      >
        <template #icon><IconGlyph :name="hasAccounts ? 'plus' : 'lock'" :size="15" /></template>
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

    <!-- Cold-start 3-step sequential onboarding bar -->
    <section v-if="showOnboarding" class="finance-onboarding" data-testid="finance-onboarding-bar">
      <div class="finance-onboarding__head">
        <h2>{{ t('financeOnboardingTitle') }}</h2>
        <p>{{ t('financeOnboardingSubtitle') }}</p>
      </div>
      <ol class="finance-stepper">
        <li
          class="finance-step"
          :class="hasAccounts ? 'is-done' : 'is-active'"
          data-testid="finance-onboarding-step-1"
        >
          <div class="finance-step__top">
            <span class="finance-step__num" aria-hidden="true">
              <IconGlyph v-if="hasAccounts" name="check" :size="14" />
              <template v-else>1</template>
            </span>
            <strong class="finance-step__title">{{ t('financeStep1Title') }}</strong>
            <NTag v-if="hasAccounts" size="tiny" round :bordered="false" type="success">
              {{ t('financeStepDoneTag') }}
            </NTag>
          </div>
          <p class="finance-step__desc">{{ t(hasAccounts ? 'financeStep1Done' : 'financeStep1Desc') }}</p>
          <div v-if="!hasAccounts" class="finance-step__foot">
            <NButton
              v-if="tab !== 'budget' && tab !== 'accounts'"
              size="small"
              type="primary"
              data-testid="finance-onboarding-step1-btn"
              @click="selectTab('budget')"
            >
              {{ t('financeStep1Action') }}
            </NButton>
            <span v-else class="finance-step__hint">{{ t('financeStep1Current') }}</span>
          </div>
        </li>

        <li
          class="finance-step"
          :class="hasPlans ? 'is-done' : hasAccounts ? 'is-active' : 'is-locked'"
          data-testid="finance-onboarding-step-2"
        >
          <div class="finance-step__top">
            <span class="finance-step__num" aria-hidden="true">
              <IconGlyph v-if="hasPlans" name="check" :size="14" />
              <IconGlyph v-else-if="!hasAccounts" name="lock" :size="13" />
              <template v-else>2</template>
            </span>
            <strong class="finance-step__title">{{ t('financeStep2Title') }}</strong>
            <NTag v-if="hasPlans" size="tiny" round :bordered="false" type="success">
              {{ t('financeStepDoneTag') }}
            </NTag>
            <NTag v-else-if="!hasAccounts" size="tiny" round :bordered="false">
              {{ t('financeStepLockedTag') }}
            </NTag>
          </div>
          <p class="finance-step__desc">
            {{ t(hasPlans ? 'financeStep2Done' : hasAccounts ? 'financeStep2Desc' : 'financeStep2LockedHint') }}
          </p>
          <div v-if="!hasPlans && canOperateFinance" class="finance-step__foot">
            <NButton
              size="small"
              :type="hasAccounts && tab !== 'budget' ? 'primary' : 'default'"
              :disabled="!hasAccounts || busy"
              data-testid="finance-onboarding-create-plan-btn"
              @click="openCreatePlanFromBva"
            >
              <template v-if="!hasAccounts" #icon><IconGlyph name="lock" :size="13" /></template>
              {{ t('financeCreatePlan') }}
            </NButton>
          </div>
        </li>

        <li
          class="finance-step"
          :class="hasPlans ? 'is-active' : 'is-locked'"
          data-testid="finance-onboarding-step-3"
        >
          <div class="finance-step__top">
            <span class="finance-step__num" aria-hidden="true">
              <IconGlyph v-if="!hasPlans" name="lock" :size="13" />
              <template v-else>3</template>
            </span>
            <strong class="finance-step__title">{{ t('financeStep3Title') }}</strong>
            <NTag v-if="!hasPlans" size="tiny" round :bordered="false">
              {{ t('financeStepLockedTag') }}
            </NTag>
          </div>
          <p class="finance-step__desc">{{ t('financeStep3Desc') }}</p>
          <div v-if="!hasPlans" class="finance-step__foot">
            <span class="finance-step__hint">{{ t('financeStep3LockedHint') }}</span>
          </div>
        </li>
      </ol>
    </section>

    <FinanceBvaTab
      v-if="tab === 'bva'"
      ref="bvaRef"
      v-model:selected-plan-id="selectedPlanId"
      :plans="plans"
      :enterprises="enterprises"
      :has-accounts="hasAccounts"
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
      :can-admin="loaded && canAdminFinance"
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
      @updated="saved => accounts = accounts.map(row => row.id === saved.id ? saved : row)"
      :accounts="accounts"
      :loading="busy"
      :can-admin="loaded && canAdminFinance"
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
.finance-onboarding {
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
  padding: 18px 20px;
  display: grid;
  gap: 14px;
}
.finance-onboarding__head h2 {
  margin: 0;
  font-size: 16px;
  font-weight: 650;
  color: var(--ink);
}
.finance-onboarding__head p {
  margin: 4px 0 0;
  font-size: 13px;
  color: var(--text-secondary);
}
.finance-stepper {
  list-style: none;
  margin: 0;
  padding: 0;
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 12px;
}
.finance-step {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding: 14px 16px;
  border-radius: 10px;
  border: 1px solid var(--border-hairline);
  background: var(--nav);
  transition: border-color 150ms var(--ease-ui), background-color 150ms var(--ease-ui);
}
.finance-step.is-active {
  background: var(--brand-accent-soft);
  border-color: var(--brand-accent-border);
}
.finance-step.is-done {
  background: var(--success-bg);
  border-color: var(--success-border);
}
.finance-step.is-locked {
  opacity: 0.72;
}
.finance-step__top {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}
.finance-step__num {
  width: 22px;
  height: 22px;
  border-radius: 50%;
  display: inline-grid;
  place-items: center;
  font-size: 12px;
  font-weight: 700;
  flex: none;
  background: var(--bg-subtle);
  color: var(--text-secondary);
}
.finance-step.is-active .finance-step__num {
  background: var(--brand-accent);
  color: #FFFFFF;
}
.finance-step.is-done .finance-step__num {
  background: var(--success);
  color: #FFFFFF;
}
.finance-step__title {
  font-size: 14px;
  font-weight: 650;
  color: var(--ink);
}
.finance-step__desc {
  margin: 0;
  font-size: 12.5px;
  line-height: 1.5;
  color: var(--text-secondary);
  flex: 1;
}
.finance-step__foot {
  display: flex;
  align-items: center;
  gap: 8px;
  margin-top: 2px;
}
.finance-step__hint {
  font-size: 12px;
  font-weight: 550;
  color: var(--accent-text);
}
.finance-step.is-locked .finance-step__hint {
  color: var(--text-muted);
}
@media (max-width: 900px) {
  .finance-stepper {
    grid-template-columns: minmax(0, 1fr);
  }
}
</style>
