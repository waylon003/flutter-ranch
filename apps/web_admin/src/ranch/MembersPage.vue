<script setup lang="ts">
import PageActions from '../PageActions.vue'
import RowActions from '../RowActions.vue'
import Choice from "../Choice.vue"
import EmptyState from '../EmptyState.vue'
import {useSession} from '../session'
import { computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { useAction, useRanch, type ModuleLevel, type ModulePerms, type Role } from './workspace'
import PanelDialog from './PanelDialog.vue'
import IconGlyph from './IconGlyph.vue'

interface Member {
  id: string; user_id: string | null; invitation_code?: string | null; display_name: string; identifier_hint?: string; role: Role
  status: 'active' | 'invited'; invitation_expires_at: string | null
  effective_perms: ModulePerms
}
const { t } = useI18n()
const { api, date } = useRanch()
const { run, error, busy } = useAction()
const list = ref<Member[]>([])
const q = ref('')
const me=ref(''),session=useSession()
const state=(m:Member)=>m.status==='active'?'joined':Date.parse(m.invitation_expires_at!)<Date.now()?'expired':'invited'
const rank=(m:Member)=>['owner','admin','operator','viewer'].indexOf(m.role)*3+['joined','invited','expired'].indexOf(state(m))
const filtered = computed(() => list.value.filter(m =>
  [m.display_name, m.identifier_hint ?? ''].some(v => v.toLowerCase().includes(q.value.trim().toLowerCase()))).sort((a,b)=>rank(a)-rank(b)))
const actor = computed(() => list.value.find(m => m.user_id === me.value && m.status === 'active'))
const roles = computed<Role[]>(() => {
  if (actor.value?.role === 'owner') return ['admin', 'operator', 'viewer']
  return actor.value?.role === 'admin' ? ['operator', 'viewer'] : []
})
const modal = ref(''), email = ref(''), selected = ref<Role>('viewer')
const target = ref<Member>()
const expanded = ref(false)
const modules = ['iot', 'asset', 'task', 'finance'] as const
const levels: ModuleLevel[] = ['none', 'read', 'operate', 'admin']
const limit = computed(() => actor.value?.effective_perms)
const scopes = computed(() => limit.value?.task.scope === 'all' ? ['all', 'assigned_only'] : ['assigned_only'])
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
  return a[key].level !== b[key].level ||
    (key === 'task' && a.task.scope !== b.task.scope) ||
    (key === 'finance' && a.finance.sensitive !== b.finance.sensitive)
}
function overrides(role: Role, perms: ModulePerms) {
  const preset = defaultPermissions(role)
  const changed = modules.filter(key => differs(perms, preset, key))
  return changed.length ? Object.fromEntries(changed.map(key => [key, perms[key]])) : null
}
const selectedPerms = ref<ModulePerms>(defaultPermissions('viewer'))
const initialPerms = computed(() => bounded(target.value?.effective_perms ?? defaultPermissions('viewer')))
const limitedTarget = computed(() => target.value && modules.some(key => differs(target.value!.effective_perms, initialPerms.value, key)))
const unchanged = computed(() => modal.value === 'roleChange' && selected.value === target.value?.role &&
  !modules.some(key => differs(selectedPerms.value, initialPerms.value, key)))
const removing = computed(() => ['removeMember','cancelInvite'].includes(modal.value))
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
const {busy:initial,run:read,error:readError}=useAction()
const refresh=()=>read(async()=>{me.value=(await session.api<{id:string}>('ranch','/me')).id;list.value=await api('/members')})
onMounted(refresh)
</script>

