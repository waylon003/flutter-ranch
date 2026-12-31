<script setup lang="ts">
import { computed, h, onMounted, ref } from 'vue'
import { NButton, NCheckbox, NForm, NFormItem, NInput, NTag, type DataTableColumns } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import Choice from '../Choice.vue'
import RowActions from '../RowActions.vue'
import {
  MConfirmModal,
  MDataTable,
  MFormDrawer,
  MPageShell,
  MPermBadge,
  MStatusTag,
  inputTestAttrs,
  type PageKpiItem,
} from '../components/ui'
import { useSession } from '../session'
import IconGlyph from './IconGlyph.vue'
import { useAction, useRanch, type ModuleLevel, type ModulePerms, type Role } from './workspace'

interface Member {
  id: string
  user_id: string | null
  invitation_code?: string | null
  display_name: string
  identifier_hint?: string
  role: Role
  status: 'active' | 'invited'
  invitation_expires_at: string | null
  effective_perms: ModulePerms
}

const { t } = useI18n()
const { api, date } = useRanch()
const { run, error, busy } = useAction()
const session = useSession()

const list = ref<Member[]>([])
const q = ref('')
const roleFilter = ref('')
const statusFilter = ref<'joined' | 'invited' | 'expired' | ''>('')
const financeOnly = ref(false)
const me = ref('')

const state = (m: Member): 'joined' | 'invited' | 'expired' =>
  m.status === 'active'
    ? 'joined'
    : Date.parse(m.invitation_expires_at!) < Date.now()
      ? 'expired'
      : 'invited'

const rank = (m: Member) =>
  ['owner', 'admin', 'operator', 'viewer'].indexOf(m.role) * 3 +
  ['joined', 'invited', 'expired'].indexOf(state(m))

const hasFilters = computed(() => !!(q.value.trim() || roleFilter.value || statusFilter.value || financeOnly.value))

const filtered = computed(() =>
  list.value
    .filter(m => {
      if (roleFilter.value && m.role !== roleFilter.value) return false
      if (statusFilter.value && state(m) !== statusFilter.value) return false
      if (financeOnly.value && m.effective_perms.finance.level === 'none') return false
      const term = q.value.trim().toLowerCase()
      if (!term) return true
      return [m.display_name, m.identifier_hint ?? ''].some(v => v.toLowerCase().includes(term))
    })
    .sort((a, b) => rank(a) - rank(b)),
)

const actor = computed(() => list.value.find(m => m.user_id === me.value && m.status === 'active'))
const roles = computed<Role[]>(() => {
  if (actor.value?.role === 'owner') return ['admin', 'operator', 'viewer']
  return actor.value?.role === 'admin' ? ['operator', 'viewer'] : []
})

const modal = ref('')
const email = ref('')
const selected = ref<Role>('viewer')
const target = ref<Member>()
const expanded = ref(false)
const modules = ['iot', 'asset', 'task', 'finance'] as const
const levels: ModuleLevel[] = ['none', 'read', 'operate', 'admin']
const limit = computed(() => actor.value?.effective_perms)
const scopes = computed(() => (limit.value?.task.scope === 'all' ? ['all', 'assigned_only'] : ['assigned_only']))

