<script setup lang="ts">
import PageActions from '../PageActions.vue'
import RowActions from '../RowActions.vue'
import {useRoute,useRouter} from 'vue-router'
import EmptyState from '../EmptyState.vue'
import Choice from '../Choice.vue'
import TimeRange from '../TimeRange.vue'
import Statistics from './Statistics.vue'
import {interval,type WallRange} from '../time'
import { watch, computed, onMounted, onUnmounted, ref } from 'vue'
import { NButton, NCheckbox, NForm, NFormItem, NInput } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { inputTestAttrs } from '../components/ui'
import PhotoViewer from './PhotoViewer.vue'
import PanelDialog from './PanelDialog.vue'
import TablePager from './TablePager.vue'
import WoolHistogram from './WoolHistogram.vue'
import IconGlyph from './IconGlyph.vue'
import { byId, pages, query, useAction, useRead, usePage, useRanch, type Page,type Zone, type Device, type Flock } from './workspace'
import { sourceKey, tagged, relatedTemporary, counts, csvReport, type Measurement, type Batch, type Photo, type ReportInfo } from './wool'
import { saveFile, verifiedBlob, type SignedDownload } from './media'

const { t, locale } = useI18n()
const { ranch, api, date, canImport } = useRanch()
const { run, busy, error } = useAction()
const {run:readContext,busy:initial,error:contextError}=useRead()
const { total, rows, page, next, busy: loading, error: listError, load, forward, back, refresh:refreshRows } = usePage<Measurement>(api)
const devices = ref<Device[]>([]), zones = ref<Zone[]>([]), flocks = ref<Flock[]>([])
const batches = ref<Batch[]>([])
const archivedDevices = computed(() => new Map(batches.value
  .filter(b => b.device_unbound && b.device_sn)
  .map(b => [b.device_id, b.device_sn+' · '+t('woolUnbound')+' · '+b.device_id.slice(0,8)])))
const deviceOptions = computed(() => [
  ...devices.value.filter(d => !archivedDevices.value.has(d.id)).map(d => ({id:d.id,name:d.name+' · '+d.device_sn})),
  ...Array.from(archivedDevices.value, ([id, name]) => ({id,name})),
])
const tab = ref('batchList'), zone = ref(''), batchSearch = ref('')
const identity=ref('')
const batch = ref(''), device = ref(''), flock = ref(''), animal = ref('')
const basis = ref('received_at'), range=ref<WallRange>(null)
const route=useRoute(),router=useRouter()
const more=ref(false),cursor=ref<string|null>(null),fetching=ref(false)
async function moreBatches(reset=false){
 if(fetching.value)return
 fetching.value=true
 try{
 const result=await api<Page<Batch>>(query('/wool-batches',{order:'desc',limit:'50',cursor:reset?'':cursor.value||'',name_q:batchSearch.value.trim(),device_id:device.value}))
 if(reset)batches.value=result.items
 else batches.value.push(...result.items)
 cursor.value=result.next_cursor
 }catch{error.value='loadError'}finally{fetching.value=false}
}
const naming = ref<Batch>(), name = ref('')
const detail = ref<Measurement>(), sampleRounds=ref<Measurement[]>([])
let sampleRequest=0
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
  && (!device.value || b.device_id === device.value)))
const batchName = (id: string) => byId(batches.value, id)
function attribution(row:Measurement){
 const batch=batches.value.find(b=>b.id===row.batch_id)
 const flockId=row.batch_flock_id===undefined?batch?.flock_id:row.batch_flock_id
 const zoneId=row.batch_zone_id===undefined?batch?.zone_id:row.batch_zone_id
 if(flockId===undefined&&zoneId===undefined)return '—'
 return [flockId&&byId(flocks.value,flockId),zoneId&&byId(zones.value,zoneId)].filter(Boolean).join(' · ')||t('unlinked')
}
const deviceName = (id: string) => archivedDevices.value.get(id) ?? byId(devices.value, id)
const blocked = computed(() => busy.value || initial.value || loading.value || exporting.value)