<template>
  <PageActions :busy="initial || busy || !!modal" refresh-test-id="member-refresh-btn" @refresh="refresh">
    <button class="btn primary" data-testid="member-invite-btn" :disabled="initial || busy || !roles.length" @click="open('invite')">
      <IconGlyph name="plus" />{{ t('invite') }}
    </button>
  </PageActions>
  <section class="card">
    <p class="hint">{{t('roleGuide')}}</p><p v-if="readError" class="alert">{{t(readError)}}</p>
    <div class="toolbar">
      <input v-model="q" type="search" class="field" data-testid="member-search-input" :placeholder="t('member')" :aria-label="t('member')">
    </div>
    <p v-if="error && !modal" class="alert" role="alert">{{ t(error) }}</p>
    <div class="table-wrap" :aria-busy="initial">
      <table>
        <thead><tr><th v-for="key in ['member','role','status','expires','actions']" :key="key">{{ t(key) }}</th></tr></thead>
        <tbody><tr v-for="m in filtered" :key="m.id" :data-testid="'member-row-' + m.id">
          <td><b>{{ m.display_name || m.identifier_hint || m.user_id?.slice(0,8) }}</b> <span v-if="me===m.user_id" class="badge selected">{{t('you')}}</span>
            <div v-if="m.display_name" class="muted">{{ m.identifier_hint }}</div>
          </td>
          <td>
            {{ t('role_' + m.role) }}
            <div class="permission-tags">
              <span v-if="m.effective_perms.finance.level !== 'none'" class="badge selected">
                {{ t('financeBadge_' + m.effective_perms.finance.level) }}
              </span>
              <span v-if="m.effective_perms.finance.level !== 'none' && m.effective_perms.finance.sensitive" class="badge warning">
                {{ t('sensitiveFinanceBadge') }}
              </span>
              <span v-if="m.effective_perms.task.level !== 'none' && m.effective_perms.task.scope === 'assigned_only'" class="badge">
                {{ t('assignedTasksBadge') }}
              </span>
              <span v-if="overrides(m.role, m.effective_perms)" class="badge">{{ t('customPermissions') }}</span>
            </div>
          </td>
          <td><span class="badge" :class="state(m)">{{t(state(m))}}</span></td>
          <td>{{ date(m.invitation_expires_at) }}
            <div v-if="state(m)==='invited' && m.invitation_code">{{t('inviteCode')}} <b>{{m.invitation_code}}</b></div></td>
          <td>
            <template v-if="roles.includes(m.role)">
              <button v-if="state(m)==='expired'" class="text-btn" :data-testid="'member-reinvite-' + m.id" :disabled="initial || busy" @click="open('inviteAgain',m)">{{t('inviteAgain')}}</button>
              <button v-else class="text-btn" :data-testid="'member-edit-' + m.id" :disabled="initial || busy" @click="open('roleChange',m)">{{ t('roleChange') }}</button>
              <RowActions :test-id="'member-actions-' + m.id" :items="[m.status==='active'?'removeMember':'cancelInvite']" :danger="['removeMember','cancelInvite']" :disabled="initial || busy" @select="key=>open(key,m)"/>
            </template>
          </td>
        </tr></tbody>
      </table>
    </div>
    <EmptyState v-if="!filtered.length" :filtered="!!q" :busy="initial" @clear="q=''"/>
  </section>
  <PanelDialog v-if="modal" :title="t(modal)" :busy="busy" :error="error" submit-test-id="member-dialog-submit-btn"
    :action="modal === 'roleChange' ? 'save' : modal" :danger="removing" :disabled="unchanged" @cancel="open('')" @submit="submit">
    <p v-if="removing">{{ t('confirmAction',{ name: target?.display_name || target?.identifier_hint }) }}</p>
    <div v-else class="fields">
      <small v-if="modal==='inviteAgain'" class="span-all">{{t('retryInvite')}}</small>
      <b v-if="target&&modal!=='inviteAgain'" class="span-all">{{ target.display_name || target.identifier_hint }}</b>
      <template v-else>
        <label class="span-all">{{ t('inviteEmail') }}
          <input v-model.trim="email" type="email" data-testid="member-email-input" maxlength="254" required>
        </label>
        <small class="span-all">{{ t('inviteEmailHint') }}</small>
      </template>
      <label class="span-all">{{ t('role') }}
        <Choice :model-value="selected" data-testid="member-role-select" :node-props="optionIds('role')" :items="roles" prefix="role_" @update:model-value="selectPreset"/>
      </label>
      <small v-if="actor?.role !== 'owner'" class="span-all">{{ t('grantLimitHint') }}</small>
      <p v-if="limitedTarget" class="span-all alert" role="alert">{{ t('grantReductionHint') }}</p>
      <button type="button" class="text-btn span-all" data-testid="member-permissions-toggle" :aria-expanded="expanded" @click="expanded = !expanded">
        {{ t(expanded ? 'collapsePermissions' : 'adjustPermissions') }}
      </button>
      <template v-if="expanded">
        <small class="span-all">{{ t('modulePermissionsHint') }}</small>
        <label v-for="key in ['iot', 'asset', 'task'] as const" :key="key">
          {{ t('module_' + key) }}
          <Choice v-model="selectedPerms[key].level" :data-testid="'member-' + key + '-select'" :node-props="optionIds(key)"
            :items="availableLevels(key)" prefix="permission_" />
        </label>
        <label>{{ t('taskScope') }}
          <Choice v-model="selectedPerms.task.scope" data-testid="member-task-scope-select" :node-props="optionIds('task-scope')" :items="scopes" prefix="scope_" />
        </label>
        <label class="span-all">{{ t('module_finance') }}
          <Choice :model-value="selectedPerms.finance.level" data-testid="member-finance-select" :node-props="optionIds('finance')"
            :items="availableLevels('finance')" prefix="permission_" @update:model-value="setFinanceLevel" />
        </label>
        <label class="span-all sensitive-check">
          <input v-model="selectedPerms.finance.sensitive" type="checkbox" data-testid="member-finance-sensitive-checkbox"
            :disabled="!limit?.finance.sensitive || selectedPerms.finance.level === 'none'">
          {{ t('sensitiveFinance') }}
        </label>
      </template>
    </div>
  </PanelDialog>
</template>

<style scoped>
.permission-tags { display: flex; flex-wrap: wrap; gap: 4px }
.permission-tags:not(:empty) { margin-top: 5px }
.fields .sensitive-check { display: flex; align-items: center; gap: 8px }
.fields .sensitive-check input { flex: none; width: 17px; height: 17px; margin: 0 }
.fields .sensitive-check:has(:disabled) { color: var(--text-secondary) }
</style>
