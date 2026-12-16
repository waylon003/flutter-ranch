<script setup lang="ts">
import {NDrawer} from 'naive-ui'
import {allowExit} from '../guard'
import {watch,watchEffect, computed, onMounted, provide, ref } from 'vue'
import { useRoute } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { adminApi, staffKey, type Staff } from './admin'
import { useAction } from '../ranch/workspace'
import IconGlyph from '../ranch/IconGlyph.vue'
import './admin.css'

defineEmits<{ logout:[] }>()
const route = useRoute()
const { t, locale } = useI18n()
const { run,busy,error } = useAction()
const api = adminApi()
const me = ref<Staff>()
const revision = ref(0)
provide(staffKey, () => me.value!)
const pending=ref(0)
const links = [
  ['overview','overview','inspectRanches'],
  ['device-registry','devices','listRegistry'],['ranches','ranches','inspectRanches'],
  ['feedback','mail','listFeedback'],['releases','publish','listReleases'],
  ['legal','document','listLegal'],['settings','settings','listAuditLogs'],
]
const available = computed(() => links.filter(link => me.value?.permissions.includes(link[2])))
async function countOpen(){
 if(!me.value?.permissions.includes('listFeedback'))return
 try{
 const totals=await Promise.all(['received','triaging'].map(s=>api<{total:number}>('/feedback?page_size=1&status='+s)))
 pending.value=totals.reduce((n,v)=>n+v.total,0)
 }catch{pending.value=0}
}
provide('pending',pending)
provide('countOpen',countOpen)
watch(()=>route.path,countOpen)
const section = computed(() => route.path.split('/')[2])
const nav=ref(false)
watchEffect(()=>{document.title=t(section.value==='overview'?'opsOverview':'nav_'+section.value)+' · '+t('admin')+' · Moxton Ranch'})
async function refresh() {
 if(!await allowExit())return
  return run(async () => { me.value = await api('/me');void countOpen(); revision.value++ })
}
onMounted(refresh)
</script>
<template>
  <div class="workbench operations">
    <header class="worktop"><button class="icon-btn menu-toggle" :aria-label="t('navMenu')" @click="nav=true">☰</button>
      <router-link class="wordmark" to="/admin/device-registry">
        <img class="brand-logo" src="/moxton-logo.png" width="741" height="178" alt="Moxton Robotics">
      </router-link>
      <span class="ops-title">{{ locale==='zh-CN'?'内部运营台':'INTERNAL OPS' }}</span>
      <div class="cluster top-actions">
        <span v-if="me" class="staff-name">{{ me.display_name }} · {{ t('role_'+me.role) }}</span>
        <button class="link" @click="locale=locale==='zh-CN'?'en-AU':'zh-CN'">{{ locale==='zh-CN'?'English':'中文' }}</button>
        <button class="link" @click="$emit('logout')">{{ t('logout') }}</button>
      </div>
    </header>
    <aside class="work-nav ops-nav">
      <nav><router-link v-for="[path,icon] in available" :key="path" :to="'/admin/'+path">
        <IconGlyph :name="icon" />{{ t(path==='overview'?'opsOverview':'nav_'+path) }}<span v-if="path==='feedback'&&pending" class="ops-count">{{pending}}</span>
      </router-link></nav>
      <div v-if="me" class="role-summary"><b>{{ t('adminProfile') }}</b>{{ me.email }}</div>
    </aside>
<NDrawer v-model:show="nav" placement="left" :width="270"><aside class="mobile-nav work-nav ops-nav">
      <nav @click="nav=false"><router-link v-for="[path,icon] in available" :key="path" :to="'/admin/'+path">
        <IconGlyph :name="icon" />{{ t(path==='overview'?'opsOverview':'nav_'+path) }}<span v-if="path==='feedback'&&pending" class="ops-count">{{pending}}</span>
      </router-link></nav>
      <div v-if="me" class="role-summary"><b>{{ t('adminProfile') }}</b>{{ me.email }}</div>
    </aside></NDrawer>
    <main class="work-main">
      <div class="heading-row">
        <h1>{{ t(section==='overview'?'opsOverview':'nav_'+section) }}</h1>
        <button class="btn" :disabled="busy" @click="refresh"><IconGlyph name="refresh" />{{ t('refresh') }}</button>
      </div>
      <p v-if="error" class="alert" role="alert">{{ t(error) }}</p>
      <p v-else-if="!me" class="empty">{{ t('loading') }}</p>
      <p v-else-if="!available.some(item=>item[0]===section)" class="alert" role="alert">{{ t('denied') }}</p>
      <router-view v-else :key="(section==='feedback'?route.path:route.fullPath)+revision"  />
    </main>
  </div>
</template>
