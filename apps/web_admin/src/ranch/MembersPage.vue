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
  module_perms: ModulePerms | null; effective_perms: ModulePerms
}
const { t } = useI18n()
const { role, api, date } = useRanch()
const { run, error, busy } = useAction()
const list = ref<Member[]>([])
const q = ref('')
const me=ref(''),session=useSession()
const state=(m:Member)=>m.status==='active'?'joined':Date.parse(m.invitation_expires_at!)<Date.now()?'expired':'invited'
const rank=(m:Member)=>['owner','admin','operator','viewer'].indexOf(m.role)*3+['joined','invited','expired'].indexOf(state(m))
const filtered = computed(() => list.value.filter(m =>
  [m.display_name, m.identifier_hint ?? ''].some(v => v.toLowerCase().includes(q.value.trim().toLowerCase()))).sort((a,b)=>rank(a)-rank(b)))
const roles = role === 'owner' ? ['admin', 'operator', 'viewer'] : ['operator', 'viewer']
const modal = ref(''), identifier = ref(''), selected = ref('viewer')
const target = ref<Member>()
const levels: ModuleLevel[] = ['none', 'read', 'operate', 'admin']
const scopes = ['all', 'assigned_only'] as const
function defaultPermissions(role: Role): ModulePerms {
  if (role === 'owner') return { iot: { level: 'admin' }, asset: { level: 'admin' }, task: { level: 'admin', scope: 'all' }, finance: { level: 'admin', sensitive: true } }
  if (role === 'admin') return { iot: { level: 'admin' }, asset: { level: 'admin' }, task: { level: 'admin', scope: 'all' }, finance: { level: 'operate', sensitive: false } }
  if (role === 'operator') return { iot: { level: 'operate' }, asset: { level: 'operate' }, task: { level: 'operate', scope: 'assigned_only' }, finance: { level: 'none', sensitive: false } }
  return { iot: { level: 'read' }, asset: { level: 'read' }, task: { level: 'read', scope: 'all' }, finance: { level: 'none', sensitive: false } }
}
const selectedPerms = ref<ModulePerms>(defaultPermissions('viewer'))
const permissionChanged = computed(() => JSON.stringify(selectedPerms.value) !== JSON.stringify(target.value?.effective_perms ?? defaultPermissions(selected.value as Role)))
const removing = computed(() => ['removeMember','cancelInvite'].includes(modal.value))
function open(mode: string, member?: Member) {
  modal.value = mode
  target.value = member
  selected.value = member?.role ?? 'viewer'
  selectedPerms.value = JSON.parse(JSON.stringify(member?.module_perms ?? member?.effective_perms ?? defaultPermissions(selected.value as Role))) as ModulePerms
  identifier.value = error.value = ''
}
function selectPreset(role: string) {
  selected.value = role
  selectedPerms.value = defaultPermissions(role as Role)
}
function submit() {
  void run(async () => {
    if (removing.value) {
      await api('/members/' + target.value!.id, 'DELETE')
      list.value = list.value.filter(row => row.id !== target.value!.id)
    } else {
      const value = identifier.value.trim()
      if(modal.value==='inviteAgain'&&target.value){
       const old=target.value
       await api('/members/'+old.id,'DELETE')
       list.value=list.value.filter(x=>x.id!==old.id);target.value=undefined;modal.value='invite'
      }
      const updated = target.value
        ? await api<Member>('/members/' + target.value.id, 'PATCH', { role: selected.value, module_perms: selectedPerms.value })
        : await api<Member>('/members', 'POST', { identifier: { kind: value.startsWith('+') ? 'phone' : 'email', value }, role: selected.value })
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
  <PageActions :busy="initial||busy" @refresh="refresh"><button class="btn primary" :disabled="busy" @click="open('invite')"><IconGlyph name="plus" />{{ t('invite') }}</button></PageActions>
  <section class="card">
    <p class="hint">{{t('roleGuide')}}</p><p v-if="readError" class="alert">{{t(readError)}}</p>
    <div class="toolbar">
      <input v-model="q" type="search" class="field" :placeholder="t('member')" :aria-label="t('member')">

    </div>
    <p v-if="error && !modal" class="alert" role="alert">{{ t(error) }}</p>
    <div class="table-wrap" :aria-busy="initial">
      <table>
        <thead><tr><th v-for="key in ['member','role','status','expires','actions']" :key="key">{{ t(key) }}</th></tr></thead>
        <tbody><tr v-for="m in filtered" :key="m.id">
          <td><b>{{ m.display_name || m.identifier_hint || m.user_id?.slice(0,8) }}</b> <span v-if="me===m.user_id" class="badge selected">{{t('you')}}</span>
            <div v-if="m.display_name" class="muted">{{ m.identifier_hint }}</div>
          </td>
          <td>{{ t('role_' + m.role) }}</td>
          <td><span class="badge" :class="state(m)">{{t(state(m))}}</span></td>
          <td>{{ date(m.invitation_expires_at) }}
            <div v-if="state(m)==='invited' && m.invitation_code">{{t('inviteCode')}} <b>{{m.invitation_code}}</b></div></td>
          <td>
            <template v-if="roles.includes(m.role)">
              <button v-if="state(m)==='expired'" class="text-btn" @click="open('inviteAgain',m)">{{t('inviteAgain')}}</button>
              <button v-else class="text-btn" @click="open('roleChange',m)">{{ t('roleChange') }}</button>
              <RowActions :items="[m.status==='active'?'removeMember':'cancelInvite']" :danger="['removeMember','cancelInvite']" :disabled="busy" @select="key=>open(key,m)"/>
            </template>
          </td>
        </tr></tbody>
      </table>
    </div>
    <EmptyState v-if="!filtered.length" :filtered="!!q" :busy="initial" @clear="q=''"/>
  </section>
  <PanelDialog v-if="modal" :title="t(modal)" :busy="busy" :error="modal === 'invite' && error === 'notFound' ? 'notRegistered' : error"
    :action="removing || !target ? modal : 'save'" :danger="removing" :disabled="modal === 'roleChange' && selected === target?.role && !permissionChanged" @cancel="open('')" @submit="submit">
    <p v-if="removing">{{ t('confirmAction',{ name: target?.display_name || target?.identifier_hint }) }}</p>
    <div v-else class="fields">
      <small class="span-all">{{t('roleGuide')}}</small>
      <small v-if="modal==='inviteAgain'" class="span-all">{{t('retryInvite')}}</small>
      <b v-if="target&&modal!=='inviteAgain'" class="span-all">{{ target.display_name || target.identifier_hint }}</b>
      <template v-else>
        <label class="span-all">{{ t('identifier') }}<input v-model.trim="identifier" maxlength="254" required></label>
        <small class="span-all">{{ t('registered') }}</small>
      </template>
      <label class="span-all">{{ t('role') }}<Choice :model-value="selected" :items="roles" prefix="role_" @update:model-value="selectPreset"/></label>
      <template v-if="modal==='roleChange'">
        <p class="span-all hint">{{ t('modulePermissionsHint') }}</p>
        <label>{{ t('module_iot') }}<Choice v-model="selectedPerms.iot.level" :items="levels" prefix="permission_" /></label>
        <label>{{ t('module_asset') }}<Choice v-model="selectedPerms.asset.level" :items="levels" prefix="permission_" /></label>
        <label>{{ t('module_task') }}<Choice v-model="selectedPerms.task.level" :items="levels" prefix="permission_" /></label>
        <label>{{ t('taskScope') }}<Choice v-model="selectedPerms.task.scope" :items="scopes" prefix="scope_" /></label>
        <label>{{ t('module_finance') }}<Choice v-model="selectedPerms.finance.level" :items="levels" prefix="permission_" /></label>
        <label class="span-all"><input v-model="selectedPerms.finance.sensitive" type="checkbox"> {{ t('sensitiveFinance') }}</label>
      </template>
    </div>
  </PanelDialog>
</template>
