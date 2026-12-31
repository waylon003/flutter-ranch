<script setup lang="ts">
import { computed, h, onMounted, reactive, ref } from 'vue'
import { NButton, NForm, NFormItem, NInput, NSwitch, type DataTableColumns } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { useActiveSwitch } from './useActiveSwitch'
import Choice from '../Choice.vue'
import {
  MDataTable,
  MFormDrawer,
  MPageShell,
  MStatusTag,
  inputTestAttrs,
  renderCellStack,
  type PageKpiItem,
} from '../components/ui'
import IconGlyph from './IconGlyph.vue'
import { useAction, useRanch, type Enterprise } from './workspace'

const { t } = useI18n()
const { api, effectivePerms, date } = useRanch()
const canEdit = computed(() => effectivePerms?.asset.level === 'admin' || effectivePerms?.finance.level === 'admin')

const rows = ref<Enterprise[]>([])
const q = ref('')
const categoryFilter = ref('')
const statusFilter = ref<'active' | 'inactive' | ''>('')
const dialog = ref(false)
const target = ref<Enterprise>()
const form = reactive({ name: '', category: 'SHEEP', unit_basis: 'HEAD', is_active: true })
const categories = ['SHEEP', 'CATTLE', 'CROP', 'FODDER', 'PASTURE', 'OVERHEAD']
const units = computed(() => {
  if (form.category === 'SHEEP' || form.category === 'CATTLE') return ['HEAD', 'DSE']
  return form.category === 'OVERHEAD' ? ['NONE'] : ['HA']
})
const renderActive = useActiveSwitch<Enterprise>('/enterprises', 'enterprise', saved => {
  rows.value = rows.value.map(row => row.id === saved.id ? saved : row)
})
const listAction = useAction()
const saveAction = useAction()

const CATEGORY_DOT: Record<string, string> = {
  SHEEP: '#D96B1B',
  CATTLE: '#78513A',
  CROP: '#1E7A50',
  FODDER: '#B45309',
  PASTURE: '#3F8E67',
  OVERHEAD: '#57534E',
}

const hasFilters = computed(() => !!(q.value.trim() || categoryFilter.value || statusFilter.value))

const filtered = computed(() =>
  rows.value.filter(item => {
    if (categoryFilter.value && item.category !== categoryFilter.value) return false
    if (statusFilter.value === 'active' && !item.is_active) return false
    if (statusFilter.value === 'inactive' && item.is_active) return false
    const term = q.value.trim().toLowerCase()
    if (!term) return true
    return item.name.toLowerCase().includes(term)
  }),
)

const kpis = computed<PageKpiItem[]>(() => {
  const activeCount = rows.value.filter(r => r.is_active).length
  const inactiveCount = rows.value.length - activeCount
  return [
    {
      key: 'all',
      label: t('allEnterprises'),
      value: rows.value.length,
      tone: 'default',
      active: !statusFilter.value && !categoryFilter.value,
      testId: 'enterprise-kpi-all',
    },
    {
      key: 'active',
      label: t('activeCount'),
      value: activeCount,
      tone: 'success',
      active: statusFilter.value === 'active',
      testId: 'enterprise-kpi-active',
    },
    {
      key: 'inactive',
      label: t('inactiveCount'),
      value: inactiveCount,
      tone: 'default',
      active: statusFilter.value === 'inactive',
      testId: 'enterprise-kpi-inactive',
    },
  ]
})

function handleKpiClick(item: PageKpiItem) {
  if (item.key === 'all') {
    statusFilter.value = ''
    categoryFilter.value = ''
  } else if (item.key === 'active') {
    statusFilter.value = statusFilter.value === 'active' ? '' : 'active'
  } else if (item.key === 'inactive') {
    statusFilter.value = statusFilter.value === 'inactive' ? '' : 'inactive'
  }
}

function clearFilters() {
  q.value = ''
  categoryFilter.value = ''
  statusFilter.value = ''
}

function refresh() {
  void listAction.run(async () => {
    rows.value = await api('/enterprises')
  })
}

