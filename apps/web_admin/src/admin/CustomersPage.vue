<script setup lang="ts">
import PageActions from '../PageActions.vue'
import {useMessage} from 'naive-ui'
import CopyValue from '../CopyValue.vue'
import { ref } from 'vue'
import { useRoute } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { useAdmin, useList, useOperation } from './admin'
import { type Ranch, type Membership } from '../ranch/workspace'
import PanelDialog from '../ranch/PanelDialog.vue'
import ListFrame from './ListFrame.vue'
import RanchInspection from './RanchInspection.vue'

interface Customer {
  id:string; email:string|null; phone_e164:string|null; display_name:string; locale:string
  active_ranch_id:string|null; ranches:Membership[]
}
const { t } = useI18n()
const { api, can, languageName } = useAdmin()
const route=useRoute()
const ranchId = String(route.query.ranch ?? '')
const userId = String(route.query.user ?? '')
const users = route.query.tab==='users' || !!userId
const path = users?'/users':'/ranches'
const q=ref('')
const { list,error,busy,search,change }=useList<Customer|Ranch>(path,()=>({q:q.value.trim()}),20,!userId && !ranchId)
const { run,error:problem,busy:saving }=useOperation()
const customer=ref<Customer>()
const confirm=ref(false)
const toast=useMessage()
const contact=(user:Customer)=>user.email || user.phone_e164 || user.display_name || user.id.slice(0,8)
function inspect(id:string) {
  void run(async()=>{customer.value=await api('/users/'+id)})
}
function terminate() {
  void run(async()=>{
    await api('/users/'+customer.value!.id,'PATCH',{revoke_sessions:true})
    confirm.value=false
    toast.success(t('signedOut'))
  })
}
if (userId) inspect(userId)
</script>
<template>
  <PageActions v-if="!ranchId" :busy="busy||saving" @refresh="userId?inspect(userId):change()"></PageActions>
  <RanchInspection v-if="ranchId" :id="ranchId" />
  <section v-else class="card">
    <template v-if="customer">
      <div class="split mb-5">
        <div><router-link to="/admin/ranches?tab=users">{{t('nav_ranches')}}</router-link>
        <router-link v-if="route.query.origin" :to="{path:'/admin/ranches',query:{ranch:route.query.origin}}"> / {{route.query.ranchName}}</router-link> / {{contact(customer)}}</div>
        <div class="cluster">
          <router-link :to="{path:'/admin/feedback',query:{user_id:customer.id}}">{{ t('viewFeedback') }}</router-link>
          <button v-if="can('maintainCustomer')" class="btn danger" @click="confirm=true">{{ t('terminateUser') }}</button>
        </div>
      </div>
      <h2>{{ t('customerDetails') }}</h2>
      <dl class="detail-list mt-4">
        <dt>{{ t('userId') }}</dt><dd class="mono"><CopyValue :value="customer.id" short/></dd>
        <dt>{{ t('contact') }}</dt><dd>{{ contact(customer) }}</dd>
        <dt>{{ t('displayName') }}</dt><dd>{{ customer.display_name || '—' }}</dd>
        <dt>{{ t('locale') }}</dt><dd>{{ languageName(customer.locale) }}</dd>
      </dl>
      
      <h2 class="mt-6">{{ t('linkedRanches') }}</h2>
      <div v-for="m in customer.ranches" :key="m.ranch.id" class="split row-line">
        <router-link :to="{path:'/admin/ranches',query:{ranch:m.ranch.id,origin:customer.id,username:contact(customer)}}">{{ m.ranch.name }}</router-link>
        <span v-if="m.ranch.id===customer.active_ranch_id" class="badge active">{{ t('activeRanch') }}</span>
        <span>{{ t('role_'+m.role) }}</span>
      </div>
      <p v-if="!customer.ranches.length" class="muted">{{ t('anonymousRanch') }}</p>
      <PanelDialog v-if="confirm" :busy="saving" :error="problem" :title="t('terminateUser')" action="terminateUser" danger @submit="terminate" @cancel="confirm=false">
        <b>{{ contact(customer) }}</b><p>{{ t('terminateHelp') }}</p>
      </PanelDialog>
    </template>
    <template v-else>
      <div class="tabs">
        <button :aria-pressed="!users" @click="$router.push('/admin/ranches')">{{ t('ranches') }}</button>
        <button :aria-pressed="users" @click="$router.push('/admin/ranches?tab=users')">{{ t('customers') }}</button>
      </div>
      <form class="toolbar" @submit.prevent="search">
        <input v-model="q" type="search" maxlength="128" class="field" :placeholder="t(users?'userSearch':'ranchSearch')" :aria-label="t(users?'userSearch':'ranchSearch')">
        <button class="btn" :disabled="busy">{{ t('search') }}</button>
      </form>
      <p v-if="problem" class="alert" role="alert">{{ t(problem) }}</p>
      <ListFrame :filtered="!!q" @clear="q='';search()" :list="list" :error="error" :busy="busy" @change="change">
        <table>
          <thead><tr><th v-for="key in users ? ['contact','displayName','locale','linkedRanches','actions'] : ['ranchName','stateCode','locality','timeZone','actions']" :key="key">{{ t(key) }}</th></tr></thead>
          <tbody><tr v-for="item in list.items" :key="item.id">
            <template v-if="'ranches' in item">
              <td><b>{{ contact(item) }}</b></td><td>{{ item.display_name || '—' }}</td><td>{{ languageName(item.locale) }}</td>
              <td>{{ item.ranches.map(m=>m.ranch.name).join(' · ') || '—' }}</td>
              <td><router-link :to="{path:'/admin/ranches',query:{user:item.id}}">{{ t('details') }}</router-link></td>
            </template>
            <template v-else>
              <td><b>{{ item.name }}</b></td><td>{{ item.state_code || '—' }}</td><td>{{ item.locality || t('locationPending') }}</td><td>{{ item.time_zone }}</td>
              <td><router-link :to="{path:'/admin/ranches',query:{ranch:item.id}}">{{ t('inspect') }} →</router-link></td>
            </template>
          </tr></tbody>
        </table>
      </ListFrame>
    </template>
  </section>
</template>
