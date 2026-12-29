<script setup lang="ts">
import PageActions from '../PageActions.vue'
import {inject,type Ref} from 'vue'
import {useI18n} from 'vue-i18n'
import {useAdmin,useList} from './admin'
const {can,date}=useAdmin(),{t,te}=useI18n()
const pending=inject<Ref<number>>('pending')
const {list:registry,change:registryRefresh}=useList('/device-registry',()=>({}),1,can('listRegistry'))
const {list:revoked,change:revokedRefresh}=useList('/device-registry',()=>({lifecycle_status:'revoked'}),1,can('listRegistry'))
const {list:release,change:releaseRefresh}=useList<{version:string;is_active:boolean;force_update:boolean}>('/app-releases',()=>({active_first:'true'}),1,can('listReleases'))
const {list:legal,change:legalRefresh}=useList<{version:string;is_active:boolean}>('/legal-documents',()=>({by_version:'true'}),1,can('listLegal'))
const {list:logs,change:logsRefresh}=useList<{id:string;action:string;created_at:string;admin_display_name:string;admin_email:string}>('/audit-logs',()=>({}),5,can('listAuditLogs'))
const countOpen=inject<()=>Promise<void>>('countOpen')!
function refresh(){
  void countOpen()
  if(can('listRegistry')){void registryRefresh();void revokedRefresh()}
  if(can('listReleases'))void releaseRefresh()
  if(can('listLegal'))void legalRefresh()
  if(can('listAuditLogs'))void logsRefresh()
}
</script>
<template>
  <PageActions @refresh="refresh"></PageActions>
<div class="metrics">
<router-link v-if="can('listFeedback')" to="/admin/feedback" class="card metric">{{t('pendingTickets')}} ↗<strong>{{pending}}</strong></router-link>
<router-link v-if="can('listRegistry')" to="/admin/device-registry" class="card metric">{{t('registry')}} ↗<strong>{{registry.total}}</strong><span v-if="revoked.total>0" class="badge revoked">{{t('revoked')}} · {{revoked.total}}</span></router-link>
<router-link v-if="can('listReleases')" to="/admin/releases" class="card metric">{{t('nav_releases')}} ↗<template v-if="release.items[0]?.is_active"><strong>{{release.items[0].version}}</strong><span class="badge" :class="{warning:release.items[0].force_update}">{{t(release.items[0].force_update?'forceUpdate':'optionalUpdate')}}</span></template><p v-else>{{t('fallbackVersion')}}</p></router-link>
<router-link v-if="can('listLegal')" to="/admin/legal" class="card metric">{{t('nav_legal')}} ↗<template v-if="legal.items[0]?.is_active"><strong>{{legal.items[0].version}}</strong><span class="badge success">{{t('both')}}</span></template><p v-else>{{t('fallbackVersion')}}</p></router-link>
</div>
<section v-if="can('listAuditLogs')" class="card"><div class="split"><h2>{{t('recentAudit')}}</h2><router-link to="/admin/settings?tab=audit">{{t('seeAll')}} →</router-link></div>
<div v-for="item in logs.items" :key="item.id" class="row-line split"><b>{{te('action_'+item.action) ? t('action_'+item.action) : t('unknownOperation')}}</b><span>{{item.admin_display_name}} · {{item.admin_email}}</span><small>{{date(item.created_at)}}</small></div></section>
</template>
<style scoped>.metric{overflow-wrap:anywhere}.metric strong{font-size:26px;margin-block:10px}</style>
