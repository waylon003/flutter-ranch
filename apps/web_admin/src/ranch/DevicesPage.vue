<script setup lang="ts">
import Choice from "../Choice.vue"
import {NPopconfirm,useMessage} from 'naive-ui'
import {useRoute} from 'vue-router'
import EmptyState from '../EmptyState.vue'
import { h,computed, onMounted, onUnmounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import PanelDialog from './PanelDialog.vue'
import IconGlyph from './IconGlyph.vue'
import { useRanch, useAction, byId, type Device, type Zone } from './workspace'

const { t } = useI18n()
const { api, maintain } = useRanch()
const { busy, error, run } = useAction()
const devices = ref<Device[]>([]), zones = ref<Zone[]>([])
const products = ['wool_analyzer', 'ai_camera', 'rfid_printer'] as const
const q = ref(''), type = ref(''), status = ref(''), zone = ref('')
const route=useRoute(),toast=useMessage(),highlight=ref('')
watch(()=>route.query.zone_id,id=>{zone.value=String(id??'')},{immediate:true})
let duplicateNotice:ReturnType<typeof toast.info> | undefined
onUnmounted(()=>duplicateNotice?.destroy())
function clear(){q.value=type.value=zone.value=status.value=''}
function toggle(d:Device){
 void run(async()=>{
 const updated=await api<Device>('/devices/'+d.id,'PATCH',{status:d.status==='active'?'inactive':'active'})
 Object.assign(d,updated);toast.success(t('saved'))
 })
}
const filtered = computed(() => devices.value.filter(d => (!type.value || d.product_type === type.value)
  && (!status.value || d.status === status.value) && (!zone.value || (d.zone_id??'__unassigned__') === zone.value)
  && [d.name, d.device_sn].some(text => text.toLowerCase().includes(q.value.trim().toLowerCase()))))
const modal = ref('')
const original = ref<Device>()
const blank = (): Device => ({ id: '', name: '', zone_id: null, device_sn: '', product_type: 'wool_analyzer', status: 'active' })
const form = ref(blank())
const badSN = computed(() => /[\s\p{Cc}]/u.test(form.value.device_sn))
function open(action: string, device?: Device) {
  error.value = ''
  modal.value = action
  original.value = device
  form.value = device ? { ...device } : blank()
}
function submit() {
  void run(async () => {
    const d = form.value
    if (modal.value === 'deleteDevice') {
      await api('/devices/' + d.id, 'DELETE')
      devices.value = devices.value.filter(row => row.id !== d.id)
    } else {
      const payload = { name: d.name.trim(), zone_id: d.zone_id, status: d.status }
      const changes = Object.fromEntries(Object.entries(payload).filter(([key, value]) => original.value?.[key as keyof Device] !== value))
      if (d.id && !Object.keys(changes).length) { modal.value = ''; return }
      const saved = d.id ? await api<Device>('/devices/' + d.id, 'PATCH', changes)
        : await api<Device>('/devices', 'POST', { name: payload.name, zone_id: d.zone_id, device_sn: d.device_sn, product_type: d.product_type })
      const existing=!d.id&&devices.value.some(row=>row.id===saved.id)
      devices.value = [saved, ...devices.value.filter(row => row.id !== saved.id)]
      if(!d.id&&!filtered.value.some(row=>row.id===saved.id))clear()
      highlight.value=saved.id
      if(existing)duplicateNotice=toast.info(()=>h('span',[t('existingDevice'),h('button',{class:'text-btn',onClick:()=>open('editDevice',saved)},t('immediateEdit'))]),{duration:6000})
      else toast.success(t('saved'))
    }
    modal.value = ''
  })
}
const {run:read,busy:initial,error:readError}=useAction()
onMounted(() => read(async () => {
  ;[devices.value, zones.value] = await Promise.all([api<Device[]>('/devices'), api<Zone[]>('/zones')]);if(maintain&&route.query.add)open('addDevice')
}))
</script>

<template>
  <section class="card">
    <div class="toolbar">
      <input v-model="q" class="field" type="search" :placeholder="t('findDevice')" :aria-label="t('findDevice')">
      <Choice v-model="type" :items="products" empty="allTypes" :aria-label="t('product')" />
      <Choice v-model="zone" :items="[{id:'__unassigned__',name:t('unassigned')},...zones]" empty="allZones" :aria-label="t('zones')" />
      <Choice v-model="status" :items="['active','inactive']" empty="allStatus" :aria-label="t('status')" />
      <button v-if="maintain" class="btn primary push" :disabled="busy" @click="open('addDevice')"><IconGlyph name="plus" />{{ t('addDevice') }}</button>
    </div>
    <p v-if="(error||readError) && !modal" class="alert" role="alert">{{ t(error||readError) }}</p>
    
    <div class="table-wrap" :aria-busy="initial">
      <table>
        <thead><tr><th>{{ t('deviceName') }}</th><th>{{ t('sn') }}</th><th>{{ t('product') }}</th><th>{{ t('zones') }}</th><th>{{ t('status') }}</th><th>{{ t('actions') }}</th></tr></thead>
        <tbody><tr v-for="d in filtered" :class="{highlight:d.id===highlight}" :key="d.id">
          <td><b>{{ d.name }}</b></td><td class="mono">{{ d.device_sn }}</td><td>{{ t(d.product_type) }}</td><td>{{ byId(zones,d.zone_id) }}</td>
          <td><span class="badge" :class="d.status">{{ t(d.status) }}</span></td>
          <td>
            <router-link v-if="d.product_type!=='rfid_printer'" class="text-btn" :to="{path:d.product_type==='ai_camera'?'/ranch/camera':'/ranch/wool',query:{device_id:d.id}}">{{t(d.product_type==='ai_camera'?'sessions':'records')}}</router-link>
            <template v-if="maintain">
            <NPopconfirm @positive-click="toggle(d)"><template #trigger><button class="text-btn" :disabled="busy">{{t(d.status==='active'?'inactive':'active')}}</button></template>{{t('confirmAction',{name:d.name})}} · {{t(d.status==='active'?'inactive':'active')}}</NPopconfirm>
            <button class="text-btn" @click="open('editDevice', d)">{{ t('edit') }}</button>
            <button class="text-btn danger" @click="open('deleteDevice', d)">{{ t('remove') }}</button></template>
          </td>
        </tr></tbody>
      </table>
    </div>
    <EmptyState v-if="!filtered.length" icon="devices" :busy="initial" :filtered="!!(q||type||status||zone)" @clear="clear"><button v-if="maintain" class="btn" @click="open('addDevice')">{{t('addDevice')}}</button></EmptyState>
  </section>
  <PanelDialog v-if="modal" :title="t(modal)" :busy="busy" :error="error" :danger="modal === 'deleteDevice'"
    :action="modal === 'deleteDevice' ? 'remove' : 'save'" :disabled="!form.name.trim() || !form.device_sn || (!form.id && badSN)"
    @cancel="open('')" @submit="submit">
    <template v-if="modal === 'deleteDevice'">
      <b>{{ form.name }} · {{ form.device_sn }}</b><p>{{ t('emptyDevicesOnly') }}</p>
    </template>
    <div v-else class="fields">
      <label class="span-all">{{ t('sn') }}<input v-model="form.device_sn" maxlength="128" :disabled="!!form.id" required></label>
      <small v-if="badSN && !form.id" class="error span-all">{{ t('invalidSN') }}</small>
      <label>{{ t('product') }}<Choice v-model="form.product_type" :items="products" :disabled="!!form.id"/></label>
      <label>{{ t('deviceName') }}<input v-model="form.name" maxlength="100" required></label>
      <label>{{ t('zones') }}<Choice v-model="form.zone_id" :items="zones" empty="unassigned" nullable/></label>
      <label v-if="form.id">{{ t('status') }}<Choice v-model="form.status" :items="['active','inactive']" /></label>
    </div>
  </PanelDialog>
</template>
