<script setup lang="ts">
import PageActions from '../PageActions.vue'
import RowActions from '../RowActions.vue'
import Choice from "../Choice.vue"
import EmptyState from '../EmptyState.vue'
import {useMessage} from 'naive-ui'
import {useRoute,useRouter} from 'vue-router'
import { watch,computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import PanelDialog from './PanelDialog.vue'
import TablePager from './TablePager.vue'
import IconGlyph from './IconGlyph.vue'
import { useRanch, useAction, usePage, byId, query, type Flock, type Zone } from './workspace'

interface Sheep {
  id: string; animal_id: string; flock_id: string | null; version: number; first_seen_at: string; last_seen_at: string
}
const { t } = useI18n()
const { api, maintain, date } = useRanch()
const { busy, error, run } = useAction()
const zones = ref<Zone[]>([])
const flocks = ref<Flock[]>([])
const tab = ref('flocks')
const q = ref(''), zone = ref(''), flockId = ref(''), animal = ref('')
const statusFilter = ref('')
const filtered = computed(() => flocks.value.filter(f => (!zone.value || f.zone_id === zone.value)
  && (!statusFilter.value || f.status === statusFilter.value)
  && [f.number, f.name, f.breed].some(v => v.toLowerCase().includes(q.value.trim().toLowerCase()))))
const { rows, page, next, busy: loading, error: listError, refresh:refreshRows, load, forward, back } = usePage<Sheep>(api)
const types=['mixed','breeding','lambs','wethers','rams']
const toast=useMessage()
const selected=ref<string[]>([]),unassigned=ref(false),progress=ref('')
const visible=computed(()=>rows.value.filter(s=>!unassigned.value||!s.flock_id))
const flockOptions=computed(()=>flocks.value.map(f=>({...f,name:f.name+' · '+f.number})))
watch(visible,()=>{selected.value=[]})
const modal = ref('')
const target = ref<Sheep>()
const assigned = ref<string | null>(null)
const blank = (): Flock => ({ id: '', number: '', name: '', zone_id: null, breed: '', flock_type: 'mixed',
  quantity: 0, health_status: 'unknown', status: 'active', version: 1 })
const form = ref(blank())

const route=useRoute(),router=useRouter()
watch([q,zone,statusFilter],()=>{
 if(tab.value==='flocks')void router.replace({query:{tab:'flocks',q:q.value||undefined,zone_id:zone.value||undefined,status:statusFilter.value||undefined}})
})
watch(()=>route.query,params=>{
 tab.value=params.tab==='sheep'||params.animal_id?'sheep':'flocks'
 zone.value=String(params.zone_id||'');q.value=String(params.q||'');statusFilter.value=String(params.status||'')
 animal.value=String(params.animal_id||'');flockId.value=String(params.flock_id||'')
 if(tab.value==='sheep')void fetchRows()
},{immediate:true})
async function search(){
 if(await router.push({query:{tab:'sheep',animal_id:animal.value.trim()||undefined,flock_id:flockId.value||undefined}}))await fetchRows()
}
function fetchRows() {
  return load(query('/sheep', { flock_id: flockId.value, animal_id: animal.value.trim() }))
}
function showSheep(id = '') {
  unassigned.value=false
  tab.value = 'sheep'
  flockId.value = id
  animal.value = ''
  void search()
}
function open(f?: Flock) {
  error.value = ''
  form.value = f ? { ...f } : blank()
  modal.value = f ? 'editFlock' : 'addFlock'
}
function changeStatus(f: Flock) {
  error.value = ''
  const deactivate = f.status === 'active'
  form.value = { ...f, status: deactivate ? 'inactive' : 'active' }
  modal.value = deactivate ? 'deactivateFlock' : 'restoreFlock'
}
function bulk(){modal.value='bulkMove';assigned.value=null;error.value=progress.value=''}
async function submitBulk(){
 const group=visible.value.filter(s=>selected.value.includes(s.id))
 const destination=assigned.value
 const failed:Sheep[]=[]
 let done=0
 for(let offset=0;offset<group.length;offset+=4){
  await Promise.all(group.slice(offset,offset+4).map(async s=>{
   try{await api('/sheep/'+s.id,'PATCH',{flock_id:destination,version:s.version})}
   catch{failed.push(s)}
   done++
   progress.value=t('moveProgress',{done,total:group.length,ok:done-failed.length,failed:failed.length})
  }))
 }
 modal.value=''
 if(failed.length)toast.warning(progress.value+' · '+failed.map(s=>s.animal_id).join(', '),{duration:9000})
 else toast.success(progress.value)
 await fetchRows()
 selected.value=failed.map(s=>s.id)
}
function move(s: Sheep) {
  error.value = ''
  target.value = s
  assigned.value = s.flock_id
  modal.value = 'changeFlock'
}
function save() {
  void run(async () => {
    if(modal.value==='bulkMove'){await submitBulk();return}
    if (modal.value === 'changeFlock') {
      const s = target.value!
      await api('/sheep/' + s.id, 'PATCH', { flock_id: assigned.value, version: s.version })
      modal.value = ''
      await search()
      return
    }
    const { id, version, number, name, breed, flock_type, zone_id, quantity, health_status, status } = form.value
    const updated = await api<Flock>(id ? '/flocks/' + id : '/flocks', id ? 'PUT' : 'POST',
      { number, name, breed, flock_type, zone_id, quantity, health_status, status, version: id ? version : undefined })
    flocks.value = [updated, ...flocks.value.filter(row => row.id !== id)]
    modal.value = ''
  })
}
const {busy:initial,run:read,error:readError}=useAction()
watch(readError,v=>error.value=v)
const refresh=() => read(async () => {
  ;[flocks.value, zones.value] = await Promise.all([api<Flock[]>('/flocks'), api<Zone[]>('/zones')])
  if (tab.value==='sheep')await refreshRows()
})
onMounted(refresh)
</script>

<template>
  <PageActions :busy="initial||busy" @refresh="refresh"><button v-if="maintain && tab==='flocks'" class="btn primary" :disabled="busy" @click="open()"><IconGlyph name="plus" />{{ t('addFlock') }}</button></PageActions>
  <section class="card">
    <div class="tabs">
      <button :aria-pressed="tab === 'flocks'" @click="router.push({query:{tab:'flocks'}})">{{ t('flocks') }} · {{ flocks.length }}</button>
      <button :aria-pressed="tab === 'sheep'" :disabled="loading" @click="showSheep()">{{ t('sheep') }}</button>
    </div>
    <p v-if="error && !modal" role="alert" class="alert">{{ t(error) }}</p>
    <template v-if="tab === 'flocks'">
      <div class="toolbar">
        <input v-model="q" class="field" type="search" :aria-label="t('flockName')" :placeholder="t('flockName') + ' / ' + t('number')">
        <Choice v-model="zone" :items="zones" empty="allZones" :aria-label="t('zones')" />
        <Choice v-model="statusFilter" :items="['active','inactive']" empty="allStatus" :aria-label="t('status')" />

      </div>
      <div class="table-wrap" :aria-busy="initial||loading">
        <table>
          <thead><tr><th :class="{num:key==='quantity'}" v-for="key in ['flockName','typeBreed','zones','quantity','health','status','actions']" :key="key">{{ t(key) }}</th></tr></thead>
          <tbody><tr v-for="f in filtered" :key="f.id">
            <td><b>{{ f.name }}</b><div class="muted mono">{{ f.number }}</div></td>
            <td>{{[types.includes(f.flock_type)?t(f.flock_type):f.flock_type,f.breed].filter(Boolean).join(' · ')}}</td>
            <td>{{ byId(zones,f.zone_id) }}</td><td class="num">{{ f.quantity }}</td><td><span class="badge" :class="f.health_status">{{ t('health_'+f.health_status) }}</span></td>
            <td><span class="badge" :class="f.status">{{ t(f.status) }}</span></td>
            <td><button class="text-btn" :disabled="loading" @click="showSheep(f.id)">{{ t('sheep') }}</button>
              <RowActions v-if="maintain" :disabled="busy" :items="['edit',f.status==='active'?'deactivateFlock':'restoreFlock']"
                :danger="['deactivateFlock']" @select="key=>key==='edit'?open(f):changeStatus(f)"/>
            </td>
          </tr></tbody>
        </table>
      </div>
      <EmptyState v-if="!filtered.length" :filtered="!!(q||zone||statusFilter)" :busy="initial" @clear="q=zone=statusFilter=''"><button v-if="maintain" class="btn" @click="open()">{{t('addFlock')}}</button></EmptyState>
      <p class="muted">{{ t('flockHint') }}</p>
    </template>
    <template v-else>
      <form class="toolbar" @submit.prevent="search">
        <input v-model="animal" type="search" class="field" :aria-label="t('tagExact')" maxlength="64" :placeholder="t('tagExact')">
        <Choice v-model="flockId" :items="flockOptions" empty="allFlocks" :aria-label="t('flocks')" />
        <label><input v-model="unassigned" type="checkbox">{{t('noFlock')}}</label>
        <button class="btn" :disabled="loading">{{ t('search') }}</button>
        <button class="btn" type="button" :disabled="loading" @click="showSheep()">{{ t('reset') }}</button>
      </form>
      <div v-if="selected.length" class="cluster hint mb-3"><b>{{t('pickSheep',{n:selected.length})}}</b><button class="btn primary" :disabled="busy" @click="bulk">{{t('bulkMove')}}</button></div>
      <p v-if="listError" class="alert" role="alert">{{ t(listError) }}</p>
      <div class="table-wrap" :aria-busy="initial||loading">
        <table>
          <thead><tr><th v-if="maintain"><input type="checkbox" :aria-label="t('bulkMove')" :checked="visible.length>0&&selected.length===visible.length" @change="selected=selected.length===visible.length?[]:visible.map(s=>s.id)"></th><th v-for="key in ['animal','currentFlock','firstSeen','lastSeen']" :key="key">{{ t(key) }}</th><th>{{ t('actions') }}</th></tr></thead>
          <tbody><tr v-for="s in visible" :key="s.id">
            <td v-if="maintain"><input v-model="selected" type="checkbox" :aria-label="s.animal_id" :value="s.id"></td>
            <td class="mono">{{ s.animal_id }}</td><td>{{ byId(flocks,s.flock_id) }}</td>
            <td>{{ date(s.first_seen_at) }}</td><td>{{ date(s.last_seen_at) }}</td>
            <td><router-link class="text-btn" :to="{path:'/ranch/wool',query:{tab:'records',animal_id:s.animal_id}}">{{t('records')}}</router-link><RowActions v-if="maintain" :items="['changeFlock']" :disabled="loading" @select="move(s)"/></td>
          </tr></tbody>
        </table>
      </div>
      <EmptyState v-if="!visible.length" :filtered="!!(animal||flockId||unassigned)" :busy="loading" @clear="unassigned=false;showSheep()"/>
      <TablePager :page="page" :busy="loading" :next="next" @back="back" @forward="forward" />
    </template>
  </section>
  <PanelDialog v-if="modal === 'deactivateFlock' || modal === 'restoreFlock'" :title="t(modal)" :busy="busy" :error="error"
    :action="modal" :danger="modal === 'deactivateFlock'" @submit="save" @cancel="modal='';error=''">
    <b>{{ form.name }} · {{ form.number }}</b>
    <p>{{ t(modal === 'deactivateFlock' ? 'deactivationHint' : 'restoreHint') }}</p>
  </PanelDialog>
  <PanelDialog v-else-if="modal" :title="t(modal)" :busy="busy" :error="error" action="save"
    :disabled="modal === 'changeFlock' && assigned === target?.flock_id" @submit="save" @cancel="modal='';error=''">
    <div v-if="modal==='changeFlock'||modal==='bulkMove'" class="fields">
      <b v-if="modal==='bulkMove'" class="span-all">{{busy?progress:t('pickSheep',{n:selected.length})}}</b>
      <b v-else class="span-all">{{ t('animal') }} · {{ target?.animal_id }}</b>
      <label class="span-all">{{ t('flocks') }}
        <Choice :disabled="busy" v-model="assigned" :items="flockOptions.filter(f=>f.status==='active')" nullable empty="unassigned" />
      </label>
      <small class="span-all">{{ t('moveHint') }}</small>
    </div>
    <div v-else class="fields">
      <label>{{ t('number') }}<input v-model.trim="form.number" maxlength="64" required></label>
      <label>{{ t('flockName') }}<input v-model.trim="form.name" maxlength="120" required></label>
      <label>{{ t('flockType') }}<Choice v-model="form.flock_type" :items="types" tag/></label>
      <label>{{ t('breed') }}<input v-model.trim="form.breed" maxlength="80" placeholder="Merino" required></label>
      <label>{{ t('zones') }}<Choice v-model="form.zone_id" :items="zones" empty="unassigned" nullable/></label>
      <label>{{ t('quantity') }}<input v-model.number="form.quantity" type="number" min="0" max="9007199254740991" step="1" required></label>
      <label>{{ t('health') }}<Choice v-model="form.health_status" :items="['healthy','unknown','attention','quarantine']" prefix="health_" /></label>
      <label>{{ t('status') }}<Choice v-model="form.status" :items="['active','inactive']" /></label>
      <small class="span-all">{{ t('flockHint') }}</small>
    </div>
  </PanelDialog>
</template>