function optionIds(field: string) {
  return ({ value }: { value: string }) => ({ 'data-testid': `member-${field}-option-${value}` })
}
function availableLevels(module: keyof ModulePerms) {
  return levels.slice(0, levels.indexOf(limit.value?.[module].level ?? 'none') + 1)
}
function defaultPermissions(role: Role): ModulePerms {
  if (role === 'owner') return { iot: { level: 'admin' }, asset: { level: 'admin' }, task: { level: 'admin', scope: 'all' }, finance: { level: 'admin', sensitive: true } }
  if (role === 'admin') return { iot: { level: 'admin' }, asset: { level: 'admin' }, task: { level: 'admin', scope: 'all' }, finance: { level: 'operate', sensitive: false } }
  if (role === 'operator') return { iot: { level: 'operate' }, asset: { level: 'operate' }, task: { level: 'operate', scope: 'assigned_only' }, finance: { level: 'none', sensitive: false } }
  return { iot: { level: 'read' }, asset: { level: 'read' }, task: { level: 'read', scope: 'all' }, finance: { level: 'none', sensitive: false } }
}
function bounded(perms: ModulePerms): ModulePerms {
  const result = { iot: { ...perms.iot }, asset: { ...perms.asset }, task: { ...perms.task }, finance: { ...perms.finance } }
  for (const key of modules) {
    if (!availableLevels(key).includes(result[key].level)) result[key].level = limit.value?.[key].level ?? 'none'
  }
  if (!scopes.value.includes(result.task.scope)) result.task.scope = 'assigned_only'
  if (!limit.value?.finance.sensitive || result.finance.level === 'none') result.finance.sensitive = false
  return result
}
function differs(a: ModulePerms, b: ModulePerms, key: keyof ModulePerms) {
  return (
    a[key].level !== b[key].level ||
    (key === 'task' && a.task.scope !== b.task.scope) ||
    (key === 'finance' && a.finance.sensitive !== b.finance.sensitive)
  )
}
function overrides(role: Role, perms: ModulePerms) {
  const preset = defaultPermissions(role)
  const changed = modules.filter(key => differs(perms, preset, key))
  return changed.length ? Object.fromEntries(changed.map(key => [key, perms[key]])) : null
}

const selectedPerms = ref<ModulePerms>(defaultPermissions('viewer'))
const initialPerms = computed(() => bounded(target.value?.effective_perms ?? defaultPermissions('viewer')))
const limitedTarget = computed(() => target.value && modules.some(key => differs(target.value!.effective_perms, initialPerms.value, key)))
const unchanged = computed(
  () =>
    modal.value === 'roleChange' &&
    selected.value === target.value?.role &&
    !modules.some(key => differs(selectedPerms.value, initialPerms.value, key)),
)
const removing = computed(() => ['removeMember', 'cancelInvite'].includes(modal.value))
const drawerOpen = computed(() => ['invite', 'inviteAgain', 'roleChange'].includes(modal.value))

function open(mode: string, member?: Member) {
  modal.value = mode
  target.value = member
  selected.value = member?.role ?? 'viewer'
  selectedPerms.value = bounded(member?.effective_perms ?? defaultPermissions(selected.value))
  expanded.value = !!member || !!overrides(selected.value, selectedPerms.value)
  email.value = error.value = ''
}
function selectPreset(role: string) {
  selected.value = role as Role
  selectedPerms.value = bounded(defaultPermissions(selected.value))
  if (overrides(selected.value, selectedPerms.value)) expanded.value = true
}
function setFinanceLevel(level: string) {
  selectedPerms.value.finance.level = level as ModuleLevel
  if (level === 'none') selectedPerms.value.finance.sensitive = false
}

function submit() {
  void run(async () => {
    if (removing.value) {
      await api('/members/' + target.value!.id, 'DELETE')
      list.value = list.value.filter(row => row.id !== target.value!.id)
    } else {
      const value = email.value.trim()
      const grant = { role: selected.value, module_perms: overrides(selected.value, selectedPerms.value) }
      if (modal.value === 'inviteAgain' && target.value) {
        const old = target.value
        await api('/members/' + old.id, 'DELETE')
        list.value = list.value.filter(x => x.id !== old.id)
        target.value = undefined
        modal.value = 'invite'
      }
      const updated = target.value
        ? await api<Member>('/members/' + target.value.id, 'PATCH', grant)
        : await api<Member>('/members', 'POST', { identifier: { kind: 'email', value }, ...grant })
      list.value = [updated, ...list.value.filter(m => m.id !== updated.id)]
    }
    q.value = modal.value = ''
  })
}

function clearFilters() {
  q.value = ''
  roleFilter.value = ''
  statusFilter.value = ''
  financeOnly.value = false
}

