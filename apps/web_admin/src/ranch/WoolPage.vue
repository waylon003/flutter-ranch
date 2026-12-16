<script setup lang="ts">
import {useRoute,useRouter} from 'vue-router'
import EmptyState from '../EmptyState.vue'
import Choice from '../Choice.vue'
import TimeRange from '../TimeRange.vue'
import Statistics from './Statistics.vue'
import {interval,type WallRange} from '../time'
import {watch,computed, onMounted, onUnmounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import PhotoViewer from './PhotoViewer.vue'
import PanelDialog from './PanelDialog.vue'
import TablePager from './TablePager.vue'
import WoolHistogram from './WoolHistogram.vue'
import { byId, pages, query, useAction, useRead, usePage, useRanch, type Page,type Zone, type Device, type Flock } from './workspace'
import { csvReport, type Measurement, type Batch, type Photo, type ReportInfo } from './wool'
import { saveFile, verifiedBlob, type SignedDownload } from './media'

const { t, locale } = useI18n()
const { ranch, api, date, canImport } = useRanch()
const { run, busy, error } = useAction()
const {run:readContext,busy:initial,error:contextError}=useRead()
const { rows, page, next, busy: loading, error: listError, load, forward, back } = usePage<Measurement>(api)
const devices = ref<Device[]>([]), zones = ref<Zone[]>([]), flocks = ref<Flock[]>([])
const batches = ref<Batch[]>([])
const tab = ref('batchList'), zone = ref(''), batchSearch = ref('')
const batch = ref(''), device = ref(''), flock = ref(''), animal = ref('')
const basis = ref('received_at'), range=ref<WallRange>(null)
const route=useRoute(),router=useRouter()
const more=ref(false),cursor=ref<string|null>(null),fetching=ref(false)
async function moreBatches(){
 if(fetching.value)return
 fetching.value=true
 try{
 const result=await api<Page<Batch>>(query('/wool-batches',{order:'desc',limit:'50',cursor:cursor.value||''}))
 batches.value.push(...result.items)
 cursor.value=result.next_cursor
 }catch{error.value='loadError'}finally{fetching.value=false}
}
const naming = ref<Batch>(), name = ref('')
const detail = ref<Measurement>()
const photo = ref<Photo>(), photoData = ref<Blob>(), photoURL = ref('')
const include=ref(true)
const previewError = ref('')
const exporting = ref(false)
const applied = ref('')
let searchVersion=0
let disposed = false
let request: AbortController | undefined
const filtered = computed(() => batches.value.filter(b =>
  (!zone.value || b.zone_id === zone.value) && (!flock.value || b.flock_id === flock.value)
  && (!device.value || b.device_id === device.value) && b.name.toLowerCase().includes(batchSearch.value.trim().toLowerCase())))
const batchName = (id: string) => byId(batches.value, id)
const deviceName = (id: string) => byId(devices.value, id)
const blocked = computed(() => busy.value || initial.value || loading.value || exporting.value)

const recordPath = computed(() => query('/wool-records', {
  batch_id: batch.value, device_id: device.value, flock_id: flock.value,
  animal_id: animal.value.trim(), time_basis: basis.value,
  order:'desc',...interval(range.value,ranch.time_zone),
}))
const dirty = computed(() => !!applied.value && applied.value !== recordPath.value)
function restore(){
 const q=route.query
 tab.value=q.tab==='records'||q.animal_id||q.device_id||q.batch_id?'recordsList':'batchList'
 batch.value=String(q.batch_id||'');animal.value=String(q.animal_id||'');device.value=String(q.device_id||'')
 flock.value=String(q.flock_id||'');basis.value=q.time_basis==='measured_at'?'measured_at':'received_at'
 more.value=!!(device.value||flock.value||q.time_basis)
 range.value=q.start&&q.end?[String(q.start),String(q.end)]:null
 if(tab.value==='recordsList')void fetchRecords(false)
}
watch(()=>route.query,restore)
async function fetchRecords(sync=true) {
 error.value=''
 if(!interval(range.value,ranch.time_zone)){error.value='invalidClock';return}
 if(sync){
 const q={tab:'records',animal_id:animal.value.trim()||undefined,batch_id:batch.value||undefined,
  device_id:device.value||undefined,flock_id:flock.value||undefined,time_basis:basis.value==='received_at'?undefined:basis.value,
  start:range.value?.[0],end:range.value?.[1]}
 if(!await router.push({query:q}))return
 }
 const path=recordPath.value
 const current=++searchVersion
 await load(path)
 if(current===searchVersion && !listError.value)applied.value=path
}
async function records(id=''){
 const result=await router.push({query:{tab:'records',batch_id:id||undefined}})
 if(result)restore()
}
function resetBatches(){
 zone.value=flock.value=device.value=batchSearch.value=''
}
function rename() {
  void run(async () => {
    const updated = await api<Batch>('/wool-batches/' + naming.value!.id, 'PATCH', { name: name.value.trim() })
    batches.value = batches.value.map(b => b.id === updated.id ? {...b,...updated} : b)
    naming.value = undefined
  })
}
function clearPhoto() {
  request?.abort()
  if (photoURL.value) URL.revokeObjectURL(photoURL.value)
  photoURL.value = previewError.value = ''
  photo.value = photoData.value = undefined
}
function closeDetail() {
  clearPhoto()
  detail.value = undefined
  error.value = ''
}
function show(record: Measurement) {
  error.value = ''
  include.value=true;detail.value = record
}
async function preview(p: Photo) {
  clearPhoto()
  photo.value = p
  const token = request = new AbortController()
  try {
    const link = await api<SignedDownload>('/wool-records/' + detail.value!.record_id + '/photos/' + p.photo_index + '/download?variant=' + p.variant)
    const blob = await verifiedBlob(link, token.signal)
    if (token.signal.aborted) return
    photoData.value = blob
    photoURL.value = URL.createObjectURL(blob)
  } catch { if (!token.signal.aborted) previewError.value = 'mediaError' }
}
async function* exportPages(path: string) {
  for await (const group of pages<Measurement>(api,path)) {
    if (disposed) break
    yield group
  }
}
function download(format: 'pdf' | 'csv', single?: Measurement) {
  void run(async () => {
    exporting.value = true
    try {
      const info: ReportInfo = { name:ranch.name, zone:ranch.time_zone, locale:locale.value, t, date, device:deviceName, batch:batchName }
      if(single&&canImport&&include.value&&!photoData.value&&single.photos.length){
       await preview(single.photos.find(p=>p.variant==='preview')??single.photos[0])
       if(!photoData.value)return
      }
      const data = exportPages(applied.value)
      const file = format === 'csv' ? await csvReport(data,info)
        : await (await import('./pdf')).pdfReport(data,info,single,include.value?photoData.value:undefined)
      if (!disposed) saveFile(file, 'Moxton-' + (single?.record.animal_id ?? 'wool') + '-' + new Date().toISOString().slice(0,10) + '.' + format)
    } finally { exporting.value = false }
  })
}
onUnmounted(() => { disposed = true; clearPhoto() })
onMounted(() => {
  restore()
  void moreBatches()
  void readContext(async signal => {
    const [all, zoneList, flockList] = await Promise.all([
      api<Device[]>('/devices','GET',undefined,signal),
      api<Zone[]>('/zones','GET',undefined,signal),
      api<Flock[]>('/flocks','GET',undefined,signal),
    ])
    if (signal.aborted) return
    devices.value = all.filter(d => d.product_type === 'wool_analyzer')
    zones.value = zoneList
    flocks.value = flockList
  })
})
</script>

<template>
  <section class="card">
    <div class="tabs">
      <button v-for="key in ['batchList','recordsList']" :key="key" :aria-pressed="tab === key" :disabled="blocked"
        @click="key === 'recordsList' ? records() : router.push({query:{tab:'batches'}})">{{ t(key) }}</button>
    </div>
    <form class="toolbar" @submit.prevent="tab === 'recordsList' && fetchRecords()">
      <template v-if="tab === 'batchList'">
        <input v-model="batchSearch" type="search" class="field" :aria-label="t('batchName')" :placeholder="t('batchName')">
        <Choice v-model="zone" :items="zones" empty="allZones" :aria-label="t('zones')"/>
      </template>
      <template v-else>
        <input v-model="animal" class="field" type="search" :aria-label="t('tagExact')" :placeholder="t('tagExact')" maxlength="64">
        <Choice v-model="batch" :items="batches.map(b=>({id:b.id,name:b.name+' · #'+b.source_batch_id}))" empty="allBatches" :aria-label="t('batch')"/>
        <TimeRange v-model="range" :zone="ranch.time_zone"/>
        <button class="btn">{{ t('filter') }}</button>
        <button type="button" class="text-btn" @click="records()">{{t('reset')}}</button>
        <button type="button" class="text-btn" :aria-expanded="more" @click="more=!more">{{t('moreFilters')}} ⌄</button>
      </template>
      <div v-if="more||tab==='batchList'" class="toolbar mb-0" style="width:100%">
       <Choice v-model="device" :items="devices.map(d=>({id:d.id,name:d.name+' · '+d.device_sn}))" empty="allDevices" :aria-label="t('nav_devices')"/>
       <Choice v-model="flock" :items="flocks" empty="allFlocks" :aria-label="t('flocks')"/>
       <Choice v-if="tab==='recordsList'" v-model="basis" :items="[{id:'received_at',name:t('receivedAt')},{id:'measured_at',name:t('measuredAt')}]"/>
       <small v-if="basis==='measured_at'">{{t('unknownZone')}}</small>
      </div>
      <button v-if="cursor" type="button" class="text-btn" :disabled="fetching" @click="moreBatches">{{t('loadMore')}}</button>
    </form>
    <p v-if="contextError" class="alert" role="alert">{{ t(contextError) }}</p>
    <p v-if="error && !detail && !naming" class="alert" role="alert">{{ t(error) }}</p>
    <template v-if="tab === 'batchList'">
      <div class="table-wrap" :aria-busy="loading||fetching">
        <table>
          <thead><tr><th :class="{num:['cv','records','animalCount','meanLabel'].includes(key)}" v-for="key in ['batch','deviceName','zones','flocks','records','animalCount','meanLabel','receivedAt','actions']" :key="key">{{ t(key) }}</th></tr></thead>
          <tbody><tr v-for="b in initial ? [] : filtered" :key="b.id">
            <td><b>{{ b.name }}</b><div class="muted">#{{ b.source_batch_id }}</div></td>
            <td>{{ deviceName(b.device_id) }}</td><td>{{ byId(zones,b.zone_id) }}</td><td>{{ byId(flocks,b.flock_id) }}</td>
            <td class="num">{{ b.record_count }}</td><td class="num">{{ b.animal_count }}</td><td class="num">{{b.mean_um?.toFixed(2)??'—'}}</td><td>{{date(b.latest_received_at)}}</td>
            <td><button class="text-btn" :disabled="blocked" @click="records(b.id)">{{ t('viewRecords') }}</button>
              <button v-if="canImport && devices.some(d => d.id === b.device_id)" class="text-btn" @click="naming = b; name = b.name; error = ''">{{ t('rename') }}</button>
            </td>
          </tr></tbody>
        </table>
      </div>
      <EmptyState v-if="initial || (!filtered.length && !error)" :busy="initial || fetching"
        :filtered="!!(batchSearch || zone || device || flock)" @clear="resetBatches"/>
    </template>
    <template v-else>
      <p v-if="dirty && !loading" class="muted">{{ t('pendingFilter') }} <button class="text-btn" @click="fetchRecords()">{{t('filter')}}</button></p>
      <div class="split mb-4">
        <small>{{ t('timeZone') }} · {{ ranch.time_zone }}</small>
        <div class="cluster">
          <span v-if="exporting">{{ t('exporting') }}</span>
          <button class="btn" :disabled="blocked || !rows.length || !!listError" @click="download('csv')">{{ t('exportCsv') }}</button>
          <button class="btn" :disabled="blocked || !rows.length || !!listError" @click="download('pdf')">{{ t('exportPdf') }}</button>
        </div>
      </div>
      <p v-if="listError" class="alert" role="alert">{{ t(listError) }}</p>
      <div class="table-wrap" :aria-busy="loading||fetching">
        <table>
          <thead><tr><th :class="{num:['cv','records','animalCount','meanLabel'].includes(key)}" v-for="key in ['animal','batch','measuredAt','receivedAt','meanLabel','cv','actions']" :key="key">{{ t(key) }}</th></tr></thead>
          <tbody><tr v-for="row in rows" :key="row.record_id">
            <td class="mono">{{ row.record.animal_id }}</td><td>{{ row.batch_name||batchName(row.batch_id) }}</td>
            <td>{{ date(row.record.measured_at) }}</td><td>{{ date(row.received_at) }}</td>
            <td class="num">{{ row.record.stats.mean.toFixed(2) }}</td><td class="num">{{ row.record.stats.cv.toFixed(2) }}%</td>
            <td><button class="text-btn" :disabled="blocked" @click="show(row)">{{ t('detail') }}</button></td>
          </tr></tbody>
        </table>
      </div>
      <EmptyState v-if="!rows.length && !listError && !error" :busy="loading"
        :filtered="!!(animal || batch || device || flock || range)" @clear="records()"/>
      <TablePager :page="page" :next="next" :busy="blocked" @forward="forward" @back="back" />
    </template>
  </section>
  <PanelDialog v-if="naming" :title="t('rename')" :error="error" :busy="busy" action="save" :disabled="!name.trim()"
    @cancel="naming=undefined; error=''" @submit="rename">
    <div class="fields"><label class="span-all">{{ t('batchName') }}<input v-model="name" required maxlength="120"></label></div>
  </PanelDialog>
  <PanelDialog v-if="detail" :title="t('detail')+' · '+ detail.record.animal_id" :busy="busy" :error="error" drawer @cancel="closeDetail">
    <div class="split"><b>{{ detail.batch_name||batchName(detail.batch_id) }} · {{ deviceName(detail.device_id) }}</b><small>{{ t('boardTime') }} {{ detail.record.time }}</small></div>
    <router-link :to="{path:'/ranch/livestock',query:{tab:'sheep',animal_id:detail.record.animal_id}}">{{t('sheep')}} · {{detail.record.animal_id}} ↗</router-link>
    <Statistics :detail="detail"/>
    <WoolHistogram :detail="detail" />
    <h2>{{ t('photo') }}</h2>
    <p v-if="!canImport || !detail.photos.length" class="muted">{{ t(!canImport ? 'mediaRestricted' : 'noPhoto') }}</p>
    <div v-else class="cluster mt-3">
      <button v-for="p in detail.photos" :key="p.photo_index+p.variant" class="btn" type="button" :disabled="busy" :aria-pressed="photo===p" @click="preview(p)">
        {{ t(p.variant) }} {{ p.photo_index + 1 }}
      </button>
      <button v-if="photo && photoData" type="button" class="text-btn" @click="saveFile(photoData, detail.record_id+'-'+photo.photo_index+'-'+photo.variant+(photo.content_type==='image/png'?'.png':'.jpg'))">{{ t('download') }}</button>
    </div>
    <p v-if="previewError" role="alert" class="alert">{{ t(previewError) }}</p>
    <PhotoViewer v-else-if="photoURL&&photoData" :url="photoURL" :bytes="photoData.size" @error="previewError='mediaError'"/>
    <p v-else-if="photo" class="muted">{{ t('loading') }}</p>
    <template #footer><label v-if="canImport&&detail.photos.length"><input v-model="include" type="checkbox">{{t('includePreview')}}</label>
      <button class="btn" type="button" :disabled="busy" @click="closeDetail">{{ t('close') }}</button>
      <button class="btn primary" type="button" :disabled="busy || (!!photo && !photoData && !previewError)" @click="download('pdf',detail)">{{ t('exportPdf') }}</button>
    </template>
  </PanelDialog>
</template>
