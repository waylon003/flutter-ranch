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
  sources: number[]; test_count: number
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
const { total, rows, page, next, busy: loading, error: listError, refresh:refreshRows, load, forward, back } = usePage<Sheep>(api)
const types=['mixed','breeding','lambs','wethers','rams']
const toast=useMessage()
const selected=ref<string[]>([]),unassigned=ref(false)

const flockOptions=computed(()=>flocks.value.map(f=>({...f,name:f.name+' · '+f.number})))
watch(rows,()=>{selected.value=[]})
const modal = ref('')

const assigned = ref<string | null>(null)
const blank = (): Flock => ({ id: '', number: '', name: '', zone_id: null, breed: '', flock_type: 'mixed',
  quantity: null, health_status: 'unknown', status: 'active', version: 1 })
const form = ref(blank())

const route=useRoute(),router=useRouter()
watch([q,zone,statusFilter],()=>{
 if(tab.value==='flocks')void router.replace({query:{tab:'flocks',q:q.value||undefined,zone_id:zone.value||undefined,status:statusFilter.value||undefined}})
})
watch(()=>route.query,params=>{
 tab.value=params.tab==='sheep'||params.animal_id?'sheep':'flocks'
 zone.value=String(params.zone_id||'');q.value=String(params.q||'');statusFilter.value=String(params.status||'')
 unassigned.value=params.unassigned==='true'
 animal.value=String(params.animal_id||'');flockId.value=String(params.flock_id||'')
 if(tab.value==='sheep')void fetchRows()
},{immediate:true})
async function search(){
 if(await router.push({query:{tab:'sheep',animal_id:animal.value.trim()||undefined,flock_id:unassigned.value?undefined:flockId.value||undefined,unassigned:unassigned.value?'true':undefined}}))await fetchRows()
}
function fetchRows() {
  return load(query('/sheep', { flock_id: unassigned.value?'':flockId.value, unassigned:unassigned.value?'true':'', animal_id: animal.value.trim() }))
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
const moving=ref<Sheep[]>([])
function flockName(id:string|null){
 return id ? byId(flockOptions.value,id) : t('noFlock')
}
function bulk(){
 moving.value=rows.value.filter(s=>selected.value.includes(s.id))
 modal.value='bulkMove'
 assigned.value=null
 error.value=''
}
async function submitBulk(){
 const items=moving.value.map(({id,version})=>({id,version}))
 const {updated}=await api<{updated:number}>('/sheep','PATCH',{flock_id:assigned.value,items})
 modal.value=''
 toast.success(t('moveProgress',{done:updated,total:items.length,ok:updated,failed:0}))
 await refresh()
}
function move(s: Sheep) {
  error.value = ''
  moving.value=[s]
  assigned.value = s.flock_id
  modal.value = 'changeFlock'
}
function save() {
  void run(async () => {
    if(modal.value==='bulkMove'){await submitBulk();return}
    if (modal.value === 'changeFlock') {
      const s = moving.value[0]!
      await api('/sheep/' + s.id, 'PATCH', { flock_id: assigned.value, version: s.version })
      modal.value = ''
      await refresh()
      return
    }
    const { id, version, number, name, breed, flock_type, zone_id, quantity, health_status, status } = form.value
    await api<Flock>(id ? '/flocks/' + id : '/flocks', id ? 'PUT' : 'POST',
      { number, name, breed, flock_type, zone_id, quantity: String(quantity)===''?null:quantity, health_status, status, version: id ? version : undefined })
    await refresh()
    modal.value = ''
  })
}
const {busy:initial,run:read,error:readError}=useAction()

const refresh=() => read(async () => {
  ;[flocks.value, zones.value] = await Promise.all([api<Flock[]>('/flocks'), api<Zone[]>('/zones')])
  if (tab.value==='sheep')await (listError.value?fetchRows():refreshRows())
})
onMounted(refresh)
</script>

<template>
  <PageActions :busy="initial||busy" @refresh="refresh"><button v-if="maintain && tab==='flocks'" class="btn primary" :disabled="busy" @click="open()"><IconGlyph name="plus" />{{ t('addFlock') }}</button></PageActions>
  <section class="card">
    <div class="tabs">
      <button :aria-pressed="tab === 'flocks'" @click="router.push({query:{tab:'flocks'}})">{{ t('flocks') }} · {{ flocks.length }}</button>
      <button :aria-pressed="tab === 'sheep'" :disabled="loading" @click="showSheep()">{{ t('taggedSheep') }}</button>
    </div>
    <p v-if="(error||readError) && !modal" role="alert" class="alert">{{ t(error||readError) }}</p>
    <template v-if="tab === 'flocks'">
      <div class="toolbar">
        <input v-model="q" class="field" type="search" :aria-label="t('flockName')" :placeholder="t('flockName') + ' / ' + t('number')">
        <Choice v-model="zone" :items="zones" empty="allZones" :aria-label="t('zones')" />
        <Choice v-model="statusFilter" :items="['active','inactive']" empty="allStatus" :aria-label="t('status')" />

      </div>
      <div class="table-wrap" :aria-busy="initial||loading">
        <table class="flock-table">
          <thead><tr><th :class="{num:key==='quantity'}" v-for="key in ['flockName','zones','quantity','currentTags','testTimes','health','actions']" :key="key">{{ t(key) }}</th></tr></thead>
          <tbody><tr v-for="f in filtered" :key="f.id">
            <td><button class="text-btn" @click="form=f;modal='flockDetails'">{{ f.name }}</button><div class="muted mono">{{ f.number }}</div><small>{{[types.includes(f.flock_type)?t(f.flock_type):f.flock_type,f.breed].filter(Boolean).join(' · ')}}</small></td>
            <td>{{ byId(zones,f.zone_id) }}</td><td :data-label="t('quantity')" class="num">{{ f.quantity ?? t('undeclared') }}</td><td :data-label="t('currentTags')" class="num">{{f.tag_count}}</td><td :data-label="t('testTimes')" class="num">{{f.test_count}}</td><td><span class="badge" :class="f.health_status">{{ t('health_'+f.health_status) }}</span><br><span class="badge" :class="f.status">{{ t(f.status) }}</span></td>
            <td><button class="text-btn" :disabled="loading" @click="showSheep(f.id)">{{ t('taggedSheep') }}</button>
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
        <Choice v-model="flockId" :disabled="unassigned" :items="flockOptions" empty="allFlocks" :aria-label="t('flocks')" />
        <label><input v-model="unassigned" type="checkbox">{{t('noFlock')}}</label>
        <button class="btn" :disabled="loading">{{ t('search') }}</button>
        <button class="btn" type="button" :disabled="loading" @click="showSheep()">{{ t('reset') }}</button>
      </form>
      <div v-if="maintain && selected.length && !loading && !listError" class="cluster hint mb-3"><b>{{t('pickSheep',{n:selected.length})}}</b><button class="btn primary" :disabled="busy" @click="bulk">{{t('bulkMove')}}</button></div>
      <p class="muted" v-if="!listError">{{ loading?t('loading'):t('matchesSheep',{n:total}) }}</p>
      <p v-if="listError"  class="alert" role="alert">{{ t(listError) }}</p>
      <div class="table-wrap" :aria-busy="initial||loading">
        <table>
          <thead><tr><th v-if="maintain"><input type="checkbox" :aria-label="t('bulkMove')" :disabled="loading||!!listError" :checked="rows.length>0&&selected.length===rows.length" @change="selected=selected.length===rows.length?[]:rows.map(s=>s.id)"></th><th v-for="key in ['animal','currentFlock','firstSeen','lastSeen','testTimes']" :key="key">{{ t(key) }}</th><th>{{ t('actions') }}</th></tr></thead>
          <tbody><tr v-for="s in (listError||loading?[]:rows)" :key="s.id">
            <td v-if="maintain"><input v-model="selected" type="checkbox" :aria-label="s.animal_id" :value="s.id"></td>
            <td class="mono"><span>{{ s.animal_id }}</span><div class="muted">{{s.sources.map(v=>t(v===0?'scanTag':'manualTag')).join(' · ')}}</div></td><td>{{ flockName(s.flock_id) }}</td>
            <td>{{ date(s.first_seen_at) }}</td><td>{{ date(s.last_seen_at) }}</td><td>{{s.test_count}}</td>
            <td><router-link class="text-btn" :to="{path:'/ranch/wool',query:{tab:'records',identity:'tagged',animal_id:s.animal_id}}">{{t('records')}}</router-link><RowActions v-if="maintain" :items="['changeFlock']" :disabled="loading" @select="move(s)"/></td>
          </tr></tbody>
        </table>
      </div>
      <div v-if="!rows.length&&!loading&&!listError" class="hint">
        {{t('noTags')}} <router-link class="text-btn" to="/ranch/wool?tab=records">{{t('viewTests')}}</router-link>
      </div>
      <TablePager :page="page" :busy="loading" :next="next" @back="back" @forward="forward" />
    </template>
  </section>
  <PanelDialog v-if="modal==='flockDetails'" :title="t(modal)" @cancel="modal=''">
    <h3>{{form.name}} · {{form.number}}</h3>
    <p>{{byId(zones,form.zone_id)}} · {{form.breed}} · {{t('health_'+form.health_status)}} · {{t(form.status)}}</p>
    <p>{{t('quantity')}} · {{form.quantity ?? t('undeclared')}}</p>
    <p>{{t('currentTags')}} · {{form.tag_count}}</p>
    <p>{{t('testTimes')}} · {{form.test_count}}</p>
    <p class="muted">{{t('flockHint')}}</p>
    <template #footer>
      <button type="button" class="btn" @click="modal='';showSheep(form.id)">{{t('taggedSheep')}}</button>
      <router-link class="btn primary" :to="{path:'/ranch/wool',query:{tab:'records',flock_id:form.id}}">{{t('viewTests')}}</router-link>
    </template>
  </PanelDialog>
  <PanelDialog v-else-if="modal === 'deactivateFlock' || modal === 'restoreFlock'" :title="t(modal)" :busy="busy" :error="error"
    :action="modal" :danger="modal === 'deactivateFlock'" @submit="save" @cancel="modal='';error=''">
    <b>{{ form.name }} · {{ form.number }}</b>
    <p>{{ t(modal === 'deactivateFlock' ? 'deactivationHint' : 'restoreHint') }}</p>
  </PanelDialog>
  <PanelDialog v-else-if="modal" :title="t(modal)" :busy="busy" :error="error" action="save"
    :disabled="(modal==='changeFlock'||modal==='bulkMove') && moving.every(s=>s.flock_id===assigned)" @submit="save" @cancel="modal='';error=''">
    <div v-if="modal==='changeFlock'||modal==='bulkMove'" class="fields">
      <b v-if="modal==='bulkMove'" class="span-all">{{t('pickSheep',{n:selected.length})}}</b>
      <b v-else class="span-all">{{ t('animal') }} · {{ moving[0]?.animal_id }}</b>
      <label class="span-all">{{ t('targetFlock') }}
        <Choice :disabled="busy" v-model="assigned" :items="flockOptions.filter(f=>f.status==='active')" nullable empty="unassigned" />
      </label>
      <div class="span-all">
        <p v-for="s in moving" :key="s.id">{{s.animal_id}} · {{flockName(s.flock_id)}} → <b>{{flockName(assigned)}}</b></p>
      </div>
      <small class="span-all">{{ t('moveHint') }}</small>
    </div>
    <div v-else class="fields">
      <label>{{ t('number') }}<input v-model.trim="form.number" maxlength="64" required></label>
      <label>{{ t('flockName') }}<input v-model.trim="form.name" maxlength="120" required></label>
      <label>{{ t('flockType') }}<Choice v-model="form.flock_type" :items="types" tag/></label>
      <label>{{ t('breed') }}<input v-model.trim="form.breed" maxlength="80" placeholder="Merino" required></label>
      <label>{{ t('zones') }}<Choice v-model="form.zone_id" :items="zones" empty="unassigned" nullable/></label>
      <label>{{ t('quantity') }}<input v-model.number="form.quantity" type="number" min="0" max="9007199254740991" step="1" :placeholder="t('undeclared')"></label>
      <label>{{ t('health') }}<Choice v-model="form.health_status" :items="['healthy','unknown','attention','quarantine']" prefix="health_" /></label>
      <label>{{ t('status') }}<Choice v-model="form.status" :items="['active','inactive']" /></label>
      <small class="span-all">{{ t('flockHint') }}</small>
    </div>
  </PanelDialog>
</template>


<style scoped>
@media (max-width: 680px) {
  .flock-table thead { display:none }
  .flock-table tbody { display:block }
  .flock-table tr {
    display:grid;
    grid-template-columns:repeat(3,minmax(0,1fr));
    border-bottom:1px solid var(--line);
    padding:10px 0;
  }
  .table-wrap .flock-table td {
    min-width:0;
    max-width:none;
    padding:6px;
    border:0;
    text-align:left;
    position:static;
    box-shadow:none;
  }
  .flock-table td:first-child,.flock-table td:last-child { grid-column:span 2 }
  .flock-table td[data-label]::before {
    display:block;
    content:attr(data-label);
    color:var(--text-secondary);
    font-size:12px;
  }
  .table-wrap .flock-table td:last-child { text-align:right; white-space:normal }
}
</style>