const kpis = computed<PageKpiItem[]>(() => {
  const joinedCount = list.value.filter(m => state(m) === 'joined').length
  const invitedCount = list.value.filter(m => state(m) === 'invited').length
  const financeCount = list.value.filter(m => m.effective_perms.finance.level !== 'none').length
  return [
    {
      key: 'all',
      label: t('allMembers'),
      value: list.value.length,
      tone: 'default',
      active: !statusFilter.value && !financeOnly.value && !roleFilter.value,
      testId: 'member-kpi-all',
    },
    {
      key: 'joined',
      label: t('joined'),
      value: joinedCount,
      tone: 'success',
      active: statusFilter.value === 'joined',
      testId: 'member-kpi-joined',
    },
    {
      key: 'invited',
      label: t('invited'),
      value: invitedCount,
      tone: 'warning',
      active: statusFilter.value === 'invited',
      testId: 'member-kpi-invited',
    },
    {
      key: 'finance',
      label: t('financeAccessCount'),
      value: financeCount,
      tone: 'accent',
      active: financeOnly.value,
      testId: 'member-kpi-finance',
    },
  ]
})

function handleKpiClick(item: PageKpiItem) {
  if (item.key === 'all') {
    statusFilter.value = ''
    financeOnly.value = false
    roleFilter.value = ''
  } else if (item.key === 'joined') {
    financeOnly.value = false
    statusFilter.value = statusFilter.value === 'joined' ? '' : 'joined'
  } else if (item.key === 'invited') {
    financeOnly.value = false
    statusFilter.value = statusFilter.value === 'invited' ? '' : 'invited'
  } else if (item.key === 'finance') {
    statusFilter.value = ''
    financeOnly.value = !financeOnly.value
  }
}

function initials(m: Member) {
  const label = (m.display_name || m.identifier_hint || '?').trim()
  const parts = label.split(/\s+/).filter(Boolean)
  if (parts.length >= 2) return (parts[0][0] + parts[1][0]).toUpperCase()
  return label.slice(0, 2).toUpperCase()
}

const columns = computed<DataTableColumns<Member>>(() => [
  {
    key: 'member',
    title: t('member'),
    minWidth: 230,
    render: m => {
      const primaryName = m.display_name || m.identifier_hint || m.user_id?.slice(0, 8) || '—'
      return h('div', { class: 'member-card-cell' }, [
        h('span', { class: ['member-avatar', 'is-' + m.role], 'aria-hidden': 'true' }, initials(m)),
        h('div', { class: 'm-cell-stack' }, [
          h('div', { class: 'm-cell-head' }, [
            h('span', { class: 'm-cell-primary' }, primaryName),
            me.value === m.user_id
              ? h(NTag, { size: 'tiny', round: true, bordered: false, type: 'info' }, { default: () => t('you') })
              : null,
          ]),
          m.display_name && m.identifier_hint
            ? h('div', { class: 'm-cell-secondary' }, m.identifier_hint)
            : null,
        ]),
      ])
    },
  },
  {
    key: 'role',
    title: t('roleAndPerms'),
    minWidth: 220,
    render: m => {
      const hasCustom = !!overrides(m.role, m.effective_perms)
      const hasBadges =
        m.effective_perms.finance.level !== 'none' ||
        (m.effective_perms.task.level !== 'none' && m.effective_perms.task.scope === 'assigned_only') ||
        hasCustom
      return h('div', { class: 'member-role-cell' }, [
        h('div', { class: 'member-role-title' }, [
          h('span', { class: 'm-cell-primary' }, t('role_' + m.role)),
          !hasBadges ? h('span', { class: 'member-role-default' }, t('defaultRolePerms')) : null,
        ]),
        hasBadges
          ? h(MPermBadge, {
              role: m.role,
              perms: m.effective_perms,
              custom: hasCustom,
              size: 'tiny',
            })
          : null,
      ])
    },
  },
  {
    key: 'status',
    title: t('status'),
    width: 120,
    render: m => h(MStatusTag, { status: state(m), dot: true }),
  },
  {
    key: 'expires',
    title: t('inviteValidity'),
    minWidth: 160,
    render: m =>
      h('div', { class: 'm-cell-stack' }, [
        h('span', { class: 'm-cell-secondary member-date' }, date(m.invitation_expires_at)),
        state(m) === 'invited' && m.invitation_code
          ? h('div', { class: 'member-code-pill' }, [
              h('span', { class: 'member-code-label' }, t('inviteCode') + ' '),
              h('b', { class: 'mono' }, m.invitation_code),
            ])
          : null,
      ]),
  },
  {
    key: 'actions',
    title: t('actions'),
    align: 'right',
    width: 168,
    render: m => {
      if (!roles.value.includes(m.role)) return null
      const memberState = state(m)
      return h('div', { class: 'member-actions-cell' }, [
        memberState === 'expired'
          ? h(
              'button',
              {
                type: 'button',
                class: 'text-btn',
                'data-testid': 'member-reinvite-' + m.id,
                disabled: initial.value || busy.value,
                onClick: () => open('inviteAgain', m),
              },
              t('inviteAgain'),
            )
          : h(
              'button',
              {
                type: 'button',
                class: 'text-btn',
                'data-testid': 'member-edit-' + m.id,
                disabled: initial.value || busy.value,
                onClick: () => open('roleChange', m),
              },
              t('roleChange'),
            ),
        h(RowActions, {
          testId: 'member-actions-' + m.id,
          items: [m.status === 'active' ? 'removeMember' : 'cancelInvite'],
          danger: ['removeMember', 'cancelInvite'],
          disabled: initial.value || busy.value,
          onSelect: (key: string) => open(key, m),
        }),
      ])
    },
  },
])