function open(item?: Enterprise) {
  saveAction.error.value = ''
  target.value = item
  Object.assign(
    form,
    item
      ? {
          name: item.name,
          category: item.category,
          unit_basis: item.unit_basis,
          is_active: item.is_active,
        }
      : { name: '', category: 'SHEEP', unit_basis: 'HEAD', is_active: true },
  )
  dialog.value = true
}

function save() {
  void saveAction.run(async () => {
    const body = { ...form, name: form.name.trim() }
    const saved = target.value
      ? await api<Enterprise>('/enterprises/' + target.value.id, 'PATCH', body)
      : await api<Enterprise>('/enterprises', 'POST', body)
    rows.value = [saved, ...rows.value.filter(row => row.id !== saved.id)]
    dialog.value = false
  })
}

const columns = computed<DataTableColumns<Enterprise>>(() => {
  const base: DataTableColumns<Enterprise> = [
    {
      key: 'name',
      title: t('enterpriseName'),
      minWidth: 220,
      render: item =>
        renderCellStack(
          item.name,
          item.updated_at ? `${t('stamp')} ${date(item.updated_at)}` : undefined,
        ),
    },
    {
      key: 'category',
      title: t('enterpriseCategory'),
      width: 160,
      render: item =>
        h('span', { class: 'enterprise-cat-pill' }, [
          h('span', { class: 'enterprise-cat-dot', style: { backgroundColor: CATEGORY_DOT[item.category] ?? '#78716C' } }),
          h('span', t('enterprise_' + item.category)),
        ]),
    },
    {
      key: 'unit_basis',
      title: t('enterpriseUnit'),
      width: 140,
      render: item => h('span', { class: 'enterprise-unit-pill' }, t('enterprise_unit_' + item.unit_basis)),
    },
    {
      key: 'status',
      title: t('status'),
      width: 120,
      render: item => canEdit.value ? renderActive(item) : h(MStatusTag, { status: item.is_active ? 'active' : 'inactive', dot: true }),
    },
  ]

  if (canEdit.value) {
    base.push({
      key: 'actions',
      title: t('actions'),
      align: 'right',
      width: 110,
      render: item =>
        h(
          'button',
          {
            type: 'button',
            class: 'text-btn',
            'data-testid': 'enterprise-edit-' + item.id,
            disabled: saveAction.busy.value,
            onClick: () => open(item),
          },
          t('edit'),
        ),
    })
  }
  return base
})

onMounted(refresh)
</script>

