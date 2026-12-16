<script setup lang="ts">
import EmptyState from '../EmptyState.vue'
import CopyValue from '../CopyValue.vue'
import {useRoute,useRouter} from 'vue-router'
import {useMessage} from 'naive-ui'
import Choice from '../Choice.vue'
import Statistics from '../ranch/Statistics.vue'
import TimeRange from '../TimeRange.vue'
import {interval,formatDate,localHint,type WallRange} from '../time'
import { watch,computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { useAdmin,useOperation,type Binding } from './admin'
import { byId,query,usePage,type Ranch,type Zone,type Device } from '../ranch/workspace'
import { area } from '../ranch/geometry'
import { zoneColorMap } from '../ranch/zoneColors'
import { type Measurement } from '../ranch/wool'
import PanelDialog from '../ranch/PanelDialog.vue'
import BoundaryMap from '../ranch/BoundaryMap.vue'
import WoolHistogram from '../ranch/WoolHistogram.vue'
import TablePager from '../ranch/TablePager.vue'
import PrivateMedia from './PrivateMedia.vue'
import UnbindDialog from './UnbindDialog.vue'

type Inspected = Device & { unbound_at:string|null }
interface Inspection {
  ranch:Ranch; devices:Inspected[]; zones:Zone[]
  members:{id:string;user_id:string;identifier_hint?:string;display_name:string;status:string;role:string}[]
  dashboard:{sheep_count:number;flock_count:number;zone_count:number;wool_records_30d:number;mean_um_30d:number|null}
}
interface Session {
  id:string; session_id:number|string; started_at_ms:number; ended_at_ms:number; total:number|null
  videos:{ id:string;byte_size:number;duration_ms:number;count_total:number }[]
}
const props=defineProps<{id:string}>()
const {t,locale}=useI18n()
const {api,can}=useAdmin()
const route=useRoute(),router=useRouter(),toast=useMessage()
const sections:Record<string,string>={info:'ranchInfo',devices:'ranchDevices',wool:'woolRecords',camera:'sessions'}
const range=ref<WallRange>(null)
const date=(v:string|number|null)=>formatDate(v,data.value!.ranch.time_zone,locale.value)
const {run,busy,error}=useOperation()
const base='/ranches/'+encodeURIComponent(props.id)
const data=ref<Inspection>()
const binding=ref<Binding>()

const tab=ref('ranchInfo')
const cameras=computed(()=>data.value?.devices.filter(d=>d.product_type==='ai_camera') ?? [])
const analysers=computed(()=>data.value?.devices.filter(d=>d.product_type==='wool_analyzer') ?? [])
const zoneColors = computed(() => zoneColorMap(data.value?.zones ?? []))
const deviceCounts = computed(() => {
  const counts: Record<string, number> = {}
  for (const d of data.value?.devices ?? []) {
    if (!d.unbound_at && d.zone_id) counts[d.zone_id] = (counts[d.zone_id] ?? 0) + 1
  }
  return counts
})
const animal=ref(''), analyser=ref(''), camera=ref('')
const focus=ref<Zone>()
const map=ref<InstanceType<typeof BoundaryMap>>()
const selectedZone=ref<Zone>()
const measure=ref<Measurement>()
const wool=usePage<Measurement>(api)
const archive=usePage<Session>(api)
const sessionPath=computed(()=>base+'/devices/'+camera.value+'/camera-sessions')
const waiting=computed(()=>wool.busy.value || archive.busy.value)
function reload() {
  return run(async()=>{ data.value=await api(base) })
}
function switchTab(key:string) {
  void router.push({query:{...route.query,section:Object.keys(sections).find(k=>sections[k]===key)}})
}
function restore(){
  if(!data.value)return
  const key=sections[String(route.query.section)]||'ranchInfo'
  tab.value=key
  if (key==='woolRecords') loadWool()
  if (key==='sessions' && cameras.value.length) {
    camera.value ||= cameras.value[0].id
    loadSessions()
  }
}
function loadWool() {
  measure.value=undefined
  const times=interval(range.value,data.value!.ranch.time_zone)
  if(!times){error.value='invalidClock';return}
  error.value=''
  void wool.load(query(base+'/wool-records',{...times,order:'desc',animal_id:animal.value.trim(),device_id:analyser.value}))
}
function resetWool(){
  range.value=null
  animal.value=analyser.value=''
  loadWool()
}
function loadSessions() {
  archive.rows.value=[]
  archive.next.value=null
  void archive.load(sessionPath.value)
}
function unbound() {
  binding.value=undefined
  toast.success(t('unboundDone'))
  void reload()
}
onMounted(async()=>{await reload();restore()})
watch(()=>route.query.section,restore)
</script>

<template>
  <section class="card">
    <div class="split mb-4">
      <div><router-link to="/admin/ranches">{{t('nav_ranches')}}</router-link><router-link v-if="route.query.origin" :to="{path:'/admin/ranches',query:{user:route.query.origin}}"> / {{route.query.username}}</router-link> / {{data?.ranch.name}}</div>
      <div class="cluster">
        <router-link :to="{path:'/admin/device-registry',query:{ranch_id:id}}">{{ t('registry') }}</router-link>
        <router-link :to="{path:'/admin/feedback',query:{ranch_id:id}}">{{ t('viewFeedback') }}</router-link>
      </div>
    </div>
    <p v-if="error" class="alert" role="alert">{{ t(error) }}</p>
    
    <template v-if="data">
      <div class="ops-summary">
        <div class="split"><b>{{ data.ranch.name }}</b><span>{{ data.ranch.locality }} · {{ data.ranch.state_code }} · {{ data.ranch.time_zone }}</span></div>
        <small class="mono"><CopyValue :value="data.ranch.id" short/></small>
        <div class="cluster summary">
          <div>{{ t('zones') }}<strong>{{ data.dashboard.zone_count }}</strong></div>
          <div>{{ t('flocks') }}<strong>{{ data.dashboard.flock_count }}</strong></div>
          <div>{{ t('sheep') }}<strong>{{ data.dashboard.sheep_count }}</strong></div>
          <div>{{ t('records') }} · {{ t('days') }}<strong>{{ data.dashboard.wool_records_30d }}</strong></div>
          <div>{{ t('meanLabel') }}<strong>{{ data.dashboard.mean_um_30d?.toFixed(2) ?? '—' }}</strong></div>
        </div>
      </div>
      <div class="tabs inner-tabs"><button v-for="k in ['ranchInfo','ranchDevices','woolRecords','sessions']" :key="k" :disabled="waiting || busy" :aria-pressed="tab===k" @click="switchTab(k)">{{ t(k) }}</button></div>
      <p v-if="tab==='sessions'||tab==='woolRecords'" class="muted">{{t('range')}} · {{data.ranch.time_zone}}</p>
      <template v-if="tab==='ranchInfo'">
        <div class="row-line">{{ data.ranch.address || data.ranch.locality }} · {{ data.ranch.longitude ?? '—' }}, {{ data.ranch.latitude ?? '—' }}</div>
        <h2 class="mb-3">{{ t('member') }}</h2>
        <div class="table-wrap"><table>
          <thead><tr><th :class="{num:['meanLabel','total'].includes(k)}" v-for="k in ['member','role','status','userId']" :key="k">{{ t(k) }}</th></tr></thead>
          <tbody><tr v-for="m in data.members" :key="m.id">
            <td>{{ m.display_name }} {{ m.identifier_hint }}</td><td>{{ t('role_'+m.role) }}</td><td><span class="badge" :class="m.status">{{t(m.status==='active'?'joined':'invited')}}</span></td>
            <td><router-link class="mono" :to="{path:'/admin/ranches',query:{user:m.user_id,origin:id,ranchName:data.ranch.name}}">{{t('details')}}</router-link> <CopyValue :value="m.user_id" short/></td>
          </tr></tbody>
        </table></div>
      </template>
      <template v-else-if="tab==='ranchDevices'">
        <h2 class="mb-3">{{ t('nav_devices') }}</h2>
        <div class="table-wrap"><table>
          <thead><tr><th :class="{num:['meanLabel','total'].includes(k)}" v-for="k in ['deviceName','sn','product','zones','status','actions']" :key="k">{{ t(k) }}</th></tr></thead>
          <tbody><tr v-for="d in data.devices" :key="d.id">
            <td>{{ d.name }}</td><td class="mono">{{ d.device_sn }}</td><td>{{ t(d.product_type) }}</td><td>{{ byId(data.zones,d.zone_id) }}</td>
            <td><span class="badge" :class="d.unbound_at?'unbound':d.status">{{t(d.unbound_at?'unbound':d.status)}}</span><div v-if="d.unbound_at"><small>{{ date(d.unbound_at) }}</small></div></td>
            <td><button v-if="!d.unbound_at && can('unbindDevice')" class="text-btn danger" @click="binding={device_id:d.id,device_sn:d.device_sn,ranch_name:data.ranch.name}">{{ t('unbind') }}</button><span v-else>—</span></td>
          </tr></tbody>
        </table></div>
        <p v-if="!data.devices.length" class="muted">{{ t('noResults') }}</p>
        <h2 class="mt-6">{{ t('zones') }}</h2>
        <BoundaryMap v-if="data.zones.some(z=>z.boundary_geojson)" ref="map" :selected-zone="focus" :zone-colors="zoneColors" :device-counts="deviceCounts" :home="[data.ranch.longitude??133.775,data.ranch.latitude??-25.274]" :points="focus?.boundary_geojson?.coordinates[0].slice(0,-1)??[]" :others="data.zones.filter(z=>z.id!==focus?.id)" :editing="false" :initial-zoom="15" @choose="z=>focus=z"/>
        <div v-for="z in data.zones" :key="z.id" class="row-line split">
          <button class="text-btn cluster" @click="focus=z;map?.$el.scrollIntoView({behavior:'smooth',block:'center'})"><span class="zone-dot" :style="{ background: zoneColors[z.id] }"></span><span>{{z.name}}</span><small v-if="deviceCounts[z.id]" class="muted">· {{ t('zoneDeviceBadge', { n: deviceCounts[z.id] }) }}</small></button><button v-if="z.boundary_geojson" class="text-btn" @click="selectedZone=z">{{ t('nav_zones') }}</button><span>{{ z.boundary_geojson ? (area(z.boundary_geojson.coordinates[0])/10000).toLocaleString(locale)+' ha' : t('noBoundary') }}</span>
        </div>
        <p v-if="!data.zones.length" class="muted">{{ t('noZones') }}</p>
      </template>
      <template v-else-if="tab==='woolRecords'">
        <form class="toolbar" @submit.prevent="loadWool">
          <input v-model="animal" type="search" class="field" :aria-label="t('animal')" :placeholder="t('animal')" maxlength="64">
          <Choice v-model="analyser" :items="analysers.map(d=>({id:d.id,name:d.name+' · '+d.device_sn+(d.unbound_at?t('unbound'):'')}))" empty="allDevicesAdmin" :aria-label="t('wool_analyzer')"/>
          <TimeRange v-model="range" :zone="data.ranch.time_zone"/>
          <button class="btn" :disabled="waiting">{{ t('search') }}</button>
        </form>
        <p v-if="wool.error.value" class="alert" role="alert">{{ t(wool.error.value) }}</p>
        <PanelDialog v-if="measure" drawer :title="t('recordView')+' · '+measure.record.animal_id" @cancel="measure=undefined">
          {{measure.batch_name}} · {{date(measure.received_at)}} · {{data.ranch.time_zone}}
          <Statistics :detail="measure"/>
          <WoolHistogram :key="measure.record_id" :detail="measure" />
          <small>{{ t('privateNotice') }}</small>
          <div class="cluster mt-3">
            <span v-if="!measure.photos.length">{{ t('noPhoto') }}</span>
            <PrivateMedia v-for="ph in measure.photos" :key="measure.record_id+ph.variant+ph.photo_index" :label="t(ph.variant)+' '+(ph.photo_index+1)"
              :path="base+'/wool-records/'+measure.record_id+'/photos/'+ph.photo_index+'/download?variant='+ph.variant"
              :file="measure.record_id+'-'+ph.photo_index+'-'+ph.variant+(ph.content_type==='image/png'?'.png':'.jpg')" />
          </div>
        </PanelDialog>
        <div class="table-wrap" :aria-busy="waiting"><table>
          <thead><tr><th :class="{num:['meanLabel','total'].includes(k)}" v-for="k in ['animal','deviceName','batch','meanLabel','measuredAt','receivedAt','actions']" :key="k">{{ t(k) }}</th></tr></thead>
          <tbody><tr v-for="m in wool.rows.value" :key="m.record_id">
            <td class="mono">{{ m.record.animal_id }}</td><td>{{ byId(data.devices,m.device_id) }}</td><td>{{m.batch_name}} · #{{ m.record.batch_id }}</td>
            <td class="num">{{ m.record.stats.mean.toFixed(2) }}</td><td :title="localHint(m.record.measured_at,locale)">{{ date(m.record.measured_at) }}</td><td :title="localHint(m.received_at,locale)">{{ date(m.received_at) }}</td>
            <td><button class="text-btn" @click="measure=m">{{ t('details') }}</button></td>
          </tr></tbody>
        </table></div>
        <EmptyState v-if="!wool.rows.value.length && !wool.error.value && !error" :busy="waiting"
          :filtered="!!(range || animal || analyser)" @clear="resetWool"/>
        <TablePager :page="wool.page.value" :next="wool.next.value" :busy="waiting" @back="measure=undefined;wool.back()" @forward="measure=undefined;wool.forward()" />
      </template>
      <template v-else>
        <Choice v-if="cameras.length" v-model="camera" :items="cameras.map(d=>({id:d.id,name:d.name+' · '+d.device_sn+(d.unbound_at?t('unbound'):'')}))" :aria-label="t('selectCamera')" :disabled="waiting" @change="loadSessions"/>
        <p class="muted">{{ t('privateNotice') }}</p>
        <p v-if="archive.error.value" class="alert" role="alert">{{ t(archive.error.value) }}</p>
        <div class="table-wrap" :aria-busy="archive.busy.value"><table>
          <thead><tr><th :class="{num:['meanLabel','total'].includes(k)}" v-for="k in ['session','start','end','total','videosCount']" :key="k">{{ t(k) }}</th></tr></thead>
          <tbody><tr v-for="s in archive.rows.value" :key="s.id">
            <td>#{{ s.session_id }}</td><td :title="localHint(s.started_at_ms,locale)">{{ date(s.started_at_ms) }}</td><td :title="localHint(s.ended_at_ms,locale)">{{ date(s.ended_at_ms) }}</td><td class="num">{{ s.total ?? t('unknown') }}</td>
            <td><span v-if="!s.videos.length">—</span>
              <div v-for="(v,i) in s.videos" :key="v.id" class="cluster">
                <PrivateMedia :label="t('video',{n:i+1})" :path="sessionPath+'/'+s.id+'/videos/'+v.id+'/download'" :file="v.id+'.mp4'" :video-bytes="v.byte_size" />
                <small>{{ (v.duration_ms/1000).toFixed(1) }} s · {{ v.count_total }}</small>
              </div>
            </td>
          </tr></tbody>
        </table></div>
        <p v-if="!archive.rows.value.length" class="empty">{{ t(waiting?'loading':'noCamera') }}</p>
        <TablePager :page="archive.page.value" :next="archive.next.value" :busy="waiting" @back="archive.back" @forward="archive.forward" />
      </template>
    </template>
  </section>
  <PanelDialog v-if="selectedZone?.boundary_geojson && data" wide :title="selectedZone.name+' · '+t('readOnly')" @cancel="selectedZone=undefined">
    <BoundaryMap :editing="false" :selected-zone="selectedZone" :zone-colors="zoneColors" :device-counts="deviceCounts" :home="[data.ranch.longitude ?? 133.775, data.ranch.latitude ?? -25.274]"
      :initial-zoom="15" :points="selectedZone.boundary_geojson.coordinates[0].slice(0,-1)" :others="data.zones.filter(z=>z.id!==selectedZone?.id)" />
  </PanelDialog>
  <UnbindDialog v-if="binding" :binding="binding" @cancel="binding=undefined" @done="unbound" />
</template>