const { busy: initial, run: read, error: readError } = useAction()
const refresh = () =>
  read(async () => {
    me.value = (await session.api<{ id: string }>('ranch', '/me')).id
    list.value = await api('/members')
  })

onMounted(refresh)
</script>

<template>
  <MPageShell
    :subtitle="t('roleGuide')"
    :busy="initial || busy || !!modal"
    :error="readError || (!modal ? error : '')"
    :kpis="kpis"
    refresh-test-id="member-refresh-btn"
    @refresh="refresh"
    @kpi-click="handleKpiClick"
  >
    <template #actions>
      <NButton
        type="primary"
        data-testid="member-invite-btn"
        :disabled="initial || busy || !roles.length"
        @click="open('invite')"
      >
        <template #icon><IconGlyph name="plus" /></template>
        {{ t('invite') }}
      </NButton>
    </template>

    <template #filters>
      <NInput
        v-model:value="q"
        clearable
        class="member-search"
        :placeholder="t('member')"
        :input-props="inputTestAttrs('member-search-input', { type: 'search', 'aria-label': t('member') })"
      />
      <Choice
        v-model="roleFilter"
        :items="['owner', 'admin', 'operator', 'viewer']"
        prefix="role_"
        empty="allRoles"
        data-testid="member-role-filter"
        :aria-label="t('role')"
      />
    </template>

    <template v-if="hasFilters" #toolbar-end>
      <NButton size="small" quaternary data-testid="member-reset-filters-btn" @click="clearFilters">
        {{ t('clearFilters') }}
      </NButton>
    </template>

    <MDataTable
      :columns="columns"
      :data="filtered"
      :row-key="row => row.id"
      :row-props="row => ({ 'data-testid': 'member-row-' + row.id })"
      :loading="initial"
      :filtered="hasFilters"
      empty-icon="members"
      :scroll-x="780"
      @clear="clearFilters"
    />
  </MPageShell>

  <MFormDrawer
    :show="drawerOpen"
    :title="modal ? t(modal) : ''"
    :subtitle="target && modal === 'roleChange' ? (target.identifier_hint || target.display_name) : undefined"
    wide
    :busy="busy"
    :error="error"
    :action="modal === 'roleChange' ? 'save' : modal || 'save'"
    :disabled="unchanged"
    submit-test-id="member-dialog-submit-btn"
    @cancel="open('')"
    @submit="submit"
  >
    <template v-if="target && modal === 'roleChange'" #header-extra>
      <MStatusTag :status="state(target)" dot />
    </template>

    <NForm label-placement="top" :show-feedback="false" class="drawer-stack" @submit.prevent="submit">
      <div v-if="target && modal !== 'inviteAgain'" class="member-identity-card">
        <span class="member-avatar is-lg" :class="'is-' + target.role" aria-hidden="true">{{ initials(target) }}</span>
        <div class="m-cell-stack">
          <span class="m-cell-primary">{{ target.display_name || target.identifier_hint }}</span>
          <span v-if="target.display_name && target.identifier_hint" class="m-cell-secondary">{{ target.identifier_hint }}</span>
        </div>
      </div>

      <template v-else>
        <p v-if="modal === 'inviteAgain'" class="drawer-callout">{{ t('retryInvite') }}</p>
        <NFormItem :label="t('inviteEmail')" required>
          <div class="drawer-field-wrap">
            <NInput
              v-model:value="email"
              clearable
              :placeholder="t('inviteEmail')"
              :input-props="inputTestAttrs('member-email-input', { type: 'email', maxlength: 254, required: true, 'aria-label': t('inviteEmail') })"
            />
            <small class="drawer-field__hint">{{ t('inviteEmailHint') }}</small>
          </div>
        </NFormItem>
      </template>

      <NFormItem :label="t('role')">
        <div class="drawer-field-wrap">
          <Choice
            :model-value="selected"
            data-testid="member-role-select"
            :node-props="optionIds('role')"
            :items="roles"
            prefix="role_"
            @update:model-value="selectPreset"
          />
          <small v-if="actor?.role !== 'owner'" class="drawer-field__hint">{{ t('grantLimitHint') }}</small>
        </div>
      </NFormItem>

      <p v-if="limitedTarget" class="alert" role="alert">{{ t('grantReductionHint') }}</p>

      <div class="perm-matrix-box">
        <div class="perm-matrix-head">
          <span class="perm-matrix-title">{{ t('permissionMatrix') }}</span>
          <NButton
            text
            size="small"
            class="perm-matrix-toggle"
            data-testid="member-permissions-toggle"
            :aria-expanded="expanded"
            @click="expanded = !expanded"
          >
            {{ t(expanded ? 'collapsePermissions' : 'adjustPermissions') }}
          </NButton>
        </div>

        <div v-if="expanded" class="perm-matrix-body">
          <p class="perm-matrix-hint">{{ t('modulePermissionsHint') }}</p>

          <div class="perm-matrix-grid">
            <NFormItem v-for="key in ['iot', 'asset', 'task'] as const" :key="key" :label="t('module_' + key)" class="perm-row">
              <Choice
                v-model="selectedPerms[key].level"
                :data-testid="'member-' + key + '-select'"
                :node-props="optionIds(key)"
                :items="availableLevels(key)"
                prefix="permission_"
              />
            </NFormItem>

            <NFormItem :label="t('taskScope')" class="perm-row">
              <Choice
                v-model="selectedPerms.task.scope"
                data-testid="member-task-scope-select"
                :node-props="optionIds('task-scope')"
                :items="scopes"
                prefix="scope_"
              />
            </NFormItem>

            <NFormItem :label="t('module_finance')" class="perm-row perm-row--full">
              <Choice
                :model-value="selectedPerms.finance.level"
                data-testid="member-finance-select"
                :node-props="optionIds('finance')"
                :items="availableLevels('finance')"
                prefix="permission_"
                @update:model-value="setFinanceLevel"
              />
            </NFormItem>
          </div>

          <div class="sensitive-box" :class="{ 'is-disabled': !limit?.finance.sensitive || selectedPerms.finance.level === 'none' }">
            <NCheckbox
              v-model:checked="selectedPerms.finance.sensitive"
              data-testid="member-finance-sensitive-checkbox"
              :disabled="!limit?.finance.sensitive || selectedPerms.finance.level === 'none'"
            >
              {{ t('sensitiveFinance') }}
            </NCheckbox>
          </div>
        </div>
      </div>
    </NForm>
  </MFormDrawer>

  <MConfirmModal
    :show="removing"
    :title="modal ? t(modal) : ''"
    :subject="target?.display_name || target?.identifier_hint"
    :description="t('confirmAction', { name: target?.display_name || target?.identifier_hint })"
    :action="modal || 'remove'"
    :busy="busy"
    :error="error"
    danger
    confirm-test-id="member-dialog-submit-btn"
    @cancel="open('')"
    @confirm="submit"
  />
