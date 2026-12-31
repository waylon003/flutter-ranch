<script setup lang="ts">
import PageActions from '../PageActions.vue'
import RowActions from '../RowActions.vue'
import Choice from "../Choice.vue"
import { NButton, NForm, NFormItem, NInput, useMessage } from 'naive-ui'
import { useRoute } from 'vue-router'
import EmptyState from '../EmptyState.vue'
import { inputTestAttrs } from '../components/ui'
import { h,computed, onMounted, onUnmounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import PanelDialog from './PanelDialog.vue'
import IconGlyph from './IconGlyph.vue'
import ZoneBadge from './ZoneBadge.vue'
import { useRanch, useAction, byId, type Device, type Zone } from './workspace'
import { zoneColorMap } from './zoneColors'

const { t } = useI18n()
const { api, maintain } = useRanch()
const { busy, error, run } = useAction()
const devices = ref<Device[]>([]), zones = ref<Zone[]>([])
const zoneColors = computed(() => zoneColorMap(zones.value))
const products = ['wool_analyzer', 'ai_camera', 'rfid_printer'] as const
const q = ref(''), type = ref(''), status = ref(''), zone = ref('')
const route=useRoute(),toast=useMessage(),highlight=ref('')
watch(()=>route.query.zone_id,id=>{zone.value=String(id??'')},{immediate:true})
let duplicateNotice:ReturnType<typeof toast.info> | undefined
onUnmounted(()=>duplicateNotice?.destroy())
function clear(){q.value=type.value=zone.value=status.value=''}
const confirmation=ref<Device>()
function toggle(d:Device){
 void run(async()=>{
 const updated=await api<Device>('/devices/'+d.id,'PATCH',{status:d.status==='active'?'inactive':'active'})
 Object.assign(d,updated);confirmation.value=undefined;toast.success(t('saved'))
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
const manualType=ref(false)
function inferProduct(){
  if (manualType.value || form.value.id) return
  const prefix=form.value.device_sn.trim().toUpperCase().match(/^([A-Z]+)-/)?.[1]
  if(!prefix)return
  if(['WA','WOOL'].includes(prefix))form.value.product_type='wool_analyzer'
  if(['SC','CAM'].includes(prefix))form.value.product_type='ai_camera'
  if(['EP','RFID','PR'].includes(prefix))form.value.product_type='rfid_printer'
}
function open(action: string, device?: Device) {
  error.value = ''
  manualType.value=false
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
const refresh=() => read(async () => {
  ;[devices.value, zones.value] = await Promise.all([api<Device[]>('/devices'), api<Zone[]>('/zones')])
})
onMounted(async()=>{await refresh();if(maintain&&route.query.add)open('addDevice')})
</script>

<template>
  <PageActions :busy="initial || busy" @refresh="refresh">
    <NButton v-if="maintain" type="primary" :disabled="busy" data-testid="device-add-btn" @click="open('addDevice')">
      <template #icon><IconGlyph name="plus" /></template>
      {{ t('addDevice') }}
    </NButton>
  </PageActions>
  <section class="card">
    <div class="toolbar">
      <NInput
        v-model:value="q"
        clearable
        class="device-search"
        :placeholder="t('findDevice')"
        :input-props="inputTestAttrs('device-search-input', { type: 'search', 'aria-label': t('findDevice') })"
      />
      <Choice data-testid="device-filter-type" v-model="type" :items="products" empty="allTypes" :aria-label="t('product')" />
      <Choice data-testid="device-filter-zone" v-model="zone" :items="[{id:'__unassigned__',name:t('unassigned')},...zones]" empty="allZones" :aria-label="t('zones')" />
      <Choice data-testid="device-filter-status" v-model="status" :items="['active','inactive']" empty="allStatus" :aria-label="t('status')" />

    </div>
    <p v-if="(error||readError) && !modal" class="alert" role="alert">{{ t(error||readError) }}</p>

    <div class="table-wrap" :aria-busy="initial">
      <table>
        <thead><tr><th>{{ t('deviceName') }}</th><th>{{ t('sn') }}</th><th>{{ t('product') }}</th><th>{{ t('paddockLabel') }}</th><th>{{ t('status') }}</th><th>{{ t('actions') }}</th></tr></thead>
        <tbody><tr v-for="d in filtered" :data-testid="'device-row-' + d.id" :class="{highlight:d.id===highlight}" :key="d.id">
          <td><b>{{ d.name }}</b></td>
          <td class="mono">{{ d.device_sn }}</td>
          <td><IconGlyph :name="d.product_type" :size="16" /> {{ t(d.product_type) }}</td>
          <td><ZoneBadge :zone-id="d.zone_id" :label="byId(zones, d.zone_id)" :color="d.zone_id ? zoneColors[d.zone_id] : undefined" /></td>
          <td><span class="badge" :class="d.status">{{ t(d.status) }}</span></td>
          <td>
            <router-link v-if="d.product_type!=='rfid_printer'" class="text-btn" :to="{path:d.product_type==='ai_camera'?'/ranch/camera':'/ranch/wool',query:{device_id:d.id}}">{{t(d.product_type==='ai_camera'?'sessions':'records')}}</router-link>
            <RowActions v-if="maintain" :test-id="'device-actions-' + d.id" :disabled="busy" :items="['edit',d.status==='active'?'inactive':'active','remove']" :danger="['inactive','remove']"
              @select="key=>key==='edit'||key==='remove'?open(key==='edit'?'editDevice':'deleteDevice',d):confirmation=d"/>
          </td>
        </tr></tbody>
      </table>
    </div>
    <EmptyState v-if="!filtered.length" icon="devices" :busy="initial" :filtered="!!(q || type || status || zone)" @clear="clear">
      <NButton v-if="maintain" size="small" type="primary" @click="open('addDevice')">{{ t('addDevice') }}</NButton>
    </EmptyState>
  </section>
  <PanelDialog v-if="confirmation" :title="t(confirmation.status==='active'?'inactive':'active')" :error="error" :busy="busy"
    :danger="confirmation.status==='active'" :action="confirmation.status==='active'?'inactive':'active'" @submit="toggle(confirmation)" @cancel="confirmation=undefined;error=''">
    {{t('confirmAction',{name:confirmation.name})}}
  </PanelDialog>
  <PanelDialog v-if="modal" submit-test-id="device-submit-btn" :title="t(modal)" :busy="busy" :error="error" :danger="modal === 'deleteDevice'"
    :action="modal === 'deleteDevice' ? 'remove' : 'save'" :disabled="!form.name.trim() || !form.device_sn || (!form.id && badSN)"
    @cancel="open('')" @submit="submit">
    <template v-if="modal === 'deleteDevice'">
      <b>{{ form.name }} · {{ form.device_sn }}</b><p>{{ t('emptyDevicesOnly') }}</p>
    </template>
    <NForm v-else label-placement="top" :show-feedback="false" class="m-form-grid" @submit.prevent="submit">
      <div v-if="form.id" class="span-all">
        <IconGlyph :name="form.product_type" /> {{ t(form.product_type) }}
        <ZoneBadge :zone-id="form.zone_id" :label="byId(zones, form.zone_id)" :color="form.zone_id ? zoneColors[form.zone_id] : undefined" />
      </div>
      <NFormItem :label="t('sn')" class="span-all" required>
        <NInput
          v-model:value="form.device_sn"
          clearable
          :maxlength="128"
          :disabled="!!form.id"
          :input-props="inputTestAttrs('device-sn-input', { required: true, 'aria-label': t('sn') })"
          @update:value="inferProduct"
        />
      </NFormItem>
      <small v-if="badSN && !form.id" class="error span-all">{{ t('invalidSN') }}</small>
      <NFormItem :label="t('product')">
        <Choice v-model="form.product_type" :items="products" :disabled="!!form.id" data-testid="device-product-select" @change="manualType = true" />
      </NFormItem>
      <NFormItem :label="t('deviceName')" required>
        <NInput
          v-model:value="form.name"
          clearable
          :maxlength="100"
          :input-props="inputTestAttrs('device-name-input', { required: true, 'aria-label': t('deviceName') })"
        />
      </NFormItem>
      <NFormItem :label="t('paddockLabel')">
        <Choice v-model="form.zone_id" :items="zones" empty="unassigned" nullable data-testid="device-zone-select" />
      </NFormItem>
      <NFormItem v-if="form.id" :label="t('status')">
        <Choice v-model="form.status" :items="['active', 'inactive']" data-testid="device-status-select" />
      </NFormItem>
    </NForm>
  </PanelDialog>
</template>
<style scoped>
.device-search { width: min(240px, 100%); }
</style>
