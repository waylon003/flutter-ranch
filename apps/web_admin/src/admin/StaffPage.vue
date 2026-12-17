<script setup lang="ts">
import RowActions from '../RowActions.vue'
import PageActions from '../PageActions.vue'
import Choice from "../Choice.vue"
import {NInput,useDialog} from 'naive-ui'
import { ref } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { useSession } from '../session'
import { useAdmin, useOperation, useList, roles, type Staff, type StaffRole } from './admin'
import PanelDialog from '../ranch/PanelDialog.vue'
import ListFrame from './ListFrame.vue'

defineEmits<{audit:[id:string]}>()
const {t}=useI18n()
const {api,staff,can,date}=useAdmin()
const session=useSession()
const dialog=useDialog()
const router=useRouter()
const q=ref(''), role=ref('')
const {list,notice,busy,error,search,change}=useList<Staff>('/admins',()=>({q:q.value.trim(),role:role.value}))
const {run,busy:saving,error:problem}=useOperation()
const modal=ref(false)
const original=ref<Staff>()
const email=ref(''), name=ref(''), level=ref<StaffRole>('support_viewer'), status=ref(''), password=ref('')
function open(s?:Staff) {
  notice.value=problem.value=password.value=''
  original.value=s
  email.value=s?.email ?? ''
  name.value=s?.display_name ?? ''
  level.value=s?.role ?? 'support_viewer'
  status.value=s?.status ?? 'active'
  modal.value=true
}
function close() { password.value=''; modal.value=false }
function submit(){
 const s=original.value
 if(s?.id===staff().id&&(s.role!==level.value||s.status!==status.value||password.value)){
 dialog.warning({title:t('selfWarning'),positiveText:t('save'),negativeText:t('cancel'),onPositiveClick:save})
 }else save()
}
function save() {
  void run(async()=>{
    const s=original.value
    const body={display_name:name.value,role:level.value,password:password.value || undefined}
    if (s) {
      await api('/admins/'+s.id,'PATCH',{...body,status:status.value})
      if (s.id===staff().id) {
        if (password.value || status.value!==s.status || level.value!==s.role) {
          close()
          session.save('admin',null)
          await router.replace('/admin/login')
          return
        }
        staff().display_name=name.value
      }
    } else await api('/admins','POST',{...body,email:email.value})
    close()
    await change()
    notice.value=t('saved')
  })
}
</script>
<template>
  <PageActions :busy="busy||saving" @refresh="change()"><button v-if="can('createAdmin')" type="button" class="btn primary" :disabled="busy" @click="open()">{{ t('addStaff') }}</button></PageActions>
  <form class="toolbar" @submit.prevent="search">
    <input v-model="q" type="search" class="field" :placeholder="t('staffSearch')" :aria-label="t('staffSearch')" maxlength="128">
    <Choice v-model="role" :items="roles" prefix="role_" empty="allRoles" :aria-label="t('role')" />
    <button class="btn" :disabled="busy">{{ t('search') }}</button>

  </form>
  <ListFrame :filtered="!!(role||q)" @clear="role=q='';search()" :list="list" :busy="busy" :error="error" :notice="notice" @change="change">
    <table>
      <thead><tr><th v-for="k in ['displayName','email','role','status','lastLogin','actions']" :key="k">{{ t(k) }}</th></tr></thead>
      <tbody><tr v-for="s in list.items" :key="s.id">
        <td><b>{{ s.display_name }}</b> <span v-if="s.id===staff().id" class="badge selected">{{t('you')}}</span></td><td>{{ s.email }}</td><td>{{ t('role_'+s.role) }}</td>
        <td><span class="badge" :class="s.status">{{ t(s.status) }}</span></td><td>{{ date(s.last_login_at) }}</td>
        <td><button class="text-btn" @click="$emit('audit',s.id)">{{ t('audit') }}</button>
          <RowActions v-if="can('updateAdmin')" :items="['edit']" @select="open(s)"/></td>
      </tr></tbody>
    </table>
  </ListFrame>
  <PanelDialog v-if="modal" :title="t(original?'editStaff':'addStaff')" :busy="saving" :error="problem" :action="original?'save':'addStaff'"
    :disabled="!name || (!original && !password) || (!!password && (!password.trim()||password.length<10))" @cancel="close" @submit="submit">
    <div class="fields">
      <label class="span-all">{{ t('email') }}<input v-model.trim="email" required maxlength="254" type="email" :readonly="!!original" autocomplete="off"></label>
      <label class="span-all">{{ t('displayName') }}<input v-model.trim="name" required maxlength="80"></label>
      <label>{{ t('role') }}<Choice v-model="level" :items="roles" prefix="role_"/></label>
      <label v-if="original">{{ t('status') }}<Choice v-model="status" :items="['active','disabled']" /></label>
      <label class="span-all">{{ t(original?'resetPassword':'password') }}<NInput v-model:value="password" type="password" :maxlength="128" show-password-on="click" :input-props="{autocomplete:'new-password'}"/></label>
      <small class="span-all">{{ t('passwordHint') }} · {{password.length}} / 128</small>
      <small v-if="original" class="span-all">{{ t('sessionsHint') }}</small>
    </div>
  </PanelDialog>
</template>
