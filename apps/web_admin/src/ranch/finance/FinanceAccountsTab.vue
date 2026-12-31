<script setup lang="ts">
import { computed, h, reactive, ref } from 'vue'
import {
  NButton,
  NCheckbox,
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
import { useActiveSwitch } from '../useActiveSwitch'
import Choice from '../../Choice.vue'
import {
  MConfirmModal,
  MDataTable,
  MFormDrawer,
  MStatusTag,
  inputTestAttrs,
} from '../../components/ui'
import {
  ALL_SECTIONS,
  TAX_CODES,
  type TaxCode,
  NON_SENSITIVE_SECTIONS,
  type FinanceAccount,
  type FinanceSection,
  type FinanceTemplate,
} from '../finance'
import { useAction, useRanch } from '../workspace'

const props = defineProps<{
  accounts: FinanceAccount[]
  loading: boolean
  canAdmin: boolean
  canSeeSensitive: boolean
}>()

const emit = defineEmits<{
  changed: []
  updated: [account: FinanceAccount]
}>()

const { t } = useI18n()
const { api } = useRanch()
const toast = useMessage()
const saveAction = useAction()
const templateAction = useAction()
const renderActive = useActiveSwitch<FinanceAccount>('/finance/accounts', 'finance-account', saved => {
  emit('updated', saved)
})

const q = ref('')
const showInactive = ref(false)
const visibleSections = computed<readonly FinanceSection[]>(() =>
  props.canSeeSensitive ? ALL_SECTIONS : NON_SENSITIVE_SECTIONS,
)

const filtered = computed(() =>
  props.accounts.filter(a => {
    if (!props.canSeeSensitive && a.section === 'LABOUR') return false
    if (!showInactive.value && !a.is_active) return false
    const term = q.value.trim().toLowerCase()
    if (!term) return true
    return a.account_code.toLowerCase().includes(term) || a.name.toLowerCase().includes(term)
  }),
)

const grouped = computed(() =>
  visibleSections.value.map(section => ({
    section,
    items: filtered.value.filter(a => a.section === section),
  })),
)

async function applyTemplate(template: FinanceTemplate) {
  await templateAction.run(async () => {
    await api('/finance/templates/apply', 'POST', { template })
    toast.success(t('saved'))
    emit('changed')
  })
}

// Create / Edit drawer
const drawerOpen = ref(false)
const editing = ref<FinanceAccount | null>(null)
const form = reactive({
  account_code: '',
  name: '',
  section: 'DIRECT_COST' as FinanceSection,
  default_tax_code: 'GST_10' as TaxCode,
  default_is_cash: true,
  sort_order: 0,
  is_active: true,
})

function openDrawer(account?: FinanceAccount, presetSection?: FinanceSection) {
  saveAction.error.value = ''
  editing.value = account ?? null
  if (account) {
    form.account_code = account.account_code
    form.name = account.name
    form.section = account.section
    form.default_tax_code = account.default_tax_code
    form.default_is_cash = account.default_is_cash
    form.sort_order = account.sort_order
    form.is_active = account.is_active
  } else {
    form.account_code = ''
    form.name = ''
    form.section = presetSection ?? 'DIRECT_COST'
    form.default_tax_code = form.section === 'LABOUR' ? 'BAS_EXCLUDED' : 'GST_10'
    form.default_is_cash = true
    form.sort_order = 0
    form.is_active = true
  }
  drawerOpen.value = true
}

function submitAccount() {
  void saveAction.run(async () => {
    if (editing.value) {
      await api(`/finance/accounts/${editing.value.id}`, 'PATCH', {
        name: form.name.trim(),
        section: form.section,
        default_tax_code: form.default_tax_code,
        is_active: form.is_active,
      })
    } else {
      await api('/finance/accounts', 'POST', {
        account_code: form.account_code.trim(),
        name: form.name.trim(),
        section: form.section,
        default_tax_code: form.default_tax_code,
        default_is_cash: form.default_is_cash,
        sort_order: Number(form.sort_order) || 0,
      })
    }
    drawerOpen.value = false
    toast.success(t('saved'))
    emit('changed')
  })
}

// Deactivate modal
const deactivateTarget = ref<FinanceAccount | null>(null)
function openDeactivate(account: FinanceAccount) {
  saveAction.error.value = ''
  deactivateTarget.value = account
}
function confirmDeactivate() {
  if (!deactivateTarget.value) return
  void saveAction.run(async () => {
    await api(`/finance/accounts/${deactivateTarget.value!.id}`, 'DELETE')
    deactivateTarget.value = null
    toast.success(t('saved'))
    emit('changed')
  })
}

const SECTION_DOT: Record<FinanceSection, string> = {
  INCOME: 'var(--success)',
  DIRECT_COST: 'var(--brand-accent)',
  LABOUR: 'var(--warning)',
  OVERHEAD: 'var(--text-secondary)',
}

const columns = computed<DataTableColumns<FinanceAccount>>(() => {
  const cols: DataTableColumns<FinanceAccount> = [
    {
      key: 'code',
      title: t('financeAccountCode'),
      width: 120,
      render: a => h('span', { class: 'mono acc-code' }, a.account_code),
    },
    {
      key: 'name',
      title: t('financeAccountName'),
      minWidth: 210,
      render: a => h('span', { class: 'm-cell-primary' }, a.name),
    },
    {
      key: 'default_tax_code',
      title: t('financeDefaultTax'),
      width: 205,
      render: a => t('financeTax_' + a.default_tax_code),
    },
    {
      key: 'cash',
      title: t('financeCashTag'),
      width: 110,
      render: a =>
        h(
          NTag,
          { size: 'tiny', round: true, bordered: false, type: a.default_is_cash ? 'info' : 'default' },
          { default: () => t(a.default_is_cash ? 'financeCashTag' : 'financeNonCashTag') },
        ),
    },
    {
      key: 'status',
      title: t('status'),
      width: 110,
      render: a => props.canAdmin ? renderActive(a) : h(MStatusTag, { status: a.is_active ? 'active' : 'inactive', dot: true }),
    },
  ]
  if (props.canAdmin) {
    cols.push({
      key: 'actions',
      title: t('actions'),
      align: 'right',
      width: 150,
      render: a =>
        h('div', { class: 'acc-actions-cell' }, [
          h(
            'button',
            {
              type: 'button',
              class: 'text-btn',
              'data-testid': 'finance-account-edit-' + a.id,
              onClick: () => openDrawer(a),
            },
            t('edit'),
          ),
          a.is_active
            ? h(
                'button',
                {
                  type: 'button',
                  class: 'text-btn danger',
                  'data-testid': 'finance-account-deactivate-' + a.id,
                  onClick: () => openDeactivate(a),
                },
                t('inactive'),
              )
            : null,
        ]),
    })
  }
  return cols
})

defineExpose({ openDrawer })
</script>

<template>
  <div class="acc-root">
    <!-- Empty accounts template onboarding -->
    <section v-if="!accounts.length" class="template-banner" data-testid="finance-accounts-template-onboarding">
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
            data-testid="finance-accounts-apply-livestock-btn"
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
            data-testid="finance-accounts-apply-mixed-btn"
            @click="applyTemplate('AU_MIXED_FARM')"
          >
            {{ t('financeApplyTemplate') }}
          </NButton>
        </article>
      </div>
    </section>

    <template v-else>
      <div class="acc-toolbar">
        <NInput
          v-model:value="q"
          clearable
          class="acc-search"
          :placeholder="t('financeSearchAccount')"
          :input-props="inputTestAttrs('finance-account-search-input', { type: 'search', 'aria-label': t('financeAccountName') })"
        />
        <NCheckbox v-model:checked="showInactive" data-testid="finance-account-show-inactive">
          {{ t('financeShowInactive') }}
        </NCheckbox>
      </div>

      <section
        v-for="group in grouped"
        :key="group.section"
        class="acc-group-card"
        :data-testid="'finance-account-group-' + group.section"
      >
        <header class="acc-group-head">
          <div class="acc-group-title">
            <span class="acc-sec-dot" :style="{ backgroundColor: SECTION_DOT[group.section] }" />
            <h2>{{ t('financeSection_' + group.section) }}</h2>
            <NTag size="tiny" round :bordered="false">{{ group.items.length }}</NTag>
          </div>
          <NButton
            v-if="canAdmin"
            size="tiny"
            quaternary
            :data-testid="'finance-account-add-' + group.section"
            @click="openDrawer(undefined, group.section)"
          >
            + {{ t('financeAddAccount') }}
          </NButton>
        </header>

        <MDataTable
          :columns="columns"
          :data="group.items"
          :row-key="row => row.id"
          :row-props="row => ({ 'data-testid': 'finance-account-row-' + row.id })"
          :loading="loading"
          :filtered="!!q.trim()"
          empty-label="financeNoAccountsInSection"
          size="small"
          :scroll-x="840"
          @clear="q = ''"
        />
      </section>
    </template>

    <!-- Create / Edit Account Drawer -->
    <MFormDrawer
      :show="drawerOpen"
      :title="t(editing ? 'financeEditAccount' : 'financeAddAccount')"
      :busy="saveAction.busy.value"
      :error="saveAction.error.value"
      action="save"
      :disabled="!form.name.trim() || (!editing && !form.account_code.trim())"
      submit-test-id="finance-account-submit-btn"
      @cancel="drawerOpen = false"
      @submit="submitAccount"
    >
      <NForm label-placement="top" :show-feedback="false" class="drawer-stack" @submit.prevent="submitAccount">
        <div class="m-form-grid">
          <NFormItem :label="t('financeAccountCode')" required>
            <NInput
              v-model:value="form.account_code"
              clearable
              :maxlength="24"
              :disabled="!!editing"
              :input-props="inputTestAttrs('finance-account-code-input', { required: true, 'aria-label': t('financeAccountCode') })"
            />
          </NFormItem>
          <NFormItem :label="t('financeAccountSection')" required>
            <Choice
              v-model="form.section"
              :items="visibleSections"
              prefix="financeSection_"
              data-testid="finance-account-section-select"
              @change="section => form.default_tax_code = section === 'LABOUR' ? 'BAS_EXCLUDED' : 'GST_10'"
            />
          </NFormItem>
          <NFormItem :label="t('financeDefaultTax')" required>
            <Choice v-model="form.default_tax_code" :items="TAX_CODES" prefix="financeTax_" data-testid="finance-account-tax-select" />
          </NFormItem>
          <NFormItem :label="t('financeAccountName')" class="span-all" required>
            <NInput
              v-model:value="form.name"
              clearable
              :maxlength="100"
              :input-props="inputTestAttrs('finance-account-name-input', { required: true, 'aria-label': t('financeAccountName') })"
            />
          </NFormItem>
          <NFormItem v-if="!editing" :label="t('financeSortOrder')">
            <NInputNumber
              v-model:value="form.sort_order"
              :show-button="false"
              :precision="0"
              :input-props="inputTestAttrs('finance-account-sort-input', { 'aria-label': t('financeSortOrder') })"
            />
          </NFormItem>
        </div>

        <div v-if="!editing" class="check-card">
          <NSwitch v-model:value="form.default_is_cash" data-testid="finance-account-cash-checkbox" />
          <span>{{ t('financeDefaultCash') }}</span>
        </div>

        <div v-else class="check-card">
          <NSwitch v-model:value="form.is_active" data-testid="finance-account-active-checkbox" />
          <span>{{ t('active') }}</span>
        </div>
      </NForm>
    </MFormDrawer>

    <!-- Deactivate Account Modal -->
    <MConfirmModal
      :show="!!deactivateTarget"
      :title="t('financeDeactivateAccount')"
      :subject="deactivateTarget ? `${deactivateTarget.account_code} · ${deactivateTarget.name}` : ''"
      :description="t('financeDeactivateAccountHint')"
      action="inactive"
      danger
      :busy="saveAction.busy.value"
      :error="saveAction.error.value"
      confirm-test-id="finance-account-deactivate-confirm-btn"
      @cancel="deactivateTarget = null"
      @confirm="confirmDeactivate"
    />
  </div>
</template>

<style scoped>
.acc-root {
  display: grid;
  gap: 16px;
}
.template-banner {
  padding: 22px 24px;
  border-radius: var(--radius-card);
  background: var(--brand-accent-soft);
  border: 1px solid var(--brand-accent-border);
  display: grid;
  gap: 16px;
}
.template-banner__head h2 {
  margin: 0;
  font-size: 18px;
  font-weight: 650;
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
}
.template-card p {
  margin: 0;
  font-size: 13px;
  color: var(--text-secondary);
  line-height: 1.55;
  flex: 1;
}

.acc-toolbar {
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
.acc-search {
  width: min(260px, 100%);
}
.acc-toggle {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  font-size: 13.5px;
  color: var(--text-secondary);
  cursor: pointer;
}

.acc-group-card {
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
  padding: 16px 18px 10px;
  display: grid;
  gap: 10px;
}
.acc-group-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
}
.acc-group-title {
  display: inline-flex;
  align-items: center;
  gap: 8px;
}
.acc-group-title h2 {
  margin: 0;
  font-size: 15.5px;
  font-weight: 650;
  color: var(--ink);
}
.acc-sec-dot {
  width: 8px;
  height: 8px;
  border-radius: 50%;
  flex: none;
}

:deep(.acc-code) {
  font-weight: 600;
  color: var(--text-secondary);
}
:deep(.acc-actions-cell) {
  display: inline-flex;
  align-items: center;
  justify-content: flex-end;
  gap: 12px;
}

.drawer-stack {
  display: grid;
  gap: 16px;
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
