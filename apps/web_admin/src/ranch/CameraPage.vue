<script setup lang="ts">
import PageActions from '../PageActions.vue'
import Choice from '../Choice.vue'
import {useRoute,useRouter} from 'vue-router'
import { nextTick, watch, computed, onMounted, onUnmounted, ref } from 'vue'
import { NButton, NForm, NFormItem } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { useRanch, useAction, usePage, type Device, type Flock } from './workspace'
import { saveVideo, type SignedDownload } from './media'
import PanelDialog from './PanelDialog.vue'
import TablePager from './TablePager.vue'
import IconGlyph from './IconGlyph.vue'

interface CameraRef { device_id: string; device_name: string }
interface Video { id: string; duration_ms: number; count_total: number; byte_size: number; source_video_id: number | string }
interface Session { id: string; session_id: number | string; started_at_ms: number; ended_at_ms: number; total: number | null; videos: Video[] }
const { t } = useI18n()
const { api, date, canImport, canOperateAssets, ranch } = useRanch()
const { busy, error, run } = useAction()
const {busy:initial,error:deviceError,run:readDevices}=useAction()
const { rows, page, next, busy: loading, error: pageError, load, back, forward, refresh:refreshRows } = usePage<Session>(api)
const devices = ref<{ id:string; name:string }[]>([])
const route=useRoute(),router=useRouter()
const device = ref('')
const table=ref<HTMLTableElement>()
const selected = ref<Session>()
const current = ref<Video>()
const url = ref('')
const mediaError = ref(false)
const flocks=ref<Flock[]>([]),countingSession=ref<Session>(),countingFlock=ref<string|null>(null),countingError=ref(''),countingBusy=ref(false)
const controller = new AbortController()
const counted = computed(() => rows.value.filter(s => s.total !== null))
const total = computed(() => counted.value.reduce((sum,s) => sum + s.total!, 0))
const path = (id: string) => '/devices/' + id + '/camera-sessions'
function openCount(s:Session){countingSession.value=s;countingFlock.value=flocks.value.find(f=>f.status==='active')?.id??null;countingError.value=''}
async function confirmCount(){
 if(!countingSession.value||!countingFlock.value)return
 countingBusy.value=true;countingError.value=''
 try{
  await api('/flocks/'+countingFlock.value+'/movements','POST',{event_type:'COUNT_ADJUST',event_date:new Date().toISOString().slice(0,10),source_ref_type:'CAMERA_SESSION',source_ref_id:device.value,source_ref_key:countingSession.value.id,client_uuid:crypto.randomUUID(),notes:t('cameraCountConfirm')})
  countingSession.value=undefined
  await refresh()
 }catch(e){countingError.value=e instanceof Error && 'status' in e && (e as {status:number}).status===409?'cameraDuplicate':(e instanceof Error&&'code' in e?String((e as {code:string}).code):'loadError')}
 finally{countingBusy.value=false}
}
function duration(ms: number) {
  return [Math.floor(ms / 3600000), Math.floor(ms / 60000) % 60, Math.floor(ms / 1000) % 60]
    .map(v => String(v).padStart(2,'0')).join(':')
}
async function choose(id: string) {
  mediaError.value = false
  await load(path(id))
  if (!pageError.value && !loading.value) device.value = id
}
async function restore(){
 const d=devices.value.find(d=>d.id===route.query.device_id)??devices.value[0]
 if(!d)return
 await choose(d.id)
 // 深链定位场次。仅在用户主动选择播放或下载时请求私有视频。
 if(route.query.session_id && !pageError.value){
  await nextTick()
  table.value?.querySelector('tr.highlight')?.scrollIntoView({block:'center'})
 }
}
watch(()=>route.query,restore)
function close() {
  url.value = ''
  selected.value = current.value = undefined
  mediaError.value = false
}
function sign(s: Session, video: Video) {
  return api<SignedDownload>(path(device.value) + '/' + s.id + '/videos/' + video.id + '/download')
}
function play(s: Session, video: Video) {
  void run(async () => {
    selected.value = s
    current.value = video
    url.value = ''
    mediaError.value = false
    url.value = (await sign(s, video)).download_url
  })
}
function download(s: Session, v: Video) {
  void run(async () => {
    mediaError.value = false
    try {
      await saveVideo('Moxton-' + s.session_id + '-' + v.source_video_id + '.mp4', v.byte_size, () => sign(s,v), controller.signal)
    } catch (e) {
      if (!(e instanceof DOMException && e.name === 'AbortError')) mediaError.value = true
    }
  })
}
onUnmounted(() => { controller.abort(); close() })
const refresh=()=>readDevices(async () => {
  const [all, dash, allFlocks] = await Promise.all([api<Device[]>('/devices'), api<{recent_camera_sessions: CameraRef[]; camera_archives?: CameraRef[]}>('/dashboard'),api<Flock[]>('/flocks')])
  flocks.value=allFlocks
  devices.value = all.filter(d => d.product_type === 'ai_camera').map(d => ({id:d.id,name:d.name+' · '+d.device_sn}))
  for (const s of dash.camera_archives ?? dash.recent_camera_sessions) {
    if (!devices.value.some(d => d.id === s.device_id)) devices.value.push({id:s.device_id, name:s.device_name+' · '+t('historical')})
  }
  if (device.value && devices.value.some(d=>d.id===device.value)) await refreshRows()
  else if (devices.value.length) await restore()
  else {device.value='';rows.value=[];next.value=null}
})
onMounted(refresh)
</script>

