<script setup lang="ts">
import PageActions from '../PageActions.vue'
import {useMessage} from 'naive-ui'
import {useDirty} from '../guard'
import PanelDialog from '../ranch/PanelDialog.vue'
import CopyValue from '../CopyValue.vue'
import Choice from '../Choice.vue'
import {inject,computed,watch,ref} from 'vue'
import { useI18n } from 'vue-i18n'
import { useRoute,useRouter } from 'vue-router'
import { idHint, useAdmin, useList, useOperation } from './admin'
import ListFrame from './ListFrame.vue'
import PrivateMedia from './PrivateMedia.vue'

interface Ticket {
  handler_name?:string;handler_email?:string;user_contact?:string;user_display_name?:string;ranch_name?:string
  id:string; user_id:string; ranch_id:string|null; category:string; status:string; locale:string; message:string
  platform_response:string|null; resolved_version:string|null; handled_by:string|null; created_at:string; updated_at:string
  attachments:{upload_id:string;content_type:string;byte_size:number}[]
}
const countOpen=inject<()=>void>('countOpen')
const categories=['bug','hardware','feature','ux','other']
const states=['received','triaging','in_progress','resolved','wont_fix']
const {t}=useI18n()
const { api,can,date,languageName }=useAdmin()
const route=useRoute(),router=useRouter(),toast=useMessage(),keyword=ref('')
const link=computed(()=>new URL(route.fullPath,location.origin).href)
const status=ref(''), category=ref('')
const user=computed(()=>String(route.query.user_id??''))
const ranch=computed(()=>String(route.query.ranch_id??''))
const { list,busy,error,search,change }=useList<Ticket>('/feedback',()=>({
  q:keyword.value.trim(),status:status.value, category:category.value,user_id:user.value.trim(),ranch_id:ranch.value.trim(),
}))
const { run,busy:saving,error:problem }=useOperation()
const ticket=ref<Ticket>()
const reply=ref(''), version=ref(''), next=ref('')
const dirty=computed(()=>!!ticket.value&&(reply.value!==(ticket.value.platform_response??'')||version.value!==(ticket.value.resolved_version??'')||next.value!==ticket.value.status))
useDirty(()=>dirty.value)
function inspect(id?:string){void router.push({query:{...route.query,ticket:id}})}
watch(()=>route.query.ticket,async id=>{
 ticket.value=undefined;problem.value=''
 if(!id)return
 try{
    const data=await api<Ticket>('/feedback/'+encodeURIComponent(String(id)))
    if(id!==route.query.ticket)return
    ticket.value=data
    reply.value=data.platform_response??''
    version.value=data.resolved_version??''
    next.value=data.status
 }catch{if(id===route.query.ticket)problem.value='loadError'}
},{immediate:true})
function update() {
  void run(async()=>{

    const old=ticket.value!
    const changes = {
      status:next.value===old.status ? undefined : next.value,
      platform_response:reply.value===(old.platform_response??'') ? undefined : reply.value.trim() || null,
      resolved_version:version.value===(old.resolved_version??'') ? undefined : version.value.trim() || null,
    }
    if (Object.values(changes).every(v=>v===undefined)) return
    const updated=await api<Ticket>('/feedback/'+old.id,'PATCH',changes)
    if(ticket.value?.id!==old.id)return
    ticket.value=updated
    next.value=updated.status
    reply.value=ticket.value.platform_response??''; version.value=ticket.value.resolved_version??''
    toast.success(t('saved'));countOpen?.()
    await change()
  })
}
watch([user,ranch],()=>{void search()})
function clearScope(key?:'user_id'|'ranch_id'){
 const query={...route.query}
 if(!key || key==='user_id')delete query.user_id
 if(!key || key==='ranch_id')delete query.ranch_id
 void router.replace({query})
}
function reset(){
 keyword.value=status.value=category.value=''
 if(user.value||ranch.value)clearScope()
 else void search()
}
</script>
<template>
  <PageActions :busy="busy||saving" @refresh="change()"></PageActions>
  <section class="card">

      <form class="toolbar" @submit.prevent="search">
        <input class="field" type="search" v-model="keyword" :placeholder="t('keyword')" maxlength="128">
        <Choice v-model="status" :items="states" empty="allStatus" :aria-label="t('status')"/>
        <Choice v-model="category" :items="categories" empty="allCategories" :aria-label="t('category')"/>
        <button v-if="user" class="btn" type="button" @click="clearScope('user_id')">{{t('member')}} · {{idHint(user)}} ×</button>
        <button v-if="ranch" class="btn" type="button" @click="clearScope('ranch_id')">{{t('ranchName')}} · {{idHint(ranch)}} ×</button>
        <button class="btn" :disabled="busy">{{ t('filter') }}</button>
        <button type="button" class="btn" :disabled="busy" @click="reset">{{ t('reset') }}</button>
      </form>
      <p v-if="problem&&!ticket" class="alert" role="alert">{{ t(problem) }}</p>
      <ListFrame :filtered="!!(keyword||user||ranch||status||category)" @clear="reset" :list="list" :busy="busy" :error="error" @change="change">
        <table>
          <thead><tr><th v-for="k in ['status','category','message','member','ranchName','handler','created','actions']" :key="k">{{ t(k) }}</th></tr></thead>
          <tbody><tr v-for="f in list.items" :key="f.id">
            <td><span class="badge" :class="f.status">{{ t(f.status) }}</span></td><td>{{ t(f.category) }}</td>
            <td><span class="cell-text">{{ f.message }}</span><small v-if="f.attachments.length">{{ t('attachment') }} · {{ f.attachments.length }}</small></td>
            <td>{{f.user_display_name}} {{f.user_contact||idHint(f.user_id)}}</td><td>{{f.ranch_name||'—'}}</td><td>{{f.handler_name||f.handler_email||'—'}}</td>
            <td>{{ date(f.created_at) }}</td><td><button class="text-btn" :disabled="saving" @click="inspect(f.id)">{{ t(can('updateFeedback')?'process':'details') }}</button></td>
          </tr></tbody>
        </table>
      </ListFrame>
    <PanelDialog v-if="ticket" drawer :busy="saving" :disabled="!dirty" :dirty="false" :error="problem" :action="can('updateFeedback')?'saveTicket':undefined" :title="t('nav_feedback')" @submit="update" @cancel="inspect()">
      <div class="split mb-4"><CopyValue :value="link" :label="t('linkCopy')"/>
        <small>{{ t('lastChanged') }} · {{ date(ticket.updated_at) }}</small></div>
      <div class="ops-summary">
        <div class="cluster"><h2>{{ t(ticket.category) }}</h2><span class="badge" :class="ticket.status">{{ t(ticket.status) }}</span><small>{{ languageName(ticket.locale) }}</small></div>
        <p class="readable">{{ ticket.message }}</p>
        <div v-if="ticket.attachments.length" class="cluster">
          <PrivateMedia v-for="(a,i) in ticket.attachments" :key="a.upload_id" :label="t('attachment')+' '+(i+1)" :path="'/feedback/'+ticket.id+'/attachments/'+a.upload_id+'/download'"
            :file="a.upload_id+(a.content_type==='image/png'?'.png':'.jpg')" />
          <small>{{ t('privateNotice') }}</small>
        </div>
      </div>
      <dl class="detail-list">
        <dt>{{ t('ticketId') }}</dt><dd><CopyValue :value="ticket.id" short/></dd>
        <dt>{{ t('member') }}</dt><dd><router-link :to="{path:'/admin/ranches',query:{user:ticket.user_id}}">{{ticket.user_display_name}} {{ticket.user_contact||idHint(ticket.user_id)}}</router-link></dd>
        <dt>{{ t('ranchName') }}</dt><dd><router-link v-if="ticket.ranch_id" :to="{path:'/admin/ranches',query:{ranch:ticket.ranch_id}}">{{ticket.ranch_name||idHint(ticket.ranch_id)}}</router-link><span v-else>{{ t('anonymousRanch') }}</span></dd>
        <dt>{{ t('handler') }}</dt><dd>{{ ticket.handler_name||ticket.handler_email|| '—' }}</dd>
      </dl>
      <div v-if="can('updateFeedback')" class="fields mt-6">
        <label>{{ t('status') }}<Choice v-model="next" :items="states"/></label>
        <label>{{ t('resolvedVersion') }}<input v-model="version" maxlength="64"></label>
        <label class="span-all">{{ t('response') }}<textarea v-model="reply" rows="5" maxlength="4000"></textarea></label>
        <p class="hint span-all">{{t('replyWarning')}}</p>
      </div>
      <div v-else><h2 class="mt-6">{{ t('response') }} · {{ ticket.resolved_version || '—' }}</h2><p class="readable">{{ ticket.platform_response || '—' }}</p></div>
    </PanelDialog>
  </section>
</template>