</template>

<style scoped>
.member-search {
  width: min(260px, 100%);
}
:deep(.member-card-cell) {
  display: flex;
  align-items: center;
  gap: 12px;
  min-width: 0;
}
:deep(.member-avatar) {
  width: 34px;
  height: 34px;
  border-radius: 50%;
  display: grid;
  place-items: center;
  flex: none;
  font-size: 12px;
  font-weight: 650;
  letter-spacing: 0.03em;
}
:deep(.member-avatar.is-lg) {
  width: 40px;
  height: 40px;
  font-size: 13px;
}
:deep(.member-avatar.is-owner) {
  background: var(--action-primary);
  color: var(--action-text);
}
:deep(.member-avatar.is-admin) {
  background: var(--brand-accent-soft);
  color: var(--accent-text);
}
:deep(.member-avatar.is-operator) {
  background: var(--success-bg);
  color: var(--success);
}
:deep(.member-avatar.is-viewer) {
  background: var(--neutral-bg);
  color: var(--text-secondary);
}
:deep(.member-role-cell) {
  display: flex;
  flex-direction: column;
  gap: 5px;
  align-items: flex-start;
}
:deep(.member-role-title) {
  display: inline-flex;
  align-items: center;
  gap: 8px;
}
:deep(.member-role-default) {
  font-size: 12px;
  color: var(--text-muted);
}
:deep(.member-date) {
  font-variant-numeric: tabular-nums;
}
:deep(.member-code-pill) {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  margin-top: 2px;
  padding: 2px 8px;
  border-radius: 6px;
  background: var(--bg-subtle);
  font-size: 12px;
  color: var(--text-secondary);
  width: fit-content;
}
:deep(.member-code-pill b) {
  color: var(--ink);
  letter-spacing: 0.06em;
}
:deep(.member-actions-cell) {
  display: inline-flex;
  align-items: center;
  justify-content: flex-end;
  gap: 4px;
}