const recordPath = computed(() => query('/wool-records', {
  batch_id: batch.value, device_id: device.value, flock_id: flock.value, zone_id:zone.value,
  identity:identity.value,animal_id: animal.value.trim(), time_basis: basis.value,
  order:'desc',...interval(range.value,ranch.time_zone),
}))
const dirty = computed(() => !!applied.value && applied.value !== recordPath.value)
const summary=computed(()=>{
  const stats=rows.value.map(row=>row.record.stats)
  if(!stats.length)return
  const means=stats.map(s=>s.mean)
  return {
    mean:(means.reduce((sum,n)=>sum+n,0)/stats.length).toFixed(2),
    cv:(stats.reduce((sum,s)=>sum+s.cv,0)/stats.length).toFixed(2),
    range:Math.min(...means).toFixed(2)+'–'+Math.max(...means).toFixed(2),
  }
})
let debounce=0
function schedule(){
  window.clearTimeout(debounce)
  debounce=window.setTimeout(()=>fetchRecords(),300)
}
function restore(){
 window.clearTimeout(debounce)
 const q=route.query
 tab.value=q.tab==='records'||q.animal_id||q.device_id||q.batch_id?'recordsList':'batchList'
 identity.value=String(q.identity||'')
 batch.value=String(q.batch_id||'');animal.value=String(q.animal_id||'');device.value=String(q.device_id||'')
 zone.value=String(q.zone_id||'')
 flock.value=String(q.flock_id||'');basis.value=q.time_basis==='measured_at'?'measured_at':'received_at'
 more.value=more.value||!!(device.value||flock.value||zone.value||q.time_basis)
 range.value=q.start&&q.end?[String(q.start),String(q.end)]:null
 if(tab.value==='recordsList')void fetchRecords(false)
}
watch(()=>route.query,restore)
async function fetchRecords(sync=true) {
 window.clearTimeout(debounce)
 error.value=''
 if(!interval(range.value,ranch.time_zone)){error.value='invalidClock';return}
 if(sync){
 const q={tab:'records',identity:identity.value||undefined,animal_id:animal.value.trim()||undefined,batch_id:batch.value||undefined,
  device_id:device.value||undefined,zone_id:zone.value||undefined,flock_id:flock.value||undefined,time_basis:basis.value==='received_at'?undefined:basis.value,
  start:range.value?.[0],end:range.value?.[1]}
 if(!await router.replace({query:q}))return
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
async function historyFor(animal_id:string){
 closeDetail()
 if(await router.push({query:{tab:'records',animal_id}}))restore()
}
function resetBatches(){
 zone.value=flock.value=device.value=batchSearch.value=''
  void moreBatches(true)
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
 sampleRequest++;sampleRounds.value=[]
  clearPhoto()
  detail.value = undefined
  error.value = ''
}
function show(record: Measurement) {
 sampleRounds.value=[]
 const token=++sampleRequest
 if(!tagged(record))void (async()=>{
  const path=query('/wool-records',{identity:'temporary',related_to:record.record_id})
  const related:Measurement[]=[]
  for await(const page of pages<Measurement>(api,path)){
   if(token!==sampleRequest)return
   related.push(...page)
  }
  if(token===sampleRequest)sampleRounds.value=related.filter(row=>row.record_id===record.record_id||relatedTemporary(record,row)).sort((a,b)=>(a.record.retest_number??0)-(b.record.retest_number??0))
 })().catch(()=>{})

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
onUnmounted(() => { window.clearTimeout(debounce); disposed = true; clearPhoto() })
onMounted(()=>{restore();refresh(true)})
function refresh(first=false){
  if (first || tab.value==='batchList')void moreBatches(true)
  if (!first && tab.value==='recordsList') {
    if (dirty.value || !applied.value)void fetchRecords()
    else void refreshRows()
  }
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
}
</script>

<template>
  <PageActions :busy="blocked||fetching" @refresh="refresh()">
    <template v-if="tab==='recordsList'">
      <span v-if="exporting">{{ t('exporting') }}</span>
      <NButton v-for="fmt in (['csv','pdf'] as const)" :key="fmt" :disabled="blocked||dirty||!rows.length||!!listError" :data-testid="'wool-export-' + fmt" @click="download(fmt)">{{ t(fmt==='csv'?'exportCsv':'exportPdf') }}</NButton>
    </template>
  </PageActions>
  <section class="card">
    <div class="tabs">
      <button v-for="key in ['batchList','recordsList']" :key="key" :aria-pressed="tab === key" :disabled="blocked"
        @click="key === 'recordsList' ? records() : router.push({query:{tab:'batches'}})">{{ t(key) }}</button>
    </div>
    <form class="toolbar" :class="{'batch-filters':tab==='batchList'}" @submit.prevent="tab === 'recordsList' && fetchRecords()">
      <template v-if="tab === 'batchList'">
        <NInput
          v-model:value="batchSearch"
          clearable
          class="wool-search"
          :placeholder="t('batchName')"
          :input-props="inputTestAttrs('wool-batch-search-input', { type: 'search', 'aria-label': t('batchName') })"
          @change="moreBatches(true)"
        />
        <Choice v-model="zone" :items="zones" empty="allZones" :aria-label="t('zones')"/>
        <Choice v-model="device" @change="moreBatches(true)" :items="deviceOptions" empty="allDevices" :aria-label="t('nav_devices')"/>
        <Choice v-model="flock" :items="flocks" empty="allFlocks" :aria-label="t('flocks')"/>
      </template>
      <template v-else>
        <Choice v-model="identity" @change="animal='';fetchRecords()" :items="['tagged','temporary','review'].map(id=>({id,name:t(id)}))" empty="allSources" :aria-label="t('allSources')"/>
        <NInput
          v-if="!identity||identity==='tagged'"
          v-model:value="animal"
          clearable
          class="wool-search"
          :maxlength="64"
          :placeholder="t('tagExact')"
          :input-props="inputTestAttrs('wool-animal-search-input', { type: 'search', 'aria-label': t('tagExact') })"
          @update:value="schedule"
        />
        <Choice v-model="batch" @change="tab==='recordsList' && fetchRecords()" :items="batches.map(b=>({id:b.id,name:b.name+' · #'+b.source_batch_id}))" empty="allBatches" :aria-label="t('batch')"/>
        <TimeRange v-model="range" @update:model-value="fetchRecords()" :zone="ranch.time_zone"/>
        <button type="button" class="text-btn" @click="records()">{{t('reset')}}</button>
        <button type="button" class="text-btn inline-link" :aria-expanded="more" data-testid="wool-more-filters-btn" @click="more=!more"><span>{{ t('moreFilters') }}</span><IconGlyph :name="more ? 'chevronUp' : 'chevronDown'" :size="14" /></button>
        <div v-if="more" class="toolbar mb-0 w-full">
          <Choice v-model="device" @change="fetchRecords()" :items="deviceOptions" empty="allDevices" :aria-label="t('nav_devices')"/>
          <Choice v-model="zone" @change="fetchRecords()" :items="zones" empty="allZones" :aria-label="t('zones')"/>
          <Choice v-model="flock" @change="fetchRecords()" :items="flocks" empty="allFlocks" :aria-label="t('flocks')"/>
          <Choice v-model="basis" @change="fetchRecords()" :items="[{id:'received_at',name:t('receivedAt')},{id:'measured_at',name:t('measuredAt')}]"/>
          <small v-if="basis==='measured_at'">{{t('unknownZone')}}</small>
        </div>
      </template>
    </form>
    <p v-if="contextError" class="alert" role="alert">{{ t(contextError) }}</p>
    <p v-if="error && !detail && !naming" class="alert" role="alert">{{ t(error) }}</p>
    <template v-if="tab === 'batchList'">
      <div class="table-wrap" :aria-busy="loading||fetching">
        <table>
          <thead><tr><th :class="{num:['cv','recordAnimals','meanLabel'].includes(key)}" v-for="key in ['batch','deviceZone','flocks','recordAnimals','meanLabel','receivedAt','actions']" :key="key">{{ t(key) }}</th></tr></thead>
          <tbody><tr v-for="b in filtered" :data-testid="'wool-batch-row-' + b.id" :key="b.id">
            <td><b>{{ b.name }}</b><div class="muted">#{{ b.source_batch_id }}</div></td>
            <td>{{ deviceName(b.device_id) }}<div class="muted">{{ b.zone_id ? byId(zones,b.zone_id) : t('unlinked') }}</div></td><td>{{ b.flock_id ? byId(flocks,b.flock_id) : t('unlinked') }}</td>
            <td class="num">{{ b.record_count }} / {{ b.animal_count }} / {{ b.temporary_count }}</td><td class="num">{{b.mean_um?.toFixed(2)??'—'}}</td><td>{{date(b.latest_received_at)}}</td>
            <td><button class="text-btn" :disabled="blocked" :data-testid="'wool-records-' + b.id" @click="records(b.id)">{{ t('viewRecords') }}</button>
              <RowActions :test-id="'wool-actions-' + b.id" v-if="canImport && !b.device_unbound && devices.some(d=>d.id===b.device_id)" :items="['rename']" :disabled="blocked" @select="naming=b;name=b.name;error=''"/>
            </td>
          </tr></tbody>
        </table>
      </div>
      <div class="cluster pager"><small>{{t('loadedBatches',{n:batches.length})}}</small>
        <NButton v-if="cursor" size="small" :disabled="fetching" data-testid="wool-load-more-btn" @click="moreBatches()">{{t('loadMore')}}</NButton>
      </div>
      <EmptyState v-if="!filtered.length && !error" :busy="initial || fetching"
        :filtered="!!(batchSearch || zone || device || flock)" @clear="resetBatches"/>
    </template>
    <template v-else>
      <div v-if="dirty" class="cluster hint mb-4 record-summary pending">
        <span>{{t('pendingFilter')}}</span>
        <NButton size="small" :disabled="blocked" @click="fetchRecords()">{{t('filter')}}</NButton>
      </div>
      <div v-if="!listError && !loading" class="cluster hint mb-4 record-summary">
        <span>{{t('matchedTests')}} <b>{{total}}</b></span>
        <span>{{t('records')}} <b>{{rows.length}}</b></span>
        <span>{{t('tagCount')}} <b>{{counts(rows)[1]}}</b></span><span>{{t('tempCount')}} <b>{{counts(rows)[2]}}</b></span>
        <template v-if="summary">
          <span>{{t('mean')}} <b>{{summary.mean}} μm</b></span>
          <span>{{t('avgCv')}} <b>{{summary.cv}}%</b></span>
          <span>{{t('meanRange')}} <b>{{summary.range}} μm</b></span>
        </template>
      </div>
      <p v-if="listError" class="alert" role="alert">{{ t(listError) }}</p>
      <div class="table-wrap" :aria-busy="loading||fetching">
        <table>
          <thead><tr><th :class="{num:['cv','recordAnimals','meanLabel'].includes(key)}" v-for="key in ['woolId','batch','measuredAt','receivedAt','meanLabel','cv','actions']" :key="key">{{ t(key) }}</th></tr></thead>
          <tbody><tr v-for="row in rows" :data-testid="'wool-row-' + row.record_id" :key="row.record_id" :data-record-id="row.record_id">
            <td class="mono">{{ row.record.animal_id }}<div class="muted">{{t(sourceKey(row))}}</div></td><td>{{ row.batch_name||batchName(row.batch_id) }}<div class="muted">{{ attribution(row) }}</div></td>
            <td>{{ date(row.record.measured_at) }}</td><td>{{ date(row.received_at) }}</td>
            <td class="num">{{ row.record.stats.mean.toFixed(2) }}</td><td class="num">{{ row.record.stats.cv.toFixed(2) }}%</td>
            <td><button class="text-btn" :disabled="blocked" :data-testid="'wool-detail-' + row.record_id" @click="show(row)">{{ t('detail') }}</button></td>
          </tr></tbody>
        </table>
      </div>
      <EmptyState v-if="!rows.length && !listError && !error" :busy="loading"
        :filtered="!!(identity || animal || batch || device || flock || zone || range)" @clear="records()"/>
      <TablePager :page="page" :next="next" :busy="blocked" @forward="forward" @back="back" />
    </template>
  </section>
  <PanelDialog v-if="naming" submit-test-id="wool-rename-submit-btn" :title="t('rename')" :error="error" :busy="busy" action="save" :disabled="!name.trim()"
    @cancel="naming=undefined; error=''" @submit="rename">
    <NForm label-placement="top" :show-feedback="false" @submit.prevent="rename">
      <NFormItem :label="t('batchName')" required>
        <NInput
          v-model:value="name"
          clearable
          :maxlength="120"
          :input-props="inputTestAttrs('wool-batch-name-input', { required: true, 'aria-label': t('batchName') })"
        />
      </NFormItem>
    </NForm>
  </PanelDialog>
  <PanelDialog v-if="detail" :title="t('detail')+' · '+ detail.record.animal_id" :busy="busy" :error="error" drawer @cancel="closeDetail">
    <div class="split"><span>{{ t('testLinks') }} · {{ attribution(detail) }}</span>
      <span v-if="tagged(detail) && detail.current_flock_id !== undefined">{{ t('currentFlock') }} · {{ detail.current_flock_id ? byId(flocks,detail.current_flock_id) : t('unassigned') }}</span>
    </div>
    <div class="split"><b>{{ detail.batch_name||batchName(detail.batch_id) }} · {{ deviceName(detail.device_id) }}</b><small>{{ t('boardTime') }} {{ detail.record.time }}</small></div>
    <p class="muted mono">{{ t('woolRecordId') }} · {{ detail.record_id }}</p>
    <p>{{t(sourceKey(detail))}}</p>
    <section v-if="!tagged(detail)&&sampleRounds.length>1" class="mt-4">
      <h2>{{t('sampleRounds')}} · {{sampleRounds.length}}</h2>
      <button v-for="round in sampleRounds" :key="round.record_id" class="text-btn mr-4" type="button" @click="show(round)">
        {{t('sampleRound',{n:(round.record.retest_number??0)+1})}} · {{round.record.animal_id}} · #{{round.record_id.slice(0,8)}} · {{round.record.time}} · {{round.record.stats.mean}} μm
      </button>
    </section>
    <router-link v-if="tagged(detail)" class="inline-link" :to="{path:'/ranch/livestock',query:{tab:'sheep',animal_id:detail.record.animal_id}}"><span>{{ t('sheep') }} · {{ detail.record.animal_id }}</span><IconGlyph name="arrowUpRight" :size="13" /></router-link>
    <button v-if="tagged(detail)" class="text-btn inline-link ml-4" type="button" :disabled="busy" data-testid="wool-history-btn" @click="historyFor(detail.record.animal_id)"><span>{{ t('tagHistory') }}</span><IconGlyph name="arrowRight" :size="14" /></button>
    <Statistics :detail="detail"/>
    <WoolHistogram :detail="detail" />
    <section v-if="canImport" data-testid="wool-private-photos">
      <h2>{{ t('photo') }}</h2>
      <p v-if="!detail.photos.length" class="muted">{{ t('noPhoto') }}</p>
      <div v-else class="cluster mt-3">
        <NButton v-for="p in detail.photos" :key="p.photo_index+p.variant" size="small" :type="photo===p ? 'primary' : 'default'" :disabled="busy" :aria-pressed="photo===p" :data-testid="'wool-photo-' + p.variant + '-' + p.photo_index" @click="preview(p)">
          {{ t(p.variant) }} {{ p.photo_index + 1 }}
        </NButton>
        <button v-if="photo && photoData" type="button" class="text-btn" data-testid="wool-download-btn" @click="saveFile(photoData, detail.record_id+'-'+photo.photo_index+'-'+photo.variant+(photo.content_type==='image/png'?'.png':'.jpg'))">{{ t('download') }}</button>
      </div>
      <p v-if="previewError" role="alert" class="alert">{{ t(previewError) }}</p>
      <PhotoViewer v-else-if="photoURL&&photoData" :url="photoURL" :bytes="photoData.size" @error="previewError='mediaError'"/>
      <p v-else-if="photo" class="muted">{{ t('loading') }}</p>
    </section>
    <template #footer>
      <NCheckbox v-if="canImport&&detail.photos.length" v-model:checked="include">{{ t('includePreview') }}</NCheckbox>
      <NButton :disabled="busy" @click="closeDetail">{{ t('close') }}</NButton>
      <NButton type="primary" :disabled="busy || (!!photo && !photoData && !previewError)" data-testid="wool-detail-pdf-btn" @click="download('pdf',detail)">{{ t('exportPdf') }}</NButton>
    </template>
  </PanelDialog>
</template>

<style scoped>
.wool-search { width: min(220px, 100%); }
@media (min-width: 768px) {
  .batch-filters > :is(.wool-search, .n-select) { flex: 1 1 140px; min-width: 0; max-width: 175px }
}
</style>
