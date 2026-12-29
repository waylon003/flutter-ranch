<script setup lang="ts">
import PageActions from '../PageActions.vue'
import {useRoute} from 'vue-router'
import {useMessage} from 'naive-ui'
import TimeRange from '../TimeRange.vue'
import Choice from '../Choice.vue'
import CopyValue from '../CopyValue.vue'
import {interval,type WallRange} from '../time'
import { ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { useAdmin, useList, idHint,type Staff } from './admin'
import StaffPage from './StaffPage.vue'
import ListFrame from './ListFrame.vue'
import PanelDialog from '../ranch/PanelDialog.vue'

interface Audit {
 admin_email?:string;admin_display_name?:string
  id:string; created_at:string; admin_id:string; action:string; target_type:string
  target_id:string|null;request_id:string;ip:string;payload:Record<string,unknown>
}
const operations=['bootstrap','adminLogin','adminRefresh','adminLogout','createAdmin','updateAdmin','importRegistry',
  'updateRegistry','unbindDevice','maintainCustomer','adminWoolDownload','adminVideoDownload','adminAttachmentDownload',
  'updateFeedback','signApk','createRelease','activateRelease','createLegal','activateLegal']
const {t,te}=useI18n()
const {can,date}=useAdmin()
const route=useRoute(),toast=useMessage(),range=ref<WallRange>(null),zone=Intl.DateTimeFormat().resolvedOptions().timeZone
const admins=useList<Staff>('/admins',()=>({}),100,can('listAdmins'))
const targets=['session','admin','registry','device','user','wool_photo','camera_video','feedback','feedback_attachment','apk_upload','release','legal']
const tab=ref(route.query.tab!=='audit'&&can('listAdmins')?'admins':'audit')
const action=ref(''), admin=ref(''), type=ref(''), target=ref(String(route.query.target_id||''))
const selected=ref<Audit>()
const {list,busy,error,search,change}=useList<Audit>('/audit-logs',()=>({
  ...interval(range.value,zone),action:action.value,admin_id:admin.value.trim(),target_type:type.value.trim(),target_id:target.value.trim(),
}),25,tab.value==='audit')
function inspect(id='') {
  action.value=type.value=target.value=''
  range.value=null;admin.value=id
  tab.value='audit'
  void search()
}
function apply(){
 if(!interval(range.value,zone)){toast.warning(t('invalidClock'));return}
 void search()
}
const label=(op:string)=>te('action_'+op)?t('action_'+op):t('unknownOperation')
</script>
<template>
  <PageActions v-if="tab==='audit'" :busy="busy" @refresh="change()"></PageActions>
  <section class="card">
    <div class="tabs">
      <button v-if="can('listAdmins')" :aria-pressed="tab==='admins'" @click="tab='admins'">{{ t('admins') }}</button>
      <button :aria-pressed="tab==='audit'" @click="inspect()">{{ t('audit') }}</button>
    </div>
    <StaffPage v-if="tab==='admins'" @audit="inspect" />
    <template v-else>
      <form class="toolbar" @submit.prevent="apply">
        <Choice v-model="action" :items="operations.map(id=>({id,name:label(id)}))" empty="allActions" :aria-label="t('auditAction')"/>
        <Choice v-model="admin" tag :items="admins.list.value.items.map(a=>({id:a.id,name:a.display_name+' · '+a.email}))" empty="actor" :aria-label="t('actor')"/>
        <Choice v-model="type" :items="targets" prefix="target_" empty="targetType" :aria-label="t('targetType')"/>
        <TimeRange v-model="range" local :zone="zone"/>
        <input v-model="target" class="field id-field" :placeholder="t('targetId')" :aria-label="t('targetId')" maxlength="128">
        <button class="btn" :disabled="busy">{{ t('filter') }}</button>
        <button class="btn" type="button" :disabled="busy" @click="inspect()">{{ t('reset') }}</button>
      </form>
      <ListFrame :filtered="!!(action||admin||type||target||range)" @clear="inspect()" :list="list" :busy="busy" :error="error" @change="change">
        <table>
          <thead><tr><th v-for="k in ['created','actor','auditAction','targetType','targetId','actions']" :key="k">{{ t(k) }}</th></tr></thead>
          <tbody><tr v-for="entry in list.items" :key="entry.id">
            <td>{{ date(entry.created_at) }}</td>
            <td class="mono" :title="entry.admin_id">{{entry.admin_display_name||idHint(entry.admin_id)}}<div>{{entry.admin_email}}</div></td>
            <td><b>{{ label(entry.action) }}</b></td><td>{{targets.includes(entry.target_type)?t('target_'+entry.target_type):t('unknownTarget')}}</td><td class="mono"><CopyValue :value="entry.target_id" :short="!!entry.target_id?.match(/^[0-9a-f-]{36}$/i)"/></td>
            <td><button class="text-btn" @click="selected=entry">{{ t('details') }}</button></td>
          </tr></tbody>
        </table>
      </ListFrame>
      <PanelDialog v-if="selected" :title="t('auditDetail')" drawer @cancel="selected=undefined">
        <dl class="detail-list">
          <dt>{{t('local')}}</dt><dd>{{date(selected.created_at)}} · {{zone}}</dd><dt>UTC</dt><dd>{{ new Date(selected.created_at).toISOString() }}</dd>
          <dt>{{ t('actor') }}</dt><dd>{{selected.admin_display_name}} · {{selected.admin_email}} <CopyValue short :value="selected.admin_id"/></dd>
          <dt>{{ t('auditAction') }}</dt><dd>{{ label(selected.action) }} · {{ selected.action }}</dd>
          <dt>{{ t('targetType') }}</dt><dd>{{ targets.includes(selected.target_type) ? t('target_'+selected.target_type) : t('unknownTarget') }} · {{ selected.target_type }}</dd>
          <dt>{{ t('targetId') }}</dt><dd><CopyValue :value="selected.target_id"/></dd>
          <dt>{{ t('requestId') }}</dt><dd><CopyValue :value="selected.request_id"/></dd>
          <dt>IP</dt><dd>{{ selected.ip || '—' }}</dd>
        </dl>
        <h2 class="mt-4"><CopyValue :value="JSON.stringify(selected.payload,null,2)" :label="t('payload')"/></h2>
        <pre class="audit-payload">{{ JSON.stringify(selected.payload,null,2) }}</pre>
      </PanelDialog>
    </template>
  </section>
</template>