<template>
  <PageActions :busy="initial||busy" @refresh="refresh"></PageActions>
  <section class="card">
    <div class="toolbar">
      <Choice v-if="devices.length" :model-value="device" :items="devices" :aria-label="t('selectCamera')" :disabled="busy||loading" @change="id=>router.push({query:{device_id:id}})"/>
      <small class="push">{{ t('timeZone') }} · {{ ranch.time_zone }}</small>
    </div>
    <p v-if="(error || deviceError || pageError || mediaError) && !selected" role="alert" class="alert">{{ t(error || deviceError || pageError || 'mediaError') }}</p>
    <p v-if="!canImport" class="hint">{{ t('mediaRestricted') }}</p>
    <b v-if="rows.length" class="badge selected">{{t('summaryPage')}}</b>
    <div v-if="rows.length" class="cluster summary">
      <div>{{ t('cameraCount') }}<strong>{{ rows.length }}</strong></div>
      <div>{{ t('pageTotal') }}<strong>{{ counted.length ? total : '—' }}</strong></div>
      <div v-if="rows.length>counted.length">{{ t('missingCount') }}<strong>{{ rows.length - counted.length }}</strong></div>
    </div>
    <div class="table-wrap" :aria-busy="loading">
      <table ref="table">
        <thead><tr><th :class="{num:['duration','total'].includes(k)}" v-for="k in ['session','start','end','duration','total','videos']" :key="k">{{ t(k) }}</th></tr></thead>
        <tbody><tr v-for="s in rows" :class="{highlight:s.id===route.query.session_id}" :key="s.id">
          <td class="mono">#{{ s.session_id }}</td><td>{{ date(s.started_at_ms) }}</td><td>{{ date(s.ended_at_ms) }}</td>
          <td class="num">{{ s.started_at_ms ? duration(s.ended_at_ms - s.started_at_ms) : '—' }}</td>
          <td class="num"><b>{{ s.total ?? t('unknown') }}</b></td>
          <td>
            <button v-if="canOperateAssets && s.total !== null && !deviceError" class="text-btn" :data-testid="'camera-confirm-count-' + s.session_id" :disabled="busy||loading" @click="openCount(s)">{{t('confirmCount')}}</button>
            <small v-if="!s.videos.length">{{ t('noVideos') }}</small>
            <div v-for="(v,i) in s.videos" :key="v.id" class="cluster">
              <small>{{ t('video',{n:i+1}) }} · {{ duration(v.duration_ms) }} · {{ (v.byte_size / 1048576).toFixed(2) }} MB</small>
              <template v-if="canImport">
                <button class="text-btn" :disabled="busy || loading" @click="play(s,v)">{{ t('play') }}</button>
                <button class="text-btn" :disabled="busy || loading" @click="download(s,v)">{{ t('download') }}</button>
              </template>
            </div>
          </td>
        </tr></tbody>
      </table>
    </div>
    <p v-if="!rows.length" class="empty">{{ t(busy || loading || initial ? 'loading' : devices.length ? 'noCamera' : 'noCameras') }}</p>
    <router-link v-if="!devices.length&&!initial&&!deviceError" to="/ranch/devices" class="inline-link"><span>{{ t('nav_devices') }}</span><IconGlyph name="arrowRight" :size="14" /></router-link>
    <TablePager :page="page" :next="next" :busy="busy || loading" @forward="forward" @back="back" />
  </section>
  <PanelDialog v-if="selected && current" :title="t('session')+' #'+selected.session_id" :busy="busy"
    :error="mediaError ? 'mediaError' : error" wide @cancel="close">
    <video v-if="url" class="recording" :src="url" controls autoplay muted playsinline crossorigin="anonymous" @error="mediaError=true"></video>
    <p v-else-if="busy">{{ t('loading') }}</p>
    <small>{{t('mutedVideo')}}</small>
    <div class="cluster">
      <NButton v-for="(v,i) in selected.videos" :key="v.id" size="small" :type="v.id===current.id ? 'primary' : 'default'" :disabled="busy" :aria-pressed="v.id===current.id" @click="play(selected,v)">{{t('video',{n:i+1})}}</NButton>
    </div>
    <div class="split mt-4">
      <span>{{ date(selected.started_at_ms) }} · {{t('clipCount')}} {{current.count_total}} / {{t('sessionCount')}} {{selected.total??t('unknown')}}</span>
      <NButton v-if="mediaError || error" size="small" :disabled="busy" @click="play(selected,current)">{{ t('retry') }}</NButton>
      <NButton size="small" :disabled="busy" @click="download(selected,current)">{{ t('download') }}</NButton>
    </div>
  </PanelDialog>
  <PanelDialog v-else-if="countingSession" :title="t('confirmCount')" :busy="countingBusy" :error="countingError" action="confirmCount" submit-test-id="camera-confirm-count-submit-btn" :disabled="!countingFlock" @submit="confirmCount" @cancel="countingSession=undefined;countingError=''">
    <p>{{t('cameraCountExplain',{count:countingSession.total})}}</p>
    <NForm label-placement="top" :show-feedback="false">
      <NFormItem :label="t('flocks')" required>
        <Choice v-model="countingFlock" :items="flocks.filter(f=>f.status==='active').map(f=>({...f,name:f.name+' · '+f.number}))" nullable empty="selectFlock" data-testid="camera-confirm-flock-select"/>
      </NFormItem>
    </NForm>
  </PanelDialog>
</template>
