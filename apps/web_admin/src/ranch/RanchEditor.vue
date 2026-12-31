<script setup lang="ts">
import Choice from '../Choice.vue'
import { NButton, NForm, NFormItem, NInput, NInputNumber, useMessage } from 'naive-ui'
import { computed, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { inputTestAttrs } from '../components/ui'
import { useSession } from '../session'
import { useAction, type Ranch, type Membership } from './workspace'
import { useDirty } from '../guard'
import BoundaryMap from './BoundaryMap.vue'
import type { Point, Zone } from './workspace'
import PanelDialog from './PanelDialog.vue'

const { t, locale } = useI18n()
const props = defineProps<{ ranch?: Ranch; zones?: Zone[]; readonly?: boolean }>()
const emit = defineEmits<{ cancel: []; saved: [id?: string] }>()
const { busy, error, run } = useAction()
const session = useSession()
const states: Record<string, string> = { NSW: 'Sydney', VIC: 'Melbourne', QLD: 'Brisbane', SA: 'Adelaide',
  WA: 'Perth', TAS: 'Hobart', ACT: 'Sydney', NT: 'Darwin' }
const toast=useMessage()
const timezones=[...new Set([...Object.values(states),'Broken_Hill','Lord_Howe','Eucla','Lindeman'].map(n=>'Australia/'+n))]
const ranch = props.ranch
const form = reactive({
  name: ranch?.name ?? '', locality: ranch?.locality ?? '', address: ranch?.address ?? '',
  state_code: ranch ? ranch.state_code ?? '' : 'NSW', time_zone: ranch?.time_zone ?? 'Australia/Sydney',
})
const lat = ref(String(ranch?.latitude ?? ''))
const lng = ref(String(ranch?.longitude ?? ''))
const map = ref<InstanceType<typeof BoundaryMap>>()
const pin = computed<Point | undefined>(() => {
  if (lat.value === '' || lng.value === '' || Math.abs(+lat.value)>90 || Math.abs(+lng.value)>180) return
  return [+lng.value,+lat.value]
})
const home: Point = pin.value ?? [133.7751,-25.2744]
function movePin([x,y]:Point){
  lng.value=String(+x.toFixed(8))
  lat.value=String(+y.toFixed(8))
}
function centre(){
  if (pin.value) map.value?.navigate(pin.value,15)
}
const snapshot=()=>JSON.stringify([form,lat.value,lng.value])
const initial=ref(snapshot())
const dirty=computed(()=>snapshot()!==initial.value)
if (ranch) useDirty(()=>dirty.value)
watch(()=>props.zones,()=>map.value?.fit(),{flush:'post'})
const suggest=ref(false)
const localities=ref<{label:string;value:string;postcode:string}[]>([])
interface AddressSuggestion {
  place_id: string
  description: string
  main_text?: string
  secondary_text?: string
}
interface AddressDetails {
  formatted_address?: string
  address_line1?: string
  locality?: string
  state_code?: string
  time_zone?: string
  latitude?: number
  longitude?: number
}
const addressSuggest = ref(false)
const addressItems = ref<AddressSuggestion[]>([])
const addressLoading = ref(false)
let skipNextAddressQuery = false
let placesSessionToken = newSessionToken()
function newSessionToken() {
  return typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function'
    ? crypto.randomUUID()
    : `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 12)}`
}
watch(()=>[form.state_code,form.locality],([state,q],_,cleanup)=>{
 if(props.readonly)return
 localities.value=[]
 const controller=new AbortController()
 const timer=setTimeout(async()=>{
  try{
   const rows=await session.api<{name:string;postcode:string}[]>('ranch','/system/au-localities?'+new URLSearchParams({state_code:state,q:q.slice(0,100)}),'GET',undefined,controller.signal)
   localities.value=rows.map(x=>({label:x.name+' · '+x.postcode,value:x.name,postcode:x.postcode}))
  }catch{ /* 字典不可用时仍允许手填 */ }
 },220)
 cleanup(()=>{clearTimeout(timer);controller.abort()})
},{immediate:true})
watch(() => form.address, (q, _, cleanup) => {
  if (skipNextAddressQuery) {
    skipNextAddressQuery = false
    return
  }
  const trimmed = q.trim()
  if (trimmed.length < 2) {
    addressItems.value = []
    addressLoading.value = false
    return
  }
  const controller = new AbortController()
  const timer = setTimeout(async () => {
    addressLoading.value = true
    try {
      const params = new URLSearchParams({
        q: trimmed.slice(0, 200),
        country: 'au',
        language: locale.value === 'zh-CN' ? 'zh-CN' : 'en',
        session_token: placesSessionToken,
      })
      const res = await session.api<{ configured: boolean; suggestions: AddressSuggestion[] }>(
        'ranch',
        '/system/address-autocomplete?' + params.toString(),
        'GET',
        undefined,
        controller.signal,
      )
      addressItems.value = res.configured ? (res.suggestions ?? []) : []
    } catch {
      addressItems.value = []
    } finally {
      addressLoading.value = false
    }
  }, 300)
  cleanup(() => {
    clearTimeout(timer)
    controller.abort()
  })
})
async function pickAddress(item: AddressSuggestion) {
  addressSuggest.value = false
  addressItems.value = []
  try {
    const params = new URLSearchParams({
      place_id: item.place_id,
      language: locale.value === 'zh-CN' ? 'zh-CN' : 'en',
      session_token: placesSessionToken,
    })
    const details = await session.api<AddressDetails>(
      'ranch',
      '/system/address-details?' + params.toString(),
      'GET',
    )
    placesSessionToken = newSessionToken()
    skipNextAddressQuery = true
    form.address = details.formatted_address || details.address_line1 || item.description
    if (details.state_code && Object.prototype.hasOwnProperty.call(states, details.state_code)) {
      form.state_code = details.state_code
      form.time_zone = 'Australia/' + states[details.state_code]
    }
    if (details.time_zone && timezones.includes(details.time_zone)) {
      form.time_zone = details.time_zone
    }
    if (details.locality) {
      form.locality = details.locality
    }
    if (typeof details.latitude === 'number' && typeof details.longitude === 'number') {
      lat.value = String(details.latitude)
      lng.value = String(details.longitude)
      centre()
    }
  } catch {
    skipNextAddressQuery = true
    form.address = item.description
  }
}
function save() {
 if(props.readonly)return
 if(!form.name.trim() || !form.state_code || !form.locality.trim()){error.value='invalid';return}
  void run(async () => {
    const body = { ...form, locality:form.locality.trim(), address:form.address.trim(), latitude: lat.value === '' ? null : Number(lat.value), longitude: lng.value === '' ? null : Number(lng.value) }
    if (ranch) {
      await session.api('ranch', '/ranches/' + ranch.id, 'PUT', body)
      initial.value=snapshot()
      toast.success(t('saved'))
      emit('saved', ranch.id)
    } else {
      const created = await session.api<Membership>('ranch', '/ranches', 'POST', body)
      toast.success(t('saved'));emit('saved', created.ranch.id)
    }
  })
}
</script>

<template>
  <component :is="ranch?'div':PanelDialog" v-bind="ranch?{}:{title:t('newRanch'),busy,error,wide:true,dirty,action:'save'}"
    @cancel="emit('cancel')" @submit="save">
    <div v-if="ranch" class="split mb-4">
      <h2>{{t('ranchProfile')}}</h2>
      <small v-if="readonly">{{t('ownerOnly')}}</small>
      <NButton v-else type="primary" :loading="busy" :disabled="busy || !dirty" data-testid="ranch-profile-save-btn" @click="save">{{ t('save') }}</NButton>
    </div>
    <p v-if="ranch && error" class="alert" role="alert">{{t(error)}}</p>
    <p v-if="ranch && !ranch.state_code" class="muted">{{t('locationPending')}} · {{t('provisionalZone')}} {{ranch.time_zone}}</p>
    <div class="profile-layout">
      <dl v-if="readonly" class="profile-details">
        <template v-for="[key,value] in [['ranchName',form.name],['stateCode',form.state_code],['locality',form.locality],['address',form.address],['timeZone',form.time_zone],['longitude',lng],['latitude',lat]]" :key="key">
          <dt>{{t(key)}}</dt><dd>{{value||'—'}}</dd>
        </template>
      </dl>
      <NForm v-else label-placement="top" :show-feedback="false" class="m-form-grid" @submit.prevent="save">
      <NFormItem :label="t('ranchName')" class="span-all" required>
        <NInput
          v-model:value="form.name"
          clearable
          :maxlength="120"
          :input-props="inputTestAttrs('ranch-name-input', { required: true, 'aria-label': t('ranchName') })"
        />
      </NFormItem>
      <NFormItem :label="t('stateCode')" required>
        <Choice v-model="form.state_code" :items="Object.keys(states)" raw data-testid="ranch-state-select" @change="form.time_zone='Australia/'+states[form.state_code];form.locality=''"/>
      </NFormItem>
      <NFormItem :label="t('locality')" required>
        <div class="locality">
          <NInput v-model:value="form.locality" clearable :input-props="inputTestAttrs('ranch-locality-input', { id: 'ranch-locality', autocomplete: 'off', 'aria-label': t('locality') })" :maxlength="120" :placeholder="t('locality')" @focus="suggest=true" @blur="suggest=false"/>
          <div v-if="suggest&&localities.length" class="suggestions"><button v-for="item in localities" :data-testid="'ranch-locality-option-' + item.value + '-' + item.postcode" :key="item.label" type="button" class="zone-choice" @mousedown.prevent @click="form.locality=item.value;suggest=false">{{item.label}}</button></div>
        </div>
      </NFormItem>
      <NFormItem :label="t('address')" class="span-all">
        <div class="locality">
          <NInput v-model:value="form.address" clearable :input-props="inputTestAttrs('ranch-address-input', { id: 'ranch-address', autocomplete: 'off', 'aria-label': t('address') })" :maxlength="300" :loading="addressLoading" :placeholder="t('addressSearchPlaceholder')" @focus="addressSuggest = true" @blur="addressSuggest = false" />
          <div v-if="addressSuggest && addressItems.length" class="suggestions">
            <button v-for="item in addressItems" :key="item.place_id" type="button" class="zone-choice" @mousedown.prevent @click="pickAddress(item)">
              <b>{{ item.main_text || item.description }}</b>
              <small v-if="item.secondary_text">{{ item.secondary_text }}</small>
            </button>
          </div>
        </div>
      </NFormItem>
      <NFormItem :label="t('timeZone')" class="span-all">
        <Choice v-model="form.time_zone" :items="timezones" raw data-testid="ranch-timezone-select" />
      </NFormItem>
      <NFormItem :label="t('longitude')">
        <NInputNumber
          :value="lng === '' ? null : Number(lng)"
          :show-button="false"
          :min="-180"
          :max="180"
          :input-props="inputTestAttrs('ranch-lng-input', { 'aria-label': t('longitude') })"
          @update:value="v => { lng = v == null ? '' : String(v); centre() }"
        />
      </NFormItem>
      <NFormItem :label="t('latitude')">
        <NInputNumber
          :value="lat === '' ? null : Number(lat)"
          :show-button="false"
          :min="-90"
          :max="90"
          :input-props="inputTestAttrs('ranch-lat-input', { 'aria-label': t('latitude') })"
          @update:value="v => { lat = v == null ? '' : String(v); centre() }"
        />
      </NFormItem>
      </NForm>
      <div class="profile-map">
        <BoundaryMap ref="map" locator :home="home" :pin="pin" :movable="!readonly && !busy" :editing="false"
          :others="zones??[]" :points="[]" :initial-zoom="pin?15:4" @pin="movePin"/>
        <small v-if="!readonly">{{t('pinHint')}}</small>
      </div>
    </div>
  </component>
</template>
<style scoped>
.profile-layout{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1fr);align-items:center;gap:20px}
.profile-details{display:grid;grid-template-columns:auto 1fr;gap:14px;margin:0}
.profile-details dt{color:var(--text-secondary)}
.profile-details dd{margin:0;overflow-wrap:anywhere}
.profile-map small{display:block;margin-top:8px;color:var(--text-secondary)}
@media(max-width:940px){.profile-layout{grid-template-columns:minmax(0,1fr)}}
.locality{position:relative;width:100%;display:grid;gap:6px;min-width:0}.suggestions{position:absolute;z-index:5;top:100%;background:var(--bg-surface);box-shadow:0 6px 20px var(--chart-grid);max-height:150px;overflow:auto;width:100%;border:1px solid var(--line);border-radius:8px}.zone-choice{padding:9px}</style>