.drawer-stack {
  display: grid;
  gap: 18px;
}
.member-identity-card {
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 14px 16px;
  border-radius: 10px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
}
.drawer-callout {
  margin: 0;
  padding: 10px 14px;
  border-radius: 8px;
  background: var(--brand-accent-soft);
  color: var(--accent-text);
  font-size: 13px;
  line-height: 1.5;
}
.drawer-field-wrap {
  width: 100%;
  display: grid;
  gap: 6px;
}
.drawer-field__hint {
  font-size: 12.5px;
  color: var(--text-muted);
  line-height: 1.45;
}

.perm-matrix-box {
  border: 1px solid var(--border-hairline);
  border-radius: 10px;
  background: var(--nav);
  overflow: hidden;
}
.perm-matrix-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 12px 16px;
  border-bottom: 1px solid var(--border-hairline);
  background: var(--bg-surface);
}
.perm-matrix-title {
  font-size: 13.5px;
  font-weight: 650;
  color: var(--ink);
}
.perm-matrix-toggle {
  font-size: 13px;
  color: var(--accent-text);
}
.perm-matrix-body {
  display: grid;
  gap: 14px;
  padding: 16px;
}
.perm-matrix-hint {
  margin: 0;
  font-size: 12.5px;
  color: var(--text-secondary);
  line-height: 1.5;
}
.perm-matrix-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 12px;
}
.perm-row {
  display: grid;
  gap: 6px;
  padding: 10px 12px;
  border-radius: 8px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
}
.perm-row--full {
  grid-column: 1 / -1;
}
.perm-row__label {
  font-size: 12.5px;
  font-weight: 600;
  color: var(--text-secondary);
}
.sensitive-box {
  display: flex;
  align-items: flex-start;
  gap: 10px;
  padding: 12px 14px;
  border-radius: 8px;
  background: var(--warning-bg);
  color: var(--warning);
  font-size: 13px;
  font-weight: 550;
  line-height: 1.45;
  cursor: pointer;
}
.sensitive-box input {
  width: 16px;
  height: 16px;
  margin-top: 2px;
  flex: none;
}
.sensitive-box.is-disabled {
  background: var(--bg-subtle);
  color: var(--text-muted);
  cursor: default;
}

@media (max-width: 560px) {
  .perm-matrix-grid {
    grid-template-columns: minmax(0, 1fr);
  }
}
</style>