<template>
  <MPageShell
    :subtitle="t('enterpriseGuide')"
    :busy="listAction.busy.value || saveAction.busy.value"
    :error="listAction.error.value"
    :kpis="kpis"
    refresh-test-id="enterprise-refresh-btn"
    @refresh="refresh"
    @kpi-click="handleKpiClick"
  >
    <template #actions>
      <NButton
        v-if="canEdit"
        type="primary"
        data-testid="enterprise-create-btn"
        :disabled="saveAction.busy.value"
        @click="open()"
      >
        <template #icon><IconGlyph name="plus" /></template>
        {{ t('enterpriseCreate') }}
      </NButton>
    </template>

    <template #filters>
      <NInput
        v-model:value="q"
        clearable
        class="enterprise-search"
        :placeholder="t('searchEnterprise')"
        :input-props="inputTestAttrs('enterprise-search-input', { type: 'search', 'aria-label': t('enterpriseName') })"
      />
      <Choice
        v-model="categoryFilter"
        :items="categories"
        prefix="enterprise_"
        empty="allCategories"
        data-testid="enterprise-category-filter"
        :aria-label="t('enterpriseCategory')"
      />
      <Choice
        v-model="statusFilter"
        :items="['active', 'inactive']"
        empty="allStatus"
        data-testid="enterprise-status-filter"
        :aria-label="t('status')"
      />
    </template>

    <template v-if="hasFilters" #toolbar-end>
      <NButton size="small" quaternary data-testid="enterprise-reset-filters-btn" @click="clearFilters">
        {{ t('clearFilters') }}
      </NButton>
    </template>

    <MDataTable
      :columns="columns"
      :data="filtered"
      :row-key="row => row.id"
      :row-props="row => ({ 'data-testid': 'enterprise-row-' + row.id })"
      :loading="listAction.busy.value"
      :filtered="hasFilters"
      :scroll-x="620"
      @clear="clearFilters"
    >
      <template #empty-action>
        <NButton v-if="canEdit" data-testid="enterprise-empty-create-btn" size="small" type="primary" @click="open()">
          {{ t('enterpriseCreate') }}
        </NButton>
      </template>
    </MDataTable>
  </MPageShell>

  <MFormDrawer
    :show="dialog"
    :title="t(target ? 'enterpriseEdit' : 'enterpriseCreate')"
    :busy="saveAction.busy.value"
    :error="saveAction.error.value"
    action="save"
    :disabled="!form.name.trim()"
    submit-test-id="enterprise-drawer-submit-btn"
    @cancel="dialog = false"
    @submit="save"
  >
    <NForm label-placement="top" :show-feedback="false" class="enterprise-form" @submit.prevent="save">
      <NFormItem :label="t('enterpriseName')" required>
        <NInput
          v-model:value="form.name"
          clearable
          :placeholder="t('enterpriseName')"
          :input-props="inputTestAttrs('enterprise-name-input', { maxlength: 80, required: true, 'aria-label': t('enterpriseName') })"
        />
      </NFormItem>

      <div class="m-form-grid">
        <NFormItem :label="t('enterpriseCategory')">
          <Choice
            v-model="form.category"
            :items="categories"
            prefix="enterprise_"
            data-testid="enterprise-category-select"
            @change="form.unit_basis = units[0]!"
          />
        </NFormItem>

        <NFormItem :label="t('enterpriseUnit')">
          <Choice
            v-model="form.unit_basis"
            :items="units"
            prefix="enterprise_unit_"
            data-testid="enterprise-unit-select"
          />
        </NFormItem>
      </div>

      <div class="active-toggle-card">
        <NSwitch v-model:value="form.is_active" data-testid="enterprise-active-checkbox" />
        <span class="active-toggle-card__text">
          <b>{{ t('active') }}</b>
          <small>{{ t('enterpriseActiveHint') }}</small>
        </span>
      </div>
    </NForm>
  </MFormDrawer>
</template>

<style scoped>
.enterprise-search {
  width: min(260px, 100%);
}
:deep(.enterprise-cat-pill) {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  font-weight: 500;
  color: var(--ink);
}
:deep(.enterprise-cat-dot) {
  width: 8px;
  height: 8px;
  border-radius: 50%;
  flex: none;
}
:deep(.enterprise-unit-pill) {
  display: inline-flex;
  padding: 2px 9px;
  border-radius: 6px;
  background: var(--bg-subtle);
  color: var(--text-secondary);
  font-size: 12.5px;
  font-weight: 550;
}
.enterprise-form {
  display: grid;
  gap: 18px;
}
.enterprise-form__pair {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 14px;
}
.drawer-field {
  display: grid;
  gap: 7px;
}
.drawer-field__label {
  font-size: 13.5px;
  font-weight: 600;
  color: var(--ink);
}
.active-toggle-card {
  display: flex;
  align-items: flex-start;
  gap: 10px;
  padding: 13px 15px;
  border-radius: 10px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
  cursor: pointer;
}
.active-toggle-card input {
  width: 17px;
  height: 17px;
  margin-top: 2px;
  flex: none;
}
.active-toggle-card__text {
  display: grid;
  gap: 3px;
}
.active-toggle-card__text b {
  font-size: 14px;
  color: var(--ink);
}
.active-toggle-card__text small {
  font-size: 12.5px;
  color: var(--text-secondary);
  line-height: 1.45;
}
@media (max-width: 560px) {
  .enterprise-form__pair {
    grid-template-columns: minmax(0, 1fr);
  }
}
</style>
